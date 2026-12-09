import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/notes.dart';
import '../core/paths.dart';

/// 本地笔记本：加载、增删改、置顶、搜索与 CSV 导入导出。
class NotesController extends ChangeNotifier {
  final AppPaths paths;
  NotesStore? _store;

  NotesStore get store => _store ??= NotesStore(paths.notesPath);

  final List<Note> notes = [];

  bool loaded = false;
  String query = '';

  NotesController(this.paths);

  int get count => notes.length;

  List<Note> get visibleNotes {
    final q = query.trim().toLowerCase();
    final list = q.isEmpty
        ? List<Note>.of(notes)
        : notes.where((n) {
            return n.title.toLowerCase().contains(q) ||
                n.body.toLowerCase().contains(q) ||
                n.sourceTitle.toLowerCase().contains(q);
          }).toList();
    return _sorted(list);
  }

  Future<void> init() async {
    await store.open();
    final rows = await store.all();
    notes
      ..clear()
      ..addAll(rows);
    loaded = true;
    notifyListeners();
  }

  void setQuery(String value) {
    if (query == value) return;
    query = value;
    notifyListeners();
  }

  Future<Note> save(Note note) async {
    final saved = await store.save(note);
    final index = notes.indexWhere((n) => n.id == saved.id);
    if (index >= 0) {
      notes[index] = saved;
    } else {
      notes.add(saved);
    }
    loaded = true;
    notifyListeners();
    return saved;
  }

  /// 删除后返回原对象，供撤销时重新插入（会得到新的 id）。
  Future<Note?> remove(Note note) async {
    final id = note.id;
    if (id == null) return null;
    await store.delete(id);
    notes.removeWhere((n) => n.id == id);
    notifyListeners();
    return note;
  }

  Future<void> restore(Note note) async {
    final saved = await store.save(note.detached());
    notes.add(saved);
    notifyListeners();
  }

  Future<void> togglePin(Note note) async {
    await save(note.copyWith(pinned: !note.pinned));
  }

  /// 返回 (新增条数, 跳过条数)。标题+正文+来源链接完全一致视为重复。
  Future<(int, int)> importCsv(String text) async {
    final parsed = notesFromCsv(text);
    final seen = notes.map(noteSignature).toSet();
    var added = 0;
    var skipped = 0;
    for (final note in parsed) {
      final signature = noteSignature(note);
      if (seen.contains(signature)) {
        skipped++;
        continue;
      }
      final saved = await store.save(note);
      notes.add(saved);
      seen.add(signature);
      added++;
    }
    if (added > 0) {
      loaded = true;
      notifyListeners();
    }
    return (added, skipped);
  }

  String exportCsv() => notesToCsv(_sorted(notes));

  /// 用户取消系统保存框时，退回应用内导出目录，保证文件仍然拿得到。
  Future<String> writeExport(String filename, String content) async {
    final dir = Directory(paths.notesExportDir);
    if (!await dir.exists()) await dir.create(recursive: true);
    final file = File(p.join(dir.path, filename));
    await file.writeAsString(content);
    return file.path;
  }

  List<Note> _sorted(List<Note> input) {
    final list = List<Note>.of(input);
    list.sort((a, b) {
      if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
      return b.updatedAt.compareTo(a.updatedAt);
    });
    return list;
  }

  @override
  void dispose() {
    _store?.close();
    super.dispose();
  }
}
