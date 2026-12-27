import 'dart:io';

import 'package:deer/core/models.dart';
import 'package:deer/core/paths.dart';
import 'package:deer/core/settings.dart';
import 'package:deer/net/peer_node.dart';
import 'package:deer/state/chat_controller.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeChatController extends ChatController {
  _FakeChatController(super.paths) {
    settings = Settings();
    profile = Profile(id: 'u_self', name: 'Me');
  }
}

void main() {
  Future<_FakeChatController> setup() async {
    final root = await Directory.systemTemp.createTemp('deer-nearby-test-');
    addTearDown(() => root.delete(recursive: true));
    final paths = AppPaths()..dataDir = root.path;
    final controller = _FakeChatController(paths);
    addTearDown(controller.dispose);
    return controller;
  }

  group('附近设备活跃时间', () {
    test('持续收到公告时 lastSeen 会同步到 UI 侧，不会误判离线', () async {
      final controller = await setup();
      final old = DateTime(2026, 12, 20, 10);
      final fresh = DateTime(2026, 12, 27, 10);
      controller.peers['p1'] = Peer(
        id: 'p1',
        name: '桌面端',
        ip: '192.168.1.20',
        port: 42224,
        status: Presence.online,
        lastSeen: old,
        linkState: LinkState.offline,
      );

      // 与旧值相比只有 lastSeen 变化，其余资料字段完全一致。
      controller.applyPeerForTest(
        Peer(
          id: 'p1',
          name: '桌面端',
          ip: '192.168.1.20',
          port: 42224,
          status: Presence.online,
          lastSeen: fresh,
          linkState: LinkState.offline,
        ),
      );

      final peer = controller.peers['p1']!;
      expect(peer.lastSeen, fresh);
      expect(
        reachabilityOf(peer, fresh.add(const Duration(seconds: 5))),
        Reachability.nearby,
      );
    });

    test('rememberPeer 回写资料不刷新 seenAt，失联设备不会卡在重连中', () {
      final node = PeerNode(
        profile: Profile(id: 'self', name: '本机'),
        version: 'test',
        discoveryEnabled: false,
      );
      final old = DateTime.now().subtract(const Duration(days: 2));
      node.rememberPeer(
        Peer(
          id: 'gone',
          name: '旧名字',
          ip: '127.0.0.1',
          port: 1,
          status: Presence.online,
          lastSeen: old,
          linkState: LinkState.offline,
        ),
      );
      // 上层回写新资料（模拟 onPeer -> 控制器 -> rememberPeer）。
      node.rememberPeer(
        Peer(
          id: 'gone',
          name: '新名字',
          ip: '127.0.0.1',
          port: 1,
          status: Presence.online,
          lastSeen: old,
          linkState: LinkState.offline,
        ),
      );
      node.dialNow();
      // 两天前出现过的设备不应被当成「刚听到过」而进入连接中。
      expect(node.peer('gone')!.linkState, LinkState.offline);
      expect(node.peer('gone')!.name, '新名字');
    });

    test('rememberPeer 不用回调副本覆盖网络层实时链路状态', () {
      final node = PeerNode(
        profile: Profile(id: 'self', name: '本机'),
        version: 'test',
        discoveryEnabled: false,
      );
      node.rememberPeer(
        Peer(
          id: 'p2',
          name: 'P2',
          ip: '192.168.1.30',
          port: 42224,
          linkState: LinkState.online,
          connected: true,
        ),
      );
      node.rememberPeer(
        Peer(
          id: 'p2',
          name: 'P2',
          ip: '192.168.1.30',
          port: 42224,
          linkState: LinkState.offline,
          connected: false,
        ),
      );
      expect(node.peer('p2')!.linkState, LinkState.online);
      expect(node.peer('p2')!.connected, isTrue);
    });
  });

  group('历史设备手动连接', () {
    test('connected 残留为 true 但链路离线时仍会重新拨号并回到在线', () async {
      final b = PeerNode(
        profile: Profile(id: 'b', name: 'B'),
        version: 'test',
        port: 0,
        discoveryEnabled: false,
      );
      await b.start();
      addTearDown(b.stop);
      final controller = await setup();
      final a = PeerNode(
        profile: controller.profile,
        version: 'test',
        port: 0,
        discoveryEnabled: false,
      );
      await a.start();
      addTearDown(a.stop);
      controller.node = a;

      controller.peers['b'] = Peer(
        id: 'b',
        name: 'B',
        ip: '127.0.0.1',
        port: b.port,
        status: Presence.online,
        lastSeen: DateTime.now().subtract(const Duration(days: 1)),
        // 旧版本/旧连接残留的影子字段：connected=true 但链路未通。
        connected: true,
        linkState: LinkState.offline,
      );

      final peer = await controller.connectPeer('b');

      expect(peer.linkOnline, isTrue);
      expect(controller.peers['b']!.linkOnline, isTrue);
      expect(controller.peers['b']!.linkState, LinkState.online);
    });
  });
}
