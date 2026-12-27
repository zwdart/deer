import 'dart:io';

import 'package:deer/core/models.dart';
import 'package:deer/core/paths.dart';
import 'package:deer/core/settings.dart';
import 'package:deer/state/chat_controller.dart';
import 'package:deer/state/rss_controller.dart';
import 'package:deer/ui/screens/settings_screen.dart';
import 'package:deer/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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
  testWidgets('关于模块位于外观之下，操作按钮显示四个图标', (tester) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final dir = Directory.systemTemp.createTempSync('deer_settings_');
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
          home: const SettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 首屏即可看到，不需要滚动：说明它就在第二个模块的位置。
    final update = find.byTooltip('检查更新');
    final source = find.byTooltip('版本更新源');
    final home = find.byTooltip('项目主页');
    final links = find.byTooltip('设置关于页链接');
    expect(update, findsOneWidget);
    expect(source, findsOneWidget);
    expect(home, findsOneWidget);
    expect(links, findsOneWidget);

    // 不再有图标加文字的按钮。
    expect(find.text('检查更新'), findsNothing);
    expect(find.text('版本更新源'), findsNothing);
    expect(find.text('项目主页'), findsNothing);
    expect(find.text('设置关于页链接'), findsNothing);

    // 四个图标在同一行、等距排开。
    final rowY = tester.getCenter(update).dy;
    expect(tester.getCenter(source).dy, rowY);
    expect(tester.getCenter(home).dy, rowY);
    expect(tester.getCenter(links).dy, rowY);
    final gap1 = tester.getCenter(source).dx - tester.getCenter(update).dx;
    final gap2 = tester.getCenter(home).dx - tester.getCenter(source).dx;
    final gap3 = tester.getCenter(links).dx - tester.getCenter(home).dx;
    expect(gap1, moreOrLessEquals(gap2, epsilon: 0.5));
    expect(gap2, moreOrLessEquals(gap3, epsilon: 0.5));
  });
}
