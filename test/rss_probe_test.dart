import 'package:deer/rss/rss_fetcher.dart';
import 'package:deer/rss/rss_probe.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const feedXml = '''
<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0"><channel>
  <title>测试源</title><link>https://example.com</link>
  <item><title>文章一</title><link>https://example.com/1</link><description>摘要</description></item>
  <item><title>文章二</title><link>https://example.com/2</link></item>
</channel></rss>''';

  test('成功时返回解析结果与文章列表', () async {
    final result = await FeedProber.probe(
      'https://example.com/feed.xml',
      fetch: (_) async => FeedResponse.of(feedXml),
    );
    expect(result.ok, isTrue);
    expect(result.error, isNull);
    expect(result.articleCount, 2);
    expect(result.preview.map((a) => a.title), ['文章一', '文章二']);
  });

  test('抓取失败时返回服务端错误原因', () async {
    final result = await FeedProber.probe(
      'https://example.com/feed.xml',
      fetch: (_) async => FeedResponse.failed('HTTP 404'),
    );
    expect(result.ok, isFalse);
    expect(result.error, 'HTTP 404');
    expect(result.articleCount, 0);
  });

  test('空响应体与解析失败都给出原因', () async {
    final empty = await FeedProber.probe(
      'https://example.com/feed.xml',
      fetch: (_) async => FeedResponse.of(''),
    );
    expect(empty.ok, isFalse);
    expect(empty.error, isNotEmpty);

    final bad = await FeedProber.probe(
      'https://example.com/feed.xml',
      fetch: (_) async => FeedResponse.of('<html>not a feed</html>'),
    );
    expect(bad.ok, isFalse);
    expect(bad.error, isNotEmpty);
  });

  test('空地址直接失败，不发起请求', () async {
    var called = false;
    final result = await FeedProber.probe(
      '  ',
      fetch: (_) async {
        called = true;
        return FeedResponse.of(feedXml);
      },
    );
    expect(called, isFalse);
    expect(result.ok, isFalse);
  });

  test('预览最多列五条，不影响总数', () async {
    final many = StringBuffer('<rss version="2.0"><channel><title>多</title>');
    for (var i = 1; i <= 8; i++) {
      many.write('<item><title>文章$i</title><link>https://e.com/$i</link></item>');
    }
    many.write('</channel></rss>');
    final result = await FeedProber.probe(
      'https://example.com/feed.xml',
      fetch: (_) async => FeedResponse.of(many.toString()),
    );
    expect(result.ok, isTrue);
    expect(result.articleCount, 8);
    expect(result.preview.length, 5);
  });
}
