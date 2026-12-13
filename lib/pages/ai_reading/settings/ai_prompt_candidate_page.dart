import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../services/ai_reading/ai_controller.dart';
import '../../../services/ai_reading/ai_feedback.dart';
import '../../../services/ai_reading/ai_models.dart';
import '../../../services/ai_reading/ai_prompt_service.dart';
import '../../../services/ai_reading/ai_settings.dart';
import '../../../services/ai_reading/ai_store.dart';
import '../../../widgets/ai_reading/ai_ui.dart';
import '../../../widgets/home/home_design.dart';
import '../../../widgets/settings/settings_widgets.dart';
import 'ai_settings_widgets.dart';

/// Prompt candidates for one book. This page never calls a model; it lists
/// stored drafts, shows a line diff against the current prompt, and lets the
/// user adopt one as the book-level override.
class AiPromptCandidatePage extends StatefulWidget {
  const AiPromptCandidatePage({
    super.key,
    required this.bookId,
    required this.title,
  });

  final String bookId;
  final String title;

  @override
  State<AiPromptCandidatePage> createState() => _AiPromptCandidatePageState();
}

class _AiPromptCandidatePageState extends State<AiPromptCandidatePage> {
  final _settings = AiSettingsStore.instance;
  final _store = AiStore.instance;

  List<AiPromptCandidate> _candidates = const [];
  List<AiPromptRecord> _history = const [];
  String _currentPrompt = '';
  bool _loading = true;
  bool _busy = false;
  bool _generating = false;
  String? _error;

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
      await AiReadingController.instance.init();
      final resolved = _settings.resolvedPrompt(widget.bookId);
      final candidates =
          (await _store.candidates())
              .where((item) => item.bookId == widget.bookId)
              .toList(growable: false)
            ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      final history = await AiPromptService.instance.history(widget.bookId);
      if (!mounted) return;
      setState(() {
        _currentPrompt = resolved.text;
        _candidates = candidates;
        _history = history;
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

  Future<void> _createDraft() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final resolved = _settings.resolvedPrompt(widget.bookId);
      final candidate = AiPromptCandidate(
        candidateId: 'cand_${DateTime.now().millisecondsSinceEpoch}',
        bookId: widget.bookId,
        basePromptId: resolved.promptId,
        body: resolved.text,
        draftState: 'draft',
        feedbackCaseRevisions: const {},
        createdAt: DateTime.now(),
      );
      await _store.putCandidate(candidate);
      if (!mounted) return;
      aiShowSnack(context, 'Đã dùng prompt hiện tại tạo bản nháp');
      await _load();
    } catch (error) {
      if (!mounted) return;
      aiShowSnack(context, 'Tạo bản nháp thất bại: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _generateFromFeedback() async {
    if (_busy || _generating) return;
    final controller = AiReadingController.instance;
    if (!controller.settings.device.cloudConsent) {
      aiShowSnack(
        context,
        'Hãy đồng ý truyền nội dung lên đám mây trong cài đặt chung trước',
      );
      return;
    }
    final effective = controller.settings.resolve(widget.bookId);
    if (!effective.enabled) {
      aiShowSnack(context, 'Hãy bật Tối ưu đọc bằng AI trước');
      return;
    }
    final aggregates = await AiFeedbackService.instance.aggregatesForBook(
      widget.bookId,
    );
    if (!mounted) return;
    final cases = [
      for (final aggregate in aggregates)
        for (final item in aggregate.cases)
          if (item.isActive) item,
    ];
    if (cases.isEmpty) {
      aiShowSnack(context, 'Chưa có trường hợp phản hồi đang có hiệu lực');
      return;
    }
    setState(() => _generating = true);
    try {
      await AiPromptService.instance.createFromFeedback(
        bookId: widget.bookId,
        feedback: cases,
      );
      if (!mounted) return;
      aiShowSnack(
        context,
        'Ứng viên đã tạo, vui lòng kiểm tra diff trước khi chấp nhận',
      );
      await _load();
    } catch (error) {
      if (mounted) aiShowSnack(context, 'Tạo ứng viên thất bại: $error');
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }

  Future<void> _preview() async {
    final system = await AiPromptService.instance.previewSystemPrompt(
      widget.bookId,
    );
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Xem trước prompt hệ thống'),
        content: SizedBox(
          width: double.maxFinite,
          height: 420,
          child: SingleChildScrollView(
            child: SelectableText(
              system,
              style: const TextStyle(fontSize: 12.5, height: 1.5),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Đóng'),
          ),
        ],
      ),
    );
  }

  Future<void> _undoLastAdopt() async {
    if (_busy) return;
    final confirmed = await showSettingsConfirmDialog(
      context: context,
      title: 'Hoàn tác lần chấp nhận gần nhất?',
      message: 'Sẽ khôi phục prompt phiên bản trước; khi không có phiên bản trước sẽ khôi phục kế thừa toàn cục. Kết quả chính thức đã cache không làm mới.',
      confirmLabel: 'Hoàn tác',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    setState(() => _busy = true);
    try {
      await AiPromptService.instance.undoLastAdopt(widget.bookId);
      if (!mounted) return;
      aiShowSnack(context, 'Đã hoàn tác lần chấp nhận gần nhất');
      await _load();
    } catch (error) {
      if (mounted) aiShowSnack(context, 'Hoàn tác thất bại: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _adopt(AiPromptCandidate candidate) async {
    if (_busy) return;
    final confirmed = await showSettingsConfirmDialog(
      context: context,
      title: 'Chấp nhận ứng viên này?',
      message:
          'Sẽ ghi vào ghi đè prompt của sách này, chỉ ảnh hưởng các lần hiệu đính khởi tạo sau đó;'
          'Kết quả chính thức đã lưu đệm sẽ không làm mới.',
      confirmLabel: 'Chấp nhận',
    );
    if (!confirmed) return;
    setState(() => _busy = true);
    try {
      await AiPromptService.instance.adopt(candidate);
      if (!mounted) return;
      aiShowSnack(
        context,
        'Đã chấp nhận, các lần hiệu đính sau sẽ dùng prompt của cuốn này',
      );
      await _load();
    } catch (error) {
      if (!mounted) return;
      aiShowSnack(context, 'Chấp nhận thất bại: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SettingsScaffold(
      title: 'Prompt ứng viên',
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? _errorView()
          : _content(context),
    );
  }

  Widget _errorView() {
    final palette = HomePalette.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Đọc ứng viên thất bại',
              style: TextStyle(
                fontSize: 15,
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
            OutlinedButton(onPressed: _load, child: const Text('Thử lại')),
          ],
        ),
      ),
    );
  }

  Widget _content(BuildContext context) {
    final palette = HomePalette.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        if (_candidates.isEmpty)
          AiInfoCard(
            title: 'Chưa có ứng viên',
            body: 'Tạo từ phản hồi hoặc tạo bản nháp thủ công.',
            icon: Icons.article_outlined,
          )
        else
          for (final (index, candidate) in _candidates.indexed) ...[
            _candidateCard(
              context,
              candidate,
              version: _candidates.length - index,
            ),
            const SizedBox(height: 16),
          ],
        if (_history.isNotEmpty) ...[
          const SettingsSectionHeader(title: 'Lịch sử prompt'),
          const SizedBox(height: 8),
          SettingsGroupCard(
            children: [
              for (final record in _history.take(6))
                SettingsRow(
                  title: record.active
                      ? 'Phiên bản hiện tại v${record.revision}'
                      : 'v${record.revision}',
                  subtitle:
                      '${record.source} · ${aiFormatDateTime(record.createdAt)}',
                  value: record.text.length > 40
                      ? '${record.text.substring(0, 40)}…'
                      : record.text,
                ),
              SettingsRow(
                title: 'Hoàn tác lần chấp nhận gần nhất',
                showChevron: false,
                onTap: _busy ? null : _undoLastAdopt,
              ),
            ],
          ),
          const SizedBox(height: 16),
        ],
        OutlinedButton(
          onPressed: _busy ? null : _preview,
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(46),
          ),
          child: const Text('Xem trước prompt hệ thống'),
        ),
        const SizedBox(height: 8),
        FilledButton.tonal(
          onPressed: _busy || _generating ? null : _generateFromFeedback,
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
          child: _generating
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Tạo ứng viên từ phản hồi'),
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: _busy ? null : _createDraft,
          style: OutlinedButton.styleFrom(
            foregroundColor: palette.ink,
            side: BorderSide(color: palette.line),
            minimumSize: const Size.fromHeight(46),
          ),
          child: Text(
            _busy ? 'Đang xử lý' : 'Tạo bản nháp bằng prompt hiện tại',
          ),
        ),
      ],
    );
  }

  Widget _candidateCard(
    BuildContext context,
    AiPromptCandidate candidate, {
    required int version,
  }) {
    final palette = HomePalette.of(context);
    final lines = _lineDiff(_currentPrompt, candidate.body);
    final added = lines.where((line) => line.kind == _DiffKind.add).length;
    final removed = lines.where((line) => line.kind == _DiffKind.remove).length;
    final adopted = candidate.adoptedAt != null;
    return SettingsGroupCard(
      showDividers: false,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Ứng viên v$version',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: palette.ink,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      aiFormatDateTime(candidate.createdAt),
                      style: TextStyle(fontSize: 12, color: palette.muted),
                    ),
                  ],
                ),
              ),
              AiStatusPill(
                label: adopted ? 'Đã chấp nhận' : 'Bản nháp',
                tone: adopted ? AiStatusTone.ok : AiStatusTone.neutral,
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            'So với prompt hiện tại: thêm $added dòng, xóa $removed dòng',
            style: TextStyle(fontSize: 12.5, height: 1.4, color: palette.muted),
          ),
        ),
        const SizedBox(height: 8),
        Container(
          margin: const EdgeInsets.symmetric(horizontal: 16),
          padding: const EdgeInsets.symmetric(vertical: 8),
          constraints: const BoxConstraints(maxHeight: 240),
          decoration: BoxDecoration(
            color: palette.soft,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: palette.line, width: 0.6),
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [for (final line in lines) _diffRow(palette, line)],
            ),
          ),
        ),
        if (!adopted)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
            child: FilledButton(
              onPressed: _busy ? null : () => _adopt(candidate),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(42),
              ),
              child: const Text('Chấp nhận ứng viên này'),
            ),
          )
        else
          const SizedBox(height: 14),
      ],
    );
  }

  Widget _diffRow(HomePalette palette, _DiffLine line) {
    final sign = switch (line.kind) {
      _DiffKind.add => '+',
      _DiffKind.remove => '−',
      _DiffKind.same => ' ',
    };
    final background = palette.eink
        ? null
        : switch (line.kind) {
            _DiffKind.add => const Color(0x10557A46),
            _DiffKind.remove => const Color(0x109C3D33),
            _DiffKind.same => null,
          };
    final textColor = line.kind == _DiffKind.remove
        ? palette.muted
        : palette.ink;
    return Container(
      color: background,
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 14,
            child: Text(
              sign,
              style: TextStyle(fontSize: 12, height: 1.5, color: palette.muted),
            ),
          ),
          Expanded(
            child: Text(
              line.text.isEmpty ? ' ' : line.text,
              style: TextStyle(
                fontSize: 12,
                height: 1.5,
                color: textColor,
                decoration: line.kind == _DiffKind.remove
                    ? TextDecoration.lineThrough
                    : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

enum _DiffKind { same, add, remove }

class _DiffLine {
  const _DiffLine(this.kind, this.text);

  final _DiffKind kind;
  final String text;
}

List<_DiffLine> _lineDiff(String oldText, String newText) {
  final before = oldText.split('\n');
  final after = newText.split('\n');
  final rows = List.generate(
    before.length + 1,
    (_) => List<int>.filled(after.length + 1, 0),
  );
  for (var i = before.length - 1; i >= 0; i--) {
    for (var j = after.length - 1; j >= 0; j--) {
      rows[i][j] = before[i] == after[j]
          ? rows[i + 1][j + 1] + 1
          : math.max(rows[i + 1][j], rows[i][j + 1]);
    }
  }
  final lines = <_DiffLine>[];
  var i = 0;
  var j = 0;
  while (i < before.length && j < after.length) {
    if (before[i] == after[j]) {
      lines.add(_DiffLine(_DiffKind.same, before[i]));
      i++;
      j++;
    } else if (rows[i + 1][j] >= rows[i][j + 1]) {
      lines.add(_DiffLine(_DiffKind.remove, before[i]));
      i++;
    } else {
      lines.add(_DiffLine(_DiffKind.add, after[j]));
      j++;
    }
  }
  while (i < before.length) {
    lines.add(_DiffLine(_DiffKind.remove, before[i]));
    i++;
  }
  while (j < after.length) {
    lines.add(_DiffLine(_DiffKind.add, after[j]));
    j++;
  }
  return lines;
}
