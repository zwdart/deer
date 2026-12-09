import 'dart:io';

import 'package:deer/core/i18n.dart';
import 'package:deer/core/models.dart';
import 'package:deer/core/paths.dart';
import 'package:deer/core/rss_models.dart';
import 'package:deer/core/settings.dart';
import 'package:deer/state/chat_controller.dart';
import 'package:deer/state/home_view_model.dart';
import 'package:deer/state/notes_controller.dart';
import 'package:deer/state/rss_controller.dart';
import 'package:deer/ui/screens/profile_screen.dart';
import 'package:deer/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

/// 只提供内存资料，避免测试拉起设置落盘和网络节点。
class _FakeChatController extends ChatController {
  _FakeChatController(super.paths) {
    settings = Settings();
    profile = Profile(id: 'u_test', name: '张三');
    version = '1.1.2';
  }
}

AppPaths _testPaths() {
  final dir = Directory.systemTemp.createTempSync('deer_profile_ui_');
  addTearDown(() => dir.deleteSync(recursive: true));
  return AppPaths()..dataDir = dir.path;
}

void main() {
  Future<(ChatController, HomeViewModel, RssController)> pumpScreen(
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final chat = _FakeChatController(_testPaths());
    final home = HomeViewModel();
    final rss = RssController(_testPaths());
    rss.feeds = [
      FeedSource(id: 10, title: '少数派', url: 'https://sspai.com/feed'),
      FeedSource(id: 20, title: '阮一峰', url: 'https://ruanyifeng.com/feed'),
    ];
    final notes = NotesController(_testPaths());
    addTearDown(chat.dispose);
    addTearDown(home.dispose);
    addTearDown(rss.dispose);
    addTearDown(notes.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ChatController>.value(value: chat),
          ChangeNotifierProvider<HomeViewModel>.value(value: home),
          ChangeNotifierProvider<RssController>.value(value: rss),
          ChangeNotifierProvider<NotesController>.value(value: notes),
        ],
        child: MaterialApp(
          theme: buildAppTheme(
            brightness: Brightness.light,
            platform: TargetPlatform.linux,
          ),
          home: const ProfileScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return (chat, home, rss);
  }

  testWidgets('「我的」页收齐订阅、通信、共享与设置入口', (tester) async {
    final (_, home, _) = await pumpScreen(tester);

    expect(find.text('我的'), findsOneWidget);
    expect(find.text('我的订阅'), findsOneWidget);
    expect(find.text('近聊快传'), findsOneWidget);
    expect(find.text('记事本'), findsOneWidget);
    expect(find.text('二维码工具'), findsOneWidget);
    expect(find.text('发现设备'), findsOneWidget);
    expect(find.text('文件共享'), findsOneWidget);
    expect(find.text('设置'), findsOneWidget);
    expect(find.text('检查更新'), findsOneWidget);
    // 关于移到右上角图标，版本号仍显示在检查更新磁贴里。
    expect(find.byTooltip('关于 deer'), findsOneWidget);
    expect(find.text('1.1.2'), findsOneWidget);

    await tester.tap(find.text('设置'));
    expect(home.settingsRequests.value, 1);

    await tester.tap(find.text('近聊快传'));
    expect(home.commRequests.value, 1);
    expect(home.commSegment.value, 0);

    await tester.tap(find.text('发现设备'));
    expect(home.commRequests.value, 2);
    expect(home.commSegment.value, 1);

    await tester.tap(find.text('文件共享'));
    expect(home.shareRequests.value, 1);

    // 二维码工具是独立页面，不受通信页的请求计数影响。
    await tester.tap(find.text('二维码工具'));
    await tester.pumpAndSettle();
    expect(find.text('生成'), findsOneWidget);
    expect(find.text('识别'), findsOneWidget);
  });

  testWidgets('右上角关于图标打开关于弹框', (tester) async {
    await pumpScreen(tester);

    await tester.tap(find.byTooltip('关于 deer'));
    await tester.pumpAndSettle();

    expect(find.text('deer'), findsOneWidget);
  });

  testWidgets('「我的订阅」显示来源数量并可入栈管理页', (tester) async {
    await pumpScreen(tester);

    expect(find.text(trf('ui.arg_0__items', [2])), findsOneWidget);

    await tester.tap(find.text('我的订阅'));
    await tester.pumpAndSettle();

    // 入栈后标题仍是「我的订阅」，且能看到订阅源卡片。
    expect(find.text('我的订阅'), findsOneWidget);
    expect(find.text('少数派'), findsOneWidget);
    expect(find.text('阮一峰'), findsOneWidget);
  });
}
