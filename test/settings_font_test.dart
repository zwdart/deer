import 'dart:io';

import 'package:deer/core/fonts.dart';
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
  Future<void> setFontFamily(String fontFamily) async {
    settings.fontFamily = fontFamily;
    notifyListeners();
  }
}

void main() {
  test('默认跟随系统字体，旧配置中的内置字体回落到系统字体', () {
    expect(Settings().fontFamily, systemFontChoice);

    // 旧版本保存过内置字体或已失效的选择，统一回落到系统字体。
    expect(
      Settings.fromJson({'fontFamily': 'wenkai'}, Settings()).fontFamily,
      systemFontChoice,
    );
    expect(
      Settings.fromJson({'fontFamily': 'zcool'}, Settings()).fontFamily,
      systemFontChoice,
    );
    expect(
      Settings.fromJson({'fontFamily': 'system'}, Settings()).fontFamily,
      systemFontChoice,
    );
  });

  test('本地字体列表持久化，缺失条目的选择回落到系统字体', () {
    final custom = Settings()
      ..customFonts.add(
        const CustomFont(id: 'f1', name: '测试字体', file: 'f1.ttf'),
      )
      ..fontFamily = customFontChoice('f1');
    final restored = Settings.fromJson(custom.toJson(), Settings());
    expect(restored.fontFamily, 'custom:f1');
    expect(restored.customFonts.single.name, '测试字体');

    final missing = Settings.fromJson({'fontFamily': 'custom:f2'}, Settings());
    expect(missing.fontFamily, systemFontChoice);
  });

  test('主题按设置切换字体族，系统字体不指定 deer 字体族', () {
    final system = buildAppTheme(brightness: Brightness.light);
    // Flutter 主题默认是 Roboto；关键是不要套用 deer 内置或自定义字体族。
    expect(system.textTheme.bodyMedium?.fontFamily, isNot('LXGWWenKai'));
    expect(
      system.textTheme.bodyMedium?.fontFamily,
      isNot(startsWith('deer_custom_')),
    );

    final custom = buildAppTheme(
      brightness: Brightness.light,
      fontFamily: customFontChoice('abc'),
    );
    expect(custom.textTheme.bodyMedium?.fontFamily, 'deer_custom_abc');
  });

  test('主题使用稳定的 Ripple 水波纹，不依赖 sparkle shader 资产', () {
    // InkSparkle 写死加载 shaders/ink_sparkle.frag，Flutter 3.47 起该
    // shader 注册路径变化会抛未捕获异常；全平台统一用 InkRipple 规避。
    final theme = buildAppTheme(brightness: Brightness.light);
    expect(theme.splashFactory, same(InkRipple.splashFactory));
  });

  test('导入字体只加入列表，不自动切换当前字体', () async {
    final dir = Directory.systemTemp.createTempSync('deer_font_import_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final paths = AppPaths()..dataDir = dir.path;
    final chat = _FakeChatController(paths);
    final source = File('${dir.path}${Platform.pathSeparator}s.ttf')
      ..writeAsBytesSync([0, 1, 0, 0]);

    final font = await chat.importFont(source.path, 's.ttf');
    expect(font.name, 's');
    expect(chat.settings.customFonts.single.id, font.id);
    expect(chat.settings.fontFamily, systemFontChoice);
  });

  testWidgets('字体列表只有系统与本地字体，导入后不自动切换', (tester) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final dir = Directory.systemTemp.createTempSync('deer_settings_font_');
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

    // 默认入口显示系统字体。
    expect(find.text(L10nString.system), findsOneWidget);

    await tester.tap(find.text(L10nString.system));
    await tester.pumpAndSettle();

    expect(find.text('选择字体'), findsOneWidget);
    expect(find.text('系统默认'), findsWidgets);
    expect(find.text('导入本地字体'), findsOneWidget);
    // 内置字体选项已移除。
    expect(find.text('霞鹜文楷'), findsNothing);
    expect(find.text('内置字体'), findsNothing);
  });
}

/// 测试里避免依赖具体语言文案，系统默认在中文下即此字符串。
class L10nString {
  static const system = '系统默认';
}
