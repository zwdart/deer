import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:deer/core/image_utils.dart';
import 'package:deer/core/rss_models.dart';
import 'package:deer/core/rss_settings.dart';
import 'package:deer/rss/pubrss_client.dart';
import 'package:deer/rss/rss_fetcher.dart';
import 'package:deer/rss/rss_importer.dart';
import 'package:deer/rss/rss_offline.dart';
import 'package:deer/rss/rss_parser.dart';
import 'package:deer/ui/widgets/rss_html_body.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('RssParser', () {
    test('reads RSS 2.0 namespaced content, creator and media thumbnail', () {
      final feed = RssParser.parse(
        '''
<rss version="2.0" xmlns:content="http://purl.org/rss/1.0/modules/content/"
     xmlns:dc="http://purl.org/dc/elements/1.1/"
     xmlns:media="http://search.yahoo.com/mrss/">
  <channel>
    <title>示例周刊</title>
    <link>https://example.com</link>
    <item>
      <guid isPermaLink="false">tag:example,2025:1</guid>
      <title>  一周要闻  </title>
      <link>/news/1</link>
      <dc:creator>张三</dc:creator>
      <pubDate>Tue, 25 Nov 2025 08:00:00 GMT</pubDate>
      <description>纯文本摘要</description>
      <content:encoded>&lt;p&gt;正文&lt;em&gt;重点&lt;/em&gt;&lt;/p&gt;</content:encoded>
      <media:thumbnail url="https://cdn.example.com/a.jpg"/>
    </item>
  </channel>
</rss>
''',
        feedId: 7,
        baseUrl: 'https://example.com/feed.xml',
      );
      expect(feed, isNotNull);
      expect(feed!.feedType, 'rss2');
      expect(feed.title, '示例周刊');
      expect(feed.siteUrl, 'https://example.com');
      final article = feed.articles.single;
      expect(article.feedId, 7);
      expect(article.title, '一周要闻');
      expect(article.guid, 'tag:example,2025:1');
      expect(article.link, 'https://example.com/news/1');
      expect(article.author, '张三');
      expect(article.imageUrl, 'https://cdn.example.com/a.jpg');
      expect(article.summary, '纯文本摘要');
      expect(article.content, contains('<em>重点</em>'));
      expect(article.publishedAt?.toUtc().day, 25);
    });

    test('falls back to inline images and strips tags for the summary', () {
      final feed = RssParser.parse('''
<rss version="2.0"><channel><title>t</title>
<item><title>a</title><link>https://e.com/a</link>
<description>&lt;p&gt;看这里 &lt;img src="https://e.com/p.png"&gt;&lt;/p&gt;</description>
</item></channel></rss>
''');
      final article = feed!.articles.single;
      expect(article.imageUrl, 'https://e.com/p.png');
      expect(article.summary, '看这里');
      expect(article.summary, isNot(contains('<')));
    });

    test('reads Atom entries with alternate link and author name', () {
      final feed = RssParser.parse('''
<feed xmlns="http://www.w3.org/2005/Atom">
  <title>Notes</title>
  <link rel="self" href="https://blog.example.com/atom"/>
  <link href="https://blog.example.com"/>
  <entry>
    <id>urn:uuid:1</id>
    <title>Hello</title>
    <link rel="alternate" href="../posts/hello"/>
    <updated>2025-11-24T10:00:00Z</updated>
    <author><name>Liu</name></author>
    <summary>Short</summary>
    <content type="html">&lt;p&gt;Body&lt;/p&gt;</content>
  </entry>
</feed>
''', baseUrl: 'https://blog.example.com/feed/atom');
      expect(feed!.feedType, 'atom');
      expect(feed.siteUrl, 'https://blog.example.com');
      final article = feed.articles.single;
      expect(article.link, 'https://blog.example.com/posts/hello');
      expect(article.author, 'Liu');
      expect(article.summary, 'Short');
      expect(article.content, '<p>Body</p>');
      expect(article.publishedAt?.toUtc().hour, 10);
    });

    test('reads JSON Feed 1.1 items', () {
      final feed = RssParser.parse(
        jsonEncode({
          'version': 'https://jsonfeed.org/version/1.1',
          'title': 'Daily',
          'home_page_url': 'https://daily.example',
          'items': [
            {
              'url': 'https://daily.example/1',
              'title': 'One',
              'content_html': '<p>Hi</p>',
              'image': 'https://daily.example/1.png',
              'date_published': '2025-11-23T00:00:00Z',
              'authors': [
                {'name': 'Wang'},
              ],
            },
            {'id': '2', 'content_text': 'Plain only'},
          ],
        }),
      );
      expect(feed!.feedType, 'json');
      expect(feed.articles.length, 2);
      expect(feed.articles.first.title, 'One');
      expect(feed.articles.first.imageUrl, 'https://daily.example/1.png');
      expect(feed.articles.last.summary, 'Plain only');
      expect(feed.articles.last.guid, '2');
    });

    test('keeps RFC 822 numeric timezone offsets', () {
      final feed = RssParser.parse('''
<rss><channel><title>t</title>
<item><title>a</title><link>https://e.com/a</link>
<pubDate>Wed, 02 Dec 2026 10:34:23 +0800</pubDate></item>
<item><title>b</title><link>https://e.com/b</link>
<pubDate>Wed, 02 Dec 2026 10:34:23 -0500</pubDate></item>
</channel></rss>
''');
      expect(
        feed!.articles.first.publishedAt!.toUtc(),
        DateTime.utc(2026, 12, 2, 2, 34, 23),
      );
      expect(
        feed.articles.last.publishedAt!.toUtc(),
        DateTime.utc(2026, 12, 2, 15, 34, 23),
      );
    });

    test('rejects bodies that are not feeds', () {
      expect(RssParser.parse('   '), isNull);
      expect(RssParser.parse('<html><body>nope</body></html>'), isNull);
      expect(RssParser.parse('{"items": "not a list"}')!.articles, isEmpty);
    });

    test('caps articles per feed', () {
      final items = List.generate(
        RssParser.maxArticlesPerFeed + 5,
        (i) => '<item><title>$i</title><link>https://e.com/$i</link></item>',
      ).join();
      final feed = RssParser.parse(
        '<rss><channel><title>t</title>$items</channel></rss>',
      );
      expect(feed!.articles.length, RssParser.maxArticlesPerFeed);
    });

    test('firstImageOf prefers the lazy real image over placeholders', () {
      expect(
        RssParser.firstImageOf(
          '<p><img src="data:image/gif;base64,R0lGOD" '
          'data-src="https://e.com/real.png"></p>',
        ),
        'https://e.com/real.png',
      );
      expect(RssParser.firstImageOf('<p>没有图片</p>'), isNull);
    });
  });

  group('RssFetcher decoding', () {
    test('honours the charset from the content type', () {
      final gbk = Uint8List.fromList([0xC4, 0xE3, 0xBA, 0xC3]);
      expect(RssFetcher.decodeBody(gbk, 'text/xml; charset=gbk'), '你好');
    });

    test('prefers the xml declaration over a latin-1 default', () {
      final bytes = Uint8List.fromList(
        utf8.encode('<?xml version="1.0" encoding="UTF-8"?><rss>中文</rss>'),
      );
      final text = RssFetcher.decodeBody(bytes, null);
      expect(text, contains('中文'));
    });
  });

  group('RssExchange', () {
    test('exports nested folders and reads them back', () {
      final tech = FeedSource(
        id: 1,
        title: 'Tech',
        url: 'https://e.com/tech.xml',
      );
      final news = FeedSource(
        id: 2,
        title: 'News',
        url: 'https://e.com/news.xml',
      );
      final loose = FeedSource(
        id: 3,
        title: 'Loose',
        url: 'https://e.com/loose.xml',
      );
      final folder = RssFolder(id: 10, name: '科技');
      final opml = RssExchange.exportOpml([tech, news, loose], [folder], {
        10: [tech, news],
      });
      expect(opml, contains('<opml version="2.0">'));
      final parsed = RssExchange.parseOpml(opml);
      expect(parsed.sources.length, 3);
      expect(parsed.folders.map((f) => f.name), containsAll(['科技']));
      expect(
        parsed.folders.firstWhere((f) => f.name == '科技').urls,
        containsAll(['https://e.com/tech.xml', 'https://e.com/news.xml']),
      );
    });

    test('csv round trip keeps the folder column', () {
      final source = FeedSource(
        id: 1,
        title: 'A, B',
        url: 'https://e.com/a.xml',
        siteUrl: 'https://e.com',
        feedType: 'atom',
      );
      final csv = RssExchange.exportCsv([source], folderOf: {source.url: '阅读'});
      expect(csv, contains('"A, B"'));
      final back = RssExchange.parseCsv(csv);
      expect(back.single.title, 'A, B');
      expect(back.single.feedType, 'atom');
      expect(back.single.url, 'https://e.com/a.xml');
      final parsed = RssExchange.parseCsvWithFolders(csv);
      expect(parsed.folders.map((f) => f.name), ['阅读']);
      expect(parsed.folders.single.urls, [source.url]);
    });

    test('csv import reads quoted folder names and tolerates legacy rows', () {
      final a = FeedSource(title: 'A', url: 'https://e.com/a.xml');
      final b = FeedSource(title: 'B', url: 'https://e.com/b.xml');
      final csv = RssExchange.exportCsv([a, b], folderOf: {
        a.url: '阅读, 科技',
        b.url: '阅读, 科技',
      });
      final parsed = RssExchange.parseCsvWithFolders(csv);
      expect(parsed.sources.length, 2);
      expect(parsed.folders.map((f) => f.name), ['阅读, 科技']);
      expect(parsed.folders.single.urls, containsAll([a.url, b.url]));

      final legacy = RssExchange.parseCsvWithFolders(
        'title,url,site_url,feed_type,category\nLegacy,https://e.com/legacy.xml',
      );
      expect(legacy.sources.single.url, 'https://e.com/legacy.xml');
      expect(legacy.folders, isEmpty);
    });
  });

  group('矢量图判断', () {
    test('按后缀和徽章站点识别 SVG 地址', () {
      expect(isSvgUrl('https://e.com/logo.svg'), isTrue);
      expect(isSvgUrl('https://e.com/logo.SVG?v=2'), isTrue);
      // 徽章地址没有 .svg 后缀，只能按域名判断。
      expect(
        isSvgUrl(
          'https://img.shields.io/badge/-Go-00ADD8?style=flat&logo=go',
        ),
        isTrue,
      );
      expect(isSvgUrl('https://e.com/photo.jpg'), isFalse);
      expect(isSvgUrl(''), isFalse);
    });

    test('按字节头识别 SVG 内容', () {
      expect(isSvgBytes(Uint8List.fromList('<svg xmlns="...">'.codeUnits)), isTrue);
      expect(
        isSvgBytes(
          Uint8List.fromList('<?xml version="1.0"?><svg></svg>'.codeUnits),
        ),
        isTrue,
      );
      // PNG 文件头不是 SVG。
      expect(isSvgBytes(Uint8List.fromList([0x89, 0x50, 0x4E, 0x47])), isFalse);
      expect(isSvgBytes(Uint8List(0)), isFalse);
    });
  });

  group('splitRssHtml', () {
    test('pulls images into their own block and keeps order', () {
      final blocks = splitRssHtml(
        '<p>前面</p><p>中间 <img src="/img/a.png" alt="a"></p><p>后面</p>',
        baseUrl: 'https://e.com/post/1',
      );
      expect(blocks.length, 3);
      expect((blocks[0] as RssTextBlock).html, contains('前面'));
      expect((blocks[0] as RssTextBlock).html, contains('中间'));
      expect((blocks[1] as RssImageBlock).url, 'https://e.com/img/a.png');
      expect((blocks[2] as RssTextBlock).html, contains('后面'));
    });

    test('drops images without a usable src', () {
      final blocks = splitRssHtml('<p>hi <img src=""></p>');
      expect(blocks.whereType<RssImageBlock>(), isEmpty);
      expect((blocks.single as RssTextBlock).html, contains('hi'));
    });

    test('keeps plain summaries as one text block', () {
      final blocks = splitRssHtml('只有一段摘要');
      expect(blocks.single, isA<RssTextBlock>());
    });

    test('resolves lazy-load attributes', () {
      final blocks = splitRssHtml(
        '<img data-src="https://cdn.e.com/lazy.jpg">',
      );
      expect(
        (blocks.single as RssImageBlock).url,
        'https://cdn.e.com/lazy.jpg',
      );
    });

    test('prefers the real image over a data: placeholder src', () {
      final blocks = splitRssHtml(
        '<img src="data:image/gif;base64,R0lGODlhAQABAAAAACw=" '
        'data-src="https://cdn.e.com/real.jpg">',
      );
      expect(
        (blocks.single as RssImageBlock).url,
        'https://cdn.e.com/real.jpg',
      );
    });

    test('drops empty <p> placeholders but keeps real paragraphs', () {
      final blocks = splitRssHtml(
        '<p>第一段</p><p><br/></p><p>&nbsp;</p><p>第二段<br/>续行</p>',
      );
      expect(blocks.length, 1);
      final html = (blocks.single as RssTextBlock).html;
      expect(RegExp('<p').allMatches(html).length, 2);
      expect(html, contains('第一段'));
      expect(html, contains('第二段'));
      // 正文中间的 <br> 换行仍然保留。
      expect(html, contains('续行'));
    });

    test('filters empty <p> nested in section wrappers', () {
      final blocks = splitRssHtml(
        '<section><p>开头</p><p><br/></p><p> </p><p>结尾</p></section>',
      );
      final html = (blocks.single as RssTextBlock).html;
      expect(RegExp('<p').allMatches(html).length, 2);
    });

    test('keeps image-only paragraphs and hr separators', () {
      final blocks = splitRssHtml('<p><img src="https://e.com/a.jpg"></p><hr>');
      expect(blocks.whereType<RssImageBlock>().length, 1);
      final text = blocks.whereType<RssTextBlock>().single.html;
      expect(text, contains('<hr'));
    });

    test('returns no blocks when the article is all placeholders', () {
      expect(splitRssHtml('<p><br/></p><p> </p>'), isEmpty);
    });

    test('reads lazy image attributes, srcset and picture sources', () {
      final blocks = splitRssHtml(
        '<img src="data:image/gif;base64,R0lGOD" '
        'data-actualsrc="https://e.com/actual.png" alt="示意图">'
        '<img srcset="https://e.com/s1.png 1x, https://e.com/s2.png 2x">'
        '<picture><source srcset="https://e.com/p2.png 2x">'
        '<img src="data:image/gif;base64,R0lGOD"></picture>',
      );
      final images = blocks.whereType<RssImageBlock>().toList();
      expect(images.length, 3);
      // src 只是占位图时，真图要从 data-* 里取；alt 一并带出。
      expect(images[0].url, 'https://e.com/actual.png');
      expect(images[0].alt, '示意图');
      // srcset 取分辨率最高的一项。
      expect(images[1].url, 'https://e.com/s2.png');
      // <picture> 里的 source 比 img 的占位图更可信。
      expect(images[2].url, 'https://e.com/p2.png');
    });

    test('keeps video embeds as open-in-browser cards', () {
      final blocks = splitRssHtml(
        '<p>视频</p>'
        '<iframe src="https://www.youtube.com/embed/abc"></iframe>'
        '<iframe src="https://analytics.example.com/track"></iframe>'
        '<video src="https://cdn.e.com/a.mp4"></video>'
        '<video><source src="https://cdn.e.com/b.mp4"></video>',
      );
      final embeds = blocks.whereType<RssEmbedBlock>().toList();
      expect(embeds.map((e) => e.url).toList(), [
        'https://www.youtube.com/embed/abc',
        // 广告/统计类 iframe 不占正文空间。
        'https://cdn.e.com/a.mp4',
        'https://cdn.e.com/b.mp4',
      ]);
    });

    test('turns Hugo line-number code blocks into plain code', () {
      final blocks = splitRssHtml(
        '<p>前文</p>'
        '<div class="highlight"><div class="chroma">'
        '<table class="lntable"><tr>'
        '<td class="lntd"><pre class="chroma"><code>'
        '<span class="lnt"> 1\n</span><span class="lnt"> 2\n</span>'
        '</code></pre></td>'
        '<td class="lntd"><pre class="chroma">'
        '<code class="language-go" data-lang="go">'
        '<span class="line">package main\n</span>'
        '<span class="line">func main() {}\n</span>'
        '</code></pre></td>'
        '</tr></table></div></div>',
      );
      final code = blocks.whereType<RssCodeBlock>().single;
      expect(code.language, 'go');
      // 行号列不能混进代码，换行与缩进要原样保留。
      expect(code.code, 'package main\nfunc main() {}');
      expect((blocks.first as RssTextBlock).html, contains('前文'));
    });

    test('turns standalone pre into a code block', () {
      final blocks = splitRssHtml(
        '<p>说明</p><pre><code>go build ./...</code></pre>',
      );
      final code = blocks.whereType<RssCodeBlock>().single;
      expect(code.code, 'go build ./...');
      expect(code.language, isEmpty);
    });

    test('leaves text-only .highlight blocks as normal text', () {
      final blocks = splitRssHtml(
        '<div class="highlight"><p>只是高亮底色的普通段落</p></div>',
      );
      expect(blocks.whereType<RssCodeBlock>(), isEmpty);
      expect((blocks.single as RssTextBlock).html, contains('普通段落'));
    });

    test('keeps inline code inside text blocks', () {
      final blocks = splitRssHtml('<p>用 <code>go test</code> 跑测试</p>');
      final html = (blocks.single as RssTextBlock).html;
      expect(html, contains('<code>'));
      expect(html, contains('go test'));
    });

    test('keeps tables as rows and cells', () {
      final blocks = splitRssHtml(
        '<table><thead><tr><th>名字</th><th>说明</th></tr></thead>'
        '<tbody><tr><td><strong>A</strong></td><td>第一</td></tr>'
        '<tr><td>B</td><td>第二</td></tr></tbody></table>',
      );
      final table = blocks.whereType<RssTableBlock>().single;
      expect(table.rows.length, 3);
      expect(table.rows.first.first.header, isTrue);
      expect(table.rows.first.first.html, contains('名字'));
      expect(table.rows[1][1].html, contains('第一'));
      // 列数不齐时补空单元格，渲染时才能按同一套列宽对齐。
      expect(table.rows.every((row) => row.length == 2), isTrue);
    });

    test('does not duplicate rows of a nested table', () {
      final blocks = splitRssHtml(
        '<table><tr><td>外层</td><td>'
        '<table><tr><td>内层甲</td></tr><tr><td>内层乙</td></tr></table>'
        '</td></tr></table>',
      );
      final table = blocks.whereType<RssTableBlock>().single;
      expect(table.rows.length, 1);
      expect(table.rows.first[1].html, contains('内层甲'));
    });
  });

  group('RssArticle', () {
    test('sorts by published time and falls back to created time', () {
      final created = DateTime.utc(2025, 11, 1);
      final noDate = RssArticle(feedId: 1, title: 'a', createdAt: created);
      final dated = RssArticle(
        feedId: 1,
        title: 'b',
        publishedAt: created.add(const Duration(days: 2)),
        createdAt: created,
      );
      expect(noDate.sortAt, created);
      expect(dated.sortAt.isAfter(created), isTrue);
      expect(dated.copyWith(isRead: true).isRead, isTrue);
      expect(dated.copyWith().title, 'b');
    });

    test('folder avatar uses the first visible character', () {
      final feed = FeedSource(id: 1, title: '  阮一峰', url: 'https://e.com');
      expect(feed.avatarText, '阮');
      expect(feed.hostName, 'e.com');
    });
  });

  group('rssImageUrls', () {
    test('collects lazy attributes, resolves relative urls and skips junk', () {
      const html =
          '<p>'
          '<img src="a.png">'
          '<img data-src="/b.jpg">'
          '<img data-original="https://cdn.example.com/c.webp">'
          '<img src="data:image/png;base64,xx">'
          '<img src="javascript:alert(1)">'
          '</p>';
      final urls = rssImageUrls(
        html,
        baseUrl: 'https://example.com/feed/post.html',
      );
      expect(urls, [
        'https://example.com/feed/a.png',
        'https://example.com/b.jpg',
        'https://cdn.example.com/c.webp',
      ]);
    });

    test('dedupes urls and tolerates empty input', () {
      expect(rssImageUrls('   '), isEmpty);
      expect(
        rssImageUrls(
          '<img src="https://a.com/x.png">'
          '<img src="https://a.com/x.png">',
        ),
        ['https://a.com/x.png'],
      );
    });

    test('resolveRssImageUrl only accepts absolute http(s)', () {
      expect(resolveRssImageUrl('relative.png', null), isNull);
      expect(
        resolveRssImageUrl('data:image/png;base64,x', 'https://e.com/'),
        isNull,
      );
      expect(
        resolveRssImageUrl('//cdn.e.com/a.jpg', 'https://e.com'),
        'https://cdn.e.com/a.jpg',
      );
    });
  });

  group('RssOfflineImages', () {
    test('stores by sha256 name and reconcile prunes stale files', () async {
      final dir = await Directory.systemTemp.createTemp('deer_offline_');
      final store = RssOfflineImages.instance;
      await store.init(dir.path);
      const url = 'https://e.com/a.png';
      await store.save(url, [1, 2, 3]);
      expect(store.contains(url), isTrue);
      expect(await store.fileFor(url)!.readAsBytes(), [1, 2, 3]);

      await store.reconcile({'https://e.com/other.png'});
      expect(store.contains(url), isFalse);
      expect(store.fileFor(url), isNull);
      await dir.delete(recursive: true);
    });
  });

  group('RecommendedFeed', () {
    test('parses latest pubrss item fields', () {
      final feed = RecommendedFeed.fromJson({
        'id': 1,
        'title': '少数派',
        'url': 'https://sspai.com/feed',
        'site_url': 'https://sspai.com',
        'description': '高效工作，品质生活。',
        'category': '科技',
        'tags': '效率,数码',
        'language': 'zh-CN',
        'icon_url': 'https://sspai.com/favicon.ico',
        'feed_type': 'auto',
        'fetch_enabled': true,
        'last_status': 'ok',
      });
      expect(feed.name, '少数派');
      expect(feed.url, 'https://sspai.com/feed');
      expect(feed.siteUrl, 'https://sspai.com');
      expect(feed.tags, '效率,数码');
      expect(feed.language, 'zh-CN');
      expect(feed.feedType, 'auto');
    });

    test('tolerates missing optional fields', () {
      final feed = RecommendedFeed.fromJson({
        'title': 'A',
        'url': 'https://a.com/feed',
      });
      expect(feed.language, isEmpty);
      expect(feed.feedType, isEmpty);
    });
  });

  group('RssSettings', () {
    test('round trips offline prefetch preferences', () {
      final settings = RssSettings()..wifiOnlyPrefetch = false;
      final restored = RssSettings.fromJson(settings.toJson(), RssSettings());
      expect(restored.wifiOnlyPrefetch, isFalse);
      expect(RssSettings.fromJson({}, RssSettings()).wifiOnlyPrefetch, isTrue);
    });

    test('round trips pubrss credentials', () {
      final settings = RssSettings()
        ..appKey = 'ak-test'
        ..appSecret = 'sk-test';
      final restored = RssSettings.fromJson(settings.toJson(), RssSettings());
      expect(restored.appKey, 'ak-test');
      expect(restored.appSecret, 'sk-test');
      expect(RssSettings().appKey, RssSettings.defaultAppKey);
      expect(RssSettings().appSecret, RssSettings.defaultAppSecret);
      // 缺省沿用默认值，显式清空则保留空串（推荐页回退本地精选）。
      final fallback = RssSettings.fromJson({}, RssSettings());
      expect(fallback.appKey, RssSettings.defaultAppKey);
      expect(fallback.appSecret, RssSettings.defaultAppSecret);
      final cleared = RssSettings.fromJson({
        'appKey': '',
        'appSecret': '',
      }, RssSettings());
      expect(cleared.appKey, isEmpty);
      expect(cleared.appSecret, isEmpty);
    });

    test('round trips prod/test pubrss profiles and active env', () {
      final settings = RssSettings()
        ..appKey = 'ak-prod'
        ..appSecret = 'sk-prod'
        ..pubrssBaseUrl = 'https://prod.example.com'
        ..testAppKey = 'ak-test'
        ..testAppSecret = 'sk-test'
        ..testBaseUrl = 'https://test.example.com'
        ..pubrssEnv = 'test';
      final restored = RssSettings.fromJson(settings.toJson(), RssSettings());
      expect(restored.appKey, 'ak-prod');
      expect(restored.testAppKey, 'ak-test');
      expect(restored.testBaseUrl, 'https://test.example.com');
      expect(restored.pubrssEnv, 'test');
      expect(restored.activePubrss.baseUrl, 'https://test.example.com');
      expect(restored.activePubrss.appKey, 'ak-test');
      // 旧配置没有新字段时默认正式环境，且非法 env 值回退到 prod。
      expect(RssSettings.fromJson({}, RssSettings()).pubrssEnv, 'prod');
      expect(RssSettings.fromJson({'pubrssEnv': 'unknown'}, RssSettings()).pubrssEnv,
          'prod');
    });
  });

  group('PubrssClient', () {
    test('未配置凭据时在发请求前就抛错', () async {
      // 空白凭据直接报错，不会创建网络请求；测试环境无需可用的网络。
      await expectLater(
        const PubrssClient(
          appKey: '',
          appSecret: '',
          baseUrl: 'https://example.test',
        ).fetchSources(),
        throwsA(isA<PubrssException>()),
      );
      await expectLater(
        const PubrssClient(
          appKey: '  ',
          appSecret: '\t',
          baseUrl: 'https://example.test',
        ).fetchSources(),
        throwsA(isA<PubrssException>()),
      );
    });
  });

  group('RssSettings about links', () {
    test('has defaults and empty stored values fall back', () {
      final s = RssSettings();
      expect(s.websiteUrl, RssSettings.defaultWebsiteUrl);
      expect(s.homepageUrl, RssSettings.defaultHomepageUrl);
      expect(s.sponsorUrl, RssSettings.defaultSponsorUrl);
      expect(s.discoverUrl, RssSettings.defaultDiscoverUrl);

      final loaded = RssSettings.fromJson({
        'websiteUrl': '',
        'homepageUrl': '  https://home.example  ',
      }, RssSettings());
      expect(loaded.websiteUrl, RssSettings.defaultWebsiteUrl);
      expect(loaded.homepageUrl, 'https://home.example');
      expect(loaded.sponsorUrl, RssSettings.defaultSponsorUrl);
      expect(loaded.discoverUrl, RssSettings.defaultDiscoverUrl);
    });

    test('legacy homepage default migrates to shop, custom value kept', () {
      final legacy = RssSettings.fromJson({
        'homepageUrl': RssSettings.legacyHomepageUrl,
      }, RssSettings());
      expect(legacy.homepageUrl, 'https://fone.taobao.com');
      expect(legacy.homepageUrl, RssSettings.defaultHomepageUrl);

      final custom = RssSettings.fromJson({
        'homepageUrl': 'https://shop.example',
      }, RssSettings());
      expect(custom.homepageUrl, 'https://shop.example');
    });

    test('toJson persists all four links', () {
      final s = RssSettings()
        ..websiteUrl = 'https://a.test'
        ..homepageUrl = 'https://b.test'
        ..sponsorUrl = 'https://c.test'
        ..discoverUrl = 'https://d.test';
      final json = s.toJson();
      expect(json['websiteUrl'], 'https://a.test');
      expect(json['homepageUrl'], 'https://b.test');
      expect(json['sponsorUrl'], 'https://c.test');
      expect(json['discoverUrl'], 'https://d.test');
    });
  });

  group('条件请求元数据', () {
    test('FeedResponse 保留服务端 Last-Modified', () {
      final response = FeedResponse.of(
        '<rss/>',
        etag: '"v1"',
        lastModified: 'Tue, 25 Nov 2025 08:00:00 GMT',
      );
      expect(response.etag, '"v1"');
      expect(response.lastModified, 'Tue, 25 Nov 2025 08:00:00 GMT');
    });

    test('FeedSource 往返保留 ETag 与 Last-Modified', () {
      final source = FeedSource(
        title: '源',
        url: 'https://example.com/feed',
        etag: '"abc"',
        lastModifiedHeader: 'Tue, 25 Nov 2025 08:00:00 GMT',
      );
      final restored = FeedSource.fromMap(source.toMap());
      expect(restored.etag, '"abc"');
      expect(restored.lastModifiedHeader, 'Tue, 25 Nov 2025 08:00:00 GMT');
    });
  });
}
