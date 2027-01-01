import 'package:deer/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('亮暗主题的 SnackBar 操作按钮颜色与背景保持对比', () {
    for (final brightness in Brightness.values) {
      final theme = buildAppTheme(
        brightness: brightness,
        platform: TargetPlatform.linux,
      );
      final colors = brightness == Brightness.dark
          ? AppColors.dark
          : AppColors.light;
      final snack = theme.snackBarTheme;
      expect(snack.backgroundColor, colors.text);
      expect(snack.actionTextColor, colors.background);
      expect(snack.actionTextColor, isNot(snack.backgroundColor));
    }
  });

  testWidgets('暗色模式 SnackBar 操作按钮可见，且限时后自动消失', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(
          brightness: Brightness.dark,
          platform: TargetPlatform.linux,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: const Text('已发送'),
                      duration: const Duration(seconds: 4),
                      persist: false,
                      action: SnackBarAction(
                        label: '查看',
                        onPressed: () {},
                      ),
                    ),
                  );
                },
                child: const Text('显示提示'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('显示提示'));
    await tester.pumpAndSettle();

    expect(find.byType(SnackBar), findsOneWidget);
    final actionButton = tester.widget<TextButton>(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.byType(TextButton),
      ),
    );
    expect(
      actionButton.style?.foregroundColor?.resolve(<WidgetState>{}),
      AppColors.dark.background,
    );

    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
  });
}
