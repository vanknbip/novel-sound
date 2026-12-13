import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:material_ui/material_ui.dart';

import '../services/boss_key_preferences.dart';
import '../services/boss_key_service.dart';
import '../services/platform_capabilities.dart';
import '../widgets/app_ui/app_ui_scope.dart';
import '../widgets/settings/desktop_hotkey_recorder.dart';
import '../widgets/home/home_design.dart';
import '../widgets/settings/settings_archive_page.dart';
import '../widgets/settings/settings_archive_rows.dart';
import '../widgets/settings/settings_widgets.dart';
import '../widgets/wenku/wenku_ui.dart';

/// Desktop settings page for configuring the global boss key.
class BossKeySettingsPage extends StatefulWidget {
  const BossKeySettingsPage({super.key});

  @override
  State<BossKeySettingsPage> createState() => _BossKeySettingsPageState();
}

class _BossKeySettingsPageState extends State<BossKeySettingsPage> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(BossKeyPreferences.instance.load());
  }

  Future<void> _setEnabled(bool enabled) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final result = await BossKeyService.instance.setEnabled(enabled);
      if (!mounted) return;
      if (!result.ok && result.errorMessage != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(result.errorMessage!)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openRecorder() async {
    if (_busy) return;
    final current = BossKeyPreferences.instance.shortcut.value;
    final updated = await showDialog<BossKeyShortcut>(
      context: context,
      barrierDismissible: true,
      builder: (_) => DesktopHotkeyRecorderDialog(initialShortcut: current),
    );
    if (!mounted || updated == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Phím sếp đã cập nhật thành ${updated.formatLabel()}'),
      ),
    );
  }

  Future<void> _resetDefault() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final result = await BossKeyService.instance.updateShortcut(
        BossKeyShortcut.defaultShortcut,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.ok
                ? 'Đã khôi phục phím tắt mặc định ${BossKeyShortcut.defaultShortcut.formatLabel()}'
                : (result.errorMessage ??
                      'Khôi phục phím tắt mặc định thất bại'),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final classic = AppUiScope.isClassic(context);
    final prefs = BossKeyPreferences.instance;
    final service = BossKeyService.instance;
    // The classic shell extends behind its AppBar. Read the clearance before
    // that shell adds its own MediaQuery padding.
    final classicTopPadding = featurePadding(context).top;

    return SettingsArchivePage(
      title: 'Phím sếp',
      code: 'SYSTEM / BOSS KEY',
      child: ListenableBuilder(
        listenable: Listenable.merge([
          prefs.enabled,
          prefs.shortcut,
          prefs.pauseWhenHidden,
          service.status,
        ]),
        builder: (context, _) {
          final enabled = prefs.enabled.value;
          final shortcut = prefs.shortcut.value;
          final status = service.status.value;
          final isDefault = shortcut == BossKeyShortcut.defaultShortcut;
          final shortcutLabel = shortcut.formatLabel();

          final rows = <Widget>[
            SettingsToggleRow(
              key: const ValueKey('settings-boss-key-toggle'),
              icon: CupertinoIcons.eye_slash,
              title: 'Bật phím sếp',
              description: 'Nhấn phím tắt toàn cục để ẩn cửa sổ (gồm thanh tác vụ), nhấn lại để khôi phục; hành vi phát do cài đặt bên dưới quyết định',
              value: enabled,
              optimistic: false,
              onChanged: _busy ? null : _setEnabled,
            ),
            GlassSettingMenu<bool>(
              icon: CupertinoIcons.playpause,
              label: 'Khi ẩn',
              value: prefs.pauseWhenHidden.value,
              options: const {
                true: 'Tạm dừng phát',
                false: 'Tiếp tục phát trong nền',
              },
              reduceMotion: MediaQuery.disableAnimationsOf(context),
              onChanged: (pause) async {
                if (!await prefs.setPauseWhenHidden(pause) && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Lưu hành vi phát khi ẩn thất bại, vui lòng thử lại',
                      ),
                    ),
                  );
                }
              },
            ),
            if (classic)
              SettingsRow(
                key: const ValueKey('settings-boss-key-shortcut'),
                icon: LucideIcons.keyboard,
                iconTile: true,
                title: 'Phím tắt tùy chỉnh',
                subtitle: 'Sau khi nhấn, hãy bấm tổ hợp phím muốn gán (hỗ trợ kích hoạt toàn cục khi ẩn hoặc mất tiêu điểm)',
                value: shortcutLabel,
                onTap: _busy ? null : _openRecorder,
              )
            else
              SettingsLinkRow(
                key: const ValueKey('settings-boss-key-shortcut'),
                icon: CupertinoIcons.keyboard,
                title: 'Phím tắt tùy chỉnh',
                subtitle: 'Sau khi nhấn, hãy bấm tổ hợp phím muốn gán (hỗ trợ kích hoạt toàn cục khi ẩn hoặc mất tiêu điểm)',
                trailing: _ShortcutBadge(label: shortcutLabel),
                onTap: _busy ? null : _openRecorder,
              ),
            if (!isDefault)
              if (classic)
                SettingsRow(
                  key: const ValueKey('settings-boss-key-reset'),
                  icon: LucideIcons.rotate_ccw,
                  iconTile: true,
                  title: 'Khôi phục phím tắt mặc định',
                  subtitle:
                      'Đặt lại thành ${BossKeyShortcut.defaultShortcut.formatLabel()}',
                  showChevron: false,
                  onTap: _busy ? null : _resetDefault,
                )
              else
                SettingsLinkRow(
                  key: const ValueKey('settings-boss-key-reset'),
                  icon: CupertinoIcons.arrow_counterclockwise,
                  title: 'Khôi phục phím tắt mặc định',
                  subtitle:
                      'Đặt lại thành ${BossKeyShortcut.defaultShortcut.formatLabel()}',
                  onTap: _busy ? null : _resetDefault,
                ),
          ];

          final notice = _buildStatusNotice(
            context,
            classic: classic,
            enabled: enabled,
            shortcutLabel: shortcutLabel,
            status: status,
          );

          if (classic) {
            return ListView(
              key: const PageStorageKey('settings-boss-key-classic'),
              padding: EdgeInsets.fromLTRB(16, classicTopPadding, 16, 12),
              children: [
                SettingsGroupCard(children: rows),
                const SizedBox(height: 12),
                notice,
              ],
            );
          }

          return Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: ListView(
                key: const PageStorageKey('settings-boss-key'),
                padding: featurePadding(context).add(
                  EdgeInsets.only(
                    left: MediaQuery.paddingOf(context).left,
                    right: MediaQuery.paddingOf(context).right,
                  ),
                ),
                children: [
                  SettingsPanel(children: rows),
                  const SizedBox(height: 14),
                  notice,
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildStatusNotice(
    BuildContext context, {
    required bool classic,
    required bool enabled,
    required String shortcutLabel,
    required BossKeyStatus status,
  }) {
    final palette = HomePalette.of(context);
    final hasError = status.errorMessage != null;
    final String headline;
    final String body;
    final IconData icon;
    final Color iconColor;

    if (!status.globalHotkeySupported) {
      headline = 'Phiên hiện tại không hỗ trợ phím boss toàn cục';
      body = status.errorMessage ?? 'Phiên desktop hiện tại không thể nghe phím tắt toàn cục sau khi ẩn, đã tắt ẩn để tránh không khôi phục được cửa sổ.';
      icon = LucideIcons.triangle_alert;
      iconColor = palette.accentText;
    } else if (hasError) {
      headline = 'Phím tắt toàn cục chưa có hiệu lực';
      body = status.errorMessage!;
      icon = LucideIcons.triangle_alert;
      iconColor = palette.accentText;
    } else if (enabled && status.registered) {
      headline = 'Lắng nghe toàn cục đã có hiệu lực ($shortcutLabel)';
      body = BossKeyPreferences.instance.pauseWhenHidden.value
          ? 'Khi ẩn sẽ tạm dừng ${supportsSystemTts ? 'Phim ngắn, nghe sách và đọc hệ thống' : 'Phim ngắn và nghe sách'}; nhấn lại $shortcutLabel để khôi phục cửa sổ và lấy tiêu điểm, phát sẽ không tự khôi phục.'
          : 'Khi ẩn vẫn tiếp tục phát nền; nhấn lại $shortcutLabel để khôi phục cửa sổ và lấy tiêu điểm.';
      icon = LucideIcons.shield_check;
      iconColor = palette.accentText;
    } else {
      headline = 'Hướng dẫn sử dụng';
      body =
          'Sau khi bật, bất cứ lúc nào nhấn $shortcutLabel là có thể ẩn cửa sổ và lối vào thanh tác vụ; theo cài đặt 「Khi ẩn」 tạm dừng hoặc tiếp tục phát, nhấn lại một lần khôi phục cửa sổ.';
      icon = LucideIcons.info;
      iconColor = palette.muted;
    }

    final content = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, size: 18, color: iconColor),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                headline,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: palette.ink,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                body,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.45,
                  color: palette.muted,
                ),
              ),
            ],
          ),
        ),
      ],
    );

    if (classic) {
      return SurfacePanel(padding: const EdgeInsets.all(14), child: content);
    }
    return ContentPanel(padding: const EdgeInsets.all(16), child: content);
  }
}

class _ShortcutBadge extends StatelessWidget {
  const _ShortcutBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final palette = HomePalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: palette.soft,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: palette.line),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: palette.ink,
        ),
      ),
    );
  }
}
