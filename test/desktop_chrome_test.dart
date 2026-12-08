import 'package:deer/core/i18n.dart';
import 'package:deer/core/paths.dart';
import 'package:deer/state/chat_controller.dart';
import 'package:deer/state/chats_view_model.dart';
import 'package:deer/state/home_view_model.dart';
import 'package:deer/ui/adaptive.dart';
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
        .setMockMethodCallHandler(
      const MethodChannel('window_manager'),
      (call) async {
        windowCalls.add(call.method);
        return call.method == 'isMaximized' ? false : null;
      },
    );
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
    expect(find.text('deer'), findsOneWidget);

    // 最大化会切换裁剪圆角；子树结构调整会让菜单栏的 Overlay 元素被重建，
    // 常驻的 OverlayEntry 就会「已属于另一个 Overlay」而崩掉。
    await sendWindowEvent('maximize');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('deer'), findsOneWidget);

    await sendWindowEvent('unmaximize');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('deer'), findsOneWidget);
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
    addTearDown(controller.dispose);
    addTearDown(home.dispose);
    addTearDown(chats.dispose);

    var wentHome = false;
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ChatController>.value(value: controller),
          ChangeNotifierProvider<HomeViewModel>.value(value: home),
          ChangeNotifierProvider<ChatsViewModel>.value(value: chats),
        ],
        child: MaterialApp(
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
    expect(find.text('deer'), findsOneWidget);
    expect(find.text(L10n.instance.tr('ui.view')), findsOneWidget);
    if (!AppPlatform.isMacOS) {
      expect(find.byIcon(Icons.remove), findsOneWidget);
    }

    // deer 子菜单只放设置；关于按钮和「查看」都在顶栏第一层。
    await tester.tap(find.text('deer'));
    await tester.pumpAndSettle();
    final settingsLabel = L10n.instance.tr('settings.settings_ctrl');
    expect(find.text(settingsLabel), findsOneWidget);

    await tester.tap(find.text(settingsLabel));
    await tester.pumpAndSettle();
    expect(wentHome, isTrue);
    expect(home.settingsRequests.value, 1);

    final aboutLabel = L10n.instance.tr('system.about_deer');
    expect(find.text(aboutLabel), findsOneWidget);
    wentHome = false;
    await tester.tap(find.text(aboutLabel));
    await tester.pumpAndSettle();
    expect(wentHome, isTrue);
    expect(home.aboutRequests.value, 1);

    wentHome = false;
    await tester.tap(find.text(L10n.instance.tr('ui.view')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(L10n.instance.tr('rss.news')));
    await tester.pumpAndSettle();
    expect(wentHome, isTrue);
    expect(home.index, HomeViewModel.tabNews);

    wentHome = false;
    await tester.tap(find.text(L10n.instance.tr('ui.view')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(L10n.instance.tr('chat.messages_2')));
    await tester.pumpAndSettle();
    expect(wentHome, isTrue);
    expect(home.index, HomeViewModel.tabChats);
  });
}
