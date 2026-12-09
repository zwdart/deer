import 'dart:io';

import 'package:deer/core/i18n.dart';
import 'package:deer/core/paths.dart';
import 'package:deer/state/chat_controller.dart';
import 'package:deer/state/chats_view_model.dart';
import 'package:deer/state/home_view_model.dart';
import 'package:deer/state/rss_controller.dart';
import 'package:deer/ui/adaptive.dart';
import 'package:deer/ui/navigation.dart';
import 'package:deer/ui/theme.dart';
import 'package:deer/ui/widgets/desktop_chrome.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// 记录 window_manager 被调用的方法，用来断言最大化等动作。
  final windowCalls = <String>[];

  setUp(() {
    windowCalls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('window_manager'), (
          call,
        ) async {
          windowCalls.add(call.method);
          return call.method == 'isMaximized' ? false : null;
        });
  });

  /// 模拟 window_manager 的窗口事件（最大化/还原等）。
  Future<void> sendWindowEvent(String event) async {
    const codec = StandardMethodCodec();
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          'window_manager',
          codec.encodeMethodCall(MethodCall('onEvent', {'eventName': event})),
          (_) {},
        );
  }

  testWidgets('最大化切换不会重建菜单 Overlay', (tester) async {
    final controller = ChatController(AppPaths());
    final home = HomeViewModel();
    final chats = ChatsViewModel();
    addTearDown(controller.dispose);
    addTearDown(home.dispose);
    addTearDown(chats.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ChatController>.value(value: controller),
          ChangeNotifierProvider<HomeViewModel>.value(value: home),
          ChangeNotifierProvider<ChatsViewModel>.value(value: chats),
        ],
        child: MaterialApp(
          navigatorKey: deerNavigatorKey,
          theme: buildAppTheme(
            brightness: Brightness.light,
            platform: TargetPlatform.linux,
          ),
          builder: (context, child) => DesktopChrome(
            onHome: () {},
            child: child ?? const SizedBox.shrink(),
          ),
          home: const Scaffold(body: Text('content')),
        ),
      ),
    );
    expect(find.byKey(const Key('menu_brand_icon')), findsOneWidget);

    // 最大化会切换裁剪圆角；子树结构调整会让菜单栏的 Overlay 元素被重建，
    // 常驻的 OverlayEntry 就会「已属于另一个 Overlay」而崩掉。
    await sendWindowEvent('maximize');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('menu_brand_icon')), findsOneWidget);

    await sendWindowEvent('unmaximize');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('menu_brand_icon')), findsOneWidget);
  });

  testWidgets('标题栏双击最大化只在近距离内生效', (tester) async {
    final controller = ChatController(AppPaths());
    final home = HomeViewModel();
    final chats = ChatsViewModel();
    addTearDown(controller.dispose);
    addTearDown(home.dispose);
    addTearDown(chats.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ChatController>.value(value: controller),
          ChangeNotifierProvider<HomeViewModel>.value(value: home),
          ChangeNotifierProvider<ChatsViewModel>.value(value: chats),
        ],
        child: MaterialApp(
          navigatorKey: deerNavigatorKey,
          theme: buildAppTheme(
            brightness: Brightness.light,
            platform: TargetPlatform.linux,
          ),
          builder: (context, child) => DesktopChrome(
            onHome: () {},
            child: child ?? const SizedBox.shrink(),
          ),
          home: const Scaffold(body: Text('content')),
        ),
      ),
    );

    // 两次点击相距 50px：触摸用的 kDoubleTapSlop(100px) 会误判成双击，标题栏不该这样。
    await tester.tapAt(const Offset(500, 17));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(const Offset(550, 17));
    await tester.pumpAndSettle();
    expect(windowCalls, isNot(contains('maximize')));

    // 同一点连续两次点击才算双击。
    await tester.tapAt(const Offset(520, 17));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(const Offset(520, 17));
    await tester.pumpAndSettle();
    expect(windowCalls, contains('maximize'));
  });

  testWidgets('desktop menu bar renders above the navigator', (tester) async {
    final controller = ChatController(AppPaths());
    final home = HomeViewModel();
    final chats = ChatsViewModel();
    final rss = RssController(AppPaths()..dataDir = Directory.systemTemp.path);
    addTearDown(controller.dispose);
    addTearDown(home.dispose);
    addTearDown(chats.dispose);
    addTearDown(rss.dispose);

    var wentHome = false;
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ChatController>.value(value: controller),
          ChangeNotifierProvider<HomeViewModel>.value(value: home),
          ChangeNotifierProvider<ChatsViewModel>.value(value: chats),
          ChangeNotifierProvider<RssController>.value(value: rss),
        ],
        child: MaterialApp(
          navigatorKey: deerNavigatorKey,
          theme: buildAppTheme(
            brightness: Brightness.light,
            platform: TargetPlatform.linux,
          ),
          builder: (context, child) => DesktopChrome(
            onHome: () => wentHome = true,
            child: child ?? const SizedBox.shrink(),
          ),
          home: const Scaffold(body: Text('content')),
        ),
      ),
    );

    expect(find.text('content'), findsOneWidget);
    expect(find.byKey(const Key('menu_brand_icon')), findsOneWidget);
    expect(find.text(L10n.instance.tr('ui.tools')), findsOneWidget);
    // 设置与关于单独成一个弹出菜单，不再混在「工具」里。
    expect(find.text(L10n.instance.tr('settings.settings')), findsOneWidget);
    // 状态切换已移到侧栏头像，顶部菜单不再出现状态入口。
    expect(find.text(L10n.instance.tr('ui.status')), findsNothing);
    if (!AppPlatform.isMacOS) {
      expect(find.byIcon(Icons.remove), findsOneWidget);
    }

    // 关于 deer 打开独立弹框，而不是跳转设置页。
    await tester.tap(find.text(L10n.instance.tr('settings.settings')));
    await tester.pumpAndSettle();
    // 顶部子菜单与其中「设置」项同名（不再带省略号），这里取展开项。
    expect(
      find.text(L10n.instance.tr('settings.settings')),
      findsNWidgets(2),
    );
    await tester.tap(find.text(L10n.instance.tr('system.about_deer')));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
    expect(find.text(L10n.instance.tr('about.feed_title')), findsOneWidget);
    // 弹框头部展示真实应用图标，而不是占位图标。
    expect(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(Image),
      ),
      findsOneWidget,
    );
    expect(home.settingsRequests.value, 0);
    // 底部「关闭」按钮已去掉，换成四个可配置的快捷入口。
    expect(
      find.widgetWithText(FilledButton, L10n.instance.tr('system.close')),
      findsNothing,
    );
    for (final key in [
      'about.link_website',
      'about.link_homepage',
      'about.link_sponsor',
      'about.link_discover',
    ]) {
      expect(find.text(L10n.instance.tr(key)), findsOneWidget);
    }
    // 右上角不再提供关闭按钮，用返回弹栈关闭弹框。
    expect(find.byIcon(Icons.close_rounded), findsNothing);
    deerNavigatorKey.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);

    await tester.tap(find.text(L10n.instance.tr('settings.settings')));
    await tester.pumpAndSettle();

    await tester.tap(find.text(L10n.instance.tr('settings.settings')).last);
    await tester.pumpAndSettle();
    expect(wentHome, isTrue);
    expect(home.settingsRequests.value, 1);
  });
}
