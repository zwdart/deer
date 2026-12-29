import 'dart:io';

import 'package:path/path.dart' as p;

/// 近聊快传的协议版本（与旧聊天协议互相隔离，互不相认）。
const nearbyProtocolVersion = 2;
const defaultNearbyPort = 42224;
const nearbyFreshWindow = Duration(seconds: 6);

enum NearbyLink { disconnected, connecting, connected }

enum NearbyMessageKind { text, file }

enum NearbyMessageStatus { sending, sent, failed }

class NearbyDevice {
  final String id;
  String name;
  String platform;
  String ip;
  int port;

  /// 最近一次成功建立连接的时间，用于历史直连与排序。
  DateTime? lastConnectedAt;

  String lastMessage;
  DateTime? lastMessageAt;

  /// 最近一次收到广播的时间（仅运行时）；超过窗口即视为不在附近。
  DateTime? seenAt;

  /// 连接状态（仅运行时）。
  NearbyLink link;

  /// 临时设备（例如按地址直连时尚未握手的占位），不落盘。
  bool ephemeral;

  NearbyDevice({
    required this.id,
    this.name = '',
    this.platform = '',
    this.ip = '',
    this.port = 0,
    this.lastConnectedAt,
    this.lastMessage = '',
    this.lastMessageAt,
    this.seenAt,
    this.link = NearbyLink.disconnected,
    this.ephemeral = false,
  });

  bool get isConnected => link == NearbyLink.connected;
  bool get isConnecting => link == NearbyLink.connecting;

  bool isFresh(DateTime now) {
    final seen = seenAt;
    return seen != null && now.difference(seen) <= nearbyFreshWindow;
  }

  bool get hasHistory => lastConnectedAt != null;

  String get displayName {
    if (name.trim().isNotEmpty) return name.trim();
    if (ip.isNotEmpty) return port > 0 ? '$ip:$port' : ip;
    return '未知设备';
  }

  String get platformLabel => nearbyPlatformLabel(platform);

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'platform': platform,
        'ip': ip,
        'port': port,
        if (lastConnectedAt != null)
          'lastConnectedAt': lastConnectedAt!.millisecondsSinceEpoch,
        if (lastMessage.isNotEmpty) 'lastMessage': lastMessage,
        if (lastMessageAt != null)
          'lastMessageAt': lastMessageAt!.millisecondsSinceEpoch,
      };

  factory NearbyDevice.fromJson(Map<String, dynamic> m) {
    int? asMs(Object? v) {
      if (v is num) return v.toInt();
      if (v is String) return int.tryParse(v);
      return null;
    }

    final lc = asMs(m['lastConnectedAt']);
    final lm = asMs(m['lastMessageAt']);
    return NearbyDevice(
      id: m['id']?.toString() ?? '',
      name: m['name']?.toString() ?? '',
      platform: m['platform']?.toString() ?? '',
      ip: m['ip']?.toString() ?? '',
      port: int.tryParse('${m['port']}') ?? 0,
      lastConnectedAt:
          lc == null ? null : DateTime.fromMillisecondsSinceEpoch(lc),
      lastMessage: m['lastMessage']?.toString() ?? '',
      lastMessageAt: lm == null ? null : DateTime.fromMillisecondsSinceEpoch(lm),
    );
  }
}

class NearbyGroupMember {
  final String id;
  String name;
  String platform;
  String ip;
  int port;

  NearbyGroupMember({
    required this.id,
    this.name = '',
    this.platform = '',
    this.ip = '',
    this.port = 0,
  });

  String get displayName {
    final n = name.trim();
    if (n.isNotEmpty) return n;
    if (ip.isNotEmpty) return port > 0 ? '$ip:$port' : ip;
    return id;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        if (name.isNotEmpty) 'name': name,
        if (platform.isNotEmpty) 'platform': platform,
        if (ip.isNotEmpty) 'ip': ip,
        if (port > 0) 'port': port,
      };

  factory NearbyGroupMember.fromJson(Map<String, dynamic> m) {
    return NearbyGroupMember(
      id: m['id']?.toString() ?? '',
      name: m['name']?.toString() ?? '',
      platform: m['platform']?.toString() ?? '',
      ip: m['ip']?.toString() ?? '',
      port: int.tryParse('${m['port']}') ?? 0,
    );
  }
}

class NearbyGroup {
  final String id;
  String name;

  /// 自己以外的成员；自己始终隐含在群里。
  List<NearbyGroupMember> members;
  final int createdAt;
  String lastMessage;
  int? lastMessageAt;

  NearbyGroup({
    required this.id,
    this.name = '',
    List<NearbyGroupMember>? members,
    int? createdAt,
    this.lastMessage = '',
    this.lastMessageAt,
  }) : members = members ?? [],
       createdAt = createdAt ?? DateTime.now().millisecondsSinceEpoch;

  int get memberCount => members.length + 1;

  String get displayName {
    final n = name.trim();
    if (n.isNotEmpty) return n;
    return '群聊';
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'createdAt': createdAt,
        if (members.isNotEmpty)
          'members': [for (final m in members) m.toJson()],
        if (lastMessage.isNotEmpty) 'lastMessage': lastMessage,
        if (lastMessageAt != null) 'lastMessageAt': lastMessageAt,
      };

  factory NearbyGroup.fromJson(Map<String, dynamic> m) {
    final rawMembers = m['members'];
    final members = <NearbyGroupMember>[];
    if (rawMembers is List) {
      for (final item in rawMembers) {
        if (item is! Map) continue;
        final member = NearbyGroupMember.fromJson(
          Map<String, dynamic>.from(item),
        );
        if (member.id.isNotEmpty) members.add(member);
      }
    }
    return NearbyGroup(
      id: m['id']?.toString() ?? '',
      name: m['name']?.toString() ?? '',
      members: members,
      createdAt: int.tryParse('${m['createdAt']}') ?? 0,
      lastMessage: m['lastMessage']?.toString() ?? '',
      lastMessageAt: int.tryParse('${m['lastMessageAt']}'),
    );
  }
}

class NearbyMessage {
  final String id;
  final String peerId;
  final bool mine;
  final NearbyMessageKind kind;
  String text;
  String fileName;
  int fileSize;

  /// 已发送/已接收的字节数，用于进度显示。
  int transferredBytes;
  String filePath;
  String mime;

  /// 语音时长（毫秒）；大于 0 表示这是一条语音消息，复用文件字段与传输通道。
  int voiceMs;
  NearbyMessageStatus status;
  final int ts;

  /// 群消息发送者（单聊可为空）。
  String senderId;
  String senderName;

  /// 群消息逐成员送达状态；为空表示非群发或只有自己。
  final Map<String, NearbyMessageStatus> groupDelivery;

  NearbyMessage({
    required this.id,
    required this.peerId,
    required this.mine,
    required this.kind,
    this.text = '',
    this.fileName = '',
    this.fileSize = 0,
    this.transferredBytes = 0,
    this.filePath = '',
    this.mime = '',
    this.voiceMs = 0,
    this.status = NearbyMessageStatus.sending,
    required this.ts,
    this.senderId = '',
    this.senderName = '',
    Map<String, NearbyMessageStatus>? groupDelivery,
  }) : groupDelivery = groupDelivery ?? <String, NearbyMessageStatus>{};

  double get progress {
    if (fileSize <= 0) return status == NearbyMessageStatus.sent ? 1 : 0;
    return (transferredBytes / fileSize).clamp(0.0, 1.0);
  }

  bool get isImage => mime.toLowerCase().startsWith('image/');

  bool get isVoice => voiceMs > 0;

  Map<String, dynamic> toJson() => {
        'id': id,
        'peerId': peerId,
        'mine': mine,
        'kind': kind.name,
        'text': text,
        'fileName': fileName,
        'fileSize': fileSize,
        'filePath': filePath,
        'mime': mime,
        if (voiceMs > 0) 'voiceMs': voiceMs,
        'status': status.name,
        'ts': ts,
        if (senderId.isNotEmpty) 'senderId': senderId,
        if (senderName.isNotEmpty) 'senderName': senderName,
        if (groupDelivery.isNotEmpty)
          'groupDelivery': {
            for (final entry in groupDelivery.entries)
              entry.key: entry.value.name,
          },
      };

  factory NearbyMessage.fromJson(Map<String, dynamic> m) {
    NearbyMessageKind parseKind(String? s) =>
        s == NearbyMessageKind.file.name
            ? NearbyMessageKind.file
            : NearbyMessageKind.text;
    NearbyMessageStatus parseStatus(String? s) {
      if (s == NearbyMessageStatus.sent.name) return NearbyMessageStatus.sent;
      if (s == NearbyMessageStatus.failed.name) {
        return NearbyMessageStatus.failed;
      }
      // 上次进程退出时还没确认送达的，统一按失败处理，让用户决定是否重试。
      return NearbyMessageStatus.failed;
    }

    final delivery = <String, NearbyMessageStatus>{};
    final rawVoiceMs = int.tryParse('${m['voiceMs']}') ?? 0;
    final rawDelivery = m['groupDelivery'];
    if (rawDelivery is Map) {
      for (final entry in rawDelivery.entries) {
        final id = entry.key.toString();
        if (id.isEmpty) continue;
        delivery[id] = parseStatus(entry.value?.toString());
      }
    }
    return NearbyMessage(
      id: m['id']?.toString() ?? '',
      peerId: m['peerId']?.toString() ?? '',
      mine: m['mine'] == true,
      kind: parseKind(m['kind']?.toString()),
      text: m['text']?.toString() ?? '',
      fileName: m['fileName']?.toString() ?? '',
      fileSize: int.tryParse('${m['fileSize']}') ?? 0,
      transferredBytes: int.tryParse('${m['fileSize']}') ?? 0,
      filePath: m['filePath']?.toString() ?? '',
      mime: m['mime']?.toString() ?? '',
      voiceMs: rawVoiceMs > 0 ? rawVoiceMs : 0,
      status: parseStatus(m['status']?.toString()),
      ts: int.tryParse('${m['ts']}') ?? 0,
      senderId: m['senderId']?.toString() ?? '',
      senderName: m['senderName']?.toString() ?? '',
      groupDelivery: delivery,
    );
  }
}

/// 扫码加入群聊的结果。
enum NearbyGroupJoinError { invalid, self, unreachable, notFound, timeout }

class NearbyGroupJoinResult {
  final String? groupId;
  final NearbyGroupJoinError? error;

  const NearbyGroupJoinResult.success(String this.groupId) : error = null;

  const NearbyGroupJoinResult.failure(NearbyGroupJoinError this.error)
    : groupId = null;

  bool get ok => (groupId ?? '').isNotEmpty;
}

class NearbyDraft {
  final String text;
  final List<String> files;

  const NearbyDraft({this.text = '', this.files = const []});

  bool get isEmpty => text.trim().isEmpty && files.isEmpty;

  String get summary {
    final parts = <String>[];
    if (files.isNotEmpty) parts.add('${files.length}');
    if (text.trim().isNotEmpty) {
      parts.add(text.trim().replaceAll('\n', ' '));
    }
    return parts.join(' · ');
  }
}

class NearbyTarget {
  final String ip;
  final int port;
  final String? id;
  final String? name;
  final String? platform;

  /// 群二维码携带的群信息；普通设备二维码为空。
  final String? groupId;
  final String? groupName;

  const NearbyTarget(
    this.ip,
    this.port, {
    this.id,
    this.name,
    this.platform,
    this.groupId,
    this.groupName,
  });

  bool get isGroup => (groupId ?? '').isNotEmpty;
}

/// 生成设备二维码内容：`deer://nearby?ip=..&port=..&id=..&name=..&platform=..`。
String nearbyQrPayload({
  required String ip,
  required int port,
  required String id,
  required String name,
  required String platform,
}) {
  return Uri(
    scheme: 'deer',
    host: 'nearby',
    queryParameters: {
      'ip': ip,
      'port': '$port',
      'id': id,
      if (name.isNotEmpty) 'name': name,
      if (platform.isNotEmpty) 'platform': platform,
    },
  ).toString();
}

/// 生成群二维码内容：在设备地址基础上增加群 ID 和群名。
/// 不带成员名单，成员变化时二维码不需要更换。
String nearbyGroupQrPayload({
  required String ip,
  required int port,
  required String id,
  required String name,
  required String platform,
  required String groupId,
  String groupName = '',
}) {
  return Uri(
    scheme: 'deer',
    host: 'nearby',
    queryParameters: {
      'ip': ip,
      'port': '$port',
      if (id.isNotEmpty) 'id': id,
      if (name.isNotEmpty) 'name': name,
      if (platform.isNotEmpty) 'platform': platform,
      'gid': groupId,
      if (groupName.isNotEmpty) 'gname': groupName,
    },
  ).toString();
}

/// 解析扫码结果或手动输入的地址：支持二维码 URI，也支持 `IP` / `IP:端口`。
NearbyTarget? parseNearbyTarget(String raw) {
  final s = raw.trim();
  if (s.isEmpty) return null;
  if (s.contains('://')) {
    final uri = Uri.tryParse(s);
    if (uri == null || uri.scheme != 'deer' || uri.host != 'nearby') {
      return null;
    }
    try {
      final ip = (uri.queryParameters['ip'] ?? '').trim();
      final port =
          int.tryParse((uri.queryParameters['port'] ?? '').trim()) ??
          defaultNearbyPort;
      if (!_validIpv4(ip) || !_validPort(port)) return null;
      final id = (uri.queryParameters['id'] ?? '').trim();
      final name = (uri.queryParameters['name'] ?? '').trim();
      final platform = (uri.queryParameters['platform'] ?? '').trim();
      final groupId = (uri.queryParameters['gid'] ?? '').trim();
      final groupName = (uri.queryParameters['gname'] ?? '').trim();
      return NearbyTarget(
        ip,
        port,
        id: id.isEmpty ? null : id,
        name: name.isEmpty ? null : name,
        platform: platform.isEmpty ? null : platform,
        groupId: groupId.isEmpty ? null : groupId,
        groupName: groupName.isEmpty ? null : groupName,
      );
    } catch (_) {
      // 非法百分号编码等畸形内容，解析失败按无效二维码处理。
      return null;
    }
  }
  final parts = s.split(':');
  if (parts.length > 2) return null;
  final ip = parts[0].trim();
  final port = parts.length == 2 && parts[1].trim().isNotEmpty
      ? int.tryParse(parts[1].trim()) ?? -1
      : defaultNearbyPort;
  if (!_validIpv4(ip) || !_validPort(port)) return null;
  return NearbyTarget(ip, port);
}

bool _validIpv4(String ip) {
  final parts = ip.split('.');
  if (parts.length != 4) return false;
  for (final part in parts) {
    final v = int.tryParse(part);
    if (v == null || v < 0 || v > 255) return false;
  }
  return true;
}

bool _validPort(int port) => port > 0 && port <= 65535;

String nearbyPlatformLabel(String platform) {
  switch (platform.toLowerCase()) {
    case 'android':
      return 'Android';
    case 'ios':
      return 'iOS';
    case 'windows':
      return 'Windows';
    case 'macos':
      return 'macOS';
    case 'linux':
      return 'Linux';
    default:
      return platform.isEmpty ? '设备' : platform;
  }
}

String currentPlatformName() {
  if (Platform.isAndroid) return 'android';
  if (Platform.isIOS) return 'ios';
  if (Platform.isWindows) return 'windows';
  if (Platform.isMacOS) return 'macos';
  if (Platform.isLinux) return 'linux';
  return Platform.operatingSystem;
}

String formatFileSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(kb < 10 ? 1 : 0)} KB';
  final mb = kb / 1024;
  if (mb < 1024) return '${mb.toStringAsFixed(mb < 10 ? 1 : 0)} MB';
  final gb = mb / 1024;
  return '${gb.toStringAsFixed(1)} GB';
}

String formatTransferSpeed(double bytesPerSecond) =>
    '${formatFileSize(bytesPerSecond.round())}/s';

String formatTransferDuration(Duration duration) {
  final total = duration.inSeconds < 1 ? 1 : duration.inSeconds;
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final seconds = total % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  if (hours > 0) return '${two(hours)}:${two(minutes)}:${two(seconds)}';
  return '${two(minutes)}:${two(seconds)}';
}

/// 文件传输的平滑速率统计（仅内存），用于显示速度和剩余时间。
class NearbyTransferMeter {
  int _lastBytes;
  DateTime _lastAt;
  double? _bytesPerSecond;

  NearbyTransferMeter({int bytes = 0, DateTime? at})
    : _lastBytes = bytes,
      _lastAt = at ?? DateTime.now();

  double? get bytesPerSecond => _bytesPerSecond;

  /// 累积足够长的采样间隔后更新平滑速度，避免按块抖动。
  void update(
    int bytes,
    DateTime now, {
    Duration minInterval = const Duration(milliseconds: 200),
  }) {
    final elapsed = now.difference(_lastAt).inMilliseconds;
    if (elapsed < minInterval.inMilliseconds) return;
    final delta = bytes - _lastBytes;
    if (delta < 0) {
      _lastBytes = bytes;
      _lastAt = now;
      _bytesPerSecond = null;
      return;
    }
    if (delta > 0) {
      final instant = delta * 1000 / elapsed;
      final previous = _bytesPerSecond;
      _bytesPerSecond = previous == null
          ? instant
          : previous * 0.7 + instant * 0.3;
    }
    _lastBytes = bytes;
    _lastAt = now;
  }
}

/// 近聊托管文件的来源，用于清理缓存页展示。
enum NearbyManagedFileSource { sent, received, staged }

/// 应用内保存的聊天文件副本。
class NearbyManagedFile {
  final String path;
  final String name;
  final int size;
  final DateTime modifiedAt;
  final NearbyManagedFileSource source;

  /// 仍被聊天记录或草稿引用；删除后对应消息将无法打开或转发。
  final bool referenced;

  /// 正在发送、接收或被待发草稿占用，不能删除。
  final bool active;

  const NearbyManagedFile({
    required this.path,
    required this.name,
    required this.size,
    required this.modifiedAt,
    required this.source,
    required this.referenced,
    required this.active,
  });

  bool get deletable => !active;
}

/// 删除托管文件的结果统计。
class NearbyFileDeleteResult {
  final int deleted;
  final int freedBytes;
  final int skipped;

  const NearbyFileDeleteResult({
    this.deleted = 0,
    this.freedBytes = 0,
    this.skipped = 0,
  });
}

/// 取文件名的安全形式：只保留基础名并替换路径分隔符。
String safeFileName(String raw) {
  var name = p.basename(raw).replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
  if (name.isEmpty || name == '.' || name == '..') name = 'file';
  return name;
}
