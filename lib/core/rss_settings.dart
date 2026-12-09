import 'dart:convert';
import 'dart:io';

import 'helpers.dart';

/// RSS 相关偏好。deer 不用 shared_preferences，和聊天设置一样落在数据目录的 json 文件里。
class RssSettings {
  bool autoSync;
  int syncIntervalMinutes;
  bool autoBackup;
  int keepDays;
  bool markReadOnOpen;
  bool showImages;
  int fontSize;
  double lineHeight;
  int contentWidth;
  bool newestFirst;
  bool wifiOnlyPrefetch;

  /// 公共源池接口配置：在设置里统一填写，清空凭据时推荐页回退本地精选。
  String appKey;
  String appSecret;

  static const defaultAppKey = 'ak-zrss-Vsru4XzEy3NgVK5PknayjUP7n2pxwWSk';
  static const defaultAppSecret =
      'sk-zrss-dnxMmF8QVZjraRWJAZrYyrCyxetb9U6VgtEUBvaQ57oHP9hr';

  /// 公共源池服务地址；默认官方域名，自建服务可在设置里修改。
  String pubrssBaseUrl;

  /// 二维码海报导出质量：standard / high / ultra。
  String qrImageQuality;

  /// 「关于 deer」弹框里四个快捷入口的地址，可在设置里修改。
  String websiteUrl;
  String homepageUrl;
  String sponsorUrl;
  String discoverUrl;

  static const defaultWebsiteUrl = 'https://www.dart.xin';
  static const defaultHomepageUrl = 'https://github.com/zwdart/deer';
  static const defaultSponsorUrl = 'https://github.com/sponsors/zwdart';
  static const defaultDiscoverUrl = 'https://www.dart.xin/pubrss';

  double get qrImageScale => switch (qrImageQuality) {
    'standard' => 1.0,
    'ultra' => 2.0,
    _ => 1.5,
  };

  RssSettings({
    this.autoSync = false,
    this.syncIntervalMinutes = 30,
    this.autoBackup = false,
    this.keepDays = 0,
    this.markReadOnOpen = true,
    this.showImages = true,
    this.fontSize = 17,
    this.lineHeight = 1.75,
    this.contentWidth = 720,
    this.newestFirst = true,
    this.wifiOnlyPrefetch = true,
    this.appKey = defaultAppKey,
    this.appSecret = defaultAppSecret,
    this.pubrssBaseUrl = 'https://www.dart.xin',
    this.qrImageQuality = 'high',
    this.websiteUrl = defaultWebsiteUrl,
    this.homepageUrl = defaultHomepageUrl,
    this.sponsorUrl = defaultSponsorUrl,
    this.discoverUrl = defaultDiscoverUrl,
  });

  Map<String, dynamic> toJson() => {
    'autoSync': autoSync,
    'syncIntervalMinutes': syncIntervalMinutes,
    'autoBackup': autoBackup,
    'keepDays': keepDays,
    'markReadOnOpen': markReadOnOpen,
    'showImages': showImages,
    'fontSize': fontSize,
    'lineHeight': lineHeight,
    'contentWidth': contentWidth,
    'newestFirst': newestFirst,
    'wifiOnlyPrefetch': wifiOnlyPrefetch,
    'appKey': appKey,
    'appSecret': appSecret,
    if (pubrssBaseUrl.isNotEmpty) 'pubrssBaseUrl': pubrssBaseUrl,
    'qrImageQuality': qrImageQuality,
    'websiteUrl': websiteUrl,
    'homepageUrl': homepageUrl,
    'sponsorUrl': sponsorUrl,
    'discoverUrl': discoverUrl,
  };

  factory RssSettings.fromJson(Map<String, dynamic> m, RssSettings d) =>
      RssSettings(
        autoSync: asBool(m['autoSync'], d.autoSync),
        syncIntervalMinutes: asInt(
          m['syncIntervalMinutes'],
          d.syncIntervalMinutes,
        ).clamp(1, 1440),
        autoBackup: asBool(m['autoBackup'], d.autoBackup),
        keepDays: asInt(m['keepDays'], d.keepDays),
        markReadOnOpen: asBool(m['markReadOnOpen'], d.markReadOnOpen),
        showImages: asBool(m['showImages'], d.showImages),
        fontSize: asInt(m['fontSize'], d.fontSize).clamp(13, 26),
        lineHeight: (m['lineHeight'] as num?)?.toDouble() ?? d.lineHeight,
        contentWidth: asInt(m['contentWidth'], d.contentWidth).clamp(480, 1000),
        newestFirst: asBool(m['newestFirst'], d.newestFirst),
        wifiOnlyPrefetch: asBool(m['wifiOnlyPrefetch'], d.wifiOnlyPrefetch),
        appKey: asString(m['appKey'], d.appKey),
        appSecret: asString(m['appSecret'], d.appSecret),
        pubrssBaseUrl:
            asString(m['pubrssBaseUrl'], d.pubrssBaseUrl).trim().isEmpty
            ? d.pubrssBaseUrl
            : asString(m['pubrssBaseUrl'], d.pubrssBaseUrl).trim(),
        qrImageQuality: switch (asString(m['qrImageQuality'])) {
          'standard' => 'standard',
          'ultra' => 'ultra',
          _ => d.qrImageQuality,
        },
        websiteUrl: _link(m['websiteUrl'], d.websiteUrl),
        homepageUrl: _link(m['homepageUrl'], d.homepageUrl),
        sponsorUrl: _link(m['sponsorUrl'], d.sponsorUrl),
        discoverUrl: _link(m['discoverUrl'], d.discoverUrl),
      );

  static String _link(Object? value, String fallback) {
    final text = asString(value).trim();
    return text.isEmpty ? fallback : text;
  }
}

class RssSettingsStore {
  final String path;
  DateTime? lastBackupAt;

  RssSettingsStore(this.path);

  Future<RssSettings> load() async {
    final file = File(path);
    if (!await file.exists()) return RssSettings();
    try {
      final raw = jsonDecode(await file.readAsString());
      if (raw is! Map) return RssSettings();
      final map = Map<String, dynamic>.from(raw);
      final last = map['lastBackupAt'];
      lastBackupAt = last is String ? DateTime.tryParse(last) : null;
      return RssSettings.fromJson(map, RssSettings());
    } catch (_) {
      return RssSettings();
    }
  }

  Future<void> save(RssSettings settings, {DateTime? backupAt}) async {
    if (backupAt != null) lastBackupAt = backupAt;
    final data = settings.toJson();
    final stamp = lastBackupAt;
    if (stamp != null) data['lastBackupAt'] = stamp.toIso8601String();
    await writeAtomic(
      path,
      utf8.encode(const JsonEncoder.withIndent('  ').convert(data)),
    );
  }
}
