import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:material_ui/material_ui.dart';

import '../services/imported_book_store.dart';
import '../services/pending_local_marks_store.dart';
import '../services/reader_bookmark_store.dart';
import '../services/reader_underline_store.dart';
import '../widgets/home/home_design.dart';
import '../widgets/settings/settings_widgets.dart';

/// Lists local-book bookmarks and underlines restored from a backup whose
/// original `local_*` id does not exist on this device, letting the user bind
/// them onto a newly imported local TXT/EPUB book.
class LocalMarksRebindPage extends StatefulWidget {
  const LocalMarksRebindPage({
    super.key,
    this.pendingStore,
    this.importedBookStore,
    this.bookmarkStore,
    this.underlineStore,
  });

  final PendingLocalMarksStore? pendingStore;
  final ImportedBookStore? importedBookStore;
  final ReaderBookmarkStore? bookmarkStore;
  final ReaderUnderlineStore? underlineStore;

  @override
  State<LocalMarksRebindPage> createState() => _LocalMarksRebindPageState();
}

class _LocalMarksRebindPageState extends State<LocalMarksRebindPage> {
  PendingLocalMarksStore get _pendingStore =>
      widget.pendingStore ?? PendingLocalMarksStore.instance;
  ImportedBookStore get _importedStore =>
      widget.importedBookStore ?? ImportedBookStore.instance;

  List<PendingLocalBookMarks> _pending = const [];
  List<ImportedBook> _localBooks = const [];
  bool _loading = true;
  String? _error;
  String? _busyBookId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final pending = await _pendingStore.list();
      var localBooks = const <ImportedBook>[];
      try {
        localBooks = await _importedStore.books();
      } catch (_) {
        // Keep pending records manageable even if imported-books root is absent.
      }
      if (!mounted) return;
      setState(() {
        _pending = pending;
        _localBooks = localBooks;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$error';
      });
    }
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _pickAndBind(PendingLocalBookMarks pending) async {
    if (_localBooks.isEmpty) {
      _snack('Hãy nhập sách TXT / EPUB cục bộ tương ứng vào kệ sách trước');
      return;
    }
    final sorted = [..._localBooks]
      ..sort((a, b) {
        final aMatch = PendingLocalBookMarks.isLikelyMatch(pending, a) ? 0 : 1;
        final bMatch = PendingLocalBookMarks.isLikelyMatch(pending, b) ? 0 : 1;
        if (aMatch != bMatch) return aMatch.compareTo(bMatch);
        return b.addedAt.compareTo(a.addedAt);
      });

    final picked = await showModalBottomSheet<ImportedBook>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) {
        final palette = HomePalette.of(sheetContext);
        return SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(sheetContext).height * 0.65,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Text(
                    'Chọn sách cục bộ đích',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      color: palette.ink,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  child: Text(
                    'Chờ liên kết: ${pending.displayTitle}'
                    '${pending.chapterCount > 0 ? '(${pending.chapterCount} chương)' : ''}',
                    style: TextStyle(fontSize: 12.5, color: palette.muted),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: sorted.length,
                    itemBuilder: (_, index) {
                      final book = sorted[index];
                      final recommended = PendingLocalBookMarks.isLikelyMatch(
                        pending,
                        book,
                      );
                      final detail = [
                        if (book.format.isNotEmpty) book.format.toUpperCase(),
                        '${book.chapters.length} chương',
                        if (book.author.isNotEmpty) book.author,
                      ].join(' · ');
                      return ListTile(
                        title: Row(
                          children: [
                            Flexible(
                              child: Text(
                                book.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (recommended) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: palette.accentText.withValues(
                                    alpha: 0.12,
                                  ),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  'Đề xuất',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: palette.accentText,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        subtitle: Text(detail),
                        onTap: () => Navigator.of(sheetContext).pop(book),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (picked == null || !mounted) return;
    final confirmed = await showSettingsConfirmDialog(
      context: context,
      title: 'Gắn với “${picked.title}”?',
      message:
          'Sẽ đưa ${pending.bookmarks.length} dấu trang,'
          '${pending.underlineCount} gạch chân liên kết với「${picked.title}」đã nhập trên máy này.'
          'Bản ghi cùng vị trí đã tồn tại sẽ được giữ lại.',
      confirmLabel: 'Xác nhận liên kết',
    );
    if (!confirmed || !mounted) return;
    setState(() => _busyBookId = pending.sourceBookId);
    try {
      final result = await _pendingStore.rebindToLocalBook(
        pending.sourceBookId,
        picked,
        bookmarkStore: widget.bookmarkStore,
        underlineStore: widget.underlineStore,
      );
      if (!mounted) return;
      final skippedNote = result.skipped > 0
          ? '(Bỏ qua ${result.skipped} bản ghi chương không khớp)'
          : '';
      _snack(
        'Đã liên kết: thêm ${result.bookmarks} dấu trang, ${result.underlines} gạch chân$skippedNote',
      );
      await _load();
    } catch (error) {
      if (!mounted) return;
      _snack('Gắn kết thất bại: $error');
    } finally {
      if (mounted) setState(() => _busyBookId = null);
    }
  }

  Future<void> _delete(PendingLocalBookMarks pending) async {
    final confirmed = await showSettingsConfirmDialog(
      context: context,
      title: 'Xóa bản ghi chờ liên kết này?',
      message:
          '「${pending.displayTitle}」 có ${pending.bookmarks.length} dấu trang và '
          '${pending.underlineCount} gạch chân sẽ bị xóa, không thể khôi phục.',
      confirmLabel: 'Xóa',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    try {
      await _pendingStore.delete(pending.sourceBookId);
      if (!mounted) return;
      _snack('Đã xóa bản ghi chờ liên kết');
      await _load();
    } catch (error) {
      if (!mounted) return;
      _snack('Xóa thất bại: $error');
    }
  }

  Future<void> _deleteAll() async {
    if (_pending.isEmpty) return;
    final confirmed = await showSettingsConfirmDialog(
      context: context,
      title: 'Xóa sạch toàn bộ bản ghi chờ liên kết?',
      message:
          'Tổng cộng dấu liên kết chờ xử lý của ${_pending.length} cuốn sách trên máy, sau khi xóa không thể khôi phục.',
      confirmLabel: 'Xóa tất cả',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    try {
      await _pendingStore.clear();
      if (!mounted) return;
      _snack('Đã xóa sạch bản ghi chờ liên kết');
      await _load();
    } catch (error) {
      if (!mounted) return;
      _snack('Xóa thất bại: $error');
    }
  }

  String _subtitle(PendingLocalBookMarks item) {
    final parts = <String>[
      '${item.bookmarks.length} dấu trang · ${item.underlineCount} gạch chân',
      if (item.format.isNotEmpty) item.format.toUpperCase(),
      if (item.chapterCount > 0) '${item.chapterCount} chương',
    ];
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final palette = HomePalette.of(context);
    return SettingsScaffold(
      title: 'Dấu sách cục bộ chờ liên kết',
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Đọc bản ghi chờ liên kết thất bại',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: palette.ink,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12.5, color: palette.muted),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton(
                      onPressed: _load,
                      child: const Text('Thử lại'),
                    ),
                  ],
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              children: [
                if (_pending.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: SettingsGroupCard(
                      children: [
                        SettingsRow(
                          icon: LucideIcons.circle_check,
                          title:
                              'Không có dấu hiệu sách cục bộ nào chờ liên kết',
                          subtitle: 'Sau khi khôi phục bản sao lưu chứa sách điện tử local, dấu trang và gạch chân chưa khớp sẽ xuất hiện tại đây.',
                        ),
                      ],
                    ),
                  )
                else ...[
                  if (_localBooks.isEmpty) ...[
                    SettingsGroupCard(
                      children: [
                        SettingsRow(
                          icon: LucideIcons.info,
                          title: 'Máy này chưa nhập sách điện tử cục bộ',
                          subtitle: 'Hãy nhập tệp TXT / EPUB tương ứng vào kệ sách trước, rồi quay lại đây để liên kết.',
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                  ],
                  const SettingsSectionHeader(title: 'Sách local chờ liên kết'),
                  const SizedBox(height: 8),
                  SettingsGroupCard(
                    children: [
                      for (final item in _pending)
                        SettingsRow(
                          key: ValueKey(
                            'local-marks-pending-${item.sourceBookId}',
                          ),
                          icon: LucideIcons.bookmark,
                          title: item.displayTitle,
                          subtitle: _subtitle(item),
                          trailing: _busyBookId == item.sourceBookId
                              ? const SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    TextButton(
                                      key: ValueKey(
                                        'local-marks-bind-${item.sourceBookId}',
                                      ),
                                      onPressed: _localBooks.isEmpty
                                          ? null
                                          : () => _pickAndBind(item),
                                      child: const Text('Gắn kết'),
                                    ),
                                    IconButton(
                                      tooltip: 'Xóa bản ghi chờ liên kết',
                                      icon: Icon(
                                        LucideIcons.trash,
                                        size: 18,
                                        color: palette.muted,
                                      ),
                                      onPressed: () => _delete(item),
                                    ),
                                  ],
                                ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextButton(
                    onPressed: _deleteAll,
                    child: const Text('Xóa sạch toàn bộ bản ghi chờ liên kết'),
                  ),
                ],
              ],
            ),
    );
  }
}
