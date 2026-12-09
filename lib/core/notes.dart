import 'dart:convert';
import 'dart:io';

import 'package:charset/charset.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// 一条本地笔记。正文为纯文本，来源字段是文章快照，不依赖订阅源是否还在。
class Note {
  final int? id;
  final String title;
  final String body;
  final String sourceTitle;
  final String sourceUrl;
  final String sourceId;
  final bool pinned;
  final DateTime createdAt;
  final DateTime updatedAt;

  const Note({
    this.id,
    this.title = '',
    this.body = '',
    this.sourceTitle = '',
    this.sourceUrl = '',
    this.sourceId = '',
    this.pinned = false,
    required this.createdAt,
    required this.updatedAt,
  });

  String get displayTitle {
    final t = title.trim();
    if (t.isNotEmpty) return t;
    final firstLine = body.trim().split(RegExp(r'\r?\n')).first.trim();
    return firstLine.length > 48 ? firstLine.substring(0, 48) : firstLine;
  }

  Note copyWith({
    int? id,
    String? title,
    String? body,
    String? sourceTitle,
    String? sourceUrl,
    String? sourceId,
    bool? pinned,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return Note(
      id: id ?? this.id,
      title: title ?? this.title,
      body: body ?? this.body,
      sourceTitle: sourceTitle ?? this.sourceTitle,
      sourceUrl: sourceUrl ?? this.sourceUrl,
      sourceId: sourceId ?? this.sourceId,
      pinned: pinned ?? this.pinned,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  /// 去掉数据库 id，用于撤销删除后重新插入。
  Note detached() => Note(
        title: title,
        body: body,
        sourceTitle: sourceTitle,
        sourceUrl: sourceUrl,
        sourceId: sourceId,
        pinned: pinned,
        createdAt: createdAt,
        updatedAt: updatedAt,
      );

  Map<String, Object?> toMap() => {
        if (id != null) 'id': id,
        'title': title,
        'body': body,
        'source_title': sourceTitle,
        'source_url': sourceUrl,
        'source_id': sourceId,
        'pinned': pinned ? 1 : 0,
        'created_at': createdAt.millisecondsSinceEpoch,
        'updated_at': updatedAt.millisecondsSinceEpoch,
      };

  factory Note.fromMap(Map<String, Object?> m) => Note(
        id: m['id'] as int?,
        title: (m['title'] as String?) ?? '',
        body: (m['body'] as String?) ?? '',
        sourceTitle: (m['source_title'] as String?) ?? '',
        sourceUrl: (m['source_url'] as String?) ?? '',
        sourceId: (m['source_id'] as String?) ?? '',
        pinned: (m['pinned'] as int? ?? 0) == 1,
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          (m['created_at'] as int?) ?? 0,
        ),
        updatedAt: DateTime.fromMillisecondsSinceEpoch(
          (m['updated_at'] as int?) ?? 0,
        ),
      );
}

/// 「写笔记」入口携带的初始内容：标题预填，正文留空给用户写。
class NoteDraft {
  final String title;
  final String sourceTitle;
  final String sourceUrl;
  final String sourceId;

  const NoteDraft({
    this.title = '',
    this.sourceTitle = '',
    this.sourceUrl = '',
    this.sourceId = '',
  });
}

class NotesStore {
  final String path;
  Database? _db;

  NotesStore(this.path);

  Future<void> open() async {
    if (_db != null) return;
    await Directory(p.dirname(path)).create(recursive: true);
    _db = await openDatabase(
      path,
      version: 1,
      onConfigure: (db) => db.execute('PRAGMA journal_mode = WAL'),
      onCreate: (db, _) => db.execute('''
        CREATE TABLE notes(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          title TEXT NOT NULL DEFAULT '',
          body TEXT NOT NULL DEFAULT '',
          source_title TEXT NOT NULL DEFAULT '',
          source_url TEXT NOT NULL DEFAULT '',
          source_id TEXT NOT NULL DEFAULT '',
          pinned INTEGER NOT NULL DEFAULT 0,
          created_at INTEGER NOT NULL,
          updated_at INTEGER NOT NULL
        )
      '''),
    );
  }

  Future<List<Note>> all() async {
    final rows = await _db!.query('notes');
    return rows.map(Note.fromMap).toList();
  }

  Future<Note> save(Note note) async {
    final db = _db!;
    if (note.id == null) {
      final id = await db.insert('notes', note.toMap());
      return note.copyWith(id: id);
    }
    await db.update(
      'notes',
      note.toMap(),
      where: 'id = ?',
      whereArgs: [note.id],
    );
    return note;
  }

  Future<void> delete(int id) async {
    await _db!.delete('notes', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> close() async {
    await _db?.close();
    _db = null;
  }
}

// ==================== CSV ====================

const notesCsvHeader = [
  'title',
  'body',
  'source_title',
  'source_url',
  'created_at',
  'updated_at',
  'pinned',
];

/// 标题 + 正文 + 来源链接完全一致视为同一篇，用于重复导入去重。
String noteSignature(Note note) =>
    '${note.title}\u0000${note.body}\u0000${note.sourceUrl}';

String notesToCsv(List<Note> notes) {
  final out = StringBuffer('\uFEFF');
  out.write(notesCsvHeader.join(','));
  out.write('\r\n');
  for (final note in notes) {
    out
      ..write([
        note.title,
        note.body,
        note.sourceTitle,
        note.sourceUrl,
        note.createdAt.toIso8601String(),
        note.updatedAt.toIso8601String(),
        note.pinned ? '1' : '0',
      ].map(_csvField).join(','))
      ..write('\r\n');
  }
  return out.toString();
}

/// 支持 Excel 常见的 UTF-8/UTF-16 与 GBK 导出。
String decodeNotesCsv(List<int> bytes) {
  if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
    return String.fromCharCodes(_utf16Units(bytes.sublist(2)));
  }
  if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
    final units = <int>[];
    for (var i = 2; i + 1 < bytes.length; i += 2) {
      units.add((bytes[i] << 8) | bytes[i + 1]);
    }
    return String.fromCharCodes(units);
  }
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return const GbkCodec(allowMalformed: true).decode(bytes);
  }
}

List<int> _utf16Units(List<int> bytes) {
  final units = <int>[];
  for (var i = 0; i + 1 < bytes.length; i += 2) {
    units.add(bytes[i] | (bytes[i + 1] << 8));
  }
  return units;
}

List<Note> notesFromCsv(String text) {
  final rows = _parseCsvRows(text);
  if (rows.isEmpty) return const [];
  final header = rows.first
      .map((h) => h.trim().toLowerCase())
      .toList(growable: false);
  final index = <String, int>{};
  for (var i = 0; i < header.length; i++) {
    index[header[i]] = i;
  }
  final titleAt = index['title'];
  final bodyAt = index['body'];
  if (titleAt == null && bodyAt == null) return const [];

  String read(List<String> row, String column) {
    final at = index[column];
    if (at == null || at >= row.length) return '';
    return row[at];
  }

  final now = DateTime.now();
  final notes = <Note>[];
  for (final row in rows.skip(1)) {
    final title = read(row, 'title').trim();
    final body = read(row, 'body');
    if (title.isEmpty && body.trim().isEmpty) continue;
    final created =
        DateTime.tryParse(read(row, 'created_at').trim()) ?? now;
    final updated =
        DateTime.tryParse(read(row, 'updated_at').trim()) ?? created;
    final pinned = read(row, 'pinned').trim().toLowerCase();
    notes.add(
      Note(
        title: title,
        body: body,
        sourceTitle: read(row, 'source_title').trim(),
        sourceUrl: read(row, 'source_url').trim(),
        createdAt: created,
        updatedAt: updated,
        pinned: pinned == '1' || pinned == 'true' || pinned == 'yes',
      ),
    );
  }
  return notes;
}

String _csvField(String value) {
  if (value.contains(',') ||
      value.contains('"') ||
      value.contains('\n') ||
      value.contains('\r')) {
    return '"${value.replaceAll('"', '""')}"';
  }
  return value;
}

/// RFC4180 解析：引号内的逗号、换行、双引号原样保留。
List<List<String>> _parseCsvRows(String input) {
  final rows = <List<String>>[];
  var row = <String>[];
  final field = StringBuffer();
  var inQuotes = false;

  void endField() {
    row.add(field.toString());
    field.clear();
  }

  void endRow() {
    endField();
    rows.add(row);
    row = <String>[];
  }

  var text = input;
  if (text.startsWith('\uFEFF')) text = text.substring(1);

  for (var i = 0; i < text.length; i++) {
    final ch = text[i];
    if (inQuotes) {
      if (ch == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          field.write('"');
          i++;
        } else {
          inQuotes = false;
        }
      } else {
        field.write(ch);
      }
      continue;
    }
    if (ch == '"') {
      inQuotes = true;
    } else if (ch == ',') {
      endField();
    } else if (ch == '\n') {
      endRow();
    } else if (ch != '\r') {
      field.write(ch);
    }
  }
  if (field.isNotEmpty || row.isNotEmpty) endRow();
  return rows;
}
