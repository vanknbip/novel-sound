import 'package:material_ui/material_ui.dart';

import '../../../models/media_item.dart';
import '../../../services/ai_reading/ai_backup.dart';
import '../../../services/ai_reading/ai_chapter_snapshot.dart';
import '../../../services/ai_reading/ai_controller.dart';
import '../../../services/ai_reading/ai_feedback.dart';
import '../../../services/ai_reading/ai_models.dart';
import '../../../services/ai_reading/ai_store.dart';
import '../../../services/chapter_text_formatter.dart';
import '../../../services/imported_book_store.dart';
import '../../../services/reader_chapter_order.dart';
import '../../../widgets/ai_reading/ai_ui.dart';
import '../../../widgets/home/home_design.dart';
import '../../../widgets/settings/settings_widgets.dart';
import 'ai_settings_widgets.dart';

/// Pending feedback and book prompts from local books whose ids changed.
/// Feedback requires a matching chapter hash and source offsets. Book prompts
/// instead require explicit confirmation of the currently imported book.
class AiLocalRebindPage extends StatefulWidget {
  const AiLocalRebindPage({super.key, this.bookId, this.title});

  final String? bookId;
  final String? title;

  @override
  State<AiLocalRebindPage> createState() => _AiLocalRebindPageState();
}

class _AiLocalRebindPageState extends State<AiLocalRebindPage> {
  List<AiPendingBinding> _bindings = const [];
  List<Chapter> _chapters = const [];
  List<Chapter> _sourceChapters = const [];
  VoidCallback? _unsubscribeOrder;
  Chapter? _chapter;
  AiChapterSnapshot? _snapshot;
  bool _loading = true;
  bool _snapshotLoading = false;
  String? _error;
  String? _snapshotError;
  String? _busyBindingId;

  @override
  void initState() {
    super.initState();
    final bookId = widget.bookId;
    if (bookId != null) {
      _unsubscribeOrder = ReaderChapterOrder.instance.subscribe(
        bookId,
        () async {
          if (!mounted) return;
          setState(() {
            _chapters = ReaderChapterOrder.instance.chapters(
              bookId,
              _sourceChapters,
            );
          });
        },
      );
    }
    _load();
  }

  @override
  void dispose() {
    _unsubscribeOrder?.call();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await AiReadingController.instance.init();
      final bindings = await AiStore.instance.pendingBindings();
      bindings.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      var chapters = const <Chapter>[];
      final bookId = widget.bookId;
      if (bookId != null && bookId.startsWith('local_')) {
        await ReaderChapterOrder.instance.load();
        final book = await ImportedBookStore.instance.book(bookId);
        _sourceChapters = book?.chapters ?? const [];
        chapters = ReaderChapterOrder.instance.chapters(
          bookId,
          _sourceChapters,
        );
      }
      if (!mounted) return;
      final previous = _chapter?.itemId;
      setState(() {
        _bindings = bindings;
        _chapters = chapters;
        _chapter = chapters.isEmpty
            ? null
            : chapters.firstWhere(
                (chapter) => chapter.itemId == previous,
                orElse: () => chapters.first,
              );
        _loading = false;
      });
      if (_chapter != null &&
          bindings.any((binding) => binding.aggregate != null)) {
        await _loadSnapshot(_chapter!);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$error';
      });
    }
  }

  Future<void> _loadSnapshot(Chapter chapter) async {
    final bookId = widget.bookId;
    if (bookId == null) return;
    setState(() {
      _snapshotLoading = true;
      _snapshotError = null;
      _snapshot = null;
    });
    try {
      final text = await ImportedBookStore.instance.chapterText(
        bookId,
        chapter.itemId,
      );
      final content = ChapterContent.fromPlainText(text);
      final snapshot = AiChapterSnapshotBuilder.fromContent(
        content,
        chapter.title,
      );
      if (!mounted || _chapter?.itemId != chapter.itemId) return;
      setState(() {
        _snapshot = snapshot;
        _snapshotLoading = false;
      });
    } catch (error) {
      if (!mounted || _chapter?.itemId != chapter.itemId) return;
      setState(() {
        _snapshotLoading = false;
        _snapshotError = '$error';
      });
    }
  }

  Future<void> _pickChapter() async {
    if (_chapters.isEmpty) return;
    final picked = await showModalBottomSheet<Chapter>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) {
        final palette = HomePalette.of(context);
        return SafeArea(
          child: SizedBox(
            height: MediaQuery.of(context).size.height * 0.72,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Text(
                    'Chọn chương',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      color: palette.ink,
                    ),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: _chapters.length,
                    itemBuilder: (context, index) {
                      final chapter = _chapters[index];
                      final selected = chapter.itemId == _chapter?.itemId;
                      return ListTile(
                        title: Text(
                          chapter.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: selected
                            ? Icon(
                                Icons.check,
                                color: HomePalette.accentOf(context),
                              )
                            : null,
                        onTap: () => Navigator.of(context).pop(chapter),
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
    setState(() => _chapter = picked);
    await _loadSnapshot(picked);
  }

  bool _matches(AiPendingBinding binding) {
    final aggregate = binding.aggregate;
    if (aggregate == null) {
      return widget.bookId?.startsWith('local_') == true &&
          _chapters.isNotEmpty;
    }
    final snapshot = _snapshot;
    if (snapshot == null) return false;
    if (binding.canonicalHash != snapshot.canonicalHash ||
        binding.canonicalVersion != snapshot.canonicalVersion) {
      return false;
    }
    return AiFeedbackService.aggregateFitsSnapshot(aggregate, snapshot);
  }

  Future<void> _bind(AiPendingBinding binding) async {
    final pendingAggregate = binding.aggregate;
    if (pendingAggregate == null) {
      await _bindPrompt(binding);
      return;
    }
    final bookId = widget.bookId;
    final chapter = _chapter;
    final snapshot = _snapshot;
    if (bookId == null || chapter == null || snapshot == null) return;
    if (!_matches(binding)) {
      aiShowSnack(
        context,
        'Hash nội dung chương hiện tại không khớp, không thể liên kết',
      );
      return;
    }
    final existing = await AiStore.instance.aggregate(
      bookId: bookId,
      chapterId: chapter.itemId,
      canonicalVersion: snapshot.canonicalVersion,
      canonicalHash: snapshot.canonicalHash,
    );
    if (existing != null) {
      if (!mounted) return;
      aiShowSnack(
        context,
        'Chương này đã có phản hồi, vui lòng xử lý trước trong quản lý phản hồi',
      );
      return;
    }
    if (!mounted) return;
    final confirmed = await showSettingsConfirmDialog(
      context: context,
      title: 'Gắn với chương này?',
      message:
          'Sẽ đưa ${pendingAggregate.cases.length} phản hồi,'
          '${pendingAggregate.protections.length} mục bảo vệ liên kết với「${chapter.title}」.'
          'Việc gắn chỉ tạo ánh xạ chương, không viết lại nội dung.',
      confirmLabel: 'Xác nhận liên kết',
    );
    if (!confirmed || !mounted) return;
    setState(() => _busyBindingId = binding.id);
    try {
      final aggregate = AiFeedbackService.rebindAggregate(
        aggregate: pendingAggregate,
        bookId: bookId,
        chapterId: chapter.itemId,
      );
      await AiStore.instance.putAggregate(aggregate);
      await AiStore.instance.deletePending(binding.id);
      AiReadingController.instance.notifyExternalDataChanged();
      if (!mounted) return;
      aiShowSnack(context, 'Đã liên kết tới 「${chapter.title}」');
      await _load();
    } catch (error) {
      if (!mounted) return;
      aiShowSnack(context, 'Gắn kết thất bại: $error');
    } finally {
      if (mounted) setState(() => _busyBindingId = null);
    }
  }

  Future<void> _bindPrompt(AiPendingBinding binding) async {
    final bookId = widget.bookId;
    if (bookId == null || !_matches(binding)) return;
    final confirmed = await showSettingsConfirmDialog(
      context: context,
      title: 'Gắn với cuốn này?',
      message:
          'Sẽ liên kết prompt từ nguồn ${binding.sourceBookId} với 「${widget.title ?? bookId}」.'
          'Hãy xác nhận đây là cùng một cuốn sách; prompt hiện có của sách sẽ được giữ lại.\n\n'
          '${binding.behaviorPrompt}',
      confirmLabel: 'Xác nhận liên kết',
    );
    if (!confirmed || !mounted) return;
    setState(() => _busyBindingId = binding.id);
    try {
      await AiBackupService.instance.bindBookPrompt(binding, bookId);
      if (!mounted) return;
      aiShowSnack(context, 'Prompt của cuốn này đã được liên kết');
      await _load();
    } catch (error) {
      if (!mounted) return;
      aiShowSnack(context, 'Gắn kết thất bại: $error');
    } finally {
      if (mounted) setState(() => _busyBindingId = null);
    }
  }

  Future<void> _delete(AiPendingBinding binding) async {
    final confirmed = await showSettingsConfirmDialog(
      context: context,
      title: 'Xóa bản ghi chờ xử lý này?',
      message: 'Sau khi xóa không thể liên kết lại tài sản này và không thể khôi phục.',
      confirmLabel: 'Xóa',
      destructive: true,
    );
    if (!confirmed) return;
    try {
      await AiStore.instance.deletePending(binding.id);
      if (!mounted) return;
      aiShowSnack(context, 'Đã xóa');
      await _load();
    } catch (error) {
      if (!mounted) return;
      aiShowSnack(context, 'Xóa thất bại: $error');
    }
  }

  Future<void> _deleteAll() async {
    if (_bindings.isEmpty) return;
    final confirmed = await showSettingsConfirmDialog(
      context: context,
      title: 'Xóa tất cả bản ghi chờ xử lý?',
      message:
          'Tổng cộng ${_bindings.length} mục, sau khi xóa không thể khôi phục.',
      confirmLabel: 'Xóa tất cả',
      destructive: true,
    );
    if (!confirmed) return;
    try {
      for (final binding in _bindings) {
        await AiStore.instance.deletePending(binding.id);
      }
      if (!mounted) return;
      aiShowSnack(context, 'Đã xóa tất cả bản ghi chờ xử lý');
      await _load();
    } catch (error) {
      if (!mounted) return;
      aiShowSnack(context, 'Xóa thất bại: $error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = HomePalette.of(context);
    return SettingsScaffold(
      title: 'Sách cục bộ chờ liên kết',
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
                      'Đọc bản ghi chờ xử lý thất bại',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: palette.ink,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _error ?? '',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.4,
                        color: palette.muted,
                      ),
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
                if (_chapters.isNotEmpty &&
                    _bindings.any((binding) => binding.aggregate != null)) ...[
                  const SettingsSectionHeader(title: 'Khớp chương'),
                  const SizedBox(height: 8),
                  SettingsGroupCard(
                    children: [
                      SettingsRow(
                        icon: Icons.menu_book_outlined,
                        title: 'Chương hiện tại',
                        subtitle: _snapshotLoading
                            ? 'Đang kiểm tra nội dung…'
                            : _snapshotError != null
                            ? 'Đọc nội dung thất bại'
                            : _chapter?.title ?? 'Chưa chọn',
                        value: 'Chọn',
                        onTap: _pickChapter,
                      ),
                    ],
                  ),
                ],
                if (_bindings.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: AiInfoCard(
                      title: 'Không có bản ghi nào chờ xử lý',
                      body: 'Sau khi khôi phục sao lưu sách local, phản hồi cũ và prompt của cuốn này sẽ xuất hiện tại đây.',
                      icon: Icons.check_circle_outline,
                      tone: AiStatusTone.ok,
                    ),
                  )
                else ...[
                  const SizedBox(height: 16),
                  const SettingsSectionHeader(title: 'Chờ xử lý'),
                  const SizedBox(height: 8),
                  SettingsGroupCard(
                    children: [
                      for (final binding in _bindings)
                        SettingsRow(
                          title: binding.title.isEmpty
                              ? 'Chương chưa đặt tên'
                              : binding.title,
                          subtitle: binding.aggregate == null
                              ? 'Sách nguồn ${binding.sourceBookId}, vui lòng xác nhận sách rồi liên kết'
                              : 'Chương nguồn ${binding.sourceChapterId},'
                                    'Trường hợp kiểm tra ${binding.aggregate!.cases.length} mục,'
                                    '${aiFormatDateTime(binding.createdAt)}',
                          trailing: _bindingTrailing(binding, palette),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 16),
                OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: palette.ink,
                    side: BorderSide(color: palette.line),
                    minimumSize: const Size.fromHeight(46),
                  ),
                  child: const Text('Tạm thời không liên kết'),
                ),
                if (_bindings.isNotEmpty)
                  TextButton(
                    onPressed: _deleteAll,
                    child: const Text('Xóa tất cả mục chờ xử lý'),
                  ),
              ],
            ),
    );
  }

  Widget _bindingTrailing(AiPendingBinding binding, HomePalette palette) {
    if ((_snapshotLoading && binding.aggregate != null) ||
        _busyBindingId == binding.id) {
      return const SizedBox(
        width: 22,
        height: 22,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    }
    final delete = IconButton(
      tooltip: 'Xóa bản ghi chờ xử lý',
      visualDensity: VisualDensity.compact,
      icon: Icon(Icons.delete_outline, size: 20, color: palette.muted),
      onPressed: () => _delete(binding),
    );
    if (_chapter == null || !_matches(binding)) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Không khớp',
            style: TextStyle(fontSize: 12.5, color: palette.muted),
          ),
          delete,
        ],
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextButton(
          onPressed: () => _bind(binding),
          child: const Text('Gắn kết'),
        ),
        delete,
      ],
    );
  }
}
