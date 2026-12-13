import 'chapter_translation_service.dart';
import 'chapter_translation_store.dart';
import 'reader_content_config.dart';
import 'reader_style_store.dart';

/// Dịch Việt cho trang chi tiết: tên truyện, giới thiệu và tiêu đề
/// chương trong mục lục, bằng engine người dùng đã chọn (Google online
/// hoặc ML Kit offline), cache lại theo sách để mở lại không dịch lại.
///
/// Bật/tắt dùng chung cờ `translateVi` theo sách với reader; engine là
/// cấu hình toàn cục `translateEngine`. Mọi lỗi đều trả về null để trang
/// chi tiết giữ nguyên văn, không chặn thao tác.
class DetailTranslation {
  const DetailTranslation({
    required this.title,
    required this.intro,
    required this.chapterTitles,
  });

  final String title;
  final String intro;

  /// Tiêu đề chương đã dịch theo itemId; chương không có trong map thì
  /// hiển thị tiêu đề gốc.
  final Map<String, String> chapterTitles;
}

abstract final class DetailTranslator {
  static const _detailScope = '__book_detail__';
  static const _tocScope = '__toc_titles__';

  /// Nạp cấu hình reader (cờ theo sách + engine toàn cục) trước khi đọc
  /// [enabledFor]/[engine]; trang chi tiết có thể mở trước reader nên
  /// hai store chưa chắc đã nạp. Gọi nhiều lần không sao (load tự dedupe).
  static Future<void> ensureLoaded() async {
    await ReaderStyleStore.instance.load();
    await ReaderContentConfig.load();
  }

  /// Cờ Dịch Việt của sách (dùng chung với reader). Chỉ đúng sau khi
  /// [ensureLoaded] đã chạy (hoặc reader đã nạp store trước đó).
  static bool enabledFor(String bookId) =>
      ReaderStyleStore.instance.book(bookId).flag('translateVi');

  static Future<void> setEnabled(String bookId, bool value) =>
      ReaderStyleStore.instance.updateBook(bookId, {'translateVi': value});

  /// Engine dịch toàn cục người dùng đã chọn trong Cài đặt nội dung.
  static TranslationEngine get engine => TranslationEngine.fromStorageKey(
    ReaderContentConfig.global.text('translateEngine', 'google'),
  );

  /// Dịch tên truyện + giới thiệu + tiêu đề chương. [chapters] là danh
  /// sách (itemId, tiêu đề gốc). Trả về null khi không có gì cần dịch
  /// hoặc dịch thất bại.
  static Future<DetailTranslation?> translate({
    required String bookId,
    required String title,
    required String intro,
    required List<({String id, String title})> chapters,
  }) async {
    final service = ChapterTranslationService.instance;
    final store = ChapterTranslationStore.instance;
    await ensureLoaded();
    final engine = DetailTranslator.engine;
    try {
      // Tên truyện + giới thiệu: một lô hai văn bản.
      var outTitle = title;
      var outIntro = intro;
      if (ChapterTranslationService.hasHan(title) ||
          ChapterTranslationService.hasHan(intro)) {
        final hash = ChapterTranslationStore.sourceHash(title, [intro]);
        var texts = await store.getTexts(
          bookId: bookId,
          scope: _detailScope,
          sourceHash: hash,
          engine: engine,
        );
        if (texts == null || texts.length != 2) {
          final result = await service.translateTexts([
            title,
            intro,
          ], engine: engine);
          if (result != null && result.texts.length == 2) {
            texts = result.texts;
            await store.putTexts(
              bookId: bookId,
              scope: _detailScope,
              sourceHash: hash,
              texts: texts,
              engine: result.engineUsed,
            );
          }
        }
        if (texts != null && texts.length == 2) {
          outTitle = texts[0];
          outIntro = texts[1];
        }
      }

      // Tiêu đề chương: dịch theo lô 50 tiêu đề một lượt, cache toàn bộ
      // danh sách theo hash của mọi tiêu đề gốc.
      final chapterTitles = <String, String>{};
      final hanChapters = [
        for (final chapter in chapters)
          if (ChapterTranslationService.hasHan(chapter.title)) chapter,
      ];
      if (hanChapters.isNotEmpty) {
        final originals = [for (final c in hanChapters) c.title];
        final hash = ChapterTranslationStore.sourceHash('', originals);
        var translated = await store.getTexts(
          bookId: bookId,
          scope: _tocScope,
          sourceHash: hash,
          engine: engine,
        );
        if (translated == null || translated.length != originals.length) {
          final collected = <String>[];
          var ok = true;
          // Engine thực tế của cả mục lục: một lô fallback Google thì
          // ghi cache theo khóa google, không ghi nhầm khóa offline.
          var tocEngine = engine;
          for (var start = 0; start < originals.length; start += 50) {
            final end = start + 50 > originals.length
                ? originals.length
                : start + 50;
            final batch = await service.translateTexts(
              originals.sublist(start, end),
              engine: engine,
            );
            if (batch == null || batch.texts.length != end - start) {
              ok = false;
              break;
            }
            if (batch.engineUsed != engine) tocEngine = batch.engineUsed;
            collected.addAll(batch.texts);
          }
          if (ok) {
            translated = collected;
            await store.putTexts(
              bookId: bookId,
              scope: _tocScope,
              sourceHash: hash,
              texts: translated,
              engine: tocEngine,
            );
          }
        }
        if (translated != null && translated.length == originals.length) {
          for (var i = 0; i < hanChapters.length; i++) {
            chapterTitles[hanChapters[i].id] = translated[i];
          }
        }
      }

      if (outTitle == title && outIntro == intro && chapterTitles.isEmpty) {
        return null;
      }
      return DetailTranslation(
        title: outTitle,
        intro: outIntro,
        chapterTitles: chapterTitles,
      );
    } catch (_) {
      return null;
    }
  }
}
