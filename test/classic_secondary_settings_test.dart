import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/models/library_backup.dart';
import 'package:fqapp/models/media_item.dart';
import 'package:fqapp/pages/about_page.dart';
import 'package:fqapp/pages/api_service_page.dart';
import 'package:fqapp/pages/fanqie_history_import_page.dart';
import 'package:fqapp/pages/library_backup_page.dart';
import 'package:fqapp/pages/log_viewer_page.dart';
import 'package:fqapp/pages/reading_statistics_page.dart';
import 'package:fqapp/pages/settings_page.dart';
import 'package:fqapp/pages/system_tts_settings_page.dart';
import 'package:fqapp/pages/text_replacement_page.dart';
import 'package:fqapp/services/app_build_info.dart';
import 'package:fqapp/services/app_log.dart';
import 'package:fqapp/services/app_theme.dart';
import 'package:fqapp/services/app_theme_style.dart';
import 'package:fqapp/services/library_store.dart';
import 'package:fqapp/services/shelf_store.dart';
import 'package:fqapp/services/text_replacement_store.dart';
import 'package:fqapp/widgets/home/home_feed_states.dart';
import 'package:fqapp/widgets/mine/classic_mine_heatmap.dart';
import 'package:fqapp/widgets/mine/classic_mine_summary.dart';
import 'package:fqapp/widgets/mine/classic_mine_top_books.dart';
import 'package:fqapp/widgets/mine/mine_summary.dart';
import 'package:fqapp/widgets/settings/settings_home_list.dart';
import 'package:fqapp/widgets/settings/settings_widgets.dart';
import 'package:fqapp/widgets/wenku/wenku_ui.dart';

import 'support/app_ui_host.dart';

/// The secondary settings pages (API console, logs, text replacement, system
/// TTS, about, backup/import, 番茄 import, statistics) under both presentations.
///
/// Classic restores the pre-#291 fqapp-backup@f329399 vocabulary
/// (SettingsGroupCard / SettingsRow / SettingsSwitch / HomeStateView / fixed
/// bottom bars). Archive keeps the Wenku8 surfaces #291 introduced
/// (ArchiveSection / ContentPanel / GlassTextButton / ContentNotice). Each test
/// drives the real page State, then switches the live style to prove the same
/// body keeps working, which is the archive regression for that page.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    einkModeNotifier.value = false;
    oledModeNotifier.value = false;
    themeModeNotifier.value = ThemeMode.light;
    // Local stores back the statistics and backup pages. Initialise them
    // outside the fake-async test body: real file IO never completes there.
    directory = await Directory.systemTemp.createTemp('fqapp-secondary-');
    Hive.init(directory.path);
    await LibraryStore.instance.init();
    await ShelfStore.instance.init();
  });

  tearDown(() async {
    einkModeNotifier.value = false;
    oledModeNotifier.value = false;
    themeModeNotifier.value = ThemeMode.system;
    await Hive.close().timeout(
      const Duration(seconds: 10),
      onTimeout: () => const <void>[],
    );
    try {
      await directory.delete(recursive: true);
    } catch (_) {
      // Temp directory cleanup is noise.
    }
  });

  Future<AppThemeStyleStore> pumpStyled(
    WidgetTester tester,
    Widget page, {
    AppThemeStyle style = AppThemeStyle.classic,
    Size size = const Size(400, 900),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final store = AppThemeStyleStore()..value = style;
    addTearDown(store.dispose);
    await tester.pumpWidget(AppUiHost(store: store, home: page));
    await tester.pumpAndSettle();
    return store;
  }

  testWidgets('classic API console keeps the pre-#291 cards and actions', (
    tester,
  ) async {
    final store = await pumpStyled(tester, const ApiServicePage());

    expect(find.byType(SettingsScaffold), findsOneWidget);
    expect(find.byType(WenkuPage), findsNothing);
    expect(find.text('API cục bộ'), findsOneWidget);
    expect(find.byType(SettingsGroupCard), findsWidgets);
    expect(find.byType(ContentPanel), findsNothing);
    // LAN sharing is the Material switch again, not the archive lens.
    expect(find.byType(Switch), findsWidgets);
    expect(find.byType(AppGlassSwitch), findsNothing);
    expect(find.text('Chia sẻ mạng cục bộ'), findsOneWidget);

    // Endpoint reference still expands, and rows still copy through the same
    // callbacks.
    await tester.tap(find.text('Xem API khả dụng'));
    await tester.pumpAndSettle();
    expect(find.text('Ẩn API'), findsOneWidget);
    for (final endpoint in ['搜索', '详情', 'Mục lục', '正文']) {
      expect(find.text(endpoint), findsOneWidget);
    }
    expect(find.text('Nhật ký chạy'), findsOneWidget);

    // Live switch to archive keeps the same page and State.
    store.value = AppThemeStyle.archive;
    await tester.pumpAndSettle();
    expect(find.byType(WenkuPage), findsOneWidget);
    expect(find.byType(SettingsScaffold), findsNothing);
    expect(find.byType(AppGlassSwitch), findsOneWidget);
    // The toggled endpoint list survived the switch.
    expect(find.text('Ẩn API'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'classic log page keeps the settings AppBar and its empty state',
    (tester) async {
      // Store setup can log unavailable platform keys; this fixture is empty.
      AppLog.instance.clear();
      final store = await pumpStyled(tester, const LogViewerPage());

      expect(find.byType(SettingsScaffold), findsOneWidget);
      expect(find.byType(WenkuPage), findsNothing);
      expect(find.text('Nhật ký'), findsOneWidget);
      expect(find.byTooltip('Thao tác nhật ký'), findsOneWidget);
      expect(find.byType(HomeStateView), findsOneWidget);
      expect(find.byType(ContentNotice), findsNothing);
      expect(find.text('Chưa có nhật ký'), findsOneWidget);

      await tester.tap(find.byTooltip('Thao tác nhật ký'));
      await tester.pumpAndSettle();
      expect(find.text('Xóa sạch chế độ xem hiện tại'), findsOneWidget);
      await tester.tapAt(const Offset(8, 8));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Lõi'));
      await tester.pumpAndSettle();
      expect(find.text('Chưa có nhật ký lõi'), findsOneWidget);

      store.value = AppThemeStyle.archive;
      await tester.pumpAndSettle();
      expect(find.byType(WenkuPage), findsOneWidget);
      expect(find.byType(ContentNotice), findsOneWidget);
      expect(find.byType(HomeStateView), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('classic text replacement saves a drafted rule across a switch', (
    tester,
  ) async {
    final store = TextReplacementStore();
    await store.load();
    final styleStore = await pumpStyled(
      tester,
      TextReplacementPage(store: store),
    );

    expect(find.byType(AppBar), findsOneWidget);
    expect(find.byType(WenkuPage), findsNothing);
    expect(find.byType(ContentNotice), findsNothing);
    expect(find.text('Chưa có quy tắc thay thế'), findsOneWidget);
    // The enable row is a classic SettingsRow with a Material switch.
    expect(find.byKey(const ValueKey('replacement-enabled')), findsOneWidget);
    expect(find.byType(Switch), findsOneWidget);
    expect(find.byType(AppGlassSwitch), findsNothing);
    // The add action sits in the fixed bottom bar as a filled button.
    expect(find.widgetWithText(FilledButton, '添加规则'), findsOneWidget);
    expect(find.byType(GlassPillButton), findsNothing);

    // Draft a rule, then switch presentation before saving: the dialog keeps
    // its text and the page keeps its State.
    await tester.tap(find.byKey(const ValueKey('replacement-add')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('replacement-pattern')),
      '漂亮国',
    );
    await tester.enterText(
      find.byKey(const ValueKey('replacement-value')),
      '美国',
    );
    styleStore.value = AppThemeStyle.archive;
    await tester.pumpAndSettle();
    expect(find.text('漂亮国'), findsOneWidget);
    expect(find.text('美国'), findsOneWidget);

    await tester.tap(find.text('Lưu'));
    await tester.pumpAndSettle();
    expect(store.snapshot.rules.single.pattern, '漂亮国');
    expect(store.snapshot.rules.single.replacement, '美国');
    // The saved rule renders with the archive row vocabulary now.
    expect(find.byKey(const ValueKey('replacement-edit-0')), findsOneWidget);
    expect(find.text('漂亮国'), findsOneWidget);
    expect(find.byType(GlassPillButton), findsOneWidget);
    expect(find.byType(Switch), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('classic system TTS keeps the Material picker and slider', (
    tester,
  ) async {
    const channel = MethodChannel('fqapp/system_tts');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'engines') {
        return {
          'engines': [
            {'package': 'com.example.tts', 'label': '示例引擎'},
          ],
          'defaultEngine': 'com.example.tts',
        };
      }
      return null;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );

    final store = await pumpStyled(tester, const SystemTtsSettingsPage());

    expect(find.byType(SettingsScaffold), findsOneWidget);
    expect(find.byType(WenkuPage), findsNothing);
    expect(find.byType(SettingsGroupCard), findsOneWidget);
    expect(find.byType(DropdownButton<String>), findsOneWidget);
    expect(find.byType(Slider), findsNWidgets(2));
    expect(find.byType(GlassSettingMenu<String>), findsNothing);
    expect(find.byType(AppGlassSlider), findsNothing);
    expect(find.text('示例引擎', skipOffstage: false), findsWidgets);
    expect(
      find.widgetWithText(OutlinedButton, 'Mở cài đặt giọng nói hệ thống'),
      findsOneWidget,
    );

    store.value = AppThemeStyle.archive;
    await tester.pumpAndSettle();
    expect(find.byType(WenkuPage), findsOneWidget);
    expect(find.byType(GlassSettingMenu<String>), findsOneWidget);
    expect(find.byType(AppGlassSlider), findsNWidgets(2));
    expect(find.byType(DropdownButton<String>), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('classic about keeps SettingsRows, the licence route and 赞赏', (
    tester,
  ) async {
    final store = await pumpStyled(
      tester,
      const AboutPage(),
      size: const Size(800, 1800),
    );

    expect(find.byType(SettingsScaffold), findsOneWidget);
    expect(find.byType(WenkuPage), findsNothing);
    expect(find.byType(SettingsGroupCard), findsOneWidget);
    expect(find.byType(ContentPanel), findsNothing);
    for (final title in [
      'Phiên bản hiện tại',
      'Kiểm tra cập nhật',
      'Giấy phép mã nguồn mở',
      'Mã nguồn',
      'Phản hồi vấn đề',
    ]) {
      expect(find.text(title), findsOneWidget);
    }
    expect(find.text(AppBuildInfo.label), findsOneWidget);
    // The fqapp-only sponsor card and 赞赏 stay on the classic page.
    expect(find.text('Ủng hộ tác giả'), findsOneWidget);
    expect(find.text('Đến Afdian'), findsOneWidget);
    expect(find.text('Ủng hộ qua WeChat'), findsOneWidget);

    await tester.tap(find.text('Giấy phép mã nguồn mở'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(LicensePage), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Ủng hộ qua WeChat'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
    expect(find.text('Quét WeChat để ủng hộ tác giả'), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();

    store.value = AppThemeStyle.archive;
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScaffold), findsOneWidget);
    expect(find.byType(WenkuPage), findsNothing);
    expect(find.byType(ContentPanel), findsNothing);
    expect(find.byType(SettingsGroupCard), findsNothing);
    expect(find.byType(SettingsRow), findsNWidgets(5));
    expect(find.text(AppBuildInfo.label), findsOneWidget);
    expect(find.text('Giấy phép mã nguồn mở'), findsOneWidget);
    expect(find.text('Ủng hộ qua WeChat'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('classic statistics uses the 我的 vocabulary', (tester) async {
    final store = await pumpStyled(
      tester,
      const ReadingStatisticsPage(),
      size: const Size(400, 1200),
    );

    expect(find.byType(SettingsScaffold), findsOneWidget);
    expect(find.byType(WenkuPage), findsNothing);
    expect(find.byType(ClassicMineSummary), findsOneWidget);
    expect(find.byType(ClassicMineHeatmap), findsOneWidget);
    expect(find.byType(ClassicMineTopBooks), findsOneWidget);
    expect(find.byType(MineSummary), findsNothing);
    // The current statistics are still a single scroll: overview, rhythm,
    // calendar, most-read.
    expect(find.textContaining('当前文库'), findsOneWidget);
    expect(find.text('Nhịp đọc'), findsOneWidget);

    store.value = AppThemeStyle.archive;
    await tester.pumpAndSettle();
    expect(find.byType(WenkuPage), findsOneWidget);
    expect(find.byType(ClassicMineSummary), findsNothing);
    expect(find.byType(ArchiveSection), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('classic 番茄 import keeps its source rows and no archive panel', (
    tester,
  ) async {
    const files = MethodChannel('fqapp/library_backup');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      files,
      (call) async => null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        files,
        null,
      ),
    );

    final store = await pumpStyled(tester, const FanqieHistoryImportPage());

    expect(find.byType(AppBar), findsOneWidget);
    expect(find.byType(WenkuPage), findsNothing);
    expect(find.text('Nhập kệ sách Fanqie'), findsOneWidget);
    expect(find.text('Đọc từ tài khoản Fanqie'), findsOneWidget);
    expect(find.text('Nhập từ tệp lịch sử'), findsOneWidget);
    expect(find.byType(SettingsGroupCard), findsOneWidget);
    expect(find.byType(SettingsRow), findsNWidgets(2));
    expect(find.byType(GlassTextButton), findsNothing);
    expect(find.byTooltip('Quản lý đăng nhập'), findsOneWidget);

    store.value = AppThemeStyle.archive;
    await tester.pumpAndSettle();
    expect(find.byType(WenkuPage), findsOneWidget);
    expect(find.byType(GlassTextButton), findsWidgets);
    expect(find.byType(SettingsRow), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('classic backup keeps the fixed restore bar and group counts', (
    tester,
  ) async {
    const channel = MethodChannel('fqapp/library_backup');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'openBackup') return _groupedBackupBytes();
      if (call.method == 'saveBackup') return true;
      return null;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );

    final store = await pumpStyled(tester, const LibraryBackupPage());

    expect(find.byType(AppBar), findsOneWidget);
    expect(find.byType(WenkuPage), findsNothing);
    for (final title in [
      'Xuất bản sao lưu',
      'Xuất tài nguyên AI theo sách',
      'Khôi phục từ tệp sao lưu',
      'Nhập kệ sách Fanqie',
    ]) {
      expect(find.text(title), findsOneWidget);
    }
    expect(find.byType(SettingsGroupCard), findsWidgets);
    expect(find.byType(FeatureEntry), findsNothing);
    expect(find.byType(ArchiveSection), findsNothing);

    // Picking a backup runs real decode work; pump it outside fake async.
    await tester.runAsync(() async {
      await tester.tap(find.text('Khôi phục từ tệp sao lưu'));
    });
    for (var i = 0; i < 200; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      if (find.text('Nhóm').evaluate().isNotEmpty) break;
    }
    await tester.pumpAndSettle();

    // Group compatibility copy and counts survive under the classic chips.
    expect(find.text('Khôi phục xem trước'), findsOneWidget);
    expect(find.text('Nhóm'), findsOneWidget);
    expect(find.text('Thuộc về'), findsOneWidget);
    expect(find.textContaining('只补充缺失的收藏、进度与分组'), findsOneWidget);
    // The pre-#291 page keeps its confirmation in the fixed bottom bar.
    expect(
      find.widgetWithText(FilledButton, 'Xác nhận khôi phục về thiết bị này'),
      findsOneWidget,
    );

    store.value = AppThemeStyle.archive;
    await tester.pumpAndSettle();
    expect(find.byType(WenkuPage), findsOneWidget);
    expect(find.byType(ArchiveSection), findsNWidgets(3));
    expect(find.byType(FeatureEntry), findsNWidgets(2));
    expect(find.text('Xác nhận khôi phục về thiết bị này'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('classic Windows two-pane settings nests secondary pages', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      final store = await pumpStyled(
        tester,
        const SettingsPage(),
        size: const Size(1280, 800),
      );

      final categoriesScrollable = find.descendant(
        of: find.byKey(const ValueKey('categories')),
        matching: find.byType(Scrollable),
      );
      // The network category is the pane root; its API page is a secondary
      // route with its own classic AppBar and a working back affordance.
      await tester.scrollUntilVisible(
        find.widgetWithText(SettingsCategoryRow, 'Cài đặt mạng').hitTestable(),
        100,
        scrollable: categoriesScrollable,
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(SettingsCategoryRow, 'Cài đặt mạng'),
      );
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(SettingsRow, 'Dịch vụ giao diện'),
        findsOneWidget,
      );
      expect(find.byTooltip('Quay lại'), findsNothing);
      await tester.tap(find.widgetWithText(SettingsRow, 'Dịch vụ giao diện'));
      await tester.pumpAndSettle();
      expect(find.text('API cục bộ'), findsOneWidget);
      expect(find.byType(SettingsScaffold), findsOneWidget);
      expect(find.byTooltip('Quay lại'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.widgetWithText(SettingsCategoryRow, 'Giới thiệu').hitTestable(),
        100,
        scrollable: categoriesScrollable,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(SettingsCategoryRow, 'Giới thiệu'));
      await tester.pumpAndSettle();
      expect(find.text('Thập Cẩm Phô'), findsOneWidget);
      expect(find.byType(SettingsScaffold), findsOneWidget);
      expect(find.byTooltip('Quay lại'), findsNothing);

      await tester.scrollUntilVisible(
        find
            .widgetWithText(SettingsCategoryRow, 'Quản lý dữ liệu')
            .hitTestable(),
        -150,
        scrollable: categoriesScrollable,
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(SettingsCategoryRow, 'Quản lý dữ liệu'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Sao lưu và nhập'), findsOneWidget);
      expect(find.byType(AppBar), findsOneWidget);

      // A secondary page pushed inside the pane keeps a working back button
      // and still gets back to the category list.
      await tester.tap(find.widgetWithText(SettingsRow, 'Sao lưu và nhập'));
      await tester.pumpAndSettle();
      expect(find.text('Kệ sách đi cùng bạn'), findsOneWidget);
      expect(find.byType(AppBar), findsOneWidget);
      expect(find.byTooltip('Quay lại'), findsOneWidget);
      await tester.tap(find.byTooltip('Quay lại'));
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(SettingsRow, 'Sao lưu và nhập'),
        findsOneWidget,
      );
      expect(find.text('Kệ sách đi cùng bạn'), findsNothing);

      // Switching presentation keeps the nested pane and its route. The
      // archive shell derives `canPop` the same way, so the single embedded
      // route still has no back affordance.
      store.value = AppThemeStyle.archive;
      await tester.pumpAndSettle();
      expect(find.text('Sao lưu và nhập'), findsOneWidget);
      // The category pane switches to its archive feature shell while the
      // flat sidebar and the embedded root route stay in place.
      expect(find.byType(WenkuPage), findsWidgets);
      expect(find.byType(SettingsScaffold), findsNothing);
      expect(find.byTooltip('Quay lại'), findsNothing);
      expect(tester.takeException(), isNull);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

/// 2 个分组、3 条归属、1 条收藏、1 条进度，用于验证经典统计块里的分组计数。
Uint8List _groupedBackupBytes() {
  final backup = LibraryBackup.capture(
    shelf: [
      ShelfRecord(
        item: MediaItem(
          id: '1',
          title: '作品',
          cover: '',
          author: '',
          badge: '',
          ep: '',
          kind: 'book',
        ),
        addedAt: DateTime(2020),
      ),
    ],
    history: [
      {'id': '1', 'kind': 'book'},
    ],
    watched: {},
    groups: {
      'version': 1,
      'groups': {
        'g1-a': {'name': '想读', 'at': 1, 'deleted': false},
        'g2-b': {'name': '在读', 'at': 2, 'deleted': false},
      },
      'assignments': {
        'book:1': {'group': 'g1-a', 'at': 1},
        'book:2': {'group': 'g1-a', 'at': 2},
        'book:3': {'group': 'g2-b', 'at': 3},
      },
    },
  );
  return backup.encode();
}
