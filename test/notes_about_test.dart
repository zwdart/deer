import 'dart:io';

import 'package:deer/core/paths.dart';
import 'package:deer/state/notes_controller.dart';
import 'package:deer/state/rss_controller.dart';
import 'package:deer/ui/screens/notes_screen.dart';
import 'package:deer/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

void main() {
  testWidgets('记事本更多菜单里的「关于」打开说明弹框与关于卡片', (tester) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final dir = Directory.systemTemp.createTempSync('deer_notes_about_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final paths = AppPaths()..dataDir = dir.path;
    final notes = NotesController(paths);
    final rss = RssController(paths);
    addTearDown(notes.dispose);
    addTearDown(rss.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<NotesController>.value(value: notes),
          ChangeNotifierProvider<RssController>.value(value: rss),
        ],
        child: MaterialApp(
          theme: buildAppTheme(
            brightness: Brightness.light,
            platform: TargetPlatform.linux,
          ),
          home: const NotesScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 「关于」收进右上角「更多」弹框，不再单独占一个图标。
    expect(find.byTooltip('更多'), findsOneWidget);
    expect(find.byTooltip('关于'), findsNothing);

    await tester.tap(find.byTooltip('更多'));
    await tester.pumpAndSettle();
    expect(find.text('关于'), findsOneWidget);
    await tester.tap(find.text('关于'));
    await tester.pumpAndSettle();

    expect(find.text('关于记事本'), findsOneWidget);
    expect(find.textContaining('笔记保存在本机并自动保存'), findsOneWidget);
    expect(find.text('关于 deer'), findsOneWidget);
    expect(find.text('官网'), findsOneWidget);

    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(find.text('关于记事本'), findsNothing);
  });
}
