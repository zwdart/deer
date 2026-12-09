import 'dart:io';

import 'package:deer/core/i18n.dart';
import 'package:deer/core/paths.dart';
import 'package:deer/state/rss_controller.dart';
import 'package:deer/ui/dialogs/about_dialog.dart';
import 'package:deer/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('about dialog shows four link icons on a narrow phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final rss = RssController(AppPaths()..dataDir = Directory.systemTemp.path);
    addTearDown(rss.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<RssController>.value(
        value: rss,
        child: MaterialApp(
          theme: buildAppTheme(
            brightness: Brightness.light,
            platform: TargetPlatform.android,
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => showAboutDeerDialog(context),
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

    expect(find.byType(Dialog), findsOneWidget);
    for (final key in [
      'about.link_website',
      'about.link_homepage',
      'about.link_sponsor',
      'about.link_discover',
    ]) {
      expect(find.text(L10n.instance.tr(key)), findsOneWidget);
    }
    // 底部与右上角都没有关闭按钮，靠点遮罩或返回键关闭。
    expect(
      find.widgetWithText(FilledButton, L10n.instance.tr('system.close')),
      findsNothing,
    );
    expect(find.byIcon(Icons.close_rounded), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
