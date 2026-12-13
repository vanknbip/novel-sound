import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:hive_ce/hive.dart';

import 'chapter_translation_service.dart';

/// Cache bản dịch chương trong Hive box riêng, theo mẫu box AI
/// (`ai_formal_v1`): một chương đã dịch đọc lại offline không cần mạng.
///
/// Khóa gồm bookId, chapterId, hash của nội dung gốc (tiêu đề + các đoạn),
/// ngôn ngữ đích và phiên bản engine; nội dung gốc đổi thì hash đổi và bản
/// dịch cũ tự nhiên không còn được dùng. Tổng dung lượng bị giới hạn,
/// vượt quá thì xoá các bản dịch ít được đọc gần đây nhất (LRU theo
/// accessedAt/createdAt).
class ChapterTranslationStore {
  ChapterTranslationStore({
    HiveInterface? hive,
    this.maxBytes = 50 * 1024 * 1024,
  }) : _hive = hive ?? Hive;

  static final instance = ChapterTranslationStore();
  static const boxName = 'chapter_translation_v1';
  static const engineVersion = 1;

  final HiveInterface _hive;

  /// Giới hạn tổng dung lượng cache bản dịch (~50 MiB).
  final int maxBytes;

  Future<Box<dynamic>>? _opening;
  Future<void> _writes = Future<void>.value();

  /// Hash nội dung gốc để làm khóa cache: tiêu đề và các đoạn gốc nối
  /// bằng ký tự phân cách không xuất hiện trong văn bản thường.
  static String sourceHash(String title, List<String> paragraphs) => sha256
      .convert(utf8.encode([title, ...paragraphs].join('\u0000')))
      .toString();

  String _key(
    String bookId,
    String chapterId,
    String sourceHash, {
    TranslationEngine engine = TranslationEngine.google,
  }) => jsonEncode([
    bookId,
    chapterId,
    sourceHash,
    'vi',
    engineVersion,
    // Google giữ định dạng khóa cũ để không mất cache đã có; engine
    // khác thêm phần tử phân biệt.
    if (engine != TranslationEngine.google) engine.storageKey,
  ]);

  List<String>? _keyParts(dynamic key) {
    if (key is! String) return null;
    try {
      final parts = jsonDecode(key);
      if (parts is! List || parts.length < 2) return null;
      if (parts[0] is! String || parts[1] is! String) return null;
      return [parts[0] as String, parts[1] as String];
    } catch (_) {
      return null;
    }
  }

  Future<Box<dynamic>> _box() async {
    final box = await (_opening ??= _hive.openBox<dynamic>(
      boxName,
      compactionStrategy: (entries, deleted) =>
          deleted >= 50 && deleted > entries ~/ 2,
    ));
    if (box.isOpen) return box;
    _opening = null;
    return _box();
  }

  /// Mở box từ lúc khởi động để lần đọc đầu tiên không phải chờ mở box;
  /// lỗi mở box chỉ làm tính năng dịch mất cache, không chặn khởi động
  /// (nơi gọi bọc trong optional như các box khác).
  Future<void> warmUp() async {
    await _box();
  }

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final operation = _writes.then((_) => action());
    _writes = operation.then<void>((_) {}, onError: (Object _) {});
    return operation;
  }

  Map<String, dynamic> _map(dynamic raw) => <String, dynamic>{
    for (final item in (raw as Map).entries)
      if (item.key is String) item.key as String: item.value,
  };

  int _timestamp(Map entry, String field) {
    final value = entry[field];
    return value is num && value.isFinite && value >= 0 ? value.toInt() : 0;
  }

  int _bytesOf(Map entry) {
    final value = entry['bytes'];
    if (value is num && value.isFinite && value >= 0) return value.toInt();
    var bytes = utf8.encode(entry['title']?.toString() ?? '').length;
    final paragraphs = entry['paragraphs'];
    if (paragraphs is List) {
      for (final paragraph in paragraphs) {
        bytes += utf8.encode(paragraph?.toString() ?? '').length;
      }
    }
    return bytes;
  }

  /// Đọc bản dịch đã cache; null khi chưa có hoặc dữ liệu hỏng. Mọi lỗi
  /// lưu trữ đều coi như chưa có cache để reader vẫn đọc được nguyên văn.
  Future<ChapterTranslation?> get({
    required String bookId,
    required String chapterId,
    required String sourceHash,
    TranslationEngine engine = TranslationEngine.google,
  }) async {
    try {
      final box = await _box();
      final key = _key(bookId, chapterId, sourceHash, engine: engine);
      final raw = box.get(key);
      if (raw is! Map ||
          raw['title'] is! String ||
          raw['paragraphs'] is! List) {
        return null;
      }
      final paragraphs = <String>[];
      for (final paragraph in raw['paragraphs'] as List) {
        if (paragraph is! String) return null;
        paragraphs.add(paragraph);
      }
      final entry = _map(raw);
      final now = DateTime.now().millisecondsSinceEpoch;
      if (now - _timestamp(entry, 'accessedAt') >=
          const Duration(hours: 1).inMilliseconds) {
        entry['accessedAt'] = now;
        unawaited(
          _enqueue(() async {
            try {
              await box.put(key, entry);
            } catch (_) {
              // Không ghi được accessedAt thì LRU kém chính xác một chút,
              // bản dịch vẫn dùng được.
            }
          }),
        );
      }
      return ChapterTranslation(
        title: raw['title'] as String,
        paragraphs: paragraphs,
        engineUsed: engine,
      );
    } catch (_) {
      return null;
    }
  }

  /// Lưu bản dịch đầy đủ (đủ số đoạn) rồi dọn LRU nếu vượt giới hạn.
  /// Lỗi ghi chỉ mất cache, không ảnh hưởng việc hiển thị bản dịch.
  Future<void> put({
    required String bookId,
    required String chapterId,
    required String sourceHash,
    required ChapterTranslation translation,
  }) => _enqueue(() async {
    try {
      final box = await _box();
      final key = _key(
        bookId,
        chapterId,
        sourceHash,
        engine: translation.engineUsed,
      );
      final now = DateTime.now().millisecondsSinceEpoch;
      var bytes = utf8.encode(translation.title).length;
      for (final paragraph in translation.paragraphs) {
        bytes += utf8.encode(paragraph).length;
      }
      await box.put(key, {
        'bookId': bookId,
        'chapterId': chapterId,
        'title': translation.title,
        'paragraphs': translation.paragraphs,
        'createdAt': now,
        'accessedAt': now,
        'bytes': bytes,
      });
      await _trim(box, keepKey: key);
    } catch (_) {
      // Mất cache thì lần sau dịch lại; không để lỗi lưu trữ chặn reader.
    }
  });

  /// Cache một lô văn bản ngắn của trang chi tiết (tên truyện + giới
  /// thiệu, hoặc toàn bộ tiêu đề chương), khóa theo [scope] và hash nội
  /// dung gốc; dùng chung box/LRU với cache chương.
  Future<List<String>?> getTexts({
    required String bookId,
    required String scope,
    required String sourceHash,
    TranslationEngine engine = TranslationEngine.google,
  }) async {
    try {
      final box = await _box();
      final raw = box.get(_key(bookId, scope, sourceHash, engine: engine));
      if (raw is! Map || raw['texts'] is! List) return null;
      final texts = <String>[];
      for (final text in raw['texts'] as List) {
        if (text is! String) return null;
        texts.add(text);
      }
      return texts;
    } catch (_) {
      return null;
    }
  }

  Future<void> putTexts({
    required String bookId,
    required String scope,
    required String sourceHash,
    required List<String> texts,
    TranslationEngine engine = TranslationEngine.google,
  }) => _enqueue(() async {
    try {
      final box = await _box();
      final key = _key(bookId, scope, sourceHash, engine: engine);
      final now = DateTime.now().millisecondsSinceEpoch;
      var bytes = 0;
      for (final text in texts) {
        bytes += utf8.encode(text).length;
      }
      await box.put(key, {
        'bookId': bookId,
        'chapterId': scope,
        'texts': texts,
        'createdAt': now,
        'accessedAt': now,
        'bytes': bytes,
      });
      await _trim(box, keepKey: key);
    } catch (_) {
      // Mất cache thì lần sau dịch lại.
    }
  });

  /// Xoá mọi bản dịch của một sách (khi xoá cache chương của sách đó).
  Future<void> clearBook(String bookId) => _enqueue(() async {
    try {
      final box = await _box();
      await box.deleteAll([
        for (final key in box.keys)
          if ((_keyParts(key)?.first ?? '') == bookId) key,
      ]);
    } catch (_) {
      // Dọn cache thất bại không được chặn thao tác xoá chính.
    }
  });

  /// Xoá toàn bộ cache bản dịch.
  Future<void> clear() => _enqueue(() async {
    try {
      final box = await _box();
      await box.clear();
    } catch (_) {
      // Như clearBook: lỗi dọn cache không chặn thao tác chính.
    }
  });

  Future<void> _trim(Box<dynamic> box, {required String keepKey}) async {
    final entries = <({dynamic key, int bytes, int accessedAt})>[];
    var totalBytes = 0;
    for (final key in box.keys) {
      final raw = box.get(key);
      if (raw is! Map) continue;
      final bytes = _bytesOf(raw);
      totalBytes += bytes;
      final accessedAt = _timestamp(raw, 'accessedAt');
      entries.add((
        key: key,
        bytes: bytes,
        accessedAt: accessedAt > 0 ? accessedAt : _timestamp(raw, 'createdAt'),
      ));
    }
    if (totalBytes <= maxBytes) return;
    entries.sort((a, b) => a.accessedAt.compareTo(b.accessedAt));
    final doomed = <dynamic>[];
    for (final entry in entries) {
      if (totalBytes <= maxBytes) break;
      // Không xoá bản dịch vừa ghi trong chính lượt dọn này.
      if (entry.key == keepKey) continue;
      doomed.add(entry.key);
      totalBytes -= entry.bytes;
    }
    if (doomed.isNotEmpty) await box.deleteAll(doomed);
  }
}
