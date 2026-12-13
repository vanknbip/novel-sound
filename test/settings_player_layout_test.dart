import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/pages/settings_page.dart';
import 'package:fqapp/pages/settings_category_page.dart';
import 'package:fqapp/pages/system_tts_settings_page.dart';
import 'package:fqapp/services/app_theme.dart';
import 'package:fqapp/services/app_theme_style.dart';
import 'package:fqapp/services/audio_preferences.dart';
import 'package:fqapp/services/drama_feature_preferences.dart';
import 'package:fqapp/services/player_layout_preferences.dart';
import 'package:fqapp/widgets/desktop_settings_body.dart';
import 'package:fqapp/widgets/wenku/wenku_overlay.dart';

import 'support/app_ui_host.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AudioPreferences.instance.resetForTest();
    PlayerLayoutPreferences.mode.value = PlayerLayoutMode.immersive;
    themeModeNotifier.value = ThemeMode.light;
  });

  tearDown(() {
    AudioPreferences.instance.resetForTest();
    PlayerLayoutPreferences.mode.value = PlayerLayoutMode.immersive;
    themeModeNotifier.value = ThemeMode.system;
    debugDefaultTargetPlatformOverride = null;
  });

  Future<void> mountSettings(
    WidgetTester tester, {
    Size window = const Size(430, 900),
  }) async {
    await tester.binding.setSurfaceSize(window);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.createTheme(Brightness.light),
        home: const SettingsPage(),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openCategory(WidgetTester tester, String title) async {
    final entry = find.byKey(ValueKey('settings-entry-$title'));
    await tester.scrollUntilVisible(
      entry,
      240,
      scrollable: find.descendant(
        of: find.byKey(const ValueKey('categories')),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(entry);
    await tester.pumpAndSettle();
  }

  // 设置菜单选项在弹层里的定位：行内 selector 与菜单项可能显示同一个文案。
  Finder menuOption(String label) => find.descendant(
    of: find.byType(GlassMenuItem),
    matching: find.text(label),
  );

  for (final style in AppThemeStyle.values) {
    testWidgets('Android ${style.name} 短剧设置移除两个自动小窗入口', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({
        'player_floating_window_enabled': true,
        'player_picture_in_picture_auto_enter': true,
      });
      final enabled = DramaFeaturePreferences.instance.enabled;
      final wasEnabled = enabled.value;
      enabled.value = true;
      addTearDown(() => enabled.value = wasEnabled);
      final store = AppThemeStyleStore()..value = style;
      addTearDown(store.dispose);
      await tester.binding.setSurfaceSize(const Size(430, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
      await tester.pumpWidget(
        AppUiHost(store: store, home: const SettingsPage()),
      );
      await tester.pumpAndSettle();
      await openCategory(tester, '短剧设置');

      expect(find.text('Mặc định tắt tiếng khi mở ứng dụng'), findsOneWidget);
      expect(find.text('Bộ giải mã video'), findsOneWidget);
      expect(find.text('离开应用时自动进入小窗'), findsNothing);
      expect(find.text('切后台悬浮窗播放'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('关闭短剧后隐藏播放和缓存设置，开关仍能重新打开', (tester) async {
    final enabled = DramaFeaturePreferences.instance.enabled;
    addTearDown(() => enabled.value = true);
    await mountSettings(tester);
    expect(find.text('短剧设置'), findsOneWidget);

    await openCategory(tester, 'Cài đặt giao diện');
    expect(find.text('Bố cục trang phát'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await openCategory(tester, 'Cài đặt tính năng');
    final toggle = find.text('Tính năng phim ngắn');
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(enabled.value, isFalse);
    expect(toggle, findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('短剧设置'), findsNothing);
    await openCategory(tester, 'Cài đặt giao diện');
    expect(find.text('Bố cục trang phát'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await openCategory(tester, 'Quản lý dữ liệu');
    expect(find.text('Cache offline phim ngắn'), findsNothing);
    expect(find.text('Bộ nhớ đệm offline truyện'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await openCategory(tester, 'Cài đặt tính năng');
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(enabled.value, isTrue);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('短剧设置'), findsOneWidget);
    await openCategory(tester, 'Cài đặt giao diện');
    expect(find.text('Bố cục trang phát'), findsOneWidget);
  });

  testWidgets('外观分类里的播放页布局三选一并落盘', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await mountSettings(tester);
      await openCategory(tester, 'Cài đặt giao diện');

      expect(find.text('Bố cục trang phát'), findsOneWidget);
      // 行尾先显示当前选择（默认沉浸式）。
      expect(find.text('Đắm chìm'), findsOneWidget);

      await tester.tap(find.text('Bố cục trang phát'));
      await tester.pumpAndSettle();

      // 上游 GlassSettingMenu 没有弹层标题，直接列出选项。
      for (final mode in PlayerLayoutMode.values) {
        expect(menuOption(mode.label), findsOneWidget);
      }

      await tester.tap(menuOption('Luôn chia màn hình'));
      await tester.pumpAndSettle();

      expect(PlayerLayoutPreferences.mode.value, PlayerLayoutMode.split);
      final sp = await SharedPreferences.getInstance();
      expect(sp.getString(PlayerLayoutPreferences.key), 'split');
      // 弹层关闭后行尾跟随新选择，旧的「沉浸式」不再出现。
      expect(find.text('Luôn chia màn hình'), findsOneWidget);
      expect(find.text('Đắm chìm'), findsNothing);
      expect(tester.takeException(), isNull);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('选择与当前一致时不重复落盘也不报错', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      PlayerLayoutPreferences.mode.value = PlayerLayoutMode.auto;
      await mountSettings(tester);
      await openCategory(tester, 'Cài đặt giao diện');
      // 行内保留短标签，弹层里仍是完整标签。
      expect(find.text('Tự động chia màn hình'), findsOneWidget);

      await tester.tap(find.text('Bố cục trang phát'));
      await tester.pumpAndSettle();
      expect(menuOption('Tự động thích ứng bố cục'), findsOneWidget);
      expect(find.text('Tự động chia màn hình'), findsOneWidget);
      await tester.tap(menuOption('Tự động thích ứng bố cục'));
      await tester.pumpAndSettle();

      // 早退分支：偏好不变，也没有失败提示。
      expect(PlayerLayoutPreferences.mode.value, PlayerLayoutMode.auto);
      expect(find.text('Tự động chia màn hình'), findsOneWidget);
      expect(
        find.text('Không lưu được bố cục trang phát, đã khôi phục cài đặt gốc'),
        findsNothing,
      );
      // 真正的「不重复落盘」：SP 里仍是初始的「未写入」状态。
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(PlayerLayoutPreferences.key), isNull);
      expect(tester.takeException(), isNull);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  for (final style in AppThemeStyle.values) {
    testWidgets('Linux ${style.name} 隐藏手机设置并保留后台听书与系统朗读', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        SharedPreferences.setMockInitialValues({
          PlayerLayoutPreferences.key: 'split',
          'audio_rate_engine': 'wsola',
          'player_floating_window_enabled': true,
          'player_video_decoder': 'software',
          'drama_mute_when_cold_start': true,
        });
        final store = AppThemeStyleStore()..value = style;
        addTearDown(store.dispose);
        await tester.binding.setSurfaceSize(const Size(430, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
        const ttsChannel = MethodChannel('fqapp/system_tts');
        final messenger = tester.binding.defaultBinaryMessenger;
        var engineQueries = 0;
        messenger.setMockMethodCallHandler(ttsChannel, (call) async {
          if (call.method == 'engines') {
            engineQueries++;
            return {'engines': <Object?>[], 'defaultEngine': null};
          }
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(ttsChannel, null));
        await tester.pumpWidget(
          AppUiHost(store: store, home: const SettingsPage()),
        );
        await tester.pumpAndSettle();
        expect(find.byType(DesktopSettingsBody), findsNothing);
        expect(find.text('Cài đặt giao diện'), findsOneWidget);
        expect(find.text('短剧设置'), findsNothing);

        await openCategory(tester, 'Cài đặt giao diện');
        expect(find.text('Chế độ chủ đề giao diện'), findsOneWidget);
        expect(find.text('Bố cục trang phát'), findsNothing);
        Navigator.of(tester.element(find.byType(SettingsCategoryPage))).pop();
        await tester.pumpAndSettle();

        await openCategory(tester, 'Quản lý dữ liệu');
        expect(find.text('Cache offline phim ngắn'), findsOneWidget);
        expect(
          find.text('Quản lý tệp đã tải xuống và tác vụ tải xuống'),
          findsOneWidget,
        );
        Navigator.of(tester.element(find.byType(SettingsCategoryPage))).pop();
        await tester.pumpAndSettle();

        await openCategory(tester, 'Cài đặt nghe sách');
        expect(find.text('Công cụ đổi tốc độ nghe sách'), findsNothing);
        expect(find.text('Nghe sách nền và giữ hoạt động'), findsOneWidget);
        await tester.tap(find.text('Nghe sách nền và giữ hoạt động'));
        await tester.pumpAndSettle();
        expect(AudioPreferences.instance.backgroundPlayback.value, isFalse);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getBool('audio_background_playback_enabled'), isFalse);
        expect(prefs.getString(PlayerLayoutPreferences.key), 'split');
        expect(prefs.getString('audio_rate_engine'), 'wsola');
        expect(prefs.getBool('player_floating_window_enabled'), isTrue);
        expect(prefs.getString('player_video_decoder'), 'software');
        expect(prefs.getBool('drama_mute_when_cold_start'), isTrue);

        await tester.tap(find.text('Đọc thành tiếng (hệ thống)'));
        await tester.pumpAndSettle();
        expect(find.byType(SystemTtsSettingsPage), findsOneWidget);
        expect(engineQueries, 1);
        expect(tester.takeException(), isNull);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  testWidgets('桌面端不提供播放页布局入口', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await mountSettings(tester, window: const Size(1280, 800));
      // Windows 走桌面设置台，默认侧栏已选中外观。
      expect(find.text('Chế độ chủ đề giao diện'), findsOneWidget);
      expect(find.text('Bố cục trang phát'), findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
