part of '../reader_page.dart';

/// Chapter text loading, caching and text replacement.
extension _ReaderPageChapterLoading on _ReaderPageState {
  TextReplacementStore get _replacementStore =>
      widget.replacementStore ?? TextReplacementStore.instance;

  AiChapterView? get _currentAiView {
    final view = _aiView;
    if (_loading ||
        view == null ||
        _chapters.isEmpty ||
        view.bookId != widget.bookId ||
        view.chapterId != _chapter.itemId ||
        !identical(view.composition.replacement.source, _chapterContent)) {
      return null;
    }
    return view;
  }

  TextReplacementContext get _replacementContext => TextReplacementContext(
    bookId: widget.bookId,
    bookTitle: widget.title,
    bookSource: _shelfEntry.source,
    bookAuthor: _shelfEntry.author,
  );

  String get _displayChapterTitle =>
      _replacement?.displayTitle ?? _chapter.title;

  Future<TextReplacementResult> _replaceContent(
    ChapterContent content,
    String title,
  ) async {
    _replacementCancellation?.cancel();
    final cancellation = _replacementCancellation =
        TextReplacementCancellation();
    final chapterId = _chapter.itemId;
    final generation = _loadGeneration;
    final composed = await _composeChapterDisplay(
      content: content,
      title: title,
      chapterId: chapterId,
      trackCurrent: true,
      preview: true,
      stillValid: () =>
          !cancellation.cancelled &&
          mounted &&
          generation == _loadGeneration &&
          chapterId == _chapter.itemId,
    );
    return composed.result;
  }

  /// Compose hiển thị một chương theo thứ tự lớp: gốc → hiệu đính AI →
  /// dịch Việt (nếu sách bật) → quy tắc thay thế chạy trên bản đã dịch.
  /// Tắt dịch thì hành vi y hệt trước đây (quy tắc thay thế chạy trong
  /// compose AI, rồi giản/phồn + phân đoạn lại).
  ///
  /// Bật dịch thì compose AI nhận snapshot quy tắc đã tắt để lớp quy tắc
  /// chỉ chạy một lần, sau lớp dịch; giản/phồn và phân đoạn lại không áp
  /// lên văn bản tiếng Việt. Cache dịch trúng thì áp ngay, trượt thì trả
  /// bản chưa dịch và kích hoạt dịch nền.
  Future<
    ({TextReplacementResult result, AiChapterView view, int displayRevision})
  >
  _composeChapterDisplay({
    required ChapterContent content,
    required String title,
    required String chapterId,
    required bool trackCurrent,
    required bool preview,
    required bool Function() stillValid,
  }) async {
    await _replacementStore.load();
    final controller = AiReadingController.instance;
    while (true) {
      final bookConfig = ReaderStyleStore.instance.book(widget.bookId);
      final translateVi = bookConfig.flag('translateVi');
      final useReplaceRule = bookConfig.flag('useReplaceRule', true);
      final storedSnapshot = _replacementStore.snapshot;
      final snapshot = useReplaceRule
          ? storedSnapshot
          : TextReplacementSnapshot(
              enabled: false,
              rules: storedSnapshot.rules,
              revision: storedSnapshot.revision,
            );
      final view = await controller.viewFor(
        bookId: widget.bookId,
        chapterId: chapterId,
        chapterTitle: title,
        content: content,
        customSnapshot: translateVi
            ? TextReplacementSnapshot(
                enabled: false,
                rules: storedSnapshot.rules,
                revision: storedSnapshot.revision,
              )
            : snapshot,
        temporaryOriginal: _aiTemporaryOriginal,
        previewSourceStart: preview ? _aiPreviewSourceStart : null,
        previewSourceEnd: preview ? _aiPreviewSourceEnd : null,
        replacementEngine: widget.replacementEngine,
        replacementContext: _replacementContext,
      );
      if (!stillValid()) {
        return (
          result: ReaderContentConfig.transformReplacement(
            view.composition.replacement,
            bookConfig,
          ),
          view: view,
          displayRevision: view.composition.displayRevision,
        );
      }
      if (snapshot.revision != _replacementStore.snapshot.revision) continue;
      if (trackCurrent) {
        _aiView = view;
        _aiRevision = view.composition.displayRevision;
        _maybeAutoRequestAi(content, title, view);
      }
      if (!translateVi) {
        final displayRevision = Object.hash(
          view.composition.displayRevision,
          false,
          useReplaceRule,
        );
        if (trackCurrent) {
          _displayRevision = displayRevision;
          _translationAppliedKey = null;
        }
        return (
          result: ReaderContentConfig.transformReplacement(
            view.composition.replacement,
            bookConfig,
          ),
          view: view,
          displayRevision: displayRevision,
        );
      }

      final base = view.composition.replacement;
      final baseParagraphs = [
        for (final block in base.content.blocks)
          if (block is ChapterParagraph) block.text,
      ];
      final originalParagraphs = [
        for (final block in content.blocks)
          if (block is ChapterParagraph) block.text,
      ];
      final sourceHash = ChapterTranslationStore.sourceHash(
        title,
        originalParagraphs.length == baseParagraphs.length
            ? originalParagraphs
            : baseParagraphs,
      );
      final translateEngine = TranslationEngine.fromStorageKey(
        ReaderContentConfig.global.text('translateEngine', 'google'),
      );
      final key =
          '${widget.bookId}|$chapterId|$sourceHash|${translateEngine.storageKey}';
      final engine = widget.replacementEngine ?? TextReplacementEngine.instance;
      final cached = await ChapterTranslationStore.instance.get(
        bookId: widget.bookId,
        chapterId: chapterId,
        sourceHash: sourceHash,
        engine: translateEngine,
      );
      if (cached != null && cached.paragraphs.length == baseParagraphs.length) {
        final result = await applyReplacementAfterTranslation(
          composed: composeChapterTranslation(
            base,
            cached,
            originalTitle: title,
          ),
          chapterTitle: cached.title,
          snapshot: snapshot,
          engine: engine,
          context: _replacementContext,
        );
        final displayRevision = Object.hash(
          view.composition.displayRevision,
          true,
          useReplaceRule,
          sourceHash,
        );
        if (trackCurrent) {
          _displayRevision = displayRevision;
          _translationAppliedKey = key;
        }
        return (result: result, view: view, displayRevision: displayRevision);
      }

      if (ChapterTranslationService.hasHan(title) ||
          baseParagraphs.any(ChapterTranslationService.hasHan)) {
        _scheduleChapterTranslation(
          chapterId: chapterId,
          title: title,
          paragraphs: baseParagraphs,
          sourceHash: sourceHash,
          key: key,
          engine: translateEngine,
        );
      }
      final result = await applyReplacementAfterTranslation(
        composed: base,
        chapterTitle: title,
        snapshot: snapshot,
        engine: engine,
        context: _replacementContext,
      );
      final displayRevision = Object.hash(
        view.composition.displayRevision,
        true,
        useReplaceRule,
      );
      if (trackCurrent) {
        _displayRevision = displayRevision;
        _translationAppliedKey = null;
      }
      return (result: result, view: view, displayRevision: displayRevision);
    }
  }

  /// Dịch nền một chương rồi lưu cache; xong thì áp vào chương đang đọc
  /// (qua [_onTranslationReady]) và làm mới các chương kề joined-scroll.
  /// Lỗi dịch giữ nguyên văn, không cache bản dịch thiếu đoạn.
  void _scheduleChapterTranslation({
    required String chapterId,
    required String title,
    required List<String> paragraphs,
    required String sourceHash,
    required String key,
    required TranslationEngine engine,
  }) {
    if (!_translationInFlight.add(key)) return;
    unawaited(() async {
      try {
        final translated = await ChapterTranslationService.instance.translate(
          title: title,
          paragraphs: paragraphs,
          engine: engine,
        );
        if (translated == null ||
            translated.paragraphs.length != paragraphs.length) {
          return;
        }
        await ChapterTranslationStore.instance.put(
          bookId: widget.bookId,
          chapterId: chapterId,
          sourceHash: sourceHash,
          translation: translated,
        );
        if (!mounted) return;
        // Đã tắt Dịch Việt trong lúc dịch: giữ cache cho lần sau nhưng
        // không thay nội dung đang hiển thị.
        if (!ReaderStyleStore.instance
            .book(widget.bookId)
            .flag('translateVi')) {
          return;
        }
        if (_chapters.isNotEmpty &&
            chapterId == _chapter.itemId &&
            !_loading &&
            _error == null) {
          await _onTranslationReady(chapterId, key);
        }
        _scheduleJoinedAiRefresh();
      } catch (_) {
        // Dịch thất bại: giữ nguyên văn, mở lại chương sẽ thử lại.
      } finally {
        _translationInFlight.remove(key);
      }
    }());
  }

  void _scheduleTranslationRetry(String chapterId, String key, Duration delay) {
    _translationRetryTimer?.cancel();
    _translationRetryTimer = Timer(delay, () {
      if (mounted) unawaited(_onTranslationReady(chapterId, key));
    });
  }

  /// Áp bản dịch vừa xong vào chương đang đọc, theo cùng cơ chế guard
  /// như [_runAiChangedOnce]: không thay trang khi đang lật trang, đang
  /// chọn chữ hoặc đang nghe TTS; giữ neo vị trí đọc theo offset nguồn.
  Future<void> _onTranslationReady(String chapterId, String key) async {
    if (!mounted || _loading || _error != null || _chapters.isEmpty) return;
    if (chapterId != _chapter.itemId) return;
    if (!ReaderStyleStore.instance.book(widget.bookId).flag('translateVi')) {
      return;
    }
    if (_translationAppliedKey == key) {
      _scheduleJoinedAiRefresh();
      return;
    }
    if (_selection != null || _narrationRange != null) {
      _scheduleTranslationRetry(
        chapterId,
        key,
        const Duration(milliseconds: 500),
      );
      return;
    }
    if (_paged && (_pagedKey.currentState?.isTurning ?? false)) {
      _scheduleTranslationRetry(
        chapterId,
        key,
        const Duration(milliseconds: 260),
      );
      return;
    }
    final listening = ListeningSession.instance;
    if (listening.matchesBook(widget.bookId) &&
        listening.matchesChapter(_chapter.itemId)) {
      if (listening.playing) {
        _scheduleTranslationRetry(
          chapterId,
          key,
          const Duration(milliseconds: 600),
        );
        return;
      }
      await AudioPlaybackScope.stopSystemTtsForBook(context, widget.bookId);
      if (!mounted) return;
    }
    final beforeAnchor = _aiAnchorOffset();
    final result = await _replaceContent(_chapterContent, _chapter.title);
    if (!mounted || _loading || _error != null) return;
    if (chapterId != _chapter.itemId) return;
    // Compose lại mà vẫn chưa áp được bản dịch (cache vừa bị xoá hoặc đã
    // tắt toggle) thì không thay layout.
    if (_translationAppliedKey != key) return;
    final anchor = _chapterLayout == null
        ? (_savedPosition?['textOffset'] as int?) ?? beforeAnchor
        : _aiAnchorOffset();
    _setState(() {
      _replacement = result;
      _chapterLayout = null;
      _layoutDisplayRevision = _aiRevision;
      _savedPosition = <String, dynamic>{
        'chapterId': _chapter.itemId,
        'positionVersion': 2,
        'textOffset': anchor.clamp(0, result.source.legacyText.length),
      };
      _needsRestore = true;
      _textOffset = anchor;
      _progressReady = false;
      _narrationRange = null;
    });
    _scheduleJoinedAiRefresh();
  }

  /// Dịch nền có thể xong trong lúc chương còn đang tải, khi đó
  /// [_onTranslationReady] bị bỏ qua vì `_loading`. Sau khi load xong,
  /// kiểm tra lại cache để áp bản dịch nếu đã có.
  Future<void> _checkTranslationAfterLoad(
    ChapterContent content,
    String title,
    String chapterId,
  ) async {
    if (!ReaderStyleStore.instance.book(widget.bookId).flag('translateVi')) {
      return;
    }
    if (_translationAppliedKey != null) return;
    final paragraphs = [
      for (final block in content.blocks)
        if (block is ChapterParagraph) block.text,
    ];
    final sourceHash = ChapterTranslationStore.sourceHash(title, paragraphs);
    final engine = TranslationEngine.fromStorageKey(
      ReaderContentConfig.global.text('translateEngine', 'google'),
    );
    final cached = await ChapterTranslationStore.instance.get(
      bookId: widget.bookId,
      chapterId: chapterId,
      sourceHash: sourceHash,
      engine: engine,
    );
    if (cached == null || !mounted) return;
    await _onTranslationReady(
      chapterId,
      '${widget.bookId}|$chapterId|$sourceHash|${engine.storageKey}',
    );
  }

  void _maybeAutoRequestAi(
    ChapterContent content,
    String title,
    AiChapterView view,
  ) {
    if (view.composition.formal != null) return;
    if (!view.aiEnabled || !view.consent) return;
    if (view.mode != AiDisplayMode.aiOptimized) return;
    final key =
        '${widget.bookId}|${_chapter.itemId}|${view.snapshot.canonicalHash}';
    if (_aiAutoRequestedKey == key) return;
    _aiAutoRequestedKey = key;
    unawaited(_requestAi(content, title, showBudgetPrompt: false));
  }

  Future<AiTaskResult?> _requestAi(
    ChapterContent content,
    String title, {
    bool forceRefresh = false,
    bool showBudgetPrompt = true,
    bool notifyErrors = true,
  }) async {
    final controller = AiReadingController.instance;
    final result = await controller.requestChapter(
      bookId: widget.bookId,
      chapterId: _chapter.itemId,
      chapterTitle: title,
      content: content,
      chapterVersion: _chapter.version,
      forceRefresh: forceRefresh,
    );
    if (!mounted) return null;
    if (result?.needsBudgetConfirmation == true) {
      if (!showBudgetPrompt) {
        _showMessage(
          'Ngân sách đã đạt giới hạn, mở bảng hiệu đính AI để xác nhận yêu cầu này',
        );
        return result;
      }
      final confirmed = await showAiBudgetDialog(
        context,
        result?.budgetMessage ?? 'Yêu cầu lần này sẽ vượt ngân sách',
      );
      if (!mounted || !confirmed) return null;
      return controller.requestChapter(
        bookId: widget.bookId,
        chapterId: _chapter.itemId,
        chapterTitle: title,
        content: content,
        chapterVersion: _chapter.version,
        forceRefresh: forceRefresh,
        confirmedOverBudget: true,
      );
    }
    if (notifyErrors && result != null && !result.ok && result.error != null) {
      _showMessage(result.error!);
    }
    return result;
  }

  void _openAiEditDetails(AiEditSpan span) {
    final snapshot = _currentAiView?.snapshot;
    if (snapshot == null) return;
    unawaited(
      showAiEditDetailSheet(
        context,
        bookId: widget.bookId,
        chapterId: _chapter.itemId,
        snapshot: snapshot,
        span: span,
        preset: _effectivePreset,
        onChanged: () {
          _aiRevision = -1;
          unawaited(_onAiChanged());
        },
      ),
    );
  }

  Future<void> _showAiPanel() async {
    final view = _currentAiView;
    if (view == null) {
      _showMessage('Chương này vẫn đang tải, hãy mở hiệu đính AI sau');
      return;
    }
    await showAiReaderSheet(
      context,
      controller: AiReadingController.instance,
      view: view,
      preset: _effectivePreset,
      bookId: widget.bookId,
      bookTitle: widget.title,
      chapterId: _chapter.itemId,
      chapterTitle: _chapter.title,
      temporaryOriginal: _aiTemporaryOriginal,
      onPreviewBlocked: (blocked) {
        Navigator.pop(context);
        _setState(() {
          _aiPreviewSourceStart = blocked.span.sourceStart;
          _aiPreviewSourceEnd = blocked.span.sourceEnd;
          _aiRevision = -1;
        });
        unawaited(_onAiChanged());
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(days: 1),
            content: const Text('Đang xem trước tạm thời sửa đổi AI bị chặn'),
            action: SnackBarAction(
              label: 'Thoát xem trước',
              onPressed: () {
                _aiPreviewSourceStart = null;
                _aiPreviewSourceEnd = null;
                _aiRevision = -1;
                unawaited(_onAiChanged());
              },
            ),
          ),
        );
      },
      onRefresh: (forceRefresh) => _requestAi(
        _chapterContent,
        _chapter.title,
        forceRefresh: forceRefresh,
        notifyErrors: false,
      ),
      onModeChanged: (mode) async {
        _aiTemporaryOriginal = false;
        await AiReadingController.instance.setBookDisplayMode(
          widget.bookId,
          mode,
        );
        _aiRevision = -1;
        await _onAiChanged();
      },
      onTemporaryOriginalChanged: (value) async {
        _aiTemporaryOriginal = value;
        _aiRevision = -1;
        await _onAiChanged();
      },
      onOpenEdit: _openAiEditDetails,
    );
  }

  Future<void> _onAiChanged() async {
    _tocAiStatusesFuture = null;
    if (_aiChangeRunning) {
      _aiChangeQueued = true;
      return;
    }
    _aiChangeRunning = true;
    try {
      do {
        _aiChangeQueued = false;
        await _runAiChangedOnce();
      } while (_aiChangeQueued && mounted);
    } finally {
      _aiChangeRunning = false;
    }
  }

  void _scheduleAiRetry(Duration delay) {
    _aiDeferTimer?.cancel();
    _aiDeferTimer = Timer(delay, () {
      if (mounted) unawaited(_onAiChanged());
    });
  }

  int _aiAnchorOffset() {
    final fromLayout = _chapterLayout?.sourceOffsetForDisplay(
      _textOffset,
      bias: TextBoundaryBias.start,
    );
    if (fromLayout != null) return fromLayout;
    final saved = _savedPosition?['textOffset'];
    if (saved is int) return saved;
    return _textOffset;
  }

  Future<void> _runAiChangedOnce() async {
    if (!mounted || _loading || _error != null) return;
    final controller = AiReadingController.instance;
    final liveStatus = controller.statusFor(widget.bookId, _chapter.itemId);
    final view = _currentAiView;
    final needsStatusRefresh =
        (liveStatus.running && view?.status != 'Đang hiệu đính') ||
        (liveStatus.error != null && view?.lastError != liveStatus.error);
    final known = controller.knownDisplayRevision(
      widget.bookId,
      _chapter.itemId,
      view?.snapshot.canonicalHash,
    );
    if (!needsStatusRefresh && known != null && known == _aiRevision) {
      // No composition change for this chapter. A prefetch status for another
      // chapter still gets the joined-window refresh below.
      _scheduleJoinedAiRefresh();
      return;
    }
    final previousRevision = _aiRevision;
    if (_selection != null || _narrationRange != null) {
      _aiRefreshTimer?.cancel();
      _aiRefreshTimer = Timer(const Duration(milliseconds: 500), () {
        if (mounted) unawaited(_onAiChanged());
      });
      return;
    }
    // Do not replace the page under a PageView animation. The turn callback
    // commits the new page first; only then is it safe to read its anchor.
    if (_paged && (_pagedKey.currentState?.isTurning ?? false)) {
      _scheduleAiRetry(const Duration(milliseconds: 260));
      return;
    }
    // System TTS keeps an audio queue built from the old display text. Applying
    // a new layout mid-sentence would make the wash point at shifted text.
    // Hold the visual update until playback stops or pauses.
    final listening = ListeningSession.instance;
    if (listening.matchesBook(widget.bookId) &&
        listening.matchesChapter(_chapter.itemId)) {
      if (listening.playing) {
        _aiDeferredForListening = true;
        _scheduleAiRetry(const Duration(milliseconds: 600));
        return;
      }
      // Paused TTS still owns an audio queue built from the old text. Stop it
      // before replacing the page; resuming would otherwise read stale text.
      await AudioPlaybackScope.stopSystemTtsForBook(context, widget.bookId);
      if (!mounted) return;
    }
    final beforeAnchor = _aiAnchorOffset();
    final result = await _replaceContent(_chapterContent, _chapter.title);
    if (!mounted || _loading || _error != null) return;
    // A chapter switch may have landed while composing.
    if (result.source != _chapterContent) return;
    // Composition exposes a content-derived display revision. Prefetch status,
    // stream progress, or another chapter's bookkeeping must not clear the
    // reader layout: only a different final display does.
    if (_aiRevision == previousRevision && previousRevision != -1) {
      _aiDeferredForListening = false;
      _scheduleJoinedAiRefresh();
      return;
    }
    // The user may have turned a page while composing. Anchor on the page
    // currently on screen, not the page that was current when composition
    // started. When the previous pass already tore down the layout, fall back
    // to the saved source offset so a queued AI revision cannot reset to 0.
    final anchor = _chapterLayout == null
        ? (_savedPosition?['textOffset'] as int?) ?? beforeAnchor
        : _aiAnchorOffset();
    _setState(() {
      _replacement = result;
      _chapterLayout = null;
      _layoutDisplayRevision = _aiRevision;
      _savedPosition = <String, dynamic>{
        'chapterId': _chapter.itemId,
        'positionVersion': 2,
        'textOffset': anchor.clamp(0, result.source.legacyText.length),
      };
      _needsRestore = true;
      _textOffset = anchor;
      _progressReady = false;
      // The old narration range points into the pre-AI text. Keep the wash
      // off until the next listening tick remaps it.
      _narrationRange = null;
    });
    if (result.error != null) {
      _showMessage(
        'Thay thế chương này thất bại, đã hiển thị văn bản gốc: ${result.error}',
      );
    }
    _aiDeferredForListening = false;
    _scheduleJoinedAiRefresh();
  }

  Chapter get _chapter => _chapters[_index];

  String? _editedChapterText(String chapterId) =>
      ReaderStyleStore.instance.chapterContentEdit(widget.bookId, chapterId);

  ChapterCache get _diskCache =>
      widget.chapterCache ?? ChapterCacheStore.instance;
  CachedBook get _cachedBook => CachedBook(
    id: widget.bookId,
    title: widget.title,
    cover: widget.cover,
    chapters: _sourceChapters,
  );

  Future<void> _load({
    bool startAtEnd = false,
    ReaderChapterTurn? chapterTurn,
    Map<String, dynamic>? restorePosition,
  }) async {
    if (_chapters.isEmpty) return;
    _resetAutoRead();
    _cancelVideoOpen();
    _locationHighlightTimer?.cancel();
    _locationHighlight = null;
    _progressPreviewActive = false;
    _pendingChapterPreview = null;
    _chapterPreviewFraction = null;
    AiReadingController.instance.cancelPrefetch();
    _aiPreviewSourceStart = null;
    _aiPreviewSourceEnd = null;
    final generation = ++_loadGeneration;
    _replacementCancellation?.cancel();
    ++_replacementGeneration;
    final chapter = _chapter;
    _saveTimer?.cancel();
    _setState(() {
      _loading = true;
      _progressReady = false;
      _error = null;
      _content = '';
      _replacement = null;
      _aiView = null;
      _aiRevision = -1;
      _displayRevision = -1;
      _translationAppliedKey = null;
      _chapterContent = ChapterContent(blocks: const []);
      _chapterLayout = null;
      _layoutMode = null;
      _textOffset = 0;
      _pageIndex = 0;
      _needsRestore = true;
      _requestedStartAtEnd = startAtEnd;
      _sessionActive = false;
      _chapterTurnRequest = chapterTurn;
    });
    if (_scrollController.hasClients) _scrollController.jumpTo(0);

    try {
      final loaded = await _chapterText(chapter);
      await _preferencesFuture;
      if (!mounted || generation != _loadGeneration) return;
      Map<String, dynamic>? saved;
      try {
        saved = restorePosition ?? await _history.load(widget.bookId);
        if (saved?['kind'] != null && saved?['kind'] != 'book') saved = null;
      } catch (_) {
        // History storage must not prevent an available chapter from opening.
      }
      if (!mounted || generation != _loadGeneration) return;
      // Cache updates may arrive while preferences/history are being read.
      final text =
          _editedChapterText(chapter.itemId) ??
          _chapterCache[chapter.itemId] ??
          loaded.text;
      final content = ChapterContent.fromCacheText(text);
      if (!_nativeEpub && content.withoutLeadingTitle(chapter.title).isEmpty) {
        throw const ApiException(
          'Chương này hiện không có nội dung để hiển thị, bạn có thể chuyển sang chương tiếp theo hoặc chọn chương khác từ mục lục',
        );
      }
      final replacement = await _replaceContent(content, chapter.title);
      if (!mounted || generation != _loadGeneration) return;
      final latestText =
          _editedChapterText(chapter.itemId) ?? _chapterCache[chapter.itemId];
      if (latestText != null && latestText != text) {
        await _load(
          startAtEnd: startAtEnd,
          chapterTurn: chapterTurn,
          restorePosition: restorePosition,
        );
        return;
      }
      final cacheKey = '${widget.bookId}\u0000${chapter.itemId}';
      final cachedIdeas = _ideasCache[cacheKey];
      final cachedUnderlines = _underlineCache[cacheKey];
      final ideas = cachedIdeas?.version == chapter.version
          ? cachedIdeas!.ideas
          : ChapterIdeas.empty;
      final underlines = cachedUnderlines?.version == chapter.version
          ? cachedUnderlines
          : null;
      _setState(() {
        _replacement = replacement;
        _content = text;
        _chapterContent = content;
        _savedPosition = saved;
        _loading = false;
        _keepChapterEndAnchor = startAtEnd;
        // Reuse the last known decorations when the same chapter version is
        // opened again. This keeps the first layout identical to the final one;
        // refetching below may still update them if the data changed.
        _ideas = ideas;
        _underlines = underlines?.ids ?? const {};
        _rangeUnderlines = underlines?.ranges ?? const [];
        if (cachedIdeas != null) ++_ideasRevision;
        if (underlines != null) ++_underlineRevision;
        _selection = null;
        _selectionBarOpen = false;
      });
      // 墨水屏切章刷一次：弹窗/翻页之外的残影来源。首章打开不闪
      // （_lastEinkRefreshChapterId 在 initState 已记为首章）。
      if (einkModeNotifier.value &&
          _lastEinkRefreshChapterId != chapter.itemId) {
        _lastEinkRefreshChapterId = chapter.itemId;
        unawaited(EinkRefreshService.instance.requestRefresh());
      }
      if (replacement.error != null) {
        _showMessage(
          'Thay thế chương này thất bại, đã hiển thị nguyên văn: ${replacement.error}',
        );
      }
      unawaited(_prefetchAround(_index));
      unawaited(
        _checkTranslationAfterLoad(content, chapter.title, chapter.itemId),
      );
      unawaited(_loadIdeas(chapter, generation));
      unawaited(_loadUnderlines());
      if (!loaded.fetched && content.needsRefresh()) {
        unawaited(
          _refreshCachedChapterWithImages(chapter, content, generation),
        );
      }
    } catch (e) {
      if (!mounted || generation != _loadGeneration) return;
      _stopAutoTurn();
      _setState(() {
        _error = '$e';
        _loading = false;
        _chapterTurnRequest = null;
      });
    }
  }

  Future<_LoadedChapter> _chapterText(
    Chapter chapter, {
    bool readDiskCache = true,
  }) async {
    final id = chapter.itemId;
    await ReaderStyleStore.instance.load();
    final edited = _editedChapterText(id);
    if (edited != null) return (text: edited, fetched: false);
    final cached = _chapterCache.remove(id);
    if (cached != null) {
      _chapterCache[id] = cached;
      return (text: cached, fetched: false);
    }
    final pending = _chapterRequests[id];
    if (pending != null) return pending;

    final request = _loadChapterText(chapter, readDiskCache: readDiskCache);
    _chapterRequests[id] = request;
    try {
      return await request;
    } finally {
      if (identical(_chapterRequests[id], request)) {
        _chapterRequests.remove(id);
      }
    }
  }

  bool get _usesChapterDiskCache =>
      !ImportedBookStore.isLocalBookId(widget.bookId) &&
      (!widget.localOnly || widget.bookId.startsWith('shuqi:'));

  ChapterIllustrationScope? _illustrationScopeFor(Chapter chapter) {
    final cache = _diskCache;
    if (!_usesChapterDiskCache || cache is! ChapterCacheStore) return null;
    return (cache: cache, bookId: widget.bookId, chapterId: chapter.itemId);
  }

  Future<void> _refreshCachedChapterWithImages(
    Chapter chapter,
    ChapterContent content,
    int generation,
  ) async {
    final scope = _illustrationScopeFor(chapter);
    if (scope != null &&
        content.hasImages &&
        !content.needsRefresh(refreshImageUrls: false)) {
      try {
        if (await scope.cache.hasOfflineIllustrations(
          scope.bookId,
          scope.chapterId,
          content.images.map((image) => image.url),
        )) {
          return;
        }
      } catch (_) {
        // An unavailable local image store leaves the regular refresh intact.
      }
    }
    if (mounted && generation == _loadGeneration) {
      await _refreshCachedChapter(chapter);
    }
  }

  Future<String?> _readChapterDiskCache(Chapter chapter) async {
    if (!_usesChapterDiskCache) return null;
    try {
      final cached = await _diskCache.read(
        bookId: widget.bookId,
        chapterId: chapter.itemId,
      );
      if (cached != null &&
          cached.trim().isNotEmpty &&
          !ChapterContent.fromCacheText(
            cached,
          ).withoutLeadingTitle(chapter.title).isEmpty) {
        return cached;
      }
    } catch (_) {
      // A storage failure must not prevent online reading.
    }
    return null;
  }

  Future<_LoadedChapter> _chapterTextForSearch(
    Chapter chapter,
    ReaderFullSearchCancellation cancellation,
  ) async {
    cancellation.throwIfCancelled();
    if (!mounted) throw StateError('Reader closed');
    await ReaderStyleStore.instance.load();
    cancellation.throwIfCancelled();
    if (!mounted) throw StateError('Reader closed');
    final edited = _editedChapterText(chapter.itemId);
    if (edited != null) return (text: edited, fetched: false);
    // Imported books use their private files. A shared reader request already
    // owns its network slot, so neither path should wait for search pacing.
    if (!_usesChapterDiskCache ||
        _chapterCache.containsKey(chapter.itemId) ||
        _chapterRequests.containsKey(chapter.itemId)) {
      return _chapterText(chapter);
    }
    final revision = _chapterCacheRevisions[chapter.itemId] ?? 0;
    final cached = await _readChapterDiskCache(chapter);
    cancellation.throwIfCancelled();
    if (!mounted) throw StateError('Reader closed');
    final latestEdited = _editedChapterText(chapter.itemId);
    if (latestEdited != null) return (text: latestEdited, fetched: false);
    if (cached != null &&
        revision == (_chapterCacheRevisions[chapter.itemId] ?? 0)) {
      _rememberChapter(chapter.itemId, cached);
      return (text: cached, fetched: false);
    }
    if (_chapterCache.containsKey(chapter.itemId) ||
        _chapterRequests.containsKey(chapter.itemId)) {
      return _chapterText(chapter);
    }
    // Do not register a cancelable wait in _chapterRequests: the foreground
    // reader can join that map and must not inherit a search cancellation.
    await cancellation.beforeNetworkFetch();
    cancellation.throwIfCancelled();
    if (!mounted) throw StateError('Reader closed');
    // Recheck memory/shared work after waiting, but do not put another disk
    // read between the network slot and the actual request start.
    return _chapterText(chapter, readDiskCache: false);
  }

  Future<String> _fetchChapter(Chapter chapter) async {
    final loader = widget.chapterLoader;
    final ChapterContent content;
    if (loader == null) {
      if (widget.bookId.startsWith('shuqi:') ||
          ImportedBookStore.isLocalBookId(widget.bookId)) {
        throw const ApiException(
          'Chương từ nguồn này chưa có cache, vui lòng mở lại từ chi tiết sách',
        );
      }
      if (PluginManager.instance.sourceSeparationEnabled) {
        final plugin = PluginManager.instance.resolvePluginForItemSource(
          _shelfEntry.source,
        );
        if (plugin == null || !plugin.supportsContent) {
          throw const ApiException(
            'Plugin nguồn truyện chính thức mặc định chưa được bật hoặc đã gỡ, vui lòng bật hoặc khôi phục plugin chính thức mặc định trước',
          );
        }
        final res = await PluginManager.instance.content(
          plugin,
          widget.bookId,
          chapter.itemId,
        );
        content = ChapterContent.fromPlainText(
          res.paragraphs.join('\n'),
          illustrationsChecked: true,
        );
      } else {
        final request = _chapterRequestHandles.start(chapter.itemId);
        try {
          content = await ApiClient.instance.withCancellation(
            request,
            () => ApiClient.instance.chapterContent(chapter.itemId),
          );
        } finally {
          _chapterRequestHandles.finish(chapter.itemId, request);
        }
      }
    } else {
      final text = await loader(chapter);
      content = ChapterContent.isStructuredCache(text)
          ? ChapterContent.fromCacheText(text)
          : ChapterContent.fromPlainText(text, illustrationsChecked: true);
    }
    if (content.withoutLeadingTitle(chapter.title).isEmpty) {
      throw const ApiException(
        'Chương này hiện không có nội dung để hiển thị, bạn có thể chuyển sang chương tiếp theo hoặc chọn chương khác từ mục lục',
      );
    }
    return content.toCacheText();
  }

  Future<void> _refreshCachedChapter(Chapter chapter) async {
    if (_editedChapterText(chapter.itemId) != null ||
        widget.localOnly ||
        ImportedBookStore.isLocalBookId(widget.bookId)) {
      return;
    }
    final pending = _chapterRefreshes[chapter.itemId];
    if (pending != null) return pending;
    final request = _upgradeChapter(chapter);
    _chapterRefreshes[chapter.itemId] = request;
    try {
      await request;
    } finally {
      if (identical(_chapterRefreshes[chapter.itemId], request)) {
        _chapterRefreshes.remove(chapter.itemId);
      }
    }
  }

  Future<void> _upgradeChapter(Chapter chapter) async {
    if (_editedChapterText(chapter.itemId) != null) return;
    final revision = _chapterCacheRevisions[chapter.itemId] ?? 0;
    try {
      final text = await _fetchChapter(chapter);
      if (!mounted ||
          _editedChapterText(chapter.itemId) != null ||
          revision != (_chapterCacheRevisions[chapter.itemId] ?? 0)) {
        return;
      }
      final content = ChapterContent.fromCacheText(text);
      // This request only refreshes an existing cache, even if its memory
      // entry was evicted while fetching. Partial content cannot improve it.
      if (!content.illustrationsChecked) return;
      var catalogReady = true;
      try {
        await _ensureCatalog();
      } catch (_) {
        catalogReady = false;
      }
      if (!mounted ||
          _editedChapterText(chapter.itemId) != null ||
          revision != (_chapterCacheRevisions[chapter.itemId] ?? 0)) {
        return;
      }
      final update = _onChapterContentAvailable(chapter, text);
      // The callback publishes its raw cache revision synchronously before
      // awaiting conversion. A newer batch may supersede it during that await.
      final publishedRevision = _chapterCacheRevisions[chapter.itemId] ?? 0;
      await update;
      if (!catalogReady ||
          !mounted ||
          _editedChapterText(chapter.itemId) != null ||
          publishedRevision != (_chapterCacheRevisions[chapter.itemId] ?? 0) ||
          _chapterCache[chapter.itemId] != text) {
        return;
      }
      try {
        await _diskCache.write(
          bookId: widget.bookId,
          chapterId: chapter.itemId,
          title: chapter.title,
          text: text,
        );
      } catch (_) {
        // A disk failure does not hide newly fetched illustrations.
      }
    } catch (_) {
      // Legacy text remains immediately readable, including while offline.
    }
  }

  void _rememberChapter(String id, String text) {
    _chapterCache.remove(id);
    _chapterCache[id] = text;
    while (_chapterCache.length > 5) {
      _chapterCache.remove(
        _chapterCache.keys.firstWhere((id) => id != _chapter.itemId),
      );
    }
  }

  // Note: 批量补图与预取共享缓存版本，迟到旧结果不能覆盖新图文；见
  // .agents/notes/implemented/bug-fix/2026-09-10-reader-illustrations.md
  Future<void> _onChapterContentAvailable(Chapter chapter, String text) async {
    // A cache hit must not invalidate an in-flight signature refresh.
    if (!mounted ||
        _editedChapterText(chapter.itemId) != null ||
        _chapterCache[chapter.itemId] == text) {
      return;
    }
    final fetched = ChapterContent.fromCacheText(text);
    final cached = _chapterCache[chapter.itemId];
    final previous = cached == null
        ? null
        : ChapterContent.fromCacheText(cached);
    final content = fetched.preferCompleteCache(previous);
    if (!identical(content, fetched)) return;
    _chapterCacheRevisions.update(
      chapter.itemId,
      (value) => value + 1,
      ifAbsent: () => 1,
    );
    _rememberChapter(chapter.itemId, text);
    // The same chapter may have been left and reopened while this one
    // deduplicated refresh was pending. Its identity still makes it current.
    if (_loading || chapter.itemId != _chapter.itemId || text == _content) {
      return;
    }
    final generation = ++_replacementGeneration;
    final loadGeneration = _loadGeneration;
    final replacement = await _replaceContent(content, chapter.title);
    if (!mounted ||
        _editedChapterText(chapter.itemId) != null ||
        generation != _replacementGeneration ||
        loadGeneration != _loadGeneration ||
        chapter.itemId != _chapter.itemId ||
        _chapterCache[chapter.itemId] != text) {
      return;
    }
    final hasImages = _chapterContent.hasImages;
    final restoring = _needsRestore;
    final offset = hasImages
        ? _chapterLayout?.sourceOffsetForDisplay(_textOffset) ?? _textOffset
        : _chapterLayout?.legacyOffsetForText(_textOffset) ?? _textOffset;
    _setState(() {
      if (restoring) {
        // A fast refresh may finish before the old cache's first layout.
        // Preserve the history/start-at-end request until it is restored.
        if (!hasImages && _savedPosition?['positionVersion'] == 2) {
          _savedPosition = {...?_savedPosition, 'positionVersion': 1};
        }
      } else {
        _savedPosition = {
          'chapterId': chapter.itemId,
          'positionVersion': hasImages ? 2 : 1,
          'textOffset': offset,
        };
        _requestedStartAtEnd = false;
      }
      _content = text;
      _chapterContent = content;
      _replacement = replacement;
      _selection = null;
      _chapterLayout = null;
      _layoutMode = null;
      _needsRestore = true;
      _progressReady = false;
    });
  }

  Future<void> _ensureCatalog() => _catalogFuture ??= _diskCache
      .saveBook(_cachedBook)
      .catchError((Object error) {
        _catalogFuture = null;
        throw error;
      });

  Future<_LoadedChapter> _loadChapterText(
    Chapter chapter, {
    bool readDiskCache = true,
  }) async {
    final edited = _editedChapterText(chapter.itemId);
    if (edited != null) return (text: edited, fetched: false);
    final revision = _chapterCacheRevisions[chapter.itemId] ?? 0;
    bool superseded() =>
        _editedChapterText(chapter.itemId) != null ||
        revision != (_chapterCacheRevisions[chapter.itemId] ?? 0);
    String? text = readDiskCache ? await _readChapterDiskCache(chapter) : null;
    if (superseded()) return _latestChapterText(chapter);
    final fetched = text == null;
    if (fetched) {
      try {
        text = await _fetchChapter(chapter);
      } catch (_) {
        if (superseded()) return _latestChapterText(chapter);
        rethrow;
      }
      if (superseded()) return _latestChapterText(chapter);
      var chapterSuperseded = false;
      if (mounted && _usesChapterDiskCache) {
        try {
          await _ensureCatalog();
          if (superseded()) {
            chapterSuperseded = true;
          } else if (mounted) {
            await _diskCache.write(
              bookId: widget.bookId,
              chapterId: chapter.itemId,
              title: chapter.title,
              text: text,
            );
          }
        } catch (_) {
          // Cache management reports storage errors; keep the fetched text usable.
        }
      }
      if (chapterSuperseded) return _latestChapterText(chapter);
    }
    if (superseded()) return _latestChapterText(chapter);
    if (mounted) _rememberChapter(chapter.itemId, text);
    return (text: text, fetched: fetched);
  }

  Future<_LoadedChapter> _latestChapterText(Chapter chapter) async {
    final edited = _editedChapterText(chapter.itemId);
    if (edited != null) return (text: edited, fetched: false);
    final cached = _chapterCache[chapter.itemId];
    return cached == null
        ? _loadChapterText(chapter)
        : (text: cached, fetched: false);
  }

  Future<void> _prefetchAround(int index) async {
    final nearby = <Chapter>[
      if (index > 0) _chapters[index - 1],
      if (index + 1 < _chapters.length) _chapters[index + 1],
    ];
    await Future.wait(
      nearby.map((chapter) async {
        try {
          await _chapterText(chapter);
        } catch (_) {
          // Prefetch is opportunistic; the foreground load still reports a
          // useful error and offers retry if this chapter is opened later.
        }
      }),
    );
  }
}
