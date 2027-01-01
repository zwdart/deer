import 'dart:io';

import 'package:deer/core/models.dart';
import 'package:deer/core/paths.dart';
import 'package:deer/core/settings.dart';
import 'package:deer/nearby/nearby_controller.dart';
import 'package:deer/state/chat_controller.dart';
import 'package:deer/state/rss_controller.dart';
import 'package:deer/ui/screens/settings_screen.dart';
import 'package:deer/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

class _FakeChatController extends ChatController {
  _FakeChatController(super.paths) {
    settings = Settings();
    profile = Profile(id: 'u_test', name: '张三');
    version = '1.1.2';
  }

  @override
  Future<void> refreshDbStats() async {}
}

void main() {
  testWidgets('设置页展示近聊文件占用并可清理未引用文件', (tester) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final dir = Directory.systemTemp.createTempSync('deer_settings_nearby_');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });
    final paths = AppPaths()..dataDir = dir.path;
    final chat = _FakeChatController(paths);
    final rss = RssController(paths);
    final nearby = NearbyController(
      paths,
      deviceName: () => '本机',
      preferredPort: 0,
    );
    addTearDown(chat.dispose);
    addTearDown(rss.dispose);
    addTearDown(nearby.dispose);

    final orphanDir = Directory(p.join(paths.nearbyFilesDir, 'old'))
      ..createSync(recursive: true);
    final orphan = File(p.join(orphanDir.path, 'unused.bin'))
      ..writeAsBytesSync(List<int>.filled(2048, 1));

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ChatController>.value(value: chat),
          ChangeNotifierProvider<RssController>.value(value: rss),
          ChangeNotifierProvider<NearbyController>.value(value: nearby),
        ],
        child: MaterialApp(
          theme: buildAppTheme(
            brightness: Brightness.light,
            platform: TargetPlatform.linux,
          ),
          home: const SettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('近聊文件占用'),
      400,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();

    await tester.runAsync(() async {
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
        if (find.text('2.0 KB').evaluate().isNotEmpty) break;
      }
    });
    await tester.pump();

    expect(find.text('近聊文件占用'), findsOneWidget);
    expect(find.text('2.0 KB'), findsOneWidget);
    final tile = find.ancestor(
      of: find.text('近聊文件占用'),
      matching: find.byType(ListTile),
    );
    final cleanButton = find.descendant(
      of: tile,
      matching: find.widgetWithText(TextButton, '清理'),
    );
    expect(cleanButton, findsOneWidget);

    await tester.tap(cleanButton);
    await tester.runAsync(() async {
      for (var i = 0; i < 50; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
        if (find.text('删除缓存文件？').evaluate().isNotEmpty) break;
      }
    });
    await tester.pump();
    expect(find.text('删除缓存文件？'), findsOneWidget);
    await tester.tap(find.text('删除'));
    await tester.pump();
    await tester.runAsync(() async {
      for (var i = 0; i < 50; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
        final snackShown = find.text('已清理 2.0 KB').evaluate().isNotEmpty;
        final rowZero = find
            .descendant(of: tile, matching: find.text('0 B'))
            .evaluate()
            .isNotEmpty;
        if (snackShown && rowZero) break;
      }
    });
    await tester.pump();
    expect(orphan.existsSync(), isFalse);
    expect(find.text('已清理 2.0 KB'), findsOneWidget);
    expect(
      find.descendant(of: tile, matching: find.text('0 B')),
      findsOneWidget,
    );
  });
}
