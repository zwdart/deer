import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../core/helpers.dart';

/// 同步包里的订阅（只带跨端稳定标识与少量展示字段，不带本地 id / 未读数 / 缓存头）。
class SyncFeed {
  final String url;
  final String title;
  final String siteUrl;
  final String feedType;
  final bool syncEnabled;
  final bool offlineEnabled;
  final int sortOrder;

  const SyncFeed({
    required this.url,
    this.title = '',
    this.siteUrl = '',
    this.feedType = 'rss2',
    this.syncEnabled = true,
    this.offlineEnabled = false,
    this.sortOrder = 0,
  });

  Map<String, dynamic> toJson() => {
        'url': url,
        'title': title,
        'site_url': siteUrl,
        'feed_type': feedType,
        'sync_enabled': syncEnabled,
        'offline_enabled': offlineEnabled,
        'sort_order': sortOrder,
      };

  factory SyncFeed.fromJson(Map<String, dynamic> m) => SyncFeed(
        url: asString(m['url']),
        title: asString(m['title']),
        siteUrl: asString(m['site_url']),
        feedType: asString(m['feed_type'], 'rss2'),
        syncEnabled: asBool(m['sync_enabled'], true),
        offlineEnabled: asBool(m['offline_enabled']),
        sortOrder: asInt(m['sort_order']),
      );
}

/// 同步包里的文件夹：按 name 定位，urls 为成员订阅地址。
class SyncFolder {
  final String name;
  final List<String> urls;

  const SyncFolder(this.name, this.urls);

  Map<String, dynamic> toJson() => {'name': name, 'urls': urls};

  factory SyncFolder.fromJson(Map<String, dynamic> m) => SyncFolder(
        asString(m['name']),
        (m['urls'] as List<dynamic>? ?? const [])
            .map((e) => asString(e))
            .where((e) => e.isNotEmpty)
            .toList(),
      );
}

/// 一篇文章的已读/星标状态，用 (feed_url, guid) 作为跨端业务键。
class SyncState {
  final String url;
  final String guid;
  final bool isRead;
  final bool isStarred;

  const SyncState({
    required this.url,
    required this.guid,
    required this.isRead,
    required this.isStarred,
  });

  Map<String, dynamic> toJson() => {
        'feed_url': url,
        'guid': guid,
        'is_read': isRead,
        'is_starred': isStarred,
      };

  factory SyncState.fromJson(Map<String, dynamic> m) => SyncState(
        url: asString(m['feed_url']),
        guid: asString(m['guid']),
        isRead: asBool(m['is_read']),
        isStarred: asBool(m['is_starred']),
      );
}

/// deer 跨端数据包：gzip(JSON)，只含不可重建的用户资产。
/// 不含正文、图片、本地主键与阅读偏好；用稳定业务键做幂等并集合并。
/// 字段统一使用 snake_case 全称与原生 bool，便于后续扩展与维护。
class RssSyncBundle {
  static const int currentVersion = 1;

  final int version;
  final DateTime createdAt;
  final List<SyncFeed> feeds;
  final List<SyncFolder> folders;
  final List<SyncState> states;
  /// 可选的记事本 CSV 文本（复用 NotesController.exportCsv 的通用格式）。
  final String? notesCsv;

  const RssSyncBundle({
    this.version = currentVersion,
    required this.createdAt,
    required this.feeds,
    required this.folders,
    required this.states,
    this.notesCsv,
  });

  Map<String, dynamic> toJson() => {
        'version': version,
        'created_at': createdAt.toIso8601String(),
        'feeds': feeds.map((f) => f.toJson()).toList(),
        'folders': folders.map((f) => f.toJson()).toList(),
        'states': states.map((s) => s.toJson()).toList(),
        if (notesCsv != null && notesCsv!.isNotEmpty) 'notes_csv': notesCsv,
      };

  Uint8List encode() =>
      Uint8List.fromList(gzip.encode(utf8.encode(jsonEncode(toJson()))));

  /// gzip 自带 CRC32 校验，损坏的压缩包会抛异常。
  static RssSyncBundle decode(Uint8List bytes) {
    final decoded = jsonDecode(utf8.decode(gzip.decode(bytes)));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('sync bundle root is not an object');
    }
    final version = asInt(decoded['version']);
    if (version != currentVersion) {
      throw FormatException('unsupported sync bundle version: $version');
    }
    final at = DateTime.tryParse(asString(decoded['created_at'])) ?? DateTime.now();
    final feeds = (decoded['feeds'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(SyncFeed.fromJson)
        .where((f) => f.url.isNotEmpty)
        .toList();
    final folders = (decoded['folders'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(SyncFolder.fromJson)
        .where((f) => f.name.isNotEmpty && f.urls.isNotEmpty)
        .toList();
    final states = (decoded['states'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(SyncState.fromJson)
        .where((s) => s.url.isNotEmpty && s.guid.isNotEmpty)
        .toList();
    final rawNotes = decoded['notes_csv'];
    final notesCsv = rawNotes is String && rawNotes.isNotEmpty ? rawNotes : null;
    return RssSyncBundle(
      version: version,
      createdAt: at,
      feeds: feeds,
      folders: folders,
      states: states,
      notesCsv: notesCsv,
    );
  }
}
