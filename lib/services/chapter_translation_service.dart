import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/services.dart'
    show MissingPluginException, PlatformException;
import 'package:google_mlkit_translation/google_mlkit_translation.dart';
import 'package:http/http.dart' as http;

import '../models/text_replacement_rule.dart';
import 'chapter_text_formatter.dart';
import 'text_replacement_engine.dart';

/// Engine dịch Trung→Việt: Google online (miễn phí, cần mạng lần đầu,
/// dự phòng Edge) hoặc ML Kit offline trên máy (model tải một lần
/// khoảng 30 MB, sau đó dịch không cần mạng, không cần khóa API).
enum TranslationEngine {
  google('google'),
  offline('offline');

  const TranslationEngine(this.storageKey);

  /// Giá trị lưu trong cấu hình/cache.
  final String storageKey;

  static TranslationEngine fromStorageKey(String? key) =>
      key == offline.storageKey ? offline : google;
}

/// Bản dịch một chương: tiêu đề + các đoạn khớp 1-1 với đoạn đầu vào.
class ChapterTranslation {
  const ChapterTranslation({
    required this.title,
    required this.paragraphs,
    this.engineUsed = TranslationEngine.google,
  });

  final String title;
  final List<String> paragraphs;

  /// Engine thực tế đã tạo bản dịch (offline lỗi thì fallback Google và
  /// trường này là google, để cache không ghi nhầm engine).
  final TranslationEngine engineUsed;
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
    TranslationEngine engine = TranslationEngine.google,
  }) async {
    if (engine == TranslationEngine.offline) {
      final offline = await _translateOffline(title, paragraphs);
      if (offline != null) return offline;
      // Offline chưa có model/lỗi: rơi xuống Google online bên dưới.
    }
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
  static List<String> _splitLong(String text, {int? limit}) {
    final maxChars = limit ?? _maxRequestChars;
    if (text.length <= maxChars) return [text];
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
      if (sentence.length > maxChars) {
        flush();
        for (var i = 0; i < sentence.length; i += maxChars) {
          final end = i + maxChars > sentence.length
              ? sentence.length
              : i + maxChars;
          chunks.add(sentence.substring(i, end));
        }
        continue;
      }
      if (current.length + sentence.length > maxChars) flush();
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

  // ---------------------------------------------------------------------
  // Engine offline ML Kit (zh→vi) trên máy.
  // ---------------------------------------------------------------------

  /// ML Kit chỉ có trên Android/iOS; nền tảng khác tự fallback Google.
  static bool get offlineSupported => Platform.isAndroid || Platform.isIOS;

  OnDeviceTranslator? _offlineTranslator;
  Future<bool>? _offlineReadyFuture;

  OnDeviceTranslator get _translator =>
      _offlineTranslator ??= OnDeviceTranslator(
        sourceLanguage: TranslateLanguage.chinese,
        targetLanguage: TranslateLanguage.vietnamese,
      );

  /// Lỗi tải/kiểm tra model offline gần nhất, dạng đọc được để hiển thị
  /// cho người dùng chụp màn hình chẩn đoán. Null khi chưa lỗi hoặc đã
  /// tải thành công.
  String? lastOfflineError;

  /// Diễn giải exception từ ML Kit thành thông báo tiếng Việt kèm chi
  /// tiết kỹ thuật ngắn (mã lỗi + thông điệp gốc rút gọn). Plugin trả
  /// PlatformException code 'error', message là exception gốc phía
  /// Android (thường là MlKitException kèm mã số trong nội dung).
  static String describeOfflineError(Object error) {
    final String raw;
    if (error is PlatformException) {
      raw = [
        if (error.code.isNotEmpty) error.code,
        if (error.message != null && error.message!.isNotEmpty) error.message,
      ].join(': ');
    } else {
      raw = error.toString();
    }
    final lower = raw.toLowerCase();
    final String hint;
    if (error is MissingPluginException ||
        lower.contains('missingpluginexception') ||
        lower.contains('no implementation found')) {
      // Channel không tồn tại nghĩa là plugin native không đăng ký được
      // lúc khởi tạo (thường do R8 strip/đổi tên class ML Kit trong bản
      // release) — không liên quan Play services hay mạng của máy.
      hint =
          'Thành phần dịch offline chưa đăng ký được trong bản build này '
          '(lỗi đóng gói ứng dụng, không phải do máy hay mạng). '
          'Hãy cập nhật bản mới nhất; tạm thời sẽ dùng Google online.';
    } else if (lower.contains('play services') ||
        lower.contains('googleplayservices') ||
        lower.contains('service_missing') ||
        lower.contains('service_version_update_required') ||
        lower.contains('service_disabled') ||
        lower.contains('service_invalid')) {
      hint =
          'Máy thiếu Google Play services hoặc Play services quá cũ/bị tắt '
          '— ML Kit cần Play services để tải model. Hãy cập nhật/bật '
          'Google Play services rồi thử lại.';
    } else if (lower.contains('unknownhost') ||
        lower.contains('no internet') ||
        lower.contains('network') ||
        lower.contains('unable to resolve host') ||
        lower.contains('connection')) {
      hint =
          'Không kết nối được máy chủ tải model — kiểm tra mạng rồi thử lại.';
    } else if (lower.contains('not enough space') ||
        lower.contains('no space') ||
        lower.contains('storage')) {
      hint = 'Bộ nhớ máy không đủ chỗ cho model (khoảng 60 MB cho cả hai).';
    } else {
      hint = 'Tải model thất bại, sẽ dùng Google online.';
    }
    final detail = raw.length > 220 ? '${raw.substring(0, 220)}…' : raw;
    return detail.isEmpty ? hint : '$hint\nChi tiết: $detail';
  }

  /// Đã tải đủ model zh + vi trên máy chưa.
  Future<bool> offlineModelsReady() async {
    if (!offlineSupported) return false;
    try {
      final manager = OnDeviceTranslatorModelManager();
      final zh = await manager.isModelDownloaded(
        TranslateLanguage.chinese.bcpCode,
      );
      final vi = await manager.isModelDownloaded(
        TranslateLanguage.vietnamese.bcpCode,
      );
      return zh && vi;
    } catch (e) {
      lastOfflineError = describeOfflineError(e);
      return false;
    }
  }

  /// Tải model zh + vi (mỗi model khoảng 30 MB) một lần; [onStatus] nhận
  /// thông báo tiếng Việt để hiển thị, khi lỗi kèm mã lỗi + thông điệp
  /// gốc của ML Kit. Trả về true khi sẵn sàng dịch offline. Cho phép tải
  /// qua mạng di động (người dùng chủ động bấm tải). Thất bại xong gọi
  /// lại được ngay (future được reset trong finally) để nút thử lại hoạt
  /// động.
  Future<bool> downloadOfflineModels({void Function(String status)? onStatus}) {
    return _offlineReadyFuture ??= () async {
      try {
        if (!offlineSupported) {
          onStatus?.call(
            'Dịch offline chỉ hỗ trợ Android/iOS, sẽ dùng Google online',
          );
          return false;
        }
        final manager = OnDeviceTranslatorModelManager();
        for (final (language, label) in [
          (TranslateLanguage.chinese, 'tiếng Trung'),
          (TranslateLanguage.vietnamese, 'tiếng Việt'),
        ]) {
          if (await manager.isModelDownloaded(language.bcpCode)) continue;
          onStatus?.call('Đang tải model dịch $label (khoảng 30 MB)…');
          final ok = await manager.downloadModel(
            language.bcpCode,
            isWifiRequired: false,
          );
          if (!ok || !await manager.isModelDownloaded(language.bcpCode)) {
            // Đường dự phòng trong plugin: translateText gọi
            // downloadModelIfNeeded() phía native, khác đường
            // RemoteModelManager.download ở trên; thử một lần trước khi
            // báo thất bại.
            onStatus?.call(
              'Tải model dịch $label chưa được, đang thử đường tải dự phòng…',
            );
            if (await _probeOfflineDownload()) break;
            final detail = lastOfflineError;
            onStatus?.call(
              'Tải model dịch $label thất bại'
              '${detail == null ? ', sẽ dùng Google online' : '.\n$detail'}',
            );
            return false;
          }
        }
        if (!await offlineModelsReady()) {
          onStatus?.call(
            'Tải model chưa hoàn tất, sẽ dùng Google online'
            '${lastOfflineError == null ? '' : '.\n$lastOfflineError'}',
          );
          return false;
        }
        lastOfflineError = null;
        onStatus?.call('Đã sẵn sàng dịch offline trên máy');
        return true;
      } catch (e) {
        lastOfflineError = describeOfflineError(e);
        onStatus?.call(lastOfflineError!);
        return false;
      } finally {
        _offlineReadyFuture = null;
      }
    }();
  }

  /// Thử tải model qua đường `downloadModelIfNeeded()` của translator
  /// (kích hoạt bằng một lần dịch thử). True khi sau đó đủ cả hai model.
  Future<bool> _probeOfflineDownload() async {
    try {
      await _translator
          .translateText('你好')
          .timeout(const Duration(seconds: 120));
      return await offlineModelsReady();
    } catch (e) {
      // Lỗi đường dự phòng thường chung chung ('Error building
      // translator'); chỉ ghi khi chưa có chi tiết từ đường chính.
      lastOfflineError ??= describeOfflineError(e);
      return false;
    }
  }

  /// Dịch offline tiêu đề + các đoạn, giữ nguyên số đoạn/thứ tự; đoạn
  /// không có chữ Hán giữ nguyên. Model chưa tải thì thử tải một lần
  /// (cần mạng); mọi lỗi trả về null để nơi gọi fallback Google/bản gốc.
  Future<ChapterTranslation?> _translateOffline(
    String title,
    List<String> paragraphs,
  ) async {
    if (!offlineSupported) return null;
    try {
      if (!await offlineModelsReady()) {
        if (!await downloadOfflineModels()) return null;
      }
      final outTitle = hasHan(title)
          ? await _translateOfflineText(title)
          : title;
      if (outTitle == null) return null;
      final out = <String>[];
      for (final paragraph in paragraphs) {
        if (!hasHan(paragraph)) {
          out.add(paragraph);
          continue;
        }
        final translated = await _translateOfflineText(paragraph);
        if (translated == null) return null;
        out.add(translated);
      }
      return ChapterTranslation(
        title: outTitle,
        paragraphs: out,
        engineUsed: TranslationEngine.offline,
      );
    } catch (e) {
      lastOfflineError = describeOfflineError(e);
      return null;
    }
  }

  /// Một đoạn qua ML Kit; đoạn dài cắt theo câu thành mảnh tối đa
  /// [_offlineChunkChars] ký tự rồi ghép lại.
  static const _offlineChunkChars = 1000;

  Future<String?> _translateOfflineText(String text) async {
    final chunks = _splitLong(text, limit: _offlineChunkChars);
    final parts = <String>[];
    for (final chunk in chunks) {
      if (!hasHan(chunk)) {
        parts.add(chunk.trim());
        continue;
      }
      final translated = await _translator
          .translateText(chunk)
          .timeout(const Duration(seconds: 30));
      if (translated.trim().isEmpty) return null;
      parts.add(translated.trim());
    }
    return parts.join(' ');
  }

  /// Dịch một lô văn bản ngắn (tên truyện, giới thiệu, tiêu đề chương)
  /// giữ nguyên số lượng/thứ tự; văn bản không có chữ Hán giữ nguyên.
  /// Trả về null khi thất bại hẳn (offline lỗi sẽ thử Google trước).
  /// `engineUsed` là engine thực tế đã tạo bản dịch, để cache ghi đúng
  /// khóa engine (offline fallback Google thì ghi khóa google).
  Future<({List<String> texts, TranslationEngine engineUsed})?> translateTexts(
    List<String> texts, {
    TranslationEngine engine = TranslationEngine.google,
  }) async {
    if (texts.isEmpty) {
      return (texts: const <String>[], engineUsed: engine);
    }
    if (!texts.any(hasHan)) {
      return (texts: List.of(texts), engineUsed: engine);
    }
    if (engine == TranslationEngine.offline) {
      final offline = await _translateOffline('', texts);
      if (offline != null) {
        return (texts: offline.paragraphs, engineUsed: offline.engineUsed);
      }
    }
    final online = await translate(title: '', paragraphs: texts);
    if (online == null) return null;
    return (texts: online.paragraphs, engineUsed: online.engineUsed);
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
