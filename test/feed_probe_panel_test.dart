import 'package:deer/core/rss_models.dart';
import 'package:deer/rss/rss_parser.dart';
import 'package:deer/rss/rss_probe.dart';
import 'package:deer/ui/widgets/feed_probe_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _pumpPanel(
  WidgetTester tester,
  FeedProbeResult result, {
  bool checking = false,
}) {
  return tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: FeedProbePanel(
          checking: checking,
          result: result,
          onRetry: () {},
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('成功时展示文章数与标题', (tester) async {
    final result = FeedProbeResult.success(
      ParsedFeed(
        title: '测试源',
        articles: [
          RssArticle(feedId: 1, title: '文章一', link: 'https://e.com/1'),
          RssArticle(feedId: 1, title: '文章二', link: 'https://e.com/2'),
        ],
      ),
    );
    await _pumpPanel(tester, result);
    expect(find.text('连接正常，共 2 篇文章'), findsOneWidget);
    expect(find.text('文章一'), findsOneWidget);
    expect(find.text('文章二'), findsOneWidget);
  });

  testWidgets('无文章时给出明确文案', (tester) async {
    await _pumpPanel(
      tester,
      FeedProbeResult.success(const ParsedFeed(title: '空源')),
    );
    expect(find.text('连接正常，但解析到 0 篇文章'), findsOneWidget);
  });

  testWidgets('失败时展示原因与重试入口', (tester) async {
    await _pumpPanel(tester, FeedProbeResult.failure('HTTP 404'));
    expect(find.text('检测失败：HTTP 404'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
  });
}
