import 'dart:io';

import 'package:deer/core/paths.dart';
import 'package:deer/core/rss_models.dart';
import 'package:deer/state/rss_controller.dart';
import 'package:deer/ui/screens/feeds_screen.dart';
import 'package:deer/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

void main() {
  testWidgets('订阅源页备份菜单按格式分组且导入导出成对', (tester) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final dir = Directory.systemTemp.createTempSync('deer_feed_library_');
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
          home: const FeedsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('更多'));
    await tester.pumpAndSettle();

    expect(find.text('备份与导入导出'), findsOneWidget);
    for (final section in [
      '同步包 · 换设备完整迁移（含进度、记事本）',
      'OPML · 通用订阅清单（不含进度）',
      'CSV · 表格订阅清单（不含进度）',
    ]) {
      expect(find.text(section), findsOneWidget);
    }
    for (final label in [
      '导出同步包', '导入同步包',
      '导出 OPML', '导入 OPML',
      '导出 CSV', '导入 CSV',
    ]) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.text('立即备份订阅'), findsNothing);
  });
}
