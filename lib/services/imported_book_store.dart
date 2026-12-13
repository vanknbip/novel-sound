import 'platform_channel.dart';

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:xml/xml.dart';

import '../models/media_item.dart';
import '../models/txt_toc_rule.dart';
import 'chapter_text_formatter.dart';
import 'reader_epub_document.dart';
import 'txt_toc_rule_store.dart';
import 'txt_toc_splitter.dart';

part 'imported_manifest_cache.dart';

const _maxBookFileBytes = 32 * 1024 * 1024;
const _maxExpandedEpubBytes = 64 * 1024 * 1024;
const _maxEpubEntries = 4000;
const _maxImportedChapters = 20000;
const _bookIdPattern = r'^local_[0-9]+_[a-f0-9]+$';

// Cover storage mirrors Legado: the artwork is read with a byte cap, sniffed by
// magic number instead of trusting the declared media type, shrunk to
// [_maxCoverImageEdge] and re-encoded — PNG while transparency survives, JPEG
// otherwise.  SVG artwork stays verbatim and is drawn by flutter_svg.
const _maxCoverResourceBytes = 8 * 1024 * 1024;
const _maxCoverDocumentBytes = 1024 * 1024;
const _maxCoverImageEdge = 1600;
const _maxCoverAlphaScanPixels = 512 * 1000;
const _coverJpegQuality = 90;
const _coverFilePattern = r'^cover\.(?:png|jpg|svg)$';
const _coverHint =
    r'(?:^|[/_.~\-])(cover|frontcover|titlepage|title-page)(?:$|[/_.~\-])';

final _coverHintPattern = RegExp(_coverHint, caseSensitive: false);

/// An imported book and its ordered local chapter catalogue.
///
/// [directory] is the book's own private folder and [coverFile] the cover
/// stored inside it, or null when the source document carried none.  The
/// absolute path handed to the shelf is derived from the two, which is how
/// Legado keeps an extracted cover next to the book it belongs to.
class ImportedBook {
  final String id;
  final String title;
  final String author;
  final String format;
  final DateTime addedAt;
  final List<Chapter> chapters;
  final String directory;
  final String? coverFile;
  final String? sourceFile;
  final String? tocRuleId;
  final String? tocRuleName;
  final String? tocRulePattern;
  final String? sourceSha256;
  final int? sourceByteLength;
  final String? sourceFileName;
  final List<String> _chapterFiles;

  ImportedBook._({
    required this.id,
    required this.title,
    required this.author,
    required this.format,
    required this.addedAt,
    required this.directory,
    required this.coverFile,
    required List<Chapter> chapters,
    required List<String> chapterFiles,
    this.sourceFile,
    this.tocRuleId,
    this.tocRuleName,
    this.tocRulePattern,
    this.sourceSha256,
    this.sourceByteLength,
    this.sourceFileName,
  }) : chapters = List.unmodifiable(chapters),
       _chapterFiles = List.unmodifiable(chapterFiles);

  List<String> get chapterFiles => _chapterFiles;

  /// Absolute path of the stored cover, or null when the book has none.
  ///
  /// The shelf renders it as a local file; a path that no longer resolves (data
  /// cleared, app reinstalled) falls back to the default cover at draw time.
  String? get coverPath {
    final file = coverFile;
    if (file == null) return null;
    return '$directory${Platform.pathSeparator}$file';
  }

  /// The shelf entry for this book. A book without artwork keeps an empty
  /// cover so the shelf paints its own default cover instead of a broken image.
  MediaItem toMediaItem() => MediaItem(
    id: id,
    title: title,
    cover: coverPath ?? '',
    author: author,
    badge: 'Cục bộ',
    ep: chapters.length.toString(),
    kind: 'book',
  );

  Map<String, dynamic> _toManifest() => {
    'id': id,
    'title': title,
    'author': author,
    'format': format,
    'addedAt': addedAt.millisecondsSinceEpoch,
    'cover': coverFile,
    if (sourceFile != null) 'sourceFile': sourceFile,
    if (tocRuleId != null) 'tocRuleId': tocRuleId,
    if (tocRuleName != null) 'tocRuleName': tocRuleName,
    if (tocRulePattern != null) 'tocRulePattern': tocRulePattern,
    if (sourceSha256 != null) 'sourceSha256': sourceSha256,
    if (sourceByteLength != null) 'sourceByteLength': sourceByteLength,
    if (sourceFileName != null) 'sourceFileName': sourceFileName,
    'chapters': [
      for (var index = 0; index < chapters.length; index++)
        {
          'id': chapters[index].itemId,
          'title': chapters[index].title,
          'file': _chapterFiles[index],
          if (chapters[index].volumeName.isNotEmpty)
            'volumeName': chapters[index].volumeName,
        },
    ],
  };
}

/// One parsed chapter before it is stored in the app-private directory.
@immutable
class ParsedBookChapter {
  final String title;
  final String text;
  final String volumeName;
  const ParsedBookChapter({
    required this.title,
    required this.text,
    this.volumeName = '',
  });
}

/// Cover artwork decoded from the source document, in the shape it is stored
/// in: raster artwork is re-encoded (PNG while transparency survives, JPEG
/// otherwise) and SVG is kept verbatim for flutter_svg.
@immutable
class ParsedBookCover {
  final Uint8List bytes;
  final String extension;
  const ParsedBookCover({required this.bytes, required this.extension});
}

/// Parsed book data, independent of Flutter and filesystem state.
@immutable
class ParsedImportedBook {
  final String title;
  final String author;
  final String format;
  final ParsedBookCover? cover;
  final List<ParsedBookChapter> chapters;
  final ParsedReaderEpubPublication? epub;
  final String? normalizedTxtSource;
  final String? tocRuleId;
  final String? tocRuleName;
  final String? tocRulePattern;

  ParsedImportedBook({
    required this.title,
    required this.author,
    required this.format,
    required List<ParsedBookChapter> chapters,
    this.cover,
    this.epub,
    this.normalizedTxtSource,
    this.tocRuleId,
    this.tocRuleName,
    this.tocRulePattern,
  }) : chapters = List.unmodifiable(chapters);
}

@immutable
class PickedBookDescriptor {
  const PickedBookDescriptor({
    required this.token,
    required this.name,
    required this.relativePath,
    this.size = -1,
  });

  final String token;
  final String name;
  final String relativePath;
  final int size;

  static PickedBookDescriptor? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final token = raw['token']?.toString().trim() ?? '';
    final name = raw['name']?.toString().trim() ?? '';
    if (token.isEmpty || name.isEmpty) return null;
    final rel = raw['relativePath']?.toString().trim() ?? name;
    final size = raw['size'] is num ? (raw['size'] as num).toInt() : -1;
    return PickedBookDescriptor(
      token: token,
      name: name,
      relativePath: rel.isEmpty ? name : rel,
      size: size,
    );
  }
}

@immutable
class PickedBookFolder {
  const PickedBookFolder({
    required this.folderName,
    required this.files,
    this.truncated = false,
  });

  final String folderName;
  final List<PickedBookDescriptor> files;
  final bool truncated;
}

@immutable
class BatchImportProgress {
  const BatchImportProgress({
    required this.currentIndex,
    required this.total,
    required this.currentName,
    required this.importedCount,
    required this.skippedCount,
    required this.failedCount,
  });

  final int currentIndex;
  final int total;
  final String currentName;
  final int importedCount;
  final int skippedCount;
  final int failedCount;
}

@immutable
class BatchImportFailure {
  const BatchImportFailure({required this.name, required this.reason});
  final String name;
  final String reason;
}

@immutable
class BatchImportResult {
  const BatchImportResult({
    required this.imported,
    required this.skippedDuplicates,
    required this.failures,
    this.cancelled = false,
  });

  final List<ImportedBook> imported;
  final List<String> skippedDuplicates;
  final List<BatchImportFailure> failures;
  final bool cancelled;
}

/// Local imported-book persistence. Book text is stored as private chapter
/// files; EPUB sources are retained privately for parser upgrades, never uploaded.
class ImportedBookStore {
  ImportedBookStore({Future<Directory> Function()? rootDirectoryProvider})
    : _rootDirectoryProvider =
          rootDirectoryProvider ?? getApplicationSupportDirectory;

  static final ImportedBookStore instance = ImportedBookStore();
  static const _picker = AppMethodChannel('fqapp/local_books');
  static bool isLocalBookId(String id) => RegExp(_bookIdPattern).hasMatch(id);

  final Future<Directory> Function() _rootDirectoryProvider;
  Future<Directory>? _rootFuture;
  static final _random = Random.secure();

  /// Manifests read by [chapterText], LRU-bounded so a large shelf cannot grow
  /// it without limit; import and delete invalidate the affected book.
  final _chapterManifests = ImportedManifestCache<ImportedBook>();

  Future<Directory> _root() => _rootFuture ??= _createRoot();

  void invalidateCache(String id) => _chapterManifests.remove(id);

  Future<ImportedBook?> pickAndImport({
    TxtTocRule? tocRule,
    String? customTocPattern,
  }) async {
    final selected = await _picker.invokeMapMethod<Object?, Object?>(
      'pickBookFile',
    );
    if (selected == null) return null;
    return _importPickedPayload(
      selected,
      tocRule: tocRule,
      customTocPattern: customTocPattern,
    );
  }

  Future<List<PickedBookDescriptor>?> pickBookFiles() async {
    final raw = await _picker.invokeMethod<List<Object?>>('pickBookFiles');
    if (raw == null) return null;
    final descriptors = [
      for (final item in raw) ?PickedBookDescriptor.fromMap(item),
    ];
    return descriptors.isEmpty ? null : descriptors;
  }

  Future<PickedBookFolder?> pickBookFolder() async {
    final raw = await _picker.invokeMapMethod<Object?, Object?>(
      'pickBookFolder',
    );
    if (raw == null) return null;
    final folderName =
        raw['folderName']?.toString().trim() ?? 'Thư mục đã chọn';
    final truncated = raw['truncated'] == true;
    final rawFiles = raw['files'];
    final files = <PickedBookDescriptor>[
      if (rawFiles is List)
        for (final item in rawFiles) ?PickedBookDescriptor.fromMap(item),
    ];
    return PickedBookFolder(
      folderName: folderName,
      files: files,
      truncated: truncated,
    );
  }

  Future<Map<Object?, Object?>?> readPickedBook(String token) => _picker
      .invokeMapMethod<Object?, Object?>('readPickedBook', {'token': token});

  Future<void> releasePickedBooks() async {
    try {
      await _picker.invokeMethod<void>('releasePickedBooks');
    } catch (_) {}
  }

  Future<ImportedBook> _importPickedPayload(
    Map<Object?, Object?> selected, {
    TxtTocRule? tocRule,
    String? customTocPattern,
    List<TxtTocRule>? enabledTocRules,
  }) async {
    final fileName = selected['name']?.toString() ?? '';
    final decodedText = selected['text'] is String
        ? selected['text'] as String
        : null;
    final sourceByteLength = selected['byteLength'] is int
        ? selected['byteLength'] as int
        : null;
    final rawBytes = selected['bytes'];
    final bytes = rawBytes is Uint8List
        ? rawBytes
        : rawBytes is List<int>
        ? Uint8List.fromList(rawBytes)
        : null;
    final isTxt = fileName.toLowerCase().endsWith('.txt');
    if (fileName.isEmpty ||
        (isTxt && (decodedText == null || sourceByteLength == null)) ||
        (!isTxt && bytes == null)) {
      throw const FormatException('Không thể đọc tệp đã chọn');
    }
    return importBytes(
      fileName: fileName,
      bytes: bytes ?? Uint8List(0),
      decodedText: decodedText,
      sourceByteLength: sourceByteLength,
      tocRule: tocRule,
      customTocPattern: customTocPattern,
      enabledTocRules: enabledTocRules,
    );
  }

  /// Imports a list of picked book descriptors sequentially (keeping peak
  /// memory bounded to one book at a time), with SHA-256 + title/format
  /// deduplication, progress callbacks, and cooperative cancellation.
  Future<BatchImportResult> importBatch(
    List<PickedBookDescriptor> descriptors, {
    TxtTocRule? tocRule,
    bool skipDuplicates = true,
    void Function(BatchImportProgress progress)? onProgress,
    bool Function()? isCancelled,
    Future<void> Function(ImportedBook book)? onBookImported,
  }) async {
    await TxtTocRuleStore.instance.load();
    final enabledRules = TxtTocRuleStore.instance.enabledRules;
    final effectiveRule =
        tocRule ??
        TxtTocRuleStore.instance.ruleById(
          TxtTocRuleStore.instance.defaultRuleId,
        );

    final existingBooks = skipDuplicates
        ? await books()
        : const <ImportedBook>[];
    final knownHashes = <String>{
      for (final b in existingBooks)
        if (b.sourceSha256 != null && b.sourceSha256!.isNotEmpty)
          b.sourceSha256!,
    };
    final knownLegacyKeys = <(String, String)>{
      for (final b in existingBooks) (b.title.trim().toLowerCase(), b.format),
    };

    final imported = <ImportedBook>[];
    final skipped = <String>[];
    final failures = <BatchImportFailure>[];
    var cancelled = false;

    try {
      for (var i = 0; i < descriptors.length; i++) {
        if (isCancelled?.call() == true) {
          cancelled = true;
          break;
        }
        final item = descriptors[i];
        onProgress?.call(
          BatchImportProgress(
            currentIndex: i + 1,
            total: descriptors.length,
            currentName: item.name,
            importedCount: imported.length,
            skippedCount: skipped.length,
            failedCount: failures.length,
          ),
        );
        try {
          if (item.size > _maxBookFileBytes) {
            throw const FormatException('Tệp vượt quá giới hạn 32 MB');
          }
          final payload = await readPickedBook(item.token);
          if (payload == null) {
            throw const FormatException('Không thể đọc nội dung tệp');
          }
          final fileName = payload['name']?.toString().trim().isNotEmpty == true
              ? payload['name']!.toString().trim()
              : item.name;
          final isTxt = fileName.toLowerCase().endsWith('.txt');
          final decodedText = payload['text'] is String
              ? payload['text'] as String
              : null;
          final rawBytes = payload['bytes'];
          final bytes = rawBytes is Uint8List
              ? rawBytes
              : rawBytes is List<int>
              ? Uint8List.fromList(rawBytes)
              : Uint8List(0);
          final sourceByteLength = payload['byteLength'] is int
              ? payload['byteLength'] as int
              : bytes.length;

          if (skipDuplicates) {
            final hash = _computeSourceSha256(
              isTxt: isTxt,
              bytes: bytes,
              decodedText: decodedText,
            );
            final (candidateTitle, _) = splitTitleAndAuthor(
              _fileTitle(fileName),
              '',
            );
            final legacyKey = (
              candidateTitle.trim().toLowerCase(),
              isTxt ? 'txt' : 'epub',
            );
            if (knownHashes.contains(hash) ||
                knownLegacyKeys.contains(legacyKey)) {
              skipped.add(item.relativePath);
              continue;
            }
          }

          final book = await importBytes(
            fileName: fileName,
            bytes: bytes,
            decodedText: decodedText,
            sourceByteLength: sourceByteLength,
            tocRule: effectiveRule,
            enabledTocRules: enabledRules,
          );
          if (book.sourceSha256 != null) knownHashes.add(book.sourceSha256!);
          knownLegacyKeys.add((book.title.trim().toLowerCase(), book.format));
          if (onBookImported != null) await onBookImported(book);
          imported.add(book);
        } catch (error) {
          final reason = error is FormatException
              ? error.message
              : error.toString().replaceFirst('Exception: ', '');
          failures.add(
            BatchImportFailure(name: item.relativePath, reason: reason),
          );
        }
      }
    } finally {
      await releasePickedBooks();
    }
    return BatchImportResult(
      imported: imported,
      skippedDuplicates: skipped,
      failures: failures,
      cancelled: cancelled,
    );
  }

  static String _computeSourceSha256({
    required bool isTxt,
    required Uint8List bytes,
    String? decodedText,
  }) {
    if (isTxt) {
      final text = decodedText ?? _decodeText(bytes);
      return sha256.convert(utf8.encode(normalizeTxtSource(text))).toString();
    }
    return sha256.convert(bytes).toString();
  }

  Future<Directory> _createRoot() async {
    final support = await _rootDirectoryProvider();
    final root = Directory(
      '${support.path}${Platform.pathSeparator}imported_books',
    );
    await root.create(recursive: true);
    return root;
  }

  /// Parses a chosen TXT or EPUB in a worker isolate and persists its chapters.
  Future<ImportedBook> importBytes({
    required String fileName,
    required Uint8List bytes,
    String? decodedText,
    int? sourceByteLength,
    TxtTocRule? tocRule,
    String? customTocPattern,
    List<TxtTocRule>? enabledTocRules,
  }) async {
    if (bytes.isEmpty && decodedText == null) {
      throw const FormatException('Nội dung tệp trống');
    }
    final byteLength = sourceByteLength ?? bytes.lengthInBytes;
    if (byteLength < 0) throw const FormatException('Độ dài tệp không hợp lệ');
    if (byteLength > _maxBookFileBytes) {
      throw const FormatException('Hãy chọn tệp TXT hoặc EPUB nhỏ hơn 32 MB');
    }
    final rulesForSplit = enabledTocRules ?? TxtTocRule.builtInRules;
    final parsedData = await Isolate.run<Map<String, Object?>>(() {
      final parsed = parseImportedBookBytes(
        fileName: fileName,
        bytes: bytes,
        decodedText: decodedText,
        tocRule: tocRule,
        customTocPattern: customTocPattern,
        enabledTocRules: rulesForSplit,
      );
      return {
        'title': parsed.title,
        'author': parsed.author,
        'format': parsed.format,
        'coverBytes': parsed.cover?.bytes,
        'coverExtension': parsed.cover?.extension,
        'epub': parsed.epub?.toTransfer(),
        'normalizedTxtSource': parsed.normalizedTxtSource,
        'tocRuleId': parsed.tocRuleId,
        'tocRuleName': parsed.tocRuleName,
        'tocRulePattern': parsed.tocRulePattern,
        'chapters': [
          for (final chapter in parsed.chapters)
            {
              'title': chapter.title,
              'text': chapter.text,
              'volumeName': chapter.volumeName,
            },
        ],
      };
    });
    final coverBytes = parsedData['coverBytes'];
    final parsed = ParsedImportedBook(
      title: parsedData['title']! as String,
      author: parsedData['author']! as String,
      format: parsedData['format']! as String,
      epub: parsedData['epub'] is Map
          ? ParsedReaderEpubPublication.fromTransfer(parsedData['epub'] as Map)
          : null,
      normalizedTxtSource: parsedData['normalizedTxtSource'] as String?,
      tocRuleId: parsedData['tocRuleId'] as String?,
      tocRuleName: parsedData['tocRuleName'] as String?,
      tocRulePattern: parsedData['tocRulePattern'] as String?,
      cover: coverBytes is Uint8List
          ? ParsedBookCover(
              bytes: coverBytes,
              extension: parsedData['coverExtension']! as String,
            )
          : null,
      chapters: [
        for (final chapter in parsedData['chapters']! as List)
          ParsedBookChapter(
            title: (chapter as Map)['title']! as String,
            text: chapter['text']! as String,
            volumeName: chapter['volumeName'] as String? ?? '',
          ),
      ],
    );
    final root = await _root();
    final id = _newId();
    final staging = Directory('${root.path}${Platform.pathSeparator}.$id.tmp');
    final target = Directory('${root.path}${Platform.pathSeparator}$id');
    await staging.create();
    try {
      final chapters = <Chapter>[];
      final files = <String>[];
      for (var index = 0; index < parsed.chapters.length; index++) {
        final source = parsed.chapters[index];
        final name = 'chapter_${index.toString().padLeft(5, '0')}.txt';
        final file = File('${staging.path}${Platform.pathSeparator}$name');
        await file.writeAsString(source.text, encoding: utf8, flush: true);
        files.add(name);
        chapters.add(
          Chapter(
            itemId: '$id:chapter:$index',
            title: source.title,
            volumeName: source.volumeName,
          ),
        );
      }
      String? coverFile;
      final cover = parsed.cover;
      if (cover != null) {
        final name = 'cover.${cover.extension}';
        await File('${staging.path}${Platform.pathSeparator}$name')
            .writeAsBytes(cover.bytes, flush: true);
        coverFile = name;
      }
      String? sourceFile;
      String? sourceSha256;
      if (parsed.format == 'txt' && parsed.normalizedTxtSource != null) {
        sourceFile = 'source.txt';
        final txtBytes = utf8.encode(parsed.normalizedTxtSource!);
        sourceSha256 = sha256.convert(txtBytes).toString();
        await File('${staging.path}${Platform.pathSeparator}$sourceFile')
            .writeAsBytes(txtBytes, flush: true);
      } else if (parsed.format == 'epub') {
        sourceSha256 = sha256.convert(bytes).toString();
        final source = File(
          '${staging.path}${Platform.pathSeparator}source.epub',
        );
        await source.writeAsBytes(bytes, flush: true);
        await ReaderEpubDocumentStore.instance.prepareSource(
          bookId: id,
          source: source,
          title: parsed.title,
          chapters: [
            for (var i = 0; i < chapters.length; i++)
              (
                chapterId: chapters[i].itemId,
                title: chapters[i].title,
                text: parsed.chapters[i].text,
              ),
          ],
          publication: parsed.epub!,
        );
      }
      final book = ImportedBook._(
        id: id,
        title: parsed.title,
        author: parsed.author,
        format: parsed.format,
        addedAt: DateTime.now(),
        directory: target.path,
        coverFile: coverFile,
        sourceFile: sourceFile,
        tocRuleId: parsed.tocRuleId,
        tocRuleName: parsed.tocRuleName,
        tocRulePattern: parsed.tocRulePattern,
        sourceSha256: sourceSha256,
        sourceByteLength: byteLength,
        sourceFileName: fileName,
        chapters: chapters,
        chapterFiles: files,
      );
      await File('${staging.path}${Platform.pathSeparator}book.json')
          .writeAsString(
            jsonEncode(book._toManifest()),
            encoding: utf8,
            flush: true,
          );
      await staging.rename(target.path);
      // A re-import can reuse an id; never let that read a stale catalogue.
      _chapterManifests.remove(id);
      return book;
    } catch (_) {
      if (await staging.exists()) await staging.delete(recursive: true);
      rethrow;
    }
  }

  /// Reads the full normalized UTF-8 source text of an imported TXT book.
  /// Historical TXT books predating `source.txt` are reconstructed cleanly from
  /// their stored `chapter_*.txt` files in manifest order.
  Future<String> readTxtSource(String id) async {
    final record = await book(id);
    if (record == null || record.format != 'txt') {
      throw const FormatException(
        'Chỉ hỗ trợ chia lại mục lục cho sách TXT trên máy',
      );
    }
    final sourcePath = '${record.directory}${Platform.pathSeparator}source.txt';
    final sourceFile = File(sourcePath);
    if (await sourceFile.exists()) {
      final text = await sourceFile.readAsString(encoding: utf8);
      if (text.trim().isNotEmpty) return text;
    }
    final parts = <String>[];
    for (final name in record._chapterFiles) {
      final file = File('${record.directory}${Platform.pathSeparator}$name');
      if (await file.exists()) {
        final content = (await file.readAsString(encoding: utf8)).trim();
        if (content.isNotEmpty) parts.add(content);
      }
    }
    final reconstructed = parts.join('\n\n').trim();
    if (reconstructed.isEmpty)
      throw const FormatException('Nội dung TXT cục bộ không khả dụng');
    return reconstructed;
  }

  /// Atomically rewrites a TXT book's chapter files and `book.json` using the
  /// newly split chapters while keeping `bookId`, `addedAt`, and cover intact.
  Future<ImportedBook> replaceTxtChapters({
    required String bookId,
    required String normalizedSource,
    required TxtSplitOutcome split,
  }) async {
    final existing = await book(bookId);
    if (existing == null || existing.format != 'txt') {
      throw const FormatException('Không tìm thấy sách TXT local đích');
    }
    if (split.chapters.isEmpty) {
      throw const FormatException('Quy tắc mới không tách được chương hợp lệ');
    }
    final root = await _root();
    final bookDir = Directory('${root.path}${Platform.pathSeparator}$bookId');
    final staging = Directory(
      '${root.path}${Platform.pathSeparator}.$bookId.resplit.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    final backupDir = Directory(
      '${root.path}${Platform.pathSeparator}.$bookId.resplit.bak.${DateTime.now().microsecondsSinceEpoch}',
    );
    await staging.create(recursive: true);
    try {
      final chapters = <Chapter>[];
      final files = <String>[];
      for (var i = 0; i < split.chapters.length; i++) {
        final ch = split.chapters[i];
        final name = 'chapter_${i.toString().padLeft(5, '0')}.txt';
        await File('${staging.path}${Platform.pathSeparator}$name')
            .writeAsString(ch.text, encoding: utf8, flush: true);
        files.add(name);
        chapters.add(
          Chapter(
            itemId: '$bookId:chapter:$i',
            title: ch.title,
            volumeName: ch.volumeName,
          ),
        );
      }
      final sourceBytes = utf8.encode(normalizedSource);
      await File('${staging.path}${Platform.pathSeparator}source.txt')
          .writeAsBytes(sourceBytes, flush: true);
      if (existing.coverFile != null) {
        final oldCover = File(
          '${bookDir.path}${Platform.pathSeparator}${existing.coverFile}',
        );
        if (await oldCover.exists()) {
          await oldCover.copy(
            '${staging.path}${Platform.pathSeparator}${existing.coverFile}',
          );
        }
      }
      final updated = ImportedBook._(
        id: existing.id,
        title: existing.title,
        author: existing.author,
        format: existing.format,
        addedAt: existing.addedAt,
        directory: bookDir.path,
        coverFile: existing.coverFile,
        sourceFile: 'source.txt',
        tocRuleId: split.ruleId,
        tocRuleName: split.ruleName,
        tocRulePattern: split.rulePattern,
        sourceSha256:
            existing.sourceSha256 ?? sha256.convert(sourceBytes).toString(),
        sourceByteLength: existing.sourceByteLength ?? sourceBytes.length,
        sourceFileName: existing.sourceFileName,
        chapters: chapters,
        chapterFiles: files,
      );
      await File('${staging.path}${Platform.pathSeparator}book.json')
          .writeAsString(
            jsonEncode(updated._toManifest()),
            encoding: utf8,
            flush: true,
          );
      await bookDir.rename(backupDir.path);
      try {
        await staging.rename(bookDir.path);
      } catch (_) {
        // Roll back directory swap on failure.
        if (await backupDir.exists() && !await bookDir.exists()) {
          await backupDir.rename(bookDir.path);
        }
        rethrow;
      }
      if (await backupDir.exists()) {
        await backupDir.delete(recursive: true);
      }
      _chapterManifests.remove(bookId);
      return updated;
    } catch (_) {
      if (await staging.exists()) await staging.delete(recursive: true);
      rethrow;
    }
  }

  Future<ImportedBook?> book(String id) async {
    if (!RegExp(_bookIdPattern).hasMatch(id)) return null;
    final root = await _root();
    final manifest = File(
      '${root.path}${Platform.pathSeparator}$id${Platform.pathSeparator}book.json',
    );
    if (!await manifest.exists()) return null;
    try {
      final raw = jsonDecode(await manifest.readAsString(encoding: utf8));
      if (raw is! Map) return null;
      return _importedBookFromManifest(
        raw,
        expectedId: id,
        directory: '${root.path}${Platform.pathSeparator}$id',
      );
    } catch (_) {
      return null;
    }
  }

  Future<List<ImportedBook>> books() async {
    final root = await _root();
    final books = <ImportedBook>[];
    await for (final entity in root.list(followLinks: false)) {
      if (entity is! Directory) continue;
      final id = entity.path.replaceAll('\\', '/').split('/').last;
      if (!RegExp(_bookIdPattern).hasMatch(id)) continue;
      final book = await this.book(id);
      if (book != null) books.add(book);
    }
    books.sort((a, b) => b.addedAt.compareTo(a.addedAt));
    return books;
  }

  /// The original EPUB is retained by current imports. Historical books that
  /// predate source retention remain readable through the text engine.
  Future<ReaderEpubDocument?> epubDocument(String id) async {
    final record = await book(id);
    if (record == null || record.format != 'epub') return null;
    final source = File(
      '${record.directory}${Platform.pathSeparator}source.epub',
    );
    if (!await source.exists()) return null;
    return ReaderEpubDocumentStore.instance.prepareSource(
      bookId: id,
      source: source,
      title: record.title,
      chapters: [
        for (var i = 0; i < record.chapters.length; i++)
          (
            chapterId: record.chapters[i].itemId,
            title: record.chapters[i].title,
            text: await File(
              '${record.directory}${Platform.pathSeparator}${record._chapterFiles[i]}',
            ).readAsString(encoding: utf8),
          ),
      ],
    );
  }

  /// Resolves an already-extracted resource without preparing or changing it.
  Future<File> epubResourceFile(String bookId, String url) async {
    final uri = Uri.tryParse(url);
    if (!isLocalBookId(bookId) ||
        uri == null ||
        uri.scheme != 'epub-resource' ||
        uri.hasAuthority ||
        uri.hasQuery ||
        uri.hasFragment ||
        !uri.path.startsWith('/') ||
        !isReaderEpubResourcePath(uri.path.substring(1))) {
      throw const FormatException(
        'Địa chỉ tài nguyên minh họa EPUB không hợp lệ',
      );
    }
    // Do not use _root()/prepare here: a render fallback may only read files.
    final support = await _rootDirectoryProvider();
    final directory = [
      support.path,
      'imported_books',
      bookId,
    ].join(Platform.pathSeparator);
    final manifest = jsonDecode(
      await File('$directory${Platform.pathSeparator}book.json')
          .readAsString(encoding: utf8),
    );
    if (manifest is! Map ||
        manifest['id'] != bookId ||
        manifest['format'] != 'epub') {
      throw const FormatException('Không tìm thấy sách EPUB local');
    }
    final file = File(
      [
        directory,
        'epub-document-v2',
        'resources',
        ...uri.path.substring(1).split('/'),
      ].join(Platform.pathSeparator),
    );
    if (!await file.exists()) {
      throw const FileSystemException(
        'Tài nguyên ảnh minh họa EPUB cục bộ không tồn tại',
      );
    }
    return file;
  }

  /// Updates title, author, and/or local cover image of an imported book.
  ///
  /// Writes `book.json` atomically via `.tmp` rename and invalidates the
  /// chapter manifest cache so subsequent opens immediately see the new info.
  Future<ImportedBook?> updateMetadata(
    String id, {
    String? title,
    String? author,
    Uint8List? coverBytes,
    String? coverExtension,
    bool clearCover = false,
  }) async {
    final existing = await book(id);
    if (existing == null) return null;
    final nextTitle = title != null && title.trim().isNotEmpty
        ? title.trim()
        : existing.title;
    final nextAuthor = author != null ? author.trim() : existing.author;
    var nextCoverFile = existing.coverFile;
    if (clearCover) {
      if (existing.coverFile != null) {
        final oldFile = File(
          '${existing.directory}${Platform.pathSeparator}${existing.coverFile}',
        );
        if (await oldFile.exists()) {
          try {
            await oldFile.delete();
          } catch (_) {}
        }
      }
      nextCoverFile = null;
    } else if (coverBytes != null && coverBytes.isNotEmpty) {
      final ext = (coverExtension == 'png' || coverExtension == 'svg')
          ? coverExtension!
          : 'jpg';
      final fileName = 'cover.$ext';
      final target = File(
        '${existing.directory}${Platform.pathSeparator}$fileName',
      );
      final tmp = File('${target.path}.tmp');
      await tmp.writeAsBytes(coverBytes, flush: true);
      await tmp.rename(target.path);
      if (existing.coverFile != null && existing.coverFile != fileName) {
        final oldFile = File(
          '${existing.directory}${Platform.pathSeparator}${existing.coverFile}',
        );
        if (await oldFile.exists()) {
          try {
            await oldFile.delete();
          } catch (_) {}
        }
      }
      nextCoverFile = fileName;
    }
    final updated = ImportedBook._(
      id: existing.id,
      title: nextTitle,
      author: nextAuthor,
      format: existing.format,
      addedAt: existing.addedAt,
      directory: existing.directory,
      coverFile: nextCoverFile,
      sourceFile: existing.sourceFile,
      tocRuleId: existing.tocRuleId,
      tocRuleName: existing.tocRuleName,
      tocRulePattern: existing.tocRulePattern,
      sourceSha256: existing.sourceSha256,
      sourceByteLength: existing.sourceByteLength,
      chapters: existing.chapters,
      chapterFiles: existing._chapterFiles,
    );
    final manifest = File(
      '${existing.directory}${Platform.pathSeparator}book.json',
    );
    final tmpManifest = File('${manifest.path}.tmp');
    await tmpManifest.writeAsString(
      jsonEncode(updated._toManifest()),
      encoding: utf8,
      flush: true,
    );
    await tmpManifest.rename(manifest.path);
    _chapterManifests.remove(id);
    return updated;
  }

  /// Deletes one imported book and its private directory.
  ///
  /// Called when a locally imported book leaves the shelf: the chapters and the
  /// extracted cover live only in that folder, so leaving it behind would leak
  /// the whole text with no way to reach it again. A wrong-shaped id is refused
  /// rather than resolved, so this can never walk out of the book root.
  Future<bool> deleteBook(String id) async {
    if (!isLocalBookId(id)) return false;
    _chapterManifests.remove(id);
    final root = await _root();
    final directory = Directory('${root.path}${Platform.pathSeparator}$id');
    if (!await directory.exists()) return false;
    await directory.delete(recursive: true);
    return true;
  }

  Future<String> chapterText(String bookId, String chapterId) async {
    final record = await _chapterManifests.resolve(bookId, () => book(bookId));
    final index = record.chapters.indexWhere(
      (chapter) => chapter.itemId == chapterId,
    );
    if (index < 0)
      throw const FileSystemException('Không tìm thấy chương local');
    final root = await _root();
    final file = File(
      [
        root.path,
        bookId,
        record._chapterFiles[index],
      ].join(Platform.pathSeparator),
    );
    // Source upgrades must never move a historical import's saved coordinates.
    return file.readAsString(encoding: utf8);
  }

  String _newId() {
    final timestamp = DateTime.now().microsecondsSinceEpoch;
    final salt = _random.nextInt(1 << 32).toRadixString(16);
    return 'local_${timestamp}_$salt';
  }
}

/// Parses a local document synchronously. Production calls this through
/// [Isolate.run]; keeping the pure parser public makes its format handling
/// directly testable without a platform picker.
ParsedImportedBook parseImportedBookBytes({
  required String fileName,
  required Uint8List bytes,
  String? decodedText,
  TxtTocRule? tocRule,
  String? customTocPattern,
  List<TxtTocRule> enabledTocRules = TxtTocRule.builtInRules,
}) {
  final extension = fileName.toLowerCase().split('.').last;
  final title = _fileTitle(fileName);
  if (extension == 'txt') {
    final text = decodedText ?? _decodeText(bytes);
    return _parseTxt(
      title,
      text,
      tocRule: tocRule,
      customTocPattern: customTocPattern,
      enabledTocRules: enabledTocRules,
    );
  }
  if (extension == 'epub') return _parseEpub(title, bytes);
  throw const FormatException('Chỉ hỗ trợ tệp TXT và EPUB');
}

ParsedImportedBook _parseTxt(
  String fileTitle,
  String source, {
  TxtTocRule? tocRule,
  String? customTocPattern,
  List<TxtTocRule> enabledTocRules = TxtTocRule.builtInRules,
}) {
  final normalized = normalizeTxtSource(source);
  final split = splitTxtChaptersSync(
    normalized,
    explicitRule: tocRule,
    customPattern: customTocPattern,
    enabledRules: enabledTocRules,
    maxChapters: _maxImportedChapters,
  );
  final chapters = [
    for (final ch in split.chapters)
      ParsedBookChapter(
        title: ch.title,
        text: ch.text,
        volumeName: ch.volumeName,
      ),
  ];
  final (cleanedTitle, cleanedAuthor) = splitTitleAndAuthor(fileTitle, '');
  return ParsedImportedBook(
    title: cleanedTitle,
    author: cleanedAuthor,
    format: 'txt',
    chapters: chapters,
    normalizedTxtSource: normalized,
    tocRuleId: split.ruleId,
    tocRuleName: split.ruleName,
    tocRulePattern: split.rulePattern,
  );
}

/// 从原始书名与作者中智能拆分出干净的书名和作者名。
(String, String) splitTitleAndAuthor(String rawTitle, [String rawAuthor = '']) {
  var title = rawTitle.trim();
  var author = rawAuthor.trim();

  if (author.isEmpty || author == '未知作者') {
    final authorMatch = RegExp(
      r'[（(\[【]?\s*作者\s*[:：\s]+\s*([^）)\]】\s]+)[）)\]】]?',
    ).firstMatch(title);
    if (authorMatch != null) {
      author = authorMatch.group(1)?.trim() ?? '';
      title = title.replaceRange(authorMatch.start, authorMatch.end, '').trim();
    } else {
      final byMatch = RegExp(
        r'[（(\[【]?\s*by\s*[:：\s]+\s*([^）)\]】\s]+)[）)\]】]?',
        caseSensitive: false,
      ).firstMatch(title);
      if (byMatch != null) {
        author = byMatch.group(1)?.trim() ?? '';
        title = title.replaceRange(byMatch.start, byMatch.end, '').trim();
      }
    }
  }

  title = title
      .replaceAll(
        RegExp(
          r'[（(\[【]\s*(?:精校版?|校对版?|全本|全集|完结|完本|精修版?|无错版?|未删节|未删减|手打|更新|排版|精编)[^）)\]】]*[）)\]】]',
        ),
        '',
      )
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  title = title.replaceAll(RegExp(r'^[_\-—\s,，:：]+|[_\-—\s,，:：]+$'), '').trim();
  author = author
      .replaceAll(RegExp(r'^(?:作者|by)[:：\s]*', caseSensitive: false), '')
      .trim();

  if (title.isEmpty) title = rawTitle.trim();
  return (title, author);
}

ParsedImportedBook _parseEpub(String fileTitle, Uint8List bytes) {
  _checkEpubZipLimits(bytes);
  final archive = ZipDecoder().decodeBytes(bytes, verify: true);
  final resources = <String, Uint8List>{};
  for (final entry in archive) {
    if (!entry.isFile) continue;
    if (!isReaderEpubResourcePath(entry.name) ||
        resources.containsKey(entry.name)) {
      throw const FormatException(
        'Đường dẫn tài nguyên EPUB không hợp lệ hoặc bị trùng',
      );
    }
    if (entry.size > _maxBookFileBytes) {
      throw const FormatException('Một tài nguyên EPUB vượt quá 32MB');
    }
    resources[entry.name] = entry.content;
  }
  final containerBytes = resources['META-INF/container.xml'];
  if (containerBytes == null) {
    throw const FormatException('EPUB thiếu META-INF/container.xml');
  }
  final container = XmlDocument.parse(_decodeXmlBytes(containerBytes));
  final rootfile = _firstElement(container, 'rootfile');
  final opfPath = rootfile?.getAttribute('full-path');
  if (opfPath == null || opfPath.trim().isEmpty) {
    throw const FormatException('Tệp mục lục EPUB không hợp lệ');
  }
  final normalizedOpfPath = _resolveArchiveHref('', opfPath);
  final opfBytes = resources[normalizedOpfPath];
  if (opfBytes == null)
    throw const FormatException('File mục lục EPUB không tồn tại');
  final opf = XmlDocument.parse(_decodeXmlBytes(opfBytes));
  final elements = opf.rootElement.descendants.whereType<XmlElement>().toList();
  final title = elements
      .where((e) => e.localName == 'title')
      .map((e) => e.innerText.trim())
      .firstWhere((value) => value.isNotEmpty, orElse: () => fileTitle);
  final author = elements
      .where((e) => e.localName == 'creator')
      .map((e) => e.innerText.trim())
      .firstWhere((value) => value.isNotEmpty, orElse: () => '');
  final manifest =
      <String, ({String href, String mediaType, Set<String> properties})>{};
  for (final element in elements.where((e) => e.localName == 'item')) {
    final id = element.getAttribute('id');
    final href = element.getAttribute('href');
    if (id == null || href == null || id.isEmpty || href.isEmpty) continue;
    manifest[id] = (
      href: href,
      mediaType: element.getAttribute('media-type') ?? '',
      properties: _propertyTokens(element.getAttribute('properties')),
    );
  }
  final baseDirectory = normalizedOpfPath.contains('/')
      ? normalizedOpfPath.substring(0, normalizedOpfPath.lastIndexOf('/'))
      : '';
  final cover = _extractEpubCover(elements, manifest, baseDirectory, archive);
  final chapters = <ParsedBookChapter>[];
  final sections = <ParsedReaderEpubSection>[];
  final spine = elements.where((e) => e.localName == 'itemref').toList();
  for (var spineIndex = 0; spineIndex < spine.length; spineIndex++) {
    final idref = spine[spineIndex].getAttribute('idref');
    final item = idref == null ? null : manifest[idref];
    if (item == null)
      throw const FormatException(
        'Tài nguyên được spine EPUB tham chiếu không tồn tại',
      );
    if (!(item.mediaType.contains('xhtml') ||
        item.mediaType.contains('html') ||
        item.mediaType == 'image/svg+xml')) {
      throw FormatException(
        'Định dạng chương spine EPUB tạm thời chưa hỗ trợ: ${item.mediaType}',
      );
    }
    final path = _resolveArchiveHref(baseDirectory, item.href);
    final contentBytes = resources[path];
    if (path.isEmpty || contentBytes == null) {
      throw const FormatException(
        'Tệp chương spine EPUB không tồn tại hoặc đường dẫn không hợp lệ',
      );
    }
    final source = _decodeXmlBytes(contentBytes);
    final document = html_parser.parse(source, generateSpans: true);
    final body = document.body;
    if (body == null)
      throw const FormatException('Chương EPUB thiếu tài liệu nội dung chính');
    final heading =
        body.querySelector('h1, h2, h3, h4, h5, h6')?.text.trim() ?? '';
    // Filter canonical navigation text without changing the retained DOM bytes.
    for (final hidden in body.querySelectorAll('nav')) {
      hidden.remove();
    }
    final legacy = parseChapterContent(source, parsedBody: body);
    final content = parseChapterContent(
      source,
      parsedBody: body,
      imageUrlResolver: (raw) => readerEpubImageUrl(path, raw),
    );
    final chapterTitle = heading.isEmpty
        ? 'Chương ${chapters.length + 1}'
        : heading;
    final cache = content.toCacheText();
    // Every supported spine occurrence owns a chapter, even an image-only or
    // zero-text DOM page. Historical omitted pages cannot be guessed back in.
    chapters.add(ParsedBookChapter(title: chapterTitle, text: cache));
    sections.add(
      ParsedReaderEpubSection(
        idref: idref!,
        spineIndex: spineIndex,
        path: path,
        title: chapterTitle,
        mediaType: item.mediaType,
        sourceHash: readerEpubSourceHash(contentBytes),
        canonicalHash: readerEpubCanonicalHash(cache),
        legacyCanonicalHash:
            legacy.isEmpty ||
                heading.isNotEmpty &&
                    legacy.withoutLeadingTitle(heading).isEmpty
            ? null
            : readerEpubCanonicalHash(legacy.toCacheText()),
      ),
    );
  }
  if (chapters.isEmpty)
    throw const FormatException('Trong EPUB không có chương đọc được');
  return ParsedImportedBook(
    title: title,
    author: author,
    format: 'epub',
    cover: cover,
    chapters: chapters,
    epub: ParsedReaderEpubPublication(
      sourceHash: readerEpubSourceHash(bytes),
      resources: resources,
      sections: sections,
    ),
  );
}

// ---------------------------------------------------------------------------
// EPUB cover extraction.
//
// The discovery order mirrors Legado's `EpubPackageParser.findCoverHref()`:
// declared artwork first, guesswork last, and the guesswork never degrades into
// "the first image in the manifest".
// ---------------------------------------------------------------------------

final _coverReferencePattern = RegExp(
  '''(?:src|href)\\s*=\\s*["']([^"']+)["']''',
  caseSensitive: false,
);
final _coverCssUrlPattern = RegExp(
  '''url\\(\\s*["']?([^"')]+)["']?\\s*\\)''',
  caseSensitive: false,
);
final _svgPattern = RegExp(r'<svg[\s>]', caseSensitive: false);

Set<String> _propertyTokens(String? value) {
  if (value == null) return const {};
  return value
      .split(RegExp(r'\s+'))
      .map((token) => token.trim().toLowerCase())
      .where((token) => token.isNotEmpty)
      .toSet();
}

bool _isImageMediaType(String mediaType) =>
    mediaType.trim().toLowerCase().startsWith('image/');

bool _isCoverDocumentMediaType(String mediaType) {
  final value = mediaType.split(';').first.trim().toLowerCase();
  return value == 'application/xhtml+xml' ||
      value == 'text/html' ||
      value == 'image/svg+xml';
}

/// Best-effort cover lookup: a damaged or unsupported artwork leaves the book
/// without a cover instead of failing the import.
ParsedBookCover? _extractEpubCover(
  List<XmlElement> opfElements,
  Map<String, ({String href, String mediaType, Set<String> properties})>
  manifest,
  String baseDirectory,
  Archive archive,
) {
  try {
    final href = _findCoverHref(opfElements, manifest, baseDirectory, archive);
    if (href == null) return null;
    return _loadCoverArtwork(href, baseDirectory, archive);
  } catch (_) {
    return null;
  }
}

String? _findCoverHref(
  List<XmlElement> opfElements,
  Map<String, ({String href, String mediaType, Set<String> properties})>
  manifest,
  String baseDirectory,
  Archive archive,
) {
  /// Accepts a manifest id as well as a resource path: producers write both
  /// into `<meta name="cover" content="..."/>`. A manifest href is already an
  /// archive path, so it is tried before resolving against the OPF folder.
  String? candidate(String? rawValue) {
    final value = rawValue?.trim() ?? '';
    if (value.isEmpty) return null;
    final byId = manifest[value.startsWith('#') ? value.substring(1) : value];
    if (byId != null) {
      final path = _resolveArchiveHref(baseDirectory, byId.href);
      if (path.isNotEmpty && archive.findFile(path) != null) return path;
    }
    if (value.startsWith('#')) return null;
    for (final path in [
      _resolveArchiveHref('', value),
      _resolveArchiveHref(baseDirectory, value),
    ]) {
      if (path.isNotEmpty && archive.findFile(path) != null) return path;
    }
    return null;
  }

  bool hinted(String id, String href) =>
      _coverHintPattern.hasMatch(id) || _coverHintPattern.hasMatch(href);

  // EPUB 3 marks the manifest item itself.
  for (final item in manifest.values) {
    if (!item.properties.contains('cover-image')) continue;
    final found = candidate(item.href);
    if (found != null) return found;
  }

  // Some producers declare it in metadata instead, optionally refining an id.
  for (final meta in opfElements.where((e) => e.localName == 'meta')) {
    final property = meta.getAttribute('property')?.trim().toLowerCase();
    if (property != 'cover-image') continue;
    final text = meta.innerText.trim();
    final found =
        candidate(meta.getAttribute('refines')) ??
        candidate(text.isNotEmpty ? text : meta.getAttribute('content'));
    if (found != null) return found;
  }

  // EPUB 2 uses `<meta name="cover" content="manifest-id">`, and a number of
  // files put a relative resource path there instead.
  for (final meta in opfElements.where((e) => e.localName == 'meta')) {
    final name = meta.getAttribute('name')?.trim().toLowerCase();
    if (name != 'cover') continue;
    final found = candidate(meta.getAttribute('content'));
    if (found != null) return found;
    // Only the first such entry is trusted; later ones are the kind of noise
    // that would otherwise resurrect an unrelated title page.
    break;
  }

  // EPUB 2 commonly points at a cover document through guide. Kept behind the
  // explicit declarations because guide may hold a presentation-only title
  // page rather than the artwork.
  for (final reference in opfElements.where(
    (e) => e.localName == 'reference',
  )) {
    final type = reference.getAttribute('type')?.trim().toLowerCase();
    if (type != 'cover') continue;
    final found = candidate(reference.getAttribute('href'));
    if (found != null) return found;
    break;
  }

  // Packages omitting both declarations: limit the guesswork to resources whose
  // id or path actually carries a cover hint.
  for (final entry in manifest.entries) {
    final item = entry.value;
    if (!_isImageMediaType(item.mediaType)) continue;
    if (!hinted(entry.key, item.href)) continue;
    final found = candidate(item.href);
    if (found != null) return found;
  }
  for (final entry in manifest.entries) {
    final item = entry.value;
    if (!_isCoverDocumentMediaType(item.mediaType)) continue;
    if (!hinted(entry.key, item.href)) continue;
    final found = candidate(item.href);
    if (found != null) return found;
  }
  return null;
}

/// Reads the artwork and returns it in the stored shape. Raster images are
/// re-encoded; a cover document that only wraps the real artwork is followed one
/// level, which is what keeps SVG/XHTML covers from drawing blank.
ParsedBookCover? _loadCoverArtwork(
  String href,
  String baseDirectory,
  Archive archive,
) {
  final bytes = _readCoverBytes(href, archive);
  if (bytes == null) return null;
  final raster = _encodeRasterCover(bytes);
  if (raster != null) return raster;
  final directory = href.contains('/')
      ? href.substring(0, href.lastIndexOf('/'))
      : baseDirectory;
  for (final reference in _coverReferences(bytes)) {
    final path = _resolveArchiveHref(directory, reference);
    if (path.isEmpty || path == href) continue;
    final nested = _readCoverBytes(path, archive);
    if (nested == null) continue;
    final image = _encodeRasterCover(nested);
    if (image != null) return image;
  }
  if (_looksLikeSvg(bytes)) {
    return ParsedBookCover(bytes: bytes, extension: 'svg');
  }
  return null;
}

Uint8List? _readCoverBytes(String path, Archive archive) {
  final file = archive.findFile(path);
  if (file == null) return null;
  final content = file.content;
  if (content.isEmpty || content.length > _maxCoverResourceBytes) return null;
  return content;
}

String? _rasterFormat(Uint8List bytes) {
  if (_startsWithBytes(bytes, const [0x89, 0x50, 0x4e, 0x47])) return 'png';
  if (_startsWithBytes(bytes, const [0xff, 0xd8, 0xff])) return 'jpg';
  if (_startsWithBytes(bytes, const [0x47, 0x49, 0x46, 0x38])) return 'gif';
  if (_startsWithBytes(bytes, const [0x52, 0x49, 0x46, 0x46]) &&
      _startsWithBytes(bytes, const [0x57, 0x45, 0x42, 0x50], 8)) {
    return 'webp';
  }
  return null;
}

bool _startsWithBytes(Uint8List bytes, List<int> magic, [int offset = 0]) {
  if (bytes.length < offset + magic.length) return false;
  for (var index = 0; index < magic.length; index++) {
    if (bytes[offset + index] != magic[index]) return false;
  }
  return true;
}

/// Re-encodes raster artwork, or returns null when the payload is not a bitmap.
/// The format comes from the magic number rather than the declared media type —
/// the same last gate Legado applies before storing a cover.
ParsedBookCover? _encodeRasterCover(Uint8List bytes) {
  if (_rasterFormat(bytes) == null) return null;
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return null;
  final wide = decoded.width >= decoded.height;
  final scaled =
      decoded.width > _maxCoverImageEdge || decoded.height > _maxCoverImageEdge
      ? img.copyResize(
          decoded,
          width: wide ? _maxCoverImageEdge : null,
          height: wide ? null : _maxCoverImageEdge,
        )
      : decoded;
  if (_hasTransparentPixel(scaled)) {
    return ParsedBookCover(bytes: img.encodePng(scaled), extension: 'png');
  }
  return ParsedBookCover(
    bytes: img.encodeJpg(scaled, quality: _coverJpegQuality),
    extension: 'jpg',
  );
}

/// Bounded alpha scan: artwork without real transparency is stored as JPEG,
/// which is what keeps the private directory small. The cap mirrors the scan
/// limit Legado applies before choosing between the two.
bool _hasTransparentPixel(img.Image image) {
  if (image.numChannels != 4 && image.numChannels != 2) return false;
  final total = image.width * image.height;
  if (total <= 0) return false;
  final step = total <= _maxCoverAlphaScanPixels
      ? 1
      : (total / _maxCoverAlphaScanPixels).ceil();
  for (var index = 0; index < total; index += step) {
    if (image.getPixel(index % image.width, index ~/ image.width).a < 255) {
      return true;
    }
  }
  return false;
}

/// Resource references a cover document may wrap the real artwork in.
Iterable<String> _coverReferences(Uint8List bytes) sync* {
  if (bytes.length > _maxCoverDocumentBytes) return;
  final source = _decodeXmlBytes(bytes);
  for (final pattern in [_coverReferencePattern, _coverCssUrlPattern]) {
    for (final match in pattern.allMatches(source)) {
      final value = match.group(1);
      if (value != null && value.isNotEmpty) yield value;
    }
  }
}

bool _looksLikeSvg(Uint8List bytes) {
  if (bytes.length > _maxCoverDocumentBytes) return false;
  final head = bytes.length <= 2048 ? bytes : bytes.sublist(0, 2048);
  return _svgPattern.hasMatch(_decodeXmlBytes(head));
}

XmlElement? _firstElement(XmlDocument document, String localName) {
  for (final element
      in document.rootElement.descendants.whereType<XmlElement>()) {
    if (element.localName == localName) return element;
  }
  return null;
}

void _checkEpubZipLimits(Uint8List bytes) {
  if (bytes.length < 22)
    throw const FormatException('Tệp EPUB không phải ZIP hợp lệ');
  final view = ByteData.sublistView(bytes);
  final minOffset = max(0, bytes.length - 65557);
  var endOffset = -1;
  for (var offset = bytes.length - 22; offset >= minOffset; offset--) {
    if (view.getUint32(offset, Endian.little) == 0x06054b50) {
      endOffset = offset;
      break;
    }
  }
  if (endOffset < 0) throw const FormatException('Mục lục ZIP EPUB bị hỏng');
  final entries = view.getUint16(endOffset + 10, Endian.little);
  final directorySize = view.getUint32(endOffset + 12, Endian.little);
  final directoryOffset = view.getUint32(endOffset + 16, Endian.little);
  if (entries == 0xffff ||
      directorySize == 0xffffffff ||
      directoryOffset == 0xffffffff) {
    throw const FormatException('Tạm thời không hỗ trợ EPUB định dạng ZIP64');
  }
  if (entries > _maxEpubEntries ||
      directoryOffset + directorySize > endOffset) {
    throw const FormatException('Mục lục EPUB vượt phạm vi hỗ trợ');
  }
  var offset = directoryOffset;
  var expandedBytes = 0;
  for (var index = 0; index < entries; index++) {
    if (offset + 46 > bytes.length ||
        view.getUint32(offset, Endian.little) != 0x02014b50) {
      throw const FormatException('Mục trong mục lục ZIP EPUB bị hỏng');
    }
    final compressed = view.getUint32(offset + 20, Endian.little);
    final expanded = view.getUint32(offset + 24, Endian.little);
    final nameLength = view.getUint16(offset + 28, Endian.little);
    final extraLength = view.getUint16(offset + 30, Endian.little);
    final commentLength = view.getUint16(offset + 32, Endian.little);
    if (compressed == 0xffffffff || expanded == 0xffffffff) {
      throw const FormatException('Tạm thời không hỗ trợ EPUB định dạng ZIP64');
    }
    if (compressed == 0 && expanded > 0 ||
        compressed > 0 && expanded / compressed > 1000) {
      throw const FormatException('Tỷ lệ nén EPUB bất thường');
    }
    expandedBytes += expanded;
    if (expandedBytes > _maxExpandedEpubBytes) {
      throw const FormatException('EPUB sau giải nén vượt quá 64 MB');
    }
    offset += 46 + nameLength + extraLength + commentLength;
    if (offset > directoryOffset + directorySize) {
      throw const FormatException('Mục trong mục lục ZIP EPUB vượt giới hạn');
    }
  }
}

String _resolveArchiveHref(String baseDirectory, String href) =>
    resolveReaderEpubArchiveHref(baseDirectory, href);

String _decodeXmlBytes(List<int> bytes) => decodeReaderEpubText(bytes);

String _decodeText(Uint8List bytes) => _decodeXmlBytes(bytes);

String _fileTitle(String fileName) {
  final leaf = fileName.replaceAll('\\', '/').split('/').last;
  final dot = leaf.lastIndexOf('.');
  final name = (dot > 0 ? leaf.substring(0, dot) : leaf).trim();
  return name.isEmpty ? 'Sách chưa đặt tên' : name;
}
