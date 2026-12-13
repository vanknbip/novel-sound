import '../services/tablet_preferences.dart';

import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/app_theme.dart';
import '../services/app_theme_style.dart';
import '../services/audio_preferences.dart';
import '../services/platform_capabilities.dart';
import '../models/audio_extra.dart';
import '../services/drama_feature_preferences.dart';
import '../services/startup_preferences.dart';
import '../services/desktop_platform.dart';
import '../services/linux_platform.dart' show isLinuxDesktop;
import '../services/player_layout_preferences.dart';
import '../services/player_preferences.dart';
import '../services/book_open_preferences.dart';
import '../services/boss_key_preferences.dart';
import '../services/playback_hotkey_preferences.dart';
import '../services/drama_mute_preferences.dart';
import '../services/haptic_preferences.dart';
import '../services/library_store.dart';
import '../widgets/desktop_settings_body.dart';
import '../widgets/theme_backdrop.dart';
import '../widgets/desktop_shell_scope.dart';
import '../widgets/liquid_theme_reveal.dart';
import '../widgets/home/home_design.dart';
import '../widgets/settings/settings_archive_rows.dart';
import '../widgets/settings/settings_widgets.dart';
import '../widgets/settings/settings_home_list.dart';
import '../widgets/settings/settings_presentation.dart';
import '../widgets/wenku/wenku_ui.dart';
import 'about_page.dart';
import 'core_library_page.dart';
import 'legado_source_manager_page.dart';
import 'plugin_manager_page.dart';
import 'api_service_page.dart';
import 'proxy_settings_page.dart';
import 'boss_key_settings_page.dart';
import 'playback_hotkey_settings_page.dart';
import 'cached_books_page.dart';
import 'cached_dramas_page.dart';
import 'library_backup_page.dart';
import 'multi_device_sync_page.dart';
import 'settings_category_page.dart';
import 'system_tts_settings_page.dart';
import 'text_replacement_page.dart';
import 'txt_toc_rules_page.dart';
import 'theme_page.dart';
import 'reader_preferences_page.dart';
import 'ai_reading/settings/ai_settings_page.dart';

/// Application settings share one category inventory across both layouts.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _search = TextEditingController();

  void _searchChanged(String _) => setState(() {});

  void _clearSearch() {
    _search.clear();
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {});
  }

  @override
  void initState() {
    super.initState();
    DramaFeaturePreferences.instance.enabled.addListener(_onDramaChanged);
    if (isWindowsDesktop) DesktopShellState.enterSettings();
  }

  void _onDramaChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    DramaFeaturePreferences.instance.enabled.removeListener(_onDramaChanged);
    if (isWindowsDesktop) DesktopShellState.exitSettings();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 开关读的是 ValueNotifier：先把持久化的值读出来，读到后自动重绘。
    unawaited(BookOpenPreferences.instance.load());
    if (!isMediaDesktop) return _buildContent(context);
    unawaited(BossKeyPreferences.instance.load());
    unawaited(PlaybackHotkeyPreferences.instance.load());
    return ListenableBuilder(
      listenable: Listenable.merge([
        BossKeyPreferences.instance.enabled,
        BossKeyPreferences.instance.shortcut,
        PlaybackHotkeyPreferences.instance.enabled,
        PlaybackHotkeyPreferences.instance.shortcut,
      ]),
      builder: (context, _) => _buildContent(context),
    );
  }

  Widget _buildContent(BuildContext context) {
    final categories = <SettingsCategory>[
      SettingsCategory(
        icon: SettingsCategoryIcons.appearance,
        title: 'Cài đặt giao diện',
        subtitle: isMediaDesktop ? 'Chế độ chủ đề giao diện, OLED đen tuyền' : 'Chế độ chủ đề giao diện, chế độ máy tính bảng, bố cục trang phát',
        // 用 builder 而不是固定 items：切到深色 / 切回浅色后，分类页重建
        // 时会重新判定，OLED 行不必退出重进就能出现或消失。
        // 播放页布局只在手机端有效（Windows/Linux 由桌面播放器承担）。
        itemsBuilder: (context) => [
          _themeModeItem(),
          SettingsItem(
            icon: CupertinoIcons.paintbrush,
            title: 'Phong cách chủ đề',
            subtitle: 'Chủ đề giao diện tích hợp sẵn, phối màu tùy chỉnh và thư viện chủ đề giao diện',
            trailingBuilder: (_) => ListenableBuilder(
              listenable: AppThemeStyleStore.instance,
              builder: (_, _) => Text(
                AppThemeStyleStore.instance.selectedLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            onTap: (context, _) => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const ThemePage()),
            ),
          ),
          _themeTransitionItem(),
          if (!isMediaDesktop) _tabletModeItem(),
          if (isDarkAppearance(
            systemBrightness: MediaQuery.platformBrightnessOf(context),
          ))
            _oledModeItem(),
          if (!isMediaDesktop && DramaFeaturePreferences.visible)
            _playerLayoutItem(),
        ],
      ),
      SettingsCategory(
        icon: SettingsCategoryIcons.reading,
        title: 'Cài đặt đọc',
        subtitle: 'Lối vào đọc, thay thế nội dung, tối ưu đọc bằng AI',
        items: [
          SettingsItem(
            icon: LucideIcons.book_open_check,
            title: 'Trình đọc truyện',
            subtitle: 'Nền đọc, lật trang, phông chữ và bố cục',
            onTap: (context, _) => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const ReaderPreferencesPage()),
            ),
          ),
          _shelfDirectReaderItem(),
          _discoverDirectReaderItem(),
          SettingsItem(
            icon: CupertinoIcons.textformat,
            title: 'Thay thế nội dung',
            subtitle: 'Tùy chỉnh quy tắc thay thế văn bản thường hoặc regex',
            onTap: (context, _) => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const TextReplacementPage()),
            ),
          ),
          SettingsItem(
            icon: LucideIcons.list_tree,
            title: 'Quy tắc mục lục TXT cục bộ',
            subtitle: 'Biểu thức chính quy chia chương, quy tắc tùy chỉnh và nhập/xuất Legado',
            onTap: (context, _) => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const TxtTocRulesPage()),
            ),
          ),
          SettingsItem(
            icon: LucideIcons.sparkles,
            title: 'Tối ưu đọc AI',
            subtitle:
                'Hiệu đính, bảo vệ phản hồi, hiệu đính trước và ngân sách',
            onTap: (context, _) => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const AiSettingsPage()),
            ),
          ),
        ],
      ),
      SettingsCategory(
        icon: SettingsCategoryIcons.listening,
        title: 'Cài đặt nghe sách',
        subtitle: supportsSystemTts
            ? 'Giọng đọc mặc định, tốc độ mặc định, phát nền và đọc thành tiếng của hệ thống'
            : 'Giọng đọc mặc định, tốc độ mặc định và phát nền',
        items: [
          _defaultVoiceItem(),
          _defaultRateItem(),
          _backgroundAudioItem(),
          if (!isMediaDesktop) _audioRateEngineItem(),
          if (supportsSystemTts)
            SettingsItem(
              icon: CupertinoIcons.mic,
              title: 'Đọc thành tiếng (hệ thống)',
              subtitle: 'Chọn engine TTS và tốc độ, hỗ trợ sách cục bộ',
              onTap: (context, _) => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const SystemTtsSettingsPage(),
                ),
              ),
            ),
        ],
      ),
      if (!isLinuxDesktop && DramaFeaturePreferences.visible)
        SettingsCategory(
          icon: SettingsCategoryIcons.drama,
          title: 'Cài đặt phim ngắn',
          subtitle: 'Phát',
          items: [
            _muteWhenColdStartItem(),
            if (!isMediaDesktop) _videoDecoderItem(),
          ],
        ),
      SettingsCategory(
        icon: CupertinoIcons.slider_horizontal_3,
        title: 'Cài đặt tính năng',
        subtitle: 'Trang khởi động, tính năng phim ngắn, rung và phím tắt màn hình chính',
        group: SettingsCategoryGroup.experience,
        items: [
          _startupDefaultPageItem(),
          _autoOpenLastReadItem(),
          _dramaFeatureItem(),
          if (HapticPreferences.supported) _hapticsItem(),
          if (isMediaDesktop)
            SettingsItem(
              icon: SettingsCategoryIcons.bossKey,
              title: 'Phím sếp',
              subtitle: 'Phím tắt toàn cục ẩn cửa sổ và hành vi phát',
              trailingBuilder: (_) => ListenableBuilder(
                listenable: Listenable.merge([
                  BossKeyPreferences.instance.enabled,
                  BossKeyPreferences.instance.shortcut,
                ]),
                builder: (context, _) => Text(
                  BossKeyPreferences.instance.enabled.value
                      ? BossKeyPreferences.instance.shortcut.value.formatLabel()
                      : 'Đã tắt',
                ),
              ),
              onTap: (context, _) => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const BossKeySettingsPage()),
              ),
            ),
          if (isMediaDesktop)
            SettingsItem(
              icon: CupertinoIcons.playpause,
              title: 'Phím tắt phát toàn cục',
              subtitle: 'Chuyển đổi phát và tạm dừng nghe sách hoặc video trong ứng dụng khác',
              trailingBuilder: (_) => ListenableBuilder(
                listenable: Listenable.merge([
                  PlaybackHotkeyPreferences.instance.enabled,
                  PlaybackHotkeyPreferences.instance.shortcut,
                ]),
                builder: (context, _) => Text(
                  PlaybackHotkeyPreferences.instance.enabled.value
                      ? PlaybackHotkeyPreferences.instance.shortcut.value
                            .formatLabel()
                      : 'Đã tắt',
                ),
              ),
              onTap: (context, _) => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const PlaybackHotkeySettingsPage(),
                ),
              ),
            ),
        ],
      ),
      SettingsCategory(
        icon: SettingsCategoryIcons.data,
        title: 'Quản lý dữ liệu',
        subtitle: 'Sao lưu và khôi phục, cache và lịch sử',
        group: SettingsCategoryGroup.dataAndNetwork,
        itemsBuilder: (context) => [
          SettingsItem(
            icon: CupertinoIcons.folder,
            title: 'Sao lưu và nhập',
            subtitle: 'Sao lưu, khôi phục trên máy này và nhập kệ sách Fanqie',
            onTap: (context, _) => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const LibraryBackupPage()),
            ),
          ),
          SettingsItem(
            icon: CupertinoIcons.book,
            title: 'Bộ nhớ đệm offline truyện',
            subtitle: 'Đọc tiếp offline, xem dung lượng chiếm và dọn cache',
            onTap: (context, _) => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const CachedBooksPage()),
            ),
          ),
          if (DramaFeaturePreferences.visible)
            SettingsItem(
              icon: CupertinoIcons.play_rectangle,
              title: 'Cache offline phim ngắn',
              subtitle: isLinuxDesktop
                  ? 'Quản lý tệp đã tải xuống và tác vụ tải xuống'
                  : 'Tải xuống phim ngắn, phát offline và dọn cache',
              onTap: (context, _) => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const CachedDramasPage()),
              ),
            ),
          _clearHistItem(),
        ],
      ),
      SettingsCategory(
        icon: Icons.sync,
        title: 'Cài đặt đồng bộ',
        subtitle: 'Đồng bộ đa thiết bị',
        group: SettingsCategoryGroup.dataAndNetwork,
        items: [
          SettingsItem(
            icon: Icons.sync,
            title: 'Đồng bộ đa thiết bị',
            subtitle:
                'Chỉ đồng bộ yêu thích Fanqie, lịch sử đọc/phát và phim đã xem',
            onTap: (context, _) => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const MultiDeviceSyncPage()),
            ),
          ),
        ],
      ),
      SettingsCategory(
        icon: SettingsCategoryIcons.service,
        title: 'Cài đặt mạng',
        subtitle: 'Proxy và dịch vụ giao diện cục bộ',
        group: SettingsCategoryGroup.dataAndNetwork,
        items: [
          if (isWindowsDesktop || isLinuxDesktop)
            SettingsItem(
              icon: CupertinoIcons.arrow_right_arrow_left,
              title: 'Cài đặt proxy',
              subtitle: 'Proxy mạng lõi, địa chỉ proxy và cấu hình kết nối',
              onTap: (context, _) => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const ProxySettingsPage()),
              ),
            ),
          SettingsItem(
            icon: SettingsCategoryIcons.service,
            title: 'Dịch vụ giao diện',
            subtitle: 'Địa chỉ API cục bộ và các endpoint khả dụng',
            onTap: (context, _) => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const ApiServicePage()),
            ),
          ),
        ],
      ),
      SettingsCategory(
        icon: CupertinoIcons.square_stack_3d_up,
        title: 'Thư viện lõi',
        subtitle: isIOSPlatform
            ? 'Xem lõi tích hợp sẵn, iOS không hỗ trợ nhập'
            : 'Xem, nhập hoặc khôi phục thư viện lõi trên máy này',
        group: SettingsCategoryGroup.system,
        pageBuilder: (_) => const CoreLibraryPage(),
        items: const [],
      ),
      SettingsCategory(
        icon: CupertinoIcons.cube_box,
        title: 'Plugin nguồn truyện',
        subtitle: 'Nhập, bật hoặc gỡ cài đặt plugin nguồn truyện ZIP cục bộ',
        group: SettingsCategoryGroup.system,
        pageBuilder: (_) => const PluginManagerPage(),
        items: const [],
      ),
      SettingsCategory(
        icon: CupertinoIcons.doc_text_search,
        title: 'Nguồn truyện Legado',
        subtitle: 'Nhập nguồn truyện Legado JSON cộng đồng, quản lý nhóm và kiểm tra hàng loạt',
        group: SettingsCategoryGroup.system,
        pageBuilder: (_) => const LegadoSourceManagerPage(),
        items: const [],
      ),
      SettingsCategory(
        icon: SettingsCategoryIcons.about,
        title: 'Giới thiệu',
        subtitle: 'Phiên bản và thông tin ứng dụng',
        group: SettingsCategoryGroup.system,
        pageBuilder: (_) => const AboutPage(),
        items: const [],
      ),
    ];

    final Widget body;
    if (isWindowsDesktop) {
      body = Scaffold(
        backgroundColor: HomePalette.of(context).canvas,
        body: ThemeBackdrop(
          child: DesktopSettingsBody(
            categories: categories,
            search: _search,
            onSearchChanged: _searchChanged,
          ),
        ),
      );
    } else {
      body = SettingsPresentation(
        child: SettingsScaffold(
          title: 'Cài đặt ứng dụng',
          showBack: Navigator.of(context).canPop(),
          body: SettingsHomeList(
            categories: categories,
            search: _search,
            onSearchChanged: _searchChanged,
            onOpen: (category, itemTitle) =>
                _openCategory(context, category, itemTitle),
          ),
        ),
      );
    }
    return PopScope(
      canPop: _search.text.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _clearSearch();
      },
      child: body,
    );
  }

  Future<void> _openCategory(
    BuildContext context,
    SettingsCategory category,
    String? itemTitle,
  ) async {
    FocusManager.instance.primaryFocus?.unfocus();
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder:
            category.pageBuilder ??
            (_) => SettingsCategoryPage(
              title: category.title,
              items: category.items,
              itemsBuilder: category.itemsBuilder,
              highlightedTitle: itemTitle,
            ),
      ),
    );
    if (mounted && _search.text.isNotEmpty) _clearSearch();
  }

  // ── 外观 ──────────────────────────────────────────────────────────────

  /// 主题模式（参考 legado 的 themeMode）：跟随系统 / 浅色 / 深色 / 墨水屏
  /// 四选一，墨水屏既然也是一种外观就并进这个入口，不再单列一个开关。
  SettingsItem _themeModeItem() => SettingsItem(
    icon: CupertinoIcons.moon_stars,
    title: 'Chế độ chủ đề giao diện',
    rowBuilder: (context) => ListenableBuilder(
      listenable: Listenable.merge([themeModeNotifier, einkModeNotifier]),
      builder: (context, _) => GlassSettingMenu<_AppearanceChoice>(
        icon: CupertinoIcons.moon_stars,
        label: 'Chế độ chủ đề giao diện',
        value: _appearance,
        options: {
          for (final choice in _AppearanceChoice.values) choice: choice.label,
        },
        reduceMotion: MediaQuery.disableAnimationsOf(context),
        onChanged: (choice) => _setAppearance(context, choice),
      ),
    ),
  );

  /// 当前外观：墨水屏优先级最高（深色反白在墨水屏上残影最重），
  /// 没有开墨水屏时再按深色模式取值。
  _AppearanceChoice get _appearance {
    if (einkModeNotifier.value) return _AppearanceChoice.eink;
    switch (themeModeNotifier.value) {
      case ThemeMode.light:
        return _AppearanceChoice.light;
      case ThemeMode.dark:
        return _AppearanceChoice.dark;
      case ThemeMode.system:
        return _AppearanceChoice.system;
    }
  }

  /// 主题模式落盘：浅色 / 深色 / 跟随系统写 theme_mode，墨水屏另存
  /// eink_mode。选墨水屏时保留原先的浅色 / 深色值，退出墨水屏能回到它。
  Future<void> _setAppearance(
    BuildContext context,
    _AppearanceChoice choice,
  ) async {
    LiquidThemeReveal.setOrigin(context);
    final eink = choice == _AppearanceChoice.eink;
    final mode = switch (choice) {
      _AppearanceChoice.system => ThemeMode.system,
      _AppearanceChoice.light => ThemeMode.light,
      _AppearanceChoice.dark => ThemeMode.dark,
      _AppearanceChoice.eink => themeModeNotifier.value,
    };
    try {
      await setAppAppearance(mode: mode, eink: eink);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Giao diện đã cập nhật, nhưng không thể lưu'),
          ),
        );
      }
    }
  }

  SettingsItem _themeTransitionItem() => SettingsItem(
    icon: Icons.water_drop_outlined,
    title: 'Hiệu ứng chuyển chủ đề giao diện',
    subtitle: einkModeNotifier.value
        ? 'Tự động tắt trong chế độ màn hình mực điện tử'
        : 'Khi chuyển sáng/tối, chủ đề mới hiện ra như chất lỏng dâng lên',
    rowBuilder: (context) => ListenableBuilder(
      listenable: Listenable.merge([
        themeTransitionEnabledNotifier,
        einkModeNotifier,
      ]),
      builder: (context, _) {
        final eink = einkModeNotifier.value;
        return SettingsToggleRow(
          icon: Icons.water_drop_outlined,
          title: 'Hiệu ứng chuyển chủ đề giao diện',
          description: eink ? 'Tự động tắt trong chế độ màn hình mực điện tử' : 'Khi chuyển sáng/tối, chủ đề mới hiện ra như chất lỏng dâng lên',
          value: !eink && themeTransitionEnabledNotifier.value,
          onChanged: eink
              ? null
              : (value) async {
                  themeTransitionEnabledNotifier.value = value;
                  try {
                    final sp = await SharedPreferences.getInstance();
                    if (!await sp.setBool(themeTransitionEnabledKey, value)) {
                      throw StateError('Theme animation preference not saved');
                    }
                  } catch (_) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Cài đặt hoạt ảnh đã cập nhật nhưng không thể lưu',
                          ),
                        ),
                      );
                    }
                  }
                },
        );
      },
    ),
  );

  SettingsItem _tabletModeItem() => SettingsItem(
    icon: Icons.tablet_mac_outlined,
    title: 'Chế độ máy tính bảng',
    subtitle: 'Màn hình rộng dùng điều hướng bên và bố cục rộng, cửa sổ hẹp tự khôi phục bố cục gọn',
    rowBuilder: (context) => ValueListenableBuilder<bool>(
      valueListenable: TabletPreferences.instance.enabled,
      builder: (context, enabled, _) => SettingsToggleRow(
        icon: Icons.tablet_mac_outlined,
        title: 'Chế độ máy tính bảng',
        description: 'Màn hình rộng dùng điều hướng bên và bố cục rộng, cửa sổ hẹp tự khôi phục bố cục gọn',
        optimistic: false,
        value: enabled,
        onChanged: (value) async {
          try {
            await TabletPreferences.instance.setEnabled(value);
          } catch (_) {
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text(
                    'Lưu chế độ máy tính bảng thất bại, vui lòng thử lại',
                  ),
                ),
              );
            }
          }
        },
      ),
    ),
  );

  SettingsItem _dramaFeatureItem() => SettingsItem(
    icon: LucideIcons.clapperboard,
    title: 'Tính năng phim ngắn',
    subtitle: 'Sau khi đóng ẩn lối vào phim ngắn và truyện tranh động',
    rowBuilder: (context) => ValueListenableBuilder<bool>(
      valueListenable: DramaFeaturePreferences.instance.enabled,
      builder: (context, enabled, _) => SettingsToggleRow(
        icon: LucideIcons.clapperboard,
        title: 'Tính năng phim ngắn',
        description: 'Sau khi đóng ẩn lối vào phim ngắn và truyện tranh động',
        optimistic: false,
        value: enabled,
        onChanged: (value) async {
          try {
            await DramaFeaturePreferences.instance.setEnabled(value);
          } catch (_) {
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text(
                    'Lưu cài đặt phim ngắn thất bại, vui lòng thử lại',
                  ),
                ),
              );
            }
          }
        },
      ),
    ),
  );

  SettingsItem _defaultVoiceItem() => SettingsItem(
    icon: CupertinoIcons.headphones,
    title: 'Giọng mặc định',
    rowBuilder: (context) => ValueListenableBuilder<DefaultListeningVoice>(
      valueListenable: AudioPreferences.instance.defaultVoice,
      builder: (context, value, _) => GlassSettingMenu<DefaultListeningVoice>(
        icon: CupertinoIcons.headphones,
        label: 'Giọng mặc định',
        value: value,
        options: {
          for (final voice in DefaultListeningVoice.values) voice: voice.label,
        },
        reduceMotion: MediaQuery.disableAnimationsOf(context),
        onChanged: (voice) async {
          try {
            await AudioPreferences.instance.setDefaultVoice(voice);
          } catch (_) {
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text(
                    'Lưu giọng đọc mặc định thất bại, vui lòng thử lại',
                  ),
                ),
              );
            }
          }
        },
      ),
    ),
  );

  SettingsItem _defaultRateItem() => SettingsItem(
    icon: CupertinoIcons.speedometer,
    title: 'Tốc độ mặc định',
    rowBuilder: (context) => ValueListenableBuilder<double>(
      valueListenable: AudioPreferences.instance.defaultRate,
      builder: (context, value, _) => GlassSettingMenu<double>(
        icon: CupertinoIcons.speedometer,
        label: 'Tốc độ mặc định',
        value: value,
        options: {
          for (final rate in AudioPreferences.playbackRates) rate: '${rate}x',
        },
        reduceMotion: MediaQuery.disableAnimationsOf(context),
        onChanged: (rate) async {
          try {
            await AudioPreferences.instance.setDefaultRate(rate);
          } catch (_) {
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text(
                    'Lưu tốc độ mặc định thất bại, vui lòng thử lại',
                  ),
                ),
              );
            }
          }
        },
      ),
    ),
  );

  SettingsItem _hapticsItem() => SettingsItem(
    icon: CupertinoIcons.waveform,
    title: 'Phản hồi rung',
    subtitle: 'Rung của nút điều khiển, kệ sách và cử chỉ phát, không ảnh hưởng bàn phím hệ thống',
    rowBuilder: (context) => ValueListenableBuilder<bool>(
      valueListenable: HapticPreferences.instance,
      builder: (context, value, _) => SettingsToggleRow(
        key: const ValueKey('settings-haptics'),
        icon: CupertinoIcons.waveform,
        title: 'Phản hồi rung',
        description: 'Rung của nút điều khiển, kệ sách và cử chỉ phát, không ảnh hưởng bàn phím hệ thống',
        value: value,
        onChanged: (enabled) async {
          final saved = await HapticPreferences.instance.setEnabled(enabled);
          if (!saved && context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'Không thể áp dụng hoặc lưu đầy đủ cài đặt rung, vui lòng thử lại',
                ),
              ),
            );
          }
        },
      ),
    ),
  );

  /// OLED 纯黑：画布纯黑省电，卡片 / 弹层保持近黑，靠描边撑住层次。
  /// 只在深色外观下显示（浅色 / 墨水屏没有可省的黑）。
  SettingsItem _oledModeItem() => SettingsItem(
    icon: CupertinoIcons.device_phone_portrait,
    title: 'Đen thuần OLED',
    subtitle:
        'Vùng đen tuyền lớn tiết kiệm pin, chỉ có hiệu lực ở giao diện tối',
    rowBuilder: (context) => ValueListenableBuilder<bool>(
      valueListenable: oledModeNotifier,
      builder: (context, value, _) => SettingsToggleRow(
        icon: CupertinoIcons.device_phone_portrait,
        title: 'Đen thuần OLED',
        description:
            'Vùng đen tuyền lớn tiết kiệm pin, chỉ có hiệu lực ở giao diện tối',
        value: value,
        onChanged: (v) => _setOledMode(context, v),
      ),
    ),
  );

  Future<void> _setOledMode(BuildContext context, bool value) async {
    oledModeNotifier.value = value;
    try {
      final sp = await SharedPreferences.getInstance();
      if (!await sp.setBool(oledModeKey, value)) {
        throw StateError('OLED preference was not saved');
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Đen thuần OLED đã cập nhật, nhưng không lưu được'),
          ),
        );
      }
    }
  }

  /// 播放页布局：沉浸式 / 横屏片源自动分屏 / 始终分屏。
  ///
  /// 只影响短剧播放页，Windows 隐藏（桌面已有 304dp 停靠选集面板）。
  SettingsItem _playerLayoutItem() => SettingsItem(
    icon: CupertinoIcons.rectangle_split_3x1,
    title: 'Bố cục trang phát',
    rowBuilder: (context) => ValueListenableBuilder<PlayerLayoutMode>(
      valueListenable: PlayerLayoutPreferences.mode,
      builder: (context, value, _) => GlassSettingMenu<PlayerLayoutMode>(
        icon: CupertinoIcons.rectangle_split_3x1,
        label: 'Bố cục trang phát',
        value: value,
        // 行内保留短标签（「自动分屏」），弹层里仍是完整说明性标签。
        valueLabel: value.shortLabel,
        options: {for (final mode in PlayerLayoutMode.values) mode: mode.label},
        reduceMotion: MediaQuery.disableAnimationsOf(context),
        onChanged: (mode) => _setPlayerLayout(context, mode),
      ),
    ),
  );

  Future<void> _setPlayerLayout(
    BuildContext context,
    PlayerLayoutMode value,
  ) async {
    final previous = PlayerLayoutPreferences.mode.value;
    if (previous == value && PlayerLayoutPreferences.hasSavedMode.value) return;
    PlayerLayoutPreferences.mode.value = value;
    try {
      if (!await PlayerLayoutPreferences.save(value)) {
        throw StateError('Player layout preference was not saved');
      }
    } catch (_) {
      // 落盘失败就退回原选择，避免界面显示与实际不一致。
      PlayerLayoutPreferences.mode.value = previous;
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Không lưu được bố cục trang phát, đã khôi phục cài đặt gốc',
            ),
          ),
        );
      }
    }
  }

  // ── 启动与功能 ────────────────────────────────────────────────────────

  SettingsItem _startupDefaultPageItem() => SettingsItem(
    icon: CupertinoIcons.home,
    title: 'Trang mặc định khi khởi động',
    subtitle: 'Khi khởi động ứng dụng mặc định vào trang chủ, kệ sách hoặc phim ngắn; khi lối vào bị ẩn tự động quay lại kệ sách',
    rowBuilder: (context) => ListenableBuilder(
      listenable: Listenable.merge([
        StartupPreferences.instance.defaultPage,
        DramaFeaturePreferences.instance.enabled,
      ]),
      builder: (context, _) {
        final showDrama = DramaFeaturePreferences.instance.enabled.value;
        final effective = StartupPreferences.instance.resolveDefaultPage(
          dramaEnabled: showDrama,
        );
        return GlassSettingMenu<StartupPage>(
          key: const ValueKey('settings-startup-default-page'),
          icon: CupertinoIcons.home,
          label: 'Trang mặc định khi khởi động',
          value: effective,
          options: {
            StartupPage.home: StartupPage.home.label,
            StartupPage.shelf: StartupPage.shelf.label,
            if (showDrama) StartupPage.drama: StartupPage.drama.label,
          },
          reduceMotion: MediaQuery.disableAnimationsOf(context),
          onChanged: (page) => _setStartupDefaultPage(context, page),
        );
      },
    ),
  );

  Future<void> _setStartupDefaultPage(
    BuildContext context,
    StartupPage page,
  ) async {
    try {
      await StartupPreferences.instance.setDefaultPage(page);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Không lưu được cài đặt trang mặc định khi khởi động, vui lòng thử lại',
            ),
          ),
        );
      }
    }
  }

  SettingsItem _autoOpenLastReadItem() => SettingsItem(
    icon: CupertinoIcons.book_circle,
    title: 'Tự động mở lần đọc trước khi khởi động',
    subtitle: 'Sau khi khởi động nguội tự động tiếp tục đọc cuốn sách đã mở lần trước',
    rowBuilder: (context) => ValueListenableBuilder<bool>(
      valueListenable: StartupPreferences.instance.autoOpenLastRead,
      builder: (context, value, _) => SettingsToggleRow(
        key: const ValueKey('settings-auto-open-last-read'),
        icon: CupertinoIcons.book_circle,
        title: 'Tự động mở lần đọc trước khi khởi động',
        description: 'Sau khi khởi động nguội tự động tiếp tục đọc cuốn sách đã mở lần trước',
        value: value,
        onChanged: (enabled) => _setAutoOpenLastRead(context, enabled),
      ),
    ),
  );

  Future<void> _setAutoOpenLastRead(BuildContext context, bool enabled) async {
    try {
      await StartupPreferences.instance.setAutoOpenLastRead(enabled);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Không thể lưu cài đặt tự động mở lần đọc trước, vui lòng thử lại',
            ),
          ),
        );
      }
    }
  }

  // ── 阅读 ──────────────────────────────────────────────────────────────

  /// 默认关＝现有行为（先进详情页）。听书/短剧与加载失败时仍停留在详情页。
  ///
  /// 书架的「我的书」和发现入口分成两条（issue #103）：书架里的书点开多半是
  /// 接着读，首页/搜索里的书往往还要先看简介，一条全局开关会让两边互相干扰。
  SettingsItem _shelfDirectReaderItem() => SettingsItem(
    icon: CupertinoIcons.book,
    title: 'Chạm sách trên kệ để vào đọc trực tiếp',
    subtitle: 'Khi chạm vào sách trong kệ sách, lịch sử đọc sẽ bỏ qua trang chi tiết, đọc tiếp từ tiến độ lần trước',
    rowBuilder: (context) => ValueListenableBuilder<bool>(
      valueListenable: BookOpenPreferences.instance.shelfDirectReader,
      builder: (context, value, _) => SettingsToggleRow(
        icon: CupertinoIcons.book,
        title: 'Chạm sách trên kệ để vào đọc trực tiếp',
        description: 'Khi chạm vào sách trong kệ sách, lịch sử đọc sẽ bỏ qua trang chi tiết, đọc tiếp từ tiến độ lần trước',
        value: value,
        onChanged: (v) => BookOpenPreferences.instance.setShelfDirectReader(v),
      ),
    ),
  );

  SettingsItem _discoverDirectReaderItem() => SettingsItem(
    icon: CupertinoIcons.search,
    title: 'Chạm vào sách ở trang chủ và tìm kiếm để vào đọc ngay',
    subtitle: 'Khi chạm vào sách ở các lối vào như trang chủ, tìm kiếm, bảng xếp hạng, trang tác giả sẽ bỏ qua trang chi tiết',
    rowBuilder: (context) => ValueListenableBuilder<bool>(
      valueListenable: BookOpenPreferences.instance.discoverDirectReader,
      builder: (context, value, _) => SettingsToggleRow(
        icon: CupertinoIcons.search,
        title: 'Chạm vào sách ở trang chủ và tìm kiếm để vào đọc ngay',
        description: 'Khi chạm vào sách ở các lối vào như trang chủ, tìm kiếm, bảng xếp hạng, trang tác giả sẽ bỏ qua trang chi tiết',
        value: value,
        onChanged: (v) =>
            BookOpenPreferences.instance.setDiscoverDirectReader(v),
      ),
    ),
  );

  // ── 听书 ──────────────────────────────────────────────────────────────

  SettingsItem _backgroundAudioItem() => SettingsItem(
    icon: CupertinoIcons.headphones,
    title: 'Nghe sách nền và giữ hoạt động',
    subtitle: 'Khi chuyển sang nền hoặc khóa màn hình vẫn tiếp tục phát, và thẻ điều khiển luôn hiển thị trên thanh thông báo',
    rowBuilder: (context) => ValueListenableBuilder<bool>(
      valueListenable: AudioPreferences.instance.backgroundPlayback,
      builder: (context, value, _) => SettingsToggleRow(
        icon: CupertinoIcons.headphones,
        title: 'Nghe sách nền và giữ hoạt động',
        description: 'Khi chuyển sang nền hoặc khóa màn hình vẫn tiếp tục phát, và thẻ điều khiển luôn hiển thị trên thanh thông báo',
        value: value,
        onChanged: (v) => AudioPreferences.instance.setBackgroundPlayback(v),
      ),
    ),
  );

  /// 听书倍速的变速实现（issue #129）：默认交给系统混音器，高倍速下明显
  /// 没那么「电音」；内建 Sonic 作为厂商实现异常时的回退档。
  ///
  /// 与「视频解码器」同理：audio sink 在 build 时定型，新建播放器才生效。
  SettingsItem _audioRateEngineItem() => SettingsItem(
    icon: CupertinoIcons.speedometer,
    title: 'Công cụ đổi tốc độ nghe sách',
    rowBuilder: (context) => ValueListenableBuilder<AudioRateEngine>(
      valueListenable: AudioPreferences.instance.rateEngine,
      builder: (context, value, _) => GlassSettingMenu<AudioRateEngine>(
        icon: CupertinoIcons.speedometer,
        label: 'Công cụ đổi tốc độ nghe sách',
        value: value,
        options: {
          for (final engine in AudioRateEngine.values) engine: engine.label,
        },
        reduceMotion: MediaQuery.disableAnimationsOf(context),
        onChanged: AudioPreferences.instance.setRateEngine,
      ),
    ),
  );

  // ── 短剧 ──────────────────────────────────────────────────────────────

  /// 官方设置项「开启应用时默认静音」（`GlobalMuteConfig` 标题，持久层
  /// `open_mute_when_cold_start`，默认 false＝有声起播）。
  SettingsItem _muteWhenColdStartItem() => SettingsItem(
    icon: CupertinoIcons.volume_off,
    title: 'Mặc định tắt tiếng khi mở ứng dụng',
    subtitle: 'Khi vào phim ngắn sẽ phát tắt tiếng, có thể hủy ở trang phát',
    rowBuilder: (context) => ValueListenableBuilder<bool>(
      valueListenable: DramaMutePreferences.instance.muteWhenColdStart,
      builder: (context, value, _) => SettingsToggleRow(
        icon: CupertinoIcons.volume_off,
        title: 'Mặc định tắt tiếng khi mở ứng dụng',
        description:
            'Khi vào phim ngắn sẽ phát tắt tiếng, có thể hủy ở trang phát',
        value: value,
        onChanged: DramaMutePreferences.instance.set,
      ),
    ),
  );

  /// 视频解码器（issue #92）：硬解异常的机型可以手动切软解。
  ///
  /// 只有**新起的播放器**会采用新设置——ExoPlayer 的 renderer 在 build 时
  /// 定型，所以行内说明写明需重新进入播放页。
  SettingsItem _videoDecoderItem() => SettingsItem(
    icon: CupertinoIcons.videocam,
    title: 'Bộ giải mã video',
    rowBuilder: (context) => const _VideoDecoderMenu(),
  );

  // ── 数据 ──────────────────────────────────────────────────────────────

  SettingsItem _clearHistItem() => SettingsItem(
    icon: CupertinoIcons.trash,
    title: 'Xóa sạch lịch sử',
    subtitle: 'Xóa tất cả lịch sử đọc/phát và tổng thời lượng',
    onTap: (context, setState) => _confirmClear(
      context,
      'Xóa sạch lịch sử',
      'Xác nhận xóa sạch toàn bộ lịch sử đọc/phát và tổng thời lượng?',
      LibraryStore.instance.clearReadingData,
    ),
  );

  Future<void> _confirmClear(
    BuildContext context,
    String title,
    String message,
    Future<void> Function() action,
  ) async {
    final ok = await showSettingsConfirmDialog(
      context: context,
      title: title,
      message: message,
      confirmLabel: 'Xóa sạch',
      destructive: true,
    );
    if (!ok || !context.mounted) return;
    try {
      await action();
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Đã xóa sạch')));
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Xóa sạch thất bại, vui lòng thử lại')),
        );
      }
    }
  }
}

/// 视频解码器选择行：先读出持久化值，选择后把行内值同步为新选择。
///
/// Kept stateful so a save that only updates the decoder cache rebuilds the
/// selector; the upstream `StateSetter` refresh pattern is not needed here.
class _VideoDecoderMenu extends StatefulWidget {
  const _VideoDecoderMenu();

  @override
  State<_VideoDecoderMenu> createState() => _VideoDecoderMenuState();
}

class _VideoDecoderMenuState extends State<_VideoDecoderMenu> {
  VideoDecoderPreference _value = DecoderPreferenceCache.current;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final value = await PlayerPreferences.loadVideoDecoder();
      if (mounted) setState(() => _value = value);
    } catch (_) {
      // Keep the in-memory default when disk cannot be read.
    }
  }

  Future<void> _save(BuildContext context, VideoDecoderPreference value) async {
    if (value == _value) return;
    try {
      await DecoderPreferenceCache.set(value);
      if (mounted) setState(() => _value = value);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Không lưu được cài đặt bộ giải mã')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) =>
      GlassSettingMenu<VideoDecoderPreference>(
        icon: CupertinoIcons.videocam,
        label: 'Bộ giải mã video',
        value: _value,
        options: {
          for (final value in VideoDecoderPreference.values) value: value.label,
        },
        reduceMotion: MediaQuery.disableAnimationsOf(context),
        onChanged: (value) => _save(context, value),
      );
}

/// 主题模式的可选项：三种深浅色模式 + 墨水屏。墨水屏本不是 ThemeMode，
/// 但用户眼里它就是第四种外观，所以放进同一个选择器（同 legado）。
enum _AppearanceChoice {
  system('Theo hệ thống'),
  light('Màu sáng'),
  dark('Màu tối'),
  eink('Màn hình mực điện tử');

  const _AppearanceChoice(this.label);

  final String label;
}
