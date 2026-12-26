import 'dart:io';

import 'package:deer/core/paths.dart';
import 'package:deer/core/rss_models.dart';
import 'package:deer/state/rss_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _rssBody = '''<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0"><channel><title>本地测试源</title>
<link>https://example.com</link>
<item><guid>g1</guid><title>第一篇</title>
<link>https://example.com/1</link></item>
</channel></rss>''';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Directory dir;
  late RssController rss;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('deer_rss_304_');
    rss = RssController(AppPaths()..dataDir = dir.path);
    await rss.db.open();
  });

  tearDown(() async {
    await rss.db.close();
    rss.dispose();
    dir.deleteSync(recursive: true);
  });

  Future<int> insertFeed(String url) async {
    final id = (await rss.db.insertFeedSource(
      FeedSource(title: '本地测试源', url: url),
    ))!;
    await rss.loadFeeds();
    return id;
  }

  test('清空源文章会重置 ETag / Last-Modified / 上次同步时间', () async {
    final id = await insertFeed('https://a.example/feed');
    await rss.db.noteFetchHeaders(id,
        etag: '"v1"', lastModified: 'Mon, 01 Dec 2025 00:00:00 GMT');
    await rss.db.noteSyncResult(id);
    await rss.db.insertArticles([
      RssArticle(feedId: id, guid: 'g1', title: '旧文章'),
    ]);

    await rss.db.clearFeedArticles(id);

    final source = (await rss.db.feedSource(id))!;
    expect(source.etag, isEmpty);
    expect(source.lastModifiedHeader, isEmpty);
    expect(source.lastSyncedAt, isNull);
    expect(await rss.db.feedArticleCount(id), 0);
  });

  test('清理历史清空某源时重置标记；仍有文章时保留', () async {
    final a = await insertFeed('https://a.example/feed');
    final b = await insertFeed('https://b.example/feed');
    await rss.db.noteFetchHeaders(a, etag: '"a"');
    await rss.db.noteFetchHeaders(b, etag: '"b"');
    await rss.db.insertArticles([
      RssArticle(
        feedId: a,
        guid: 'a1',
        title: '旧',
        publishedAt: DateTime(2025, 1, 1),
      ),
      RssArticle(
        feedId: b,
        guid: 'b1',
        title: '旧',
        publishedAt: DateTime(2025, 1, 1),
      ),
      RssArticle(
        feedId: b,
        guid: 'b2',
        title: '新',
        publishedAt: DateTime(2026, 1, 1),
      ),
    ]);

    await rss.db.clearHistory(before: DateTime(2025, 6, 1));

    expect((await rss.db.feedSource(a))!.etag, isEmpty);
    expect((await rss.db.feedSource(b))!.etag, '"b"');
  });

  test('同步拿到 ETag 后清空文章，再同步不带条件头并重新写入文章', () async {
    final conditionalHeaders = <String?>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      final ifNoneMatch = request.headers.value('if-none-match');
      conditionalHeaders.add(ifNoneMatch);
      if (ifNoneMatch == '"v1"') {
        request.response.statusCode = HttpStatus.notModified;
        await request.response.close();
        return;
      }
      request.response.headers
        ..set('content-type', 'application/rss+xml; charset=utf-8')
        ..set('etag', '"v1"');
      request.response.write(_rssBody);
      await request.response.close();
    });

    final id = await insertFeed('http://127.0.0.1:${server.port}/feed.xml');
    expect(await rss.syncFeed(rss.feeds.first), 1);
    expect(await rss.db.feedArticleCount(id), 1);
    expect((await rss.db.feedSource(id))!.etag, '"v1"');

    await rss.clearFeedArticles(id);
    await rss.loadFeeds();
    expect(await rss.syncFeed(rss.feeds.first), 1);
    expect(await rss.db.feedArticleCount(id), 1);
    expect(conditionalHeaders, [null, null]);
  });

  test('旧库里残留 ETag 且本地无文章时也不带条件头（避免 304 空列表）', () async {
    final conditionalHeaders = <String?>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      conditionalHeaders.add(request.headers.value('if-none-match'));
      request.response.headers
        ..set('content-type', 'application/rss+xml; charset=utf-8')
        ..set('etag', '"v1"');
      request.response.write(_rssBody);
      await request.response.close();
    });

    final id = await insertFeed('http://127.0.0.1:${server.port}/feed.xml');
    await rss.db.noteFetchHeaders(id, etag: '"v1"');

    expect(await rss.syncFeed(rss.feeds.first), 1);
    expect(await rss.db.feedArticleCount(id), 1);
    expect(conditionalHeaders, [null]);
  });

  test('主动刷新全部失败时给出失败原因', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      request.response.statusCode = HttpStatus.internalServerError;
      await request.response.close();
    });

    await insertFeed('http://127.0.0.1:${server.port}/feed.xml');
    await rss.openScope(RssScope.all);

    expect(await rss.refreshCurrentScope(), RssRefreshOutcome.refreshed);
    expect(rss.error, contains('HTTP 500'));
  });
}
