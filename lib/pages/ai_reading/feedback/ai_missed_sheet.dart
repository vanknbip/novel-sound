import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../../../services/ai_reading/ai_feedback.dart';
import '../../../services/ai_reading/ai_models.dart';
import '../../../widgets/ai_reading/ai_ui.dart';
import '../../../widgets/home/home_design.dart';
import '../../../widgets/home/home_sheet.dart';
import 'ai_feedback_widgets.dart';

/// 长按选中正文后的「漏改了」面板。提交成功返回 true。
///
/// 选区必须是本章正文里的一个非空、单段落区间；跨段或为空时直接禁用提交，
/// 不把无效锚点交给服务层。
Future<bool> showAiMissedSheet(
  BuildContext context, {
  required String bookId,
  required String chapterId,
  required AiChapterSnapshot snapshot,
  required int sourceStart,
  required int sourceEnd,
  VoidCallback? onChanged,
}) async {
  final palette = HomePalette.of(context);
  final result = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: homeSheetColor(palette),
    clipBehavior: Clip.antiAlias,
    shape: homeSheetShape(palette, top: HomeSheetFrame.radius),
    builder: (_) => AiMissedSheet(
      bookId: bookId,
      chapterId: chapterId,
      snapshot: snapshot,
      sourceStart: sourceStart,
      sourceEnd: sourceEnd,
      onChanged: onChanged,
    ),
  );
  return result ?? false;
}

class AiMissedSheet extends StatefulWidget {
  const AiMissedSheet({
    super.key,
    required this.bookId,
    required this.chapterId,
    required this.snapshot,
    required this.sourceStart,
    required this.sourceEnd,
    this.onChanged,
  });

  final String bookId;
  final String chapterId;
  final AiChapterSnapshot snapshot;
  final int sourceStart;
  final int sourceEnd;
  final VoidCallback? onChanged;

  @override
  State<AiMissedSheet> createState() => _AiMissedSheetState();
}

class _AiMissedSheetState extends State<AiMissedSheet> {
  final _expected = TextEditingController();
  final _comment = TextEditingController();
  bool _busy = false;
  String? _submitError;
  late final String? _selectionError;
  late final String _snippet;

  @override
  void initState() {
    super.initState();
    _selectionError = _validateSelection();
    _snippet = _readSnippet();
  }

  @override
  void dispose() {
    _expected.dispose();
    _comment.dispose();
    super.dispose();
  }

  String? _validateSelection() {
    final snapshot = widget.snapshot;
    if (widget.sourceEnd <= widget.sourceStart) return 'Chưa chọn văn bản';
    if (widget.sourceStart < 0 ||
        widget.sourceEnd > snapshot.requestText.length) {
      return 'Vùng chọn vượt quá nội dung chương này';
    }
    final paragraph = snapshot.paragraphIndexAt(widget.sourceStart);
    if (paragraph == null)
      return 'Vùng chọn không nằm trong đoạn nội dung chính';
    if (widget.sourceEnd > snapshot.paragraphEnd(paragraph)) {
      return '“Sót chưa sửa” chỉ có thể đánh dấu trong cùng một đoạn';
    }
    final endParagraph = snapshot.paragraphIndexAt(
      widget.sourceEnd,
      endBias: true,
    );
    if (endParagraph != paragraph) return 'Vùng chọnbắc qua hai đoạn';
    return null;
  }

  String _readSnippet() {
    final snapshot = widget.snapshot;
    final length = snapshot.requestText.length;
    final start = widget.sourceStart.clamp(0, length);
    final end = widget.sourceEnd.clamp(start, length);
    if (end <= start) return '';
    return snapshot.requestText.substring(start, end);
  }

  Future<void> _submit() async {
    if (_busy || _selectionError != null) return;
    setState(() {
      _busy = true;
      _submitError = null;
    });
    try {
      final expected = _expected.text.trim();
      await AiFeedbackService.instance.addMissedSelection(
        bookId: widget.bookId,
        chapterId: widget.chapterId,
        snapshot: widget.snapshot,
        sourceStart: widget.sourceStart,
        sourceEnd: widget.sourceEnd,
        comment: _comment.text.trim(),
        expectedText: expected.isEmpty ? null : expected,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Đã lưu phản hồi 「Bỏ sót sửa」')),
      );
      widget.onChanged?.call();
      Navigator.of(context).pop(true);
    } on AiFeedbackConflict catch (error) {
      if (mounted) setState(() => _submitError = error.message);
    } catch (error) {
      if (mounted) setState(() => _submitError = 'Gửi thất bại: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = HomePalette.of(context);
    final canSubmit = _selectionError == null && !_busy;
    return HomeSheetFrame(
      title: 'Sót chưa sửa',
      maxHeightFactor: 0.9,
      children: [
        Text(
          _selectionError ?? 'Đã chọn ${_snippet.characters.length} ký tự',
          style: TextStyle(fontSize: 12.5, height: 1.4, color: palette.muted),
        ),
        if (_snippet.isNotEmpty) ...[
          const SizedBox(height: 8),
          AiQuoteBlock(
            label: 'Văn bản gốc đã chọn',
            text: _snippet,
            maxLines: 5,
          ),
        ],
        if (_selectionError != null) ...[
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                LucideIcons.circle_alert,
                size: 16,
                color: aiFeedbackToneColor(palette, AiStatusTone.error),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Hãy chọn lại đoạn văn bản liên tục trong cùng một đoạn.',
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.5,
                    color: aiFeedbackToneColor(palette, AiStatusTone.error),
                  ),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 14),
        _label(palette, 'Bạn mong muốn sửa thành (tùy chọn)'),
        const SizedBox(height: 6),
        _field(
          palette,
          controller: _expected,
          hint: 'Ví dụ: không chịu nổi',
          enabled: !_busy,
        ),
        const SizedBox(height: 12),
        _label(palette, 'Mô tả bổ sung (tùy chọn)'),
        const SizedBox(height: 6),
        _field(
          palette,
          controller: _comment,
          hint: 'Ở đây muốn diễn đạt không chịu nổi nữa, không phải không với tới',
          maxLines: 3,
          enabled: !_busy,
        ),
        if (_submitError != null) ...[
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                LucideIcons.circle_alert,
                size: 16,
                color: aiFeedbackToneColor(palette, AiStatusTone.error),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _submitError!,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.5,
                    color: aiFeedbackToneColor(palette, AiStatusTone.error),
                  ),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 14),
        if (_busy)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: LinearProgressIndicator(
              minHeight: 2,
              color: palette.accentText,
              backgroundColor: palette.line,
            ),
          ),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: _busy ? null : () => Navigator.of(context).pop(),
                child: const Text('Hủy'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton(
                onPressed: canSubmit ? _submit : null,
                child: const Text('Gửi phản hồi'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _label(HomePalette palette, String text) => Text(
    text,
    style: TextStyle(
      fontSize: 13,
      height: 1.3,
      fontWeight: FontWeight.w600,
      color: palette.ink,
    ),
  );

  Widget _field(
    HomePalette palette, {
    required TextEditingController controller,
    required String hint,
    int maxLines = 1,
    bool enabled = true,
  }) {
    final radius = BorderRadius.circular(12);
    return TextField(
      controller: controller,
      enabled: enabled,
      maxLines: maxLines,
      minLines: 1,
      style: TextStyle(fontSize: 14, height: 1.5, color: palette.ink),
      textInputAction: maxLines > 1
          ? TextInputAction.newline
          : TextInputAction.done,
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(fontSize: 13, color: palette.muted),
        isDense: true,
        filled: true,
        fillColor: palette.soft,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 10,
        ),
        border: OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide(color: palette.line, width: 0.6),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide(color: palette.line, width: 0.6),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide(color: palette.accentText, width: 0.9),
        ),
      ),
    );
  }
}
