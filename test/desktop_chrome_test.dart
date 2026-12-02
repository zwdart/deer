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

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('window_manager'),
      (call) async => call.method == 'isMaximized' ? false : null,
    );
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
    expect(find.text(L10n.instance.tr('ui.files')), findsOneWidget);
    if (!AppPlatform.isMacOS) {
      expect(find.byIcon(Icons.remove), findsOneWidget);
    }

    await tester.tap(find.text(L10n.instance.tr('ui.files')));
    await tester.pumpAndSettle();
    final settingsLabel = L10n.instance.tr('settings.settings_ctrl');
    expect(find.text(settingsLabel), findsOneWidget);

    await tester.tap(find.text(settingsLabel));
    await tester.pumpAndSettle();
    expect(wentHome, isTrue);
    expect(home.settingsRequests.value, 1);
  });
}
