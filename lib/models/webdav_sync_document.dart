import 'dart:convert';
import 'dart:typed_data';

import '../services/reader_bookmark_store.dart';
import '../services/reader_underline_store.dart';
import '../services/shelf_store.dart';
import 'backup_extras.dart';
import 'library_backup.dart';
import 'reader_marks_backup.dart';
import 'shelf_identity.dart';

/// Bookmarks/progress use the portable backup allowlist. Shelf removals carry
/// tombstones so an offline device cannot resurrect a removed favourite.
class WebDavSyncDocument {
  WebDavSyncDocument(this.backup, [Map<String, int>? removedShelf])
    : removedShelf = Map.of(removedShelf ?? const {});
  final LibraryBackup backup;
  final Map<String, int> removedShelf;

  Uint8List encode() {
    if (removedShelf.length > 10000) {
      throw const FormatException('Bản ghi gỡ bỏ vượt quá 10000 mục');
    }
    return Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'format': 'fqapp.webdav-sync',
          'version': 1,
          'backup': jsonDecode(utf8.decode(backup.encode())),
          'removedShelf': removedShelf,
        }),
      ),
    );
  }

  factory WebDavSyncDocument.decode(Uint8List bytes) {
    if (bytes.length > 20 * 1024 * 1024) {
      throw const FormatException('Tệp đồng bộ vượt quá 20 MB (DAV_SIZE)');
    }
    dynamic decoded;
    try {
      var text = utf8.decode(bytes);
      if (text.startsWith('\uFEFF')) text = text.substring(1);
      decoded = jsonDecode(text);
    } on FormatException {
      throw const FormatException(
        'Tệp đồng bộ không phải JSON UTF-8 hoàn chỉnh (DAV_JSON)',
      );
    }
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException(
        'Nút gốc của tệp đồng bộ phải là đối tượng JSON (DAV_ROOT)',
      );
    }
    final raw = decoded;
    // A portable backup placed at the sync path is a known, validated legacy
    // representation; do not confuse it with an arbitrary JSON object.
    if (raw['format'] == 'fqapp.library-backup') {
      return WebDavSyncDocument(LibraryBackup.decode(bytes));
    }
    try {
      if (raw['format'] != 'fqapp.webdav-sync' || raw['version'] != 1) {
        throw const FormatException(
          'Không phải tệp đồng bộ FQApp tương thích (DAV_FORMAT)',
        );
      }
      if (raw['backup'] is! Map<String, dynamic>) {
        throw const FormatException(
          'Tệp đồng bộ thiếu đối tượng sao lưu kệ sách (DAV_BACKUP)',
        );
      }
      final rawRemoved = raw['removedShelf'];
      if (rawRemoved != null && rawRemoved is! Map<String, dynamic>) {
        throw const FormatException(
          'Bản ghi loại bỏ khỏi kệ sách phải là đối tượng (DAV_REMOVED)',
        );
      }
      final removed = rawRemoved as Map<String, dynamic>? ?? const {};
      if (removed.length > 10000)
        throw const FormatException('Quá nhiều bản ghi gỡ bỏ');
      final tombstones = <String, int>{};
      for (final entry in removed.entries) {
        if (!entry.key.startsWith(ShelfIdentity.storagePrefix) ||
            ShelfIdentity.parseContentKey(
                  entry.key.substring(ShelfIdentity.storagePrefix.length),
                ) ==
                null ||
            entry.value is! int ||
            entry.value < 0 ||
            entry.value > 8640000000000000) {
          throw const FormatException('Bản ghi xóa khỏi kệ sách không hợp lệ');
        }
        tombstones[entry.key] = entry.value as int;
      }
      return WebDavSyncDocument(
        LibraryBackup.decode(
          Uint8List.fromList(utf8.encode(jsonEncode(raw['backup']))),
        ),
        tombstones,
      );
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('Định dạng tệp đồng bộ WebDAV không hợp lệ');
    }
  }

  WebDavSyncDocument merge(WebDavSyncDocument other) {
    final removed = Map.of(removedShelf);
    for (final entry in other.removedShelf.entries) {
      if (entry.value > (removed[entry.key] ?? -1)) {
        removed[entry.key] = entry.value;
      }
    }
    final shelf = <String, ShelfRecord>{};
    for (final record in [...backup.shelf, ...other.backup.shelf]) {
      final key = ShelfStore.keyOf(record.item);
      final time = record.addedAt.millisecondsSinceEpoch;
      if (time <= (removed[key] ?? -1)) continue;
      if (time > (shelf[key]?.addedAt.millisecondsSinceEpoch ?? -1)) {
        shelf[key] = record;
      }
    }
    final history = <String, Map<String, dynamic>>{};
    for (final record in [...backup.history, ...other.backup.history]) {
      final key = LibraryBackup.historyIdentity(record);
      final previous = history[key];
      final time = (record['time'] as int?) ?? 0;
      final oldTime = (previous?['time'] as int?) ?? 0;
      if (previous == null ||
          time > oldTime ||
          (time == oldTime &&
              jsonEncode(record).compareTo(jsonEncode(previous)) > 0)) {
        history[key] = record;
      }
    }
    final watched = <String, Map<String, int>>{};
    for (final source in [backup.watched, other.backup.watched]) {
      for (final entry in source.entries) {
        final target = watched.putIfAbsent(entry.key, () => {});
        for (final episode in entry.value.entries) {
          if (episode.value > (target[episode.key] ?? -1)) {
            target[episode.key] = episode.value;
          }
        }
      }
    }
    final mergedGroups = _mergeGroups(backup.groups, other.backup.groups);
    final mergedMarks = _mergeReadingMarks(
      backup.readingMarks,
      other.backup.readingMarks,
    );
    final mergedStats = ReadingStatsBackup.merge(
      backup.readingStats,
      other.backup.readingStats,
    );
    final mergedReplacements = TextReplacementsBackup.merge(
      backup.textReplacements,
      other.backup.textReplacements,
    );
    final mergedThemes = ThemeBackup.merge(backup.themes, other.backup.themes);
    final mergedSettings = PortableSettingsBackup.merge(
      backup.settings,
      other.backup.settings,
    );
    return WebDavSyncDocument(
      LibraryBackup.capture(
        shelf: shelf.values.toList(),
        history: history.values.toList(),
        watched: watched,
        aiData: backup.aiData ?? other.backup.aiData,
        groups: mergedGroups,
        readingMarks: mergedMarks,
        readingStats: mergedStats.isEmpty ? null : mergedStats,
        textReplacements: mergedReplacements.isEmpty
            ? null
            : mergedReplacements,
        themes: mergedThemes.isEmpty ? null : mergedThemes,
        settings: mergedSettings.isEmpty ? null : mergedSettings,
      ),
      removed,
    );
  }

  static Map<String, dynamic> _mergeGroups(
    Map<String, dynamic> a,
    Map<String, dynamic> b,
  ) {
    if (a.isEmpty) return b;
    if (b.isEmpty) return a;
    final groups = <String, Map<String, dynamic>>{};
    final assignments = <String, Map<String, dynamic>>{};
    for (final doc in [a, b]) {
      final rawGroups = doc['groups'];
      if (rawGroups is Map) {
        for (final entry in rawGroups.entries) {
          if (entry.key is! String || entry.value is! Map) continue;
          final key = entry.key as String;
          final incoming = Map<String, dynamic>.from(entry.value as Map);
          final prev = groups[key];
          final incomingAt = (incoming['at'] as int?) ?? 0;
          final prevAt = (prev?['at'] as int?) ?? -1;
          if (prev == null || incomingAt > prevAt) {
            groups[key] = incoming;
          }
        }
      }
      final rawAssignments = doc['assignments'];
      if (rawAssignments is Map) {
        for (final entry in rawAssignments.entries) {
          if (entry.key is! String || entry.value is! Map) continue;
          final key = entry.key as String;
          final incoming = Map<String, dynamic>.from(entry.value as Map);
          final prev = assignments[key];
          final incomingAt = (incoming['at'] as int?) ?? 0;
          final prevAt = (prev?['at'] as int?) ?? -1;
          if (prev == null || incomingAt > prevAt) {
            assignments[key] = incoming;
          }
        }
      }
    }
    if (groups.isEmpty && assignments.isEmpty) return const {};
    return {'version': 1, 'groups': groups, 'assignments': assignments};
  }

  static ReaderMarksBackup? _mergeReadingMarks(
    ReaderMarksBackup? a,
    ReaderMarksBackup? b,
  ) {
    if (a == null || a.isEmpty) return b;
    if (b == null || b.isEmpty) return a;
    final bookmarks = <String, ReaderBookmark>{
      for (final item in b.bookmarks) item.key: item,
      for (final item in a.bookmarks) item.key: item,
    };
    final paragraphs = <String, ReaderUnderline>{
      for (final item in b.paragraphs) item.key: item,
      for (final item in a.paragraphs) item.key: item,
    };
    final selections = <String, ReaderRangeUnderline>{
      for (final item in b.selections) item.key: item,
      for (final item in a.selections) item.key: item,
    };
    final localBooks = <String, LocalBookMarksInfo>{
      ...b.localBooks,
      ...a.localBooks,
    };
    final merged = ReaderMarksBackup(
      bookmarks: bookmarks.values.toList(),
      paragraphs: paragraphs.values.toList(),
      selections: selections.values.toList(),
      localBooks: localBooks,
    );
    return merged.isEmpty ? null : merged;
  }
}
