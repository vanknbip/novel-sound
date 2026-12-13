import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../services/boss_key_service.dart';
import '../services/playback_hotkey_preferences.dart';
import '../services/playback_hotkey_service.dart';
import '../services/platform_capabilities.dart';
import '../widgets/settings/desktop_hotkey_recorder.dart';
import '../widgets/settings/settings_archive_rows.dart';
import 'settings_category_page.dart';

class PlaybackHotkeySettingsPage extends StatefulWidget {
  const PlaybackHotkeySettingsPage({super.key});

  @override
  State<PlaybackHotkeySettingsPage> createState() =>
      _PlaybackHotkeySettingsPageState();
}

class _PlaybackHotkeySettingsPageState
    extends State<PlaybackHotkeySettingsPage> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(PlaybackHotkeyPreferences.instance.load());
  }

  Future<void> _apply(Future<BossKeyApplyResult> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final result = await action();
      if (!result.ok && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(result.errorMessage ?? 'Đặt phím tắt thất bại'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final prefs = PlaybackHotkeyPreferences.instance;
    final service = PlaybackHotkeyService.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([
        prefs.enabled,
        prefs.shortcut,
        service.status,
      ]),
      builder: (context, _) => SettingsCategoryPage(
        title: 'Phím tắt phát toàn cục',
        code: 'SYSTEM / PLAYBACK HOTKEY',
        items: [
          SettingsItem(
            icon: CupertinoIcons.playpause,
            title: 'Bật phát/tạm dừng toàn cục',
            rowBuilder: (_) => SettingsToggleRow(
              key: const ValueKey('settings-playback-hotkey-toggle'),
              icon: CupertinoIcons.playpause,
              title: 'Bật phát/tạm dừng toàn cục',
              description: supportsSystemTts
                  ? 'Khi ứng dụng hoặc cửa sổ khác mất tiêu điểm, chuyển đổi nghe sách, đọc thành tiếng hệ thống hoặc video phát gần nhất; khi không có phiên phát thì không thực hiện thao tác'
                  : 'Khi ứng dụng hoặc cửa sổ khác mất tiêu điểm, chuyển đổi nghe sách hoặc video phát gần nhất; khi không có phiên phát thì không thực hiện thao tác',
              value: prefs.enabled.value,
              optimistic: false,
              onChanged: _busy
                  ? null
                  : (value) => _apply(() => service.setEnabled(value)),
            ),
          ),
          SettingsItem(
            icon: CupertinoIcons.keyboard,
            title: 'Phím tắt tùy chỉnh',
            subtitle: 'Khi xung đột với phím ẩn nhanh và ứng dụng khác sẽ thông báo, đồng thời giữ phím tắt gốc',
            trailing: Text(prefs.shortcut.value.formatLabel()),
            onTap: _busy
                ? null
                : (context, _) => showDialog<Object>(
                    context: context,
                    builder: (_) => DesktopHotkeyRecorderDialog(
                      initialShortcut: prefs.shortcut.value,
                      playback: true,
                    ),
                  ),
          ),
          SettingsItem(
            icon: CupertinoIcons.arrow_counterclockwise,
            title: 'Khôi phục phím tắt mặc định',
            subtitle: PlaybackHotkeyPreferences.defaultShortcut.formatLabel(),
            onTap: _busy
                ? null
                : (_, _) => _apply(
                    () => service.updateShortcut(
                      PlaybackHotkeyPreferences.defaultShortcut,
                    ),
                  ),
          ),
          SettingsItem(
            icon: CupertinoIcons.info,
            title: 'Hướng dẫn sử dụng',
            rowBuilder: (_) => SettingsHint(
              service.status.value.errorMessage ??
                  (service.status.value.registered
                      ? 'Lắng nghe toàn cục đã có hiệu lực; chỉnh sửa phím tắt có hiệu lực ngay, nhấn lại để chuyển phát hoặc tạm dừng.'
                      : 'Mặc định tắt. Sau khi bật, phím tắt có thể dùng cả trong và ngoài ứng dụng; tắt hoặc thoát ứng dụng sẽ hủy đăng ký.'),
            ),
          ),
        ],
      ),
    );
  }
}
