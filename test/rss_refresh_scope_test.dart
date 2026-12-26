import 'dart:io';

import 'package:deer/core/paths.dart';
import 'package:deer/core/rss_models.dart';
import 'package:deer/state/rss_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _RecordingRssController extends RssController {
  _RecordingRssController(super.paths);

  final List<int> syncedFeedIds = [];

  @override
  Future<int> syncFeed(FeedSource source) async {
    syncedFeedIds.add(source.id!);
    return 0;
  }
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Directory dir;
  late _RecordingRssController rss;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('deer_rss_refresh_');
    rss = _RecordingRssController(AppPaths()..dataDir = dir.path);
    await rss.db.open();
  });

  tearDown(() async {
    await rss.db.close();
    rss.dispose();
    dir.deleteSync(recursive: true);
  });

  Future<int> insertFeed(
    String title,
    String url, {
    bool syncEnabled = true,
  }) async {
    final id = (await rss.db.insertFeedSource(
      FeedSource(title: title, url: url, syncEnabled: syncEnabled),
    ))!;
    await rss.loadFeeds();
    return id;
  }

  test('单源范围只同步当前源，刷新后重载并带回新文章', () async {
    final a = await insertFeed('A', 'https://a.example/feed');
    await insertFeed('B', 'https://b.example/feed');
    await rss.openScope(RssScope.feed, feedId: a);
    await rss.db.insertArticles([
      RssArticle(
        feedId: a,
        guid: 'a1',
        title: '新文章 A',
        link: 'https://a.example/1',
      ),
    ]);

    final outcome = await rss.refreshCurrentScope();

    expect(outcome, RssRefreshOutcome.refreshed);
    expect(rss.syncedFeedIds, [a]);
    expect(rss.articles.map((e) => e.title), ['新文章 A']);
    expect(rss.hasMore, isFalse);
  });

  test('暂停同步的单源刷新时返回已暂停且不发请求', () async {
    final a = await insertFeed(
      'A',
      'https://a.example/feed',
      syncEnabled: false,
    );
    await rss.openScope(RssScope.feed, feedId: a);

    final outcome = await rss.refreshCurrentScope();

    expect(outcome, RssRefreshOutcome.paused);
    expect(rss.syncedFeedIds, isEmpty);
  });

  test('文件夹范围只同步文件夹内启用同步的源', () async {
    final a = await insertFeed('A', 'https://a.example/feed');
    await insertFeed('B', 'https://b.example/feed');
    final paused = await insertFeed(
      'C',
      'https://c.example/feed',
      syncEnabled: false,
    );
    final folder = (await rss.createFolder('科技'))!;
    await rss.db.addSourceToFolder(folder.id!, a);
    await rss.db.addSourceToFolder(folder.id!, paused);
    await rss.openScope(RssScope.folder, folderId: folder.id);

    final outcome = await rss.refreshCurrentScope();

    expect(outcome, RssRefreshOutcome.refreshed);
    expect(rss.syncedFeedIds, [a]);
  });

  test('文件夹内全部暂停时返回已暂停且不发请求', () async {
    final paused = await insertFeed(
      'C',
      'https://c.example/feed',
      syncEnabled: false,
    );
    final folder = (await rss.createFolder('科技'))!;
    await rss.db.addSourceToFolder(folder.id!, paused);
    await rss.openScope(RssScope.folder, folderId: folder.id);

    final outcome = await rss.refreshCurrentScope();

    expect(outcome, RssRefreshOutcome.paused);
    expect(rss.syncedFeedIds, isEmpty);
  });

  test('全部范围刷新启用源并重载；全部暂停时返回已暂停', () async {
    final a = await insertFeed('A', 'https://a.example/feed');
    await insertFeed('B', 'https://b.example/feed', syncEnabled: false);
    await rss.openScope(RssScope.all);
    await rss.db.insertArticles([
      RssArticle(
        feedId: a,
        guid: 'a1',
        title: '新文章 A',
        link: 'https://a.example/1',
      ),
    ]);

    expect(await rss.refreshCurrentScope(), RssRefreshOutcome.refreshed);
    expect(rss.syncedFeedIds, [a]);
    expect(rss.articles.map((e) => e.title), ['新文章 A']);

    // 剩下的启用源也暂停后，主动刷新只提示已暂停，不再发请求。
    await rss.setFeedSyncEnabled(
      rss.feeds.firstWhere((f) => f.id == a),
      false,
    );
    expect(await rss.refreshCurrentScope(), RssRefreshOutcome.paused);
    expect(rss.syncedFeedIds, [a]);
  });

  test('后台 syncAll 不重载已有列表，避免顶掉阅读位置', () async {
    final a = await insertFeed('A', 'https://a.example/feed');
    await rss.openScope(RssScope.all);
    final existing = RssArticle(
      id: 99,
      feedId: a,
      guid: 'old',
      title: '正在阅读的旧文章',
    );
    rss.articles = [existing];
    await rss.db.insertArticles([
      RssArticle(
        feedId: a,
        guid: 'new',
        title: '同步进来的新文章',
        link: 'https://a.example/2',
      ),
    ]);

    await rss.syncAll();

    expect(rss.syncedFeedIds, [a]);
    expect(rss.articles.map((e) => e.title), ['正在阅读的旧文章']);
  });
}
