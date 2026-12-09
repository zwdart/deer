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
  }

  @override
  Future<void> refreshDbStats() async {}

  @override
  Future<void> setKeepAwakeMode(KeepAwakeMode mode) async {
    settings.keepAwakeMode = mode;
    notifyListeners();
  }

  @override
  Future<void> setKeepAwakeMinutes(int minutes) async {
    settings.keepAwakeMinutes = normalizeKeepAwakeMinutes(minutes);
    notifyListeners();
  }
}

void main() {
  testWidgets('保持屏幕常亮提供关闭/智能/常亮三档，智能档可设空闲时长', (tester) async {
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

    expect(find.text('关闭'), findsOneWidget);
    expect(find.text('智能'), findsOneWidget);
    expect(find.text('常亮'), findsOneWidget);
    // 默认智能 10 分钟，并且展示空闲时长选项。
    expect(find.text('无操作后息屏'), findsOneWidget);
    expect(chat.settings.keepAwakeMode, KeepAwakeMode.smart);

    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(chat.settings.keepAwakeMode, KeepAwakeMode.off);
    expect(find.text('无操作后息屏'), findsNothing);

    await tester.tap(find.text('智能'));
    await tester.pumpAndSettle();
    expect(find.text('无操作后息屏'), findsOneWidget);

    // 页面上还有资讯同步的 10/30 分钟选项，取第一个即常亮行。
    await tester.tap(find.text('30 分钟').first);
    await tester.pumpAndSettle();
    expect(chat.settings.keepAwakeMinutes, 30);
  });
}
