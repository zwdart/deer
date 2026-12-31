import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:deer/core/paths.dart';
import 'package:deer/core/rss_database.dart';
import 'package:deer/core/rss_models.dart';
import 'package:deer/rss/rss_sync_bundle.dart';
import 'package:deer/state/rss_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('RssSyncBundle 编解码', () {
    test('gzip 往返保留订阅、文件夹与状态', () {
      final bundle = RssSyncBundle(
        createdAt: DateTime(2026, 12, 30, 21),
        feeds: [
          SyncFeed(url: 'https://a.example/feed', title: 'A'),
          SyncFeed(url: 'https://b.example/feed', title: 'B',
              syncEnabled: false, offlineEnabled: true),
        ],
        folders: [SyncFolder('科技', ['https://a.example/feed'])],
        states: [
          SyncState(
              url: 'https://a.example/feed',
              guid: 'g1',
              isRead: true,
              isStarred: false),
          SyncState(
              url: 'https://b.example/feed',
              guid: 'g2',
              isRead: false,
              isStarred: true),
        ],
      );
      final bytes = bundle.encode();
      expect(bytes, isA<Uint8List>());
      final decoded = RssSyncBundle.decode(bytes);
      expect(decoded.version, RssSyncBundle.currentVersion);
      expect(decoded.createdAt, DateTime(2026, 12, 30, 21));
      expect(decoded.feeds.length, 2);
      expect(decoded.feeds[1].syncEnabled, false);
      expect(decoded.feeds[1].offlineEnabled, true);
      expect(decoded.folders.single.name, '科技');
      expect(decoded.folders.single.urls, ['https://a.example/feed']);
      expect(decoded.states.length, 2);
      expect(decoded.states[0].isRead, true);
      expect(decoded.states[1].isStarred, true);
      expect(decoded.notesCsv, isNull);
    });

    test('key 命名规范且记事本 CSV 往返保留', () {
      final csv = 'title,body,source_title,source_url\r\nhello,world,,';
      final bundle = RssSyncBundle(
        createdAt: DateTime(2026, 12, 30, 23),
        feeds: [SyncFeed(url: 'https://a.example/feed')],
        folders: const [],
        states: [
          SyncState(
              url: 'https://a.example/feed',
              guid: 'g1',
              isRead: true,
              isStarred: false),
        ],
        notesCsv: csv,
      );
      final rawJson = jsonDecode(utf8.decode(gzip.decode(bundle.encode())))
          as Map<String, dynamic>;
      expect(rawJson.containsKey('version'), true);
      expect(rawJson.containsKey('created_at'), true);
      expect(rawJson['notes_csv'], csv);
      final state =
          (rawJson['states'] as List).single as Map<String, dynamic>;
      expect(state['feed_url'], 'https://a.example/feed');
      expect(state['is_read'], true);
      expect(state['is_starred'], false);

      final decoded = RssSyncBundle.decode(bundle.encode());
      expect(decoded.notesCsv, csv);
    });

    test('损坏数据抛异常', () {
      expect(() => RssSyncBundle.decode(Uint8List.fromList([1, 2, 3])),
          throwsA(isA<Exception>()));
    });
  });

  group('RssController 同步包合并', () {
    late Directory dir;
    late AppPaths paths;
    late RssController controller;

    setUp(() async {
      dir = Directory.systemTemp.createTempSync('deer_sync_bundle_');
      paths = AppPaths()
        ..dataDir = dir.path
        ..downloadDir = dir.path;
      controller = RssController(paths);
      await controller.db.open();
    });

    tearDown(() async {
      await controller.db.close();
      dir.deleteSync(recursive: true);
    });

    Future<void> seedLocal() async {
      final a = await controller.db.insertFeedSource(FeedSource(
        title: '本地 A',
        url: 'https://a.example/feed',
        syncEnabled: false,
      ));
      final b = await controller.db.insertFeedSource(FeedSource(
        title: '本地 B',
        url: 'https://b.example/feed',
      ));
      await controller.db.insertArticles([
        RssArticle(feedId: a!, guid: 'g1', title: 'A1'),
        RssArticle(feedId: a, guid: 'g2', title: 'A2'),
        RssArticle(feedId: b!, guid: 'g1', title: 'B1'),
      ]);
    }

    test('导出只含已读/星标，并用 url 替代本地 id', () async {
      await seedLocal();
      final rows = await controller.db.articles(RssFilter());
      final a1 = rows.firstWhere((a) => a.title == 'A1');
      await controller.db.markRead(a1.id!, read: true);
      await controller.db.setStarred(a1.id!, starred: true);

      final states = await controller.db.exportArticleStates();
      expect(states.length, 1);
      expect(states.single.url, 'https://a.example/feed');
      expect(states.single.guid, 'g1');
      expect(states.single.isRead, true);
      expect(states.single.isStarred, true);
    });

    test('合并为 OR 且幂等，不删本地数据、不覆盖本地设置', () async {
      await seedLocal();
      final rows = await controller.db.articles(RssFilter());
      final a1 = rows.firstWhere((a) => a.title == 'A1');
      await controller.db.setStarred(a1.id!, starred: true);

      // 对端包：新增订阅 C；把 A1 标为已读（不碰星标）；把 B1 标为已读。
      final bundle = RssSyncBundle(
        createdAt: DateTime(2026, 12, 30),
        feeds: [
          SyncFeed(url: 'https://a.example/feed', title: '对端 A'),
          SyncFeed(url: 'https://c.example/feed', title: '对端 C'),
        ],
        folders: [SyncFolder('科技', ['https://c.example/feed'])],
        states: [
          SyncState(url: 'https://a.example/feed', guid: 'g1',
              isRead: true, isStarred: false),
          SyncState(url: 'https://b.example/feed', guid: 'g1',
              isRead: true, isStarred: false),
          // 本地尚无该文章，应跳过
          SyncState(url: 'https://a.example/feed', guid: 'unknown',
              isRead: true, isStarred: false),
        ],
      );

      final (added, folders, changed) =
          await controller.importSyncBundle(bundle.encode());
      expect(added, 1); // 只新增 C
      expect(folders, 1);
      expect(changed, 2); // A1 与 B1 由未读变已读

      final after = await controller.db.articles(RssFilter());
      final a1After = after.firstWhere((a) => a.title == 'A1');
      expect(a1After.isRead, true);
      expect(a1After.isStarred, true); // OR 合并保留本地星标

      // 本地 A 的暂停设置未被对端覆盖
      final localA = await controller.db.feedSourceByUrl('https://a.example/feed');
      expect(localA?.syncEnabled, false);
      // 本地文章数不变（未删行）
      expect(after.length, 3);

      // 重复导入完全幂等
      final (added2, folders2, changed2) =
          await controller.importSyncBundle(bundle.encode());
      expect(added2, 0);
      expect(folders2, 0);
      expect(changed2, 0);
    });
  });
}
