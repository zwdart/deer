import 'package:deer/core/models.dart';
import 'package:deer/net/peer_node.dart';
import 'package:flutter_test/flutter_test.dart';

PeerNode idleNode() => PeerNode(
  profile: Profile(id: 'self', name: '本机'),
  version: 'test',
  discoveryEnabled: false,
);

Peer linkPeer(
  String id, {
  LinkState linkState = LinkState.offline,
  Presence status = Presence.online,
}) => Peer(id: id, name: id, status: status, linkState: linkState);

void main() {
  group('退避序列', () {
    test('1/2/4/8/16 秒后封顶 30 秒', () {
      expect(dialBackoffFor(0), Duration.zero);
      expect(dialBackoffFor(1), const Duration(seconds: 1));
      expect(dialBackoffFor(2), const Duration(seconds: 2));
      expect(dialBackoffFor(3), const Duration(seconds: 4));
      expect(dialBackoffFor(4), const Duration(seconds: 8));
      expect(dialBackoffFor(5), const Duration(seconds: 16));
      expect(dialBackoffFor(6), const Duration(seconds: 30));
      expect(dialBackoffFor(99), const Duration(seconds: 30));
    });
  });

  group('回前台不复用残留连接', () {
    test('休眠/在线/重连中都一律转为重连中', () {
      for (final state in LinkState.values) {
        if (state == LinkState.offline) continue;
        expect(
          resumeLinkState(state),
          LinkState.reconnecting,
          reason: '$state 不应被当作可复用连接直接复活',
        );
      }
      expect(resumeLinkState(LinkState.offline), LinkState.offline);
    });
  });

  group('熄屏与回前台状态流转', () {
    test('在线设备熄屏转休眠、回前台转重连', () {
      final node = idleNode();
      node.rememberPeer(linkPeer('a', linkState: LinkState.online));
      node.rememberPeer(linkPeer('b', linkState: LinkState.reconnecting));
      node.rememberPeer(linkPeer('c', linkState: LinkState.connecting));

      node.setAppActive(false);
      expect(node.peer('a')!.linkState, LinkState.sleeping);
      expect(node.peer('b')!.linkState, LinkState.sleeping);
      expect(node.peer('c')!.linkState, LinkState.sleeping);

      node.setAppActive(true);
      expect(node.peer('a')!.linkState, LinkState.reconnecting);
      expect(node.peer('b')!.linkState, LinkState.reconnecting);
      expect(node.peer('c')!.linkState, LinkState.reconnecting);
    });

    test('社交状态不被状态流转改写', () {
      final node = idleNode();
      node.rememberPeer(
        linkPeer('busy', status: Presence.busy, linkState: LinkState.online),
      );
      node.rememberPeer(
        linkPeer(
          'dnd',
          status: Presence.dnd,
          linkState: LinkState.reconnecting,
        ),
      );
      node.rememberPeer(
        linkPeer('away', status: Presence.away, linkState: LinkState.sleeping),
      );

      node.setAppActive(false);
      node.setAppActive(true);

      expect(node.peer('busy')!.status, Presence.busy);
      expect(node.peer('dnd')!.status, Presence.dnd);
      expect(node.peer('away')!.status, Presence.away);
    });

    test('离线设备保持离线，熄屏回前台都不误标在线', () {
      final node = idleNode();
      node.rememberPeer(linkPeer('gone', linkState: LinkState.offline));

      node.setAppActive(false);
      expect(node.peer('gone')!.linkState, LinkState.offline);
      node.setAppActive(true);
      expect(node.peer('gone')!.linkState, LinkState.offline);
    });

    test('链路在线判断只看链路状态，不受忙碌/勿扰影响', () {
      final busy = linkPeer(
        'busy',
        linkState: LinkState.online,
        status: Presence.busy,
      );
      final dnd = linkPeer(
        'dnd',
        linkState: LinkState.online,
        status: Presence.dnd,
      );
      final fake = linkPeer(
        'fake',
        linkState: LinkState.sleeping,
        status: Presence.online,
      );

      expect(busy.linkOnline, isTrue);
      expect(dnd.linkOnline, isTrue);
      expect(fake.linkOnline, isFalse);
      expect(presenceAvailable(busy.status), isTrue);
      expect(presenceAvailable(dnd.status), isTrue);
    });
  });

  group('链路状态持久化', () {
    test('runtime 序列化保留链路状态与探活时间', () {
      final t = DateTime(2026, 12, 14, 12);
      final p = linkPeer('x', linkState: LinkState.reconnecting)
        ..lastPongAt = t;
      final restored = Peer.fromJson(p.toJson(runtime: true));

      expect(restored.linkState, LinkState.reconnecting);
      expect(restored.lastPongAt, t);
      expect(restored.linkOnline, isFalse);
    });
  });

  group('被动入口闸', () {
    test('熄屏或停止时拒绝登记新连接', () {
      expect(canRegisterConnection(appActive: true, stopped: false), isTrue);
      expect(canRegisterConnection(appActive: false, stopped: false), isFalse);
      expect(canRegisterConnection(appActive: true, stopped: true), isFalse);
      expect(canRegisterConnection(appActive: false, stopped: true), isFalse);
    });
  });

  group('拨号节流', () {
    test('首次探测受 5 秒节流，重试只受退避窗口约束', () {
      final now = DateTime(2026, 12, 14, 13, 0);
      final recent = now.subtract(const Duration(seconds: 2));
      final old = now.subtract(const Duration(seconds: 6));

      expect(shouldThrottleDial(0, recent, now), isTrue);
      expect(shouldThrottleDial(0, old, now), isFalse);
      expect(shouldThrottleDial(0, null, now), isFalse);
      // 失败过之后，1/2/4 秒档不应再被 5 秒下限吞掉。
      expect(shouldThrottleDial(1, recent, now), isFalse);
      expect(shouldThrottleDial(3, recent, now), isFalse);
    });
  });

  group('休眠期发送闸', () {
    test('休眠或非在线时拒绝发送，避免帧丢失却误标已发送', () {
      expect(
        canSendFrame(appActive: true, linkState: LinkState.online),
        isTrue,
      );
      expect(
        canSendFrame(appActive: false, linkState: LinkState.online),
        isFalse,
      );
      for (final state in [
        LinkState.connecting,
        LinkState.reconnecting,
        LinkState.sleeping,
        LinkState.offline,
      ]) {
        expect(
          canSendFrame(appActive: true, linkState: state),
          isFalse,
          reason: '$state 时发送会丢帧，应走 outbox 补发',
        );
      }
      // 未知 peer（仅有 conn）时只看前台状态。
      expect(canSendFrame(appActive: true, linkState: null), isTrue);
      expect(canSendFrame(appActive: false, linkState: null), isFalse);
    });
  });

  group('补发出口', () {
    test('回前台只转重连，不触发 onConnect 补发', () {
      final node = idleNode();
      var connects = 0;
      node.onConnect = (_) => connects++;
      node.rememberPeer(linkPeer('a', linkState: LinkState.online));

      node.setAppActive(false);
      node.setAppActive(true);

      expect(connects, 0);
      expect(node.peer('a')!.linkState, LinkState.reconnecting);
    });
  });
}
