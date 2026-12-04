import 'package:deer/core/models.dart';
import 'package:deer/core/paths.dart';
import 'package:deer/core/settings.dart';
import 'package:deer/state/chat_controller.dart';
import 'package:deer/ui/adaptive.dart';
import 'package:deer/ui/screens/settings_screen.dart';
import 'package:deer/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

/// 只改内存资料的假控制器：不碰设置落盘和网络节点。
class _FakeChatController extends ChatController {
  _FakeChatController() : super(AppPaths()) {
    settings = Settings();
    profile = Profile(id: 'u_test', name: '张三', signature: '在路上');
  }

  @override
  Future<void> updateProfile({
    String? name,
    String? signature,
    String? avatar,
    Presence? status,
  }) async {
    if (name != null && name.trim().isNotEmpty) profile.name = name.trim();
    if (signature != null) profile.signature = signature.trim();
    if (avatar != null) profile.avatar = avatar;
    if (status != null) profile.status = status;
    notifyListeners();
  }

  @override
  Future<void> setStatus(Presence status) async {
    profile.status = status;
    notifyListeners();
  }
}

void main() {
  Future<_FakeChatController> pumpCard(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final controller = _FakeChatController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<ChatController>.value(
        value: controller,
        child: MaterialApp(
          theme: buildAppTheme(
            brightness: Brightness.light,
            platform: TargetPlatform.linux,
          ),
          home: Scaffold(
            body: Center(
              // 真实页面用 context.watch 跟随控制器刷新，这里用 Consumer 等价替代。
              child: Consumer<ChatController>(
                builder: (context, c, _) => ProfileCard(controller: c),
              ),
            ),
          ),
        ),
      ),
    );
    return controller;
  }

  testWidgets('名称和签名收进同一个编辑弹框', (tester) async {
    final controller = await pumpCard(tester);

    // 卡片上只剩展示文本，不再有两个大按钮。
    expect(find.text('名称'), findsNothing);
    expect(find.text('签名'), findsNothing);
    expect(find.text('张三'), findsOneWidget);
    expect(find.text('在路上'), findsOneWidget);

    await tester.tap(find.byTooltip('编辑资料'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('名称'), findsOneWidget);
    expect(find.text('个性签名'), findsOneWidget);

    await tester.enterText(find.byType(TextField).at(0), '李四');
    await tester.enterText(find.byType(TextField).at(1), '新的签名');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(controller.profile.name, '李四');
    expect(controller.profile.signature, '新的签名');
    expect(find.text('李四'), findsOneWidget);
    expect(find.text('新的签名'), findsOneWidget);
  });

  testWidgets('名称为空时保存按钮不可用', (tester) async {
    await pumpCard(tester);

    await tester.tap(find.byTooltip('编辑资料'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), '   ');
    await tester.pump();

    final save = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, '保存'),
    );
    expect(save.onPressed, isNull);
  });

  testWidgets('状态是紧凑胶囊，点开可以切换', (tester) async {
    final controller = await pumpCard(tester);

    // 胶囊贴合内容宽度，不再撑满整行。
    final pill = find.byType(MenuAnchor);
    expect(pill, findsOneWidget);
    expect(tester.getSize(pill).width, lessThan(160));
    expect(find.text('在线'), findsOneWidget);

    await tester.tap(pill);
    await tester.pumpAndSettle();
    expect(find.text('忙碌'), findsOneWidget);
    await tester.tap(find.text('忙碌'));
    await tester.pumpAndSettle();

    expect(controller.profile.status, Presence.busy);
    expect(find.text('忙碌'), findsOneWidget);
    expect(find.text('在线'), findsNothing);
  });

  testWidgets('开关尺寸紧凑且可切换', (tester) async {
    var value = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(
          brightness: Brightness.light,
          platform: TargetPlatform.linux,
        ),
        home: Scaffold(
          body: Center(
            child: StatefulBuilder(
              builder: (context, setState) => AdaptiveSwitch(
                value: value,
                onChanged: (v) => setState(() => value = v),
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.byType(Switch), findsNothing);
    expect(tester.getSize(find.byType(AdaptiveSwitch)), const Size(44, 30));

    await tester.tap(find.byType(AdaptiveSwitch));
    await tester.pumpAndSettle();
    expect(value, isTrue);
  });

  testWidgets('分段控件是紧凑胶囊且可切换', (tester) async {
    var selected = 'light';
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(
          brightness: Brightness.light,
          platform: TargetPlatform.linux,
        ),
        home: Scaffold(
          body: Center(
            child: StatefulBuilder(
              builder: (context, setState) => AdaptiveSegmentedControl(
                segments: const [
                  AdaptiveSegment('system', '跟随系统'),
                  AdaptiveSegment('light', '浅色'),
                  AdaptiveSegment('dark', '深色'),
                ],
                selected: selected,
                onChanged: (v) => setState(() => selected = v),
              ),
            ),
          ),
        ),
      ),
    );

    // 不再使用偏厚重的 Material SegmentedButton。
    expect(find.byType(SegmentedButton<String>), findsNothing);
    final size = tester.getSize(find.byType(AdaptiveSegmentedControl));
    expect(size.height, inInclusiveRange(26, 34));
    expect(size.width, lessThan(220));

    await tester.tap(find.text('深色'));
    await tester.pumpAndSettle();
    expect(selected, 'dark');
  });
}
