import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'nearby_models.dart';

class NearbyLoaded {
  final List<NearbyDevice> devices;
  final Map<String, List<NearbyMessage>> messages;
  final List<NearbyGroup> groups;
  final Map<String, List<NearbyMessage>> groupMessages;

  const NearbyLoaded(
    this.devices,
    this.messages, {
    this.groups = const [],
    this.groupMessages = const {},
  });
}

/// 近聊本地存储：设备历史与每个会话的消息各存一个 JSON 文件，
/// 结构简单、可读，不和旧聊天数据库混在一起。
class NearbyStore {
  final String dataDir;
  Future<void> _chain = Future<void>.value();

  NearbyStore(this.dataDir);

  String get devicesPath => p.join(dataDir, 'nearby_devices.json');
  String get messagesDir => p.join(dataDir, 'nearby_messages');
  String get groupsPath => p.join(dataDir, 'nearby_groups.json');
  String get groupMessagesDir => p.join(dataDir, 'nearby_group_messages');

  Future<NearbyLoaded> load() async {
    final devices = <NearbyDevice>[];
    try {
      final f = File(devicesPath);
      if (await f.exists()) {
        final raw = jsonDecode(await f.readAsString());
        if (raw is List) {
          for (final item in raw) {
            if (item is Map) {
              final d = NearbyDevice.fromJson(Map<String, dynamic>.from(item));
              if (d.id.isNotEmpty) devices.add(d);
            }
          }
        }
      }
    } catch (_) {}

    final messages = await _loadMessages(messagesDir);

    final groups = <NearbyGroup>[];
    try {
      final f = File(groupsPath);
      if (await f.exists()) {
        final raw = jsonDecode(await f.readAsString());
        if (raw is List) {
          for (final item in raw) {
            if (item is! Map) continue;
            final g = NearbyGroup.fromJson(Map<String, dynamic>.from(item));
            if (g.id.isNotEmpty) groups.add(g);
          }
        }
      }
    } catch (_) {}
    final groupMessages = await _loadMessages(groupMessagesDir);
    return NearbyLoaded(
      devices,
      messages,
      groups: groups,
      groupMessages: groupMessages,
    );
  }

  Future<Map<String, List<NearbyMessage>>> _loadMessages(String dirPath) async {
    final messages = <String, List<NearbyMessage>>{};
    try {
      final dir = Directory(dirPath);
      if (await dir.exists()) {
        await for (final entity in dir.list()) {
          if (entity is! File || !entity.path.endsWith('.json')) continue;
          try {
            final raw = jsonDecode(await entity.readAsString());
            if (raw is! List) continue;
            for (final item in raw) {
              if (item is! Map) continue;
              final m = NearbyMessage.fromJson(Map<String, dynamic>.from(item));
              if (m.id.isEmpty || m.peerId.isEmpty) continue;
              messages.putIfAbsent(m.peerId, () => []).add(m);
            }
          } catch (_) {}
        }
      }
    } catch (_) {}
    for (final list in messages.values) {
      list.sort((a, b) => a.ts.compareTo(b.ts));
    }
    return messages;
  }

  String _messageFileIn(String dirPath, String id) {
    final safe = Uri.encodeComponent(id).replaceAll('%', '_');
    return p.join(dirPath, '$safe.json');
  }

  String _messageFile(String peerId) => _messageFileIn(messagesDir, peerId);

  Future<void> _enqueue(Future<void> Function() task) {
    final next = _chain.then((_) async {
      try {
        await task();
      } catch (_) {}
    });
    _chain = next;
    return next;
  }

  Future<void> saveDevices(List<NearbyDevice> devices) {
    final data = jsonEncode([
      for (final d in devices)
        if (!d.ephemeral) d.toJson(),
    ]);
    return _enqueue(() async {
      await Directory(dataDir).create(recursive: true);
      await File(devicesPath).writeAsString(data, flush: true);
    });
  }

  Future<void> saveMessages(String peerId, List<NearbyMessage> messages) {
    final data = jsonEncode([for (final m in messages) m.toJson()]);
    return _enqueue(() async {
      await Directory(messagesDir).create(recursive: true);
      await File(_messageFile(peerId)).writeAsString(data, flush: true);
    });
  }

  Future<void> saveGroups(List<NearbyGroup> groups) {
    final data = jsonEncode([for (final g in groups) g.toJson()]);
    return _enqueue(() async {
      await Directory(dataDir).create(recursive: true);
      await File(groupsPath).writeAsString(data, flush: true);
    });
  }

  Future<void> saveGroupMessages(String groupId, List<NearbyMessage> messages) {
    final data = jsonEncode([for (final m in messages) m.toJson()]);
    return _enqueue(() async {
      await Directory(groupMessagesDir).create(recursive: true);
      await File(
        _messageFileIn(groupMessagesDir, groupId),
      ).writeAsString(data, flush: true);
    });
  }

  Future<void> deleteMessages(String peerId) {
    return _enqueue(() async {
      final f = File(_messageFile(peerId));
      if (await f.exists()) await f.delete();
    });
  }

  Future<void> deleteGroupMessages(String groupId) {
    return _enqueue(() async {
      final f = File(_messageFileIn(groupMessagesDir, groupId));
      if (await f.exists()) await f.delete();
    });
  }

  Future<void> flush() => _chain;
}
