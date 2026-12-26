import 'package:deer/core/notes.dart';
import 'package:deer/core/paths.dart';
import 'package:deer/core/rss_models.dart';
import 'package:deer/state/notes_controller.dart';
import 'package:deer/ui/dialogs/rss_dialogs.dart';
import 'package:deer/ui/screens/note_editor_screen.dart';
import 'package:deer/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class _FakeNotesController extends NotesController {
  _FakeNotesController() : super(AppPaths());

  final List<Note> savedNotes = [];
  int _nextId = 1;

  @override
  Future<Note> save(Note note) async {
    final withId = note.copyWith(id: note.id ?? _nextId++);
    savedNotes.add(withId);
    final index = notes.indexWhere((n) => n.id == withId.id);
    if (index >= 0) {
      notes[index] = withId;
    } else {
      notes.add(withId);
    }
    notifyListeners();
    return withId;
  }
}

Widget _editorApp(NotesController controller, NoteEditorScreen screen) {
  return ChangeNotifierProvider<NotesController>.value(
    value: controller,
    child: MaterialApp(
      theme: buildAppTheme(
        brightness: Brightness.light,
        platform: TargetPlatform.linux,
      ),
      home: screen,
    ),
  );
}

void main() {
  testWidgets('从文章写笔记：标题和来源自动带上，正文输入后自动保存', (tester) async {
    tester.view.physicalSize = const Size(900, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final controller = _FakeNotesController();
    await tester.pumpWidget(
      _editorApp(
        controller,
        const NoteEditorScreen(
          draft: NoteDraft(
            title: '一篇文章的标题',
            sourceTitle: '少数派',
            sourceUrl: 'https://example.com/post/1',
            sourceId: '42',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('来自 少数派'), findsOneWidget);
    expect(find.text('一篇文章的标题'), findsOneWidget);

    await tester.enterText(find.byType(TextField).at(1), '我的想法');
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump();

    expect(controller.savedNotes, hasLength(1));
    final saved = controller.savedNotes.single;
    expect(saved.title, '一篇文章的标题');
    expect(saved.body, '我的想法');
    expect(saved.sourceTitle, '少数派');
    expect(saved.sourceUrl, 'https://example.com/post/1');
    expect(saved.sourceId, '42');
  });

  testWidgets('只打开不输入时不会产生空笔记', (tester) async {
    final controller = _FakeNotesController();
    await tester.pumpWidget(
      _editorApp(
        controller,
        const NoteEditorScreen(draft: NoteDraft(title: '只有标题')),
      ),
    );
    await tester.pumpAndSettle();

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();

    expect(controller.savedNotes, isEmpty);
  });

  test('文章菜单里有「写笔记」', () {
    final article = RssArticle(feedId: 1, title: '标题');
    final actions = articleMenuActions(article);
    expect(
      actions.where((a) => a.value == RssArticleAction.note),
      hasLength(1),
    );
  });

  test('文章菜单按收藏/分享/复制/浏览/笔记 → 已读/删除排序并分组', () {
    final article = RssArticle(feedId: 1, title: '标题');
    final actions = articleMenuActions(article);
    expect(actions.map((a) => a.value).toList(), [
      RssArticleAction.star,
      RssArticleAction.share,
      RssArticleAction.copy,
      RssArticleAction.original,
      RssArticleAction.note,
      RssArticleAction.unread,
      RssArticleAction.delete,
    ]);
    // 操作组包含前 5 项，管理组包含后 2 项。
    expect(actions.take(5).every((a) => a.section == '操作'), isTrue);
    expect(actions.skip(5).every((a) => a.section == '管理'), isTrue);
  });
}
