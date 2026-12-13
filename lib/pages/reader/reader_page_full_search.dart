part of '../reader_page.dart';

/// Full-book lookup uses the chapter cache/loader without changing the active
/// chapter, history or progress. Only choosing a hit enters reader navigation.
extension _ReaderPageFullSearch on _ReaderPageState {
  Future<void> _showFullSearch({String initialQuery = ''}) async {
    if (_chapters.isEmpty) return;
    final generation = ++_readerNavigationGeneration;
    _pauseAutoTurn();
    _takeOverListening();
    _readerPanelOpen = true;
    _setControlsVisible(false);
    try {
      await _replacementStore.load();
    } catch (_) {
      if (mounted && generation == _readerNavigationGeneration) {
        _showMessage(
          'Cài đặt thay thế tạm thời không đọc được, vui lòng thử lại',
        );
      }
      return;
    }
    if (!mounted || generation != _readerNavigationGeneration) return;
    final bookConfig = ReaderStyleStore.instance.book(widget.bookId);
    final storedSnapshot = _replacementStore.snapshot;
    final snapshot = bookConfig.flag('useReplaceRule', true)
        ? storedSnapshot
        : TextReplacementSnapshot(
            enabled: false,
            rules: storedSnapshot.rules,
            revision: storedSnapshot.revision,
          );
    final preset = _effectivePreset;
    var active = true;
    ReaderFullSearchHit? hit;
    try {
      hit = await showJellySheet<ReaderFullSearchHit>(
        context: context,
        reduceMotion: _reduceReaderMotion,
        surfaceWrapper: (child) => _readerOverlay(preset, child),
        builder: (_) => ReaderFullSearchPanel(
          chapters: _chapters,
          preset: preset,
          initialQuery: initialQuery,
          loadChapter: (chapter) async =>
              throw StateError('Search requires cancellation context'),
          loadChapterForSearch: (chapter, cancellation) async {
            if (!mounted || !active) throw StateError('Search closed');
            final loaded = await _chapterTextForSearch(chapter, cancellation);
            cancellation.throwIfCancelled();
            if (!mounted || !active) throw StateError('Search closed');
            final content = ChapterContent.fromCacheText(loaded.text);
            // Compose with the reader's actual source->display pipeline. This
            // does not request AI generation or invoke _replaceContent, which
            // owns cancellation state for the currently displayed chapter.
            final view = await AiReadingController.instance.viewFor(
              bookId: widget.bookId,
              chapterId: chapter.itemId,
              chapterTitle: chapter.title,
              content: content,
              customSnapshot: snapshot,
              temporaryOriginal: _aiTemporaryOriginal,
              previewSourceStart: chapter.itemId == _chapter.itemId
                  ? _aiPreviewSourceStart
                  : null,
              previewSourceEnd: chapter.itemId == _chapter.itemId
                  ? _aiPreviewSourceEnd
                  : null,
              replacementEngine: widget.replacementEngine,
              replacementContext: _replacementContext,
            );
            cancellation.throwIfCancelled();
            return ReaderContentConfig.transformReplacement(
              view.composition.replacement,
              bookConfig,
            );
          },
        ),
      );
    } finally {
      active = false;
    }
    if (!mounted || hit == null || generation != _readerNavigationGeneration) {
      return;
    }
    final selected = hit;
    // Serialize with bookmarks as both use the same chapter navigation path.
    final previous = _bookmarkNavigationTask;
    final task = () async {
      try {
        await previous;
      } catch (_) {
        // A failed earlier navigation must not prevent the newest selection.
      }
      if (!mounted || generation != _readerNavigationGeneration) return;
      await _navigateFullSearchHit(selected, generation);
    }();
    _bookmarkNavigationTask = task;
    try {
      await task;
    } catch (_) {
      if (mounted && generation == _readerNavigationGeneration) {
        _showMessage(
          'Kết quả tìm kiếm tạm thời không mở được, vui lòng thử lại',
        );
      }
    } finally {
      if (identical(_bookmarkNavigationTask, task)) {
        _bookmarkNavigationTask = null;
      }
    }
  }

  Future<void> _navigateFullSearchHit(
    ReaderFullSearchHit hit,
    int generation,
  ) async {
    final target = _chapters.indexWhere((c) => c.itemId == hit.chapterId);
    if (target < 0) {
      _showMessage('Không còn tìm thấy chương của kết quả này trong mục lục');
      return;
    }
    // Ordinary next/previous navigation is independent of the bookmark queue.
    // Wait for it before taking the lock, even if its destination is this hit.
    while (_chapterNavigationCompletion != null) {
      await _chapterNavigationCompletion!.future;
      if (!mounted || generation != _readerNavigationGeneration) return;
    }
    if (!mounted || generation != _readerNavigationGeneration) return;
    _takeOverListening();
    if (target != _index) {
      await _jumpToChapter(target, navigationGeneration: generation);
    }
    if (!mounted || generation != _readerNavigationGeneration) return;
    if (_chapter.itemId != hit.chapterId || _error != null) {
      _showMessage(
        _error != null
            ? 'Tải chương đích thất bại, vui lòng thử lại'
            : 'Kết quả tìm kiếm tạm thời không mở được, vui lòng thử lại',
      );
      return;
    }
    // Wait for chapter restore before positioning the selected hit.
    await WidgetsBinding.instance.endOfFrame;
    if (_nativeEpub && !await _awaitEpubReady(hit.chapterId)) return;
    if (!mounted ||
        generation != _readerNavigationGeneration ||
        _chapter.itemId != hit.chapterId) {
      return;
    }
    final layout = _chapterLayout;
    if (layout == null || !_progressReady || _loading) {
      _showMessage('Nội dung chưa sẵn sàng, vui lòng tìm kiếm lại sau');
      return;
    }
    if (!hit.matchesSource(_replacement?.source ?? _chapterContent)) {
      _showMessage('Nội dung đã cập nhật, vui lòng tìm kiếm lại');
      return;
    }
    final anchor = layout.displayOffsetForSource(hit.sourceParagraphStart);
    final block = layout.blockAtOffset(anchor);
    // Use the source anchor to locate the paragraph, then its exact local
    // display range. A lossy source round trip of the hit itself can expand an
    // in-replacement match to the entire replacement, even thousands of words.
    final range = block == null || block.isTitle || block.isImage
        ? null
        : hit.displayRange(block.text, block.start);
    if (range == null) {
      _showMessage('Nội dung đã cập nhật, vui lòng tìm kiếm lại');
      return;
    }
    await _landAtOffset(range.start, end: range.end);
  }
}
