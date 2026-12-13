import 'dart:async';

import 'package:flutter/foundation.dart';

import 'chapter_translation_service.dart';
import 'chapter_translation_store.dart';
import 'reader_content_config.dart';

/// Dịch tên truyện hiển thị trong các danh sách (trang chủ, kệ sách, tìm
/// kiếm, thể loại, bảng xếp hạng) sang tiếng Việt.
///
/// Cài đặt toàn cục `translateListTitles`: người dùng đã chọn rõ thì theo
/// lựa chọn đó; chưa chọn thì mặc định bật khi engine dịch là offline
/// (dịch trên máy, không tốn request) và tắt khi engine là Google online
/// (tránh spam request khi cuộn danh sách dài) — vẫn bật tay được cho
/// Google, khi đó tiêu đề được gom lô + cache.
///
/// Tiêu đề hiển thị nguyên văn trước, bản dịch về thì thay tại chỗ qua
/// [ChangeNotifier]. Chỉ dịch tiêu đề có chữ Hán; tác giả không dịch.
/// Bản dịch cache theo hash tiêu đề gốc + engine trong
/// [ChapterTranslationStore] (LRU dùng chung). Engine offline chưa tải
/// model thì không dịch và không tự tải model từ danh sách — người dùng
/// tải model trong Cài đặt nội dung trước.
class ListTitleTranslator extends ChangeNotifier {
  ListTitleTranslator._();

  static final instance = ListTitleTranslator._();

  static const settingKey = 'translateListTitles';
  static const _cacheBookId = '__list_titles__';
  static const _cacheScope = 'title';
  static const _batchSize = 40;
  static const _debounce = Duration(milliseconds: 300);
  static const _failureCooldown = Duration(minutes: 5);
  static const _readinessRecheck = Duration(seconds: 30);

  final _translated = <String, String>{};
  final _pending = <String>{};
  final _failedAt = <String, DateTime>{};
  Timer? _timer;
  bool _flushing = false;
  bool? _offlineReady;
  DateTime? _offlineCheckedAt;

  /// Engine dịch toàn cục người dùng đã chọn.
  static TranslationEngine get engine => TranslationEngine.fromStorageKey(
    ReaderContentConfig.global.text('translateEngine', 'google'),
  );

  /// Người dùng đã chọn rõ bật/tắt chưa (null = chưa chọn, theo mặc định).
  static bool? get explicitSetting {
    final value = ReaderContentConfig.global.values[settingKey];
    return value is bool ? value : null;
  }

  /// Trạng thái hiệu lực theo cài đặt + engine, chưa xét model offline đã
  /// tải hay chưa (phần đó kiểm tra lúc dịch, thiếu model thì giữ nguyên
  /// văn).
  static bool get enabled =>
      explicitSetting ?? engine == TranslationEngine.offline;

  /// Bản dịch đã có trong bộ nhớ cho [title], null nếu chưa dịch xong
  /// hoặc tính năng đang tắt.
  String? cached(String title) => enabled ? _translated[title] : null;

  /// Đăng ký một tiêu đề đang hiển thị để dịch (gom lô, debounce). Gọi
  /// nhiều lần với cùng tiêu đề không sao. Không kiểm tra [enabled] ở
  /// đây vì cấu hình có thể chưa nạp lúc danh sách vẽ lần đầu; [_flush]
  /// nạp cấu hình rồi mới quyết định dịch hay bỏ.
  void request(String title) {
    if (!ChapterTranslationService.hasHan(title)) return;
    if (_translated.containsKey(title) || _pending.contains(title)) return;
    final failedAt = _failedAt[title];
    if (failedAt != null &&
        DateTime.now().difference(failedAt) < _failureCooldown) {
      return;
    }
    _pending.add(title);
    _timer?.cancel();
    _timer = Timer(_debounce, _flush);
  }

  /// Sau khi cài đặt/engine thay đổi: bỏ bản dịch trong bộ nhớ để danh
  /// sách vẽ lại theo trạng thái mới.
  void settingsChanged() {
    _translated.clear();
    _pending.clear();
    _failedAt.clear();
    _offlineReady = null;
    _offlineCheckedAt = null;
    notifyListeners();
  }

  Future<bool> _offlineModelsReady() async {
    if (_offlineReady == true) return true;
    final checkedAt = _offlineCheckedAt;
    if (_offlineReady == false &&
        checkedAt != null &&
        DateTime.now().difference(checkedAt) < _readinessRecheck) {
      return false;
    }
    final ready = await ChapterTranslationService.instance.offlineModelsReady();
    _offlineReady = ready;
    _offlineCheckedAt = DateTime.now();
    return ready;
  }

  Future<void> _flush() async {
    if (_flushing || _pending.isEmpty) return;
    _flushing = true;
    try {
      await ReaderContentConfig.load();
      if (!enabled) {
        _pending.clear();
        return;
      }
      final currentEngine = engine;
      if (currentEngine == TranslationEngine.offline &&
          !await _offlineModelsReady()) {
        // Chưa tải model: giữ nguyên văn, không tự tải từ danh sách.
        // Đánh dấu chờ để lần cuộn sau (sau khi tải model) thử lại.
        final now = DateTime.now();
        for (final title in _pending) {
          _failedAt[title] = now;
        }
        _pending.clear();
        return;
      }
      final store = ChapterTranslationStore.instance;
      while (_pending.isNotEmpty) {
        final batch = _pending.take(_batchSize).toList();
        _pending.removeAll(batch);
        final missing = <String>[];
        for (final title in batch) {
          final cachedTexts = await store.getTexts(
            bookId: _cacheBookId,
            scope: _cacheScope,
            sourceHash: ChapterTranslationStore.sourceHash(title, const []),
            engine: currentEngine,
          );
          final text = cachedTexts != null && cachedTexts.isNotEmpty
              ? cachedTexts.first
              : null;
          if (text != null && text.isNotEmpty) {
            _translated[title] = text;
          } else {
            missing.add(title);
          }
        }
        if (missing.isNotEmpty) {
          final result = await ChapterTranslationService.instance
              .translateTexts(missing, engine: currentEngine);
          if (result == null || result.texts.length != missing.length) {
            final now = DateTime.now();
            for (final title in missing) {
              _failedAt[title] = now;
            }
          } else {
            for (var i = 0; i < missing.length; i++) {
              final title = missing[i];
              final text = result.texts[i].trim();
              if (text.isEmpty) {
                _failedAt[title] = DateTime.now();
                continue;
              }
              _translated[title] = text;
              unawaited(
                store.putTexts(
                  bookId: _cacheBookId,
                  scope: _cacheScope,
                  sourceHash: ChapterTranslationStore.sourceHash(
                    title,
                    const [],
                  ),
                  texts: [text],
                  engine: result.engineUsed,
                ),
              );
            }
          }
        }
        notifyListeners();
      }
    } catch (_) {
      // Dịch tên trong danh sách là tiện ích phụ; lỗi thì giữ nguyên văn.
      final now = DateTime.now();
      for (final title in _pending) {
        _failedAt[title] = now;
      }
      _pending.clear();
    } finally {
      _flushing = false;
      if (_pending.isNotEmpty) {
        _timer?.cancel();
        _timer = Timer(_debounce, _flush);
      }
    }
  }
}
