import 'package:material_ui/material_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../services/sync/multi_device_sync_service.dart';
import '../services/sync/sync_folder_name.dart';
import '../services/sync/sync_setup_session.dart';
import '../services/sync/sync_transport.dart';
import '../widgets/settings/settings_widgets.dart';

class SyncFolderPicker extends StatefulWidget {
  const SyncFolderPicker({
    super.key,
    required this.session,
    this.previousFolderId,
    this.previousFolderName,
  });
  final SyncSetupSession session;
  final String? previousFolderId;
  final String? previousFolderName;
  @override
  State<SyncFolderPicker> createState() => _SyncFolderPickerState();
}

class _SyncFolderPickerState extends State<SyncFolderPicker> {
  late final stack = [widget.session.root];
  List<SyncFolder> folders = [];
  bool loading = true;
  String? error;
  SyncFolder get current => stack.last;
  List<String> get currentPathSegments {
    return current.path.split('/').where((part) => part.isNotEmpty).toList();
  }

  bool get isCloud =>
      !isWebDavProvider(widget.session.config['provider']) &&
      !{'ftp', 'ftps', 'smb'}.contains(widget.session.config['provider']);
  bool get showShortcuts => isCloud && stack.length == 1;
  bool get canSelect {
    if (loading || error != null) return false;
    final provider = widget.session.config['provider'];
    if (isWebDavProvider(provider)) return true;
    return switch (provider) {
      'ftp' || 'ftps' => currentPathSegments.isNotEmpty,
      'smb' => currentPathSegments.length > 1,
      _ => stack.length > 1,
    };
  }

  List<SyncFolder> get shortcutFolders {
    if (!showShortcuts) return const [];
    final previous =
        folders
            .where((folder) => folder.id == widget.previousFolderId)
            .firstOrNull ??
        folders
            .where((folder) => folder.name == widget.previousFolderName)
            .firstOrNull;
    return [
      ?previous,
      for (final folder in folders)
        if (folder.name == defaultSyncFolderName && folder.id != previous?.id)
          folder,
    ];
  }

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final result = await widget.session.folders(current);
      if (mounted) setState(() => folders = result);
    } catch (failure) {
      if (mounted) {
        setState(
          () => error = failure is SyncFailure
              ? failure.message
              : 'Đọc mục lục thất bại, vui lòng kiểm tra kết nối rồi thử lại',
        );
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> create() async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _NewFolderDialog(
        initialName: isWebDavProvider(widget.session.config['provider'])
            ? ''
            : defaultSyncFolderName,
      ),
    );
    if (name != null && mounted) await createFolder(name);
  }

  Future<void> createFolder(String name, {bool useImmediately = false}) async {
    if (loading || error != null) return;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final folder = await widget.session.createFolder(current, name);
      if (!mounted) return;
      if (useImmediately) {
        Navigator.pop(context, folder);
        return;
      }
      stack.add(folder);
      await load();
    } catch (failure) {
      if (!mounted) return;
      if (useImmediately) {
        await load();
      } else {
        setState(() => loading = false);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            failure is SyncFailure ? failure.message : 'Tạo thư mục mới thất bại, vui lòng kiểm tra quyền rồi thử lại',
          ),
        ),
      );
    }
  }

  void openFolder(SyncFolder folder) {
    stack.add(folder);
    load();
  }

  Widget folderList() {
    final shortcuts = shortcutFolders;
    final shortcutIds = shortcuts.map((folder) => folder.id).toSet();
    final remaining = folders
        .where((folder) => !shortcutIds.contains(folder.id))
        .toList();
    if (!showShortcuts && remaining.isEmpty) {
      return const Center(
        child: Text('Trong thư mục này không có thư mục con'),
      );
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (showShortcuts) ...[
          SettingsGroupCard(
            children: [
              if (shortcuts.isEmpty)
                SettingsRow(
                  title: 'Tạo và sử dụng thư mục 【$defaultSyncFolderName】',
                  icon: LucideIcons.folder_plus,
                  onTap: () =>
                      createFolder(defaultSyncFolderName, useImmediately: true),
                ),
              for (final folder in shortcuts)
                SettingsRow(
                  title: folder.name,
                  subtitle: folder.name == defaultSyncFolderName
                      ? 'Thư mục đồng bộ mặc định'
                      : 'Thư mục đồng bộ đã dùng lần trước',
                  icon: LucideIcons.folder,
                  onTap: () => openFolder(folder),
                  trailing: TextButton(
                    onPressed: () => Navigator.pop(context, folder),
                    child: const Text('Sử dụng'),
                  ),
                ),
            ],
          ),
          if (remaining.isNotEmpty) const SizedBox(height: 16),
        ],
        if (remaining.isNotEmpty)
          SettingsGroupCard(
            children: [
              for (final folder in remaining)
                SettingsRow(
                  title: folder.name,
                  icon: LucideIcons.folder,
                  onTap: () => openFolder(folder),
                ),
            ],
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => SettingsScaffold(
    title: 'Chọn thư mục đồng bộ',
    actions: [
      IconButton(
        tooltip: 'Tạo thư mục mới',
        onPressed: loading || error != null ? null : create,
        icon: const Icon(LucideIcons.folder_plus),
      ),
    ],
    body: SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: SettingsGroupCard(
              children: [
                if (stack.length > 1)
                  SettingsRow(
                    title: 'Cấp trên',
                    icon: LucideIcons.arrow_up,
                    onTap: loading
                        ? null
                        : () {
                            stack.removeLast();
                            load();
                          },
                  ),
                SettingsRow(
                  title: current.name,
                  subtitle: current.path,
                  icon: LucideIcons.folder,
                ),
              ],
            ),
          ),
          Expanded(
            child: loading
                ? const Center(child: CircularProgressIndicator())
                : error != null
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text(error!, textAlign: TextAlign.center),
                        ),
                        TextButton(
                          onPressed: load,
                          child: const Text('Thử lại'),
                        ),
                      ],
                    ),
                  )
                : folderList(),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: canSelect
                    ? () => Navigator.pop(context, current)
                    : null,
                child: const Text('Sử dụng thư mục này'),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _NewFolderDialog extends StatefulWidget {
  const _NewFolderDialog({required this.initialName});
  final String initialName;
  @override
  State<_NewFolderDialog> createState() => _NewFolderDialogState();
}

class _NewFolderDialogState extends State<_NewFolderDialog> {
  late final controller = TextEditingController(text: widget.initialName);
  String? error;
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void submit() {
    try {
      validateSyncFolderName(controller.text.trim());
      Navigator.pop(context, controller.text.trim());
    } on SyncFailure catch (failure) {
      setState(() => error = failure.message);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Tạo thư mục mới'),
    content: TextField(
      controller: controller,
      autofocus: true,
      decoration: InputDecoration(labelText: 'Tên thư mục', errorText: error),
      onSubmitted: (_) => submit(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Hủy'),
      ),
      FilledButton(onPressed: submit, child: const Text('Tạo')),
    ],
  );
}
