import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../services/mobile_bridge.dart';

const nearbyDiscoveryPort = 42223;
const nearbyDiscoveryGroup = '239.255.77.77';

/// 近聊专用的极简发现：只在近聊页可见时收发广播，
/// 负责“看见设备”，连接是否成功一律以 TCP 握手为准。
class NearbyDiscovery {
  RawDatagramSocket? _socket;
  StreamSubscription<RawSocketEvent>? _sub;
  bool _active = false;
  String selfId = '';
  void Function(Map<String, dynamic> data, String ip)? onAnnouncement;

  List<InternetAddress> _broadcasts = const [];
  DateTime? _broadcastsAt;

  bool get active => _active;

  Future<void> start({required String selfId}) async {
    if (_active) return;
    await stop();
    this.selfId = selfId;
    await MobileBridge.acquireMulticast();
    RawDatagramSocket? socket;
    try {
      socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        nearbyDiscoveryPort,
        reuseAddress: true,
        reusePort: true,
      );
    } catch (_) {
      try {
        socket = await RawDatagramSocket.bind(
          InternetAddress.anyIPv4,
          nearbyDiscoveryPort,
          reuseAddress: true,
        );
      } catch (_) {
        try {
          socket = await RawDatagramSocket.bind(
            InternetAddress.anyIPv4,
            0,
            reuseAddress: true,
          );
        } catch (e) {
          await MobileBridge.releaseMulticast();
          return;
        }
      }
    }
    _socket = socket;
    try {
      socket.broadcastEnabled = true;
      socket.multicastLoopback = true;
      socket.multicastHops = 1;
    } catch (_) {}
    final group = InternetAddress(nearbyDiscoveryGroup);
    try {
      socket.joinMulticast(group);
    } catch (_) {}
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLinkLocal: false,
      );
      for (final iface in interfaces) {
        try {
          socket.joinMulticast(group, iface);
        } catch (_) {}
      }
    } catch (_) {}
    _sub = socket.listen(
      (event) {
        if (event != RawSocketEvent.read) return;
        while (true) {
          final dg = socket!.receive();
          if (dg == null) break;
          _handleDatagram(dg);
        }
      },
      onError: (Object e) {
        debugPrint('近聊发现 UDP 错误：$e');
      },
    );
    _active = true;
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
      onAnnouncement?.call(m, dg.address.address);
    } catch (_) {}
  }

  Future<void> send(Map<String, dynamic> payload) async {
    final socket = _socket;
    if (socket == null || !_active) return;
    final bytes = utf8.encode(jsonEncode(payload));
    try {
      socket.send(bytes, InternetAddress(nearbyDiscoveryGroup), nearbyDiscoveryPort);
    } catch (_) {}
    for (final target in await _broadcastTargets()) {
      try {
        socket.send(bytes, target, nearbyDiscoveryPort);
      } catch (_) {}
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
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLinkLocal: false,
      );
      for (final iface in interfaces) {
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
    } catch (_) {}
    _broadcasts = out;
    _broadcastsAt = now;
    return out;
  }

  Future<void> stop() async {
    _active = false;
    await _sub?.cancel();
    _sub = null;
    _socket?.close();
    _socket = null;
    await MobileBridge.releaseMulticast();
  }
}
