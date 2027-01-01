import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:deer/core/paths.dart';
import 'package:deer/nearby/nearby_controller.dart';
import 'package:deer/nearby/nearby_models.dart';
import 'package:deer/state/rss_controller.dart';
import 'package:deer/ui/adaptive.dart';
import 'package:deer/ui/screens/nearby_chat_screen.dart';
import 'package:deer/ui/screens/nearby_files_screen.dart';
import 'package:deer/ui/screens/nearby_group_chat_screen.dart';
import 'package:deer/ui/screens/nearby_info_dialogs.dart';
import 'package:deer/ui/screens/nearby_screen.dart';
import 'package:deer/ui/screens/nearby_share_sheet.dart';
import 'package:deer/ui/screens/fullscreen_image_viewer.dart';
import 'package:deer/ui/theme.dart';
import 'package:deer/ui/widgets/about_links.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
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

class _JoinGroupHost extends StatelessWidget {
  final String raw;
  final NearbyTarget target;
  final ValueChanged<String?> onResult;

  const _JoinGroupHost({
    required this.raw,
    required this.target,
    required this.onResult,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: TextButton(
          onPressed: () async {
            final controller = Provider.of<NearbyController>(
              context,
              listen: false,
            );
            final result = await showNearbyGroupJoinDialog(
              context,
              controller,
              raw,
              target,
            );
            onResult(result);
          },
          child: const Text('打开发起加入'),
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
  final List<List<String>> droppedPeerFiles = [];
  final List<List<String>> droppedGroupFiles = [];
  final Map<String, double> fakeSpeeds = {};
  bool canForwardValue = true;
  bool forwardResult = true;
  bool connectShouldFail = false;
  int connectCalls = 0;
  bool visible = false;
  int pageDepth = 0;
  bool enabledState = true;
  final List<String> joinCalls = [];
  Future<NearbyGroupJoinResult> Function(String raw)? onJoinGroup;
  NearbyGroupJoinResult joinResult = const NearbyGroupJoinResult.failure(
    NearbyGroupJoinError.notFound,
  );

  @override
  bool get pageVisible => pageDepth > 0;

  @override
  void enterNearby() {
    pageDepth++;
    visible = true;
  }

  @override
  void leaveNearby() {
    if (pageDepth <= 0) return;
    pageDepth--;
    if (pageDepth == 0) visible = false;
  }

  @override
  bool get enabled => enabledState;

  @override
  Future<void> setEnabled(bool value) async {
    enabledState = value;
    if (!value) {
      for (final d in fakeDevices) {
        if (d.link != NearbyLink.disconnected) {
          d.link = NearbyLink.disconnected;
        }
      }
    }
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
    if (!enabledState) return null;
    connectCalls++;
    if (connectShouldFail) {
      device.link = NearbyLink.disconnected;
      notifyListeners();
      return null;
    }
    device.link = NearbyLink.connected;
    notifyListeners();
    return device.id;
  }

  @override
  Future<String?> reconnectDevice(String peerId) async {
    final device = this.device(peerId);
    if (device == null) return null;
    if (device.isConnected) return peerId;
    return connectDevice(device);
  }

  @override
  String groupQrPayload(String groupId) {
    final g = group(groupId);
    if (g == null) return '';
    return nearbyGroupQrPayload(
      ip: lanIp,
      port: port,
      id: 'self',
      name: '测试机',
      platform: 'linux',
      groupId: g.id,
      groupName: g.displayName,
    );
  }

  @override
  Future<NearbyGroupJoinResult> joinGroupByQr(String raw) async {
    joinCalls.add(raw);
    final handler = onJoinGroup;
    if (handler != null) return handler(raw);
    return joinResult;
  }

  @override
  Future<bool> sendText(String peerId, String text) async {
    sentTexts.add(text);
    fakeMessages
        .putIfAbsent(peerId, () => [])
        .add(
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
  double? transferSpeedFor(String messageId) => fakeSpeeds[messageId];

  void setTransferSpeed(String messageId, double? speed) {
    if (speed == null) {
      fakeSpeeds.remove(messageId);
    } else {
      fakeSpeeds[messageId] = speed;
    }
    notifyListeners();
  }

  @override
  Future<int> sendFiles(String peerId, List<String> paths) async {
    droppedPeerFiles.add(List.of(paths));
    return paths.length;
  }

  @override
  Future<int> sendGroupFiles(String groupId, List<String> paths) async {
    droppedGroupFiles.add(List.of(paths));
    return paths.length;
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
  void renameGroup(String groupId, String name) {
    final group = this.group(groupId);
    if (group == null) return;
    final trimmed = name.trim();
    group.name = trimmed.isEmpty ? '群聊' : trimmed;
    notifyListeners();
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
    fakeGroupMessages
        .putIfAbsent(groupId, () => [])
        .add(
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
  Future<bool> canForwardMessage(NearbyMessage message) async =>
      canForwardValue;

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

  @override
  Future<List<NearbyManagedFile>> nearbyManagedFiles() async => const [];

  @override
  Future<NearbyFileDeleteResult> deleteNearbyFiles(
    Iterable<String> filePaths,
  ) async => NearbyFileDeleteResult(skipped: filePaths.length);
}

class _AttachmentPickHost extends StatefulWidget {
  final Future<List<String>> Function(bool imageOnly) pickPaths;
  final List<List<String>> sent;
  final bool mobile;
  final String? temporaryDir;
  final int? maxMobileFileSize;

  const _AttachmentPickHost({
    required this.pickPaths,
    required this.sent,
    this.mobile = false,
    this.temporaryDir,
    this.maxMobileFileSize,
  });

  @override
  State<_AttachmentPickHost> createState() => _AttachmentPickHostState();
}

class _AttachmentPickHostState extends State<_AttachmentPickHost> {
  final TextEditingController _input = TextEditingController();
  bool _busy = false;
  bool _reading = false;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await pickNearbyAttachments(
        context,
        (paths) async {
          widget.sent.add(List.of(paths));
          return paths.length;
        },
        pickPaths: widget.pickPaths,
        onReadingChanged: (value) {
          if (mounted) setState(() => _reading = value);
        },
        mobile: widget.mobile,
        temporaryDir: widget.temporaryDir,
        maxMobileFileSize: widget.maxMobileFileSize ?? nearbyMobileMaxFileSize,
      );
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _reading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: NearbyComposer(
        controller: _input,
        busy: _busy,
        reading: _reading,
        onPick: _pick,
        onSend: () {},
      ),
    );
  }
}

void main() {
  Widget wrap(NearbyController controller, Widget home, {RssController? rss}) {
    final app = MaterialApp(
      theme: buildAppTheme(
        brightness: Brightness.light,
        platform: TargetPlatform.linux,
      ),
      home: home,
    );
    if (rss == null) {
      return ChangeNotifierProvider<NearbyController>.value(
        value: controller,
        child: app,
      );
    }
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<NearbyController>.value(value: controller),
        ChangeNotifierProvider<RssController>.value(value: rss),
      ],
      child: app,
    );
  }

  test('附件选项：移动端包含拍照发送，桌面端不包含', () {
    final mobile = nearbyAttachmentChoices(mobile: true);
    expect(mobile.map((e) => e.value), ['camera', 'image', 'file']);
    expect(mobile.first.labelKey, 'nearby.take_photo_send');

    final desktop = nearbyAttachmentChoices(mobile: false);
    expect(desktop.map((e) => e.value), ['image', 'file']);
  });

  testWidgets('拍照发送把照片路径交给发送回调', (tester) async {
    final sent = <List<String>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => sendNearbyCameraPhoto(context, (paths) async {
                sent.add(List.of(paths));
                return paths.length;
              }, takePhoto: () async => '/tmp/photo.jpg'),
              child: const Text('拍照发送测试'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('拍照发送测试'));
    await tester.pump();
    await tester.pump();
    expect(sent, [
      ['/tmp/photo.jpg'],
    ]);
  });

  testWidgets('拍照失败时提示无法拍照', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => sendNearbyCameraPhoto(
                context,
                (paths) async => paths.length,
                takePhoto: () async => throw Exception('没有相机权限'),
              ),
              child: const Text('拍照失败测试'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('拍照失败测试'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('无法拍照'), findsOneWidget);
  });

  group('近聊列表页', () {
    testWidgets('默认开启连接开关，没有设备时展示查找中空状态与手动入口', (tester) async {
      final controller = _FakeNearby();
      addTearDown(controller.dispose);
      await tester.pumpWidget(wrap(controller, const NearbyScreen()));
      await tester.pump();

      expect(find.text('近聊快传'), findsOneWidget);
      expect(find.text('正在查找附近设备…'), findsOneWidget);
      expect(find.textContaining('请确认双方都打开 deer 且网络互通'), findsOneWidget);
      expect(find.text('地址连接'), findsOneWidget);
      expect(find.byTooltip('关闭近聊连接'), findsOneWidget);
      expect(find.byIcon(Icons.wifi), findsWidgets);
      expect(controller.enabled, isTrue);
      // 二维码默认不占页面，收在右上角菜单弹框里。
      expect(find.text('192.168.1.5:42224'), findsNothing);
      expect(find.byType(QrImageView), findsNothing);
    });

    testWidgets('右上角开关可明确关闭与重新开启连接', (tester) async {
      final controller = _FakeNearby();
      addTearDown(controller.dispose);
      await tester.pumpWidget(wrap(controller, const NearbyScreen()));
      await tester.pump();

      expect(controller.enabled, isTrue);
      expect(find.byIcon(Icons.wifi), findsWidgets);
      await tester.tap(find.byTooltip('关闭近聊连接'));
      await tester.pump();
      expect(controller.enabled, isFalse);
      expect(find.byIcon(Icons.wifi_off), findsNWidgets(2));
      expect(find.byTooltip('开启近聊连接'), findsOneWidget);
      expect(find.text('近聊连接已关闭'), findsOneWidget);
      expect(find.text('开启后才能在局域网内被发现和连接'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, '开启近聊连接'));
      await tester.pump();
      expect(controller.enabled, isTrue);
      expect(find.byIcon(Icons.wifi), findsWidgets);
      expect(find.byTooltip('关闭近聊连接'), findsOneWidget);
      expect(find.text('正在查找附近设备…'), findsOneWidget);

      await tester.tap(find.byType(PopupMenuButton<String>));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('重新查找'), findsNothing);
      expect(find.text('二维码'), findsOneWidget);
      expect(find.text('地址连接'), findsWidgets);
      expect(find.text('扫一扫'), findsOneWidget);
      expect(find.text('清理缓存'), findsOneWidget);
      expect(find.text('关于'), findsOneWidget);
    });

    testWidgets('开启连接进入会话再返回，列表与聊天页都保持在近聊模块内', (tester) async {
      final controller = _FakeNearby(
        devices: [
          NearbyDevice(
            id: 'p1',
            name: '小明的电脑',
            platform: 'windows',
            ip: '192.168.1.8',
            port: 42224,
            lastConnectedAt: DateTime.now(),
            link: NearbyLink.connected,
          ),
        ],
        messages: {
          'p1': [
            NearbyMessage(
              id: 'm1',
              peerId: 'p1',
              mine: false,
              kind: NearbyMessageKind.text,
              text: '历史消息',
              status: NearbyMessageStatus.sent,
              ts: DateTime.now().millisecondsSinceEpoch,
            ),
          ],
        },
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(wrap(controller, const NearbyScreen()));
      await tester.pump();

      expect(controller.pageVisible, isTrue);
      expect(controller.enabled, isTrue);

      await tester.tap(find.text('小明的电脑'));
      await tester.pumpAndSettle();
      expect(find.byType(NearbyChatScreen), findsOneWidget);
      // 进入会话后近聊模块仍然可见，开关保持开启。
      expect(controller.pageVisible, isTrue);
      expect(controller.enabled, isTrue);

      Navigator.of(tester.element(find.byType(NearbyChatScreen))).pop();
      await tester.pumpAndSettle();

      expect(controller.pageVisible, isTrue);
      expect(controller.enabled, isTrue);
      expect(find.byIcon(Icons.wifi), findsOneWidget);
      expect(find.byTooltip('关闭近聊连接'), findsOneWidget);
    });

    testWidgets('关闭开关后隐藏附近设备但保留最近连接，开启后恢复', (tester) async {
      final now = DateTime.now();
      final controller = _FakeNearby(
        devices: [
          NearbyDevice(
            id: 'near',
            name: '附近新设备',
            platform: 'android',
            ip: '192.168.1.20',
            port: 42224,
            seenAt: now,
          ),
          NearbyDevice(
            id: 'old',
            name: '最近旧设备',
            platform: 'windows',
            ip: '192.168.1.9',
            port: 42224,
            lastConnectedAt: now.subtract(const Duration(minutes: 5)),
          ),
        ],
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(wrap(controller, const NearbyScreen()));
      await tester.pump();
      expect(find.text('在附近'), findsWidgets);
      expect(find.text('附近新设备'), findsOneWidget);

      await tester.tap(find.byTooltip('关闭近聊连接'));
      await tester.pump();
      expect(find.text('在附近'), findsNothing);
      expect(find.text('附近新设备'), findsNothing);
      expect(find.text('最近旧设备'), findsOneWidget);
      expect(find.text('近聊连接已关闭'), findsOneWidget);
      expect(find.widgetWithText(TextButton, '开启近聊连接'), findsOneWidget);

      await tester.tap(find.widgetWithText(TextButton, '开启近聊连接'));
      await tester.pump();
      expect(find.text('在附近'), findsWidgets);
      expect(find.text('附近新设备'), findsOneWidget);
    });

    testWidgets('开关关闭时点击有历史设备会进入会话并显示开启入口', (tester) async {
      final controller = _FakeNearby(
        devices: [
          NearbyDevice(
            id: 'p1',
            name: '小明的电脑',
            platform: 'windows',
            ip: '192.168.1.8',
            port: 42224,
            lastConnectedAt: DateTime.now(),
            link: NearbyLink.disconnected,
          ),
        ],
        messages: {
          'p1': [
            NearbyMessage(
              id: 'm1',
              peerId: 'p1',
              mine: false,
              kind: NearbyMessageKind.text,
              text: '历史消息',
              status: NearbyMessageStatus.sent,
              ts: DateTime.now().millisecondsSinceEpoch,
            ),
          ],
        },
      );
      controller.enabledState = false;
      addTearDown(controller.dispose);
      await tester.pumpWidget(wrap(controller, const NearbyScreen()));
      await tester.pump();

      await tester.tap(find.text('小明的电脑'));
      await tester.pumpAndSettle();
      expect(find.byType(NearbyChatScreen), findsOneWidget);
      expect(find.text('近聊连接已关闭'), findsOneWidget);
      expect(find.text('开启并重连'), findsOneWidget);

      await tester.tap(find.text('开启并重连'));
      await tester.pump();
      expect(controller.enabled, isTrue);
    });

    testWidgets('右上角菜单可进入清理缓存页', (tester) async {
      final controller = _FakeNearby();
      addTearDown(controller.dispose);
      await tester.pumpWidget(wrap(controller, const NearbyScreen()));
      await tester.pump();

      await tester.tap(find.byType(PopupMenuButton<String>));
      await pumpUi(tester);
      await tester.tap(find.text('清理缓存'));
      await pumpUi(tester);

      expect(find.byType(NearbyFilesScreen), findsOneWidget);
      expect(find.text('清理缓存'), findsOneWidget);
      expect(find.text('暂无缓存文件'), findsOneWidget);
    });

    testWidgets('右上角菜单打开关于弹框并展示说明与关于卡片', (tester) async {
      final controller = _FakeNearby();
      addTearDown(controller.dispose);
      final dir = Directory.systemTemp.createTempSync('deer_nearby_about');
      addTearDown(() => dir.deleteSync(recursive: true));
      final rss = RssController(AppPaths()..dataDir = dir.path);
      addTearDown(rss.dispose);

      await tester.pumpWidget(wrap(controller, const NearbyScreen(), rss: rss));
      await tester.pump();

      await tester.tap(find.byType(PopupMenuButton<String>));
      await pumpUi(tester);
      await tester.tap(find.text('关于'));
      await pumpUi(tester);

      expect(find.text('关于近聊快传'), findsOneWidget);
      expect(find.text('局域网内互传文字、图片和文件'), findsOneWidget);
      expect(find.textContaining('连接开关开启时'), findsOneWidget);
      expect(find.textContaining('地址连接'), findsWidgets);
      expect(find.textContaining('不经过服务器'), findsOneWidget);
      expect(find.byType(AboutDeerCard), findsOneWidget);
      expect(find.text('关于 deer'), findsOneWidget);

      await tester.tap(find.byTooltip('关闭'));
      await pumpUi(tester);
      expect(find.text('关于近聊快传'), findsNothing);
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
      // 关闭按钮换成保存：点遮罩即可关闭。
      expect(find.text('保存二维码'), findsOneWidget);
      expect(find.text('关闭'), findsNothing);

      await tester.tapAt(const Offset(4, 4));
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

    testWidgets('断开但有历史的设备可直接进入查看记录，并自动尝试连接一次', (tester) async {
      final device = NearbyDevice(
        id: 'p1',
        name: '旧手机',
        platform: 'android',
        ip: '192.168.1.9',
        port: 42224,
        lastConnectedAt: DateTime.now().subtract(const Duration(minutes: 5)),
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
              text: '断开前的历史消息',
              status: NearbyMessageStatus.sent,
              ts: DateTime.now().millisecondsSinceEpoch,
            ),
          ],
        },
      )..connectShouldFail = true;
      addTearDown(controller.dispose);
      await tester.pumpWidget(wrap(controller, const NearbyScreen()));
      await tester.pump();

      await tester.tap(find.text('旧手机'));
      await tester.pumpAndSettle();
      expect(controller.connectCalls, 1);
      expect(find.byType(NearbyChatScreen), findsOneWidget);
      expect(find.text('断开前的历史消息'), findsOneWidget);
      expect(find.text('连接已断开'), findsOneWidget);
      expect(find.text('连接已断开，重连后可发送'), findsOneWidget);
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.enabled, isFalse);
      final attach = tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.add_rounded),
      );
      expect(attach.onPressed, isNull);
    });

    testWidgets('有历史的断开设备进入时连接成功会自动恢复发送', (tester) async {
      final device = NearbyDevice(
        id: 'p1',
        name: '旧手机',
        platform: 'android',
        ip: '192.168.1.9',
        port: 42224,
        lastConnectedAt: DateTime.now().subtract(const Duration(minutes: 5)),
      );
      final controller = _FakeNearby(devices: [device]);
      addTearDown(controller.dispose);
      await tester.pumpWidget(wrap(controller, const NearbyScreen()));
      await tester.pump();

      await tester.tap(find.text('旧手机'));
      await tester.pumpAndSettle();
      expect(controller.connectCalls, 1);
      expect(find.byType(NearbyChatScreen), findsOneWidget);
      expect(find.text('连接已断开'), findsNothing);
      expect(find.text('发消息…'), findsWidgets);
      expect(tester.widget<TextField>(find.byType(TextField)).enabled, isTrue);
    });

    testWidgets('附近没有历史的新设备连接失败仍提示且不进入会话', (tester) async {
      final device = NearbyDevice(
        id: 'new',
        name: '新设备',
        platform: 'android',
        ip: '192.168.1.20',
        port: 42224,
        seenAt: DateTime.now(),
      );
      final controller = _FakeNearby(devices: [device])
        ..connectShouldFail = true;
      addTearDown(controller.dispose);
      await tester.pumpWidget(wrap(controller, const NearbyScreen()));
      await tester.pump();

      await tester.tap(find.text('新设备'));
      await pumpUi(tester);
      expect(controller.connectCalls, 1);
      expect(find.byType(NearbyChatScreen), findsNothing);
      expect(find.text('连不上：对方未打开应用，或双方网络不通'), findsOneWidget);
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
      await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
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
      // 全部成员失败时仍显示通用的失败重试文案。
      expect(find.text('发送失败，点击重试'), findsOneWidget);

      await tester.tap(find.text('发送失败，点击重试'));
      await tester.pump();
      expect(controller.groupRetried, ['m2']);
    });

    testWidgets('群聊部分成员未送达时提示“部分未送达”', (tester) async {
      final partial = NearbyMessage(
        id: 'm3',
        peerId: 'g1',
        mine: true,
        kind: NearbyMessageKind.text,
        text: '只到了一半',
        senderId: 'self',
        senderName: '测试机',
        status: NearbyMessageStatus.failed,
        groupDelivery: {
          'p1': NearbyMessageStatus.sent,
          'p2': NearbyMessageStatus.failed,
        },
        ts: DateTime.now().millisecondsSinceEpoch,
      );
      final controller = _FakeNearby(
        groups: [
          NearbyGroup(
            id: 'g1',
            name: '三人行',
            members: [
              NearbyGroupMember(id: 'p1', name: '小明的电脑'),
              NearbyGroupMember(id: 'p2', name: '旧手机'),
            ],
          ),
        ],
        groupMessages: {
          'g1': [partial],
        },
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        wrap(controller, const NearbyGroupChatScreen(groupId: 'g1')),
      );
      await tester.pump();

      expect(find.text('部分未送达，点击重试'), findsOneWidget);
    });

    testWidgets('群聊关于弹框展示成员信息与地址', (tester) async {
      final peer = NearbyDevice(
        id: 'p1',
        name: '小明的电脑',
        platform: 'windows',
        ip: '192.168.1.8',
        port: 42224,
        link: NearbyLink.connected,
      );
      final group = NearbyGroup(
        id: 'g1',
        name: '三人行',
        members: [
          NearbyGroupMember(
            id: 'p1',
            name: '小明的电脑',
            platform: 'windows',
            ip: '192.168.1.8',
            port: 42224,
          ),
          NearbyGroupMember(
            id: 'p2',
            name: '旧手机',
            platform: 'android',
            ip: '192.168.1.9',
            port: 42224,
          ),
        ],
      );
      final controller = _FakeNearby(devices: [peer], groups: [group]);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        wrap(controller, const NearbyGroupChatScreen(groupId: 'g1')),
      );
      await tester.pump();

      await tester.tap(find.byType(PopupMenuButton<String>));
      await pumpUi(tester);
      expect(find.text('关于'), findsOneWidget);
      expect(find.text('清空'), findsOneWidget);
      expect(find.text('删除'), findsOneWidget);
      await tester.tap(find.text('关于'));
      await pumpUi(tester);

      expect(find.text('群聊信息'), findsOneWidget);
      expect(find.text('三人行'), findsWidgets);
      expect(find.text('3 人'), findsNWidgets(2));
      expect(find.text('我（本机）'), findsOneWidget);
      expect(find.text('测试机'), findsOneWidget);
      expect(find.textContaining('192.168.1.5:42224'), findsOneWidget);
      expect(find.text('小明的电脑'), findsWidgets);
      expect(find.textContaining('192.168.1.8:42224'), findsOneWidget);
      expect(find.text('旧手机'), findsOneWidget);
      expect(find.textContaining('192.168.1.9:42224'), findsOneWidget);
      expect(find.text('已连接'), findsOneWidget);
      expect(find.text('未连接'), findsOneWidget);
      // 状态移到名称行：与成员名垂直居中对齐，地址行独占整行宽度。
      final dialogName = find.descendant(
        of: find.byType(Dialog),
        matching: find.text('小明的电脑'),
      );
      expect(dialogName, findsOneWidget);
      expect(
        tester.getCenter(dialogName).dy,
        tester.getCenter(find.text('已连接')).dy,
      );

      await tester.tap(find.text('关闭'));
      await pumpUi(tester);
      expect(find.text('群聊信息'), findsNothing);
    });

    testWidgets('群聊菜单可修改群名', (tester) async {
      final group = NearbyGroup(id: 'g1', name: '旧名字');
      final controller = _FakeNearby(groups: [group]);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        wrap(controller, const NearbyGroupChatScreen(groupId: 'g1')),
      );
      await tester.pump();

      await tester.tap(find.byType(PopupMenuButton<String>));
      await pumpUi(tester);
      await tester.tap(find.text('修改群名'));
      await pumpUi(tester);
      expect(find.text('群聊名称'), findsWidgets);

      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        '新群名',
      );
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('确定'),
        ),
      );
      await pumpUi(tester);

      expect(controller.group('g1')?.name, '新群名');
      expect(find.text('新群名'), findsOneWidget);
    });

    testWidgets('群聊成员很多时关于弹框可滚动并显示滚动条', (tester) async {
      final group = NearbyGroup(
        id: 'g1',
        name: '大群',
        members: [
          for (var i = 0; i < 16; i++)
            NearbyGroupMember(
              id: 'p$i',
              name: '成员$i',
              platform: 'android',
              ip: '192.168.1.${10 + i}',
              port: 42224,
            ),
        ],
      );
      final controller = _FakeNearby(groups: [group]);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        wrap(controller, const NearbyGroupChatScreen(groupId: 'g1')),
      );
      await tester.pump();

      await tester.tap(find.byType(PopupMenuButton<String>));
      await pumpUi(tester);
      await tester.tap(find.text('关于'));
      await pumpUi(tester);

      final dialogScrollbar = find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(Scrollbar),
      );
      expect(dialogScrollbar, findsOneWidget);
      expect(tester.widget<Scrollbar>(dialogScrollbar).thumbVisibility, isTrue);

      final scrollView = find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(SingleChildScrollView),
      );
      expect(scrollView, findsOneWidget);
      final scrollable = find.descendant(
        of: scrollView,
        matching: find.byType(Scrollable),
      );
      final position = tester.state<ScrollableState>(scrollable).position;
      expect(position.maxScrollExtent, greaterThan(0));

      await tester.drag(scrollable, const Offset(0, -240));
      await pumpUi(tester);
      expect(position.pixels, greaterThan(0));

      await tester.tap(find.text('关闭'));
      await pumpUi(tester);
      expect(find.text('群聊信息'), findsNothing);
    });

    testWidgets('群聊页可打开邀请二维码弹框', (tester) async {
      final group = NearbyGroup(
        id: 'g1',
        name: '扫码群',
        members: [NearbyGroupMember(id: 'p1', name: '小明的电脑')],
      );
      final controller = _FakeNearby(groups: [group]);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        wrap(controller, const NearbyGroupChatScreen(groupId: 'g1')),
      );
      await tester.pump();

      expect(find.byTooltip('邀请成员'), findsOneWidget);
      await tester.tap(find.byTooltip('邀请成员'));
      await pumpUi(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('邀请加入群聊'), findsOneWidget);
      expect(find.text('扫码群'), findsWidgets);
      expect(find.text('2 人'), findsWidgets);
      expect(find.byType(QrImageView), findsOneWidget);
      expect(find.textContaining('扫一扫'), findsOneWidget);
      expect(find.text('保存二维码'), findsOneWidget);

      // 弹框不再提供「关闭」，点遮罩关闭。
      await tester.tapAt(const Offset(4, 4));
      await pumpUi(tester);
      expect(find.text('邀请加入群聊'), findsNothing);
      expect(find.byType(QrImageView), findsNothing);
    });

    testWidgets('扫码群二维码确认加入时显示加载态，成功后返回群 ID', (tester) async {
      final controller = _FakeNearby();
      addTearDown(controller.dispose);
      final completer = Completer<NearbyGroupJoinResult>();
      controller.onJoinGroup = (_) => completer.future;
      final raw = nearbyGroupQrPayload(
        ip: '192.168.1.8',
        port: 42224,
        id: 'p1',
        name: '小明的电脑',
        platform: 'windows',
        groupId: 'g_new',
        groupName: '扫码群',
      );
      final target = parseNearbyTarget(raw)!;
      String? result;
      await tester.pumpWidget(
        wrap(
          controller,
          _JoinGroupHost(raw: raw, target: target, onResult: (v) => result = v),
        ),
      );
      await tester.pump();

      await tester.tap(find.text('打开发起加入'));
      await pumpUi(tester);
      expect(find.text('加入群聊'), findsNWidgets(2));
      expect(find.text('扫码群'), findsOneWidget);
      expect(find.text('邀请人：小明的电脑'), findsOneWidget);
      expect(find.text('192.168.1.8:42224'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, '加入群聊'));
      await tester.pump();
      expect(find.text('正在加入…'), findsOneWidget);
      expect(controller.joinCalls.length, 1);

      completer.complete(const NearbyGroupJoinResult.success('g_new'));
      await pumpUi(tester);
      expect(result, 'g_new');
      expect(find.text('加入群聊'), findsNothing);
    });

    testWidgets('加入失败时在弹框内提示原因并可以重试', (tester) async {
      final controller = _FakeNearby();
      addTearDown(controller.dispose);
      var calls = 0;
      controller.onJoinGroup = (_) async {
        calls++;
        if (calls == 1) {
          return const NearbyGroupJoinResult.failure(
            NearbyGroupJoinError.notFound,
          );
        }
        return const NearbyGroupJoinResult.success('g_new');
      };
      final raw = nearbyGroupQrPayload(
        ip: '192.168.1.8',
        port: 42224,
        id: 'p1',
        name: '小明的电脑',
        platform: 'windows',
        groupId: 'g_new',
        groupName: '扫码群',
      );
      final target = parseNearbyTarget(raw)!;
      String? result;
      await tester.pumpWidget(
        wrap(
          controller,
          _JoinGroupHost(raw: raw, target: target, onResult: (v) => result = v),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('打开发起加入'));
      await pumpUi(tester);

      await tester.tap(find.widgetWithText(FilledButton, '加入群聊'));
      await pumpUi(tester);
      expect(result, isNull);
      expect(find.byKey(const ValueKey('nearby-join-error')), findsOneWidget);
      expect(find.text('群聊不存在或邀请已失效'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, '加入群聊'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, '加入群聊'));
      await pumpUi(tester);
      expect(calls, 2);
      expect(result, 'g_new');
      expect(find.text('加入群聊'), findsNothing);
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
      expect(find.text('已开始转发到 旧手机'), findsOneWidget);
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
            .ancestor(of: find.text('复制全文'), matching: find.byType(Material))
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
            .ancestor(of: find.text('转发'), matching: find.byType(Material))
            .first,
      );
      expect(menuRect.left, greaterThanOrEqualTo(screen.left));
      expect(menuRect.top, greaterThanOrEqualTo(screen.top));
      expect(menuRect.right, lessThanOrEqualTo(screen.right));
      expect(menuRect.bottom, lessThanOrEqualTo(screen.bottom));
    });

    testWidgets('已完成文件可复制路径，桌面端校验文件有效性', (tester) async {
      final dir = Directory.systemTemp.createTempSync('deer-nearby-copypath-');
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
      expect(find.text('已开始转发到 另一群'), findsOneWidget);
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
      await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
      await tester.pump();
      expect(controller.sentTexts, ['你好']);
      expect(find.text('你好'), findsOneWidget);
    });

    testWidgets('断开时只读，重连成功后恢复输入发送', (tester) async {
      final device = NearbyDevice(
        id: 'p1',
        name: '小明的电脑',
        platform: 'windows',
        ip: '192.168.1.8',
        port: 42224,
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
              text: '历史记录',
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

      expect(find.text('历史记录'), findsOneWidget);
      expect(find.text('连接已断开'), findsOneWidget);
      expect(find.text('连接已断开，重连后可发送'), findsOneWidget);
      expect(controller.connectCalls, 0);
      expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);
      final attach = tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.add_rounded),
      );
      expect(attach.onPressed, isNull);

      await tester.tap(find.text('重连'));
      await tester.pump();
      expect(controller.connectCalls, 1);
      expect(find.text('连接已断开'), findsNothing);
      expect(find.text('发消息…'), findsOneWidget);
      expect(tester.widget<TextField>(find.byType(TextField)).enabled, isTrue);

      await tester.enterText(find.byType(TextField), '重新连上');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
      await tester.pump();
      expect(controller.sentTexts, ['重新连上']);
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

    testWidgets('单聊关于弹框展示对方信息、IP 与端口', (tester) async {
      final device = NearbyDevice(
        id: 'p1',
        name: '小明的电脑',
        platform: 'windows',
        ip: '192.168.1.8',
        port: 42224,
        link: NearbyLink.connected,
      );
      final controller = _FakeNearby(devices: [device]);
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        wrap(controller, const NearbyChatScreen(peerId: 'p1')),
      );
      await tester.pump();

      await tester.tap(find.byType(PopupMenuButton<String>));
      await pumpUi(tester);
      expect(find.text('关于'), findsOneWidget);
      expect(find.text('清空'), findsOneWidget);
      expect(find.text('删除'), findsNothing);
      await tester.tap(find.text('关于'));
      await pumpUi(tester);

      expect(find.text('对方信息'), findsOneWidget);
      expect(find.text('小明的电脑'), findsWidgets);
      expect(find.text('Windows'), findsWidgets);
      expect(find.text('192.168.1.8:42224'), findsOneWidget);
      expect(find.text('已连接'), findsOneWidget);

      await tester.tap(find.text('关闭'));
      await pumpUi(tester);
      expect(find.text('对方信息'), findsNothing);
    });

    testWidgets('桌面端附件弹框不显示拍照发送', (tester) async {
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

      await tester.tap(find.byTooltip('发送文件或图片'));
      await pumpUi(tester);
      expect(find.text('选择图片'), findsOneWidget);
      expect(find.text('选择文件'), findsOneWidget);
      expect(find.text('拍照发送'), findsNothing);
      await tester.tapAt(const Offset(10, 10));
      await pumpUi(tester);
      expect(find.text('选择文件'), findsNothing);
    });
  });

  group('消息状态、文件传输与拖拽', () {
    Future<void> pumpNearbyChat(
      WidgetTester tester,
      NearbyController controller,
      Widget home,
    ) async {
      tester.view.physicalSize = const Size(900, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(wrap(controller, home));
      await tester.pump();
    }

    testWidgets('我的消息用状态圆点表示状态并显示时间，失败保留重试', (tester) async {
      final now = DateTime.now();
      int at(int hour, int minute) =>
          DateTime(now.year, now.month, now.day, hour, minute).millisecondsSinceEpoch;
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
              text: '收到的消息',
              status: NearbyMessageStatus.sent,
              ts: at(8, 1),
            ),
            NearbyMessage(
              id: 'm2',
              peerId: 'p1',
              mine: true,
              kind: NearbyMessageKind.text,
              text: '送到的消息',
              status: NearbyMessageStatus.sent,
              ts: at(8, 2),
            ),
            NearbyMessage(
              id: 'm3',
              peerId: 'p1',
              mine: true,
              kind: NearbyMessageKind.text,
              text: '发送中的消息',
              status: NearbyMessageStatus.sending,
              ts: at(8, 3),
            ),
            NearbyMessage(
              id: 'm4',
              peerId: 'p1',
              mine: true,
              kind: NearbyMessageKind.text,
              text: '失败的消息',
              status: NearbyMessageStatus.failed,
              ts: at(8, 4),
            ),
          ],
        },
      );
      addTearDown(controller.dispose);
      await pumpNearbyChat(
        tester,
        controller,
        const NearbyChatScreen(peerId: 'p1'),
      );

      // 不再显示「已送达」「发送中」文字，只保留圆点与时间。
      expect(find.text('已送达'), findsNothing);
      expect(find.text('发送中'), findsNothing);
      expect(find.text('今天'), findsOneWidget);
      expect(find.text('08:01'), findsOneWidget);
      expect(find.text('08:02'), findsOneWidget);
      expect(find.text('08:03'), findsOneWidget);
      expect(find.text('08:04'), findsOneWidget);

      // 对方消息不显示状态圆点。
      expect(find.byKey(const ValueKey('nearby-status-dot-m1')), findsNothing);
      expect(find.byTooltip('已送达'), findsOneWidget);
      expect(find.byTooltip('发送中'), findsOneWidget);
      expect(find.byTooltip('发送失败，点击重试'), findsOneWidget);

      Color dotColor(String id) {
        final dot = tester.widget<Container>(
          find.byKey(ValueKey('nearby-status-dot-$id')),
        );
        return (dot.decoration! as BoxDecoration).color!;
      }

      expect(dotColor('m2'), AppColors.light.accent);
      expect(dotColor('m3'), AppColors.light.faint);
      expect(dotColor('m4'), AppColors.light.danger);

      await tester.tap(find.text('发送失败，点击重试'));
      await tester.pump();
      expect(controller.retried, ['m4']);
    });

    testWidgets('跨天消息显示日期分隔', (tester) async {
      final now = DateTime.now();
      final yesterday = now.subtract(const Duration(days: 1));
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
              text: '昨天的消息',
              status: NearbyMessageStatus.sent,
              ts: yesterday.millisecondsSinceEpoch,
            ),
            NearbyMessage(
              id: 'm2',
              peerId: 'p1',
              mine: false,
              kind: NearbyMessageKind.text,
              text: '今天的消息',
              status: NearbyMessageStatus.sent,
              ts: now.millisecondsSinceEpoch,
            ),
          ],
        },
      );
      addTearDown(controller.dispose);
      await pumpNearbyChat(
        tester,
        controller,
        const NearbyChatScreen(peerId: 'p1'),
      );

      expect(find.text('昨天'), findsOneWidget);
      expect(find.text('今天'), findsOneWidget);
    });

    testWidgets('单聊文件发送中显示百分比、速度与剩余时间', (tester) async {
      final device = NearbyDevice(
        id: 'p1',
        name: '小明的电脑',
        platform: 'windows',
        link: NearbyLink.connected,
      );
      NearbyMessage fileMessage(int transferred) => NearbyMessage(
        id: 'f1',
        peerId: 'p1',
        mine: true,
        kind: NearbyMessageKind.file,
        fileName: '大文件.bin',
        fileSize: 1000,
        transferredBytes: transferred,
        filePath: '/tmp/big.bin',
        mime: 'application/octet-stream',
        status: NearbyMessageStatus.sending,
        ts: DateTime.now().millisecondsSinceEpoch,
      );
      final controller = _FakeNearby(
        devices: [device],
        messages: {
          'p1': [fileMessage(250)],
        },
      )..setTransferSpeed('f1', 500);
      addTearDown(controller.dispose);
      await pumpNearbyChat(
        tester,
        controller,
        const NearbyChatScreen(peerId: 'p1'),
      );

      expect(find.text('25% · 500 B/s · 剩余 00:02'), findsOneWidget);

      // 还未采样出速度时显示计算中。
      controller.fakeMessages['p1']![0].transferredBytes = 999;
      controller.setTransferSpeed('f1', null);
      await tester.pump();
      expect(find.text('99% · 计算中…'), findsOneWidget);
      expect(find.textContaining('100%'), findsNothing);
    });

    testWidgets('群聊文件只保留进度与大小，不显示速度与剩余时间', (tester) async {
      final group = NearbyGroup(
        id: 'g1',
        name: '三人行',
        members: [NearbyGroupMember(id: 'p1', name: '小明的电脑')],
      );
      final controller = _FakeNearby(
        groups: [group],
        groupMessages: {
          'g1': [
            NearbyMessage(
              id: 'gf1',
              peerId: 'g1',
              mine: true,
              kind: NearbyMessageKind.file,
              fileName: '群文件.bin',
              fileSize: 4096,
              transferredBytes: 1024,
              filePath: '/tmp/group.bin',
              mime: 'application/octet-stream',
              status: NearbyMessageStatus.sending,
              ts: DateTime.now().millisecondsSinceEpoch,
            ),
          ],
        },
      )..setTransferSpeed('gf1', 500);
      addTearDown(controller.dispose);
      await pumpNearbyChat(
        tester,
        controller,
        const NearbyGroupChatScreen(groupId: 'g1'),
      );

      expect(find.text('25% · 4.0 KB'), findsOneWidget);
      expect(find.textContaining('剩余'), findsNothing);
      expect(find.textContaining('计算中'), findsNothing);
    });

    testWidgets('桌面端单聊与群聊支持拖入文件发送', (tester) async {
      final device = NearbyDevice(
        id: 'p1',
        name: '小明的电脑',
        platform: 'windows',
        link: NearbyLink.connected,
      );
      final group = NearbyGroup(
        id: 'g1',
        name: '三人行',
        members: [NearbyGroupMember(id: 'p1', name: '小明的电脑')],
      );
      final controller = _FakeNearby(devices: [device], groups: [group]);
      addTearDown(controller.dispose);

      await pumpNearbyChat(
        tester,
        controller,
        const NearbyChatScreen(peerId: 'p1'),
      );
      var dropTarget = tester.widget<DropTarget>(find.byType(DropTarget));
      dropTarget.onDragEntered!(
        DropEventDetails(
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
      await tester.pump();
      expect(find.text('松开即可发送文件'), findsOneWidget);
      dropTarget.onDragDone!(
        DropDoneDetails(
          files: [DropItemFile('/tmp/a.txt'), DropItemFile('/tmp/b.txt')],
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
      await pumpUi(tester);
      expect(controller.droppedPeerFiles, [
        ['/tmp/a.txt', '/tmp/b.txt'],
      ]);
      expect(find.text('松开即可发送文件'), findsNothing);

      await tester.pumpWidget(
        wrap(controller, const NearbyGroupChatScreen(groupId: 'g1')),
      );
      await tester.pump();
      dropTarget = tester.widget<DropTarget>(find.byType(DropTarget));
      dropTarget.onDragDone!(
        DropDoneDetails(
          files: [DropItemFile('/tmp/c.txt')],
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
      await pumpUi(tester);
      expect(controller.droppedGroupFiles, [
        ['/tmp/c.txt'],
      ]);
    });

    testWidgets('断开时拖入文件不发送并提示先重连', (tester) async {
      final device = NearbyDevice(
        id: 'p1',
        name: '小明的电脑',
        platform: 'windows',
        ip: '192.168.1.8',
        port: 42224,
        link: NearbyLink.disconnected,
      );
      final controller = _FakeNearby(devices: [device]);
      addTearDown(controller.dispose);
      await pumpNearbyChat(
        tester,
        controller,
        const NearbyChatScreen(peerId: 'p1'),
      );
      final dropTarget = tester.widget<DropTarget>(find.byType(DropTarget));
      dropTarget.onDragEntered!(
        DropEventDetails(
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
      await tester.pump();
      expect(find.text('松开即可发送文件'), findsNothing);
      dropTarget.onDragDone!(
        DropDoneDetails(
          files: [DropItemFile('/tmp/a.txt')],
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
      await pumpUi(tester);
      expect(controller.droppedPeerFiles, isEmpty);
      expect(find.text('连接已断开，重连后可发送'), findsWidgets);
    });

    testWidgets('拖入路径为空时忽略，发送结果为空时轻提示', (tester) async {
      final sent = <List<String>>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => Column(
                children: [
                  TextButton(
                    onPressed: () => sendNearbyDroppedFiles(
                      context,
                      [' /tmp/a.txt ', '', '  '],
                      (paths) async {
                        sent.add(paths);
                        return paths.length;
                      },
                    ),
                    child: const Text('有效文件'),
                  ),
                  TextButton(
                    onPressed: () => sendNearbyDroppedFiles(
                      context,
                      ['/tmp/folder'],
                      (paths) async => 0,
                    ),
                    child: const Text('无效文件'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('有效文件'));
      await tester.pump();
      expect(sent, [
        ['/tmp/a.txt'],
      ]);

      await tester.tap(find.text('无效文件'));
      await tester.pump();
      expect(find.text('没有可发送的文件'), findsOneWidget);
    });
  });

  group('图片展示与附件选择体验', () {
    test('图片展示尺寸保持比例且不放大', () {
      final wide = nearbyImageDisplaySize(
        imageWidth: 1200,
        imageHeight: 600,
        maxWidth: 220,
        maxHeight: 280,
      );
      expect(wide.width, closeTo(220, 0.001));
      expect(wide.height, closeTo(110, 0.001));

      final tall = nearbyImageDisplaySize(
        imageWidth: 600,
        imageHeight: 1200,
        maxWidth: 220,
        maxHeight: 280,
      );
      expect(tall.width, closeTo(140, 0.001));
      expect(tall.height, closeTo(280, 0.001));

      final small = nearbyImageDisplaySize(
        imageWidth: 100,
        imageHeight: 50,
        maxWidth: 220,
        maxHeight: 280,
      );
      expect(small, const Size(100, 50));
      expect(
        nearbyImageDisplaySize(
          imageWidth: 0,
          imageHeight: 10,
          maxWidth: 220,
          maxHeight: 280,
        ),
        Size.zero,
      );
    });

    testWidgets('图片消息完整展示，名称和大小放在方框外', (tester) async {
      final dir = Directory.systemTemp.createTempSync('deer-image-');
      addTearDown(() {
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
      });
      final raw = img.Image(width: 40, height: 20);
      img.fill(raw, color: img.ColorRgb8(220, 80, 80));
      final bytes = img.encodePng(raw);
      final file = File('${dir.path}/照片.png')..writeAsBytesSync(bytes);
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
              id: 'img1',
              peerId: 'p1',
              mine: true,
              kind: NearbyMessageKind.file,
              fileName: '照片.png',
              fileSize: bytes.length,
              transferredBytes: bytes.length,
              filePath: file.path,
              mime: 'image/png',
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
      await tester.runAsync(() async {
        for (var i = 0; i < 30; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await tester.pump();
          if (find.byType(Image).evaluate().isNotEmpty) break;
        }
      });
      await tester.pump();

      expect(find.byType(Image), findsOneWidget);
      final image = tester.widget<Image>(find.byType(Image));
      expect(image.fit, BoxFit.contain);
      // 小图按原始尺寸展示，不强行放大。
      expect(image.width, 40);
      expect(image.height, 20);
      expect(
        find.text('照片.png · ${formatFileSize(bytes.length)}'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('nearby-image-loading')), findsNothing);
    });

    testWidgets('图片文件缺失时回退为文件卡片', (tester) async {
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
              id: 'img2',
              peerId: 'p1',
              mine: true,
              kind: NearbyMessageKind.file,
              fileName: '丢失.png',
              fileSize: 128,
              filePath: '/tmp/deer-missing-image.png',
              mime: 'image/png',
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

      expect(find.text('丢失.png'), findsOneWidget);
      expect(find.text('128 B'), findsOneWidget);
      expect(find.byType(Image), findsNothing);
    });

    testWidgets('图片解码失败时回退为文件卡片', (tester) async {
      final dir = Directory.systemTemp.createTempSync('deer-bad-image-');
      addTearDown(() {
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
      });
      final file = File('${dir.path}/坏图.png')
        ..writeAsBytesSync([1, 2, 3, 4, 5, 6, 7, 8]);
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
              id: 'img3',
              peerId: 'p1',
              mine: true,
              kind: NearbyMessageKind.file,
              fileName: '坏图.png',
              fileSize: 8,
              filePath: file.path,
              mime: 'image/png',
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
      await tester.runAsync(() async {
        for (var i = 0; i < 30; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await tester.pump();
          if (find.text('坏图.png').evaluate().isNotEmpty) break;
        }
      });
      await tester.pump();
      expect(find.text('坏图.png'), findsOneWidget);
      expect(find.text('8 B'), findsOneWidget);
      expect(find.byType(Image), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('读取文件期间显示加载状态和提示，完成后恢复', (tester) async {
      final completer = Completer<List<String>>();
      final sent = <List<String>>[];
      await tester.pumpWidget(
        MaterialApp(
          home: _AttachmentPickHost(
            pickPaths: (_) => completer.future,
            sent: sent,
          ),
        ),
      );
      await tester.tap(find.byTooltip('发送文件或图片'));
      await pumpUi(tester);
      expect(find.text('选择图片'), findsOneWidget);
      expect(find.text('选择文件'), findsOneWidget);

      await tester.tap(find.text('选择文件'));
      await pumpUi(tester);
      expect(find.byKey(const ValueKey('nearby-attach-busy')), findsOneWidget);
      expect(find.text('正在读取文件…'), findsOneWidget);

      completer.complete(['/tmp/picked.bin']);
      await pumpUi(tester);
      expect(sent, [
        ['/tmp/picked.bin'],
      ]);
      expect(find.text('正在读取文件…'), findsNothing);
      expect(find.byKey(const ValueKey('nearby-attach-busy')), findsNothing);
    });

    testWidgets('连续触发附件选择时只打开一个选择流程', (tester) async {
      final sent = <List<String>>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () {
                  Future<int> send(List<String> paths) async {
                    sent.add(List.of(paths));
                    return paths.length;
                  }

                  unawaited(
                    pickNearbyAttachments(
                      context,
                      send,
                      pickPaths: (_) async => const <String>[],
                    ),
                  );
                  unawaited(
                    pickNearbyAttachments(
                      context,
                      send,
                      pickPaths: (_) async => const <String>[],
                    ),
                  );
                },
                child: const Text('连续选择'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('连续选择'));
      await pumpUi(tester);
      expect(find.text('选择文件'), findsOneWidget);
      await tester.tap(find.text('选择文件'));
      await pumpUi(tester);
      expect(find.text('选择文件'), findsNothing);
      expect(sent, isEmpty);
    });

    testWidgets('文件选择器忙时给出友好提示', (tester) async {
      final sent = <List<String>>[];
      await tester.pumpWidget(
        MaterialApp(
          home: _AttachmentPickHost(
            pickPaths: (_) async =>
                throw PlatformException(code: 'already_active'),
            sent: sent,
          ),
        ),
      );
      await tester.tap(find.byTooltip('发送文件或图片'));
      await pumpUi(tester);
      await tester.tap(find.text('选择文件'));
      await pumpUi(tester);

      expect(find.text('文件选择器正在处理上一个文件，请稍候再试'), findsOneWidget);
      expect(find.textContaining('already_active'), findsNothing);
      expect(sent, isEmpty);
    });

    testWidgets('移动端超限文件提示并删除缓存副本，其余文件照常发送', (
      tester,
    ) async {
      final tempDir = Directory.systemTemp.createTempSync('deer-picked-');
      addTearDown(() {
        try {
          tempDir.deleteSync(recursive: true);
        } catch (_) {}
      });
      final small = File('${tempDir.path}/small.bin')
        ..writeAsBytesSync(List<int>.filled(5, 1));
      final big = File('${tempDir.path}/big.bin')
        ..writeAsBytesSync(List<int>.filled(64, 2));
      final sent = <List<String>>[];
      await tester.pumpWidget(
        MaterialApp(
          home: _AttachmentPickHost(
            pickPaths: (_) async => [small.path, big.path],
            sent: sent,
            mobile: true,
            temporaryDir: tempDir.path,
            maxMobileFileSize: 10,
          ),
        ),
      );
      await tester.tap(find.byTooltip('发送文件或图片'));
      await pumpUi(tester);
      await tester.tap(find.text('选择文件'));
      await tester.runAsync(() async {
        for (var i = 0; i < 40; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await tester.pump();
          if (sent.isNotEmpty && !big.existsSync()) break;
        }
      });
      await tester.pump();

      expect(sent, [
        [small.path],
      ]);
      expect(small.existsSync(), isTrue);
      expect(big.existsSync(), isFalse);
      expect(find.text('单个文件不能超过 1 GB，请改用电脑发送'), findsOneWidget);
    });

    test('文件选择异常映射到用户能看懂的文案', () {
      expect(
        nearbyAttachmentErrorKey(PlatformException(code: 'already_active')),
        'nearby.picker_busy',
      );
      expect(
        nearbyAttachmentErrorKey(PlatformException(code: 'other')),
        'nearby.pick_failed',
      );
      expect(nearbyAttachmentErrorKey(Exception('boom')), 'nearby.pick_failed');
    });
  });
  group('分享目标面板', () {
    testWidgets('分享文字点选群聊后直接发进群聊并释放待发内容', (tester) async {
      final group = NearbyGroup(id: 'g1', name: '项目群');
      final controller = _FakeNearby(groups: [group]);
      addTearDown(controller.dispose);
      await controller.beginShare(text: '分享文字');
      expect(controller.pendingShare?.text, '分享文字');

      await tester.pumpWidget(
        wrap(
          controller,
          Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () =>
                      presentNearbyShareTargets(context, controller),
                  child: const Text('打开分享面板'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开分享面板'));
      await tester.pumpAndSettle();

      expect(find.text('发送到'), findsOneWidget);
      expect(find.text('项目群'), findsOneWidget);
      expect(find.text('分享文字'), findsOneWidget);

      await tester.tap(find.text('项目群'));
      await tester.pumpAndSettle();

      expect(controller.pendingShare, isNull);
      expect(controller.groupSentTexts, ['分享文字']);
      expect(
        controller.groupMessagesOf('g1').single.text,
        '分享文字',
      );
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.text('查看'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('关闭分享面板视为取消并清理待发内容', (tester) async {
      final controller = _FakeNearby();
      addTearDown(controller.dispose);
      await controller.beginShare(text: '不要了');

      await tester.pumpWidget(
        wrap(
          controller,
          Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () =>
                      presentNearbyShareTargets(context, controller),
                  child: const Text('打开分享面板'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开分享面板'));
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.text('发送到'))).pop();
      await tester.pumpAndSettle();

      expect(controller.pendingShare, isNull);
      expect(controller.groupSentTexts, isEmpty);
      expect(controller.sentTexts, isEmpty);
    });
  });

  group('聊天全屏看图', () {
    testWidgets('点击图片消息打开全屏看图，可从当前张切换到下一张', (tester) async {
      final dir = Directory.systemTemp.createTempSync('deer-chat-gallery-');
      addTearDown(() {
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
      });
      final raw = img.Image(width: 20, height: 20);
      img.fill(raw, color: img.ColorRgb8(80, 160, 220));
      final bytes = img.encodePng(raw);
      final first = File('${dir.path}/一.png')..writeAsBytesSync(bytes);
      final second = File('${dir.path}/二.png')..writeAsBytesSync(bytes);
      final device = NearbyDevice(id: 'p1', name: '电脑', link: NearbyLink.connected);
      NearbyMessage imageMsg(String id, File file, int ts) => NearbyMessage(
        id: id,
        peerId: 'p1',
        mine: true,
        kind: NearbyMessageKind.file,
        fileName: file.uri.pathSegments.last,
        fileSize: bytes.length,
        transferredBytes: bytes.length,
        filePath: file.path,
        mime: 'image/png',
        status: NearbyMessageStatus.sent,
        ts: ts,
      );
      final controller = _FakeNearby(
        devices: [device],
        messages: {
          'p1': [
            imageMsg('img1', first, 1000),
            imageMsg('img2', second, 2000),
          ],
        },
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        wrap(controller, const NearbyChatScreen(peerId: 'p1')),
      );
      await tester.runAsync(() async {
        for (var i = 0; i < 30; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await tester.pump();
          if (find.byType(Image).evaluate().length >= 2) break;
        }
      });
      await tester.pump();
      expect(find.byType(Image), findsNWidgets(2));

      await tester.tap(find.byKey(const ValueKey('nearby-image-img1')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.runAsync(() async {
        for (var i = 0; i < 30; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await tester.pump();
          if (find.byType(CircularProgressIndicator).evaluate().isEmpty) break;
        }
      });
      await tester.pump();

      expect(find.byType(FullscreenImageViewer), findsOneWidget);
      expect(find.text('1 / 2'), findsOneWidget);

      await tester.fling(find.byType(PageView), const Offset(-420, 0), 1200);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.runAsync(() async {
        for (var i = 0; i < 30; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await tester.pump();
          if (find.byType(CircularProgressIndicator).evaluate().isEmpty) break;
        }
      });
      await tester.pump();
      expect(find.text('2 / 2'), findsOneWidget);
    });
  });

}
