// ignore_for_file: prefer_initializing_formals
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/helpers.dart';
import '../core/models.dart';
import 'discovery.dart';
import 'frame.dart';
import 'socket_reader.dart';

const defaultChatPort = 42224;
const announceEvery = Duration(seconds: 10);
const dialEvery = Duration(seconds: 5);
const dialTimeout = Duration(seconds: 3);
const handshakeTimeout = Duration(seconds: 8);
const writeTimeout = Duration(seconds: 15);
const peerQueueSize = 64;
// 链路探活：前台按 pingEvery 发 Ping，超过 pongTimeout 无响应判定半开连接。
// 近期有过任何入站帧（含聊天流量）就不发 Ping，只靠时间戳判断存活。
const pingEvery = Duration(seconds: 10);
const pongTimeout = Duration(seconds: 30);
// probe 会让所有设备立刻回 hello，只在启动/回前台等时机发，并做节流。
const probeEvery = Duration(seconds: 30);
// 重连退避：1s → 2s → 4s → 8s → 16s → 30s 封顶，连上一次即清零。
const dialBackoffCap = Duration(seconds: 30);

/// 还能收到对端公告/帧的时限：超过这个时间说明设备已不在附近，
/// UI 应显示「离线」而不是一直「重连中」（重试仍在后台按退避继续）。
const seenStaleAfter = Duration(seconds: 20);

/// 断链或拨号失败后该显示什么：设备还在附近 → 重连中；已经听不到了 → 离线。
LinkState offlineOrReconnecting({required bool recentlySeen}) =>
    recentlySeen ? LinkState.reconnecting : LinkState.offline;

/// 回前台时一律重连，不复用熄屏期间残留的 socket —— 它可能已半开，
/// 本地 closed 仍为 false，直接复活会造成「假在线」。
LinkState resumeLinkState(LinkState current) =>
    current == LinkState.offline ? LinkState.offline : LinkState.reconnecting;

/// 是否允许登记一条新连接。熄屏/停止期间一律拒绝，既挡住被动入站，
/// 也挡住「拨号中途熄屏、握手刚好完成」的飞行中连接。
bool canRegisterConnection({required bool appActive, required bool stopped}) =>
    appActive && !stopped;

/// 是否允许从已有连接发送帧。休眠/非在线时 socket 可能已被系统静默关闭，
/// 此时发送会让帧出队丢失、上层却误标「已发送」；应返回 false 走 outbox 补发。
bool canSendFrame({required bool appActive, required LinkState? linkState}) =>
    appActive && (linkState == null || linkState == LinkState.online);

/// 连接写出失败时值得回灌补发的帧：聊天消息与送达/已读回执。
/// 心跳、在线状态、正在输入等实时帧丢即丢，补发无意义甚至会误导对端。
bool shouldRequeueFrame(Frame f) =>
    f.type == typeChat || f.type == typeAck || f.type == typeRead;

/// 断线重连的指数退避：1/2/4/8/16 秒，之后封顶 30 秒；0 次表示立即。
Duration dialBackoffFor(int attempts) {
  if (attempts <= 0) return Duration.zero;
  if (attempts > 5) return dialBackoffCap;
  return Duration(seconds: 1 << (attempts - 1));
}

/// 固定节流只用于「从未尝试过」的首次探测。已失败过的设备改按退避窗口走，
/// 否则 1/2/4 秒的退避档位会被 dialEvery=5 秒的下限吞掉。
bool shouldThrottleDial(int attempts, DateTime? dialedAt, DateTime now) =>
    attempts == 0 && dialedAt != null && now.difference(dialedAt) < dialEvery;

class _PeerState {
  Peer peer;
  DateTime seenAt;
  DateTime? dialedAt;
  bool dialing;
  String instance;
  int reconnectAttempts;
  DateTime? nextDialAt;

  _PeerState(this.peer)
    : seenAt = DateTime.now(),
      dialing = false,
      instance = '',
      reconnectAttempts = 0,
      nextDialAt = null;
}

class PeerNode {
  final Discovery discovery = Discovery();
  final Map<String, _PeerState> _peers = {};
  final Map<String, _PeerConn> _conns = {};

  /// 用户主动断开、暂不自动重连的设备。扫描时跳过，手动连接/打开会话时解除。
  final Set<String> _paused = {};

  Profile _profile;
  int _port = 0;
  int _transferPort = 0;
  String version;
  bool _discoveryEnabled = true;
  bool _started = false;
  bool _stopped = false;
  ServerSocket? _server;
  StreamSubscription<Socket>? _acceptSub;
  Timer? _loop;
  DateTime _lastAnnounce = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastDial = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastPing = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime? _lastProbeAt;
  bool _appActive = true;
  final String instance = newId('boot');

  void Function(Peer peer)? onPeer;
  void Function(Peer peer)? onConnect;
  void Function(String peerId)? onDisconnect;
  void Function(String peerId, Frame frame)? onFrame;
  void Function(String peerId, Frame frame)? onFrameLost;
  void Function(String message)? onError;

  /// 是否值得主动连这台设备：默认全连，由上层收窄到「有会话/手动/正在看设备页」。
  bool Function(Peer peer)? shouldAutoDial;

  PeerNode({
    required Profile profile,
    required this.version,
    int port = defaultChatPort,
    int transferPort = 0,
    bool discoveryEnabled = true,
  }) : _profile = profile,
       _port = port,
       _transferPort = transferPort,
       _discoveryEnabled = discoveryEnabled;

  Profile get profile => _profile;
  int get port => _port;
  int get transferPort => _transferPort;
  bool get started => _started;

  List<Peer> get peers =>
      _peers.values.map((e) => e.peer).toList(growable: false);

  Peer? peer(String id) => _peers[id]?.peer;

  bool connected(String id) => _conns.containsKey(id) && !_conns[id]!.closed;

  Future<void> start() async {
    if (_started) return;
    _stopped = false;
    try {
      _server = await ServerSocket.bind(InternetAddress.anyIPv4, _port);
    } catch (e) {
      throw StateError('无法监听 TCP 端口 $_port：$e');
    }
    _port = _server!.port;
    _acceptSub = _server!.listen(
      _accept,
      onError: (Object e) {
        _report('TCP 接受连接失败：$e');
      },
    );
    discovery.selfId = _profile.id;
    discovery.onAnnouncement = _onAnnouncement;
    await discovery.start(
      port: discoveryPort,
      selfId: _profile.id,
      enabled: _discoveryEnabled,
    );
    _started = true;
    _loop = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    announceNow();
  }

  Future<void> stop() async {
    if (!_started && _server == null) return;
    _stopped = true;
    _started = false;
    _loop?.cancel();
    _loop = null;
    await _sendByeAndClose();
    final server = _server;
    _server = null;
    await _acceptSub?.cancel();
    _acceptSub = null;
    try {
      await server?.close();
    } catch (_) {}
    await discovery.release();
    _conns.clear();
    _paused.clear();
    for (final ps in _peers.values) {
      // 走统一出口：状态变化会同步兼容字段并触发 onPeer，
      // 否则设置页切换端口/关闭发现后，未连接的设备会在 UI 上残留旧状态。
      _setLinkState(ps, LinkState.offline);
      ps.peer.lastPongAt = null;
      ps.peer.paused = false;
      ps.reconnectAttempts = 0;
      ps.nextDialAt = null;
    }
  }

  Future<void> _sendByeAndClose() async {
    if (discovery.active) {
      await _announce(announceBye, status: 'offline');
    }
    final bye = newFrame(_profile.id, typeBye, {'reason': 'quit'});
    final line = bye.encodeLine();
    for (final c in _conns.values.toList()) {
      try {
        c.socket.add(utf8.encode(line));
        await c.socket.flush().timeout(const Duration(milliseconds: 200));
      } catch (_) {}
      c.close();
    }
  }

  Future<void> restart({
    required Profile profile,
    required bool discoveryEnabled,
    int? port,
    int? transferPort,
  }) async {
    await stop();
    _profile = profile;
    _discoveryEnabled = discoveryEnabled;
    _port = port ?? _port;
    _transferPort = transferPort ?? _transferPort;
    _peers.clear();
    await start();
  }

  void setProfile(Profile p) {
    final oldId = _profile.id;
    _profile = p;
    if (oldId != p.id) {
      _peers.remove(oldId);
    }
    broadcast(
      newFrame(p.id, typePresence, {
        'name': p.name,
        if (p.signature.isNotEmpty) 'signature': p.signature,
        if (p.avatar.isNotEmpty) 'avatar': p.avatar,
        'status': presenceValue(p.status),
      }),
    );
    announceNow();
  }

  void setStatus(Presence status) {
    _profile.status = status;
    broadcast(
      newFrame(_profile.id, typePresence, {
        'name': _profile.name,
        if (_profile.signature.isNotEmpty) 'signature': _profile.signature,
        if (_profile.avatar.isNotEmpty) 'avatar': _profile.avatar,
        'status': presenceValue(status),
      }),
    );
    announceNow();
  }

  /// 链路状态的唯一变更出口：去重、同步兼容字段、按变化刷新 UI。
  /// 任何状态切换都必须走这里，避免多处各改各的导致显示不一致。
  void _setLinkState(_PeerState ps, LinkState next) {
    if (ps.peer.linkState == next) return;
    ps.peer.linkState = next;
    // connected 是兼容影子字段：只在真正连通时为真。
    ps.peer.connected = next == LinkState.online;
    if (next == LinkState.online) {
      ps.peer.lastPongAt = DateTime.now();
      ps.seenAt = DateTime.now();
      ps.reconnectAttempts = 0;
      ps.nextDialAt = null;
    }
    onPeer?.call(_copyPeer(ps.peer));
  }

  /// 应用进入/离开前台。离前台（含熄屏）时冻结探活与拨号并把连接标为休眠，
  /// 回前台时立即恢复发现与重连，让状态在秒级内回到最新。
  void setAppActive(bool active) {
    if (_appActive == active) return;
    _appActive = active;
    if (!active) {
      // 停掉 UDP 接收：对端公告不再唤醒 isolate，与 TCP 冻结一起真正静默。
      discovery.pause();
      for (final ps in _peers.values) {
        if (ps.peer.linkState == LinkState.online ||
            ps.peer.linkState == LinkState.connecting ||
            ps.peer.linkState == LinkState.reconnecting) {
          _setLinkState(ps, LinkState.sleeping);
        }
        ps.dialing = false;
        ps.nextDialAt = null;
      }
      return;
    }
    // 回到前台：清空退避，立刻广播并重连所有已知设备。
    // 不再信任熄屏期间残留的 socket：系统可能已静默关闭它，本地 closed 仍为 false，
    // 直接复用会造成「假在线」。一律关闭重拨，用一次局域网握手换状态准确。
    // 先恢复 UDP 接收，再主动探测——这样才能收到对端回应的 hello。
    discovery.resume();
    announceNow();
    for (final ps in _peers.values) {
      if (ps.peer.linkState == LinkState.sleeping ||
          ps.peer.linkState == LinkState.offline) {
        // 离线设备也清退避：回前台后允许立刻重试一次，不必等退避窗口。
        ps.reconnectAttempts = 0;
        ps.nextDialAt = null;
      }
      if (ps.peer.linkState == LinkState.offline) continue;
      ps.reconnectAttempts = 0;
      ps.nextDialAt = null;
      ps.dialedAt = null;
      final conn = _conns.remove(ps.peer.id);
      conn?.close();
      _setLinkState(ps, resumeLinkState(ps.peer.linkState));
    }
    _dialDiscovered();
  }

  void announceNow() {
    _announce(announceHello);
    if (!discovery.active) return;
    // probe 会触发所有设备立刻回 hello，只在必要时发，避免一次动作放大成 N 倍流量。
    final now = DateTime.now();
    final last = _lastProbeAt;
    if (last != null && now.difference(last) < probeEvery) return;
    _lastProbeAt = now;
    _announce(announceProbe);
  }

  Future<void> _announce(String kind, {String? status}) async {
    if (!discovery.active) return;
    final s = status ?? presenceValue(_profile.status);
    await discovery.sendAnnouncement(
      Announcement(
        kind: kind,
        id: _profile.id,
        instance: instance,
        name: _profile.name,
        signature: _profile.signature,
        status: s,
        version: version,
        platform: Discovery.platformLabel(),
        port: _port,
        transferPort: _transferPort,
        ts: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  Future<void> _tick() async {
    final now = DateTime.now();
    // 熄屏/后台：停止公告、拨号与探活，把功耗与打扰降到最低。
    // 状态切换由 setAppActive 在回前台时立即补上，不依赖这里的定时器。
    if (!_appActive) return;
    if (now.difference(_lastAnnounce) >= announceEvery) {
      _lastAnnounce = now;
      await _announce(announceHello);
    }
    if (now.difference(_lastDial) >= const Duration(milliseconds: 500)) {
      _lastDial = now;
      _dialDiscovered();
    }
    if (now.difference(_lastPing) >= pingEvery) {
      _lastPing = now;
      _pingPeers(now);
    }
  }

  /// 探活：只有长时间没收到任何帧的连接才发 Ping；
  /// 收到过聊天/回执等流量的链路直接被证明存活，不再额外发心跳。
  void _pingPeers(DateTime now) {
    for (final ps in _peers.values.toList()) {
      if (ps.peer.linkState != LinkState.online) continue;
      final last = ps.peer.lastPongAt ?? ps.seenAt;
      final idle = now.difference(last);
      if (idle > pongTimeout) {
        // 系统可能在熄屏期间悄悄关闭了 socket —— 判定半开，转入重连。
        _conns[ps.peer.id]?.close();
        _setLinkState(
          ps,
          offlineOrReconnecting(recentlySeen: _recentlySeen(ps, now)),
        );
        continue;
      }
      if (idle < pingEvery) continue;
      send(ps.peer.id, newFrame(_profile.id, typePing));
    }
  }

  void _onAnnouncement(Announcement a, String srcIp) {
    if (a.app != 'zchat' || a.v != protoVersion) return;
    if (a.id.isEmpty || a.id == _profile.id) return;
    if (a.port <= 0 || a.port > 65535) return;
    var status = presenceFrom(a.status);
    if (a.status.isEmpty) status = Presence.online;
    if (status == Presence.invisible) status = Presence.offline;
    final fresh = !_peers.containsKey(a.id);
    final ps = _peers.putIfAbsent(a.id, () => _PeerState(Peer(id: a.id)));
    final p = ps.peer;
    if (srcIp.isNotEmpty) p.ip = srcIp;
    p.id = a.id;
    p.name = a.name;
    p.signature = a.signature;
    p.status = status;
    p.port = a.port;
    p.transferPort = a.transferPort;
    p.version = a.version;
    p.platform = a.platform;
    p.lastSeen = DateTime.now();
    // 公告只证明设备存活，不代表链路连通；connected 严格由链路状态派生。
    p.connected = p.linkOnline;
    ps.seenAt = DateTime.now();
    ps.instance = a.instance;
    if (a.kind == announceProbe) {
      _announce(announceHello);
    }
    if (fresh || a.kind != announceProbe) {
      onPeer?.call(_copyPeer(p));
    }
  }

  void _accept(Socket socket) {
    _handleIncoming(socket);
  }

  Future<void> _handleIncoming(Socket socket) async {
    try {
      final result = await _handshake(socket, outbound: false);
      if (result == null) {
        socket.destroy();
        return;
      }
      if (result.peer.id == _profile.id) {
        socket.destroy();
        return;
      }
      _register(socket, result.reader, result.peer, false);
    } catch (_) {
      socket.destroy();
    }
  }

  Future<_Handshake?> _handshake(
    Socket socket, {
    required bool outbound,
  }) async {
    socket.setOption(SocketOption.tcpNoDelay, true);
    final reader = SocketReader(socket);
    final selfPeer = await _selfPeer();
    final hello = newFrame(_profile.id, typeHello, {'peer': selfPeer.toJson()});
    Future<_Handshake?> run() async {
      if (outbound) {
        socket.add(utf8.encode(hello.encodeLine()));
        await socket.flush();
      }
      final line = await reader.readLine(maxFrame);
      final f = Frame.decode(line);
      if (f.type != typeHello) {
        throw FormatException('expected hello, got ${f.type}');
      }
      final data = f.dataMap;
      if (data == null || data['peer'] is! Map) {
        throw const FormatException('hello without peer');
      }
      final p = Peer.fromJson(Map<String, dynamic>.from(data['peer'] as Map));
      if (p.id.isEmpty) throw const FormatException('hello without an id');
      if (!outbound) {
        socket.add(utf8.encode(hello.encodeLine()));
        await socket.flush();
      }
      if (p.port == 0) p.port = defaultChatPort;
      if (p.status == Presence.offline && p.status.name.isEmpty) {
        p.status = Presence.online;
      }
      final remote = socket.remoteAddress.address;
      if (remote.isNotEmpty) p.ip = remote;
      p.lastSeen = DateTime.now();
      // 握手成功只代表对端应答了 hello；真正是否登记为在线连接由 _register 决定，
      // 不能在这里提前标 connected，否则登记被拒时上层会误以为已连上。
      final actualPort = socket.remotePort;
      final hintedPort = p.port;
      if (hintedPort == 0) p.port = actualPort;
      return _Handshake(p, reader);
    }

    try {
      return await run().timeout(handshakeTimeout);
    } on TimeoutException {
      await reader.cancel();
      rethrow;
    }
  }

  Future<Peer> _selfPeer() async {
    final ips = await localAddresses();
    final ip = Discovery.primaryIp(ips) ?? '';
    return _profile.asPeer(ip, _port, _transferPort);
  }

  /// 登记一条连接；返回是否成为当前生效连接。
  bool _register(Socket socket, SocketReader reader, Peer p, bool outbound) {
    // 熄屏/停止期间不接受任何新连接：入站与飞行中拨号的握手结果都走这里。
    // 否则后台公告会把休眠设备顶回在线，既失真又持续耗电。
    if (!canRegisterConnection(appActive: _appActive, stopped: _stopped)) {
      socket.destroy();
      return false;
    }
    // 用户主动断开中：拒绝对方的自动重连，否则「断开」几秒后就会被拨回来。
    if (!outbound && _paused.contains(p.id)) {
      socket.destroy();
      return false;
    }
    final ps = _peers.putIfAbsent(p.id, () => _PeerState(p));
    ps.peer = _mergeLocal(p, ps.peer);
    ps.seenAt = DateTime.now();
    final old = _conns[p.id];
    if (old != null) {
      if (!old.closed) {
        final keepOutbound = _profile.id.compareTo(p.id) < 0;
        if (outbound != keepOutbound) {
          // 已有方向更优先的活跃连接：保留旧连接并确保状态如实显示在线。
          socket.destroy();
          _setLinkState(ps, LinkState.online);
          return false;
        }
        _conns.remove(p.id);
        old.close();
      } else {
        _conns.remove(p.id);
      }
    }
    final conn = _PeerConn(this, socket, reader, p.id);
    _conns[p.id] = conn;
    conn.start();
    // 只有用户显式发起的连接才解除暂停；被动入站已在上面被拒绝。
    if (outbound) _paused.remove(p.id);
    _setLinkState(ps, LinkState.online);
    // 断线重连成功也算一次 connect，用于补发 outbox。
    onConnect?.call(_copyPeer(ps.peer));
    return true;
  }

  Peer _mergeLocal(Peer incoming, Peer existing) {
    if (incoming.alias.isEmpty) incoming.alias = existing.alias;
    incoming.manual = incoming.manual || existing.manual;
    if (incoming.avatar.isEmpty) incoming.avatar = existing.avatar;
    return incoming;
  }

  void _removeConn(String id, _PeerConn conn) {
    final wasCurrent = _conns[id] == conn;
    if (wasCurrent) {
      _conns.remove(id);
    }
    final ps = _peers[id];
    // 只在连接真正消失（而非被更优连接替换）时切换状态、通知上层。
    if (wasCurrent && ps != null && !_conns.containsKey(id)) {
      if (_stopped || !_appActive) {
        _setLinkState(ps, _appActive ? LinkState.offline : LinkState.sleeping);
      } else if (ps.peer.linkState != LinkState.offline) {
        // 意外断链：清空退避，让扫描在几秒内立即重试，
        // 而不是沿用上一次拨号失败累积的几十秒等待。
        ps.reconnectAttempts = 0;
        ps.nextDialAt = null;
        ps.dialedAt = null;
        _setLinkState(
          ps,
          offlineOrReconnecting(recentlySeen: _recentlySeen(ps)),
        );
      }
      onDisconnect?.call(id);
    }
  }

  void _handleFrame(String id, Frame f) {
    final ps = _peers[id];
    if (ps != null) {
      // 任何入站帧都证明链路存活；聊天流量比 Ping/Pong 更能说明问题。
      ps.seenAt = DateTime.now();
      ps.peer.lastPongAt = DateTime.now();
    }
    switch (f.type) {
      case typeBye:
        _markOffline(id);
        _conns[id]?.close();
        return;
      case typePresence:
        final data = f.dataMap;
        if (data == null) return;
        if (ps != null) {
          ps.peer.name = asString(data['name'], ps.peer.name);
          ps.peer.signature = asString(data['signature']);
          ps.peer.avatar = asString(data['avatar']);
          if (data['status'] != null) {
            ps.peer.status = presenceFrom(data['status']);
          }
          ps.peer.lastSeen = DateTime.now();
        }
        if (ps != null) onPeer?.call(_copyPeer(ps.peer));
        return;
      case typePing:
        // 回 pong 不涉及业务数据，后台也要回，否则对端会误判本机已离线。
        _conns[id]?.send(newFrame(_profile.id, typePong));
        return;
      case typePong:
        // 收到对端回应即证明链路存活，刷新探活时间戳。
        if (ps != null) ps.peer.lastPongAt = DateTime.now();
        return;
    }
    onFrame?.call(id, f);
  }

  void _markOffline(String id) {
    final ps = _peers[id];
    if (ps == null) return;
    // 只改链路：对端主动退出，社交状态由它自己的公告决定，不能替它改成离线。
    _setLinkState(ps, LinkState.offline);
  }

  void _dialDiscovered() {
    if (_stopped || !_appActive) return;
    final now = DateTime.now();
    final targets = <_PeerState>[];
    for (final ps in _peers.values) {
      final p = ps.peer;
      if (p.id == _profile.id || p.connected || _conns.containsKey(p.id)) {
        continue;
      }
      if (_paused.contains(p.id)) continue;
      if (ps.dialing) continue;
      if (p.ip.isEmpty || p.port == 0) continue;
      // 对端明确隐身/离线时不后台打扰；用户主动打开会话仍会 wakePeer 补连。
      if (!presenceAvailable(p.status)) continue;
      final allow = shouldAutoDial;
      if (allow != null && !allow(p)) {
        // 只主动连用户关心的设备，避免把局域网里每台设备都连一遍。
        continue;
      }
      // 退避窗口内不重复拨号，避免对不可达设备狂拨耗电。
      if (ps.nextDialAt != null && now.isBefore(ps.nextDialAt!)) continue;
      if (shouldThrottleDial(ps.reconnectAttempts, ps.dialedAt, now)) continue;
      ps.dialedAt = now;
      ps.dialing = true;
      if (p.linkState != LinkState.connecting && _recentlySeen(ps, now)) {
        // 设备还在附近、只是链路没通才显示「连接中」；
        // 已经离线/离开的设备静默重试，避免状态来回跳。
        _setLinkState(ps, LinkState.connecting);
      }
      targets.add(ps);
    }
    for (final ps in targets) {
      _dialOne(ps);
    }
  }

  Future<void> _dialOne(_PeerState ps) async {
    Socket? socket;
    bool ok = false;
    try {
      socket = await Socket.connect(
        ps.peer.ip,
        ps.peer.port,
        timeout: dialTimeout,
      );
      final hs = await _handshake(socket, outbound: true);
      if (hs == null) {
        socket.destroy();
        return;
      }
      if (hs.peer.id == _profile.id) {
        socket.destroy();
        ok = true; // 连到了自己，不再对这台设备退避重试
        return;
      }
      final accepted = _register(socket, hs.reader, hs.peer, true);
      if (!accepted && !connected(hs.peer.id)) {
        throw const SocketException('连接未被接受');
      }
      ok = true;
    } catch (_) {
      socket?.destroy();
    } finally {
      ps.dialing = false;
      if (ok) {
        ps.reconnectAttempts = 0;
        ps.nextDialAt = null;
      } else {
        ps.reconnectAttempts += 1;
        ps.nextDialAt = DateTime.now().add(
          dialBackoffFor(ps.reconnectAttempts),
        );
        // 若等待握手期间它处已建立连接（例如用户手动点连接先完成），
        // 不要把状态打回重连/离线；后台/停止状态也不覆盖休眠态。
        final live = _conns[ps.peer.id];
        if (live != null && !live.closed) {
          _setLinkState(ps, LinkState.online);
        } else if (_appActive && !_stopped) {
          // 首次探测失败不打扰用户：维持原状态；曾连上过的转入重连态。
          // 设备已经听不到时直接显示离线，后台仍按退避静默重试。
          _setLinkState(
            ps,
            offlineOrReconnecting(recentlySeen: _recentlySeen(ps)),
          );
        }
      }
    }
  }

  Future<Peer> connectAddress(String addr) async {
    var host = addr.trim();
    var port = _port == 0 ? defaultChatPort : _port;
    if (host.contains(':')) {
      final idx = host.lastIndexOf(':');
      final portText = host.substring(idx + 1);
      final parsed = int.tryParse(portText);
      if (parsed != null && parsed > 0 && parsed < 65536) {
        port = parsed;
        host = host.substring(0, idx);
      }
    }
    if (host.isEmpty) throw const FormatException('地址为空');
    final socket = await Socket.connect(host, port, timeout: handshakeTimeout);
    final hs = await _handshake(socket, outbound: true);
    if (hs == null) {
      socket.destroy();
      throw const SocketException('握手失败');
    }
    if (hs.peer.id == _profile.id) {
      socket.destroy();
      throw StateError('不能连接自己');
    }
    final accepted = _register(socket, hs.reader, hs.peer, true);
    final ps = _peers[hs.peer.id];
    if (!accepted) {
      if (ps == null || !connected(ps.peer.id)) {
        socket.destroy();
        throw const SocketException('连接未被接受');
      }
      // 已有更优方向的活跃连接：返回它当前的真实状态，而不是这次被丢弃的握手副本。
      return _copyPeer(ps.peer);
    }
    if (ps == null) {
      socket.destroy();
      throw const SocketException('连接未登记');
    }
    return _copyPeer(ps.peer);
  }

  /// 用户主动断开某台设备：暂停自动重连、关闭现有连接并立即显示离线。
  /// 只有用户再次显式「连接」才会解除暂停；打开会话不会自动拨回来。
  void disconnectPeer(String id) {
    _paused.add(id);
    final ps = _peers[id];
    final conn = _conns.remove(id);
    conn?.close();
    if (ps == null) return;
    ps.reconnectAttempts = 0;
    ps.nextDialAt = null;
    ps.dialedAt = null;
    ps.peer.paused = true;
    final wasOffline = ps.peer.linkState == LinkState.offline;
    _setLinkState(ps, LinkState.offline);
    // 本来就是离线：状态未变化不会触发 onPeer，这里补一次让界面显示「已断开」。
    if (wasOffline) onPeer?.call(_copyPeer(ps.peer));
  }

  /// 用户显式点「连接」：解除主动断开并清空退避，本次拨号失败后
  /// 会回到常规的按需重试，而不是让设备一直停在「已断开」。
  void resumePeer(String id) {
    if (!_paused.remove(id)) return;
    final ps = _peers[id];
    if (ps == null) return;
    ps.peer.paused = false;
    ps.reconnectAttempts = 0;
    ps.nextDialAt = null;
    ps.dialedAt = null;
    onPeer?.call(_copyPeer(ps.peer));
  }

  /// 立刻拨一轮已发现设备（例如用户切换到「设备」页时）。
  void dialNow() => _dialDiscovered();

  /// 用户打开会话时补一次连接：清掉退避立即拨号，不等周期性扫描。
  /// 不受设备在线状态限制 —— 是用户明确要发消息，值得试一次。
  /// 但不会撤销用户主动「断开」：那需要显式点连接。
  void wakePeer(String id) {
    final ps = _peers[id];
    if (ps == null || _stopped || !_appActive) return;
    if (_paused.contains(id)) return;
    if (ps.peer.connected || ps.dialing) return;
    if (ps.peer.ip.isEmpty || ps.peer.port == 0) return;
    ps.reconnectAttempts = 0;
    ps.nextDialAt = null;
    ps.dialedAt = null;
    ps.dialing = true;
    if (ps.peer.linkState != LinkState.connecting) {
      _setLinkState(ps, LinkState.connecting);
    }
    unawaited(_dialOne(ps));
  }

  void rememberPeer(Peer p) {
    if (p.id.isEmpty) return;
    final existing = _peers[p.id];
    if (existing == null) {
      final ps = _PeerState(p);
      // 用持久化的最后活跃时间判断设备是否还在附近，避免重启后全显示「重连中」。
      final last = p.lastSeen;
      if (last != null) ps.seenAt = last;
      _peers[p.id] = ps;
      return;
    }
    // 只同步资料字段；链路状态、探活时间、退避与「最近听到」由网络层独占。
    // 上层把 onPeer 回调结果回写进来时不能刷新 seenAt/dialedAt，否则
    // 已失联设备会被永远当成「刚听到过」，一直卡在重连中、退避也被清空。
    final cur = existing.peer;
    p.linkState = cur.linkState;
    p.connected = cur.connected;
    p.paused = cur.paused;
    p.lastPongAt = cur.lastPongAt;
    final incomingSeen = p.lastSeen;
    if (cur.lastSeen != null &&
        (incomingSeen == null || incomingSeen.isBefore(cur.lastSeen!))) {
      p.lastSeen = cur.lastSeen;
    }
    existing.peer = _mergeLocal(p, cur);
  }

  bool send(String id, Frame f) {
    // 休眠/后台/非在线时不从残留 socket 发：系统可能已静默关闭它，
    // 帧出队后丢失，上层却误标「已发送」。返回 false 走 outbox，重连后补发。
    if (!canSendFrame(
      appActive: _appActive,
      linkState: _peers[id]?.peer.linkState,
    )) {
      return false;
    }
    final c = _conns[id];
    if (c == null) return false;
    return c.send(f);
  }

  void broadcast(Frame f) {
    for (final c in _conns.values.toList()) {
      c.send(f);
    }
  }

  Future<List<String>> localAddresses() async {
    final out = <String>[];
    try {
      final list = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLinkLocal: false,
        includeLoopback: false,
      );
      for (final iface in list) {
        for (final a in iface.addresses) {
          if (!a.isLoopback) out.add(a.address);
        }
      }
    } catch (_) {}
    return out;
  }

  Peer _copyPeer(Peer p) => Peer.fromJson(p.toJson(runtime: true));

  /// 最近是否听到过这台设备的任何消息（公告或链路帧）。
  /// 用它区分「设备在附近但 TCP 没通」和「设备已经离开」。
  bool _recentlySeen(_PeerState ps, [DateTime? at]) {
    final now = at ?? DateTime.now();
    return now.difference(ps.seenAt) <= seenStaleAfter;
  }

  void _report(String message) {
    if (message.contains('use of closed network connection')) return;
    onError?.call(message);
  }
}

class _Handshake {
  final Peer peer;
  final SocketReader reader;
  _Handshake(this.peer, this.reader);
}

class _PeerConn {
  final PeerNode node;
  final Socket socket;
  final SocketReader reader;
  final String id;
  final List<Frame> _queue = [];
  Frame? _inFlight;
  bool _closed = false;
  bool _flushing = false;

  _PeerConn(this.node, this.socket, this.reader, this.id);

  bool get closed => _closed;

  void start() {
    _readLoop();
    _flushLoop();
  }

  bool send(Frame f) {
    if (_closed) return false;
    if (_queue.length >= peerQueueSize) {
      close();
      return false;
    }
    _queue.add(f);
    _flushLoop();
    return true;
  }

  Future<void> _flushLoop() async {
    if (_flushing) return;
    _flushing = true;
    try {
      while (!_closed && _queue.isNotEmpty) {
        final f = _queue.removeAt(0);
        _inFlight = f;
        final line = f.encodeLine();
        if (utf8.encode(line).length > maxFrame) {
          close();
          return;
        }
        socket.add(utf8.encode(line));
        await socket.flush().timeout(writeTimeout);
        _inFlight = null; // 确认写出，才算送达
      }
    } catch (_) {
      close();
    } finally {
      _flushing = false;
    }
  }

  Future<void> _readLoop() async {
    try {
      while (!_closed) {
        final line = await reader.readLine(maxFrame);
        final f = Frame.decode(line);
        if (_closed) return;
        node._handleFrame(id, f);
      }
    } catch (_) {
      close();
    } finally {
      node._removeConn(id, this);
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    // 未成功写出的帧（在途帧 + 队列残留）回灌到 outbox，避免
    // 「send 返回 true → 上层标已发送 → 写超时丢帧」造成永久丢失。
    final lost = <Frame>[..._queue];
    if (_inFlight != null) lost.insert(0, _inFlight!);
    _queue.clear();
    _inFlight = null;
    for (final f in lost) {
      if (shouldRequeueFrame(f)) node.onFrameLost?.call(id, f);
    }
    try {
      socket.destroy();
    } catch (_) {}
  }
}
