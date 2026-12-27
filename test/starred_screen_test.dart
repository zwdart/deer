import 'dart:io';

import 'package:deer/core/paths.dart';
import 'package:deer/core/rss_models.dart';
import 'package:deer/state/home_view_model.dart';
import 'package:deer/state/rss_controller.dart';
import 'package:deer/ui/screens/starred_screen.dart';
import 'package:deer/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class _FakeRssController extends RssController {
  List<RssArticle> items;

  _FakeRssController(super.paths, this.items);

  @override
  Future<List<RssArticle>> loadStarredArticles({int limit = 200}) async =>
      List.unmodifiable(items);

  @override
  Future<void> toggleStar(RssArticle article) async {
    items = [
      for (final a in items)
        if (a.id != article.id) a.copyWith(isStarred: false),
    ];
    starredTotal = items.length;
    notifyListeners();
  }

  @override
  Future<void> setRead(RssArticle article, {required bool read}) async {
    items = [
      for (final a in items)
        if (a.id == article.id) a.copyWith(isRead: read) else a,
    ];
    notifyListeners();
  }
}

AppPaths _testPaths() {
  final dir = Directory.systemTemp.createTempSync('deer_starred_ui_');
  addTearDown(() => dir.deleteSync(recursive: true));
  return AppPaths()..dataDir = dir.path;
}

void main() {
  testWidgets('收藏页展示星标文章，取消收藏后从列表移除', (tester) async {
    final article = RssArticle(
      id: 1,
      feedId: 10,
      title: '值得稍后再读的文章',
      isStarred: true,
    );
    final rss = _FakeRssController(_testPaths(), [article]);
    final home = HomeViewModel();
    addTearDown(rss.dispose);
    addTearDown(home.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<RssController>.value(value: rss),
          ChangeNotifierProvider<HomeViewModel>.value(value: home),
        ],
        child: MaterialApp(
          theme: buildAppTheme(
            brightness: Brightness.light,
            platform: TargetPlatform.linux,
          ),
          home: const StarredScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('收藏'), findsOneWidget);
    expect(find.text('值得稍后再读的文章'), findsOneWidget);

    await tester.longPress(find.text('值得稍后再读的文章'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消收藏'));
    await tester.pumpAndSettle();

    expect(find.text('值得稍后再读的文章'), findsNothing);
    expect(find.text('还没有收藏'), findsOneWidget);
  });

  testWidgets('来源筛选只列出有收藏文章的源，并可按源过滤', (tester) async {
    final rss = _FakeRssController(_testPaths(), [
      RssArticle(id: 1, feedId: 10, title: '少数派文章', isStarred: true),
      RssArticle(id: 2, feedId: 20, title: '阮一峰文章', isStarred: true),
    ]);
    rss.feeds = [
      FeedSource(id: 10, title: '少数派', url: 'https://sspai.com/feed'),
      FeedSource(id: 20, title: '阮一峰', url: 'https://ruanyifeng.com/feed'),
      FeedSource(id: 30, title: '空来源', url: 'https://empty.example/feed'),
    ];
    final home = HomeViewModel();
    addTearDown(rss.dispose);
    addTearDown(home.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<RssController>.value(value: rss),
          ChangeNotifierProvider<HomeViewModel>.value(value: home),
        ],
        child: MaterialApp(
          theme: buildAppTheme(
            brightness: Brightness.light,
            platform: TargetPlatform.linux,
          ),
          home: const StarredScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('starred-filter')));
    await tester.pumpAndSettle();

    expect(find.text('全部 · 2'), findsOneWidget);
    expect(find.text('少数派 · 1'), findsOneWidget);
    expect(find.text('阮一峰 · 1'), findsOneWidget);
    expect(find.text('空来源 · 0'), findsNothing);

    await tester.tap(find.text('阮一峰 · 1'));
    await tester.pumpAndSettle();

    expect(find.text('阮一峰文章'), findsOneWidget);
    expect(find.text('少数派文章'), findsNothing);
  });

  testWidgets('桌面端右上角保留刷新按钮，不显示关于入口', (tester) async {
    final rss = _FakeRssController(_testPaths(), [
      RssArticle(id: 1, feedId: 10, title: '文章', isStarred: true),
    ]);
    final home = HomeViewModel();
    addTearDown(rss.dispose);
    addTearDown(home.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<RssController>.value(value: rss),
          ChangeNotifierProvider<HomeViewModel>.value(value: home),
        ],
        child: MaterialApp(
          theme: buildAppTheme(
            brightness: Brightness.light,
            platform: TargetPlatform.linux,
          ),
          home: const StarredScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byTooltip('立即同步'), findsOneWidget);
    expect(find.byTooltip('关于 deer'), findsNothing);
  });
}
