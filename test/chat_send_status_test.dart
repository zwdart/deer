import 'dart:io';

import 'package:deer/core/models.dart';
import 'package:deer/core/paths.dart';
import 'package:deer/core/settings.dart';
import 'package:deer/net/frame.dart';
import 'package:deer/net/peer_node.dart';
import 'package:deer/state/chat_controller.dart';
import 'package:flutter_test/flutter_test.dart';

/// 只依赖内存状态的控制器：不初始化数据库、不起网络节点。
class _FakeChatController extends ChatController {
  _FakeChatController(super.paths) {
    settings = Settings();
    profile = Profile(id: 'u_self', name: 'Me');
  }
}

/// 模拟「对端已连上、可以发帧」的节点，用来验证 outbox 补发。
class _OnlineNode extends PeerNode {
  _OnlineNode() : super(profile: Profile(id: 'u_self', name: 'Me'), version: '1');

  final List<Frame> sent = [];

  @override
  bool send(String id, Frame f) {
    sent.add(f);
    return true;
  }
}

void main() {
  Future<_FakeChatController> setup() async {
    final root = await Directory.systemTemp.createTemp('deer-send-test-');
    addTearDown(() => root.delete(recursive: true));
    final paths = AppPaths()..dataDir = root.path;
    final controller = _FakeChatController(paths);
    addTearDown(controller.dispose);
    return controller;
  }

  Peer offlinePeer(String id) => Peer(
    id: id,
    name: 'Device $id',
    ip: '192.168.1.9',
    port: 9000,
    lastSeen: DateTime.now(),
  );

  test('已知但离线的设备：消息进等待队列，帧带消息 id', () async {
    final controller = await setup();
    final peer = offlinePeer('p1');
    final conv = controller.ensureDirect(peer);
    controller.activeConvId = conv.id;

    await controller.sendText('hello offline');

    final m = controller.msgs[conv.id]!.last;
    expect(m.status, 'queued');
    expect(controller.outbox['p1'], isNotNull);
    expect(controller.outbox['p1']!.single.id, m.id);
  });

  test('完全未知的设备：直接判失败，不写 outbox', () async {
    final controller = await setup();
    final ghost = Peer(id: 'ghost');
    final conv = controller.ensureDirect(ghost);
    controller.activeConvId = conv.id;

    await controller.sendText('hello nobody');

    expect(controller.msgs[conv.id]!.last.status, 'failed');
    expect(controller.outbox['ghost'], isNull);
  });

  test('重新连接后补发成功，状态从 queued 改为 sent', () async {
    final controller = await setup();
    final peer = offlinePeer('p1');
    final conv = controller.ensureDirect(peer);
    controller.activeConvId = conv.id;
    await controller.sendText('queued message');
    final m = controller.msgs[conv.id]!.last;
    expect(m.status, 'queued');
    expect(controller.outbox['p1']!.single.id, m.id);

    final node = _OnlineNode();
    controller.node = node;
    controller.flushOutbox('p1');

    expect(node.sent.single.id, m.id);
    expect(m.status, 'sent');
    expect(controller.outbox['p1'], isNull);
  });

  test('「我的分享」会话发送即视为成功', () async {
    final controller = await setup();
    final conv = controller.ensureSelfConversation();
    controller.activeConvId = conv.id;

    await controller.sendText('note to self');

    expect(controller.msgs[conv.id]!.last.status, 'sent');
  });

  test('转发文字到离线设备：目标会话收到消息并排队', () async {
    final controller = await setup();
    final sourcePeer = offlinePeer('p1');
    final sourceConv = controller.ensureDirect(sourcePeer);
    controller.activeConvId = sourceConv.id;
    await controller.sendText('forward me');
    final source = controller.msgs[sourceConv.id]!.last;

    controller.peers['p2'] = offlinePeer('p2');
    final error = await controller.forwardMessage(source, 'p2');

    expect(error, isNull);
    final forwarded = controller.msgs['p2']!.last;
    expect(forwarded.text, 'forward me');
    expect(forwarded.mine, isTrue);
    expect(forwarded.status, 'queued');
  });

  test('转发到未知设备：返回错误，不产生消息', () async {
    final controller = await setup();
    final conv = controller.ensureDirect(offlinePeer('p1'));
    controller.activeConvId = conv.id;
    await controller.sendText('hello');
    final source = controller.msgs[conv.id]!.last;

    final error = await controller.forwardMessage(source, 'ghost');

    expect(error, 'chat.device_not_found');
    expect(controller.msgs['ghost'], anyOf(isNull, isEmpty));
  });
}
