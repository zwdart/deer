import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../services/mobile_bridge.dart';

const nearbyDiscoveryPort = 42223;
const nearbyDiscoveryGroup = '239.255.77.77';

/// 一个发现通道：绑定的 socket 与它负责发送的端口。
/// 自定义端口和默认端口各占一个通道，收包端口与发包端口必须一致。
class _DiscoveryChannel {
  final RawDatagramSocket socket;
  final int port;

  const _DiscoveryChannel(this.socket, this.port);
}

/// 近聊专用的极简发现：只在近聊页可见时收发广播，
/// 负责“看见设备”，连接是否成功一律以 TCP 握手为准。
class NearbyDiscovery {
  final List<_DiscoveryChannel> _channels = [];
  final List<StreamSubscription<RawSocketEvent>> _subs = [];
  bool _active = false;
  String selfId = '';
  void Function(Map<String, dynamic> data, String ip)? onAnnouncement;

  /// 自定义端口与默认端口会各收到一次相同的公告，这里按设备 id 去重。
  final Map<String, int> _recentAnnouncements = {};

  List<InternetAddress> _broadcasts = const [];
  DateTime? _broadcastsAt;

  bool get active => _active;

  /// [port] 是设置在用的发现端口；默认端口始终保留，
  /// 这样对方改没改端口都不影响互相发现，自定义端口只在默认端口被封时起作用。
  Future<void> start({
    required String selfId,
    int port = nearbyDiscoveryPort,
  }) async {
    if (_active) return;
    await stop();
    this.selfId = selfId;
    await MobileBridge.acquireMulticast();
    for (final p in {port, nearbyDiscoveryPort}) {
      final socket = await _bind(p);
      if (socket == null) continue;
      _channels.add(_DiscoveryChannel(socket, p));
    }
    if (_channels.isEmpty) {
      // 两个端口都被占用时退回随机端口：只能发不能收，和以前的行为一致。
      final socket = await _bind(0);
      if (socket == null) {
        await MobileBridge.releaseMulticast();
        return;
      }
      _channels.add(_DiscoveryChannel(socket, nearbyDiscoveryPort));
    }
    final group = InternetAddress(nearbyDiscoveryGroup);
    final interfaces = await _ipv4Interfaces();
    for (final channel in _channels) {
      final socket = channel.socket;
      try {
        socket.broadcastEnabled = true;
        socket.multicastLoopback = true;
        socket.multicastHops = 1;
      } catch (_) {}
      try {
        socket.joinMulticast(group);
      } catch (_) {}
      for (final iface in interfaces) {
        try {
          socket.joinMulticast(group, iface);
        } catch (_) {}
      }
      _subs.add(
        socket.listen(
          (event) {
            if (event != RawSocketEvent.read) return;
            while (true) {
              final dg = socket.receive();
              if (dg == null) break;
              _handleDatagram(dg);
            }
          },
          onError: (Object e) {
            debugPrint('近聊发现 UDP 错误：$e');
          },
        ),
      );
    }
    _active = true;
  }

  Future<RawDatagramSocket?> _bind(int port) async {
    try {
      return await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        port,
        reuseAddress: true,
        reusePort: true,
      );
    } catch (_) {}
    try {
      return await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        port,
        reuseAddress: true,
      );
    } catch (_) {}
    return null;
  }

  Future<List<NetworkInterface>> _ipv4Interfaces() async {
    try {
      return await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLinkLocal: false,
      );
    } catch (_) {
      return const [];
    }
  }

  void _handleDatagram(Datagram dg) {
    if (dg.data.length > 4096) return;
    try {
      final raw = jsonDecode(utf8.decode(dg.data));
      if (raw is! Map) return;
      final m = Map<String, dynamic>.from(raw);
      if (m['app']?.toString() != 'deer') return;
      if (m['v']?.toString() != '2') return;
      final id = m['id']?.toString() ?? '';
      if (id.isEmpty || id == selfId) return;
      // 同一台设备的公告会从两个通道各来一次，短时间内只处理一次。
      final now = DateTime.now().millisecondsSinceEpoch;
      final last = _recentAnnouncements[id];
      if (last != null && now - last < 300) return;
      if (_recentAnnouncements.length > 200) {
        _recentAnnouncements.removeWhere((_, at) => now - at > 60000);
      }
      _recentAnnouncements[id] = now;
      onAnnouncement?.call(m, dg.address.address);
    } catch (_) {}
  }

  Future<void> send(Map<String, dynamic> payload) async {
    if (!_active || _channels.isEmpty) return;
    final bytes = utf8.encode(jsonEncode(payload));
    final group = InternetAddress(nearbyDiscoveryGroup);
    final targets = await _broadcastTargets();
    for (final channel in _channels) {
      try {
        channel.socket.send(bytes, group, channel.port);
      } catch (_) {}
      for (final target in targets) {
        try {
          channel.socket.send(bytes, target, channel.port);
        } catch (_) {}
      }
    }
  }

  Future<List<InternetAddress>> _broadcastTargets() async {
    final now = DateTime.now();
    final cachedAt = _broadcastsAt;
    if (cachedAt != null &&
        now.difference(cachedAt) < const Duration(seconds: 10)) {
      return _broadcasts;
    }
    final out = <InternetAddress>[];
    final seen = <String>{};
    for (final iface in await _ipv4Interfaces()) {
      for (final addr in iface.addresses) {
        final raw = addr.rawAddress;
        if (raw.length != 4) continue;
        final a = raw[0], b = raw[1];
        // 同一网段常见的 /24 与 /16 广播地址都发一份，降低掩码假设导致的漏收。
        final candidates = <String>[
          '$a.$b.${raw[2]}.255',
          if (!(a == 127)) '$a.$b.255.255',
        ];
        for (final c in candidates) {
          if (seen.add(c)) out.add(InternetAddress(c));
        }
      }
    }
    _broadcasts = out;
    _broadcastsAt = now;
    return out;
  }

  Future<void> stop() async {
    _active = false;
    for (final sub in _subs) {
      await sub.cancel();
    }
    _subs.clear();
    for (final channel in _channels) {
      channel.socket.close();
    }
    _channels.clear();
    _recentAnnouncements.clear();
    await MobileBridge.releaseMulticast();
  }
}
