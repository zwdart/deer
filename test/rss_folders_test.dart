import 'dart:io';

import 'package:deer/core/paths.dart';
import 'package:deer/core/rss_models.dart';
import 'package:deer/state/rss_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Directory dir;
  late RssController rss;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('deer_rss_folders_');
    final paths = AppPaths()..dataDir = dir.path;
    rss = RssController(paths);
    await rss.db.open();
  });

  tearDown(() async {
    await rss.db.close();
    dir.deleteSync(recursive: true);
  });

  test('新建文件夹不允许重名（忽略首尾空白）', () async {
    expect(await rss.createFolder('科技'), isNotNull);
    expect(await rss.createFolder(' 科技 '), isNull);
    expect(rss.folders, hasLength(1));
    expect(rss.error, '已有同名文件夹，换一个名称试试');
  });

  test('重命名文件夹不允许与其它文件夹重名', () async {
    final tech = await rss.createFolder('科技');
    final reading = await rss.createFolder('阅读');
    expect(await rss.renameFolder(reading!.id!, '科技', ''), isFalse);
    expect((await rss.db.folder(reading.id!))!.name, '阅读');
    // 保持自己原来的名称是允许的。
    expect(await rss.renameFolder(tech!.id!, '科技', ''), isTrue);
  });

  test('导入时没有文件夹归属的订阅自动放入默认文件夹', () async {
    const opml = '''<?xml version="1.0" encoding="UTF-8"?>
<opml version="2.0"><body>
  <outline text="技术">
    <outline type="rss" text="A" title="A" xmlUrl="https://e.com/a.xml"/>
  </outline>
  <outline type="rss" text="B" title="B" xmlUrl="https://e.com/b.xml"/>
</body></opml>''';
    final (added, createdFolders) = await rss.importOpml(opml);
    expect(added, 2);
    expect(createdFolders, 2); // 技术 + 默认
    final tech = rss.folders.firstWhere((f) => f.name == '技术');
    final fallback = rss.folders.firstWhere((f) => f.name == '默认');
    expect(
      (await rss.db.folderSources(tech.id!)).map((f) => f.url),
      ['https://e.com/a.xml'],
    );
    expect(
      (await rss.db.folderSources(fallback.id!)).map((f) => f.url),
      ['https://e.com/b.xml'],
    );
  });

  test('一个订阅源只能属于一个文件夹', () async {
    final tech = await rss.createFolder('科技');
    final reading = await rss.createFolder('阅读');
    final feed = FeedSource(url: 'https://e.com/c.xml', title: 'C');
    final feedId = (await rss.db.insertFeedSource(feed))!;

    await rss.db.addSourceToFolder(tech!.id!, feedId);
    await rss.db.addSourceToFolder(reading!.id!, feedId);

    expect(await rss.db.folderSources(tech.id!), isEmpty);
    expect(
      (await rss.db.folderSources(reading.id!)).map((f) => f.id).toList(),
      [feedId],
    );
    await rss.setFolderMembers(tech.id!, {feedId});
    expect(await rss.db.folderSources(reading.id!), isEmpty);
  });

  test('批量移动会清掉订阅原有的文件夹归属', () async {
    const opml = '''<?xml version="1.0" encoding="UTF-8"?>
<opml version="2.0"><body>
  <outline text="技术">
    <outline type="rss" text="A" title="A" xmlUrl="https://e.com/a.xml"/>
    <outline type="rss" text="B" title="B" xmlUrl="https://e.com/b.xml"/>
  </outline>
</body></opml>''';
    await rss.importOpml(opml);
    final tech = rss.folders.firstWhere((f) => f.name == '技术');
    final reading = await rss.createFolder('阅读');
    final ids =
        (await rss.db.folderSources(tech.id!)).map((f) => f.id!).toSet();

    await rss.moveFeedsToFolder(ids, reading!.id!);

    expect(await rss.db.folderSources(tech.id!), isEmpty);
    expect(
      (await rss.db.folderSources(reading.id!)).map((f) => f.id).toSet(),
      ids,
    );
    final folder = rss.folders.firstWhere((f) => f.id == reading.id);
    expect(folder.sourceCount, 2);
  });
}
