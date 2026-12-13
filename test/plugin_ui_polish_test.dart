import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:fqapp/pages/plugin_novel_pages.dart';
import 'package:fqapp/pages/plugin_source_pages.dart';
import 'package:fqapp/services/plugin_manager.dart';
import 'package:fqapp/services/plugin_media_router.dart';
import 'package:fqapp/widgets/home/home_media_card.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const officialPlugin = InstalledPlugin(
    id: 'org.fqapp.novel_official',
    name: '官方全媒体书源',
    version: '1.2.2',
    author: 'fqapp',
    description: '全媒体书源',
    zipPath: '/tmp/novel.zip',
    capabilities: [
      'home',
      'search',
      'categories',
      'rankings',
      'detail',
      'chapters',
      'content',
      'bookReviews',
      'audio',
      'drama',
      'motion_comic',
      'comic',
    ],
    httpHosts: [],
    signedRequestHosts: ['api5-normal-sinfonlineb.fqnovel.com'],
    trustLevel: 'official',
    enabled: true,
    publisher: 'official:org.fqapp',
  );

  test(
    'pluginChannelToKind maps all 5 media channels to native MediaItem kinds',
    () {
      expect(pluginChannelToKind('novel'), 'book');
      expect(pluginChannelToKind('audio'), 'audio');
      expect(pluginChannelToKind('drama'), 'video');
      expect(pluginChannelToKind('motion_comic'), 'manju');
      expect(pluginChannelToKind('comic'), 'manga');
    },
  );

  testWidgets(
    'PluginSourceHomeBody renders built-in HomeMediaCard grid and degrades gracefully on sparse third-party fields',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PluginSourceHomeBody(
              plugin: officialPlugin,
              loader: (_, _) async => const [
                PluginDiscoverItem(
                  bookId: 'b1',
                  title: '完整元数据作品',
                  author: '作者甲',
                  category: '玄幻',
                  intro: '精彩简介',
                  latestChapter: '第100章',
                  status: 'ongoing',
                  tags: ['爽文', '热血'],
                  coverUrl: '',
                  hot: '9.4分',
                  wordCount: 1500000,
                ),
                // Sparse third-party item with almost all optional fields missing.
                PluginDiscoverItem(
                  bookId: 'b2',
                  title: '',
                  author: '',
                  category: '',
                  intro: '',
                  latestChapter: '',
                  status: '',
                  tags: [],
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(HomeMediaCard), findsNWidgets(2));
      expect(find.byType(StoryCover), findsNWidgets(2));
      expect(find.text('完整元数据作品'), findsOneWidget);
      expect(find.text('Tác phẩm chưa đặt tên'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'PluginSourceRankPage renders StoryCover rank cards with score, tags, and sparse fallback',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: PluginSourceRankPage(
            plugin: officialPlugin,
            loader: (_) async => const [
              PluginRankItem(
                rank: 1,
                bookId: 'r1',
                title: '榜首作品',
                author: '大神',
                score: '9800万热度',
                category: 'Đô thị',
                intro: '简介内容',
                tags: ['Đô thị', 'Nghịch tập'],
              ),
              PluginRankItem(
                rank: 2,
                bookId: 'r2',
                title: '极简第三方榜单项',
                author: '',
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(StoryCover), findsNWidgets(2));
      expect(find.text('榜首作品'), findsOneWidget);
      expect(find.textContaining('9800万热度'), findsOneWidget);
      expect(find.text('Nghịch tập'), findsOneWidget);
      expect(find.text('极简第三方榜单项'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'PluginNovelDetailPage renders native-parity hero cover, pills, tags, and chapters',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: PluginNovelDetailPage(
            plugin: officialPlugin,
            bookId: 'b1',
            initialTitle: '大奉打更人',
            detailLoader: (_, _) async => const PluginBookDetail(
              bookId: 'b1',
              title: '大奉打更人',
              author: '卖报小郎君',
              intro: '这个世界，有儒；有道；有佛。',
              category: '仙侠',
              status: 'completed',
              wordCount: 3800000,
              chapterCount: 2,
              latestChapter: '第二章',
              score: '9.6分',
              tags: ['仙侠', '探案'],
            ),
            chaptersLoader: (_, _) async => const [
              PluginChapterItem(
                chapterId: 'c1',
                title: '第一章 牢狱之灾',
                index: 0,
                volume: '',
              ),
              PluginChapterItem(
                chapterId: 'c2',
                title: '第二章 税银案',
                index: 1,
                volume: '',
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(StoryCover), findsOneWidget);
      expect(find.text('卖报小郎君'), findsOneWidget);
      expect(find.text('已完结'), findsOneWidget);
      expect(find.text('380.0万字'), findsOneWidget);
      expect(find.text('9.6分'), findsOneWidget);
      expect(find.text('#探案'), findsOneWidget);
      expect(find.text('开始阅读'), findsOneWidget);
      expect(find.text('目录（共 2 章）'), findsOneWidget);
      expect(find.text('第一章 牢狱之灾'), findsOneWidget);
    },
  );
}
