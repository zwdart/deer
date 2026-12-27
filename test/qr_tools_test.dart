import 'dart:io';

import 'package:deer/core/paths.dart';
import 'package:deer/state/rss_controller.dart';
import 'package:deer/ui/adaptive.dart';
import 'package:deer/ui/screens/qr_tools_screen.dart';
import 'package:deer/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> pumpScreen(WidgetTester tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final dir = Directory.systemTemp.createTempSync('deer_qr_tools_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final rss = RssController(AppPaths()..dataDir = dir.path);
    addTearDown(rss.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<RssController>.value(
        value: rss,
        child: MaterialApp(
          theme: buildAppTheme(
            brightness: Brightness.light,
            platform: TargetPlatform.linux,
          ),
          home: const QrToolsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('输入内容即时出码，可切换中心图标', (tester) async {
    await pumpScreen(tester);

    expect(find.byType(QrImageView), findsNothing);
    expect(find.text('输入内容后在这里预览二维码'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'https://deer.example');
    await tester.pumpAndSettle();
    expect(find.byType(QrImageView), findsOneWidget);

    await tester.tap(find.byType(AdaptiveSwitch));
    await tester.pumpAndSettle();
    expect(find.text('deer 图标'), findsOneWidget);
    expect(find.text('自定义图标'), findsOneWidget);
    expect(find.byType(QrImageView), findsOneWidget);
  });

  testWidgets('样式弹框可自定义并在关闭后显示摘要', (tester) async {
    await pumpScreen(tester);

    await tester.enterText(find.byType(TextField), 'https://deer.example');
    await tester.pumpAndSettle();

    await tester.tap(find.text('二维码样式'));
    await tester.pumpAndSettle();
    expect(find.text('快速风格'), findsOneWidget);
    expect(find.text('码点颜色'), findsOneWidget);
    expect(find.text('背景'), findsOneWidget);

    await tester.tap(find.text('圆点'));
    await tester.pumpAndSettle();

    // 自定义颜色：取色弹框可输入十六进制色值并应用。
    await tester.tap(find.byKey(const ValueKey('qr-custom-color')));
    await tester.pumpAndSettle();
    expect(find.text('自定义码点颜色'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, '#111111'),
      '#1B5E20',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('使用'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('完成'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();

    expect(find.text('圆点码 · 圆形定位角'), findsOneWidget);
  });

  testWidgets('超长内容给出提示而不是报错', (tester) async {
    await pumpScreen(tester);

    await tester.enterText(find.byType(TextField), 'a' * 4000);
    await tester.pumpAndSettle();

    expect(find.text('内容太长，无法生成二维码'), findsOneWidget);
    expect(find.byType(QrImageView), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('识别页在桌面端只提供图片识别', (tester) async {
    await pumpScreen(tester);

    await tester.tap(find.text('识别'));
    await tester.pumpAndSettle();

    expect(find.text('识别结果'), findsOneWidget);
    expect(find.text('识别到的内容会显示在这里'), findsOneWidget);
    expect(find.text('从图片识别'), findsOneWidget);
    // 桌面端没有摄像头扫码入口。
    expect(find.text('扫码识别'), findsNothing);
  });

  testWidgets('右上角关于图标打开说明弹框与关于卡片', (tester) async {
    await pumpScreen(tester);

    expect(find.byTooltip('关于'), findsOneWidget);
    await tester.tap(find.byTooltip('关于'));
    await tester.pumpAndSettle();

    expect(find.text('关于二维码'), findsOneWidget);
    expect(find.textContaining('输入文字、网址或其他内容即可生成二维码'), findsOneWidget);
    expect(find.text('关于 deer'), findsOneWidget);
    expect(find.text('官网'), findsOneWidget);

    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(find.text('关于二维码'), findsNothing);
  });
}
