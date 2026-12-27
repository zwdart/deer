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

  /// 正式环境的公共源池接口配置；清空凭据时推荐页回退本地精选。
  String appKey;
  String appSecret;

  static const defaultAppKey = 'ak-zrss-Vsru4XzEy3NgVK5PknayjUP7n2pxwWSk';
  static const defaultAppSecret =
      'sk-zrss-dnxMmF8QVZjraRWJAZrYyrCyxetb9U6VgtEUBvaQ57oHP9hr';

  /// 正式环境服务地址；默认官方域名，自建服务可在设置里修改。
  String pubrssBaseUrl;

  /// 测试环境的公共源池接口配置（与正式环境分开保存，互不覆盖）。
  String testAppKey;
  String testAppSecret;
  String testBaseUrl;

  /// 当前激活的公共源池环境：'prod'（正式）或 'test'（测试）。切换即生效。
  String pubrssEnv;

  /// 当前生效环境的接口参数，所有请求方统一读这里。
  ({String baseUrl, String appKey, String appSecret}) get activePubrss =>
      pubrssEnv == 'test'
          ? (
              baseUrl: testBaseUrl,
              appKey: testAppKey,
              appSecret: testAppSecret,
            )
          : (baseUrl: pubrssBaseUrl, appKey: appKey, appSecret: appSecret);

  /// 二维码海报导出质量：standard / high / ultra。
  String qrImageQuality;

  /// 「关于 deer」/ 文章底部卡片里四个快捷入口的地址，可在设置里修改。
  /// homepageUrl 现在对应「小店」入口。
  String websiteUrl;
  String homepageUrl;
  String sponsorUrl;
  String discoverUrl;

  /// 版本更新源服务根地址；留空 = GitHub 官方，填写 = 从该 rurss 服务端检查更新。
  /// 与 activePubrss（订阅源列表）完全独立，互不影响。
  String updateBaseUrl;

  static const defaultWebsiteUrl = 'https://www.dart.xin';
  static const defaultHomepageUrl = 'https://fone.taobao.com';

  /// 「小店」入口的旧默认值（GitHub 仓库）；老配置里仍是该值或留空时自动切到新默认。
  static const legacyHomepageUrl = 'https://github.com/zwdart/deer';
  static const defaultSponsorUrl = 'https://github.com/sponsors/zwdart';
  static const defaultDiscoverUrl = 'https://www.dart.xin/pubrss';

  double get qrImageScale => switch (qrImageQuality) {
    'standard' => 1.0,
    'ultra' => 2.0,
    _ => 1.5,
  };

  RssSettings({
    this.autoSync = true,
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
    this.testAppKey = '',
    this.testAppSecret = '',
    this.testBaseUrl = '',
    this.pubrssEnv = 'prod',
    this.qrImageQuality = 'high',
    this.websiteUrl = defaultWebsiteUrl,
    this.homepageUrl = defaultHomepageUrl,
    this.sponsorUrl = defaultSponsorUrl,
    this.discoverUrl = defaultDiscoverUrl,
    this.updateBaseUrl = '',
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
    'testAppKey': testAppKey,
    'testAppSecret': testAppSecret,
    'testBaseUrl': testBaseUrl,
    'pubrssEnv': pubrssEnv,
    'qrImageQuality': qrImageQuality,
    'websiteUrl': websiteUrl,
    'homepageUrl': homepageUrl,
    'sponsorUrl': sponsorUrl,
    'discoverUrl': discoverUrl,
    if (updateBaseUrl.isNotEmpty) 'updateBaseUrl': updateBaseUrl,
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
        testAppKey: asString(m['testAppKey']),
        testAppSecret: asString(m['testAppSecret']),
        testBaseUrl: asString(m['testBaseUrl']).trim(),
        pubrssEnv: switch (asString(m['pubrssEnv'])) {
          'test' => 'test',
          _ => 'prod',
        },
        qrImageQuality: switch (asString(m['qrImageQuality'])) {
          'standard' => 'standard',
          'ultra' => 'ultra',
          _ => d.qrImageQuality,
        },
        websiteUrl: _link(m['websiteUrl'], d.websiteUrl),
        homepageUrl: _link(
          m['homepageUrl'],
          d.homepageUrl,
          legacy: legacyHomepageUrl,
        ),
        sponsorUrl: _link(m['sponsorUrl'], d.sponsorUrl),
        discoverUrl: _link(m['discoverUrl'], d.discoverUrl),
        updateBaseUrl: asString(m['updateBaseUrl']).trim(),
      );

  /// 空值回退到 [fallback]；等于历史默认值 [legacy] 也视为未自定义，一并切到新默认。
  static String _link(Object? value, String fallback, {String? legacy}) {
    final text = asString(value).trim();
    if (text.isEmpty || (legacy != null && text == legacy)) return fallback;
    return text;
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
