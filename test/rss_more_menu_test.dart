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
}
