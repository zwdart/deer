import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:deer/core/rss_models.dart';
import 'package:deer/rss/pubrss_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('分页目录字段解析', () {
    test('feed_url 作为 RSS 地址（分页接口）', () {
      final feed = RecommendedFeed.fromJson({
        'rssid': 'aB3kM9qRsTuv',
        'title': '虎嗅',
        'feed_url': 'https://rss.huxiu.com/',
        'site_url': 'https://huxiu.com',
        'description': '商业财经资讯',
        'category': '科技',
        'tags': '商业,资讯',
        'language': 'zh',
        'icon_url': '',
        'share_url': 'https://www.dart.xin/pubrss/s/aB3kM9qRsTuv',
      });
      expect(feed.url, 'https://rss.huxiu.com/');
      expect(feed.rssid, 'aB3kM9qRsTuv');
      expect(feed.shareUrl, 'https://www.dart.xin/pubrss/s/aB3kM9qRsTuv');
    });

    test('url 仍兼容随机接口', () {
      final feed = RecommendedFeed.fromJson({
        'title': 'A',
        'url': 'https://a.com/feed',
      });
      expect(feed.url, 'https://a.com/feed');
    });
  });

  group('PubrssClient 分页请求', () {
    const key = 'ak-test';
    const secret = 'sk-test';

    test('路径 /pubrss、q/category 与分页参数、签名为 pubrss 末段', () async {
      Uri? captured;
      Map<String, String>? headers;
      final client = MockClient((request) async {
        captured = request.url;
        headers = request.headers;
        return http.Response(
          jsonEncode({
            'code': 0,
            'data': {
              'items': [
                {
                  'rssid': 'aB3kM9qRsTuv',
                  'title': '虎嗅',
                  'feed_url': 'https://rss.huxiu.com/',
                  'site_url': 'https://huxiu.com',
                  'description': '商业财经资讯',
                  'category': '科技',
                  'tags': '',
                  'language': 'zh',
                  'icon_url': '',
                  'share_url': '',
                },
              ],
              'total': 128,
              'page': 2,
              'size': 60,
              'totalPages': 3,
              'categories': [
                {'name': '科技', 'count': 42},
                {'name': '财经', 'count': 31},
                {'name': '', 'count': 5}, // 空分类被客户端忽略
              ],
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final result = await PubrssClient(
        appKey: key,
        appSecret: secret,
        baseUrl: 'https://example.test/',
        httpClient: client,
      ).fetchSources(search: '虎嗅', category: '科技', page: 2, size: 60);

      expect(captured!.path, '/open/v1/pubrss');
      expect(captured!.queryParameters['q'], '虎嗅');
      expect(captured!.queryParameters['category'], '科技');
      expect(captured!.queryParameters['page'], '2');
      expect(captured!.queryParameters['size'], '60');
      expect(result.items.single.url, 'https://rss.huxiu.com/');
      expect(result.total, 128);
      expect(result.page, 2);
      expect(result.totalPages, 3);
      expect(result.categories.map((f) => f.name), ['科技', '财经']);
      expect(result.categories.first.count, 42);

      // 复算签名：payload = GET + pubrss + key + ts + secret + nonce
      final ts = headers!['X-Timestamp']!;
      final nonce = headers!['X-Nonce']!;
      final payload = 'GETpubrss$key$ts$secret$nonce';
      final expected = Hmac(sha256, utf8.encode(secret))
          .convert(utf8.encode(payload))
          .toString();
      expect(headers!['X-Signature'], expected);
      expect(headers!['X-App-Key'], key);
    });

    test('空关键词不带 q，size 收敛到 1-60', () async {
      Uri? captured;
      final client = MockClient((request) async {
        captured = request.url;
        return http.Response(
          jsonEncode({'code': 0, 'data': {'items': []}}),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final result = await PubrssClient(
        appKey: key,
        appSecret: secret,
        baseUrl: 'https://example.test',
        httpClient: client,
      ).fetchSources(size: 500, category: '   ');
      expect(captured!.queryParameters.containsKey('q'), isFalse);
      expect(captured!.queryParameters.containsKey('category'), isFalse);
      expect(captured!.queryParameters['size'], '60');
      expect(result.items, isEmpty);
      expect(result.categories, isEmpty); // 老服务端/无 categories 时兼容
    });
  });
}
