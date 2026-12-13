import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

import 'package:fqapp/pages/ai_reading/settings/ai_settings_page.dart';
import 'package:fqapp/services/ai_reading/ai_controller.dart';
import 'package:fqapp/services/ai_reading/ai_models.dart';
import 'package:fqapp/services/ai_reading/ai_settings.dart';
import 'package:fqapp/widgets/settings/settings_widgets.dart';

import '../support/secure_key_storage_mock.dart';

/// The consent row is a single withdraw-only entry shown only after consent was
/// granted from the AI master switch dialog. Persisted settings serialise writes,
/// so this file keeps one consent state and walks grant -> withdraw in order.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  final settings = AiSettingsStore.instance;

  setUpAll(() async {
    mockSecureKeyStorage();
    directory = await Directory.systemTemp.createTemp('ai-settings-consent-');
    Hive.init(directory.path);
    await settings.init();
    await settings.saveDevice(const AiDeviceSettings(cloudConsent: true));
    await settings.saveGlobal(const AiGlobalSettings());
    // The page kicks off the controller itself; doing it here keeps the widget
    // test free of real file I/O while it pumps.
    await AiReadingController.instance.init();
  });
  tearDownAll(() async {
    await Hive.close().timeout(const Duration(seconds: 5));
    await directory.delete(recursive: true);
  });

  Future<void> settle(WidgetTester tester) async {
    // Explicit short timeout so a runaway frame loop fails instead of blocking
    // for pumpAndSettle's ten-minute default.
    await tester.pumpAndSettle(
      const Duration(milliseconds: 50),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 5),
    );
  }

  Future<void> pumpPage(WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: AiSettingsPage()));
    await settle(tester);
  }

  Future<void> scrollTo(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(
      finder,
      280,
      scrollable: find.byType(Scrollable).first,
    );
    await settle(tester);
  }

  testWidgets('authorization row is withdraw-only and granting stays in the '
      'master switch dialog', (tester) async {
    await pumpPage(tester);

    // The optional feature copy stays short.
    await scrollTo(tester, find.text('Đến từ bị chặn'));
    expect(find.text('根据上下文补全屏蔽词和谐音替换词'), findsOneWidget);

    await scrollTo(tester, find.text('Ủy quyền tải lên nội dung'));

    // Granted: exactly one row with only a withdraw action.
    expect(find.text('Ủy quyền tải lên nội dung'), findsOneWidget);
    expect(find.text('Hoàn tác'), findsOneWidget);
    expect(find.text('云端正文传输'), findsNothing);
    expect(find.text('已同意'), findsNothing);
    expect(find.text('未同意'), findsNothing);
    expect(find.text('去同意'), findsNothing);

    // The backup row no longer claims a value.
    expect(find.text('Sao lưu dữ liệu AI'), findsOneWidget);
    expect(
      tester
          .widget<SettingsRow>(
            find.ancestor(
              of: find.text('Sao lưu dữ liệu AI'),
              matching: find.byType(SettingsRow),
            ),
          )
          .value,
      isNull,
    );
    expect(find.text('包含'), findsNothing);

    // Withdraw still confirms, then the row disappears with the consent.
    // Invoke the actual asynchronous button callback in the real zone. Pointer
    // dispatch uses the gesture binding's fake zone even inside runAsync, so
    // await the callback itself after confirming rather than guessing I/O time.
    final withdraw =
        tester
                .widget<TextButton>(find.widgetWithText(TextButton, 'Hoàn tác'))
                .onPressed!
            as Future<void> Function();
    late Future<void> withdrawal;
    await tester.runAsync(() async {
      withdrawal = withdraw();
    });
    await settle(tester);
    expect(
      find.text('Thu hồi đồng ý truyền nội dung lên đám mây?'),
      findsOneWidget,
    );
    await tester.tap(find.text('Thu hồi đồng ý'));
    await tester.runAsync(() => withdrawal.timeout(const Duration(seconds: 5)));
    await settle(tester);
    expect(settings.device.cloudConsent, isFalse);
    expect(find.text('Ủy quyền tải lên nội dung'), findsNothing);
    expect(find.text('Hoàn tác'), findsNothing);
    expect(find.text('去同意'), findsNothing);

    // Consent can only be granted again from the master switch dialog.
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 3000));
    await settle(tester);
    // The master switch lives in the summary card, which is first on the page.
    await tester.tap(find.byType(Switch).first);
    await settle(tester);
    expect(find.text('Gửi nội dung chương cho bên thứ ba?'), findsOneWidget);
    await tester.tap(find.text('Tạm thời chưa bật'));
    await settle(tester);
    expect(settings.device.cloudConsent, isFalse);
    expect(settings.global.enabled, isFalse);

    // Remove listeners before closing the real box, then reopen it to verify
    // consent survived on disk rather than just in the settings singleton.
    await tester.pumpWidget(const SizedBox.shrink());
    await settle(tester);
    await tester.runAsync(() async {
      await Hive.box<dynamic>(AiSettingsStore.boxName)
          .close()
          .timeout(const Duration(seconds: 5));
      final reopened = await Hive.openBox<dynamic>(AiSettingsStore.boxName);
      expect((reopened.get('device') as Map)['cloudConsent'], isFalse);
    });
  });

  test(
    'saving after Hive.close keeps memory and persisted settings in sync',
    () async {
      await Hive.close();
      await settings.saveGlobal(const AiGlobalSettings(enabled: true));
      expect(settings.global.enabled, isTrue);
      expect(
        (Hive.box<dynamic>(AiSettingsStore.boxName).get('global')
            as Map)['enabled'],
        isTrue,
      );

      await Hive.close();
      await settings.saveDevice(const AiDeviceSettings(cloudConsent: true));
      expect(settings.device.cloudConsent, isTrue);
      expect(
        (Hive.box<dynamic>(AiSettingsStore.boxName).get('device')
            as Map)['cloudConsent'],
        isTrue,
      );

      await Hive.close();
      await settings.setBookOverride('reopened-book', 'enabled', false);
      expect(settings.bookOverrides('reopened-book')['enabled'], isFalse);
      expect(settings.resolve('reopened-book').enabled, isFalse);
      expect(
        (Hive.box<dynamic>(AiSettingsStore.boxName).get('book:reopened-book')
            as Map)['enabled'],
        isFalse,
      );

      await Hive.close();
      await settings.init();
      expect(settings.global.enabled, isTrue);
      expect(settings.device.cloudConsent, isTrue);
      expect(settings.bookOverrides('reopened-book')['enabled'], isFalse);
      expect(settings.resolve('reopened-book').enabled, isFalse);

      // Deleting after another close must also act on the reopened box rather
      // than the previous, closed handle or a cleared in-memory override map.
      await Hive.close();
      await settings.clearBookOverrides('reopened-book');
      expect(settings.bookOverrides('reopened-book'), isEmpty);
      expect(settings.resolve('reopened-book').enabled, isTrue);
      await Hive.close();
      await settings.init();
      expect(settings.bookOverrides('reopened-book'), isEmpty);
      expect(settings.resolve('reopened-book').enabled, isTrue);
    },
  );
}
