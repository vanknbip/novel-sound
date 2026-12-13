import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../services/core_library_manager.dart';
import '../services/desktop_platform.dart' show isIOSPlatform, isWindowsDesktop;
import '../widgets/home/home_design.dart';
import '../widgets/settings/settings_widgets.dart';
import '../widgets/settings/settings_presentation.dart';

class CoreLibraryPage extends StatefulWidget {
  const CoreLibraryPage({super.key});

  @override
  State<CoreLibraryPage> createState() => _CoreLibraryPageState();
}

class _CoreLibraryPageState extends State<CoreLibraryPage> {
  final _manager = CoreLibraryManager.instance;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_manager.refreshState());
  }

  Future<void> _import() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final result = await _manager.pickAndImportCore();
      if (result == null || !mounted) return;
      final choice = await showDialog<_CoreActivationChoice>(
        context: context,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          title: const Text('Thư viện lõi đã được xác minh'),
          content: const Text(
            'Hãy chọn thời điểm lõi nhập có hiệu lực. Lõi đang chạy sẽ không bị thay thế.',
          ),
          actions: [
            TextButton(
              onPressed: () =>
                  Navigator.pop(context, _CoreActivationChoice.nextLaunch),
              child: const Text('Có hiệu lực khi mở lần sau'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(context, _CoreActivationChoice.restart),
              child: const Text('Khởi động lại ngay để áp dụng'),
            ),
          ],
        ),
      );
      if (!mounted || choice == null) return;
      if (choice == _CoreActivationChoice.nextLaunch) {
        _showMessage('Đã lưu lõi được nhập, có hiệu lực khi mở App lần sau');
        return;
      }
      final restarted = await _manager.restartNow();
      if (!restarted && mounted) {
        _showMessage(
          'Nền tảng hiện tại không thể tự khởi động lại an toàn, lõi đã nhập sẽ có hiệu lực khi mở lần sau',
        );
      }
    } on CoreLibraryImportException catch (error) {
      if (mounted) _showMessage(error.message);
    } catch (_) {
      if (mounted)
        _showMessage(
          'Nhập thư viện lõi thất bại, vui lòng chọn đúng tệp nền tảng',
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restore() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await _manager.restoreBundledCore();
      if (mounted)
        _showMessage(
          'Đã khôi phục lõi tích hợp sẵn, có hiệu lực khi mở App lần sau',
        );
    } catch (_) {
      if (mounted)
        _showMessage('Khôi phục lõi tích hợp thất bại, vui lòng thử lại sau');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<CoreLibraryState>(
      valueListenable: _manager.state,
      builder: (context, state, _) {
        final page = SettingsScaffold(
          title: 'Thư viện lõi',
          showBack: Navigator.of(context).canPop(),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              SettingsGroupCard(
                children: [
                  SettingsRow(
                    icon: CupertinoIcons.square_stack_3d_up,
                    iconTile: true,
                    title: 'Lõi hiện tại',
                    subtitle: state.version == null
                        ? state.activeSourceLabel
                        : '${state.activeSourceLabel} · ${state.version}',
                    trailing: state.pendingRestart
                        ? const Text('Chờ khởi động lại')
                        : null,
                  ),
                  if (state.pendingRestart)
                    SettingsRow(
                      icon: LucideIcons.info,
                      iconTile: true,
                      title: 'Đã xác thực lõi được nhập',
                      subtitle: 'Chỉ bật sau khi chọn “Khởi động lại ngay để có hiệu lực” hoặc có hiệu lực khi mở lần sau',
                      showChevron: false,
                    ),
                  if (!isIOSPlatform)
                    SettingsRow(
                      icon: CupertinoIcons.folder_badge_plus,
                      iconTile: true,
                      title: _busy
                          ? 'Đang kiểm tra…'
                          : 'Thư viện lõi được nhập',
                      subtitle: 'Kiểm tra theo nền tảng, kiến trúc, giao diện và khả năng tải của máy này',
                      onTap: _busy ? null : _import,
                    ),
                  if (state.source == CoreLibrarySource.imported)
                    SettingsRow(
                      icon: CupertinoIcons.arrow_counterclockwise,
                      iconTile: true,
                      title: 'Khôi phục lõi tích hợp',
                      subtitle: 'Tắt và xóa tệp lõi đã nhập',
                      onTap: _busy ? null : _restore,
                    ),
                ],
              ),
              SizedBox(height: isWindowsDesktop ? 14 : 16),
              Text(
                isIOSPlatform
                    ? 'Lõi iOS được liên kết tĩnh với App, không hỗ trợ nhập hoặc thay đổi khi chạy. Để cập nhật lõi, cần cài bản App mới.'
                    : 'Lõi được nhập chỉ lưu trong thư mục riêng của App. Nếu macOS bị chính sách chữ ký hệ thống từ chối, hệ thống sẽ giữ lõi tích hợp sẵn.',
                style: TextStyle(
                  color: HomePalette.of(context).muted,
                  fontSize: 12,
                  height: 1.5,
                ),
              ),
            ],
          ),
        );
        return isWindowsDesktop ? page : SettingsPresentation(child: page);
      },
    );
  }
}

enum _CoreActivationChoice { restart, nextLaunch }
