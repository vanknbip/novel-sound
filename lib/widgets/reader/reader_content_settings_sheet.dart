import 'package:material_ui/material_ui.dart';

import '../../services/reader_config_values.dart';
import '../../services/reader_content_config.dart';
import '../../services/reader_preferences.dart';
import '../../services/reader_style_store.dart';
import 'reader_menu_settings_sheet.dart';
import 'settings/reader_settings_widgets.dart';

Future<void> showReaderContentSettingsSheet({
  required BuildContext context,
  required ReaderThemePreset preset,
  required String bookId,
  required VoidCallback onChanged,
  required VoidCallback onReplacement,
  bool epub = false,
}) async {
  final layout = epub
      ? await ReaderEpubLayoutPreferences.load(bookId)
      : const ReaderConfigValues();
  if (!context.mounted) return;
  await showReaderMenuSheet(
    context: context,
    preset: preset,
    title: 'Cài đặt nội dung',
    builder: (_) => _ReaderContentEditor(
      bookId: bookId,
      onChanged: onChanged,
      onReplacement: onReplacement,
      epub: epub,
      layout: layout,
    ),
  );
}

class _ReaderContentEditor extends StatefulWidget {
  const _ReaderContentEditor({
    required this.bookId,
    required this.onChanged,
    required this.onReplacement,
    required this.epub,
    required this.layout,
  });
  final String bookId;
  final VoidCallback onChanged, onReplacement;
  final bool epub;
  final ReaderConfigValues layout;
  @override
  State<_ReaderContentEditor> createState() => _ReaderContentEditorState();
}

class _ReaderContentEditorState extends State<_ReaderContentEditor> {
  final store = ReaderStyleStore.instance;
  late ReaderConfigValues layout = widget.layout;
  String? error;
  Future<void> change(Future<void> Function() action) async {
    try {
      await action();
      widget.onChanged();
      if (mounted) setState(() => error = null);
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    }
  }

  Future<void> color(String key) async {
    final controller = TextEditingController(
      text: ReaderContentConfig.global
          .integer(key, 0xff888888)
          .toRadixString(16),
    );
    final result = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Màu ARGB'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(hintText: 'ff888888'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Hủy'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(
              context,
              int.tryParse(controller.text.replaceFirst('#', ''), radix: 16),
            ),
            child: const Text('Xác nhận'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (result != null) {
      await change(() => ReaderContentConfig.saveGlobal({key: result}));
    }
  }

  @override
  Widget build(BuildContext context) {
    final book = store.book(widget.bookId);
    final global = ReaderContentConfig.global;
    return ReaderPanelSections(
      children: [
        if (error != null)
          Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        const ReaderSettingsSectionHeader(title: 'Tất cả sách'),
        ReaderPanelDropdown<int>(
          label: 'Chuyển đổi giản thể/phồn thể',
          value: global.integer('chineseConverterType'),
          items: const [
            DropdownMenuItem(value: 0, child: Text('Không chuyển đổi')),
            DropdownMenuItem(
              value: 1,
              child: Text('Chuyển phồn thể sang giản thể'),
            ),
            DropdownMenuItem(
              value: 2,
              child: Text('Chuyển giản thể sang phồn thể'),
            ),
          ],
          onChanged: (v) => change(
            () => ReaderContentConfig.saveGlobal({'chineseConverterType': v}),
          ),
        ),
        ListTile(
          title: const Text('Quy tắc thay thế'),
          trailing: const Icon(Icons.chevron_right),
          onTap: widget.onReplacement,
        ),
        const ReaderSettingsSectionHeader(title: 'Sách hiện tại'),
        for (final entry in {
          'useReplaceRule': 'Bật quy tắc thay thế',
          'removeSameTitle': 'Gỡ tiêu đề chương trùng lặp',
          'reSegment': 'Phân đoạn lại',
        }.entries)
          SwitchListTile(
            title: Text(entry.value),
            value: book.flag(entry.key, entry.key != 'reSegment'),
            onChanged: (v) =>
                change(() => store.updateBook(widget.bookId, {entry.key: v})),
          ),
        SwitchListTile(
          title: const Text('Dịch Việt'),
          subtitle: const Text(
            'Dịch chương tiếng Trung sang tiếng Việt. Cần mạng ở lần dịch '
            'đầu tiên, sau đó đọc offline từ cache.',
          ),
          value: book.flag('translateVi'),
          onChanged: (v) =>
              change(() => store.updateBook(widget.bookId, {'translateVi': v})),
        ),
        const ReaderSettingsSectionHeader(title: 'Biểu tượng bình luận đoạn'),
        ListTile(
          title: const Text('Kích thước biểu tượng'),
          subtitle: Slider(
            value: global.number('paragraphCommentIcon.size', 16).clamp(8, 48),
            min: 8,
            max: 48,
            divisions: 40,
            label: global
                .number('paragraphCommentIcon.size', 16)
                .round()
                .toString(),
            onChanged: (v) => change(
              () => ReaderContentConfig.saveGlobal({
                'paragraphCommentIcon.size': v,
              }),
            ),
          ),
        ),
        SwitchListTile(
          title: const Text('Biểu tượng theo màu nội dung'),
          value: global.flag('paragraphCommentIcon.followTextColor', true),
          onChanged: (v) => change(
            () => ReaderContentConfig.saveGlobal({
              'paragraphCommentIcon.followTextColor': v,
            }),
          ),
        ),
        ListTile(
          title: const Text('Màu biểu tượng ban ngày'),
          onTap: () => color('paragraphCommentIcon.dayColor'),
        ),
        ListTile(
          title: const Text('Màu biểu tượng ban đêm'),
          onTap: () => color('paragraphCommentIcon.nightColor'),
        ),
        if (widget.epub) ...[
          const ReaderSettingsSectionHeader(title: 'Trình bày nguyên bản EPUB'),
          for (final entry in {
            'publisher': 'Ưu tiên dàn trang sách gốc',
            'font': 'Phông chữ',
            'size': 'Cỡ chữ',
            'color': 'Màu sắc',
            'decoration': 'Nền và trang trí',
            'paragraph': 'Kiểu đoạn văn',
            'title': 'Kiểu tiêu đề',
            'initial': 'Hiệu ứng chữ đầu',
          }.entries)
            SwitchListTile(
              title: Text(entry.value),
              value: layout.flag(entry.key, true),
              onChanged: (v) => change(() async {
                layout = layout.update({entry.key: v});
                await ReaderEpubLayoutPreferences.save(widget.bookId, layout);
              }),
            ),
          TextButton(
            onPressed: () => change(() async {
              await ReaderEpubLayoutPreferences.reset(widget.bookId);
              layout = const ReaderConfigValues();
            }),
            child: const Text('Khôi phục mặc định EPUB của cuốn này'),
          ),
        ],
      ],
    );
  }
}
