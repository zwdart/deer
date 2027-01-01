import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;

import '../core/paths.dart';
import '../services/mobile_bridge.dart';
import '../services/nearby_voice.dart';
import 'nearby_discovery.dart';
import 'nearby_models.dart';
import 'nearby_protocol.dart';
import 'nearby_store.dart';

/// 连接超过这么久没有任何入站数据，视为可能已半开。
const Duration _nearbyStaleConnTimeout = Duration(seconds: 15);

/// 传输进度刷新间隔：兼顾进度平滑与手机端整页重建的开销。
const int _nearbyProgressNotifyMs = 250;

class NearbyController extends ChangeNotifier {
  NearbyController(
    this.paths, {
    required this.deviceName,
    this.preferredPort = defaultNearbyPort,
    this.discoveryPort = nearbyDiscoveryPort,
    this._enabled = true,
    this.onEnabledChanged,
  }) : _store = NearbyStore(paths.dataDir);

  final AppPaths paths;
  final String Function() deviceName;

  /// 近聊快传的监听端口：设置里可改，运行中由 [applyPreferredPort] 重绑。
  int preferredPort;

  /// 发现用的 UDP 端口：默认端口始终保留为兜底通道，
  /// 运行中改端口由 [applyPreferredDiscoveryPort] 重启发现。
  int discoveryPort;

  /// 近聊连接开关：默认开启，关闭后停止发现、关闭监听、断开连接并拒绝入站。
  bool _enabled;

  /// 开关变化时回调（由外部持久化到设置）。
  final void Function(bool enabled)? onEnabledChanged;
  final NearbyStore _store;

  final Map<String, NearbyDevice> _devices = {};
  final Map<String, List<NearbyMessage>> _messages = {};
  final Map<String, NearbyGroup> _groups = {};
  final Map<String, List<NearbyMessage>> _groupMessages = {};
  final Map<String, Map<String, int>> _groupProgress = {};
  final Map<String, _PeerConn> _conns = {};
  final Map<String, _IncomingFile> _incoming = {};
  final Map<String, Future<String?>> _dialing = {};

  /// 正在这条连接上发文件的引用计数（同一连接可能同时发多个文件）。
  final Map<_PeerConn, int> _busyConns = {};

  /// 扫码加入群聊时等待邀请者回执的请求（key 为请求 id）。
  final Map<String, _PendingGroupJoin> _pendingGroupJoins = {};
  Future<NearbyGroupJoinResult>? _joinInFlight;

  /// 单聊文件传输中的平滑速率（仅内存，完成/失败后清理）。
  final Map<String, NearbyTransferMeter> _transferMeters = {};

  NearbyDiscovery? _discovery;
  ServerSocket? _server;
  int _port = 0;
  List<String> _localIps = [];
  int _pageDepth = 0;
  bool _foreground = true;
  bool _initialized = false;
  bool _disposed = false;
  Timer? _timer;
  DateTime _lastAnnounce = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastPing = DateTime.fromMillisecondsSinceEpoch(0);
  int _seq = 0;

  String selfId = '';

  /// 当前打开的会话（仅内存），供文件共享页「发送给朋友」等外部入口使用。
  String activeChatId = '';

  /// 一次分享流程中的临时待发内容；选完目标或取消后立即清空。
  NearbyPendingShare? pendingShare;

  /// 收到分享、需要弹出目标选择面板时回调（由 App 注入导航）。
  void Function()? onPresentShareTargets;

  bool get initialized => _initialized;
  bool get pageVisible => _pageDepth > 0;

  /// 近聊连接开关是否开启（默认开启）。
  bool get enabled => _enabled;

  /// 当前是否允许对外发现和监听：开关开启、停留在近聊页面且应用在前台。
  bool get _present =>
      _enabled && _pageDepth > 0 && _foreground && !_disposed;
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

  /// 群聊邀请二维码：包含当前展示者的地址与群信息，不含成员名单。
  /// 未连接局域网或群不存在时返回空串。
  String groupQrPayload(String groupId) {
    final group = _groups[groupId];
    final ip = lanIp;
    if (group == null || ip.isEmpty || _port <= 0) return '';
    return nearbyGroupQrPayload(
      ip: ip,
      port: _port,
      id: selfId,
      name: deviceName(),
      platform: currentPlatformName(),
      groupId: group.id,
      groupName: group.displayName,
    );
  }

  NearbyDevice? device(String id) => _devices[id];

  List<NearbyMessage> messagesOf(String peerId) =>
      List.unmodifiable(_messages[peerId] ?? const <NearbyMessage>[]);

  /// 单聊文件传输的平滑速度（字节/秒）；尚未采样完成时返回 null。
  double? transferSpeedFor(String messageId) =>
      _transferMeters[messageId]?.bytesPerSecond;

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
    await _recoverNearbyFiles();
    if (_enabled) await _ensureServer();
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
  // 生命周期：近聊模块任一页面在前台时保持低频发现；开关关闭或切后台立即停用。

  /// 设置里改了端口后立即生效：关掉旧监听，按新端口重新绑定。
  /// 已建立的连接是 accept 出来的独立 socket，不受影响，只有新连接走新端口。
  Future<void> applyPreferredPort(int port) async {
    if (port == preferredPort && _server != null) return;
    preferredPort = port;
    final server = _server;
    _server = null;
    _port = 0;
    await server?.close();
    if (_enabled && _pageDepth > 0 && _foreground && !_disposed) {
      await _ensureServer();
    }
    if (!_disposed) _notify();
  }

  /// 进入近聊模块页面（列表 / 单聊 / 群聊）时登记。
  /// 只要还有任一页面在前台且开关开启，就保持发现与监听，便于断线重连。
  void enterNearby() {
    _pageDepth++;
    if (_pageDepth == 1) _syncPresence();
  }

  /// 离开近聊模块页面时注销；全部离开后停止发现。
  void leaveNearby() {
    if (_pageDepth <= 0) return;
    _pageDepth--;
    if (_pageDepth == 0) _syncPresence();
  }

  /// 切换近聊连接开关。关闭立即停发现、关监听、断开全部连接并拒绝入站；
  /// 开启后在停留在近聊页且前台时恢复监听与低频公告。
  Future<void> setEnabled(bool enabled) async {
    if (_enabled == enabled) return;
    _enabled = enabled;
    onEnabledChanged?.call(enabled);
    if (!enabled) {
      await _stopDiscovery();
      _disconnectAll();
      final server = _server;
      _server = null;
      _port = 0;
      await server?.close();
      if (!_disposed) _notify();
      return;
    }
    if (!_disposed) _notify();
    await refreshLocalIps();
    if (!_enabled || !_foreground || _disposed) return;
    await _ensureServer();
    if (!_enabled || !_foreground || _disposed) return;
    await _startDiscovery();
    if (!_disposed) _notify();
  }

  void _syncPresence() {
    if (_present) {
      unawaited(() async {
        await refreshLocalIps();
        if (!_present) return;
        await _ensureServer();
        if (!_present) return;
        await _startDiscovery();
        if (!_disposed) _notify();
      }());
    } else {
      unawaited(_stopDiscovery());
    }
  }

  void setAppForeground(bool foreground) {
    if (_foreground == foreground) return;
    _foreground = foreground;
    if (!foreground) {
      unawaited(_stopDiscovery());
      // 正在传文件时先保留已有连接，短暂切后台/锁屏回来还能接着传；
      // 传输结束后若仍在后台，由 _disposeBackgroundConnectionsIfIdle 收回。
      if (!transferActive) _disconnectAll();
      final server = _server;
      _server = null;
      _port = 0;
      unawaited(server?.close() ?? Future.value());
      _notify();
    } else {
      unawaited(() async {
        await refreshLocalIps();
        if (!_enabled || !_foreground || _disposed) {
          if (!_disposed) _notify();
          return;
        }
        await _ensureServer();
        if (!_enabled || !_foreground || _disposed) return;
        await _startDiscovery();
        if (!_disposed) _notify();
      }());
    }
  }

  /// 设置里改了发现端口后立即生效：正在发现时重启一次，不打断已有连接。
  Future<void> applyPreferredDiscoveryPort(int port) async {
    if (port == discoveryPort) return;
    discoveryPort = port;
    if (_present) {
      await _stopDiscovery();
      await _startDiscovery();
    }
    if (!_disposed) _notify();
  }

  Future<void> _startDiscovery() async {
    if (_discovery != null || !_present) return;
    final d = NearbyDiscovery()
      ..selfId = selfId
      ..onAnnouncement = _onAnnouncement;
    try {
      await d.start(selfId: selfId, port: discoveryPort);
    } catch (_) {
      return;
    }
    if (!_present) {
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
    if (d == null || !_present) return;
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

    if (_present &&
        _discovery != null &&
        now.difference(_lastAnnounce) >= const Duration(seconds: 2)) {
      unawaited(_announceNow());
    }

    if (_foreground && now.difference(_lastPing) >= const Duration(seconds: 5)) {
      _lastPing = now;
      for (final entry in _conns.entries.toList()) {
        final conn = entry.value.conn;
        if (now.difference(conn.lastInbound) > _nearbyStaleConnTimeout &&
            !_connBusy(entry.value)) {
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
    if (!_enabled || !_foreground || _disposed) {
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
        if (old != null) {
          if (old.ephemeral) {
            _devices.remove(requestedPeerId);
          } else if (old.link == NearbyLink.connecting) {
            // 对端设备 id 已变化（如重装、清除数据），旧记录不能停在“连接中”，
            // 否则界面点击会被当成正在连接而无法重试。
            old.link = NearbyLink.disconnected;
          }
          _saveDevices();
          _notify();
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
    // 拨号期间开关被关闭或切到后台：不再接受这条新连接。
    if (!_enabled || !_foreground || _disposed) return null;
    final peerId = info.id;
    final existing = _conns[peerId];
    if (existing != null && !existing.conn.closed) {
      // 旧连接已明显僵死（长时间无入站且没有传输在进行）时，新连接直接顶掉它，
      // 避免对方重试/重连时被去重规则挡在门外。
      final replaceable = !_connBusy(existing) && _isConnStale(existing);
      if (!replaceable) {
        // 双方同时互连时只保留约定的那一条（发起方 id 较小者保留），
        // 纯内部规则，不暴露成界面状态。
        final preferOutbound = selfId.compareTo(peerId) < 0;
        if (outbound != preferOutbound) return null;
      }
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
    } catch (e) {
      // 连接关闭或协议错误，统一走清理；调试包留痕，便于定位传输中断原因。
      if (kDebugMode) {
        debugPrint('[Nearby] 读取连接结束 peer=${pc.peerId}: $e');
      }
    } finally {
      _onConnClosed(pc);
    }
  }

  void _onConnClosed(_PeerConn pc) {
    // 读端已结束，写端也一并关闭，避免发送方继续往失效连接写数据。
    unawaited(pc.conn.close());
    for (final c in pc.conn.pendingAcks.values) {
      if (!c.isCompleted) c.completeError(const SocketException('连接已关闭'));
    }
    pc.conn.pendingAcks.clear();
    _failPendingGroupJoinsForPeer(pc.peerId);
    // 无论是否仍是当前连接，都要中止这条连接上未传完的文件。
    // 否则主动清理（切后台/超时/替换连接）时消息会永远停在“接收中”。
    for (final entry in _incoming.entries.toList()) {
      final inc = entry.value;
      if (!identical(inc.owner, pc)) continue;
      _incoming.remove(entry.key);
      unawaited(_abortIncoming(inc));
    }
    final current = _conns[pc.peerId];
    if (!identical(current, pc)) return;
    _conns.remove(pc.peerId);
    final d = _devices[pc.peerId];
    if (d != null && d.link != NearbyLink.disconnected) {
      d.link = NearbyLink.disconnected;
    }
    _notify();
  }

  Future<void> _abortIncoming(_IncomingFile inc) async {
    if (inc.groupId.isEmpty) _transferMeters.remove(inc.msg.id);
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
    _disposeBackgroundConnectionsIfIdle();
  }

  void _failPendingGroupJoinsForPeer(String peerId) {
    for (final entry in _pendingGroupJoins.entries.toList()) {
      if (peerId.isNotEmpty && entry.value.peerId != peerId) continue;
      _pendingGroupJoins.remove(entry.key);
      final completer = entry.value.completer;
      if (!completer.isCompleted) {
        completer.complete(const _GroupJoinReply.closed());
      }
    }
  }

  void _disconnectAll() {
    if (_conns.isEmpty) return;
    final entries = _conns.entries.toList();
    _conns.clear();
    _failPendingGroupJoinsForPeer('');
    for (final e in entries) {
      final d = _devices[e.key];
      if (d != null) d.link = NearbyLink.disconnected;
      unawaited(e.value.conn.close());
    }
    _notify();
  }

  /// 后台且已没有进行中的传输时收回连接，保持“后台不保持连接”的既有行为。
  void _disposeBackgroundConnectionsIfIdle() {
    if (_foreground || transferActive || _disposed) return;
    _disconnectAll();
  }

  /// 点设备连接；成功返回对端 id（可能和请求 id 不同，以握手为准），失败返回 null。
  Future<String?> connectDevice(NearbyDevice device) {
    if (!_enabled || _disposed) return Future.value(null);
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

  /// 聊天页「重连」：清理可能残留的半开连接，补发一次 hello，
  /// 用最新地址拨号；拨号期间地址被公告刷新过则用新地址再试一次。
  Future<String?> reconnectDevice(String peerId) async {
    if (_disposed || !_enabled) return null;
    final device = _devices[peerId];
    if (device == null) return null;
    if (device.isConnected) return peerId;
    final running = _dialing[device.id];
    if (running != null) return running;
    // 界面已显示断开，但底层可能还留着半开连接；先清掉，避免握手完成后
    // 的去重规则把新连接误拒。
    final stale = _conns.remove(peerId);
    if (stale != null) {
      unawaited(stale.conn.close());
      final d = _devices[peerId];
      if (d != null && d.link != NearbyLink.disconnected) {
        d.link = NearbyLink.disconnected;
        _notify();
      }
    }
    unawaited(_announceNow());
    final ip = device.ip;
    final port = device.port;
    final first = await connectDevice(device);
    if (first != null) return first;
    if (_disposed || !_enabled) return null;
    var cur = _devices[peerId];
    if (cur == null) return null;
    var moved = _addressChanged(cur, ip, port);
    if (!moved) {
      // 首次失败时对方的新公告可能刚到或马上到，等一小会儿再决定是否重试。
      final deadline = DateTime.now().add(const Duration(milliseconds: 1200));
      while (!_disposed && _enabled && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 150));
        cur = _devices[peerId];
        if (cur == null) return null;
        // 双方同时重连时，对方的入站连接可能已经建立成功。
        if (cur.isConnected) return peerId;
        if (_addressChanged(cur, ip, port)) {
          moved = true;
          break;
        }
      }
    }
    if (cur == null) return null;
    if (cur.isConnected) return peerId;
    if (!moved) return null;
    return connectDevice(cur);
  }

  static bool _addressChanged(NearbyDevice d, String ip, int port) =>
      d.ip.isNotEmpty && d.port > 0 && (d.ip != ip || d.port != port);

  /// 手动地址 / 扫码连接。成功返回对端 id，失败返回 null。
  Future<String?> connectAddress(String raw) async {
    if (!_enabled || _disposed) return null;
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
    if (!_enabled || _disposed) return null;
    final existing = _usableConn(peerId);
    if (existing != null) return existing;
    final d = _devices[peerId];
    if (d == null || d.ip.isEmpty || d.port <= 0) return null;
    final id = await connectDevice(d);
    if (id == null) return null;
    return _conns[id];
  }

  /// 连接上是否有正在进行的文件收发。
  bool _connBusy(_PeerConn pc) =>
      (_busyConns[pc] ?? 0) > 0 ||
      _incoming.values.any((inc) => identical(inc.owner, pc));

  bool _isConnStale(_PeerConn pc) =>
      DateTime.now().difference(pc.conn.lastInbound) > _nearbyStaleConnTimeout;

  void _beginConnBusy(_PeerConn pc) {
    _busyConns[pc] = (_busyConns[pc] ?? 0) + 1;
  }

  void _endConnBusy(_PeerConn pc) {
    final next = (_busyConns[pc] ?? 0) - 1;
    if (next <= 0) {
      _busyConns.remove(pc);
    } else {
      _busyConns[pc] = next;
    }
  }

  /// 取可立即复用的连接；已关闭或疑似半开的连接会被丢弃，返回 null 触发重新拨号。
  _PeerConn? _usableConn(String peerId) {
    final existing = _conns[peerId];
    if (existing == null) return null;
    if (existing.conn.closed) {
      _conns.remove(peerId);
      return null;
    }
    if (!_connBusy(existing) && _isConnStale(existing)) {
      _dropConn(existing);
      return null;
    }
    return existing;
  }

  /// 丢弃一条连接并同步界面状态；读循环结束后仍会走 [_onConnClosed] 做幂等清理。
  void _dropConn(_PeerConn pc) {
    final wasCurrent = identical(_conns[pc.peerId], pc);
    if (wasCurrent) _conns.remove(pc.peerId);
    unawaited(pc.conn.close());
    if (wasCurrent) {
      final d = _devices[pc.peerId];
      if (d != null && d.link != NearbyLink.disconnected) {
        d.link = NearbyLink.disconnected;
      }
    }
    _notify();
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
      d.lastMessage = _summaryOf(msg);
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
      final name = safeFileName(p.basename(path));
      final storedPath = await _adoptOwnedFile(path);
      File file;
      int size;
      try {
        file = File(storedPath);
        if (!await file.exists()) continue;
        size = await file.length();
      } catch (_) {
        continue;
      }
      final msg = NearbyMessage(
        id: _newId('f'),
        peerId: peerId,
        mine: true,
        kind: NearbyMessageKind.file,
        fileName: name,
        fileSize: size,
        filePath: storedPath,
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

  /// 为一次语音录制分配托管目录内的文件路径；取消录制时由调用方删除。
  Future<String> newVoiceRecordingPath() async {
    final dir = Directory(_managedOutgoingDir);
    await dir.create(recursive: true);
    return p.join(dir.path, '${_newId('voice')}.m4a');
  }

  Future<bool> sendVoice(String peerId, String path, int voiceMs) async {
    if (voiceMs <= 0) return false;
    final msg = await _buildVoiceMessage(
      id: _newId('v'),
      peerId: peerId,
      path: path,
      voiceMs: voiceMs,
    );
    if (msg == null) return false;
    _appendMessage(msg);
    _notify();
    return _deliverFile(msg);
  }

  Future<bool> sendGroupVoice(String groupId, String path, int voiceMs) async {
    final group = _groups[groupId];
    if (group == null || voiceMs <= 0) return false;
    final msg = await _buildVoiceMessage(
      id: _newId('v'),
      peerId: groupId,
      path: path,
      voiceMs: voiceMs,
      senderId: selfId,
      senderName: deviceName(),
    );
    if (msg == null) return false;
    if (group.members.isEmpty) {
      msg.status = NearbyMessageStatus.sent;
    } else {
      for (final m in group.members) {
        msg.groupDelivery[m.id] = NearbyMessageStatus.sending;
      }
      _groupProgress[msg.id] = {for (final m in group.members) m.id: 0};
    }
    _appendGroupMessage(groupId, msg);
    _storeGroupMessages(groupId);
    _saveGroups();
    _notify();
    if (group.members.isEmpty) return true;
    await Future.wait([
      for (final m in group.members)
        _deliverGroupFileToMember(msg, group, m),
    ]);
    return msg.status == NearbyMessageStatus.sent;
  }

  Future<NearbyMessage?> _buildVoiceMessage({
    required String id,
    required String peerId,
    required String path,
    required int voiceMs,
    String senderId = '',
    String senderName = '',
  }) async {
    final storedPath = await _adoptOwnedFile(path);
    File file;
    int size;
    try {
      file = File(storedPath);
      if (!await file.exists()) return null;
      size = await file.length();
    } catch (_) {
      return null;
    }
    final name = safeFileName(p.basename(storedPath));
    return NearbyMessage(
      id: id,
      peerId: peerId,
      mine: true,
      kind: NearbyMessageKind.file,
      fileName: name,
      fileSize: size,
      filePath: storedPath,
      mime: lookupMimeType(name) ?? 'audio/mp4',
      voiceMs: voiceMs,
      senderId: senderId,
      senderName: senderName,
      status: NearbyMessageStatus.sending,
      ts: DateTime.now().millisecondsSinceEpoch,
    );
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
    _beginConnBusy(pc);
    RandomAccessFile? raf;
    try {
      // 先打开文件再发 file-meta：文件不存在或不可读时不会让接收端开始接收。
      final handle = await File(msg.filePath).open();
      raf = handle;
      await pc.conn.sendFrame({
        't': 'file-meta',
        'id': msg.id,
        'name': msg.fileName,
        'size': msg.fileSize,
        'mime': msg.mime,
        if (msg.isVoice) 'voiceMs': msg.voiceMs,
      });
      final meter = NearbyTransferMeter();
      _transferMeters[msg.id] = meter;
      final chunkHeader = <String, dynamic>{'t': 'file-chunk', 'id': msg.id};
      var sent = 0;
      var sinceFlush = 0;
      var lastNotify = DateTime.now();
      while (sent < msg.fileSize) {
        final remain = msg.fileSize - sent;
        final want = remain < nearbyChunkSize ? remain : nearbyChunkSize;
        // 负载直接读进帧缓冲，不再先读一块再整帧拷贝。
        final read = await pc.conn.sendPayloadFrame(
          chunkHeader,
          want,
          (buffer, offset) => handle.readInto(buffer, offset, offset + want),
          flush: false,
        );
        if (read <= 0) break;
        sent += read;
        sinceFlush += read;
        msg.transferredBytes = sent;
        final now = DateTime.now();
        meter.update(sent, now);
        if (sinceFlush >= nearbyFlushThreshold) {
          sinceFlush = 0;
          await pc.conn.flush();
        }
        if (now.difference(lastNotify).inMilliseconds >=
                _nearbyProgressNotifyMs ||
            sent >= msg.fileSize) {
          lastNotify = now;
          _notify();
        }
      }
      if (sent != msg.fileSize) {
        throw StateError('file size mismatch');
      }
      await pc.conn.sendFrame({'t': 'file-done', 'id': msg.id});
      msg.transferredBytes = msg.fileSize;
      msg.status = NearbyMessageStatus.sent;
      _saveDevices();
      _storeMessages(msg.peerId);
      _notify();
      return true;
    } catch (e) {
      // 通知接收端中止，避免对端一直停在“接收中”。
      if (!pc.conn.closed) {
        unawaited(
          pc.conn
              .sendFrame({'t': 'file-abort', 'id': msg.id})
              .catchError((_) {}),
        );
      }
      if (kDebugMode) {
        debugPrint(
          '[Nearby] 发送文件失败 id=${msg.id} peer=${msg.peerId} '
          'sent=${msg.transferredBytes}/${msg.fileSize}: $e',
        );
      }
      msg.status = NearbyMessageStatus.failed;
      _saveDevices();
      _storeMessages(msg.peerId);
      // 出错连接不再复用：界面如实显示已断开，下次重试重新拨号。
      _dropConn(pc);
      return false;
    } finally {
      _endConnBusy(pc);
      _transferMeters.remove(msg.id);
      try {
        await raf?.close();
      } catch (_) {}
      _disposeBackgroundConnectionsIfIdle();
    }
  }

  Future<bool> retryMessage(String peerId, String messageId) async {
    final msg = _findMessage(peerId, messageId);
    if (msg == null || !msg.mine) return false;
    if (msg.status != NearbyMessageStatus.failed) return false;
    msg.status = NearbyMessageStatus.sending;
    msg.transferredBytes = 0;
    _transferMeters.remove(msg.id);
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
    // 失败后可能残留半开连接：重试前先清掉并重新拨号，避免写进坏连接。
    if (_usableConn(peerId) == null) {
      final reconnected = await reconnectDevice(peerId);
      if (reconnected == null) {
        msg.status = NearbyMessageStatus.failed;
        _storeMessages(peerId);
        _notify();
        return false;
      }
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

  /// 修改群名：本地保存后通过 group-sync 广播；
  /// 接收端只在 group-sync / join-ok 这类显式同步里更新群名。
  void renameGroup(String groupId, String name) {
    final group = _groups[groupId];
    if (group == null) return;
    final trimmed = name.trim();
    final next = trimmed.isEmpty ? '群聊' : trimmed;
    if (next == group.name) return;
    group.name = next;
    _saveGroups();
    _notify();
    unawaited(_syncGroupMembers(group));
  }

  void deleteGroup(String groupId) {
    final removed = _groups.remove(groupId);
    if (removed == null) return;
    _abortIncomingFor(groupId: groupId);
    final messages = _groupMessages.remove(groupId);
    if (messages != null) {
      for (final m in messages) {
        _groupProgress.remove(m.id);
      }
    }
    unawaited(_store.deleteGroupMessages(groupId));
    _saveGroups();
    _notify();
    unawaited(NearbyVoicePlayer.instance.stop());
    _cleanupFilesAfterRemoval(messages ?? const <NearbyMessage>[]);
  }

  void clearGroupMessages(String groupId) {
    final group = _groups[groupId];
    if (group == null) return;
    _abortIncomingFor(groupId: groupId);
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
    unawaited(NearbyVoicePlayer.instance.stop());
    _cleanupFilesAfterRemoval(old ?? const <NearbyMessage>[]);
  }

  /// 中止指定会话/群上仍在进行的接收，避免清空后继续写入孤儿文件。
  void _abortIncomingFor({String peerId = '', String groupId = ''}) {
    for (final entry in _incoming.entries.toList()) {
      final inc = entry.value;
      if (groupId.isNotEmpty) {
        if (inc.groupId != groupId) continue;
      } else {
        if (inc.groupId.isNotEmpty || inc.senderId != peerId) continue;
      }
      _incoming.remove(entry.key);
      unawaited(_abortIncoming(inc));
    }
  }

  String _summaryOf(NearbyMessage msg) {
    if (msg.isVoice) return '[语音]';
    if (msg.kind == NearbyMessageKind.text) return msg.text;
    return '[文件] ${msg.fileName}';
  }

  String _groupSummary(NearbyMessage msg) => _summaryOf(msg);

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

  /// [trustName] 为 true 时允许用头里的 gname 更新已存在群的名字；
  /// 普通文字/文件帧传 false，避免离线成员带着旧名字发消息把群名改回去。
  NearbyGroup? _applyIncomingGroupMeta(
    Map<String, dynamic> h,
    String senderId, {
    String? senderName,
    bool trustName = true,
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
    if (gname.isNotEmpty && trustName) group.name = gname;

    final previous = {for (final m in group.members) m.id: m};
    // 成员名单只增不减：保留本地已有成员，再用收到的名单更新/补充。
    // 这样旧成员离线后携带的旧名单不会把新加入的成员覆盖掉。
    final merged = <String, NearbyGroupMember>{
      for (final m in group.members)
        if (m.id.isNotEmpty && m.id != selfId) m.id: m,
    };
    final roster = h['members'];
    if (roster is List) {
      for (final item in roster) {
        if (item is! Map) continue;
        final m = NearbyGroupMember.fromJson(
          Map<String, dynamic>.from(item),
        );
        if (m.id.isEmpty || m.id == selfId) continue;
        final prev = merged[m.id];
        final d = _devices[m.id];
        final name = m.name.trim().isNotEmpty
            ? m.name.trim()
            : (d != null && d.name.trim().isNotEmpty
                  ? d.name.trim()
                  : (prev?.name ?? ''));
        final platform = m.platform.isNotEmpty
            ? m.platform
            : (d != null && d.platform.isNotEmpty
                  ? d.platform
                  : (prev?.platform ?? ''));
        final ip = m.ip.isNotEmpty
            ? m.ip
            : (d != null && d.ip.isNotEmpty
                  ? d.ip
                  : (prev?.ip ?? ''));
        final port = m.port > 0
            ? m.port
            : (d != null && d.port > 0
                  ? d.port
                  : (prev?.port ?? 0));
        if (prev != null) {
          prev.name = name;
          prev.platform = platform;
          prev.ip = ip;
          prev.port = port;
        } else {
          merged[m.id] = NearbyGroupMember(
            id: m.id,
            name: name,
            platform: platform,
            ip: ip,
            port: port,
          );
        }
      }
    }

    // 发送者一定属于群成员，补上防止旧消息或异常帧导致回复对象缺失。
    if (senderId.isNotEmpty && senderId != selfId) {
      final existing = merged[senderId];
      if (existing == null) {
        final prev = previous[senderId];
        final d = _devices[senderId];
        final name = (senderName ?? '').trim();
        merged[senderId] = NearbyGroupMember(
          id: senderId,
          name: name.isNotEmpty
              ? name
              : (d != null && d.name.trim().isNotEmpty
                    ? d.name.trim()
                    : (prev?.name ?? '')),
          platform: d?.platform ?? prev?.platform ?? '',
          ip: d != null && d.ip.isNotEmpty ? d.ip : (prev?.ip ?? ''),
          port: d != null && d.port > 0 ? d.port : (prev?.port ?? 0),
        );
      } else {
        final typed = (senderName ?? '').trim();
        if (typed.isNotEmpty) existing.name = typed;
        final d = _devices[senderId];
        if (d != null) {
          if (d.name.trim().isNotEmpty) existing.name = d.name.trim();
          if (d.platform.isNotEmpty) existing.platform = d.platform;
          if (d.ip.isNotEmpty) existing.ip = d.ip;
          if (d.port > 0) existing.port = d.port;
        }
      }
    }

    group.members = merged.values.toList();
    _saveGroups();
    return group;
  }

  /// 扫码加入群聊：连接邀请者并发送入群请求，等待回执中的群信息与成员名单。
  Future<NearbyGroupJoinResult> joinGroupByQr(String raw) {
    final running = _joinInFlight;
    if (running != null) return running;
    final future = _doJoinGroupByQr(raw);
    _joinInFlight = future;
    future.whenComplete(() {
      if (identical(_joinInFlight, future)) _joinInFlight = null;
    });
    return future;
  }

  Future<NearbyGroupJoinResult> _doJoinGroupByQr(String raw) async {
    final target = parseNearbyTarget(raw);
    if (target == null || !target.isGroup) {
      return const NearbyGroupJoinResult.failure(
        NearbyGroupJoinError.invalid,
      );
    }
    final gid = target.groupId!;
    if (target.id != null && target.id == selfId) {
      return const NearbyGroupJoinResult.failure(NearbyGroupJoinError.self);
    }
    if (_groups.containsKey(gid)) {
      return NearbyGroupJoinResult.success(gid);
    }
    final peerId = await connectAddress(raw);
    if (peerId == null || peerId.isEmpty) {
      return const NearbyGroupJoinResult.failure(
        NearbyGroupJoinError.unreachable,
      );
    }
    final pc = _conns[peerId];
    if (pc == null || pc.conn.closed) {
      return const NearbyGroupJoinResult.failure(
        NearbyGroupJoinError.unreachable,
      );
    }
    final reqId = _newId('j');
    final pending = _PendingGroupJoin(
      peerId: peerId,
      completer: Completer<_GroupJoinReply>(),
    );
    _pendingGroupJoins[reqId] = pending;
    try {
      await pc.conn.sendFrame({
        't': 'group-join',
        'id': reqId,
        'gid': gid,
        'gname': target.groupName ?? '',
      });
      final reply = await pending.completer.future.timeout(
        const Duration(seconds: 5),
      );
      if (reply.closed) {
        return const NearbyGroupJoinResult.failure(
          NearbyGroupJoinError.unreachable,
        );
      }
      final header = reply.header;
      if (!reply.ok || header == null) {
        return const NearbyGroupJoinResult.failure(
          NearbyGroupJoinError.notFound,
        );
      }
      final d = _devices[peerId];
      final inviterName = d != null && d.name.trim().isNotEmpty
          ? d.name.trim()
          : (target.name ?? '');
      final group = _applyIncomingGroupMeta(
        header,
        peerId,
        senderName: inviterName,
      );
      if (group == null) {
        return const NearbyGroupJoinResult.failure(
          NearbyGroupJoinError.notFound,
        );
      }
      _saveGroups();
      _notify();
      return NearbyGroupJoinResult.success(group.id);
    } on TimeoutException {
      return const NearbyGroupJoinResult.failure(
        NearbyGroupJoinError.timeout,
      );
    } catch (_) {
      return const NearbyGroupJoinResult.failure(
        NearbyGroupJoinError.unreachable,
      );
    } finally {
      _pendingGroupJoins.remove(reqId);
    }
  }

  /// 把群成员变化同步给其他成员；失败忽略，后续群消息还会携带名单兜底。
  Future<void> _syncGroupMembers(
    NearbyGroup group, {
    String excludeId = '',
  }) async {
    final targets = group.members
        .where((m) => m.id != selfId && m.id != excludeId)
        .toList();
    if (targets.isEmpty) return;
    final header = <String, dynamic>{
      't': 'group-sync',
      ..._groupHeaderFields(group),
    };
    await Future.wait([
      for (final member in targets)
        () async {
          try {
            final pc = await _ensureGroupMemberConn(member);
            if (pc == null || pc.conn.closed) return;
            await pc.conn.sendFrame(header);
          } catch (_) {}
        }(),
    ]);
  }

  Future<_PeerConn?> _ensureGroupMemberConn(
    NearbyGroupMember member,
  ) async {
    final existing = _usableConn(member.id);
    if (existing != null) return existing;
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
      _groupProgress.remove(msg.id);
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
    _beginConnBusy(pc);
    RandomAccessFile? raf;
    try {
      final handle = await File(msg.filePath).open();
      raf = handle;
      await pc.conn.sendFrame({
        't': 'file-meta',
        'id': msg.id,
        'name': msg.fileName,
        'size': msg.fileSize,
        'mime': msg.mime,
        if (msg.isVoice) 'voiceMs': msg.voiceMs,
        ..._groupHeaderFields(group),
      });
      final progress = _groupProgress.putIfAbsent(
        msg.id,
        () => {for (final m in group.members) m.id: 0},
      );
      progress[member.id] = 0;
      final chunkHeader = <String, dynamic>{
        't': 'file-chunk',
        'id': msg.id,
        'gid': group.id,
      };
      var sent = 0;
      var sinceFlush = 0;
      var lastNotify = DateTime.now();
      while (sent < msg.fileSize) {
        final remain = msg.fileSize - sent;
        final want = remain < nearbyChunkSize ? remain : nearbyChunkSize;
        final read = await pc.conn.sendPayloadFrame(
          chunkHeader,
          want,
          (buffer, offset) => handle.readInto(buffer, offset, offset + want),
          flush: false,
        );
        if (read <= 0) break;
        sent += read;
        sinceFlush += read;
        progress[member.id] = sent;
        _recalcGroupProgress(msg);
        final now = DateTime.now();
        if (sinceFlush >= nearbyFlushThreshold) {
          sinceFlush = 0;
          await pc.conn.flush();
        }
        if (now.difference(lastNotify).inMilliseconds >=
                _nearbyProgressNotifyMs ||
            sent >= msg.fileSize) {
          lastNotify = now;
          _notify();
        }
      }
      if (sent != msg.fileSize) {
        throw StateError('file size mismatch');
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
    } catch (e) {
      if (!pc.conn.closed) {
        unawaited(
          pc.conn
              .sendFrame({
                't': 'file-abort',
                'id': msg.id,
                'gid': group.id,
              })
              .catchError((_) {}),
        );
      }
      if (kDebugMode) {
        debugPrint(
          '[Nearby] 群文件发送失败 id=${msg.id} gid=${group.id} '
          'member=${member.id}: $e',
        );
      }
      _setGroupMemberStatus(
        group.id,
        msg,
        member.id,
        NearbyMessageStatus.failed,
      );
      _dropConn(pc);
    } finally {
      _endConnBusy(pc);
      try {
        await raf?.close();
      } catch (_) {}
      _disposeBackgroundConnectionsIfIdle();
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
      final name = safeFileName(p.basename(path));
      final storedPath = await _adoptOwnedFile(path);
      File file;
      int size;
      try {
        file = File(storedPath);
        if (!await file.exists()) continue;
        size = await file.length();
      } catch (_) {
        continue;
      }
      final msg = NearbyMessage(
        id: _newId('f'),
        peerId: groupId,
        mine: true,
        kind: NearbyMessageKind.file,
        fileName: name,
        fileSize: size,
        filePath: storedPath,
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
          if (!msg.groupDelivery.containsKey(m.id)) return false;
          final st = msg.groupDelivery[m.id];
          return st == null || st == NearbyMessageStatus.failed;
        })
        .toList();
    final sendTargets = targets;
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
      case 'group-join':
        final reqId = h['id']?.toString() ?? '';
        final gid = h['gid']?.toString() ?? '';
        if (reqId.isEmpty || gid.isEmpty) break;
        final group = _groups[gid];
        if (group == null) {
          unawaited(
            pc.conn
                .sendFrame({
                  't': 'group-join-fail',
                  'id': reqId,
                  'gid': gid,
                })
                .catchError((_) {}),
          );
          break;
        }
        final device = _devices[peerId];
        if (device == null) break;
        final displayName = device.name.trim().isNotEmpty
            ? device.name.trim()
            : device.displayName;
        final index = group.members.indexWhere((m) => m.id == peerId);
        if (index >= 0) {
          group.members[index]
            ..name = displayName
            ..platform = device.platform
            ..ip = device.ip
            ..port = device.port;
        } else {
          group.members.add(
            NearbyGroupMember(
              id: peerId,
              name: displayName,
              platform: device.platform,
              ip: device.ip,
              port: device.port,
            ),
          );
        }
        _saveGroups();
        _notify();
        try {
          await pc.conn.sendFrame({
            't': 'group-join-ok',
            'id': reqId,
            ..._groupHeaderFields(group),
          });
        } catch (_) {}
        unawaited(_syncGroupMembers(group, excludeId: peerId));
        break;
      case 'group-join-ok':
        final reqId = h['id']?.toString() ?? '';
        final pending = _pendingGroupJoins[reqId];
        if (pending != null && !pending.completer.isCompleted) {
          pending.completer.complete(_GroupJoinReply.ok(h));
        }
        break;
      case 'group-join-fail':
        final reqId = h['id']?.toString() ?? '';
        final pending = _pendingGroupJoins[reqId];
        if (pending != null && !pending.completer.isCompleted) {
          pending.completer.complete(const _GroupJoinReply.failed());
        }
        break;
      case 'group-sync':
        final gid = h['gid']?.toString() ?? '';
        if (gid.isEmpty) break;
        final fromName = h['fromName']?.toString().trim() ?? '';
        final group = _applyIncomingGroupMeta(
          h,
          peerId,
          senderName: fromName,
        );
        if (group == null) break;
        _notify();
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
            trustName: false,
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
        final rawVoiceMs = _asInt(h['voiceMs']) ?? 0;
        final voiceMs = rawVoiceMs > 0 ? rawVoiceMs : 0;
        final gid = h['gid']?.toString() ?? '';
        if (id.isEmpty || name.isEmpty || size < 0) break;
        if (gid.isNotEmpty) {
          final fromName = h['fromName']?.toString().trim() ?? '';
          final group = _applyIncomingGroupMeta(
            h,
            peerId,
            senderName: fromName,
            trustName: false,
          );
          if (group == null) break;
          final existingGroupMsg = _findGroupMessage(
            gid,
            id,
            senderId: peerId,
          );
          final incomingKey = _incomingKey(id, gid: gid, senderId: peerId);
          await _abortForeignIncoming(incomingKey, pc);
          if (existingGroupMsg != null &&
              !_canRestartIncoming(existingGroupMsg, incomingKey)) {
            break;
          }
          final groupD = _devices[peerId];
          final groupSenderName = fromName.isNotEmpty
              ? fromName
              : (groupD?.displayName ?? '');
          await _beginIncomingReceive(
            pc,
            id: id,
            name: name,
            size: size,
            mime: mime,
            voiceMs: voiceMs,
            gid: gid,
            senderName: groupSenderName,
            reuse: existingGroupMsg,
          );
          break;
        }
        final existingMsg = _findMessage(peerId, id);
        final incomingKey = _incomingKey(id);
        await _abortForeignIncoming(incomingKey, pc);
        if (existingMsg != null &&
            !_canRestartIncoming(existingMsg, incomingKey)) {
          break;
        }
        _ensurePeerDevice(peerId);
        await _beginIncomingReceive(
          pc,
          id: id,
          name: name,
          size: size,
          mime: mime,
          voiceMs: voiceMs,
          gid: '',
          reuse: existingMsg,
        );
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
          final now = DateTime.now();
          if (inc.groupId.isEmpty) {
            _transferMeters[inc.msg.id]?.update(inc.received, now);
          }
          if (inc.received >= inc.msg.fileSize) {
            await _finishIncoming(key, inc);
          } else {
            if (now.difference(inc.lastNotify).inMilliseconds >=
                _nearbyProgressNotifyMs) {
              inc.lastNotify = now;
              _notify();
            }
          }
        } catch (e) {
          if (kDebugMode) {
            debugPrint('[Nearby] 接收文件块失败 id=$id: $e');
          }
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
      case 'file-abort':
        final id = h['id']?.toString() ?? '';
        final gid = h['gid']?.toString() ?? '';
        final key = _incomingKey(id, gid: gid, senderId: peerId);
        final inc = _incoming.remove(key);
        if (inc != null) await _abortIncoming(inc);
        break;
    }
  }

  String _incomingKey(String id, {String gid = '', String senderId = ''}) {
    return gid.isEmpty ? id : 'g:$gid:$senderId:$id';
  }

  /// 同一文件若还在另一条连接上接收，说明旧连接残留；以新连接为准中止旧接收。
  Future<void> _abortForeignIncoming(String incomingKey, _PeerConn pc) async {
    final inc = _incoming[incomingKey];
    if (inc == null || identical(inc.owner, pc)) return;
    _incoming.remove(incomingKey);
    await _abortIncoming(inc);
  }

  /// 同 id 已存在时能否按“对端重试”重新接收。
  /// 接受：接收端自己记录、文件类、失败或已无活动接收的旧记录，且当前不在接收中。
  bool _canRestartIncoming(NearbyMessage msg, String incomingKey) {
    return !msg.mine &&
        msg.kind == NearbyMessageKind.file &&
        (msg.status == NearbyMessageStatus.failed ||
            msg.status == NearbyMessageStatus.sending) &&
        !_incoming.containsKey(incomingKey);
  }

  /// 开始接收一个文件（新消息或对端重试时复用旧记录）。
  Future<void> _beginIncomingReceive(
    _PeerConn pc, {
    required String id,
    required String name,
    required int size,
    required String mime,
    required int voiceMs,
    required String gid,
    String senderName = '',
    NearbyMessage? reuse,
  }) async {
    final peerId = pc.peerId;
    // 重试时先删旧残留，再取路径，避免新旧同名时把刚创建的文件删掉。
    if (reuse != null) {
      await _deleteFileQuietly(reuse.filePath);
    }
    final savedPath = await _uniqueIncomingPath(
      gid.isEmpty ? peerId : 'group_$gid',
      name,
    );
    RandomAccessFile sink;
    try {
      final f = File(savedPath);
      await f.parent.create(recursive: true);
      sink = await f.open(mode: FileMode.write);
    } catch (_) {
      return;
    }
    // 打开文件期间连接可能已断开（如切后台、关闭开关），此时不能再挂起接收，
    // 否则这条文件会永远停在“接收中”。
    if (pc.conn.closed || !identical(_conns[peerId], pc)) {
      try {
        await sink.close();
      } catch (_) {}
      await _deleteFileQuietly(savedPath);
      if (reuse != null && reuse.status == NearbyMessageStatus.sending) {
        reuse.status = NearbyMessageStatus.failed;
        if (gid.isEmpty) {
          _storeMessages(peerId);
        } else {
          _storeGroupMessages(gid);
          _saveGroups();
        }
        _notify();
      }
      return;
    }
    final resolvedMime = mime.isEmpty
        ? (lookupMimeType(name) ?? 'application/octet-stream')
        : mime;
    final NearbyMessage target;
    if (reuse != null) {
      // 换新路径继续接收，保留历史位置。
      reuse
        ..fileName = name
        ..fileSize = size
        ..mime = resolvedMime
        ..voiceMs = voiceMs
        ..filePath = savedPath
        ..status = NearbyMessageStatus.sending
        ..transferredBytes = 0;
      target = reuse;
    } else {
      target = NearbyMessage(
        id: id,
        peerId: gid.isEmpty ? peerId : gid,
        mine: false,
        kind: NearbyMessageKind.file,
        fileName: name,
        fileSize: size,
        filePath: savedPath,
        mime: resolvedMime,
        voiceMs: voiceMs,
        senderId: gid.isEmpty ? '' : peerId,
        senderName: gid.isEmpty ? '' : senderName,
        status: NearbyMessageStatus.sending,
        ts: DateTime.now().millisecondsSinceEpoch,
      );
      if (gid.isEmpty) {
        _appendMessage(target);
      } else {
        _appendGroupMessage(gid, target);
      }
    }
    final key = _incomingKey(id, gid: gid, senderId: peerId);
    _incoming[key] = _IncomingFile(
      sink: sink,
      msg: target,
      senderId: peerId,
      groupId: gid,
      owner: pc,
    );
    if (gid.isEmpty) {
      _transferMeters[target.id] = NearbyTransferMeter();
      _storeMessages(peerId);
    } else {
      _storeGroupMessages(gid);
      _saveGroups();
    }
    _notify();
  }

  Future<void> _deleteFileQuietly(String path) async {
    if (path.isEmpty) return;
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  Future<void> _finishIncoming(String key, _IncomingFile inc) async {
    _incoming.remove(key);
    if (inc.groupId.isEmpty) _transferMeters.remove(inc.msg.id);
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
    _disposeBackgroundConnectionsIfIdle();
    // 手机端把收到的文件另存到公共 Download/xin.dart.deer，文件管理器里能直接找到；
    // 语音是应用内播放的临时内容，不往公共目录写。
    if (Platform.isAndroid && !inc.msg.isVoice) {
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
    final dir = p.join(paths.nearbyFilesDir, safePeer);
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

  /// 把选择器复制到系统缓存里的文件移动进应用持久目录，
  /// 避免消息长期依赖可被系统清理的缓存副本。桌面端原始路径保持不变。
  Future<String> _adoptOwnedFile(String path) async {
    if (path.isEmpty) return path;
    final normalized = _normalizePath(path);
    final managedDir = _managedOutgoingDir;
    if (_isWithinDir(managedDir, normalized)) return path;
    final tempDir = paths.tempDir;
    final fromTemp =
        tempDir.isNotEmpty && _isWithinDir(tempDir, normalized);
    final fromShared = _isWithinDir(paths.nearbySharedDir, normalized);
    if (!fromTemp && !fromShared) return path;
    try {
      final src = File(path);
      if (!await src.exists()) return path;
      final dir = Directory(managedDir);
      await dir.create(recursive: true);
      final target = await _uniquePathIn(
        managedDir,
        safeFileName(p.basename(path)),
      );
      try {
        final moved = await src.rename(target);
        return moved.path;
      } catch (_) {
        try {
          await src.copy(target);
          try {
            await src.delete();
          } catch (_) {}
          return target;
        } catch (_) {
          return path;
        }
      }
    } catch (_) {
      return path;
    }
  }

  String get _managedOutgoingDir =>
      p.join(paths.nearbyFilesDir, 'outgoing');

  String _normalizePath(String path) {
    try {
      return p.normalize(File(path).absolute.path);
    } catch (_) {
      return p.normalize(path);
    }
  }

  bool _isWithinDir(String dir, String path) {
    if (dir.isEmpty || path.isEmpty) return false;
    final root = _normalizePath(dir);
    final target = _normalizePath(path);
    return p.equals(root, target) || p.isWithin(root, target);
  }

  /// 当前仍被会话、传输中文件或待发草稿引用的文件路径集合。
  Set<String> _referencedFilePaths() {
    final refs = <String>{};
    void add(NearbyMessage m) {
      if (m.filePath.isEmpty) return;
      refs.add(_normalizePath(m.filePath));
    }

    for (final list in _messages.values) {
      list.forEach(add);
    }
    for (final list in _groupMessages.values) {
      list.forEach(add);
    }
    for (final inc in _incoming.values) {
      add(inc.msg);
    }
    for (final path in pendingShare?.files ?? const <String>[]) {
      if (path.isNotEmpty) refs.add(_normalizePath(path));
    }
    return refs;
  }

  /// 正在发送、接收或待发草稿占用的文件路径，删除时需要保留。
  Set<String> _activeFilePaths() {
    final active = <String>{};
    void addMessage(NearbyMessage m) {
      if (m.kind != NearbyMessageKind.file || m.filePath.isEmpty) return;
      if (m.status != NearbyMessageStatus.sending) return;
      active.add(_normalizePath(m.filePath));
    }

    for (final list in _messages.values) {
      list.forEach(addMessage);
    }
    for (final list in _groupMessages.values) {
      list.forEach(addMessage);
    }
    for (final inc in _incoming.values) {
      if (inc.msg.filePath.isNotEmpty) {
        active.add(_normalizePath(inc.msg.filePath));
      }
    }
    for (final path in pendingShare?.files ?? const <String>[]) {
      if (path.isNotEmpty) active.add(_normalizePath(path));
    }
    return active;
  }

  void _cleanupFilesAfterRemoval(Iterable<NearbyMessage> removed) {
    final candidates = <String>{};
    final active = <String>{};
    for (final m in removed) {
      if (m.kind != NearbyMessageKind.file || m.filePath.isEmpty) continue;
      final normalized = _normalizePath(m.filePath);
      if (m.status == NearbyMessageStatus.sending) {
        active.add(normalized);
      } else {
        candidates.add(normalized);
      }
    }
    if (candidates.isEmpty) return;
    unawaited(_deleteUnreferencedFiles(candidates, extraRefs: active));
  }

  Future<int> _deleteUnreferencedFiles(
    Set<String> candidates, {
    Set<String> extraRefs = const {},
  }) async {
    final refs = _referencedFilePaths();
    var deletedBytes = 0;
    for (final path in candidates) {
      if (refs.contains(path) || extraRefs.contains(path)) continue;
      if (!_isWithinDir(paths.nearbyFilesDir, path)) continue;
      try {
        final f = File(path);
        if (!await f.exists()) continue;
        final size = await f.length();
        await f.delete();
        deletedBytes += size;
      } catch (_) {}
    }
    return deletedBytes;
  }

  /// 清理应用启动时残留的暂存/接收文件，以及当前没有任何消息引用的文件。
  Future<void> _recoverNearbyFiles() async {
    try {
      await cleanupNearbyOrphanFiles();
    } catch (_) {}
  }

  /// 列出应用内保存的聊天文件副本（发送、接收与系统分享暂存）。
  Future<List<NearbyManagedFile>> nearbyManagedFiles() async {
    final refs = _referencedFilePaths();
    final active = _activeFilePaths();
    final result = <NearbyManagedFile>[];

    Future<void> scan(
      String root,
      NearbyManagedFileSource Function(String path) sourceOf,
    ) async {
      try {
        final dir = Directory(root);
        if (!await dir.exists()) return;
        await for (final entity in dir.list(
          recursive: true,
          followLinks: false,
        )) {
          if (entity is! File) continue;
          try {
            final stat = await entity.stat();
            final normalized = _normalizePath(entity.path);
            result.add(
              NearbyManagedFile(
                path: entity.path,
                name: p.basename(entity.path),
                size: stat.size,
                modifiedAt: stat.modified,
                source: sourceOf(normalized),
                referenced: refs.contains(normalized),
                active: active.contains(normalized),
              ),
            );
          } catch (_) {}
        }
      } catch (_) {}
    }

    final outgoing = p.join(paths.nearbyFilesDir, 'outgoing');
    await scan(
      paths.nearbyFilesDir,
      (path) => _isWithinDir(outgoing, path)
          ? NearbyManagedFileSource.sent
          : NearbyManagedFileSource.received,
    );
    await scan(paths.nearbySharedDir, (_) => NearbyManagedFileSource.staged);
    return result;
  }

  /// 删除指定的近聊托管文件。
  ///
  /// 只允许删除应用私有托管目录里的文件；使用中的文件和目录外路径会跳过。
  /// 不会修改消息记录，删除被引用的文件后由聊天页按「文件缺失」回退展示。
  Future<NearbyFileDeleteResult> deleteNearbyFiles(
    Iterable<String> filePaths,
  ) async {
    final active = _activeFilePaths();
    var deleted = 0;
    var freedBytes = 0;
    var skipped = 0;
    final seen = <String>{};
    for (final raw in filePaths) {
      if (raw.isEmpty) continue;
      final normalized = _normalizePath(raw);
      if (!seen.add(normalized)) continue;
      final managed =
          _isWithinDir(paths.nearbyFilesDir, normalized) ||
          _isWithinDir(paths.nearbySharedDir, normalized);
      if (!managed || active.contains(normalized)) {
        skipped++;
        continue;
      }
      try {
        final file = File(normalized);
        if (!await file.exists()) {
          skipped++;
          continue;
        }
        final size = await file.length();
        await file.delete();
        deleted++;
        freedBytes += size;
      } catch (_) {
        skipped++;
      }
    }
    if (deleted > 0) _notify();
    return NearbyFileDeleteResult(
      deleted: deleted,
      freedBytes: freedBytes,
      skipped: skipped,
    );
  }

  /// 近聊文件占用（应用私有目录内的托管文件与暂存文件）。
  Future<int> nearbyFilesUsage() async {
    var total = 0;
    for (final dirPath in [paths.nearbyFilesDir, paths.nearbySharedDir]) {
      try {
        final dir = Directory(dirPath);
        if (!await dir.exists()) continue;
        await for (final entity in dir.list(
          recursive: true,
          followLinks: false,
        )) {
          if (entity is! File) continue;
          try {
            total += await entity.length();
          } catch (_) {}
        }
      } catch (_) {}
    }
    return total;
  }

  /// 删除当前没有任何消息（或待发草稿）引用的近聊文件，返回释放的字节数。
  Future<int> cleanupNearbyOrphanFiles() async {
    final refs = _referencedFilePaths();
    var freed = 0;
    for (final dirPath in [paths.nearbyFilesDir, paths.nearbySharedDir]) {
      try {
        final dir = Directory(dirPath);
        if (!await dir.exists()) continue;
        await for (final entity in dir.list(
          recursive: true,
          followLinks: false,
        )) {
          if (entity is! File) continue;
          final normalized = _normalizePath(entity.path);
          if (refs.contains(normalized)) continue;
          try {
            final size = await entity.length();
            await entity.delete();
            freed += size;
          } catch (_) {}
        }
      } catch (_) {}
    }
    return freed;
  }

  int? _asInt(Object? v) {
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v);
    return null;
  }

  // ---------------------------------------------------------------------------
  // 系统分享待发内容

  /// 接收一次分享：文件复制到暂存目录、文字保留，随后弹出目标选择面板。
  /// 不进入常驻草稿状态；新的分享会替换旧的待发内容并清理旧暂存文件。
  Future<void> beginShare({
    String text = '',
    List<String> files = const [],
  }) async {
    final trimmed = text.trim();
    final copied = <String>[];
    if (files.isNotEmpty) {
      final dir = Directory(paths.nearbySharedDir);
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
    final previous = pendingShare;
    pendingShare = NearbyPendingShare(text: trimmed, files: copied);
    if (previous != null) unawaited(_deleteStagedFiles(previous.files));
    _notify();
    onPresentShareTargets?.call();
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
    _abortIncomingFor(peerId: peerId);
    final old = _messages[peerId];
    if (old != null) {
      for (final m in old) {
        _transferMeters.remove(m.id);
      }
    }
    _messages[peerId] = [];
    final d = _devices[peerId];
    if (d != null) {
      d.lastMessage = '';
      d.lastMessageAt = null;
    }
    _storeMessages(peerId);
    _saveDevices();
    _notify();
    unawaited(NearbyVoicePlayer.instance.stop());
    _cleanupFilesAfterRemoval(old ?? const <NearbyMessage>[]);
  }

  /// 删除「最近连接」里的设备：移除设备记录与单聊记录，并清理不再被引用的本地文件。
  /// 只处理已断开且不在附近在线窗口内的设备，冲突时忽略，避免误删正在连接或附近的设备。
  Future<int> deleteRecentDevices(Set<String> ids) async {
    final now = DateTime.now();
    final targets = <String>[];
    for (final id in ids) {
      final d = _devices[id];
      if (d == null) continue;
      if (d.link != NearbyLink.disconnected) continue;
      if (d.isFresh(now)) continue;
      if (_conns.containsKey(id) || _dialing.containsKey(id)) continue;
      targets.add(id);
    }
    if (targets.isEmpty) return 0;

    final removed = <NearbyMessage>[];
    for (final id in targets) {
      _abortIncomingFor(peerId: id);
      final old = _messages.remove(id);
      if (old != null) {
        for (final m in old) {
          _transferMeters.remove(m.id);
        }
        removed.addAll(old);
      }
      _devices.remove(id);
      unawaited(_store.deleteMessages(id));
    }
    _saveDevices();
    _notify();
    if (removed.isNotEmpty) {
      unawaited(NearbyVoicePlayer.instance.stop());
      _cleanupFilesAfterRemoval(removed);
    }
    return targets.length;
  }

  /// 取消本次分享：释放待发内容并删除暂存副本。
  void clearPendingShare() {
    final current = pendingShare;
    if (current == null) return;
    pendingShare = null;
    _notify();
    unawaited(_deleteStagedFiles(current.files));
  }

  Future<void> _deleteStagedFiles(Iterable<String> stagedPaths) async {
    final refs = _referencedFilePaths();
    for (final path in stagedPaths) {
      if (path.isEmpty) continue;
      final normalized = _normalizePath(path);
      if (refs.contains(normalized)) continue;
      if (!_isWithinDir(paths.nearbySharedDir, normalized)) continue;
      try {
        final f = File(normalized);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
  }

  /// 把当前待发内容发送到指定设备或群聊。
  /// 目标不存在时保留待发内容并返回 false；选中后立即释放待发状态，
  /// 发送本身沿用现有单聊/群聊发送逻辑，离线时由现有失败气泡重试。
  Future<bool> sendPendingShare({
    String peerId = '',
    String groupId = '',
  }) async {
    final current = pendingShare;
    if (current == null || current.isEmpty) return false;
    final toGroup = groupId.isNotEmpty;
    if (toGroup) {
      if (group(groupId) == null) return false;
    } else if (peerId.isEmpty || device(peerId) == null) {
      return false;
    }
    pendingShare = null;
    _notify();
    final text = current.text.trim();
    if (text.isNotEmpty) {
      if (toGroup) {
        unawaited(sendGroupText(groupId, text));
      } else {
        unawaited(sendText(peerId, text));
      }
    }
    if (current.files.isNotEmpty) {
      if (toGroup) {
        await sendGroupFiles(groupId, current.files);
      } else {
        await sendFiles(peerId, current.files);
      }
      await _deleteStagedFiles(current.files);
    }
    return true;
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
    if (message.isVoice) {
      if (toGroup) {
        if (!_groups.containsKey(groupId)) return false;
        unawaited(sendGroupVoice(groupId, path, message.voiceMs));
      } else {
        if (!_devices.containsKey(peerId)) return false;
        unawaited(sendVoice(peerId, path, message.voiceMs));
      }
      return true;
    }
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

  /// 是否有文件传输进行中（发送或接收），用于移动端屏幕常亮。
  bool get transferActive =>
      _incoming.isNotEmpty ||
      _transferMeters.isNotEmpty ||
      _groupProgress.isNotEmpty;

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
    _transferMeters.clear();
    _busyConns.clear();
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

  /// 该接收所属连接；连接被清理或替换时据此中止，避免消息卡在“接收中”。
  final _PeerConn owner;
  int received = 0;
  DateTime lastNotify = DateTime.now();

  _IncomingFile({
    required this.sink,
    required this.msg,
    required this.senderId,
    required this.groupId,
    required this.owner,
  });
}

class _GroupJoinReply {
  final bool ok;
  final bool closed;
  final Map<String, dynamic>? header;

  const _GroupJoinReply.ok(this.header) : ok = true, closed = false;

  const _GroupJoinReply.failed() : ok = false, closed = false, header = null;

  const _GroupJoinReply.closed() : ok = false, closed = true, header = null;
}

class _PendingGroupJoin {
  final String peerId;
  final Completer<_GroupJoinReply> completer;

  _PendingGroupJoin({required this.peerId, required this.completer});
}
