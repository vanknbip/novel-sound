import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/media_item.dart';
import '../../services/reader_full_search.dart';
import '../../services/reader_preferences.dart';
import 'reader_theme.dart';

enum _SearchOrder { combined, mentions, chapter }

/// Classic reader's full-book search. The controller keeps only bounded
/// excerpts; chapters are loaded sequentially through the reader's cache API.
class ReaderFullSearchPanel extends StatefulWidget {
  const ReaderFullSearchPanel({
    super.key,
    required this.chapters,
    required this.loadChapter,
    this.loadChapterForSearch,
    required this.preset,
    this.initialQuery = '',
  });

  final List<Chapter> chapters;
  final ReaderFullSearchLoader loadChapter;
  final ReaderFullSearchCancellableLoader? loadChapterForSearch;
  final ReaderThemePreset preset;
  final String initialQuery;

  @override
  State<ReaderFullSearchPanel> createState() => _ReaderFullSearchPanelState();
}

class _ReaderFullSearchPanelState extends State<ReaderFullSearchPanel> {
  final _query = TextEditingController();
  final _scroll = ScrollController();
  late final _networkClock = GestureBinding.instance.samplingClock.stopwatch()
    ..start();
  late final _search = ReaderFullSearchController(
    chapters: widget.chapters,
    loadChapter: widget.loadChapter,
    loadChapterForSearch: widget.loadChapterForSearch,
    networkElapsed: () => _networkClock.elapsed,
  );
  Timer? _debounce;
  _SearchOrder _order = _SearchOrder.combined;
  String _lastQuery = '';
  bool _lastComposing = false;

  bool get _composing =>
      _query.value.composing.isValid && !_query.value.composing.isCollapsed;

  @override
  void initState() {
    super.initState();
    _query.addListener(_edited);
    _search.addListener(_updated);
    if (widget.initialQuery.isNotEmpty) _query.text = widget.initialQuery;
  }

  void _updated() {
    if (mounted) setState(() {});
  }

  void _edited() {
    // Moving the caret must not restart a full-book network search.
    if (_lastQuery == _query.text && _lastComposing == _composing) return;
    _lastQuery = _query.text;
    _lastComposing = _composing;
    _debounce?.cancel();
    // Clear old rows immediately, including while the IME owns its composition.
    unawaited(_search.search(''));
    if (_scroll.hasClients) _scroll.jumpTo(0);
    if (!_composing &&
        _query.text.trim().isNotEmpty &&
        _query.text.trim().length <= 120) {
      _debounce = Timer(const Duration(milliseconds: 300), _submit);
    }
  }

  void _submit() {
    _debounce?.cancel();
    if (_composing) return;
    unawaited(_search.search(_query.text));
  }

  String get _status {
    final state = _search.state;
    if (_composing) return 'Tìm kiếm sau khi nhập xong';
    if (_query.text.trim().isEmpty)
      return 'Tìm kiếm toàn bộ nội dung sách, nhấn kết quả để nhảy tới văn bản gốc';
    if (_query.text.trim().length > 120)
      return 'Văn bản tìm kiếm hãy giữ trong 120 ký tự';
    if (state.query.isEmpty) return 'Chuẩn bị tìm kiếm…';
    final scope = 'Đã tìm kiếm ${state.scanned}/${state.total} chương';
    final matches = '${state.matchCount} chỗ khớp';
    if (state.running) return '$scope · $matches';
    if (state.cancelled) return 'Đã dừng · $scope · $matches';
    if (state.failedChapters.isNotEmpty) {
      return '$scope · $matches · ${state.failedChapters.length} chương không tìm kiếm được';
    }
    return 'Toàn bộ sách ${state.total} chương · $matches';
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.removeListener(_updated);
    _search.dispose();
    _networkClock.stop();
    _query.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final preset = widget.preset;
    final state = _search.state;
    final groups = [...state.groups];
    // Combined uses reading order, preserving a stable result list as more
    // chapters arrive. Mentions sorts by the complete count, not visible rows.
    if (_order == _SearchOrder.mentions) {
      groups.sort((a, b) {
        final count = b.count.compareTo(a.count);
        return count != 0 ? count : a.chapterIndex.compareTo(b.chapterIndex);
      });
    }
    final rows = <Object>[];
    for (final group in groups) {
      rows.add(group);
      for (var index = 0; index < group.hits.length; index++) {
        rows.add((group.hits[index], index));
      }
      if (group.truncated) {
        rows.add(
          'Chương này hiển thị ${group.hits.length}/${group.count} vị trí, hãy thu hẹp từ khóa để xem các kết quả còn lại',
        );
      }
    }
    final height = MediaQuery.sizeOf(context).height;
    return Theme(
      data: preset.theme(Theme.of(context)),
      child: Material(
        color: preset.paletteOf(context).sheetColor,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        clipBehavior: Clip.antiAlias,
        // showJellySheet already constrains the surface above the keyboard.
        child: SizedBox(
          height: height * .9,
          child: SafeArea(
            top: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 20, 8, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          key: const ValueKey('reader-full-search-field'),
                          controller: _query,
                          textInputAction: TextInputAction.search,
                          onSubmitted: (_) => _submit(),
                          style: TextStyle(
                            color: preset.paletteOf(context).textColor,
                            fontSize: 16,
                          ),
                          decoration: InputDecoration(
                            hintText: 'Tìm kiếm toàn văn',
                            labelText: 'Tìm kiếm toàn văn',
                            floatingLabelBehavior: FloatingLabelBehavior.never,
                            filled: true,
                            fillColor: preset.paletteOf(context).fieldColor,
                            prefixIcon: Icon(
                              Icons.search,
                              color: preset.paletteOf(context).mutedTextColor,
                            ),
                            suffixIcon: _query.text.isEmpty
                                ? null
                                : IconButton(
                                    tooltip: 'Xóa sạch tìm kiếm',
                                    onPressed: _query.clear,
                                    icon: const Icon(Icons.close, size: 20),
                                  ),
                            border: OutlineInputBorder(
                              borderSide: BorderSide.none,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            contentPadding: const EdgeInsets.symmetric(
                              vertical: 14,
                              horizontal: 12,
                            ),
                          ),
                        ),
                      ),
                      TextButton(
                        key: const ValueKey('reader-full-search-close'),
                        onPressed: () => Navigator.of(context).pop(),
                        style: TextButton.styleFrom(
                          foregroundColor: preset.paletteOf(context).textColor,
                          minimumSize: const Size(56, 48),
                        ),
                        child: const Text('Hủy'),
                      ),
                    ],
                  ),
                ),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      for (final order in _SearchOrder.values)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            key: ValueKey(
                              'reader-full-search-order-${order.name}',
                            ),
                            label: Text(switch (order) {
                              _SearchOrder.combined => 'Tổng hợp',
                              _SearchOrder.mentions => 'Nhắc đến nhiều nhất',
                              _SearchOrder.chapter => 'Theo thứ tự chương',
                            }),
                            selected: order == _order,
                            selectedColor: preset
                                .paletteOf(context)
                                .accentColor
                                .withValues(alpha: .12),
                            labelStyle: TextStyle(
                              color: order == _order
                                  ? preset.paletteOf(context).accentColor
                                  : preset.paletteOf(context).textColor,
                            ),
                            onSelected: (_) => setState(() => _order = order),
                          ),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 8, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Semantics(
                          liveRegion: !state.running,
                          child: Text(
                            _status,
                            key: const ValueKey('reader-full-search-status'),
                            style: TextStyle(
                              color: preset.paletteOf(context).mutedTextColor,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ),
                      if (state.running)
                        TextButton(
                          onPressed: _search.cancel,
                          child: const Text('Dừng'),
                        )
                      else if (state.cancelled ||
                          state.failedChapters.isNotEmpty)
                        TextButton(
                          onPressed: _submit,
                          child: const Text('Tìm kiếm lại'),
                        ),
                    ],
                  ),
                ),
                if (state.running)
                  LinearProgressIndicator(
                    minHeight: 2,
                    value: state.total == 0
                        ? null
                        : state.scanned / state.total,
                    color: preset.paletteOf(context).accentColor,
                  ),
                Expanded(
                  child: rows.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              _emptyMessage,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: preset.paletteOf(context).mutedTextColor,
                                fontSize: 14,
                              ),
                            ),
                          ),
                        )
                      : ListView.builder(
                          key: const ValueKey('reader-full-search-results'),
                          controller: _scroll,
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                          itemCount: rows.length,
                          itemBuilder: (_, index) => switch (rows[index]) {
                            ReaderFullSearchGroup group => Padding(
                              padding: const EdgeInsets.fromLTRB(4, 22, 4, 10),
                              child: Text(
                                '${group.chapter.title} · ${group.count} chỗ',
                                style: TextStyle(
                                  color: preset
                                      .paletteOf(context)
                                      .mutedTextColor,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                            (ReaderFullSearchHit hit, int hitIndex) => _result(
                              context,
                              hit,
                              hitIndex,
                            ),
                            String message => Padding(
                              padding: const EdgeInsets.all(8),
                              child: Text(
                                message,
                                style: TextStyle(
                                  color: preset
                                      .paletteOf(context)
                                      .mutedTextColor,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                            _ => const SizedBox.shrink(),
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String get _emptyMessage {
    final state = _search.state;
    if (_query.text.trim().isEmpty)
      return 'Nhập từ khóa, tìm trong toàn bộ sách';
    if (_query.text.trim().length > 120 || _composing) return '';
    if (state.running || state.query.isEmpty)
      return 'Đang tìm kiếm từng chương, có thể dừng bất cứ lúc nào';
    if (state.cancelled)
      return 'Tìm kiếm đã dừng, tìm lại có thể tiếp tục tìm toàn sách';
    if (state.failedChapters.isNotEmpty)
      return 'Không tìm thấy nội dung khớp trong các chương đã tìm kiếm\nMột số chương không tải được, vui lòng tìm kiếm lại';
    return 'Không tìm thấy nội dung liên quan, đổi từ khóa thử xem';
  }

  Widget _result(BuildContext context, ReaderFullSearchHit hit, int index) {
    final preset = widget.preset;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: preset.paletteOf(context).fieldColor,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('reader-full-search-result-${hit.chapterIndex}-$index'),
          onTap: () => Navigator.of(context).pop(hit),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Text.rich(
                TextSpan(
                  style: TextStyle(
                    color: preset.paletteOf(context).textColor,
                    fontSize: 16,
                    height: 1.65,
                  ),
                  children: [
                    TextSpan(text: hit.excerpt.substring(0, hit.excerptStart)),
                    TextSpan(
                      text: hit.excerpt.substring(
                        hit.excerptStart,
                        hit.excerptEnd,
                      ),
                      style: TextStyle(
                        color: preset.paletteOf(context).accentColor,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    TextSpan(text: hit.excerpt.substring(hit.excerptEnd)),
                  ],
                ),
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
