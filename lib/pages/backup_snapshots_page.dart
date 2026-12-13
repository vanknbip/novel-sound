import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../services/backup_snapshot_store.dart';
import '../services/sync/multi_device_sync_service.dart';
import '../widgets/home/home_design.dart';
import '../widgets/settings/settings_adaptive.dart';
import '../widgets/settings/settings_archive_page.dart';
import '../widgets/settings/settings_archive_rows.dart';
import '../widgets/wenku/wenku_ui.dart';

/// Displays automatic pre-restore / pre-sync local snapshots and provides
/// one-tap rollback with SHA-256 verification and manual snapshot creation.
class BackupSnapshotsPage extends StatefulWidget {
  const BackupSnapshotsPage({super.key, this.store});

  final BackupSnapshotStore? store;

  @override
  State<BackupSnapshotsPage> createState() => _BackupSnapshotsPageState();
}

class _BackupSnapshotsPageState extends State<BackupSnapshotsPage> {
  late final BackupSnapshotStore _store =
      widget.store ?? BackupSnapshotStore.instance;
  List<BackupSnapshotMeta> _snapshots = const [];
  bool _loading = true;
  bool _busy = false;
  String? _message;
  bool _error = false;

  @override
  void initState() {
    super.initState();
    _store.changes.addListener(_reload);
    unawaited(_reload());
  }

  @override
  void dispose() {
    _store.changes.removeListener(_reload);
    super.dispose();
  }

  Future<void> _reload() async {
    try {
      final list = await _store.list();
      if (!mounted) return;
      setState(() {
        _snapshots = list;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  Future<void> _createManualSnapshot() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
      _error = false;
    });
    try {
      final meta = await _store.capture(
        reason: 'Snapshot điểm khôi phục tạo thủ công',
      );
      if (!mounted) return;
      setState(() {
        _message = 'Đã tạo bản chụp cục bộ (${meta.summary})';
      });
      await _reload();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = true;
        _message = 'Tạo bản chụp thất bại: $e';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _rollback(BackupSnapshotMeta meta) async {
    if (_busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Xác nhận hoàn nguyên về ảnh chụp nhanh này?'),
        content: Text(
          'Sẽ khôi phục kệ sách trên máy, tiến độ đọc, thống kê, nhóm, dấu trang và gạch chân, quy tắc thay thế, chủ đề giao diện và cài đặt di động về trạng thái lúc ${_formatTime(meta.createdAt)} (${meta.summary}).\n\n'
          'Sẽ không sửa bất kỳ thông tin đăng nhập tài khoản, API Key hay mật khẩu WebDAV nào.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            key: const Key('snapshot-rollback-confirm'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Xác nhận hoàn nguyên'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _busy = true;
      _message = null;
      _error = false;
    });
    try {
      if (identical(_store, BackupSnapshotStore.instance)) {
        await MultiDeviceSyncService.instance.rollbackToSnapshot(meta.id);
      } else {
        await _store.rollback(meta.id);
      }
      if (!mounted) return;
      setState(() {
        _message =
            'Đã quay lại bản chụp lúc ${_formatTime(meta.createdAt)}, dữ liệu và cài đặt trên máy đã có hiệu lực.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = true;
        _message = e is FormatException ? e.message : 'Khôi phục thất bại: $e';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(BackupSnapshotMeta meta) async {
    if (_busy) return;
    try {
      await _store.delete(meta.id);
      await _reload();
    } catch (_) {}
  }

  static String _formatTime(DateTime dt) {
    final local = dt.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}:${two(local.second)}';
  }

  static String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }

  @override
  Widget build(BuildContext context) {
    final palette = HomePalette.of(context);
    return SettingsArchivePage(
      title: 'Snapshot và khôi phục',
      code: 'BACKUP / ROLLBACK SNAPSHOTS',
      child: _loading
          ? const Center(child: CircularProgressIndicator())
          : Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: ListView(
                  padding: featurePadding(context),
                  children: [
                    SettingsHint(
                      'Trước mỗi lần khôi phục bản sao lưu cục bộ hoặc hợp nhất đồng bộ đám mây, hệ thống sẽ tự tạo một ảnh chụp nhanh nén cục bộ có kiểm tra SHA-256 (giữ tối đa 10 bản gần nhất, không chứa mật khẩu hay thông tin đăng nhập nào), nếu khôi phục nhầm có thể hoàn nguyên chỉ với một chạm.',
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      key: const Key('snapshot-create-now'),
                      onPressed: _busy ? null : _createManualSnapshot,
                      icon: const Icon(LucideIcons.camera, size: 17),
                      label: Text(
                        _busy
                            ? 'Đang xử lý…'
                            : 'Tạo ngay ảnh chụp nhanh điểm khôi phục',
                      ),
                    ),
                    if (_message case final message?) ...[
                      const SizedBox(height: 14),
                      SettingsMessage(message: message, error: _error),
                    ],
                    const SizedBox(height: 18),
                    if (_snapshots.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 32),
                        child: Center(
                          child: Text(
                            'Chưa có ảnh chụp lịch sử. Sau khi khôi phục sao lưu, đồng bộ đám mây hoặc nhấn nút phía trên sẽ tự động ghi lại tại đây.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13.5,
                              color: palette.muted,
                            ),
                          ),
                        ),
                      )
                    else
                      for (final meta in _snapshots)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Card(
                            key: ValueKey('snapshot-card-${meta.id}'),
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    children: [
                                      Icon(
                                        LucideIcons.clock,
                                        size: 16,
                                        color: palette.muted,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          meta.reason,
                                          style: TextStyle(
                                            fontSize: 14.5,
                                            fontWeight: FontWeight.w600,
                                            color: palette.ink,
                                          ),
                                        ),
                                      ),
                                      Text(
                                        _formatBytes(meta.byteLength),
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: palette.muted,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    _formatTime(meta.createdAt),
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: palette.muted,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    meta.summary,
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: palette.ink,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: [
                                      TextButton.icon(
                                        key: Key('snapshot-delete-${meta.id}'),
                                        onPressed: _busy
                                            ? null
                                            : () => _delete(meta),
                                        icon: const Icon(
                                          LucideIcons.trash,
                                          size: 15,
                                        ),
                                        label: const Text('Xóa'),
                                      ),
                                      const SizedBox(width: 8),
                                      FilledButton.tonalIcon(
                                        key: Key(
                                          'snapshot-rollback-${meta.id}',
                                        ),
                                        onPressed: _busy
                                            ? null
                                            : () => _rollback(meta),
                                        icon: const Icon(
                                          LucideIcons.rotate_ccw,
                                          size: 15,
                                        ),
                                        label: const Text(
                                          'Khôi phục ảnh chụp này',
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                  ],
                ),
              ),
            ),
    );
  }
}
