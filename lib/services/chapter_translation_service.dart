import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/text_replacement_rule.dart';
import 'chapter_text_formatter.dart';
import 'text_replacement_engine.dart';

/// Bản dịch một chương: tiêu đề + các đoạn khớp 1-1 với đoạn đầu vào.
class ChapterTranslation {
  const ChapterTranslation({required this.title, required this.paragraphs});

  final String title;
  final List<String> paragraphs;
}

/// Dịch chương tiếng Trung sang tiếng Việt qua endpoint Google Translate
/// không cần khóa (`translate_a/single?client=gtx`), dự phòng bằng
/// Microsoft Edge Translator khi Google chặn/giới hạn tần suất.
///
/// Đoạn không chứa ký tự Hán được giữ nguyên và không gửi đi. Các đoạn cần
/// dịch được gom thành từng request tối đa [_maxRequestChars] ký tự, nối
/// bằng dấu phân cách khó trùng; nếu kết quả tách ra lệch số đoạn thì dịch
/// lại từng đoạn riêng. Mọi lỗi (mạng, HTTP, định dạng) đều trả về null để
/// reader giữ nguyên văn, không ném exception ra ngoài.
class ChapterTranslationService {
  ChapterTranslationService({http.Client? client})
    : _client = client ?? http.Client(),
      _ownsClient = client == null;

  static final instance = ChapterTranslationService();

  static const _maxRequestChars = 1800;
  static const _separator = '\n@@@\n';
  static const _timeout = Duration(seconds: 15);
  static const _userAgent =
      'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36';

  static final _hanPattern = RegExp(
    '[\u3400-\u4DBF\u4E00-\u9FFF\uF900-\uFAFF]',
  );

  final http.Client _client;
  final bool _ownsClient;

  String? _edgeToken;
  DateTime? _edgeTokenExpiry;

  void close() {
    if (_ownsClient) _client.close();
  }

  static bool hasHan(String text) => _hanPattern.hasMatch(text);

  /// Dịch [title] và [paragraphs]; kết quả giữ nguyên số đoạn đầu vào.
  /// Trả về null khi dịch thất bại (đã thử lại tối đa 2 lần với lỗi
  /// mạng/5xx). Không có ký tự Hán nào thì trả lại nguyên văn.
  Future<ChapterTranslation?> translate({
    required String title,
    required List<String> paragraphs,
  }) async {
    // Mỗi việc dịch là một mảnh văn bản thuộc về tiêu đề (index -1) hoặc
    // một đoạn; đoạn dài hơn giới hạn request bị cắt theo câu thành nhiều
    // mảnh rồi ghép lại sau.
    final pieces = <({int index, String text})>[];
    void addPieces(int index, String text) {
      if (!hasHan(text)) return;
      for (final chunk in _splitLong(text)) {
        pieces.add((index: index, text: chunk));
      }
    }

    addPieces(-1, title);
    for (var i = 0; i < paragraphs.length; i++) {
      addPieces(i, paragraphs[i]);
    }
    if (pieces.isEmpty) {
      return ChapterTranslation(title: title, paragraphs: paragraphs);
    }

    final translatedPieces = List<String?>.filled(pieces.length, null);
    var start = 0;
    while (start < pieces.length) {
      var end = start;
      var length = pieces[start].text.length;
      while (end + 1 < pieces.length &&
          length + _separator.length + pieces[end + 1].text.length <=
              _maxRequestChars) {
        end++;
        length += _separator.length + pieces[end].text.length;
      }
      final batch = pieces.sublist(start, end + 1);
      final joined = batch.map((piece) => piece.text).join(_separator);
      final result = await _translateText(joined);
      if (result == null) return null;
      final parts = result.split('@@@');
      if (parts.length == batch.length) {
        for (var i = 0; i < batch.length; i++) {
          translatedPieces[start + i] = parts[i].trim();
        }
      } else {
        // Dấu phân cách bị máy dịch nuốt hoặc nhân đôi: dịch từng mảnh
        // riêng để số đoạn đầu ra vẫn khớp 1-1.
        for (var i = 0; i < batch.length; i++) {
          final single = await _translateText(batch[i].text);
          if (single == null) return null;
          translatedPieces[start + i] = single.trim();
        }
      }
      start = end + 1;
    }

    final outParagraphs = List<String>.of(paragraphs);
    var outTitle = title;
    final assembled = <int, String>{};
    for (var i = 0; i < pieces.length; i++) {
      final index = pieces[i].index;
      final text = translatedPieces[i]!;
      final previous = assembled[index];
      assembled[index] = previous == null || previous.isEmpty
          ? text
          : (previous.endsWith(' ') || text.startsWith(' ')
                ? '$previous$text'
                : '$previous $text');
    }
    assembled.forEach((index, text) {
      if (index < 0) {
        outTitle = text;
      } else {
        outParagraphs[index] = text;
      }
    });
    return ChapterTranslation(title: outTitle, paragraphs: outParagraphs);
  }

  /// Cắt văn bản dài thành các mảnh không quá [_maxRequestChars] ký tự,
  /// ưu tiên cắt tại cuối câu (。！？… hoặc xuống dòng).
  static List<String> _splitLong(String text) {
    if (text.length <= _maxRequestChars) return [text];
    final sentences = <String>[];
    final buffer = StringBuffer();
    for (var i = 0; i < text.length; i++) {
      final char = text[i];
      buffer.write(char);
      if ('。！？…\n'.contains(char)) {
        // Nuốt luôn dấu đóng ngoặc/trích dẫn ngay sau cuối câu.
        while (i + 1 < text.length && '”」』'.contains(text[i + 1])) {
          buffer.write(text[++i]);
        }
        sentences.add(buffer.toString());
        buffer.clear();
      }
    }
    if (buffer.isNotEmpty) sentences.add(buffer.toString());

    final chunks = <String>[];
    var current = StringBuffer();
    void flush() {
      if (current.isNotEmpty) {
        chunks.add(current.toString());
        current = StringBuffer();
      }
    }

    for (final sentence in sentences) {
      if (sentence.length > _maxRequestChars) {
        flush();
        for (var i = 0; i < sentence.length; i += _maxRequestChars) {
          final end = i + _maxRequestChars > sentence.length
              ? sentence.length
              : i + _maxRequestChars;
          chunks.add(sentence.substring(i, end));
        }
        continue;
      }
      if (current.length + sentence.length > _maxRequestChars) flush();
      current.write(sentence);
    }
    flush();
    return chunks;
  }

  /// Một request dịch: thử Google trước, Google chặn (429) hoặc lỗi thì
  /// chuyển sang Microsoft Edge Translator. Trả về null nếu cả hai thất bại.
  Future<String?> _translateText(String text) async {
    return await _translateViaGoogle(text) ?? _translateViaEdge(text);
  }

  /// Google Translate `gtx`; thử lại tối đa 2 lần khi lỗi mạng/5xx.
  /// Gặp 429 (giới hạn tần suất) thì bỏ ngay để chuyển nhà cung cấp dự
  /// phòng, không chờ retry vô ích.
  Future<String?> _translateViaGoogle(String text) async {
    final uri = Uri.https('translate.googleapis.com', '/translate_a/single', {
      'client': 'gtx',
      'sl': 'zh-CN',
      'tl': 'vi',
      'dt': 't',
      'q': text,
    });
    for (var attempt = 0; attempt < 3; attempt++) {
      if (attempt > 0) {
        await Future<void>.delayed(Duration(milliseconds: 400 * attempt));
      }
      try {
        final response = await _client
            .get(
              uri,
              headers: const {
                'User-Agent': _userAgent,
                'Accept': 'application/json',
              },
            )
            .timeout(_timeout);
        if (response.statusCode == 200) {
          return _parseResponse(response.body);
        }
        if (response.statusCode == 429 || response.statusCode < 500) {
          return null;
        }
      } on TimeoutException {
        // Hết thời gian chờ: coi như lỗi mạng, thử lại.
      } on http.ClientException {
        // Lỗi kết nối: thử lại.
      } on FormatException {
        return null;
      }
    }
    return null;
  }

  /// Phản hồi là JSON lồng nhau: phần tử [0] là mảng các đoạn
  /// `[bản dịch, nguyên văn, ...]`; nối các phần tử [0] lại với nhau.
  static String? _parseResponse(String body) {
    final decoded = jsonDecode(body);
    if (decoded is! List || decoded.isEmpty || decoded[0] is! List) {
      return null;
    }
    final buffer = StringBuffer();
    for (final segment in decoded[0] as List) {
      if (segment is List && segment.isNotEmpty && segment[0] is String) {
        buffer.write(segment[0] as String);
      }
    }
    final result = buffer.toString();
    return result.isEmpty ? null : result;
  }

  /// Microsoft Edge Translator (dự phòng): lấy token JWT miễn phí từ
  /// `edge.microsoft.com/translate/auth` rồi POST tới
  /// `api-edge.cognitive.microsofttranslator.com`. Token dùng lại trong
  /// 8 phút; lỗi 401 thì xoá token và thử lại một lần với token mới.
  Future<String?> _translateViaEdge(String text) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      final token = await _fetchEdgeToken();
      if (token == null) return null;
      try {
        final response = await _client
            .post(
              Uri.https(
                'api-edge.cognitive.microsofttranslator.com',
                '/translate',
                {'api-version': '3.0', 'from': 'zh-Hans', 'to': 'vi'},
              ),
              headers: {
                'Authorization': 'Bearer $token',
                'Content-Type': 'application/json',
                'User-Agent': _userAgent,
              },
              body: jsonEncode([
                {'Text': text},
              ]),
            )
            .timeout(_timeout);
        if (response.statusCode == 401) {
          _edgeToken = null;
          _edgeTokenExpiry = null;
          continue;
        }
        if (response.statusCode != 200) return null;
        final decoded = jsonDecode(response.body);
        if (decoded is List && decoded.isNotEmpty) {
          final translations = (decoded[0] as Map)['translations'];
          if (translations is List && translations.isNotEmpty) {
            final translated = (translations[0] as Map)['text'];
            if (translated is String && translated.isNotEmpty) {
              return translated;
            }
          }
        }
        return null;
      } on TimeoutException {
        // Hết thời gian chờ: thử lại một lần.
      } on http.ClientException {
        // Lỗi kết nối: thử lại một lần.
      } on FormatException {
        return null;
      }
    }
    return null;
  }

  Future<String?> _fetchEdgeToken() async {
    final expiry = _edgeTokenExpiry;
    if (_edgeToken != null &&
        expiry != null &&
        DateTime.now().isBefore(expiry)) {
      return _edgeToken;
    }
    try {
      final response = await _client
          .get(
            Uri.https('edge.microsoft.com', '/translate/auth'),
            headers: const {'User-Agent': _userAgent},
          )
          .timeout(_timeout);
      if (response.statusCode != 200 || response.body.isEmpty) return null;
      _edgeToken = response.body.trim();
      _edgeTokenExpiry = DateTime.now().add(const Duration(minutes: 8));
      return _edgeToken;
    } on TimeoutException {
      return null;
    } on http.ClientException {
      return null;
    }
  }
}

/// Ghép bản dịch lên kết quả compose hiện tại (gốc → hiệu đính AI):
/// thay text từng đoạn theo đúng thứ tự [ChapterParagraph], giữ
/// `paraIndex`/`startMs`, xoá inline span của đoạn đã dịch và nối
/// paragraphMaps bằng map toàn đoạn (mỗi vị trí hiển thị map về toàn bộ
/// đoạn nguồn tương ứng). Số đoạn lệch nhau thì trả nguyên [base].
TextReplacementResult composeChapterTranslation(
  TextReplacementResult base,
  ChapterTranslation translation, {
  required String originalTitle,
}) {
  final paragraphCount = base.content.blocks
      .whereType<ChapterParagraph>()
      .length;
  if (translation.paragraphs.length != paragraphCount) return base;

  final blocks = <ChapterBlock>[];
  final maps = <int, TextOffsetMap>{...base.paragraphMaps};
  var paragraphIndex = 0;
  for (var i = 0; i < base.content.blocks.length; i++) {
    final block = base.content.blocks[i];
    if (block is! ChapterParagraph) {
      blocks.add(block);
      continue;
    }
    final translated = translation.paragraphs[paragraphIndex++];
    if (translated == block.text) {
      blocks.add(block);
      continue;
    }
    maps[i] =
        (base.paragraphMaps[i] ?? TextOffsetMap.identity(block.text.length))
            .followedBy(
              TextOffsetMap.fromSegments(block.text.length, translated.length, [
                (
                  start: 0,
                  end: block.text.length,
                  outputStart: 0,
                  outputEnd: translated.length,
                ),
              ]),
            );
    blocks.add(
      ChapterParagraph(
        translated,
        paraIndex: block.paraIndex,
        startMs: block.startMs,
        isImageCaption: block.isImageCaption,
      ),
    );
  }

  final titleMap = translation.title == originalTitle
      ? base.titleMap
      : (base.titleMap ?? TextOffsetMap.identity(originalTitle.length))
            .followedBy(
              TextOffsetMap.fromSegments(
                originalTitle.length,
                translation.title.length,
                [
                  (
                    start: 0,
                    end: originalTitle.length,
                    outputStart: 0,
                    outputEnd: translation.title.length,
                  ),
                ],
              ),
            );

  return TextReplacementResult(
    source: base.source,
    content: ChapterContent(
      blocks: blocks,
      legacyText: base.content.legacyText,
      illustrationsChecked: base.content.illustrationsChecked,
      paragraphIdsChecked: base.content.paragraphIdsChecked,
      timelineChecked: base.content.timelineChecked,
      blockTypesChecked: base.content.blockTypesChecked,
    ),
    snapshotRevision: base.snapshotRevision,
    paragraphMaps: Map.unmodifiable(maps),
    displayTitle: translation.title,
    titleMap: titleMap,
    error: base.error,
  );
}

/// Chạy quy tắc thay thế của người dùng trên nội dung đã compose (đã dịch
/// hoặc chưa) rồi nối paragraphMaps/titleMap với map của lớp trước, để
/// thứ tự lớp là gốc → hiệu đính AI → dịch → quy tắc thay thế.
Future<TextReplacementResult> applyReplacementAfterTranslation({
  required TextReplacementResult composed,
  required String chapterTitle,
  required TextReplacementSnapshot snapshot,
  required TextReplacementEngine engine,
  TextReplacementContext? context,
}) async {
  final custom = await engine.transform(
    source: composed.content,
    chapterTitle: chapterTitle,
    snapshot: snapshot,
    context: context,
  );
  if (custom.paragraphMaps.isEmpty &&
      custom.displayTitle == null &&
      custom.error == null) {
    return composed;
  }
  final maps = <int, TextOffsetMap>{...composed.paragraphMaps};
  custom.paragraphMaps.forEach((index, map) {
    final previous = maps[index];
    maps[index] = previous == null ? map : previous.followedBy(map);
  });
  final composedTitle = composed.displayTitle ?? chapterTitle;
  final titleMap = custom.titleMap == null
      ? composed.titleMap
      : (composed.titleMap ?? TextOffsetMap.identity(composedTitle.length))
            .followedBy(custom.titleMap!);
  return TextReplacementResult(
    source: composed.source,
    content: custom.content,
    snapshotRevision: snapshot.revision,
    paragraphMaps: Map.unmodifiable(maps),
    displayTitle: custom.displayTitle ?? composed.displayTitle,
    titleMap: titleMap,
    error: custom.error ?? composed.error,
  );
}
