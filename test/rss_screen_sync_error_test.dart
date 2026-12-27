import 'dart:io';

import 'package:deer/core/paths.dart';
import 'package:deer/core/rss_models.dart';
import 'package:deer/state/rss_controller.dart';
import 'package:deer/ui/screens/rss_screen.dart';
import 'package:deer/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

/// 刷新后写入失败提示，模拟真实的 refreshCurrentScope 失败分支。
class _FailingRefreshRssController extends RssController {
  _FailingRefreshRssController(super.paths);

  @override
  Future<RssRefreshOutcome> refreshCurrentScope() async {
    error = '同步失败：Connection refused';
    await reload();
    return RssRefreshOutcome.refreshed;
  }
}

void main() {
  testWidgets('单源同步失败提示后仍可返回全部列表', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final dir = Directory.systemTemp.createTempSync('deer_rss_error_back_');
    addTearDown(() => dir.deleteSync(recursive: true));

    final rss = _FailingRefreshRssController(AppPaths()..dataDir = dir.path);
    rss.feeds = [
      FeedSource(id: 1, title: '少数派', url: 'https://sspai.com/feed'),
    ];
    rss.scope = RssScope.feed;
    rss.scopeFeedId = 1;
    rss.articles = [];
    addTearDown(rss.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<RssController>.value(
        value: rss,
        child: MaterialApp(
          theme: buildAppTheme(
            brightness: Brightness.light,
            platform: TargetPlatform.linux,
          ),
          home: Scaffold(
            body: IndexedStack(index: 0, children: const [RssScreen()]),
            bottomNavigationBar: NavigationBar(
              selectedIndex: 0,
              onDestinationSelected: (_) {},
              destinations: const [
                NavigationDestination(icon: Icon(Icons.newspaper), label: '资讯'),
                NavigationDestination(icon: Icon(Icons.explore), label: '发现'),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.arrow_back), findsOneWidget);
    expect(find.text('立即同步'), findsOneWidget);

    await tester.tap(find.text('立即同步'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.textContaining('同步失败'), findsOneWidget);
    expect(rss.scope, RssScope.feed);
    expect(rss.error, isNull);

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(rss.scope, RssScope.all);
    expect(find.byIcon(Icons.arrow_back), findsNothing);
    expect(find.byKey(const ValueKey('news-scope-filter')), findsOneWidget);

    // 让轻提示计时器走完，避免测试结束时有挂起动画/计时器。
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });
}
