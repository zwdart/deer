import 'package:deer/core/i18n.dart';
import 'package:deer/core/models.dart';
import 'package:deer/core/paths.dart';
import 'package:deer/core/settings.dart';
import 'package:deer/state/chat_controller.dart';
import 'package:deer/state/chats_view_model.dart';
import 'package:deer/state/home_view_model.dart';
import 'package:deer/state/rss_controller.dart';
import 'package:deer/state/update_view_model.dart';
import 'package:deer/ui/adaptive.dart';
import 'package:deer/ui/dialogs/about_dialog.dart';
import 'package:deer/ui/screens/home_screen.dart';
import 'package:deer/ui/theme.dart';
import 'package:deer/ui/widgets/desktop_chrome.dart';
import 'package:flutter/material.dart';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

AppPaths _testPaths() {
  final dir = Directory.systemTemp.createTempSync('deer_about_e2e_');
  final paths = AppPaths();
  paths.dataDir = dir.path;
  paths.downloadDir = dir.path;
  return paths;
}

class _FakeChatController extends ChatController {
  _FakeChatController() : super(_testPaths()) {
    settings = Settings();
    profile = Profile(id: 'u_test');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('window_manager'),
      (call) async => call.method == 'isMaximized' ? false : null,
    );
  });

  testWidgets('菜单点关于 deer 后弹出关于弹框（端到端）', (tester) async {
    final controller = _FakeChatController();
    final rss = RssController(_testPaths());
    final home = HomeViewModel();
    final chats = ChatsViewModel();
    addTearDown(controller.dispose);
    addTearDown(rss.dispose);
    addTearDown(home.dispose);
    addTearDown(chats.dispose);

    final navigatorKey = GlobalKey<NavigatorState>();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ChatController>.value(value: controller),
          ChangeNotifierProvider<RssController>.value(value: rss),
          ChangeNotifierProvider<HomeViewModel>.value(value: home),
          ChangeNotifierProvider<ChatsViewModel>.value(value: chats),
          ChangeNotifierProvider<UpdateViewModel>(
            create: (_) => UpdateViewModel(),
          ),
        ],
        child: MaterialApp(
          navigatorKey: navigatorKey,
          theme: buildAppTheme(
            brightness: Brightness.light,
            platform: TargetPlatform.linux,
          ),
          // 还原 app.dart：菜单在 Navigator 之外，HomeScreen 在 Navigator 内。
          builder: (context, child) => DesktopChrome(
            onHome: () =>
                navigatorKey.currentState?.popUntil((route) => route.isFirst),
            child: child ?? const SizedBox.shrink(),
          ),
          home: const HomeScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(DeerAboutDialog), findsNothing);

    await tester.tap(find.text('deer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(L10n.instance.tr('system.about_deer')));
    await tester.pumpAndSettle();

    expect(find.byType(DeerAboutDialog), findsOneWidget,
        reason: '点击菜单「关于 deer」后应弹出关于弹框');
  });
}
