import 'dart:io';

import 'package:deer/core/paths.dart';
import 'package:deer/core/rss_models.dart';
import 'package:deer/state/rss_controller.dart';
import 'package:deer/ui/screens/feeds_screen.dart';
import 'package:deer/ui/screens/rss_screen.dart';
import 'package:deer/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

void main() {
  testWidgets('资讯页更多菜单可跳转到我的订阅', (tester) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final dir = Directory.systemTemp.createTempSync('deer_rss_menu_');
    addTearDown(() => dir.deleteSync(recursive: true));

    final rss = RssController(AppPaths()..dataDir = dir.path);
    // 有订阅源时空状态不显示「我的订阅」按钮，菜单项才是唯一入口。
    rss.feeds = [
      FeedSource(id: 1, title: '少数派', url: 'https://sspai.com/feed'),
    ];
    addTearDown(rss.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<RssController>.value(
        value: rss,
        child: MaterialApp(
          theme: buildAppTheme(
            brightness: Brightness.light,
            platform: TargetPlatform.linux,
          ),
          home: const RssScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.more_horiz));
    await tester.pumpAndSettle();
    await tester.tap(find.text('我的订阅'));
    await tester.pumpAndSettle();

    expect(find.byType(FeedsScreen), findsOneWidget);
  });

  testWidgets('资讯页标题即筛选可切换全部与待读', (tester) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final dir = Directory.systemTemp.createTempSync('deer_rss_title_');
    addTearDown(() => dir.deleteSync(recursive: true));

    final rss = RssController(AppPaths()..dataDir = dir.path);
    addTearDown(rss.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<RssController>.value(
        value: rss,
        child: MaterialApp(
          theme: buildAppTheme(
            brightness: Brightness.light,
            platform: TargetPlatform.linux,
          ),
          home: const RssScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('资讯'), findsOneWidget);
    expect(find.text('全部'), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('news-scope-filter')));
    await tester.pumpAndSettle();
    // 弹框只保留一处标题，避免与分组头重复（AppBar 标题 + 弹框标题共 2 处）
    expect(find.text('资讯'), findsNWidgets(2));
    await tester.tap(find.text('待读').last);
    await tester.pumpAndSettle();

    expect(rss.scope, RssScope.unread);
    expect(find.text('待读'), findsWidgets);
  });

  testWidgets('标题筛选弹框末尾独立分组可进入我的订阅', (tester) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final dir = Directory.systemTemp.createTempSync('deer_rss_title_feeds_');
    addTearDown(() => dir.deleteSync(recursive: true));

    final rss = RssController(AppPaths()..dataDir = dir.path);
    rss.feeds = [
      FeedSource(id: 1, title: '少数派', url: 'https://sspai.com/feed'),
    ];
    addTearDown(rss.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<RssController>.value(
        value: rss,
        child: MaterialApp(
          theme: buildAppTheme(
            brightness: Brightness.light,
            platform: TargetPlatform.linux,
          ),
          home: const RssScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('news-scope-filter')));
    await tester.pumpAndSettle();
    expect(find.text('订阅管理'), findsOneWidget);
    expect(find.text('我的订阅'), findsOneWidget);

    await tester.tap(find.text('我的订阅'));
    await tester.pumpAndSettle();

    expect(find.byType(FeedsScreen), findsOneWidget);
    // 跳转到订阅页后原筛选范围不变。
    expect(rss.scope, RssScope.all);
  });

  testWidgets('单源刷新遇到暂停源提示已暂停', (tester) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final dir = Directory.systemTemp.createTempSync('deer_rss_refresh_paused_');
    addTearDown(() => dir.deleteSync(recursive: true));

    final rss = _RefreshRssController(
      AppPaths()..dataDir = dir.path,
      RssRefreshOutcome.paused,
    );
    rss.feeds = [
      FeedSource(
        id: 1,
        title: '少数派',
        url: 'https://sspai.com/feed',
        syncEnabled: false,
      ),
    ];
    rss.scope = RssScope.feed;
    rss.scopeFeedId = 1;
    rss.articles = [
      RssArticle(id: 1, feedId: 1, title: '一篇文章'),
    ];
    addTearDown(rss.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<RssController>.value(
        value: rss,
        child: MaterialApp(
          theme: buildAppTheme(
            brightness: Brightness.light,
            platform: TargetPlatform.linux,
          ),
          home: const RssScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.refresh));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(rss.refreshCalls, 1);
    expect(find.text('当前订阅源已暂停同步，可在订阅源设置中恢复'), findsOneWidget);
    // 等轻提示自动消失，避免测试结束时有挂起的计时器。
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('资讯页主动刷新后列表回到顶部', (tester) async {
    tester.view.physicalSize = const Size(420, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final dir = Directory.systemTemp.createTempSync('deer_rss_refresh_top_');
    addTearDown(() => dir.deleteSync(recursive: true));

    final rss = _RefreshRssController(
      AppPaths()..dataDir = dir.path,
      RssRefreshOutcome.refreshed,
    );
    rss.feeds = [
      FeedSource(id: 1, title: '少数派', url: 'https://sspai.com/feed'),
    ];
    rss.articles = [
      for (var i = 0; i < 20; i++)
        RssArticle(
          id: i + 1,
          feedId: 1,
          guid: 'g$i',
          title: '文章 ${i + 1}',
          link: 'https://sspai.com/$i',
        ),
    ];
    rss.hasMore = false;
    addTearDown(rss.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<RssController>.value(
        value: rss,
        child: MaterialApp(
          theme: buildAppTheme(
            brightness: Brightness.light,
            platform: TargetPlatform.linux,
          ),
          home: const RssScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final scrollView = tester.widget<CustomScrollView>(
      find.byType(CustomScrollView),
    );
    final controller = scrollView.controller!;
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -700));
    await tester.pumpAndSettle();
    expect(controller.offset, greaterThan(0));

    await tester.tap(find.byIcon(Icons.refresh));
    await tester.pumpAndSettle();

    expect(rss.refreshCalls, 1);
    expect(controller.offset, 0);
  });
}

/// 可控返回值的刷新替身，不真正访问网络。
class _RefreshRssController extends RssController {
  _RefreshRssController(super.paths, this.outcome);

  final RssRefreshOutcome outcome;
  int refreshCalls = 0;

  @override
  Future<RssRefreshOutcome> refreshCurrentScope() async {
    refreshCalls++;
    return outcome;
  }
}
