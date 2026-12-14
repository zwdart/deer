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
  _OnlineNode()
    : super(
        profile: Profile(id: 'u_self', name: 'Me'),
        version: '1',
      );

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

  test('outbox 满 300 时丢弃最旧帧，并把对应消息标为 failed 可重发', () async {
    final controller = await setup();
    final conv = controller.ensureDirect(offlinePeer('p1'));
    controller.activeConvId = conv.id;

    await controller.sendText('oldest');
    final oldest = controller.msgs[conv.id]!.last;
    expect(oldest.status, 'queued');

    // 填满到 300 条（再塞一条才触发丢弃）。
    for (var i = 0; i < 299; i++) {
      final f = newFrame('u_self', typeChat, {'message': {}});
      f.id = 'filler-$i';
      controller.queueFrame('p1', f);
    }
    expect(controller.outbox['p1']!.length, 300);

    final extra = newFrame('u_self', typeChat, {'message': {}});
    extra.id = 'extra';
    controller.queueFrame('p1', extra);

    expect(controller.outbox['p1']!.length, 300);
    expect(controller.outbox['p1']!.any((f) => f.id == oldest.id), isFalse);
    expect(oldest.status, 'failed');
  });

  test('群聊中其他设备仍有待发副本时，丢弃一方的帧不误标 failed', () async {
    final controller = await setup();
    final conv = controller.ensureDirect(offlinePeer('p1'));
    controller.activeConvId = conv.id;

    await controller.sendText('to many');
    final m = controller.msgs[conv.id]!.last;

    // 模拟同一消息在另一台设备的 outbox 里还有副本。
    final copy = newFrame('u_self', typeChat, {'message': m.wireJson()});
    copy.id = m.id;
    controller.queueFrame('p2', copy);

    // 把 p1 的 outbox 填满，挤掉这条消息在 p1 的副本。
    for (var i = 0; i < 300; i++) {
      final f = newFrame('u_self', typeChat, {'message': {}});
      f.id = 'filler-$i';
      controller.queueFrame('p1', f);
    }

    expect(controller.outbox['p1']!.any((f) => f.id == m.id), isFalse);
    expect(controller.outbox['p2']!.any((f) => f.id == m.id), isTrue);
    expect(m.status, 'queued');
  });

  test('写出失败回灌：帧进 outbox，消息从 sent 退回 queued', () async {
    final controller = await setup();
    final conv = controller.ensureDirect(offlinePeer('p1'));
    controller.activeConvId = conv.id;

    await controller.sendText('will be lost');
    final m = controller.msgs[conv.id]!.last;
    m.status = 'sent'; // 模拟 send() 返回 true、上层标已发送
    controller.outbox.clear(); // 发送时未入队

    final f = newFrame('u_self', typeChat, {'message': m.wireJson()});
    f.id = m.id;
    controller.handleFrameLost('p1', f);

    expect(controller.outbox['p1']!.any((x) => x.id == m.id), isTrue);
    expect(m.status, 'queued');
  });

  test('群聊已送达的消息不因单个设备回灌而倒退', () async {
    final controller = await setup();
    final conv = controller.ensureDirect(offlinePeer('p1'));
    controller.activeConvId = conv.id;

    await controller.sendText('delivered one');
    final m = controller.msgs[conv.id]!.last;
    m.status = 'delivered'; // 任一设备 ACK 后即为已送达

    final f = newFrame('u_self', typeChat, {'message': m.wireJson()});
    f.id = m.id;
    controller.handleFrameLost('p1', f);

    expect(controller.outbox['p1']!.any((x) => x.id == m.id), isTrue);
    expect(m.status, 'delivered'); // 不倒退
  });

  test('撤回授权：对端不能撤回我方发的消息', () async {
    final controller = await setup();
    final conv = controller.ensureDirect(offlinePeer('p1'));
    controller.activeConvId = conv.id;
    await controller.sendText('my message');
    final mine = controller.msgs[conv.id]!.last;
    expect(mine.senderId, 'u_self');

    controller.receiveRecall('p1', mine.id);

    expect(mine.recalled, isFalse);
  });

  test('撤回授权：发送者可撤回自己发的消息', () async {
    final controller = await setup();
    final conv = controller.ensureDirect(offlinePeer('p1'));
    controller.activeConvId = conv.id;
    await controller.sendText('peer message');
    final m = controller.msgs[conv.id]!.last;
    m.senderId = 'p1';
    m.mine = false;

    controller.receiveRecall('p1', m.id);

    expect(m.recalled, isTrue);
  });

  test('已读回执不误标 queued/failed 消息，且尊重对端阅读水位', () async {
    final controller = await setup();
    final conv = controller.ensureDirect(offlinePeer('p1'));
    controller.activeConvId = conv.id;
    await controller.sendText('a');
    final a = controller.msgs[conv.id]![0];
    a.status = 'sent';

    // queued 与 failed 即便时间在对端水位之前也不能被标已读。
    final queued = Message(
      id: 'q',
      convId: conv.id,
      senderId: 'u_self',
      senderName: 'Me',
      kind: MessageKind.text,
      text: 'q',
      sentAt: DateTime.now().subtract(const Duration(minutes: 2)),
      status: 'queued',
      mine: true,
    );
    final failed = Message(
      id: 'f',
      convId: conv.id,
      senderId: 'u_self',
      senderName: 'Me',
      kind: MessageKind.text,
      text: 'f',
      sentAt: DateTime.now().subtract(const Duration(minutes: 2)),
      status: 'failed',
      mine: true,
    );
    controller.msgs[conv.id]!.addAll([queued, failed]);

    controller.receiveRead('p1', {
      'convId': conv.id,
      // 对方在消息发出后才读：回执水位略晚，且不受毫秒截断影响。
      'time': DateTime.now()
          .add(const Duration(seconds: 1))
          .millisecondsSinceEpoch,
    });

    expect(a.status, 'read');
    expect(queued.status, 'queued');
    expect(failed.status, 'failed');
  });

  test('文本超长时在控制器层兜底截断到 maxTextLength', () async {
    final controller = await setup();
    final conv = controller.ensureDirect(offlinePeer('p1'));
    controller.activeConvId = conv.id;

    await controller.sendText('x' * (maxTextLength + 50));

    expect(controller.msgs[conv.id]!.last.text.length, maxTextLength);
  });

  test('后台自动连接只覆盖会话成员、手动设备与设备页', () async {
    final controller = await setup();
    final stranger = offlinePeer('p1');
    controller.peers[stranger.id] = stranger;
    expect(controller.shouldAutoConnect(stranger), isFalse);

    // 停留在「设备」页时放开，保证附近设备状态真实。
    controller.setNearbyWatch(true);
    expect(controller.shouldAutoConnect(stranger), isTrue);
    controller.setNearbyWatch(false);

    // 建立单聊后允许自动连接。
    controller.ensureDirect(stranger);
    expect(controller.shouldAutoConnect(stranger), isTrue);

    // 群成员同样允许。
    final member = offlinePeer('p2');
    controller.peers[member.id] = member;
    expect(controller.shouldAutoConnect(member), isFalse);
    controller.createGroup('G', [member.id]);
    expect(controller.shouldAutoConnect(member), isTrue);

    // 手动添加的设备始终允许。
    final manual = offlinePeer('p3')..manual = true;
    controller.peers[manual.id] = manual;
    expect(controller.shouldAutoConnect(manual), isTrue);
  });

  group('丢帧回灌判定', () {
    test('聊天/送达/已读帧回灌，实时控制帧不回灌', () {
      expect(
        shouldRequeueFrame(newFrame('a', typeChat, {'message': {}})),
        isTrue,
      );
      expect(shouldRequeueFrame(newFrame('a', typeAck)), isTrue);
      expect(shouldRequeueFrame(newFrame('a', typeRead)), isTrue);
      expect(shouldRequeueFrame(newFrame('a', typePing)), isFalse);
      expect(shouldRequeueFrame(newFrame('a', typeTyping)), isFalse);
      expect(shouldRequeueFrame(newFrame('a', typePresence)), isFalse);
    });
  });
}
