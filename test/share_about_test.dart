import 'dart:io';

import 'package:deer/core/models.dart';
import 'package:deer/core/paths.dart';
import 'package:deer/core/settings.dart';
import 'package:deer/state/chat_controller.dart';
import 'package:deer/state/rss_controller.dart';
import 'package:deer/ui/screens/share_screen.dart';
import 'package:deer/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class _FakeChatController extends ChatController {
  _FakeChatController(super.paths) {
    settings = Settings();
    profile = Profile(id: 'u_test', name: '测试机');
  }
}

void main() {
  testWidgets('文件共享右上角关于图标打开说明弹框与关于卡片', (tester) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final dir = Directory.systemTemp.createTempSync('deer_share_about_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final paths = AppPaths()..dataDir = dir.path;
    final chat = _FakeChatController(paths);
    final rss = RssController(paths);
    addTearDown(chat.dispose);
    addTearDown(rss.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ChatController>.value(value: chat),
          ChangeNotifierProvider<RssController>.value(value: rss),
        ],
        child: MaterialApp(
          theme: buildAppTheme(
            brightness: Brightness.light,
            platform: TargetPlatform.linux,
          ),
          home: const ShareScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byTooltip('关于'), findsOneWidget);
    await tester.tap(find.byTooltip('关于'));
    await tester.pumpAndSettle();

    expect(find.text('关于文件共享'), findsOneWidget);
    expect(find.textContaining('共享目录和上传目录通过本机 HTTP 服务提供'), findsOneWidget);
    expect(find.text('关于 deer'), findsOneWidget);
    expect(find.text('官网'), findsOneWidget);

    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(find.text('关于文件共享'), findsNothing);
  });
}
