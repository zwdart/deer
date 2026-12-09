import 'dart:convert';
import 'dart:io';

import 'package:charset/charset.dart';
import 'package:deer/core/notes.dart';
import 'package:deer/core/paths.dart';
import 'package:deer/state/notes_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('CSV', () {
    test('中文、逗号、引号和多行正文往返一致', () {
      final note = Note(
        title: '读书笔记，"重点"',
        body: '第一行\n第二行，带逗号\n"带引号"',
        sourceTitle: '少数派',
        sourceUrl: 'https://example.com/a?b=1&c=2',
        pinned: true,
        createdAt: DateTime(2025, 12, 1, 8, 30),
        updatedAt: DateTime(2025, 12, 2, 9, 45),
      );
      final csv = notesToCsv([note]);
      expect(csv.startsWith('\uFEFFtitle,body'), isTrue);

      final parsed = notesFromCsv(csv);
      expect(parsed, hasLength(1));
      final r = parsed.single;
      expect(r.title, note.title);
      expect(r.body, note.body);
      expect(r.sourceTitle, note.sourceTitle);
      expect(r.sourceUrl, note.sourceUrl);
      expect(r.pinned, isTrue);
      expect(r.createdAt, note.createdAt);
      expect(r.updatedAt, note.updatedAt);
    });

    test('从 UTF-8 与 GBK 字节都能解码', () {
      const csv = 'title,body\r\n标题,正文\r\n';
      expect(notesFromCsv(decodeNotesCsv(utf8.encode(csv))), hasLength(1));
      final gbkBytes = const GbkCodec().encode(csv);
      final decoded = notesFromCsv(decodeNotesCsv(gbkBytes));
      expect(decoded.single.title, '标题');
      expect(decoded.single.body, '正文');
    });

    test('缺表头或空行不会产生笔记', () {
      expect(notesFromCsv('a,b\r\n1,2'), isEmpty);
      expect(notesFromCsv('title,body\r\n,\r\n'), isEmpty);
      expect(
        notesFromCsv('Title,Body\r\n名字,内容\r\n'),
        hasLength(1),
      );
    });
  });

  group('NotesController', () {
    late Directory dir;
    late NotesController notes;

    setUp(() async {
      dir = Directory.systemTemp.createTempSync('deer_notes_');
      final paths = AppPaths()..dataDir = dir.path;
      notes = NotesController(paths);
      await notes.init();
    });

    tearDown(() async {
      await notes.store.close();
      notes.dispose();
      dir.deleteSync(recursive: true);
    });

    Note newNote(String title, {String body = ''}) => Note(
          title: title,
          body: body,
          createdAt: DateTime(2025, 1, 1),
          updatedAt: DateTime(2025, 1, 1),
        );

    test('新增、编辑、删除与撤销', () async {
      final saved = await notes.save(newNote('第一条'));
      expect(saved.id, isNotNull);
      expect(notes.count, 1);

      final edited = await notes.save(
        saved.copyWith(title: '改名', updatedAt: DateTime(2025, 2, 1)),
      );
      expect(edited.id, saved.id);
      expect(notes.notes.single.title, '改名');

      final removed = await notes.remove(edited);
      expect(removed, isNotNull);
      expect(notes.count, 0);

      await notes.restore(removed!);
      expect(notes.count, 1);
      expect(notes.notes.single.title, '改名');
    });

    test('置顶优先，其次按更新时间倒序', () async {
      final a = await notes.save(newNote('A'));
      final b = await notes.save(
        newNote('B', body: '最新').copyWith(updatedAt: DateTime(2025, 3, 1)),
      );
      expect(notes.visibleNotes.first.id, b.id);

      await notes.togglePin(a);
      expect(notes.visibleNotes.first.id, a.id);
      expect(notes.visibleNotes.last.id, b.id);
    });

    test('本地搜索匹配标题、正文与来源', () async {
      await notes.save(
        newNote('Flutter 布局').copyWith(sourceTitle: '技术周刊'),
      );
      await notes.save(newNote('买菜', body: '牛奶和鸡蛋'));

      notes.setQuery('fluter');
      expect(notes.visibleNotes, isEmpty);
      notes.setQuery('flutter');
      expect(notes.visibleNotes, hasLength(1));
      notes.setQuery('周刊');
      expect(notes.visibleNotes, hasLength(1));
      notes.setQuery('鸡蛋');
      expect(notes.visibleNotes, hasLength(1));
    });

    test('重复导入按标题+正文+来源去重', () async {
      await notes.save(newNote('已有', body: '内容'));
      final csv = notes.exportCsv();

      final (added, skipped) = await notes.importCsv(csv);
      expect(added, 0);
      expect(skipped, 1);

      final extra = '$csv新的,内容2\r\n';
      final (added2, skipped2) = await notes.importCsv(extra);
      expect(added2, 1);
      expect(skipped2, 1);
      expect(notes.count, 2);
    });
  });
}
