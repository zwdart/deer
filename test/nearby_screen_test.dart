import 'dart:io';

import 'package:deer/core/paths.dart';
import 'package:deer/nearby/nearby_controller.dart';
import 'package:deer/nearby/nearby_models.dart';
import 'package:deer/ui/adaptive.dart';
import 'package:deer/ui/screens/nearby_chat_screen.dart';
import 'package:deer/ui/screens/nearby_group_chat_screen.dart';
import 'package:deer/ui/screens/nearby_screen.dart';
import 'package:deer/ui/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

Future<void> pumpUi(WidgetTester tester, {int times = 6}) async {
  for (var i = 0; i < times; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

List<String> mockClipboardWrites() {
  final writes = <String>[];
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      final args = call.arguments;
      if (args is Map && args['text'] is String) {
        writes.add(args['text'] as String);
      }
    }
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return writes;
}

List<Map<String, Object?>> mockShareChannel({bool fail = false}) {
  final calls = <Map<String, Object?>>[];
  const channel = MethodChannel('dev.fluttercommunity.plus/share');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (call) async {
    if (call.method == 'share') {
      if (fail) throw PlatformException(code: 'share_failed');
      final args = call.arguments;
      if (args is Map) {
        calls.add(Map<String, Object?>.from(args));
      }
      return 'success';
    }
    return null;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  return calls;
}

class _ScanResultHost extends StatelessWidget {
  final String raw;
  final ValueChanged<bool> onResult;

  const _ScanResultHost({required this.raw, required this.onResult});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: TextButton(
          onPressed: () async {
            final result = await showNearbyScanResultDialog(
              context,
              raw,
              selfId: 'self',
            );
            onResult(result);
          },
          child: const Text('打开结果'),
        ),
      ),
    );
  }
}

class _FakeNearby extends NearbyController {
  _FakeNearby({
    List<NearbyDevice>? devices,
    Map<String, List<NearbyMessage>>? messages,
    List<NearbyGroup>? groups,
    Map<String, List<NearbyMessage>>? groupMessages,
  }) : fakeDevices = devices ?? [],
       fakeMessages = messages ?? {},
       fakeGroups = groups ?? [],
       fakeGroupMessages = groupMessages ?? {},
       super(
         AppPaths()..dataDir = Directory.systemTemp.path,
         deviceName: () => '测试机',
         preferredPort: 0,
       );

  final List<NearbyDevice> fakeDevices;
  final Map<String, List<NearbyMessage>> fakeMessages;
  final List<NearbyGroup> fakeGroups;
  final Map<String, List<NearbyMessage>> fakeGroupMessages;
  final List<String> sentTexts = [];
  final List<String> retried = [];
  final List<String> groupSentTexts = [];
  final List<String> groupRetried = [];
  final List<String> forwardedTargets = [];
  final List<String> forwardedTexts = [];
  final List<String> forwardedFiles = [];
  bool canForwardValue = true;
  bool forwardResult = true;
  int connectCalls = 0;
  bool visible = false;
  bool searchingState = false;

  @override
  bool get pageVisible => visible;

  @override
  bool get searching => searchingState;

  @override
  void setPageVisible(bool visible) {
    this.visible = visible;
    if (!visible) searchingState = false;
  }

  @override
  void toggleSearch() {
    searchingState = !searchingState;
    notifyListeners();
  }

  @override
  bool get hasLan => true;

  @override
  String get lanIp => '192.168.1.5';

  @override
  int get port => defaultNearbyPort;

  @override
  List<String> get localIps => const ['192.168.1.5'];

  @override
  String get qrPayload => nearbyQrPayload(
    ip: lanIp,
    port: port,
    id: 'self',
    name: '测试机',
    platform: 'linux',
  );

  @override
  List<NearbyDevice> sortedDevices() => fakeDevices;

  @override
  NearbyDevice? device(String id) {
    for (final d in fakeDevices) {
      if (d.id == id) return d;
    }
    return null;
  }

  @override
  List<NearbyMessage> messagesOf(String peerId) =>
      fakeMessages[peerId] ?? const [];

  @override
  Future<String?> connectDevice(NearbyDevice device) async {
    connectCalls++;
    device.link = NearbyLink.connected;
    notifyListeners();
    return device.id;
  }

  @override
  Future<bool> sendText(String peerId, String text) async {
    sentTexts.add(text);
    fakeMessages.putIfAbsent(peerId, () => []).add(
      NearbyMessage(
        id: 'm${sentTexts.length}',
        peerId: peerId,
        mine: true,
        kind: NearbyMessageKind.text,
        text: text,
        status: NearbyMessageStatus.sent,
        ts: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    notifyListeners();
    return true;
  }

  @override
  Future<bool> retryMessage(String peerId, String messageId) async {
    retried.add(messageId);
    return true;
  }

  @override
  List<NearbyGroup> sortedGroups() => List.of(fakeGroups);

  @override
  NearbyGroup? group(String id) {
    for (final g in fakeGroups) {
      if (g.id == id) return g;
    }
    return null;
  }

  @override
  List<NearbyMessage> groupMessagesOf(String groupId) =>
      fakeGroupMessages[groupId] ?? const [];

  @override
  NearbyGroup createGroup({
    String name = '',
    List<String> memberIds = const [],
  }) {
    final members = <NearbyGroupMember>[];
    for (final id in memberIds) {
      for (final d in fakeDevices) {
        if (d.id == id) {
          members.add(
            NearbyGroupMember(
              id: d.id,
              name: d.name,
              platform: d.platform,
              ip: d.ip,
              port: d.port,
            ),
          );
        }
      }
    }
    final group = NearbyGroup(
      id: 'g${fakeGroups.length + 1}',
      name: name.trim().isEmpty ? '群聊' : name.trim(),
      members: members,
    );
    fakeGroups.add(group);
    fakeGroupMessages.putIfAbsent(group.id, () => []);
    notifyListeners();
    return group;
  }

  @override
  Future<bool> sendGroupText(String groupId, String text) async {
    groupSentTexts.add(text);
    fakeGroupMessages.putIfAbsent(groupId, () => []).add(
      NearbyMessage(
        id: 'gm${groupSentTexts.length}',
        peerId: groupId,
        mine: true,
        kind: NearbyMessageKind.text,
        text: text,
        status: NearbyMessageStatus.sent,
        ts: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    notifyListeners();
    return true;
  }

  @override
  Future<bool> retryGroupMessage(String groupId, String messageId) async {
    groupRetried.add(messageId);
    return true;
  }

  @override
  Future<bool> canForwardMessage(NearbyMessage message) async => canForwardValue;

  @override
  Future<bool> forwardMessage(
    NearbyMessage message, {
    String peerId = '',
    String groupId = '',
  }) async {
    if (!forwardResult) return false;
    forwardedTargets.add(groupId.isNotEmpty ? 'g:$groupId' : 'p:$peerId');
    if (message.kind == NearbyMessageKind.text) {
      forwardedTexts.add(message.text);
    } else {
      forwardedFiles.add(message.filePath);
    }
    return true;
  }
}

void main() {
  Widget wrap(NearbyController controller, Widget home) {
    return ChangeNotifierProvider<NearbyController>.value(
      value: controller,
      child: MaterialApp(
        theme: buildAppTheme(
          brightness: Brightness.light,
          platform: TargetPlatform.linux,
        ),
        home: home,
      ),
    );
  }

  group('近聊列表页', () {
    testWidgets('没有设备时展示空状态与手动入口', (tester) async {
      final controller = _FakeNearby();
      addTearDown(controller.dispose);
      await tester.pumpWidget(wrap(controller, const NearbyScreen()));
      await tester.pump();

      expect(find.text('近聊快传'), findsOneWidget);
      expect(find.text('未在查找附近设备'), findsOneWidget);
      expect(find.text('点击右上角「查找」查找同一 Wi-Fi 下的设备'), findsOneWidget);
      expect(find.text('地址连接'), findsOneWidget);
      expect(find.byTooltip('查找'), findsOneWidget);
      expect(controller.searching, isFalse);
      // 二维码默认不占页面，收在右上角菜单弹框里。
      expect(find.text('192.168.1.5:42224'), findsNothing);
      expect(find.byType(QrImageView), findsNothing);
    });

    testWidgets('右上角按钮切换查找与取消查找，菜单不再有重新查找', (tester) async {
      final controller = _FakeNearby();
      addTearDown(controller.dispose);
      await tester.pumpWidget(wrap(controller, const NearbyScreen()));
      await tester.pump();

      expect(controller.searching, isFalse);
      await tester.tap(find.byTooltip('查找'));
      await tester.pump();
      expect(controller.searching, isTrue);
      expect(find.byTooltip('取消查找'), findsOneWidget);
      expect(find.text('正在查找附近设备…'), findsOneWidget);

      await tester.tap(find.byTooltip('取消查找'));
      await tester.pump();
      expect(controller.searching, isFalse);
      expect(find.byTooltip('查找'), findsOneWidget);
      expect(find.text('未在查找附近设备'), findsOneWidget);

      await tester.tap(find.byType(PopupMenuButton<String>));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('重新查找'), findsNothing);
      expect(find.text('二维码'), findsOneWidget);
      expect(find.text('地址连接'), findsWidgets);
      expect(find.text('扫一扫'), findsOneWidget);
    });

    testWidgets('右上角菜单打开二维码弹框', (tester) async {
      final controller = _FakeNearby();
      addTearDown(controller.dispose);
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(wrap(controller, const NearbyScreen()));
      await tester.pump();

      await tester.tap(find.byType(PopupMenuButton<String>));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.tap(find.text('二维码').last);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(tester.takeException(), isNull);
      expect(find.text('二维码'), findsOneWidget);
      expect(find.byType(QrImageView), findsOneWidget);
      expect(find.text('192.168.1.5:42224'), findsOneWidget);

      await tester.tap(find.text('关闭'));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(QrImageView), findsNothing);
      semantics.dispose();
    });

    testWidgets('桌面端扫一扫结果展示设备信息并可点聊天', (tester) async {
      final controller = _FakeNearby();
      addTearDown(controller.dispose);
      final raw = nearbyQrPayload(
        ip: '192.168.1.8',
        port: 42224,
        id: 'p1',
        name: '小明的电脑',
        platform: 'windows',
      );
      bool? result;
      await tester.pumpWidget(
        wrap(
          controller,
          _ScanResultHost(raw: raw, onResult: (v) => result = v),
        ),
      );
      await tester.pump();

      await tester.tap(find.text('打开结果'));
      await pumpUi(tester);
      expect(find.text('扫描结果'), findsOneWidget);
      expect(find.text('小明的电脑'), findsOneWidget);
      expect(find.text('Windows'), findsOneWidget);
      expect(find.text('192.168.1.8:42224'), findsOneWidget);
      expect(find.text('聊天'), findsOneWidget);

      await tester.tap(find.text('聊天'));
      await pumpUi(tester);
      expect(result, isTrue);
    });

    testWidgets('扫一扫非近聊内容只展示内容，不提供聊天', (tester) async {
      final controller = _FakeNearby();
      addTearDown(controller.dispose);
      bool? result;
      await tester.pumpWidget(
        wrap(
          controller,
          _ScanResultHost(
            raw: 'https://example.com/hello',
            onResult: (v) => result = v,
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.text('打开结果'));
      await pumpUi(tester);
      expect(find.text('扫描结果'), findsOneWidget);
      expect(find.text('https://example.com/hello'), findsOneWidget);
      expect(find.text('这不是近聊地址，无法发起聊天'), findsOneWidget);
      expect(find.text('聊天'), findsNothing);

      await tester.tap(find.text('关闭'));
      await pumpUi(tester);
      expect(result, isFalse);
    });

    testWidgets('扫一扫本机二维码不提供聊天', (tester) async {
      final controller = _FakeNearby();
      addTearDown(controller.dispose);
      final raw = nearbyQrPayload(
        ip: '192.168.1.5',
        port: defaultNearbyPort,
        id: 'self',
        name: '测试机',
        platform: 'linux',
      );
      await tester.pumpWidget(
        wrap(controller, _ScanResultHost(raw: raw, onResult: (_) {})),
      );
      await tester.pump();

      await tester.tap(find.text('打开结果'));
      await pumpUi(tester);
      expect(find.text('这是本机二维码，无需连接'), findsOneWidget);
      expect(find.text('聊天'), findsNothing);
    });

    testWidgets('设备按状态展示，点击已连接设备进入会话', (tester) async {
      final online = NearbyDevice(
        id: 'p1',
        name: '小明的电脑',
        platform: 'windows',
        ip: '192.168.1.8',
        port: 42224,
        lastConnectedAt: DateTime.now(),
        lastMessage: '刚才发的文件',
        lastMessageAt: DateTime.now(),
        link: NearbyLink.connected,
      );
      final recent = NearbyDevice(
        id: 'p2',
        name: '旧手机',
        platform: 'android',
        ip: '192.168.1.9',
        port: 42224,
        lastConnectedAt: DateTime.now().subtract(const Duration(minutes: 5)),
      );
      final controller = _FakeNearby(
        devices: [online, recent],
        messages: {
          'p1': [
            NearbyMessage(
              id: 'm1',
              peerId: 'p1',
              mine: false,
              kind: NearbyMessageKind.text,
              text: '刚才发的文件',
              status: NearbyMessageStatus.sent,
              ts: DateTime.now().millisecondsSinceEpoch,
            ),
          ],
        },
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(wrap(controller, const NearbyScreen()));
      await tester.pump();

      expect(find.text('已连接'), findsOneWidget);
      expect(find.text('刚才发的文件'), findsWidgets);
      expect(find.text('最近连接'), findsOneWidget);
      expect(find.text('旧手机'), findsOneWidget);
      expect(find.textContaining('上次连接'), findsOneWidget);

      await tester.tap(find.text('小明的电脑'));
      await tester.pumpAndSettle();
      expect(find.byType(NearbyChatScreen), findsOneWidget);
      expect(find.text('发消息…'), findsOneWidget);
      expect(controller.connectCalls, 0);
    });
  });

  group('群聊', () {
    testWidgets('可创建只有自己的群并进入会话发文字', (tester) async {
      final controller = _FakeNearby();
      addTearDown(controller.dispose);
      await tester.pumpWidget(wrap(controller, const NearbyScreen()));
      await tester.pump();

      expect(find.text('群聊'), findsOneWidget);
      expect(find.text('新建群聊'), findsOneWidget);
      await tester.tap(find.text('新建群聊'));
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('群聊名称'), findsOneWidget);
      expect(find.text('不选成员时只有自己，可直接给自己发文字和文件'), findsOneWidget);
      expect(find.text('创建'), findsOneWidget);

      await tester.tap(find.text('创建'));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(NearbyGroupChatScreen), findsOneWidget);
      expect(controller.fakeGroups.length, 1);
      expect(controller.fakeGroups.single.members, isEmpty);
      expect(find.text('1 人'), findsOneWidget);

      await tester.enterText(find.byType(TextField), '给自己');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.arrow_upward));
      await tester.pump();
      expect(controller.groupSentTexts, ['给自己']);
      expect(find.text('给自己'), findsOneWidget);
    });

    testWidgets('群聊页显示发送者与重试失败消息', (tester) async {
      final group = NearbyGroup(
        id: 'g1',
        name: '三人行',
        members: [
          NearbyGroupMember(id: 'p1', name: '小明的电脑'),
          NearbyGroupMember(id: 'p2', name: '旧手机'),
        ],
      );
      final controller = _FakeNearby(
        groups: [group],
        groupMessages: {
          'g1': [
            NearbyMessage(
              id: 'm1',
              peerId: 'g1',
              mine: false,
              kind: NearbyMessageKind.text,
              text: '大家好',
              senderId: 'p1',
              senderName: '小明的电脑',
              status: NearbyMessageStatus.sent,
              ts: DateTime.now().millisecondsSinceEpoch,
            ),
            NearbyMessage(
              id: 'm2',
              peerId: 'g1',
              mine: true,
              kind: NearbyMessageKind.text,
              text: '没发出去',
              senderId: 'self',
              senderName: '测试机',
              status: NearbyMessageStatus.failed,
              ts: DateTime.now().millisecondsSinceEpoch,
            ),
          ],
        },
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        wrap(controller, const NearbyGroupChatScreen(groupId: 'g1')),
      );
      await tester.pump();

      expect(find.text('三人行'), findsOneWidget);
      expect(find.text('3 人'), findsOneWidget);
      expect(find.text('小明的电脑'), findsOneWidget);
      expect(find.text('大家好'), findsOneWidget);
      expect(find.text('部分未送达，点击重试'), findsOneWidget);

      await tester.tap(find.text('部分未送达，点击重试'));
      await tester.pump();
      expect(controller.groupRetried, ['m2']);
    });
  });

  group('消息操作', () {
    testWidgets('文字消息可复制全文并转发到其他设备', (tester) async {
      final current = NearbyDevice(
        id: 'p1',
        name: '小明的电脑',
        platform: 'windows',
        link: NearbyLink.connected,
      );
      final other = NearbyDevice(
        id: 'p2',
        name: '旧手机',
        platform: 'android',
        link: NearbyLink.connected,
      );
      final group = NearbyGroup(
        id: 'g1',
        name: '三人行',
        members: [NearbyGroupMember(id: 'p2', name: '旧手机')],
      );
      final controller = _FakeNearby(
        devices: [current, other],
        groups: [group],
        messages: {
          'p1': [
            NearbyMessage(
              id: 'm1',
              peerId: 'p1',
              mine: false,
              kind: NearbyMessageKind.text,
              text: '第一段 第二段 第三段',
              status: NearbyMessageStatus.sent,
              ts: DateTime.now().millisecondsSinceEpoch,
            ),
          ],
        },
      );
      addTearDown(controller.dispose);
      final writes = mockClipboardWrites();
      await tester.pumpWidget(
        wrap(controller, const NearbyChatScreen(peerId: 'p1')),
      );
      await tester.pump();

      await tester.longPress(find.text('第一段 第二段 第三段'));
      await pumpUi(tester);
      expect(find.text('复制全文'), findsOneWidget);
      expect(find.text('选择文字'), findsOneWidget);
      expect(find.text('分享'), findsOneWidget);
      expect(find.text('转发'), findsOneWidget);
      expect(find.text('复制路径'), findsNothing);

      await tester.tap(find.text('复制全文'));
      await pumpUi(tester);
      expect(writes, ['第一段 第二段 第三段']);
      expect(find.text('已复制'), findsOneWidget);

      await tester.longPress(find.text('第一段 第二段 第三段'));
      await pumpUi(tester);
      await tester.tap(find.text('转发'));
      await pumpUi(tester);
      expect(find.text('转发到'), findsOneWidget);
      expect(find.text('三人行 · 2 人'), findsOneWidget);
      expect(find.text('旧手机'), findsOneWidget);
      // 当前会话已从目标列表排除，只剩页面标题里的设备名。
      expect(find.text('小明的电脑'), findsOneWidget);

      await tester.tap(find.text('旧手机'));
      await pumpUi(tester);
      expect(controller.forwardedTargets, ['p:p2']);
      expect(controller.forwardedTexts, ['第一段 第二段 第三段']);
      expect(find.text('已转发到 旧手机'), findsOneWidget);
    });

    testWidgets('文字消息可选择部分文字复制', (tester) async {
      const fullText = 'alpha beta gamma';
      final device = NearbyDevice(
        id: 'p1',
        name: '小明的电脑',
        platform: 'windows',
        link: NearbyLink.connected,
      );
      final controller = _FakeNearby(
        devices: [device],
        messages: {
          'p1': [
            NearbyMessage(
              id: 'm1',
              peerId: 'p1',
              mine: false,
              kind: NearbyMessageKind.text,
              text: fullText,
              status: NearbyMessageStatus.sent,
              ts: DateTime.now().millisecondsSinceEpoch,
            ),
          ],
        },
      );
      addTearDown(controller.dispose);
      final writes = mockClipboardWrites();
      await tester.pumpWidget(
        wrap(controller, const NearbyChatScreen(peerId: 'p1')),
      );
      await tester.pump();

      await tester.longPress(find.text(fullText));
      await pumpUi(tester);
      await tester.tap(find.text('选择文字'));
      await pumpUi(tester);

      expect(find.byType(SelectableText), findsOneWidget);
      expect(find.text('拖选要复制的文字'), findsOneWidget);
      final copyButton = find.widgetWithText(FilledButton, '复制选中');
      expect(tester.widget<FilledButton>(copyButton).onPressed, isNull);

      final selectable = find.byType(SelectableText);
      final rect = tester.getRect(selectable);
      final gesture = await tester.startGesture(
        rect.topLeft + const Offset(2, 8),
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveTo(rect.topLeft + const Offset(30, 8));
      await gesture.up();
      await pumpUi(tester, times: 2);
      expect(tester.widget<FilledButton>(copyButton).onPressed, isNotNull);

      await tester.tap(copyButton);
      await pumpUi(tester);
      expect(writes, isNotEmpty);
      expect(fullText.contains(writes.last), isTrue);
      expect(writes.last, isNot(fullText));
      expect(find.byType(SelectableText), findsNothing);
      expect(find.text('已复制'), findsOneWidget);
    });

    testWidgets('文字消息可系统分享原文', (tester) async {
      const text = '分享这段文字';
      final device = NearbyDevice(
        id: 'p1',
        name: '小明的电脑',
        platform: 'windows',
        link: NearbyLink.connected,
      );
      final controller = _FakeNearby(
        devices: [device],
        messages: {
          'p1': [
            NearbyMessage(
              id: 'm1',
              peerId: 'p1',
              mine: false,
              kind: NearbyMessageKind.text,
              text: text,
              status: NearbyMessageStatus.sent,
              ts: DateTime.now().millisecondsSinceEpoch,
            ),
          ],
        },
      );
      addTearDown(controller.dispose);
      final calls = mockShareChannel();
      await tester.pumpWidget(
        wrap(controller, const NearbyChatScreen(peerId: 'p1')),
      );
      await tester.pump();

      await tester.longPress(find.text(text));
      await pumpUi(tester);
      await tester.tap(find.text('分享'));
      await pumpUi(tester);

      expect(calls.length, 1);
      expect(calls.single['text'], text);
      expect(find.text('分享失败'), findsNothing);
    });

    testWidgets('系统分享异常时提示分享失败', (tester) async {
      const text = '分享失败消息';
      final device = NearbyDevice(
        id: 'p1',
        name: '小明的电脑',
        platform: 'windows',
        link: NearbyLink.connected,
      );
      final controller = _FakeNearby(
        devices: [device],
        messages: {
          'p1': [
            NearbyMessage(
              id: 'm1',
              peerId: 'p1',
              mine: false,
              kind: NearbyMessageKind.text,
              text: text,
              status: NearbyMessageStatus.sent,
              ts: DateTime.now().millisecondsSinceEpoch,
            ),
          ],
        },
      );
      addTearDown(controller.dispose);
      mockShareChannel(fail: true);
      await tester.pumpWidget(
        wrap(controller, const NearbyChatScreen(peerId: 'p1')),
      );
      await tester.pump();

      await tester.longPress(find.text(text));
      await pumpUi(tester);
      await tester.tap(find.text('分享'));
      await pumpUi(tester);

      expect(find.text('分享失败'), findsOneWidget);
    });

    testWidgets('桌面端右键在点击位置弹出菜单且完整可见', (tester) async {
      final device = NearbyDevice(
        id: 'p1',
        name: '小明的电脑',
        platform: 'windows',
        link: NearbyLink.connected,
      );
      final now = DateTime.now().millisecondsSinceEpoch;
      final messages = [
        for (var i = 0; i < 6; i++)
          NearbyMessage(
            id: 'm$i',
            peerId: 'p1',
            mine: i.isOdd,
            kind: NearbyMessageKind.text,
            text: '右键第 $i 条',
            status: NearbyMessageStatus.sent,
            ts: now + i,
          ),
      ];
      final controller = _FakeNearby(
        devices: [device],
        messages: {'p1': messages},
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        wrap(controller, const NearbyChatScreen(peerId: 'p1')),
      );
      await tester.pump();

      final screen = tester.getRect(find.byType(MaterialApp));
      // 最早一条消息在列表最上方，右键后菜单应贴近点击点。
      final target = find.text('右键第 0 条');
      final tapPoint = tester.getTopLeft(target) + const Offset(6, 6);
      await tester.tapAt(
        tapPoint,
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await pumpUi(tester);

      expect(find.text('复制全文'), findsOneWidget);
      // 桌面端改为锚定浮层，不再显示标题。
      expect(find.text('消息操作'), findsNothing);
      final menuRect = tester.getRect(
        find
            .ancestor(
              of: find.text('复制全文'),
              matching: find.byType(Material),
            )
            .first,
      );
      expect(menuRect.left, greaterThanOrEqualTo(screen.left));
      expect(menuRect.top, greaterThanOrEqualTo(screen.top));
      expect(menuRect.right, lessThanOrEqualTo(screen.right));
      expect(menuRect.bottom, lessThanOrEqualTo(screen.bottom));
      expect((menuRect.top - tapPoint.dy).abs(), lessThan(24));
      expect((menuRect.left - tapPoint.dx).abs(), lessThan(200));
    });

    testWidgets('靠近底部右键时菜单仍完整在屏幕内', (tester) async {
      final device = NearbyDevice(
        id: 'p1',
        name: '小明的电脑',
        platform: 'windows',
        link: NearbyLink.connected,
      );
      final now = DateTime.now().millisecondsSinceEpoch;
      final controller = _FakeNearby(
        devices: [device],
        messages: {
          'p1': [
            NearbyMessage(
              id: 'm1',
              peerId: 'p1',
              mine: true,
              kind: NearbyMessageKind.text,
              text: '最底下一条消息',
              status: NearbyMessageStatus.sent,
              ts: now,
            ),
          ],
        },
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        wrap(controller, const NearbyChatScreen(peerId: 'p1')),
      );
      await tester.pump();

      final screen = tester.getRect(find.byType(MaterialApp));
      final target = find.text('最底下一条消息');
      final targetRect = tester.getRect(target);
      // 点在气泡右下角，尽量贴近屏幕右下。
      final tapPoint = targetRect.bottomRight - const Offset(4, 4);
      await tester.tapAt(
        tapPoint,
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await pumpUi(tester);

      expect(find.text('转发'), findsOneWidget);
      final menuRect = tester.getRect(
        find
            .ancestor(
              of: find.text('转发'),
              matching: find.byType(Material),
            )
            .first,
      );
      expect(menuRect.left, greaterThanOrEqualTo(screen.left));
      expect(menuRect.top, greaterThanOrEqualTo(screen.top));
      expect(menuRect.right, lessThanOrEqualTo(screen.right));
      expect(menuRect.bottom, lessThanOrEqualTo(screen.bottom));
    });

    testWidgets('已完成文件可复制路径，桌面端校验文件有效性', (tester) async {
      final dir = Directory.systemTemp.createTempSync(
        'deer-nearby-copypath-',
      );
      addTearDown(() {
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
      });
      final file = File('${dir.path}/报告.pdf')..writeAsStringSync('pdf');
      final device = NearbyDevice(
        id: 'p1',
        name: '小明的电脑',
        platform: 'windows',
        link: NearbyLink.connected,
      );
      final controller = _FakeNearby(
        devices: [device],
        messages: {
          'p1': [
            NearbyMessage(
              id: 'f1',
              peerId: 'p1',
              mine: true,
              kind: NearbyMessageKind.file,
              fileName: '报告.pdf',
              fileSize: 3,
              transferredBytes: 3,
              filePath: file.path,
              mime: 'application/pdf',
              status: NearbyMessageStatus.sent,
              ts: DateTime.now().millisecondsSinceEpoch,
            ),
          ],
        },
      );
      addTearDown(controller.dispose);
      final writes = mockClipboardWrites();
      await tester.pumpWidget(
        wrap(controller, const NearbyChatScreen(peerId: 'p1')),
      );
      await tester.pump();

      await tester.longPress(find.text('报告.pdf'));
      await pumpUi(tester);
      expect(find.text('转发'), findsOneWidget);
      expect(find.text('复制路径'), findsOneWidget);
      expect(find.text('复制全文'), findsNothing);
      expect(find.text('选择文字'), findsNothing);
      // Linux 的 share_plus 不支持文件分享，文件消息不显示分享入口。
      if (AppPlatform.isLinux) {
        expect(find.text('分享'), findsNothing);
      }

      await tester.tap(find.text('复制路径'));
      await pumpUi(tester);
      expect(writes, [file.path]);
      expect(find.text('路径已复制'), findsOneWidget);

      file.deleteSync();
      await tester.longPress(find.text('报告.pdf'));
      await pumpUi(tester);
      await tester.tap(find.text('复制路径'));
      await pumpUi(tester);
      expect(writes, [file.path]);
      expect(find.text('文件已不存在，无法复制路径'), findsOneWidget);
    });

    testWidgets('未完成的文件消息不显示操作菜单', (tester) async {
      final device = NearbyDevice(
        id: 'p1',
        name: '小明的电脑',
        platform: 'windows',
        link: NearbyLink.connected,
      );
      final controller = _FakeNearby(
        devices: [device],
        messages: {
          'p1': [
            NearbyMessage(
              id: 'f1',
              peerId: 'p1',
              mine: true,
              kind: NearbyMessageKind.file,
              fileName: '上传中.bin',
              fileSize: 10,
              transferredBytes: 3,
              filePath: '/tmp/uploading.bin',
              mime: 'application/octet-stream',
              status: NearbyMessageStatus.sending,
              ts: DateTime.now().millisecondsSinceEpoch,
            ),
          ],
        },
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        wrap(controller, const NearbyChatScreen(peerId: 'p1')),
      );
      await tester.pump();

      await tester.longPress(find.text('上传中.bin'));
      await pumpUi(tester);
      expect(find.text('转发'), findsNothing);
      expect(find.text('复制路径'), findsNothing);
      expect(find.text('消息操作'), findsNothing);
    });

    testWidgets('源文件缺失时不打开转发目标选择', (tester) async {
      final device = NearbyDevice(
        id: 'p1',
        name: '小明的电脑',
        platform: 'windows',
        link: NearbyLink.connected,
      );
      final controller = _FakeNearby(
        devices: [device],
        messages: {
          'p1': [
            NearbyMessage(
              id: 'f1',
              peerId: 'p1',
              mine: true,
              kind: NearbyMessageKind.file,
              fileName: '已删除.pdf',
              fileSize: 3,
              transferredBytes: 3,
              filePath: '/tmp/missing.pdf',
              mime: 'application/pdf',
              status: NearbyMessageStatus.sent,
              ts: DateTime.now().millisecondsSinceEpoch,
            ),
          ],
        },
      )..canForwardValue = false;
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        wrap(controller, const NearbyChatScreen(peerId: 'p1')),
      );
      await tester.pump();

      await tester.longPress(find.text('已删除.pdf'));
      await pumpUi(tester);
      await tester.tap(find.text('转发'));
      await pumpUi(tester);
      expect(find.text('文件已不存在，无法转发'), findsOneWidget);
      expect(find.text('转发到'), findsNothing);
      expect(controller.forwardedTargets, isEmpty);
    });

    testWidgets('没有可转发目标时提示', (tester) async {
      final current = NearbyDevice(
        id: 'p1',
        name: '小明的电脑',
        platform: 'windows',
        link: NearbyLink.connected,
      );
      final controller = _FakeNearby(
        devices: [current],
        messages: {
          'p1': [
            NearbyMessage(
              id: 'm1',
              peerId: 'p1',
              mine: false,
              kind: NearbyMessageKind.text,
              text: '只有自己',
              status: NearbyMessageStatus.sent,
              ts: DateTime.now().millisecondsSinceEpoch,
            ),
          ],
        },
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        wrap(controller, const NearbyChatScreen(peerId: 'p1')),
      );
      await tester.pump();

      await tester.longPress(find.text('只有自己'));
      await pumpUi(tester);
      await tester.tap(find.text('转发'));
      await pumpUi(tester);
      expect(find.text('暂无可转发的设备或群聊'), findsOneWidget);
      expect(find.text('转发到'), findsNothing);
    });

    testWidgets('群聊消息转发排除当前群并显示其他群与设备', (tester) async {
      final device = NearbyDevice(
        id: 'p1',
        name: '小明的电脑',
        platform: 'windows',
        link: NearbyLink.connected,
      );
      final current = NearbyGroup(
        id: 'g1',
        name: '三人行',
        members: [NearbyGroupMember(id: 'p1', name: '小明的电脑')],
      );
      final other = NearbyGroup(
        id: 'g2',
        name: '另一群',
        members: [NearbyGroupMember(id: 'p2', name: '旧手机')],
      );
      final controller = _FakeNearby(
        devices: [device],
        groups: [current, other],
        groupMessages: {
          'g1': [
            NearbyMessage(
              id: 'gm1',
              peerId: 'g1',
              mine: false,
              kind: NearbyMessageKind.text,
              text: '大家好',
              senderId: 'p1',
              senderName: '小明的电脑',
              status: NearbyMessageStatus.sent,
              ts: DateTime.now().millisecondsSinceEpoch,
            ),
          ],
        },
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        wrap(controller, const NearbyGroupChatScreen(groupId: 'g1')),
      );
      await tester.pump();

      await tester.longPress(find.text('大家好'));
      await pumpUi(tester);
      await tester.tap(find.text('转发'));
      await pumpUi(tester);
      expect(find.text('转发到'), findsOneWidget);
      expect(find.text('另一群 · 2 人'), findsOneWidget);
      // 设备作为目标出现，同时群里那条消息的发送者也叫这个名字。
      expect(find.text('小明的电脑'), findsNWidgets(2));
      // 当前群只出现在页面标题里，不在转发目标列表中。
      expect(find.text('三人行'), findsOneWidget);

      await tester.tap(find.text('另一群 · 2 人'));
      await pumpUi(tester);
      expect(controller.forwardedTargets, ['g:g2']);
      expect(controller.forwardedTexts, ['大家好']);
      expect(find.text('已转发到 另一群'), findsOneWidget);
    });
  });

  group('近聊会话页', () {
    testWidgets('展示消息、断开提示与发送文字', (tester) async {
      final device = NearbyDevice(
        id: 'p1',
        name: '小明的电脑',
        platform: 'windows',
        link: NearbyLink.disconnected,
      );
      final controller = _FakeNearby(
        devices: [device],
        messages: {
          'p1': [
            NearbyMessage(
              id: 'm1',
              peerId: 'p1',
              mine: false,
              kind: NearbyMessageKind.text,
              text: '在吗',
              status: NearbyMessageStatus.sent,
              ts: DateTime.now().millisecondsSinceEpoch,
            ),
            NearbyMessage(
              id: 'm2',
              peerId: 'p1',
              mine: true,
              kind: NearbyMessageKind.text,
              text: '发送失败的消息',
              status: NearbyMessageStatus.failed,
              ts: DateTime.now().millisecondsSinceEpoch,
            ),
          ],
        },
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        wrap(controller, const NearbyChatScreen(peerId: 'p1')),
      );
      await tester.pump();

      expect(find.text('小明的电脑'), findsOneWidget);
      expect(find.text('在吗'), findsOneWidget);
      expect(find.text('发送失败的消息'), findsOneWidget);
      expect(find.text('连接已断开'), findsOneWidget);
      expect(find.text('重连'), findsOneWidget);
      expect(find.text('发送失败，点击重试'), findsOneWidget);

      // 点重连会发起一次连接。
      await tester.tap(find.text('重连'));
      await tester.pump();
      expect(controller.connectCalls, 1);
      expect(find.text('连接已断开'), findsNothing);

      // 点失败的消息触发重试。
      await tester.tap(find.text('发送失败，点击重试'));
      await tester.pump();
      expect(controller.retried, ['m2']);

      // 输入并发送文字。
      await tester.enterText(find.byType(TextField), '你好');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.arrow_upward));
      await tester.pump();
      expect(controller.sentTexts, ['你好']);
      expect(find.text('你好'), findsOneWidget);
    });

    testWidgets('桌面端回车发送，Shift+回车换行', (tester) async {
      final device = NearbyDevice(
        id: 'p1',
        name: '小明的电脑',
        platform: 'windows',
        link: NearbyLink.connected,
      );
      final controller = _FakeNearby(devices: [device]);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        wrap(controller, const NearbyChatScreen(peerId: 'p1')),
      );
      await tester.pump();

      final field = find.byType(TextField);
      await tester.enterText(field, '回车发送');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(controller.sentTexts, ['回车发送']);

      await tester.enterText(field, '第一行');
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      // 测试环境不会走系统输入法插入换行，这里只确认 Shift+回车不会发送。
      expect(controller.sentTexts, ['回车发送']);

      // 输入法组词中按回车确认候选，不发送消息。
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'nihao',
          selection: TextSelection.collapsed(offset: 5),
          composing: TextRange(start: 0, end: 5),
        ),
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(controller.sentTexts, ['回车发送']);
    });

    testWidgets('已连接时不显示断开横幅', (tester) async {
      final device = NearbyDevice(
        id: 'p1',
        name: '小明的电脑',
        platform: 'windows',
        link: NearbyLink.connected,
      );
      final controller = _FakeNearby(devices: [device]);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        wrap(controller, const NearbyChatScreen(peerId: 'p1')),
      );
      await tester.pump();

      expect(find.text('连接已断开'), findsNothing);
      expect(find.text('重连'), findsNothing);
    });
  });
}
