import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/models/media_item.dart';
import 'package:fqapp/pages/home_provider.dart';
import 'package:fqapp/widgets/windows_hongguo_home.dart';

class _Wing extends HomeNotifier {
  _Wing(this.kind);
  final String kind;
  @override
  HomeState build() => HomeState(
    items: [
      for (var i = 0; i < 4; i++)
        MediaItem(
          id: '$kind-$i',
          title: '$kind 剧集 $i',
          cover: '',
          author: '',
          badge: '',
          ep: '全80集',
          kind: kind,
        ),
    ],
    pagination: const HomePaginationExhausted(),
  );
  @override
  Future<void> load({bool manualRefresh = false}) async {}
}

void main() {
  for (final size in [
    const Size(1280, 720),
    const Size(900, 600),
    const Size(640, 480),
  ]) {
    testWidgets('orbit retains both wings and all channel actions at $size', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final boundary = GlobalKey();
      final channels = <int>[];
      final opened = <MediaItem>[];
      var browseAll = 0;
      var searches = 0;
      var ranks = 0;
      var categories = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            windowsDramaWing.overrideWith(() => _Wing('video')),
            windowsComicWing.overrideWith(() => _Wing('manju')),
          ],
          child: MaterialApp(
            home: RepaintBoundary(
              key: boundary,
              child: WindowsHongguoHome(
                channels: const ['推荐', '看剧', '漫剧', 'Gần đây', 'Yêu thích'],
                onChannel: channels.add,
                onBrowseAll: () => browseAll++,
                onSearch: () => searches++,
                onRank: () => ranks++,
                onCategory: () => categories++,
                onOpen: opened.add,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('● Mục phim người thật'), findsOneWidget);
      expect(find.text('● Mục truyện tranh động'), findsOneWidget);
      expect(find.text('video 剧集 0'), findsOneWidget);
      expect(find.text('manju 剧集 0'), findsOneWidget);
      await tester.tap(find.text('video 剧集 0'));
      expect(opened.single.kind, 'video');
      await tester.tap(
        find.text('Tìm kiếm phim ngắn, truyện tranh động, diễn viên…'),
      );
      await tester.tap(find.byTooltip('Bảng xếp hạng'));
      await tester.tap(find.byTooltip('分类'));
      expect([searches, ranks, categories], [1, 1, 1]);
      for (final label in ['推荐', '看剧', '漫剧', 'Gần đây', 'Yêu thích']) {
        await tester.tap(find.text(label));
      }
      expect(channels, [0, 1, 2, 3, 4]);
      await tester.ensureVisible(
        find.text('Duyệt tất cả phim ngắn và truyện tranh động'),
      );
      await tester.tap(
        find.text('Duyệt tất cả phim ngắn và truyện tranh động'),
      );
      expect(browseAll, 1);
      expect(tester.takeException(), isNull);
      if (const bool.fromEnvironment('FQAPP_CAPTURE_LAYOUT')) {
        final render =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await render.toImage(pixelRatio: 1);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          final file = File(
            'build/hongguo-reference/orbit-${size.width.toInt()}.png',
          );
          await file.parent.create(recursive: true);
          await file.writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }
    });
  }
}
