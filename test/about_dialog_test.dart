import 'package:deer/core/i18n.dart';
import 'package:deer/core/models.dart';
import 'package:deer/core/paths.dart';
import 'package:deer/state/chat_controller.dart';
import 'package:deer/ui/dialogs/about_dialog.dart';
import 'package:deer/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class _FakeChatController extends ChatController {
  _FakeChatController() : super(AppPaths()) {
    profile = Profile(id: 'u_test');
  }
}

void main() {
  Future<void> pumpAbout(WidgetTester tester, ChatController controller) async {
    await tester.pumpWidget(
      ChangeNotifierProvider<ChatController>.value(
        value: controller,
        child: MaterialApp(
          theme: buildAppTheme(
            brightness: Brightness.light,
            platform: TargetPlatform.linux,
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => showDeerAboutDialog(context),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('关于弹框展示应用信息、隐私说明和两个操作', (tester) async {
    final controller = _FakeChatController();
    addTearDown(controller.dispose);
    await pumpAbout(tester, controller);

    expect(find.text('deer'), findsWidgets);
    expect(find.text(L10n.instance.tr('system.about_deer')), findsWidgets);
    expect(find.text(L10n.instance.tr('ui.version')), findsOneWidget);
    expect(find.text(controller.version), findsOneWidget);
    expect(find.text(L10n.instance.tr('ui.identity_id')), findsOneWidget);
    expect(find.text(controller.profile.id), findsOneWidget);
    expect(
      find.text(
        L10n.instance.tr(
          'chat.messages_and_files_travel_only_between_devices_on_your_lan_never_through_a_server',
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.text(L10n.instance.tr('update.check_for_updates')),
      findsOneWidget,
    );
    expect(find.text(L10n.instance.tr('ui.project_page')), findsOneWidget);
  });

  testWidgets('点关闭按钮可关闭关于弹框', (tester) async {
    final controller = _FakeChatController();
    addTearDown(controller.dispose);
    await pumpAbout(tester, controller);

    expect(find.byType(DeerAboutDialog), findsOneWidget);
    await tester.tap(find.byTooltip(L10n.instance.tr('system.close')));
    await tester.pumpAndSettle();
    expect(find.byType(DeerAboutDialog), findsNothing);
  });
}
