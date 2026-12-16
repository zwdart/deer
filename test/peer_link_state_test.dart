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

  group('断链状态判定', () {
    test('设备还在附近显示重连中，已经听不到显示离线', () {
      expect(offlineOrReconnecting(recentlySeen: true), LinkState.reconnecting);
      expect(offlineOrReconnecting(recentlySeen: false), LinkState.offline);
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

  group('列表可达性', () {
    final now = DateTime(2026, 12, 15, 12, 0);

    test('链路在线即为在线，与社交状态无关', () {
      final busy = linkPeer(
        'busy',
        linkState: LinkState.online,
        status: Presence.busy,
      )..lastSeen = now;
      final invisible = linkPeer(
        'inv',
        linkState: LinkState.online,
        status: Presence.invisible,
      )..lastSeen = now;

      expect(reachabilityOf(busy, now), Reachability.online);
      expect(reachabilityOf(invisible, now), Reachability.online);
    });

    test('链路未通但近期有公告算附近，超时算离线', () {
      final fresh = linkPeer('fresh', linkState: LinkState.reconnecting)
        ..lastSeen = now.subtract(const Duration(seconds: 5));
      final stale = linkPeer('stale', linkState: LinkState.reconnecting)
        ..lastSeen = now.subtract(const Duration(seconds: 21));
      final never = linkPeer('never', linkState: LinkState.offline);

      expect(reachabilityOf(fresh, now), Reachability.nearby);
      expect(reachabilityOf(stale, now), Reachability.offline);
      expect(reachabilityOf(never, now), Reachability.offline);
    });

    test('窗口边界仍算附近，可自定义窗口', () {
      final p = linkPeer('edge', linkState: LinkState.connecting)
        ..lastSeen = now.subtract(const Duration(seconds: 20));

      expect(reachabilityOf(p, now), Reachability.nearby);
      expect(
        reachabilityOf(p, now, nearbyWindow: const Duration(seconds: 10)),
        Reachability.offline,
      );
    });
  });

  group('相对活跃时间', () {
    final now = DateTime(2026, 12, 15, 12, 0);

    test('按分钟/小时/天给出自然文案', () {
      expect(
        relativeSeenText(now.subtract(const Duration(seconds: 8)), now),
        '刚刚',
      );
      expect(
        relativeSeenText(now.subtract(const Duration(minutes: 5)), now),
        '5 分钟前',
      );
      expect(
        relativeSeenText(now.subtract(const Duration(hours: 3)), now),
        '3 小时前',
      );
      expect(
        relativeSeenText(now.subtract(const Duration(days: 2)), now),
        '2 天前',
      );
      expect(relativeSeenText(null, now), '尚未连接');
    });
  });

  group('主动断开', () {
    test('断开后保持离线，扫描不再自动重连', () {
      final node = idleNode();
      node.rememberPeer(
        Peer(
          id: 'a',
          name: 'a',
          ip: '127.0.0.1',
          port: 1,
          status: Presence.online,
          linkState: LinkState.online,
        ),
      );

      node.disconnectPeer('a');
      expect(node.peer('a')!.linkState, LinkState.offline);
      expect(node.peer('a')!.paused, isTrue);

      // 暂停状态下扫描直接跳过，不会把设备顶回「连接中」。
      node.dialNow();
      expect(node.peer('a')!.linkState, LinkState.offline);
    });

    test('打开会话不会撤销主动断开', () {
      final node = idleNode();
      node.rememberPeer(
        Peer(
          id: 'a',
          name: 'a',
          ip: '127.0.0.1',
          port: 1,
          status: Presence.online,
          linkState: LinkState.online,
        ),
      );

      node.disconnectPeer('a');
      node.wakePeer('a');
      expect(node.peer('a')!.linkState, LinkState.offline);
      expect(node.peer('a')!.paused, isTrue);
    });

    test('断开状态只影响被断开的设备', () {
      final node = idleNode();
      node.rememberPeer(linkPeer('a', linkState: LinkState.online));
      node.rememberPeer(linkPeer('b', linkState: LinkState.online));

      node.disconnectPeer('a');
      expect(node.peer('a')!.paused, isTrue);
      expect(node.peer('b')!.paused, isFalse);
      expect(node.peer('b')!.linkState, LinkState.online);
    });

    test('显式连接解除暂停并交回常规重试', () {
      final node = idleNode();
      node.rememberPeer(
        Peer(
          id: 'a',
          name: 'a',
          ip: '127.0.0.1',
          port: 1,
          status: Presence.online,
          linkState: LinkState.online,
        ),
      );

      node.disconnectPeer('a');
      node.resumePeer('a');
      expect(node.peer('a')!.paused, isFalse);

      // 解除暂停后扫描重新接管，失败也只会退回常规退避，不会卡在「已断开」。
      node.dialNow();
      expect(node.peer('a')!.linkState, LinkState.connecting);
    });
  });

  group('断开标识', () {
    test('paused 只走运行时序列化，冷启动不保留', () {
      final p = linkPeer('x', linkState: LinkState.offline)..paused = true;
      final runtime = Peer.fromJson(p.toJson(runtime: true));
      expect(runtime.paused, isTrue);
      final persisted = Peer.fromJson(p.toJson());
      expect(persisted.paused, isFalse);
    });

    test('主动断开的设备即使还在附近也按离线展示', () {
      final now = DateTime(2026, 12, 15, 12, 0);
      final p = linkPeer('x', linkState: LinkState.offline)
        ..lastSeen = now.subtract(const Duration(seconds: 2))
        ..paused = true;

      expect(reachabilityOf(p, now), Reachability.offline);
    });
  });
}
