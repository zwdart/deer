import 'package:deer/ui/theme.dart';
import 'package:deer/ui/widgets/launch_intro.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('启动画面结束后移除遮罩并露出主界面', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(
          brightness: Brightness.light,
          platform: TargetPlatform.linux,
        ),
        builder: (context, child) =>
            LaunchIntro(child: child ?? const SizedBox.shrink()),
        home: const Scaffold(body: Text('home')),
      ),
    );

    // 首帧就有品牌图标遮罩，主界面在下面但被 AbsorbPointer 挡住。
    expect(find.byType(Image), findsOneWidget);
    expect(find.text('deer'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(Image), findsOneWidget);

    // 停留结束后淡出。
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsNothing);
    expect(find.text('deer'), findsNothing);
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('桌面端窗口显示后才开始停留和淡出', (tester) async {
    final shown = ValueNotifier<bool>(false);
    addTearDown(shown.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(
          brightness: Brightness.light,
          platform: TargetPlatform.linux,
        ),
        builder: (context, child) => LaunchIntro(
          windowShown: shown,
          child: child ?? const SizedBox.shrink(),
        ),
        home: const Scaffold(body: Text('home')),
      ),
    );

    // 窗口没显示时停留计时不会推进，画面一直保持品牌。
    await tester.pump(const Duration(milliseconds: 1200));
    expect(find.byType(Image), findsOneWidget);
    expect(find.text('deer'), findsOneWidget);

    shown.value = true;
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(Image), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsNothing);
    expect(find.text('home'), findsOneWidget);
  });
}
