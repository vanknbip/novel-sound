import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../../../services/ai_reading/ai_feedback.dart';
import '../../../services/ai_reading/ai_models.dart';
import '../../../services/chapter_cache_store.dart';
import '../../../services/reader_chapter_order.dart';
import '../../../widgets/ai_reading/ai_ui.dart';
import '../../../widgets/home/home_design.dart';
import '../../../widgets/home/home_sheet.dart';
import '../../../widgets/settings/settings_widgets.dart';
import 'ai_feedback_widgets.dart';

/// 打开一条反馈的详情面板。面板里的每一次成功修改都会回调 [onChanged]，
/// 调用方据此重新加载书籍统计。
Future<void> showAiFeedbackDetailSheet(
  BuildContext context, {
  required AiFeedbackCase feedback,
  required AiChapterSnapshot snapshot,
  VoidCallback? onChanged,
}) {
  final palette = HomePalette.of(context);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: homeSheetColor(palette),
    clipBehavior: Clip.antiAlias,
    shape: homeSheetShape(palette, top: HomeSheetFrame.radius),
    builder: (_) => AiFeedbackDetailSheet(
      feedback: feedback,
      snapshot: snapshot,
      onChanged: onChanged,
    ),
  );
}

/// 反馈详情：原文锚点、断言、修订记录、保护开关和生命周期操作。
///
/// [snapshot] 必须是这条反馈绑定的正文版本；版本不一致时更新会写进另一个
/// 章节快照，所以这里显式拒绝编辑，只保留归档、删除等按反馈自身版本执行
/// 的操作。
class AiFeedbackDetailSheet extends StatefulWidget {
  const AiFeedbackDetailSheet({
    super.key,
    required this.feedback,
    required this.snapshot,
    this.onChanged,
  });

  final AiFeedbackCase feedback;
  final AiChapterSnapshot snapshot;
  final VoidCallback? onChanged;

  @override
  State<AiFeedbackDetailSheet> createState() => _AiFeedbackDetailSheetState();
}

class _AiFeedbackDetailSheetState extends State<AiFeedbackDetailSheet> {
  late AiFeedbackCase _case;
  List<AiFeedbackProtection> _protections = const [];
  bool _busy = false;
  String? _notice;
  bool _noticeIsError = false;
  bool _techOpen = false;
  String? _chapterTitle;
  int? _chapterIndex;
  VoidCallback? _unsubscribeOrder;

  @override
  void initState() {
    super.initState();
    _case = widget.feedback;
    _unsubscribeOrder = ReaderChapterOrder.instance.subscribe(
      _case.bookId,
      () async {
        if (mounted) await _loadChapterLabel();
      },
    );
    unawaited(_refresh());
    unawaited(_loadChapterLabel());
  }

  @override
  void dispose() {
    _unsubscribeOrder?.call();
    super.dispose();
  }

  bool get _versionMatches =>
      _case.canonicalHash == widget.snapshot.canonicalHash &&
      _case.canonicalVersion == widget.snapshot.canonicalVersion;

  bool get _protects => aiFeedbackProtects(_case);

  /// 只有「当前正文版本 + 生效中」的反馈才能改内容。归档或删除状态下
  /// 更新会顺带重建保护，所以先恢复再编辑。
  bool get _canEdit =>
      _versionMatches && _case.status == AiFeedbackStatus.active;

  String? get _editBlockedReason {
    if (!_versionMatches)
      return 'Phiên bản nguyên văn đã thay đổi, tạm thời không thể chỉnh sửa nội dung';
    if (_case.status != AiFeedbackStatus.active)
      return 'Hãy khôi phục phản hồi này trước mới sửa được';
    return null;
  }

  AiFeedbackProtection? get _latestProtection {
    AiFeedbackProtection? latest;
    for (final protection in _protections) {
      if (latest == null || protection.updatedAt.isAfter(latest.updatedAt)) {
        latest = protection;
      }
    }
    return latest;
  }

  Future<void> _refresh() async {
    try {
      final aggregate = await AiFeedbackService.instance.aggregateForChapter(
        bookId: _case.bookId,
        chapterId: _case.chapterId,
        canonicalVersion: _case.canonicalVersion,
        canonicalHash: _case.canonicalHash,
      );
      if (!mounted) return;
      setState(() {
        _protections = aggregate == null
            ? const []
            : aggregate.protections
                  .where((p) => p.sourceFeedbackId == _case.feedbackId)
                  .toList(growable: false);
        for (final current in aggregate?.cases ?? const <AiFeedbackCase>[]) {
          if (current.feedbackId == _case.feedbackId) {
            _case = current;
            break;
          }
        }
      });
    } catch (error) {
      _setNotice('Đọc trạng thái bảo vệ thất bại: $error', error: true);
    }
  }

  Future<void> _loadChapterLabel() async {
    CachedBook? book;
    try {
      await ReaderChapterOrder.instance.load();
      final store = ChapterCacheStore.instance;
      book = await store.savedCatalogue(_case.bookId);
      book ??= await store.cachedBook(_case.bookId);
    } catch (_) {
      book = null;
    }
    if (book == null) return;
    final chapters = ReaderChapterOrder.instance.chapters(
      _case.bookId,
      book.chapters,
    );
    final index = chapters.indexWhere(
      (chapter) => chapter.itemId == _case.chapterId,
    );
    if (index < 0 || !mounted) return;
    setState(() {
      _chapterIndex = index;
      final title = chapters[index].title.trim();
      _chapterTitle = title.isEmpty ? null : title;
    });
  }

  void _setNotice(String message, {bool error = false}) {
    if (!mounted) return;
    setState(() {
      _notice = message;
      _noticeIsError = error;
    });
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _run(Future<void> Function() action, {String? success}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      await action();
      widget.onChanged?.call();
      await _refresh();
      if (success != null) _setNotice(success);
    } on AiFeedbackConflict catch (error) {
      _setNotice(error.message, error: true);
      _snack(error.message);
    } catch (error) {
      _setNotice('Thao tác thất bại: $error', error: true);
      _snack('Thao tác thất bại: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editComment() async {
    final blocked = _editBlockedReason;
    if (blocked != null) {
      _setNotice(blocked, error: true);
      return;
    }
    final text = await showAiTextInputDialog(
      context,
      title: 'Mô tả bổ sung',
      hint: 'Ví dụ: từ đồng âm, ở đây muốn diễn đạt là không chịu nổi nữa',
      initial: _case.comment,
      maxLines: 3,
    );
    if (text == null || !mounted || text == _case.comment) return;
    await _run(() async {
      await AiFeedbackService.instance.updateCase(
        currentCase: _case,
        snapshot: widget.snapshot,
        comment: text,
      );
    }, success: 'Đã lưu mô tả bổ sung');
  }

  Future<void> _editExpected() async {
    final blocked = _editBlockedReason;
    if (blocked != null) {
      _setNotice(blocked, error: true);
      return;
    }
    final current = _case.assertion.expectedText ?? '';
    final text = await showAiTextInputDialog(
      context,
      title: 'Văn bản kỳ vọng',
      hint: 'Để trống nghĩa là chỉ ghi nhận cần xác nhận thủ công',
      initial: current,
      maxLines: 3,
    );
    if (text == null || !mounted || text == current) return;
    await _run(() async {
      await AiFeedbackService.instance.updateCase(
        currentCase: _case,
        snapshot: widget.snapshot,
        expectedText: text,
      );
    }, success: 'Văn bản kỳ vọng đã lưu');
  }

  Future<void> _reanchor() async {
    if (_busy) return;
    final text = _case.anchor.sourceText;
    if (text.isEmpty) {
      _setNotice(
        'Phản hồi này không có đoạn văn bản gốc khả dụng, không thể tự động định vị lại',
        error: true,
      );
      return;
    }
    final positions = <int>[];
    var from = 0;
    while (true) {
      final index = widget.snapshot.requestText.indexOf(text, from);
      if (index < 0) break;
      positions.add(index);
      from = index + text.length;
    }
    if (positions.isEmpty) {
      _setNotice(
        'Nội dung hiện tại không tìm thấy đoạn gốc này, hãy giữ làm lịch sử hoặc tự thêm lại phản hồi',
        error: true,
      );
      return;
    }
    var selected = positions.first;
    if (positions.length > 1) {
      final chosen = await showDialog<int>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Chọn vị trí văn bản gốc mới'),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final start in positions)
                  ListTile(
                    title: Text(
                      widget.snapshot.requestText.substring(
                        (start - 16).clamp(
                          0,
                          widget.snapshot.requestText.length,
                        ),
                        (start + text.length + 16).clamp(
                          0,
                          widget.snapshot.requestText.length,
                        ),
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () => Navigator.pop(context, start),
                  ),
              ],
            ),
          ),
        ),
      );
      if (chosen == null || !mounted) return;
      selected = chosen;
    }
    final confirmed = await showSettingsConfirmDialog(
      context: context,
      title: 'Định vị lại phản hồi này?',
      message: 'Chỉ cập nhật phản hồi này và điểm neo bảo vệ của nó, giữ lại các bản sửa lịch sử; không tự động áp dụng cho các chương khác.',
      confirmLabel: 'Định vị lại',
    );
    if (!confirmed || !mounted) return;
    final start = selected;
    final end = start + text.length;
    await _run(() async {
      final updated = await AiFeedbackService.instance.reanchorCase(
        feedback: _case,
        snapshot: widget.snapshot,
        sourceStart: start,
        sourceEnd: end,
      );
      if (mounted) setState(() => _case = updated);
    }, success: 'Đã định vị lại tới nội dung hiện tại');
  }

  Future<void> _changeKind(AiFeedbackKind kind) async {
    if (_busy || kind == _case.kind) return;
    final blocked = _editBlockedReason;
    if (blocked != null) {
      _setNotice(blocked, error: true);
      return;
    }
    if (kind == AiFeedbackKind.good && _case.originalObservation == null) {
      _setNotice(
        '「Sửa hay」 phải đến từ một chỉnh sửa AI đã được xác thực',
        error: true,
      );
      return;
    }
    final previous = _case.kind;
    final changesProtection =
        kind == AiFeedbackKind.good ||
        kind == AiFeedbackKind.shouldNotChange ||
        previous == AiFeedbackKind.good ||
        previous == AiFeedbackKind.shouldNotChange;
    if (changesProtection) {
      final message = switch (kind) {
        AiFeedbackKind.good => 'Đổi thành 「Sửa tốt」 sẽ khóa cách sửa đã được công nhận lúc đó thành kết quả hiển thị, bản sửa AI mới chồng lấn với nó sẽ bị bỏ qua toàn bộ.',
        AiFeedbackKind.shouldNotChange => 'Đổi thành 「Không nên sửa」 sẽ khóa đoạn văn gốc này, bản sửa AI mới chồng lấn với nó sẽ bị bỏ qua toàn bộ.',
        _ =>
          'Đổi thành 「${kind.label}」 sẽ hủy bảo vệ hiển thị hiện tại của phản hồi này.',
      };
      final confirmed = await showSettingsConfirmDialog(
        context: context,
        title: 'Đổi thành 「${kind.label}」?',
        message: message,
        confirmLabel: 'Chỉnh sửa',
      );
      if (!confirmed || !mounted) return;
    }
    await _run(() async {
      await AiFeedbackService.instance.updateCase(
        currentCase: _case,
        snapshot: widget.snapshot,
        kind: kind,
      );
    }, success: 'Loại phản hồi đã đổi thành 「${kind.label}」');
  }

  Future<void> _toggleProtection(bool enabled) async {
    final blocked = _editBlockedReason;
    if (blocked != null) {
      _setNotice(blocked, error: true);
      return;
    }
    await _run(
      () => AiFeedbackService.instance.setProtectionEnabled(
        feedback: _case,
        enabled: enabled,
      ),
      success: enabled ? 'Bảo vệ hiển thị đã bật' : 'Bảo vệ hiển thị đã tắt',
    );
  }

  Future<void> _archive() async {
    final message = _protects && _case.protectionEnabled
        ? 'Sau khi lưu trữ sẽ không còn tham gia thử nghiệm và tắt bảo vệ hiển thị của phản hồi này, có thể khôi phục bất cứ lúc nào.'
        : 'Sau khi lưu trữ sẽ không còn tham gia thử nghiệm, có thể khôi phục bất cứ lúc nào.';
    final confirmed = await showSettingsConfirmDialog(
      context: context,
      title: 'Lưu trữ phản hồi này?',
      message: message,
      confirmLabel: 'Lưu trữ',
    );
    if (!confirmed || !mounted) return;
    await _run(
      () => AiFeedbackService.instance.setStatus(
        feedback: _case,
        status: AiFeedbackStatus.archived,
      ),
      success: 'Đã lưu trữ',
    );
  }

  Future<void> _restore() async {
    await _run(
      () => AiFeedbackService.instance.setStatus(
        feedback: _case,
        status: AiFeedbackStatus.active,
      ),
      success: 'Đã khôi phục',
    );
  }

  Future<void> _deleteSoft() async {
    final confirmed = await showSettingsConfirmDialog(
      context: context,
      title: 'Xóa phản hồi này?',
      message: 'Sau khi xóa sẽ không còn tham gia thử nghiệm nữa, có thể khôi phục từ bộ lọc 「Đã xóa」.',
      confirmLabel: 'Xóa',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    await _run(
      () => AiFeedbackService.instance.deleteCase(_case),
      success: 'Đã xóa, có thể khôi phục',
    );
  }

  Future<void> _deletePermanent() async {
    final first = await showSettingsConfirmDialog(
      context: context,
      title: 'Xóa vĩnh viễn phản hồi này?',
      message: 'Xóa vĩnh viễn sẽ xóa cả bản ghi bảo vệ của nó và không thể khôi phục trong ứng dụng.',
      confirmLabel: 'Xóa vĩnh viễn',
      destructive: true,
    );
    if (!first || !mounted) return;
    final second = await showSettingsConfirmDialog(
      context: context,
      title: 'Xác nhận lại việc xóa vĩnh viễn',
      message: 'Trong tệp sao lưu có thể vẫn còn bản sao cũ, nhưng máy này không thể khôi phục phản hồi này.',
      confirmLabel: 'Xóa vĩnh viễn',
      destructive: true,
    );
    if (!second || !mounted) return;
    await _run(
      () => AiFeedbackService.instance.deleteCase(_case, permanent: true),
      success: null,
    );
    if (!mounted) return;
    Navigator.of(context).maybePop();
  }

  String get _chapterText {
    final title = _chapterTitle;
    if (title != null) return title;
    final index = _chapterIndex;
    if (index != null) return 'Chương ${index + 1}';
    return _case.chapterId;
  }

  String get _approvedReplacement {
    final observation = _case.originalObservation;
    final replacement = observation?['replacement'];
    return replacement is String ? replacement : '';
  }

  /// 保护当前生效时，阅读器在这段区间里显示的结果。
  String? get _lockedText {
    final protection = _latestProtection;
    if (protection == null || !protection.isActive) return null;
    if (protection.policy == AiProtectionPolicy.keepOriginal) {
      return _case.anchor.sourceText;
    }
    final replacement = protection.approvedEdit?.replacement;
    if (replacement != null && replacement.isNotEmpty) return replacement;
    final approved = _approvedReplacement;
    if (approved.isNotEmpty) return approved;
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final palette = HomePalette.of(context);
    final relocated = !_versionMatches;
    final approved = _approvedReplacement;
    final expected = _case.assertion.expectedText?.trim() ?? '';
    return HomeSheetFrame(
      title: 'Chi tiết phản hồi',
      maxHeightFactor: 0.9,
      children: [
        Row(
          children: [
            AiFeedbackKindBadge(kind: _case.kind),
            const SizedBox(width: 6),
            AiFeedbackStatusPill(feedback: _case, relocated: relocated),
            const SizedBox(width: 8),
            Expanded(
              child: Align(
                alignment: Alignment.centerRight,
                child: Text(
                  aiFeedbackTimeLabel(_case.updatedAt),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: palette.muted),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (relocated) ...[
          AiInfoCard(
            title: 'Phiên bản nguyên văn đã thay đổi',
            body: 'Nội dung đã thay đổi; có thể định vị lại theo đoạn nguyên văn, hoặc lưu trữ/xóa.',
            icon: LucideIcons.triangle_alert,
            tone: AiStatusTone.warn,
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _busy ? null : _reanchor,
            icon: const Icon(LucideIcons.crosshair, size: 16),
            label: const Text('Định vị lại'),
          ),
          const SizedBox(height: 10),
        ],
        AiQuoteBlock(
          label: 'Văn bản gốc',
          text: _case.anchor.sourceText,
          maxLines: 6,
        ),
        if (approved.isNotEmpty && approved != _case.anchor.sourceText) ...[
          const SizedBox(height: 8),
          AiQuoteBlock(label: 'AI sửa thành', text: approved, maxLines: 6),
        ],
        if (_lockedText case final locked?) ...[
          const SizedBox(height: 8),
          AiQuoteBlock(label: 'Hiển thị hiện tại', text: locked, maxLines: 6),
        ],
        const SizedBox(height: 12),
        SettingsGroupCard(
          children: [
            _FieldRow(
              title: 'Chương',
              subtitle: 'Phiên bản nội dung ${_case.canonicalVersion}',
              value: _chapterText,
            ),
            _kindPicker(palette),
            if (_case.kind == AiFeedbackKind.good)
              _FieldRow(
                title: 'Cách sửa đã chấp nhận',
                value: approved.isEmpty ? 'Chưa ghi lại' : approved,
              )
            else if (_case.kind == AiFeedbackKind.shouldNotChange)
              const _FieldRow(
                title: 'Kết quả kỳ vọng',
                subtitle: 'Giữ nguyên văn bản gốc',
                value: 'Giữ nguyên văn bản gốc',
              )
            else
              _FieldRow(
                title: 'Văn bản kỳ vọng',
                value: expected.isEmpty ? 'Chưa điền' : expected,
                onTap: _canEdit && !_busy ? _editExpected : null,
              ),
            _FieldRow(
              title: 'Mô tả bổ sung',
              value: _case.comment.isEmpty ? 'Chưa điền' : _case.comment,
              onTap: _canEdit && !_busy ? _editComment : null,
            ),
          ],
        ),
        const SizedBox(height: 12),
        SettingsGroupCard(
          children: [
            if (_protects)
              SettingsRow(
                title: 'Bảo vệ hiển thị',
                trailing: SettingsSwitch(
                  value: _latestProtection?.isActive ?? _case.protectionEnabled,
                  semanticLabel: 'Bảo vệ hiển thị',
                  onChanged: _canEdit && !_busy ? _toggleProtection : null,
                ),
              )
            else
              const SettingsRow(
                title: 'Bảo vệ hiển thị',
                subtitle: 'Chỉ dùng làm trường hợp kiểm thử hồi quy',
                value: 'Không',
              ),
          ],
        ),
        const SizedBox(height: 14),
        const SettingsSectionHeader(title: 'Lịch sử chỉnh sửa'),
        const SizedBox(height: 8),
        SettingsGroupCard(
          children: _case.history.isEmpty
              ? [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                    child: Text(
                      'Chưa có bản ghi chỉnh sửa',
                      style: TextStyle(fontSize: 12.5, color: palette.muted),
                    ),
                  ),
                ]
              : [
                  for (final entry in _case.history)
                    _historyRow(entry, palette),
                ],
        ),
        if (_notice != null) ...[
          const SizedBox(height: 12),
          _noticeRow(_noticeIsError, palette),
        ],
        const SizedBox(height: 14),
        _actions(palette),
        const SizedBox(height: 6),
        TextButton.icon(
          key: const ValueKey('ai_feedback_tech_toggle'),
          onPressed: () => setState(() => _techOpen = !_techOpen),
          icon: Icon(
            _techOpen ? LucideIcons.chevron_up : LucideIcons.chevron_down,
            size: 16,
          ),
          label: Text(
            _techOpen ? 'Thu gọn chi tiết kỹ thuật' : 'Chi tiết kỹ thuật',
          ),
        ),
        if (_techOpen) _technicalDetails(palette),
      ],
    );
  }

  Widget _kindPicker(HomePalette palette) {
    return PopupMenuButton<AiFeedbackKind>(
      enabled: _canEdit && !_busy,
      tooltip: 'Chỉnh sửa loại phản hồi',
      color: palette.surface,
      padding: EdgeInsets.zero,
      onSelected: _changeKind,
      itemBuilder: (context) => [
        for (final kind in AiFeedbackKind.values)
          PopupMenuItem<AiFeedbackKind>(
            value: kind,
            child: Row(
              children: [
                SizedBox(
                  width: 18,
                  child: kind == _case.kind
                      ? Icon(LucideIcons.check, size: 16, color: palette.ink)
                      : null,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        kind.label,
                        style: TextStyle(fontSize: 14, color: palette.ink),
                      ),
                      Text(
                        aiFeedbackKindDescription(kind),
                        style: TextStyle(fontSize: 12, color: palette.muted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
      child: SettingsRow(
        title: 'Loại phản hồi',
        value: _case.kind.label,
        showChevron: true,
      ),
    );
  }

  Widget _historyRow(AiFeedbackHistoryEntry entry, HomePalette palette) {
    final expected = entry.assertion.expectedText?.trim() ?? '';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'v${entry.revision}',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: palette.ink,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${entry.kind.label}，${aiFeedbackStatusText(entry.status)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, color: palette.muted),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                aiFeedbackTimeLabel(entry.changedAt),
                style: TextStyle(fontSize: 12, color: palette.muted),
              ),
            ],
          ),
          if (entry.comment.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              'Mô tả: ${entry.comment}',
              style: TextStyle(fontSize: 12.5, height: 1.5, color: palette.ink),
            ),
          ],
          if (expected.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              'Kỳ vọng: $expected',
              style: TextStyle(fontSize: 12.5, height: 1.5, color: palette.ink),
            ),
          ],
        ],
      ),
    );
  }

  Widget _noticeRow(bool error, HomePalette palette) {
    final color = aiFeedbackToneColor(
      palette,
      error ? AiStatusTone.error : AiStatusTone.ok,
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          error ? LucideIcons.circle_alert : LucideIcons.circle_check,
          size: 16,
          color: color,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            _notice!,
            style: TextStyle(fontSize: 12.5, height: 1.5, color: color),
          ),
        ),
      ],
    );
  }

  Widget _actions(HomePalette palette) {
    final destructive = palette.eink ? palette.ink : const Color(0xFF9C3D33);
    final status = _case.status;
    final buttons = <Widget>[];
    if (status == AiFeedbackStatus.deleted) {
      buttons.add(
        FilledButton(
          onPressed: _busy ? null : _restore,
          child: const Text('Khôi phục'),
        ),
      );
      buttons.add(
        OutlinedButton(
          onPressed: _busy ? null : _deletePermanent,
          style: OutlinedButton.styleFrom(
            foregroundColor: destructive,
            side: BorderSide(color: palette.line, width: 0.8),
          ),
          child: const Text('Xóa vĩnh viễn'),
        ),
      );
    } else {
      if (status == AiFeedbackStatus.active) {
        buttons.add(
          OutlinedButton(
            onPressed: _busy ? null : _archive,
            style: OutlinedButton.styleFrom(
              foregroundColor: palette.ink,
              side: BorderSide(color: palette.line, width: 0.8),
            ),
            child: const Text('Lưu trữ'),
          ),
        );
      } else if (status == AiFeedbackStatus.archived) {
        buttons.add(
          FilledButton(
            onPressed: _busy ? null : _restore,
            child: const Text('Khôi phục'),
          ),
        );
      }
      buttons.add(
        OutlinedButton(
          onPressed: _busy ? null : _deleteSoft,
          style: OutlinedButton.styleFrom(
            foregroundColor: destructive,
            side: BorderSide(color: palette.line, width: 0.8),
          ),
          child: const Text('Xóa'),
        ),
      );
      buttons.add(
        OutlinedButton(
          onPressed: _busy ? null : _deletePermanent,
          style: OutlinedButton.styleFrom(
            foregroundColor: destructive,
            side: BorderSide(color: palette.line, width: 0.8),
          ),
          child: const Text('Xóa vĩnh viễn'),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_busy)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: LinearProgressIndicator(
              minHeight: 2,
              color: palette.accentText,
              backgroundColor: palette.line,
            ),
          ),
        Wrap(spacing: 8, runSpacing: 8, children: buttons),
        if (status == AiFeedbackStatus.superseded) ...[
          const SizedBox(height: 8),
          Text(
            'Phản hồi này đã bị cách sửa được công nhận mới thay thế, chỉ giữ lại làm bằng chứng lịch sử.',
            style: TextStyle(fontSize: 12.5, height: 1.5, color: palette.muted),
          ),
        ],
      ],
    );
  }

  Widget _technicalDetails(HomePalette palette) {
    final protection = _latestProtection;
    final observation = _case.originalObservation;
    final runId = observation?['sourceRunId'];
    final editIndex = observation?['sourceEditIndex'];
    final entries = <(String, String)>[
      ('ID phản hồi', _case.feedbackId),
      ('ID chương', _case.chapterId),
      (
        'Khoảng nguyên văn',
        '${_case.anchor.sourceStart}–${_case.anchor.sourceEnd}，'
            'Đoạn ${_case.anchor.paragraphIndex + 1}',
      ),
      ('Hash nội dung', _case.canonicalHash),
      if (protection != null) ('ID bảo vệ', protection.protectionId),
      if (protection?.approvedEdit?.sourceEditIndex != null)
        (
          'Số thứ tự edit nguồn bảo vệ',
          '${protection!.approvedEdit!.sourceEditIndex}',
        ),
      if (runId is String) ('Lần chạy nguồn', runId),
      if (editIndex is int) ('Số thứ tự edit nguồn', '$editIndex'),
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: SettingsGroupCard(
        children: [
          for (final (label, value) in entries)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.3,
                      color: palette.muted,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    value,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.4,
                      color: palette.ink,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// 一行「标题 + 右侧值」，值最多三行并省略，避免长说明把行撑爆。
class _FieldRow extends StatelessWidget {
  const _FieldRow({
    required this.title,
    this.subtitle,
    required this.value,
    this.onTap,
  });

  final String title;
  final String? subtitle;
  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = HomePalette.of(context);
    final content = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: SettingsRow.minHeight),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        child: Row(
          children: [
            Expanded(
              flex: 4,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 15,
                      height: 1.3,
                      fontWeight: FontWeight.w600,
                      color: palette.ink,
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      subtitle!,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.4,
                        color: palette.muted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            Flexible(
              flex: 5,
              child: Text(
                value,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: TextStyle(fontSize: 13, height: 1.4, color: palette.ink),
              ),
            ),
            if (onTap != null) ...[
              const SizedBox(width: 4),
              Icon(LucideIcons.chevron_right, size: 16, color: palette.muted),
            ],
          ],
        ),
      ),
    );
    if (onTap == null) return content;
    return HomePressable(
      onTap: onTap!,
      borderRadius: BorderRadius.circular(SettingsGroupCard.radius),
      semanticLabel: subtitle == null ? title : '$title，$subtitle',
      child: content,
    );
  }
}
