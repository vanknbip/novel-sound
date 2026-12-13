import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/reader_preferences.dart';
import '../../services/reader_style_store.dart';
import 'reader_theme.dart';

Future<void> showReaderPresetsSheet(
  BuildContext context, {
  required String bookId,
  required ReaderPreferences preferences,
  required ValueChanged<ReaderPreferences> onChanged,
}) async {
  final store = ReaderStyleStore.instance;
  await store.load();
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _ReaderPresets(
      bookId: bookId,
      preferences: preferences,
      onChanged: onChanged,
    ),
  );
}

class _ReaderPresets extends StatefulWidget {
  const _ReaderPresets({
    required this.bookId,
    required this.preferences,
    required this.onChanged,
  });
  final String bookId;
  final ReaderPreferences preferences;
  final ValueChanged<ReaderPreferences> onChanged;
  @override
  State<_ReaderPresets> createState() => _ReaderPresetsState();
}

class _ReaderPresetsState extends State<_ReaderPresets> {
  final store = ReaderStyleStore.instance;
  late ReaderPreferences current = widget.preferences;
  String? error;
  Future<void> run(Future<void> Function() action) async {
    try {
      await action();
      if (mounted) setState(() => error = null);
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    }
  }

  Future<String?> name(String title, [String initial = '']) async {
    final controller = TextEditingController(text: initial);
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Tên'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Hủy'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Xác nhận'),
          ),
        ],
      ),
    );
    controller.dispose();
    return result == null || result.isEmpty ? null : result;
  }

  Future<void> apply() async {
    current = await store.resolve(widget.bookId, current);
    widget.onChanged(current);
  }

  Future<void> export(String? id) async {
    final text = store.exportJson(id: id);
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Xuất preset dàn trang'),
        content: SizedBox(
          width: 520,
          height: 300,
          child: SingleChildScrollView(child: SelectableText(text)),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: text));
              if (context.mounted) Navigator.pop(context);
            },
            child: const Text('Sao chép JSON'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Đóng'),
          ),
        ],
      ),
    );
  }

  Future<void> import() async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'Bố cục JSON',
          extensions: ['json'],
          mimeTypes: ['application/json'],
        ),
      ],
    );
    if (file != null) {
      await store.importJson(await File(file.path).readAsString());
    }
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: MediaQuery.sizeOf(context).height * .85,
    child: Column(
      children: [
        ListTile(
          title: const Text('Preset bố cục'),
          trailing: IconButton(
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.close),
          ),
        ),
        SwitchListTile(
          title: const Text('Trình bày riêng cho cuốn này'),
          subtitle: const Text(
            'Sau khi đóng lưu kiểu riêng, bật lại có thể khôi phục',
          ),
          value:
              store.book(widget.bookId).values['independentReadStyle'] is Map,
          onChanged: (enabled) => run(() async {
            current = await store.setIndependent(
              widget.bookId,
              enabled,
              current,
            );
            widget.onChanged(current);
          }),
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        Expanded(
          child: ListView(
            children: [
              for (final preset in store.presets)
                ListTile(
                  key: ValueKey('reader-preset-${preset.id}'),
                  leading: Icon(
                    store.readStyleSelect == preset.id
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                  ),
                  title: Text(preset.name),
                  subtitle: Text(
                    '${preset.preferences.themePreset.label} · Nội dung ${formatReaderHexColor(preset.preferences.effectiveTextColor)}',
                    style: const TextStyle(fontSize: 12),
                  ),
                  onTap: () => run(() async {
                    current = await store.select(
                      preset.id,
                      bookId: widget.bookId,
                      current: current,
                    );
                    widget.onChanged(current);
                  }),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 28,
                        height: 28,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color:
                              preset.preferences.contrastReferenceBackground ??
                              preset.preferences.themePreset.backgroundColor,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: preset.preferences.themePreset.borderColor,
                          ),
                        ),
                        child: Text(
                          'Chữ',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: preset.preferences.effectiveTextColor,
                          ),
                        ),
                      ),
                      PopupMenuButton<String>(
                        onSelected: (action) => run(() async {
                          switch (action) {
                            case 'rename':
                              final label = await name('Đổi tên', preset.name);
                              if (label != null) {
                                await store.rename(preset.id, label);
                              }
                            case 'copy':
                              final label = await name(
                                'Sao chép preset',
                                '${preset.name} (bản sao)',
                              );
                              if (label != null) {
                                await store.duplicate(preset.id, label);
                                await apply();
                              }
                            case 'delete':
                              await store.delete(preset.id);
                              await apply();
                            case 'restore':
                              await store.restoreCurrent(preset.id);
                              await apply();
                            case 'export':
                              await export(preset.id);
                          }
                        }),
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                            value: 'rename',
                            child: Text('Đổi tên'),
                          ),
                          PopupMenuItem(value: 'copy', child: Text('Sao chép')),
                          PopupMenuItem(value: 'export', child: Text('Xuất')),
                          PopupMenuItem(
                            value: 'restore',
                            child: Text('Khôi phục mặc định của preset này'),
                          ),
                          PopupMenuItem(value: 'delete', child: Text('Xóa')),
                        ],
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        Wrap(
          spacing: 8,
          children: [
            TextButton(
              onPressed: () => run(() async {
                final label = await name('Tạo preset mới');
                if (label != null) {
                  await store.create(label, current);
                  await apply();
                }
              }),
              child: const Text('Tạo mới'),
            ),
            TextButton(
              onPressed: () => run(import),
              child: const Text('Nhập từ tệp'),
            ),
            TextButton(
              onPressed: () => run(() => export(null)),
              child: const Text('Xuất tất cả'),
            ),
            TextButton(
              onPressed: () => run(() async {
                final confirmed = await showDialog<bool>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: const Text('Khôi phục tất cả preset?'),
                    content: const Text(
                      'Chỉ tạo lại danh sách preset. Nhân vật, quy tắc và kiểu riêng đã lưu cho cuốn này sẽ được giữ lại.',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: const Text('Hủy'),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('Khôi phục'),
                      ),
                    ],
                  ),
                );
                if (confirmed == true) {
                  await store.restoreAll();
                  await apply();
                }
              }),
              child: const Text('Khôi phục tất cả mặc định'),
            ),
          ],
        ),
        const SizedBox(height: 16),
      ],
    ),
  );
}
