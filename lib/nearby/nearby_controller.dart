import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;

import '../core/paths.dart';
import '../services/mobile_bridge.dart';
import 'nearby_discovery.dart';
import 'nearby_models.dart';
import 'nearby_protocol.dart';
import 'nearby_store.dart';

class NearbyController extends ChangeNotifier {
  NearbyController(
    this.paths, {
    required this.deviceName,
    this.preferredPort = defaultNearbyPort,
  }) : _store = NearbyStore(paths.dataDir);

  final AppPaths paths;
  final String Function() deviceName;
  final int preferredPort;
  final NearbyStore _store;

  final Map<String, NearbyDevice> _devices = {};
  final Map<String, List<NearbyMessage>> _messages = {};
  final Map<String, NearbyGroup> _groups = {};
  final Map<String, List<NearbyMessage>> _groupMessages = {};
  final Map<String, Map<String, int>> _groupProgress = {};
  final Map<String, _PeerConn> _conns = {};
  final Map<String, _IncomingFile> _incoming = {};
  final Map<String, Future<String?>> _dialing = {};

  NearbyDiscovery? _discovery;
  ServerSocket? _server;
  int _port = 0;
  List<String> _localIps = [];
  bool _pageVisible = false;
  bool _searching = false;
  bool _foreground = true;
  bool _initialized = false;
  bool _disposed = false;
  Timer? _timer;
  DateTime _lastAnnounce = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastPing = DateTime.fromMillisecondsSinceEpoch(0);
  int _seq = 0;

  String selfId = '';

  /// 当前打开的会话（仅内存），供文件共享页「发送到聊天」等外部入口使用。
  String activeChatId = '';

  /// 系统分享投递进来的待发内容。
  NearbyDraft? draft;

  /// 系统分享需要把界面带到近聊页时回调（由 App 注入导航）。
  void Function()? onOpenNearby;

  bool get initialized => _initialized;
  bool get pageVisible => _pageVisible;

  /// 是否正在主动查找附近设备（由页面右上角按钮控制，进入页面默认不查找）。
  bool get searching => _searching;
  int get port => _port;
  List<String> get localIps => List.unmodifiable(_localIps);

  /// 可对外展示的局域网地址；取不到时返回空串（说明没连上局域网）。
  String get lanIp {
    for (final ip in _localIps) {
      if (_isPrivateIpv4(ip)) return ip;
    }
    return '';
  }

  bool get hasLan => lanIp.isNotEmpty;

  String get qrPayload {
    final ip = lanIp;
    if (ip.isEmpty || _port <= 0) return '';
    return nearbyQrPayload(
      ip: ip,
      port: _port,
      id: selfId,
      name: deviceName(),
      platform: currentPlatformName(),
    );
  }

  NearbyDevice? device(String id) => _devices[id];

  List<NearbyMessage> messagesOf(String peerId) =>
      List.unmodifiable(_messages[peerId] ?? const <NearbyMessage>[]);

  NearbyGroup? group(String id) => _groups[id];

  List<NearbyGroup> sortedGroups() {
    final list = _groups.values.toList();
    list.sort((a, b) {
      final ta = a.lastMessageAt ?? a.createdAt;
      final tb = b.lastMessageAt ?? b.createdAt;
      if (ta != tb) return tb.compareTo(ta);
      return a.id.compareTo(b.id);
    });
    return list;
  }

  List<NearbyMessage> groupMessagesOf(String groupId) => List.unmodifiable(
    _groupMessages[groupId] ?? const <NearbyMessage>[],
  );

  /// 列表排序：已连接 → 连接中 → 在附近 → 最近连接。
  List<NearbyDevice> sortedDevices() {
    final now = DateTime.now();
    int rank(NearbyDevice d) {
      if (d.link == NearbyLink.connected) return 0;
      if (d.link == NearbyLink.connecting) return 1;
      if (d.isFresh(now)) return 2;
      return 3;
    }

    final list = _devices.values
        .where((d) => d.id != selfId)
        .where(
          (d) =>
              d.link != NearbyLink.disconnected ||
              d.isFresh(now) ||
              d.hasHistory ||
              d.isConnecting,
        )
        .toList();
    list.sort((a, b) {
      final ra = rank(a), rb = rank(b);
      if (ra != rb) return ra.compareTo(rb);
      if (ra <= 1) {
        final ta = a.lastMessageAt?.millisecondsSinceEpoch ?? 0;
        final tb = b.lastMessageAt?.millisecondsSinceEpoch ?? 0;
        if (ta != tb) return tb.compareTo(ta);
      } else if (ra == 3) {
        final ta = a.lastConnectedAt?.millisecondsSinceEpoch ?? 0;
        final tb = b.lastConnectedAt?.millisecondsSinceEpoch ?? 0;
        if (ta != tb) return tb.compareTo(ta);
      }
      return a.displayName.toLowerCase().compareTo(
        b.displayName.toLowerCase(),
      );
    });
    return list;
  }

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    try {
      await Directory(paths.dataDir).create(recursive: true);
    } catch (_) {}
    selfId = await _loadOrCreateIdentity();
    await refreshLocalIps();
    final loaded = await _store.load();
    for (final d in loaded.devices) {
      if (d.id == selfId) continue;
      d.link = NearbyLink.disconnected;
      d.seenAt = null;
      _devices[d.id] = d;
    }
    loaded.messages.forEach((peerId, list) {
      _messages[peerId] = List<NearbyMessage>.from(list);
    });
    for (final g in loaded.groups) {
      _groups[g.id] = g;
      _groupMessages.putIfAbsent(g.id, () => []);
    }
    loaded.groupMessages.forEach((groupId, list) {
      if (!_groups.containsKey(groupId)) return;
      _groupMessages[groupId] = List<NearbyMessage>.from(list);
    });
    await _ensureServer();
    _timer = Timer.periodic(const Duration(milliseconds: 500), (_) => _onTick());
    _notify();
  }

  Future<String> _loadOrCreateIdentity() async {
    final f = File(p.join(paths.dataDir, 'nearby_identity.json'));
    try {
      if (await f.exists()) {
        final raw = f.readAsStringSync();
        final m = _decodeJsonMap(raw);
        final id = m?['id']?.toString() ?? '';
        if (id.isNotEmpty) return id;
      }
    } catch (_) {}
    final rand = Random();
    final id =
        'n_${DateTime.now().microsecondsSinceEpoch}_${rand.nextInt(1 << 30).toRadixString(16)}';
    try {
      await f.writeAsString(
        '{"id":"$id"}',
        flush: true,
      );
    } catch (_) {}
    return id;
  }

  Map<String, dynamic>? _decodeJsonMap(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return null;
  }

  Future<void> refreshLocalIps() async {
    final out = <String>[];
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLinkLocal: false,
        includeLoopback: false,
      );
      for (final iface in interfaces) {
        for (final a in iface.addresses) {
          if (!a.isLoopback && !out.contains(a.address)) out.add(a.address);
        }
      }
    } catch (_) {}
    // 私有网段排前面，方便展示与二维码。
    out.sort((a, b) {
      final pa = _isPrivateIpv4(a) ? 0 : 1;
      final pb = _isPrivateIpv4(b) ? 0 : 1;
      return pa.compareTo(pb);
    });
    _localIps = out;
  }

  Future<void> _ensureServer() async {
    if (_server != null) return;
    Future<ServerSocket> tryBind(int port) =>
        ServerSocket.bind(InternetAddress.anyIPv4, port);

    if (preferredPort == 0) {
      try {
        final s = await tryBind(0);
        _server = s;
        _port = s.port;
        s.listen(_onAccept, onError: (_) {});
        return;
      } catch (_) {
        _port = 0;
        return;
      }
    }
    for (var i = 0; i < 20; i++) {
      try {
        final s = await tryBind(preferredPort + i);
        _server = s;
        _port = s.port;
        s.listen(_onAccept, onError: (_) {});
        return;
      } catch (_) {}
    }
    try {
      final s = await tryBind(0);
      _server = s;
      _port = s.port;
      s.listen(_onAccept, onError: (_) {});
    } catch (_) {
      _port = 0;
    }
  }

  // ---------------------------------------------------------------------------
  // 生命周期：页面可见才发现；切后台断开所有连接，回来由用户点重连。

  void setPageVisible(bool visible) {
    if (_pageVisible == visible) return;
    _pageVisible = visible;
    if (!visible) {
      _searching = false;
      unawaited(_stopDiscovery());
      return;
    }
    // 进入页面只准备本机地址与服务，不自动查找；由用户点右上角按钮开始。
    unawaited(() async {
      await refreshLocalIps();
      await _ensureServer();
      if (_pageVisible && !_disposed) _notify();
    }());
  }

  void setAppForeground(bool foreground) {
    if (_foreground == foreground) return;
    _foreground = foreground;
    if (!foreground) {
      _searching = false;
      unawaited(_stopDiscovery());
      _disconnectAll();
      _notify();
    } else {
      unawaited(() async {
        await refreshLocalIps();
        await _ensureServer();
        if (!_disposed) _notify();
      }());
    }
  }

  /// 开始查找附近设备。
  Future<void> startSearch() async {
    if (_disposed || !_pageVisible || !_foreground || _searching) return;
    _searching = true;
    _notify();
    await refreshLocalIps();
    await _ensureServer();
    if (!_searching || !_pageVisible || !_foreground || _disposed) return;
    await _startDiscovery();
    if (_disposed) return;
    _notify();
  }

  /// 取消查找附近设备。
  Future<void> stopSearch() async {
    if (!_searching) return;
    _searching = false;
    _notify();
    await _stopDiscovery();
  }

  void toggleSearch() {
    if (_searching) {
      unawaited(stopSearch());
    } else {
      unawaited(startSearch());
    }
  }

  Future<void> _startDiscovery() async {
    if (_discovery != null) return;
    final d = NearbyDiscovery()
      ..selfId = selfId
      ..onAnnouncement = _onAnnouncement;
    try {
      await d.start(selfId: selfId);
    } catch (_) {
      return;
    }
    if (!_searching || !_pageVisible || !_foreground || _disposed) {
      await d.stop();
      return;
    }
    _discovery = d;
    _lastAnnounce = DateTime.fromMillisecondsSinceEpoch(0);
    await _announceNow();
  }

  Future<void> _stopDiscovery() async {
    final d = _discovery;
    if (d == null) return;
    _discovery = null;
    try {
      await d.send({
        'app': 'deer',
        'v': nearbyProtocolVersion,
        'kind': 'bye',
        'id': selfId,
      });
    } catch (_) {}
    await d.stop();
  }

  Future<void> _announceNow() async {
    final d = _discovery;
    if (d == null || !_foreground) return;
    _lastAnnounce = DateTime.now();
    await d.send({
      'app': 'deer',
      'v': nearbyProtocolVersion,
      'kind': 'hello',
      'id': selfId,
      'name': deviceName(),
      'platform': currentPlatformName(),
      'port': _port,
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
  }

  void _onTick() {
    if (_disposed) return;
    final now = DateTime.now();
    var changed = false;

    if (_searching &&
        _pageVisible &&
        _foreground &&
        _discovery != null &&
        now.difference(_lastAnnounce) >= const Duration(seconds: 2)) {
      unawaited(_announceNow());
    }

    if (_foreground && now.difference(_lastPing) >= const Duration(seconds: 5)) {
      _lastPing = now;
      for (final entry in _conns.entries.toList()) {
        final conn = entry.value.conn;
        if (now.difference(conn.lastInbound) > const Duration(seconds: 15)) {
          _conns.remove(entry.key);
          final d = _devices[entry.key];
          if (d != null) {
            d.link = NearbyLink.disconnected;
            changed = true;
          }
          unawaited(conn.close());
        } else if (now.difference(conn.lastOutbound) >=
            const Duration(seconds: 5)) {
          unawaited(conn.sendFrame({'t': 'ping'}).catchError((_) {}));
        }
      }
    }

    for (final d in _devices.values.toList()) {
      final seen = d.seenAt;
      if (seen == null) continue;
      if (now.difference(seen) <= nearbyFreshWindow) continue;
      if (d.link != NearbyLink.disconnected) continue;
      if (!d.hasHistory) {
        _devices.remove(d.id);
      } else {
        d.seenAt = null;
      }
      changed = true;
    }

    if (changed) _notify();
  }

  // ---------------------------------------------------------------------------
  // 发现

  void _onAnnouncement(Map<String, dynamic> data, String ip) {
    if (data['app']?.toString() != 'deer') return;
    if (data['v']?.toString() != '$nearbyProtocolVersion') return;
    final id = data['id']?.toString() ?? '';
    if (id.isEmpty || id == selfId) return;
    final kind = data['kind']?.toString() ?? 'hello';
    final now = DateTime.now();
    if (kind == 'bye') {
      final d = _devices[id];
      if (d != null && d.link == NearbyLink.disconnected) {
        if (!d.hasHistory) {
          _devices.remove(id);
        } else if (d.seenAt != null) {
          d.seenAt = null;
        }
        _notify();
      }
      return;
    }
    final name = data['name']?.toString() ?? '';
    final platform = data['platform']?.toString() ?? '';
    final port = int.tryParse('${data['port']}') ?? 0;
    final existing = _devices[id];
    if (existing != null) {
      final wasStale = existing.seenAt == null || !existing.isFresh(now);
      final fieldsChanged =
          existing.name != name ||
          existing.platform != platform ||
          existing.ip != ip ||
          existing.port != port;
      if (name.isNotEmpty) existing.name = name;
      if (platform.isNotEmpty) existing.platform = platform;
      if (ip.isNotEmpty) existing.ip = ip;
      if (port > 0) existing.port = port;
      existing.seenAt = now;
      if (wasStale || fieldsChanged) _notify();
    } else {
      _devices[id] = NearbyDevice(
        id: id,
        name: name,
        platform: platform,
        ip: ip,
        port: port,
        seenAt: now,
      );
      _notify();
    }
  }

  // ---------------------------------------------------------------------------
  // 连接

  Map<String, dynamic> _helloFrame() => {
        't': 'hello',
        'v': nearbyProtocolVersion,
        'id': selfId,
        'name': deviceName(),
        'platform': currentPlatformName(),
        'port': _port,
      };

  Future<void> _onAccept(Socket socket) async {
    if (!_foreground || _disposed) {
      try {
        socket.destroy();
      } catch (_) {}
      return;
    }
    LanConnection? conn;
    try {
      socket.setOption(SocketOption.tcpNoDelay, true);
      conn = LanConnection(socket);
      final hello = await conn.readFrame().timeout(const Duration(seconds: 3));
      if (hello.type != 'hello') throw const FormatException('expected hello');
      final info = _PeerInfo.fromHeader(hello.header);
      if (info.id.isEmpty || info.id == selfId) {
        throw const FormatException('bad hello');
      }
      final remoteIp = socket.remoteAddress.address;
      await conn.sendFrame(_helloFrame());
      final pc = _attach(
        info: info,
        ip: remoteIp,
        port: info.port > 0 ? info.port : socket.remotePort,
        conn: conn,
        outbound: false,
      );
      if (pc == null) {
        await conn.close();
        return;
      }
      unawaited(_readLoop(pc));
    } catch (_) {
      try {
        await conn?.close();
      } catch (_) {}
      try {
        socket.destroy();
      } catch (_) {}
    }
  }

  Future<_PeerConn?> _dialAndAttach({
    required String ip,
    required int port,
    String? requestedPeerId,
  }) async {
    LanConnection? conn;
    Socket? socket;
    try {
      socket = await Socket.connect(
        ip,
        port,
        timeout: const Duration(seconds: 3),
      );
      socket.setOption(SocketOption.tcpNoDelay, true);
      conn = LanConnection(socket);
      await conn.sendFrame(_helloFrame());
      final frame = await conn.readFrame().timeout(const Duration(seconds: 3));
      if (frame.type != 'hello') {
        throw const FormatException('expected hello');
      }
      final info = _PeerInfo.fromHeader(frame.header);
      if (info.id.isEmpty || info.id == selfId) {
        throw const FormatException('bad hello');
      }
      final remoteIp = socket.remoteAddress.address;
      final remotePort = info.port > 0 ? info.port : port;
      final pc = _attach(
        info: info,
        ip: remoteIp,
        port: remotePort,
        conn: conn,
        outbound: true,
      );
      if (pc == null) {
        await conn.close();
        return null;
      }
      if (requestedPeerId != null && requestedPeerId != pc.peerId) {
        final old = _devices[requestedPeerId];
        if (old != null && old.ephemeral) {
          _devices.remove(requestedPeerId);
        }
      }
      unawaited(_readLoop(pc));
      return pc;
    } catch (_) {
      try {
        await conn?.close();
      } catch (_) {}
      try {
        socket?.destroy();
      } catch (_) {}
      return null;
    }
  }

  _PeerConn? _attach({
    required _PeerInfo info,
    required String ip,
    required int port,
    required LanConnection conn,
    required bool outbound,
  }) {
    final peerId = info.id;
    final existing = _conns[peerId];
    if (existing != null && !existing.conn.closed) {
      // 双方同时互连时只保留约定的那一条（发起方 id 较小者保留），
      // 纯内部规则，不暴露成界面状态。
      final preferOutbound = selfId.compareTo(peerId) < 0;
      if (outbound != preferOutbound) return null;
      _conns.remove(peerId);
      unawaited(existing.conn.close());
    }
    var d = _devices[peerId];
    final now = DateTime.now();
    if (d == null) {
      d = NearbyDevice(
        id: peerId,
        name: info.name,
        platform: info.platform,
        ip: ip,
        port: port,
      );
      _devices[peerId] = d;
    }
    if (info.name.isNotEmpty) d.name = info.name;
    if (info.platform.isNotEmpty) d.platform = info.platform;
    if (ip.isNotEmpty) d.ip = ip;
    if (port > 0) d.port = port;
    d.lastConnectedAt = now;
    d.seenAt = now;
    d.link = NearbyLink.connected;
    d.ephemeral = false;

    final pc = _PeerConn(conn, outbound, peerId);
    _conns[peerId] = pc;
    _saveDevices();
    _notify();
    return pc;
  }

  Future<void> _readLoop(_PeerConn pc) async {
    try {
      while (true) {
        final frame = await pc.conn.readFrame();
        await _handleFrame(pc, frame);
      }
    } catch (_) {
      // 连接关闭或协议错误，统一走清理。
    } finally {
      _onConnClosed(pc);
    }
  }

  void _onConnClosed(_PeerConn pc) {
    for (final c in pc.conn.pendingAcks.values) {
      if (!c.isCompleted) c.completeError(const SocketException('连接已关闭'));
    }
    pc.conn.pendingAcks.clear();
    final current = _conns[pc.peerId];
    if (!identical(current, pc)) return;
    _conns.remove(pc.peerId);
    final d = _devices[pc.peerId];
    if (d != null && d.link != NearbyLink.disconnected) {
      d.link = NearbyLink.disconnected;
    }
    // 该连接上没传完的文件按失败处理。
    for (final entry in _incoming.entries.toList()) {
      final inc = entry.value;
      if (inc.senderId != pc.peerId) continue;
      _incoming.remove(entry.key);
      unawaited(_abortIncoming(inc));
    }
    _notify();
  }

  Future<void> _abortIncoming(_IncomingFile inc) async {
    try {
      await inc.sink.close();
    } catch (_) {}
    if (inc.msg.status == NearbyMessageStatus.sending) {
      inc.msg.status = NearbyMessageStatus.failed;
      if (inc.groupId.isNotEmpty) {
        _storeGroupMessages(inc.groupId);
        _saveGroups();
      } else {
        _storeMessages(inc.msg.peerId);
      }
      _notify();
    }
    try {
      if (inc.msg.filePath.isNotEmpty) {
        final f = File(inc.msg.filePath);
        if (await f.exists()) await f.delete();
      }
    } catch (_) {}
  }

  void _disconnectAll() {
    if (_conns.isEmpty) return;
    final entries = _conns.entries.toList();
    _conns.clear();
    for (final e in entries) {
      final d = _devices[e.key];
      if (d != null) d.link = NearbyLink.disconnected;
      unawaited(e.value.conn.close());
    }
    _notify();
  }

  /// 点设备连接；成功返回对端 id（可能和请求 id 不同，以握手为准），失败返回 null。
  Future<String?> connectDevice(NearbyDevice device) {
    if (device.id == selfId) return Future.value(null);
    if (device.isConnected) return Future.value(device.id);
    final running = _dialing[device.id];
    if (running != null) return running;
    if (device.ip.isEmpty || device.port <= 0) return Future.value(null);
    final future = _doConnectDevice(device);
    _dialing[device.id] = future;
    future.whenComplete(() => _dialing.remove(device.id));
    return future;
  }

  Future<String?> _doConnectDevice(NearbyDevice device) async {
    device.link = NearbyLink.connecting;
    _notify();
    final requestedId = device.id;
    final pc = await _dialAndAttach(
      ip: device.ip,
      port: device.port,
      requestedPeerId: requestedId,
    );
    if (pc == null) {
      final cur = _devices[requestedId];
      final alive = _conns[requestedId] != null;
      if (cur != null) {
        cur.link = alive ? NearbyLink.connected : NearbyLink.disconnected;
        _notify();
      }
      return alive ? requestedId : null;
    }
    return pc.peerId;
  }

  /// 手动地址 / 扫码连接。成功返回对端 id，失败返回 null。
  Future<String?> connectAddress(String raw) async {
    final target = parseNearbyTarget(raw);
    if (target == null) return null;
    final known = target.id != null ? _devices[target.id!] : null;
    if (known != null && known.isConnected) return known.id;

    final ephemeralId = '@addr:${target.ip}:${target.port}';
    final NearbyDevice device;
    final bool created;
    if (known != null) {
      device = known;
      created = false;
    } else if (target.id != null) {
      device = NearbyDevice(
        id: target.id!,
        name: target.name ?? '',
        platform: target.platform ?? '',
      );
      _devices[device.id] = device;
      created = true;
    } else {
      final existing = _devices[ephemeralId];
      if (existing != null) {
        device = existing;
        created = false;
      } else {
        device = NearbyDevice(id: ephemeralId, ephemeral: true);
        _devices[ephemeralId] = device;
        created = true;
      }
    }
    if (target.name != null && target.name!.isNotEmpty) {
      device.name = target.name!;
    }
    if (target.platform != null && target.platform!.isNotEmpty) {
      device.platform = target.platform!;
    }
    device.ip = target.ip;
    device.port = target.port;
    if (device.name.isEmpty) device.name = '${target.ip}:${target.port}';
    device.link = NearbyLink.connecting;
    _notify();

    final existingDial = _dialing[device.id];
    final Future<String?> future = existingDial ?? () async {
      final pc = await _dialAndAttach(
        ip: target.ip,
        port: target.port,
        requestedPeerId: device.id,
      );
      if (pc == null) {
        final cur = _devices[device.id];
        final alive = _conns[device.id] != null;
        if (cur != null) {
          cur.link = alive ? NearbyLink.connected : NearbyLink.disconnected;
          if (!alive && (created || cur.ephemeral) && !cur.hasHistory) {
            _devices.remove(cur.id);
          }
          _notify();
        }
        return alive ? device.id : null;
      }
      return pc.peerId;
    }();
    _dialing[device.id] = future;
    try {
      return await future;
    } finally {
      _dialing.remove(device.id);
    }
  }

  Future<_PeerConn?> _ensureConn(String peerId) async {
    final existing = _conns[peerId];
    if (existing != null && !existing.conn.closed) return existing;
    final d = _devices[peerId];
    if (d == null || d.ip.isEmpty || d.port <= 0) return null;
    final id = await connectDevice(d);
    if (id == null) return null;
    return _conns[id];
  }

  // ---------------------------------------------------------------------------
  // 收发消息

  String _newId(String prefix) =>
      '${prefix}_${DateTime.now().microsecondsSinceEpoch}_${++_seq}';

  void _ensurePeerDevice(String peerId, {String? ip}) {
    final existing = _devices[peerId];
    if (existing != null) {
      if (existing.ephemeral) existing.ephemeral = false;
      return;
    }
    _devices[peerId] = NearbyDevice(id: peerId, ip: ip ?? '');
  }

  NearbyMessage? _findMessage(String peerId, String id) {
    for (final m in _messages[peerId] ?? const <NearbyMessage>[]) {
      if (m.id == id) return m;
    }
    return null;
  }

  void _appendMessage(NearbyMessage msg) {
    _ensurePeerDevice(msg.peerId);
    final list = _messages.putIfAbsent(msg.peerId, () => []);
    list.add(msg);
    final d = _devices[msg.peerId];
    if (d != null) {
      d.lastMessage = msg.kind == NearbyMessageKind.text
          ? msg.text
          : '[文件] ${msg.fileName}';
      d.lastMessageAt = DateTime.fromMillisecondsSinceEpoch(msg.ts);
    }
  }

  Future<bool> sendText(String peerId, String text) async {
    final t = text.trim();
    if (t.isEmpty) return false;
    final msg = NearbyMessage(
      id: _newId('t'),
      peerId: peerId,
      mine: true,
      kind: NearbyMessageKind.text,
      text: t,
      status: NearbyMessageStatus.sending,
      ts: DateTime.now().millisecondsSinceEpoch,
    );
    _appendMessage(msg);
    _notify();
    return _deliverText(msg);
  }

  Future<bool> _deliverText(NearbyMessage msg) async {
    final pc = await _ensureConn(msg.peerId);
    if (pc == null) {
      msg.status = NearbyMessageStatus.failed;
      _saveDevices();
      _storeMessages(msg.peerId);
      _notify();
      return false;
    }
    final completer = Completer<void>();
    pc.conn.pendingAcks[msg.id] = completer;
    try {
      await pc.conn.sendFrame({
        't': 'text',
        'id': msg.id,
        'text': msg.text,
        'ts': msg.ts,
      });
      await completer.future.timeout(const Duration(seconds: 4));
      msg.status = NearbyMessageStatus.sent;
      _saveDevices();
      _storeMessages(msg.peerId);
      _notify();
      return true;
    } catch (_) {
      msg.status = NearbyMessageStatus.failed;
      _saveDevices();
      _storeMessages(msg.peerId);
      _notify();
      return false;
    } finally {
      pc.conn.pendingAcks.remove(msg.id);
    }
  }

  Future<int> sendFiles(String peerId, List<String> paths) async {
    var count = 0;
    for (final path in paths) {
      File file;
      int size;
      try {
        file = File(path);
        if (!await file.exists()) continue;
        size = await file.length();
      } catch (_) {
        continue;
      }
      final name = safeFileName(p.basename(path));
      final msg = NearbyMessage(
        id: _newId('f'),
        peerId: peerId,
        mine: true,
        kind: NearbyMessageKind.file,
        fileName: name,
        fileSize: size,
        filePath: path,
        mime: lookupMimeType(name) ?? 'application/octet-stream',
        status: NearbyMessageStatus.sending,
        ts: DateTime.now().millisecondsSinceEpoch,
      );
      _appendMessage(msg);
      count++;
      unawaited(_deliverFile(msg));
    }
    if (count > 0) _notify();
    return count;
  }

  Future<bool> _deliverFile(NearbyMessage msg) async {
    final pc = await _ensureConn(msg.peerId);
    if (pc == null) {
      msg.status = NearbyMessageStatus.failed;
      _saveDevices();
      _storeMessages(msg.peerId);
      _notify();
      return false;
    }
    RandomAccessFile? raf;
    try {
      await pc.conn.sendFrame({
        't': 'file-meta',
        'id': msg.id,
        'name': msg.fileName,
        'size': msg.fileSize,
        'mime': msg.mime,
      });
      raf = await File(msg.filePath).open();
      var sent = 0;
      var lastNotify = DateTime.now();
      while (true) {
        final chunk = await raf.read(nearbyChunkSize);
        if (chunk.isEmpty) break;
        await pc.conn.sendFrame(
          {'t': 'file-chunk', 'id': msg.id},
          Uint8List.fromList(chunk),
        );
        sent += chunk.length;
        msg.transferredBytes = sent;
        final now = DateTime.now();
        if (now.difference(lastNotify).inMilliseconds >= 120 ||
            sent >= msg.fileSize) {
          lastNotify = now;
          _notify();
        }
      }
      await pc.conn.sendFrame({'t': 'file-done', 'id': msg.id});
      msg.transferredBytes = msg.fileSize;
      msg.status = NearbyMessageStatus.sent;
      _saveDevices();
      _storeMessages(msg.peerId);
      _notify();
      return true;
    } catch (_) {
      msg.status = NearbyMessageStatus.failed;
      _saveDevices();
      _storeMessages(msg.peerId);
      _notify();
      return false;
    } finally {
      try {
        await raf?.close();
      } catch (_) {}
    }
  }

  Future<bool> retryMessage(String peerId, String messageId) async {
    final msg = _findMessage(peerId, messageId);
    if (msg == null || !msg.mine) return false;
    if (msg.status != NearbyMessageStatus.failed) return false;
    msg.status = NearbyMessageStatus.sending;
    msg.transferredBytes = 0;
    _notify();
    if (msg.kind == NearbyMessageKind.text) {
      return _deliverText(msg);
    }
    try {
      if (!await File(msg.filePath).exists()) {
        msg.status = NearbyMessageStatus.failed;
        _notify();
        return false;
      }
    } catch (_) {
      msg.status = NearbyMessageStatus.failed;
      _notify();
      return false;
    }
    return _deliverFile(msg);
  }

  // ---------------------------------------------------------------------------
  // 群聊（本地保存一份，再通过现有 1:1 连接逐个成员发送）

  NearbyGroup createGroup({
    String name = '',
    List<String> memberIds = const [],
  }) {
    final trimmed = name.trim();
    final group = NearbyGroup(
      id: _newId('g'),
      name: trimmed.isEmpty ? '群聊' : trimmed,
    );
    final seen = <String>{selfId};
    for (final id in memberIds) {
      if (id.isEmpty || !seen.add(id)) continue;
      final d = _devices[id];
      if (d == null) continue;
      group.members.add(
        NearbyGroupMember(
          id: d.id,
          name: d.name.trim().isNotEmpty ? d.name.trim() : d.displayName,
          platform: d.platform,
          ip: d.ip,
          port: d.port,
        ),
      );
    }
    _groups[group.id] = group;
    _groupMessages[group.id] = [];
    _saveGroups();
    _storeGroupMessages(group.id);
    _notify();
    return group;
  }

  void deleteGroup(String groupId) {
    final removed = _groups.remove(groupId);
    if (removed == null) return;
    final messages = _groupMessages.remove(groupId);
    if (messages != null) {
      for (final m in messages) {
        _groupProgress.remove(m.id);
      }
    }
    unawaited(_store.deleteGroupMessages(groupId));
    _saveGroups();
    _notify();
  }

  void clearGroupMessages(String groupId) {
    final group = _groups[groupId];
    if (group == null) return;
    final old = _groupMessages[groupId];
    if (old != null) {
      for (final m in old) {
        _groupProgress.remove(m.id);
      }
    }
    _groupMessages[groupId] = [];
    group.lastMessage = '';
    group.lastMessageAt = null;
    _storeGroupMessages(groupId);
    _saveGroups();
    _notify();
  }

  String _groupSummary(NearbyMessage msg) => msg.kind == NearbyMessageKind.text
      ? msg.text
      : '[文件] ${msg.fileName}';

  void _appendGroupMessage(String groupId, NearbyMessage msg) {
    final list = _groupMessages.putIfAbsent(groupId, () => []);
    list.add(msg);
    final group = _groups[groupId];
    if (group != null) {
      group.lastMessage = _groupSummary(msg);
      group.lastMessageAt = msg.ts;
    }
  }

  NearbyMessage? _findGroupMessage(
    String groupId,
    String id, {
    String? senderId,
  }) {
    for (final m in _groupMessages[groupId] ?? const <NearbyMessage>[]) {
      if (m.id != id) continue;
      if (senderId != null && m.senderId != senderId) continue;
      return m;
    }
    return null;
  }

  List<Map<String, dynamic>> _groupRoster(NearbyGroup group) {
    final out = <Map<String, dynamic>>[
      {
        'id': selfId,
        'name': deviceName(),
        'platform': currentPlatformName(),
        'ip': lanIp,
        'port': _port,
      },
    ];
    for (final member in group.members) {
      final d = _devices[member.id];
      final name = d != null && d.name.trim().isNotEmpty
          ? d.name.trim()
          : member.name;
      final platform = d != null && d.platform.isNotEmpty
          ? d.platform
          : member.platform;
      final ip = d != null && d.ip.isNotEmpty ? d.ip : member.ip;
      final port = d != null && d.port > 0 ? d.port : member.port;
      out.add({
        'id': member.id,
        if (name.isNotEmpty) 'name': name,
        if (platform.isNotEmpty) 'platform': platform,
        if (ip.isNotEmpty) 'ip': ip,
        if (port > 0) 'port': port,
      });
    }
    return out;
  }

  Map<String, dynamic> _groupHeaderFields(NearbyGroup group) => {
    'gid': group.id,
    'gname': group.name,
    'members': _groupRoster(group),
    'from': selfId,
    'fromName': deviceName(),
  };

  NearbyGroup? _applyIncomingGroupMeta(
    Map<String, dynamic> h,
    String senderId, {
    String? senderName,
  }) {
    final gid = h['gid']?.toString() ?? '';
    if (gid.isEmpty) return null;
    final gname = h['gname']?.toString().trim() ?? '';
    var group = _groups[gid];
    if (group == null) {
      group = NearbyGroup(
        id: gid,
        name: gname.isEmpty ? '群聊' : gname,
        createdAt: DateTime.now().millisecondsSinceEpoch,
      );
      _groups[gid] = group;
      _groupMessages.putIfAbsent(gid, () => []);
    }
    if (gname.isNotEmpty) group.name = gname;

    final previous = {for (final m in group.members) m.id: m};
    final next = <NearbyGroupMember>[];
    final seen = <String>{selfId};
    final roster = h['members'];
    if (roster is List) {
      for (final item in roster) {
        if (item is! Map) continue;
        final m = NearbyGroupMember.fromJson(
          Map<String, dynamic>.from(item),
        );
        if (m.id.isEmpty || !seen.add(m.id)) continue;
        final prev = previous[m.id];
        final d = _devices[m.id];
        if (m.name.trim().isEmpty) {
          m.name = d != null && d.name.trim().isNotEmpty
              ? d.name.trim()
              : (prev?.name ?? '');
        }
        if (m.platform.isEmpty) {
          m.platform = d != null && d.platform.isNotEmpty
              ? d.platform
              : (prev?.platform ?? '');
        }
        if (m.ip.isEmpty) {
          if (d != null && d.ip.isNotEmpty) {
            m.ip = d.ip;
          } else if (prev != null) {
            m.ip = prev.ip;
          }
        }
        if (m.port <= 0) {
          if (d != null && d.port > 0) {
            m.port = d.port;
          } else if (prev != null) {
            m.port = prev.port;
          }
        }
        next.add(m);
      }
    }

    // 发送者一定属于群成员，补上防止旧消息或异常帧导致回复对象缺失。
    if (senderId.isNotEmpty && senderId != selfId && !seen.contains(senderId)) {
      final prev = previous[senderId];
      final d = _devices[senderId];
      final name = (senderName ?? '').trim();
      next.add(
        NearbyGroupMember(
          id: senderId,
          name: name.isNotEmpty
              ? name
              : (d != null && d.name.trim().isNotEmpty
                    ? d.name.trim()
                    : (prev?.name ?? '')),
          platform: d?.platform ?? prev?.platform ?? '',
          ip: d != null && d.ip.isNotEmpty ? d.ip : (prev?.ip ?? ''),
          port: d != null && d.port > 0 ? d.port : (prev?.port ?? 0),
        ),
      );
    }

    group.members = next;
    _saveGroups();
    return group;
  }

  Future<_PeerConn?> _ensureGroupMemberConn(
    NearbyGroupMember member,
  ) async {
    final existing = _conns[member.id];
    if (existing != null && !existing.conn.closed) return existing;
    var d = _devices[member.id];
    if (d == null) {
      if (member.ip.isEmpty || member.port <= 0) return null;
      d = NearbyDevice(
        id: member.id,
        name: member.name,
        platform: member.platform,
        ip: member.ip,
        port: member.port,
      );
      _devices[member.id] = d;
    } else {
      if (d.ip.isEmpty && member.ip.isNotEmpty) d.ip = member.ip;
      if (d.port <= 0 && member.port > 0) d.port = member.port;
      if (d.name.trim().isEmpty && member.name.trim().isNotEmpty) {
        d.name = member.name;
      }
      if (d.platform.isEmpty && member.platform.isNotEmpty) {
        d.platform = member.platform;
      }
    }
    if (d.ip.isEmpty || d.port <= 0) return null;
    final id = await connectDevice(d);
    if (id == null) return null;
    return _conns[id];
  }

  void _refreshGroupStatus(NearbyMessage msg) {
    if (msg.groupDelivery.isEmpty) {
      msg.status = NearbyMessageStatus.sent;
      return;
    }
    final states = msg.groupDelivery.values;
    if (states.any((s) => s == NearbyMessageStatus.sending)) {
      msg.status = NearbyMessageStatus.sending;
    } else if (states.every((s) => s == NearbyMessageStatus.sent)) {
      msg.status = NearbyMessageStatus.sent;
      _groupProgress.remove(msg.id);
    } else {
      msg.status = NearbyMessageStatus.failed;
    }
  }

  void _setGroupMemberStatus(
    String groupId,
    NearbyMessage msg,
    String memberId,
    NearbyMessageStatus status,
  ) {
    msg.groupDelivery[memberId] = status;
    _refreshGroupStatus(msg);
    _storeGroupMessages(groupId);
    _notify();
  }

  void _recalcGroupProgress(NearbyMessage msg) {
    if (msg.fileSize <= 0) return;
    final progress = _groupProgress[msg.id];
    if (progress == null || progress.isEmpty) return;
    var total = 0;
    for (final sent in progress.values) {
      total += sent;
    }
    msg.transferredBytes = (total / progress.length).round().clamp(
      0,
      msg.fileSize,
    );
  }

  Future<void> _deliverGroupTextToMember(
    NearbyMessage msg,
    NearbyGroup group,
    NearbyGroupMember member,
  ) async {
    final pc = await _ensureGroupMemberConn(member);
    if (pc == null) {
      _setGroupMemberStatus(
        group.id,
        msg,
        member.id,
        NearbyMessageStatus.failed,
      );
      return;
    }
    final completer = Completer<void>();
    pc.conn.pendingAcks[msg.id] = completer;
    try {
      await pc.conn.sendFrame({
        't': 'text',
        'id': msg.id,
        'text': msg.text,
        'ts': msg.ts,
        ..._groupHeaderFields(group),
      });
      await completer.future.timeout(const Duration(seconds: 4));
      _setGroupMemberStatus(
        group.id,
        msg,
        member.id,
        NearbyMessageStatus.sent,
      );
    } catch (_) {
      _setGroupMemberStatus(
        group.id,
        msg,
        member.id,
        NearbyMessageStatus.failed,
      );
    } finally {
      pc.conn.pendingAcks.remove(msg.id);
    }
  }

  Future<void> _deliverGroupFileToMember(
    NearbyMessage msg,
    NearbyGroup group,
    NearbyGroupMember member,
  ) async {
    final pc = await _ensureGroupMemberConn(member);
    if (pc == null) {
      _setGroupMemberStatus(
        group.id,
        msg,
        member.id,
        NearbyMessageStatus.failed,
      );
      return;
    }
    RandomAccessFile? raf;
    try {
      await pc.conn.sendFrame({
        't': 'file-meta',
        'id': msg.id,
        'name': msg.fileName,
        'size': msg.fileSize,
        'mime': msg.mime,
        ..._groupHeaderFields(group),
      });
      raf = await File(msg.filePath).open();
      final progress = _groupProgress.putIfAbsent(
        msg.id,
        () => {for (final m in group.members) m.id: 0},
      );
      progress[member.id] = 0;
      var sent = 0;
      var lastNotify = DateTime.now();
      while (true) {
        final chunk = await raf.read(nearbyChunkSize);
        if (chunk.isEmpty) break;
        await pc.conn.sendFrame(
          {'t': 'file-chunk', 'id': msg.id, 'gid': group.id},
          Uint8List.fromList(chunk),
        );
        sent += chunk.length;
        progress[member.id] = sent;
        _recalcGroupProgress(msg);
        final now = DateTime.now();
        if (now.difference(lastNotify).inMilliseconds >= 120 ||
            sent >= msg.fileSize) {
          lastNotify = now;
          _notify();
        }
      }
      await pc.conn.sendFrame({
        't': 'file-done',
        'id': msg.id,
        'gid': group.id,
      });
      progress[member.id] = msg.fileSize;
      _recalcGroupProgress(msg);
      _setGroupMemberStatus(
        group.id,
        msg,
        member.id,
        NearbyMessageStatus.sent,
      );
    } catch (_) {
      _setGroupMemberStatus(
        group.id,
        msg,
        member.id,
        NearbyMessageStatus.failed,
      );
    } finally {
      try {
        await raf?.close();
      } catch (_) {}
    }
  }

  Future<bool> sendGroupText(String groupId, String text) async {
    final t = text.trim();
    final group = _groups[groupId];
    if (t.isEmpty || group == null) return false;
    final msg = NearbyMessage(
      id: _newId('t'),
      peerId: groupId,
      mine: true,
      kind: NearbyMessageKind.text,
      text: t,
      senderId: selfId,
      senderName: deviceName(),
      status: group.members.isEmpty
          ? NearbyMessageStatus.sent
          : NearbyMessageStatus.sending,
      ts: DateTime.now().millisecondsSinceEpoch,
    );
    for (final m in group.members) {
      msg.groupDelivery[m.id] = NearbyMessageStatus.sending;
    }
    _appendGroupMessage(groupId, msg);
    _storeGroupMessages(groupId);
    _saveGroups();
    _notify();
    if (group.members.isEmpty) return true;
    await Future.wait([
      for (final m in group.members)
        _deliverGroupTextToMember(msg, group, m),
    ]);
    return msg.status == NearbyMessageStatus.sent;
  }

  Future<int> sendGroupFiles(String groupId, List<String> paths) async {
    final group = _groups[groupId];
    if (group == null) return 0;
    var count = 0;
    for (final path in paths) {
      File file;
      int size;
      try {
        file = File(path);
        if (!await file.exists()) continue;
        size = await file.length();
      } catch (_) {
        continue;
      }
      final name = safeFileName(p.basename(path));
      final msg = NearbyMessage(
        id: _newId('f'),
        peerId: groupId,
        mine: true,
        kind: NearbyMessageKind.file,
        fileName: name,
        fileSize: size,
        filePath: path,
        mime: lookupMimeType(name) ?? 'application/octet-stream',
        senderId: selfId,
        senderName: deviceName(),
        status: group.members.isEmpty
            ? NearbyMessageStatus.sent
            : NearbyMessageStatus.sending,
        ts: DateTime.now().millisecondsSinceEpoch,
      );
      for (final m in group.members) {
        msg.groupDelivery[m.id] = NearbyMessageStatus.sending;
      }
      if (group.members.isNotEmpty) {
        _groupProgress[msg.id] = {
          for (final m in group.members) m.id: 0,
        };
      }
      _appendGroupMessage(groupId, msg);
      count++;
      if (group.members.isNotEmpty) {
        unawaited(
          Future.wait([
            for (final m in group.members)
              _deliverGroupFileToMember(msg, group, m),
          ]),
        );
      }
    }
    if (count > 0) {
      _storeGroupMessages(groupId);
      _saveGroups();
      _notify();
    }
    return count;
  }

  Future<bool> retryGroupMessage(String groupId, String messageId) async {
    final group = _groups[groupId];
    final msg = _findGroupMessage(groupId, messageId, senderId: selfId);
    if (group == null ||
        msg == null ||
        !msg.mine ||
        msg.status != NearbyMessageStatus.failed) {
      return false;
    }
    final targets = group.members
        .where((m) {
          final st = msg.groupDelivery[m.id];
          return st == null || st == NearbyMessageStatus.failed;
        })
        .toList();
    final sendTargets = targets.isEmpty ? group.members : targets;
    if (sendTargets.isEmpty) {
      msg.status = NearbyMessageStatus.sent;
      _storeGroupMessages(groupId);
      _notify();
      return true;
    }
    for (final m in sendTargets) {
      msg.groupDelivery[m.id] = NearbyMessageStatus.sending;
    }
    msg.status = NearbyMessageStatus.sending;
    if (msg.kind == NearbyMessageKind.file) {
      _groupProgress[msg.id] = {
        for (final m in group.members)
          m.id: msg.groupDelivery[m.id] == NearbyMessageStatus.sent
              ? msg.fileSize
              : 0,
      };
      _recalcGroupProgress(msg);
      try {
        if (!await File(msg.filePath).exists()) {
          for (final m in sendTargets) {
            msg.groupDelivery[m.id] = NearbyMessageStatus.failed;
          }
          _refreshGroupStatus(msg);
          _storeGroupMessages(groupId);
          _notify();
          return false;
        }
      } catch (_) {
        for (final m in sendTargets) {
          msg.groupDelivery[m.id] = NearbyMessageStatus.failed;
        }
        _refreshGroupStatus(msg);
        _storeGroupMessages(groupId);
        _notify();
        return false;
      }
    }
    _storeGroupMessages(groupId);
    _notify();
    if (msg.kind == NearbyMessageKind.text) {
      await Future.wait([
        for (final m in sendTargets) _deliverGroupTextToMember(msg, group, m),
      ]);
    } else {
      await Future.wait([
        for (final m in sendTargets) _deliverGroupFileToMember(msg, group, m),
      ]);
    }
    return msg.status == NearbyMessageStatus.sent;
  }

  // ---------------------------------------------------------------------------
  // 收帧

  Future<void> _handleFrame(_PeerConn pc, LanFrame frame) async {
    final h = frame.header;
    final type = frame.type;
    final peerId = pc.peerId;
    switch (type) {
      case 'ping':
        unawaited(pc.conn.sendFrame({'t': 'pong'}).catchError((_) {}));
        break;
      case 'pong':
        break;
      case 'bye':
        break;
      case 'text':
        final id = h['id']?.toString() ?? '';
        final text = h['text']?.toString() ?? '';
        final gid = h['gid']?.toString() ?? '';
        if (id.isEmpty || text.isEmpty) break;
        if (gid.isNotEmpty) {
          final fromName = h['fromName']?.toString().trim() ?? '';
          final group = _applyIncomingGroupMeta(
            h,
            peerId,
            senderName: fromName,
          );
          if (group == null) break;
          if (_findGroupMessage(gid, id, senderId: peerId) != null) {
            unawaited(pc.conn.sendFrame({'t': 'ack', 'id': id}).catchError((_) {}));
            break;
          }
          final d = _devices[peerId];
          final senderName = fromName.isNotEmpty
              ? fromName
              : (d?.displayName ?? '');
          final ts = _asInt(h['ts']) ?? DateTime.now().millisecondsSinceEpoch;
          final msg = NearbyMessage(
            id: id,
            peerId: gid,
            mine: false,
            kind: NearbyMessageKind.text,
            text: text,
            senderId: peerId,
            senderName: senderName,
            status: NearbyMessageStatus.sent,
            ts: ts,
          );
          _appendGroupMessage(gid, msg);
          _storeGroupMessages(gid);
          _saveGroups();
          _notify();
          unawaited(pc.conn.sendFrame({'t': 'ack', 'id': id}).catchError((_) {}));
          break;
        }
        if (_findMessage(peerId, id) != null) {
          unawaited(pc.conn.sendFrame({'t': 'ack', 'id': id}).catchError((_) {}));
          break;
        }
        _ensurePeerDevice(peerId);
        final ts = _asInt(h['ts']) ?? DateTime.now().millisecondsSinceEpoch;
        final msg = NearbyMessage(
          id: id,
          peerId: peerId,
          mine: false,
          kind: NearbyMessageKind.text,
          text: text,
          status: NearbyMessageStatus.sent,
          ts: ts,
        );
        _appendMessage(msg);
        _saveDevices();
        _storeMessages(peerId);
        _notify();
        unawaited(pc.conn.sendFrame({'t': 'ack', 'id': id}).catchError((_) {}));
        break;
      case 'ack':
        final id = h['id']?.toString() ?? '';
        final completer = pc.conn.pendingAcks.remove(id);
        if (completer != null && !completer.isCompleted) completer.complete();
        break;
      case 'file-meta':
        final id = h['id']?.toString() ?? '';
        final name = safeFileName(h['name']?.toString() ?? '');
        final size = _asInt(h['size']) ?? 0;
        final mime = h['mime']?.toString() ?? '';
        final gid = h['gid']?.toString() ?? '';
        if (id.isEmpty || name.isEmpty || size < 0) break;
        if (gid.isNotEmpty) {
          final fromName = h['fromName']?.toString().trim() ?? '';
          final group = _applyIncomingGroupMeta(
            h,
            peerId,
            senderName: fromName,
          );
          if (group == null) break;
          if (_findGroupMessage(gid, id, senderId: peerId) != null) break;
          final savedPath = await _uniqueIncomingPath('group_$gid', name);
          RandomAccessFile sink;
          try {
            final f = File(savedPath);
            await f.parent.create(recursive: true);
            sink = await f.open(mode: FileMode.write);
          } catch (_) {
            break;
          }
          final d = _devices[peerId];
          final senderName = fromName.isNotEmpty
              ? fromName
              : (d?.displayName ?? '');
          final msg = NearbyMessage(
            id: id,
            peerId: gid,
            mine: false,
            kind: NearbyMessageKind.file,
            fileName: name,
            fileSize: size,
            filePath: savedPath,
            mime: mime.isEmpty
                ? (lookupMimeType(name) ?? 'application/octet-stream')
                : mime,
            senderId: peerId,
            senderName: senderName,
            status: NearbyMessageStatus.sending,
            ts: DateTime.now().millisecondsSinceEpoch,
          );
          final key = _incomingKey(id, gid: gid, senderId: peerId);
          _incoming[key] = _IncomingFile(
            sink: sink,
            msg: msg,
            senderId: peerId,
            groupId: gid,
          );
          _appendGroupMessage(gid, msg);
          _saveGroups();
          _notify();
          break;
        }
        if (_findMessage(peerId, id) != null) break;
        _ensurePeerDevice(peerId);
        final savedPath = await _uniqueIncomingPath(peerId, name);
        RandomAccessFile sink;
        try {
          final f = File(savedPath);
          await f.parent.create(recursive: true);
          sink = await f.open(mode: FileMode.write);
        } catch (_) {
          break;
        }
        final msg = NearbyMessage(
          id: id,
          peerId: peerId,
          mine: false,
          kind: NearbyMessageKind.file,
          fileName: name,
          fileSize: size,
          filePath: savedPath,
          mime: mime.isEmpty
              ? (lookupMimeType(name) ?? 'application/octet-stream')
              : mime,
          status: NearbyMessageStatus.sending,
          ts: DateTime.now().millisecondsSinceEpoch,
        );
        _incoming[_incomingKey(id)] = _IncomingFile(
          sink: sink,
          msg: msg,
          senderId: peerId,
          groupId: '',
        );
        _appendMessage(msg);
        _notify();
        break;
      case 'file-chunk':
        final id = h['id']?.toString() ?? '';
        final gid = h['gid']?.toString() ?? '';
        final key = _incomingKey(id, gid: gid, senderId: peerId);
        final inc = _incoming[key];
        if (inc == null) break;
        try {
          inc.sink.writeFromSync(frame.payload);
          inc.received += frame.payload.length;
          inc.msg.transferredBytes = inc.received;
          if (inc.received >= inc.msg.fileSize) {
            await _finishIncoming(key, inc);
          } else {
            final now = DateTime.now();
            if (now.difference(inc.lastNotify).inMilliseconds >= 120) {
              inc.lastNotify = now;
              _notify();
            }
          }
        } catch (_) {
          _incoming.remove(key);
          await _abortIncoming(inc);
        }
        break;
      case 'file-done':
        final id = h['id']?.toString() ?? '';
        final gid = h['gid']?.toString() ?? '';
        final key = _incomingKey(id, gid: gid, senderId: peerId);
        final inc = _incoming[key];
        if (inc == null) break;
        if (inc.received >= inc.msg.fileSize) {
          await _finishIncoming(key, inc);
        } else {
          _incoming.remove(key);
          await _abortIncoming(inc);
        }
        break;
    }
  }

  String _incomingKey(String id, {String gid = '', String senderId = ''}) {
    return gid.isEmpty ? id : 'g:$gid:$senderId:$id';
  }

  Future<void> _finishIncoming(String key, _IncomingFile inc) async {
    _incoming.remove(key);
    try {
      await inc.sink.close();
    } catch (_) {}
    inc.msg.transferredBytes = inc.msg.fileSize;
    inc.msg.status = NearbyMessageStatus.sent;
    if (inc.groupId.isNotEmpty) {
      _storeGroupMessages(inc.groupId);
      _saveGroups();
    } else {
      _saveDevices();
      _storeMessages(inc.msg.peerId);
    }
    _notify();
    // 手机端把收到的文件另存到公共 Download/deer，文件管理器里能直接找到。
    if (Platform.isAndroid) {
      unawaited(
        MobileBridge.saveToPublicDownloads(
          inc.msg.filePath,
          inc.msg.fileName,
          inc.msg.mime,
        ).catchError((_) => null),
      );
    }
  }

  Future<String> _uniqueIncomingPath(String peerId, String name) async {
    final safePeer = Uri.encodeComponent(peerId).replaceAll('%', '_');
    final dir = p.join(paths.dataDir, 'nearby_files', safePeer);
    var path = p.join(dir, name);
    if (!await File(path).exists()) return path;
    final ext = p.extension(name);
    final base = p.basenameWithoutExtension(name);
    for (var i = 1; i < 1000; i++) {
      path = p.join(dir, '$base ($i)$ext');
      if (!await File(path).exists()) return path;
    }
    return p.join(dir, '${base}_${DateTime.now().millisecondsSinceEpoch}$ext');
  }

  int? _asInt(Object? v) {
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v);
    return null;
  }

  // ---------------------------------------------------------------------------
  // 系统分享待发内容

  Future<void> stageSharedContent({
    String text = '',
    List<String> files = const [],
  }) async {
    final trimmed = text.trim();
    final copied = <String>[];
    if (files.isNotEmpty) {
      final dir = Directory(p.join(paths.dataDir, 'nearby_shared'));
      try {
        await dir.create(recursive: true);
      } catch (_) {}
      for (final src in files) {
        try {
          final f = File(src);
          if (!await f.exists()) continue;
          final name = safeFileName(p.basename(src));
          final target = await _uniquePathIn(dir.path, name);
          await f.copy(target);
          copied.add(target);
        } catch (_) {}
      }
    }
    if (trimmed.isEmpty && copied.isEmpty) return;
    draft = NearbyDraft(text: trimmed, files: copied);
    _notify();
    onOpenNearby?.call();
  }

  Future<String> _uniquePathIn(String dir, String name) async {
    var path = p.join(dir, name);
    if (!await File(path).exists()) return path;
    final ext = p.extension(name);
    final base = p.basenameWithoutExtension(name);
    for (var i = 1; i < 1000; i++) {
      path = p.join(dir, '$base ($i)$ext');
      if (!await File(path).exists()) return path;
    }
    return p.join(dir, '${base}_${DateTime.now().millisecondsSinceEpoch}$ext');
  }

  /// 清空与某台设备的聊天记录（设备历史保留）。
  void clearMessages(String peerId) {
    _messages[peerId] = [];
    final d = _devices[peerId];
    if (d != null) {
      d.lastMessage = '';
      d.lastMessageAt = null;
    }
    _storeMessages(peerId);
    _saveDevices();
    _notify();
  }

  void clearDraft() {
    if (draft == null) return;
    draft = null;
    _notify();
  }

  Future<void> sendDraftTo(String peerId) async {
    final d = draft;
    if (d == null || d.isEmpty) return;
    draft = null;
    _notify();
    if (d.text.trim().isNotEmpty) unawaited(sendText(peerId, d.text));
    if (d.files.isNotEmpty) await sendFiles(peerId, d.files);
  }

  /// 消息是否具备转发条件：文字非空；文件需已传输完成且本地源文件仍存在。
  Future<bool> canForwardMessage(NearbyMessage message) async {
    if (message.kind == NearbyMessageKind.text) {
      return message.text.trim().isNotEmpty;
    }
    if (message.status != NearbyMessageStatus.sent) return false;
    final path = message.filePath;
    if (path.isEmpty) return false;
    try {
      return await File(path).exists();
    } catch (_) {
      return false;
    }
  }

  /// 把消息转发到单聊设备或群聊，只发起发送，不等待送达回执。
  Future<bool> forwardMessage(
    NearbyMessage message, {
    String peerId = '',
    String groupId = '',
  }) async {
    final toGroup = groupId.isNotEmpty;
    if (toGroup == peerId.isNotEmpty) return false;
    if (!await canForwardMessage(message)) return false;
    if (message.kind == NearbyMessageKind.text) {
      final text = message.text.trim();
      if (toGroup) {
        if (!_groups.containsKey(groupId)) return false;
        unawaited(sendGroupText(groupId, text));
      } else {
        if (!_devices.containsKey(peerId)) return false;
        unawaited(sendText(peerId, text));
      }
      return true;
    }
    final path = message.filePath;
    if (toGroup) {
      if (!_groups.containsKey(groupId)) return false;
      unawaited(sendGroupFiles(groupId, [path]));
    } else {
      if (!_devices.containsKey(peerId)) return false;
      unawaited(sendFiles(peerId, [path]));
    }
    return true;
  }

  // ---------------------------------------------------------------------------
  // 落盘

  void _saveDevices() {
    final list = _devices.values
        .where((d) => !d.ephemeral && d.hasHistory)
        .toList();
    unawaited(_store.saveDevices(list));
  }

  void _storeMessages(String peerId) {
    final list = _messages[peerId];
    if (list == null) return;
    unawaited(_store.saveMessages(peerId, list));
  }

  void _saveGroups() {
    unawaited(_store.saveGroups(_groups.values.toList()));
  }

  void _storeGroupMessages(String groupId) {
    final list = _groupMessages[groupId];
    if (list == null) return;
    unawaited(_store.saveGroupMessages(groupId, list));
  }

  Future<void> flush() => _store.flush();

  void _notify() {
    if (_disposed) return;
    notifyListeners();
  }

  static bool _isPrivateIpv4(String ip) {
    final parts = ip.split('.');
    if (parts.length != 4) return false;
    final a = int.tryParse(parts[0]) ?? -1;
    final b = int.tryParse(parts[1]) ?? -1;
    if (a == 10) return true;
    if (a == 192 && b == 168) return true;
    if (a == 172 && b >= 16 && b <= 31) return true;
    return false;
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    unawaited(_stopDiscovery());
    _disconnectAll();
    final s = _server;
    _server = null;
    unawaited(s?.close() ?? Future.value());
    for (final inc in _incoming.values) {
      unawaited(inc.sink.close());
    }
    _incoming.clear();
    super.dispose();
  }
}

class _PeerConn {
  final LanConnection conn;
  final bool outbound;
  final String peerId;

  _PeerConn(this.conn, this.outbound, this.peerId);
}

class _PeerInfo {
  final String id;
  final String name;
  final String platform;
  final int port;

  _PeerInfo({
    required this.id,
    required this.name,
    required this.platform,
    required this.port,
  });

  factory _PeerInfo.fromHeader(Map<String, dynamic> h) {
    final id = h['id']?.toString() ?? '';
    final name = h['name']?.toString() ?? '';
    final platform = h['platform']?.toString() ?? '';
    final port = int.tryParse('${h['port']}') ?? 0;
    return _PeerInfo(id: id, name: name, platform: platform, port: port);
  }
}

class _IncomingFile {
  final RandomAccessFile sink;
  final NearbyMessage msg;
  final String senderId;
  final String groupId;
  int received = 0;
  DateTime lastNotify = DateTime.now();

  _IncomingFile({
    required this.sink,
    required this.msg,
    required this.senderId,
    required this.groupId,
  });
}
