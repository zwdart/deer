import 'dart:convert';
import 'dart:io';

import 'fonts.dart';
import 'helpers.dart';
import 'models.dart';

enum KeepAwakeMode { off, smart, always }

const List<int> keepAwakeMinuteOptions = [1, 5, 10, 30];

KeepAwakeMode keepAwakeModeFrom(Object? value, KeepAwakeMode fallback) {
  final name = asString(value);
  for (final mode in KeepAwakeMode.values) {
    if (mode.name == name) return mode;
  }
  return fallback;
}

int normalizeKeepAwakeMinutes(int minutes) =>
    keepAwakeMinuteOptions.contains(minutes) ? minutes : 10;

class Settings {
  String appearance;
  String language;
  String fontFamily;
  List<CustomFont> customFonts;
  Presence status;
  bool notifications;
  bool autoDownloadImages;
  bool closeToTray;
  bool discovery;
  int port;
  int transferPort;
  String downloadDir;
  String shareDir;
  String uploadDir;
  int sharePort;
  /// 近聊快传的 TCP 端口（连接与文件传输都走它）。
  int nearbyPort;
  /// 近聊快传的 UDP 发现端口（默认端口始终保留为兜底通道）。
  int nearbyDiscoveryPort;
  /// 近聊连接开关：默认开启，关闭后不发现、不监听、拒绝连接。
  bool nearbyEnabled;
  bool shareOnStart;
  bool haptics;
  bool notifyPreview;
  KeepAwakeMode keepAwakeMode;
  int keepAwakeMinutes;

  Settings({
    this.appearance = 'system',
    this.language = 'system',
    this.fontFamily = systemFontChoice,
    List<CustomFont>? customFonts,
    this.status = Presence.online,
    this.notifications = true,
    this.autoDownloadImages = true,
    this.closeToTray = true,
    this.discovery = true,
    this.port = 42224,
    this.transferPort = 42225,
    this.downloadDir = '',
    this.shareDir = '',
    this.uploadDir = '',
    this.sharePort = 42230,
    this.nearbyPort = 42224,
    this.nearbyDiscoveryPort = 42223,
    this.nearbyEnabled = true,
    this.shareOnStart = false,
    this.haptics = true,
    this.notifyPreview = true,
    this.keepAwakeMode = KeepAwakeMode.smart,
    this.keepAwakeMinutes = 10,
  }) : customFonts = customFonts ?? [];

  Map<String, dynamic> toJson() => {
    'appearance': appearance,
    if (language.isNotEmpty) 'language': language,
    'fontFamily': fontFamily,
    if (customFonts.isNotEmpty)
      'customFonts': [for (final f in customFonts) f.toJson()],
    'status': presenceValue(status),
    'notifications': notifications,
    'autoDownloadImages': autoDownloadImages,
    'closeToTray': closeToTray,
    'discovery': discovery,
    'port': port,
    'transferPort': transferPort,
    if (downloadDir.isNotEmpty) 'downloadDir': downloadDir,
    if (shareDir.isNotEmpty) 'shareDir': shareDir,
    if (uploadDir.isNotEmpty) 'uploadDir': uploadDir,
    'sharePort': sharePort,
    'nearbyPort': nearbyPort,
    'nearbyDiscoveryPort': nearbyDiscoveryPort,
    'nearbyEnabled': nearbyEnabled,
    'shareOnStart': shareOnStart,
    'haptics': haptics,
    'notifyPreview': notifyPreview,
    'keepAwakeMode': keepAwakeMode.name,
    'keepAwakeMinutes': keepAwakeMinutes,
  };

  factory Settings.fromJson(Map<String, dynamic> m, Settings defaults) {
    // 旧版本只有布尔开关：true 迁移为智能常亮，false 迁移为关闭。
    final legacy = m.containsKey('keepAwake')
        ? asBool(m['keepAwake'], defaults.keepAwakeMode != KeepAwakeMode.off)
        : null;
    final mode = m.containsKey('keepAwakeMode')
        ? keepAwakeModeFrom(m['keepAwakeMode'], defaults.keepAwakeMode)
        : legacy == null
        ? defaults.keepAwakeMode
        : legacy
        ? KeepAwakeMode.smart
        : KeepAwakeMode.off;
    final fonts = <CustomFont>[];
    final rawFonts = m['customFonts'];
    if (rawFonts is List) {
      for (final raw in rawFonts) {
        if (raw is! Map) continue;
        final font = CustomFont.fromJson(Map<String, dynamic>.from(raw));
        if (font.id.isNotEmpty && font.file.isNotEmpty) fonts.add(font);
      }
    }
    final s = Settings(
      appearance: asString(m['appearance'], defaults.appearance),
      language: asString(m['language'], defaults.language),
      fontFamily: asString(m['fontFamily'], defaults.fontFamily),
      customFonts: fonts,
      status: presenceFrom(m['status']),
      notifications: asBool(m['notifications'], defaults.notifications),
      autoDownloadImages: asBool(
        m['autoDownloadImages'],
        defaults.autoDownloadImages,
      ),
      closeToTray: asBool(m['closeToTray'], defaults.closeToTray),
      discovery: asBool(m['discovery'], defaults.discovery),
      port: asInt(m['port'], defaults.port),
      transferPort: asInt(m['transferPort'], defaults.transferPort),
      downloadDir: asString(m['downloadDir']),
      shareDir: asString(m['shareDir']),
      uploadDir: asString(m['uploadDir']),
      sharePort: asInt(m['sharePort'], defaults.sharePort),
      nearbyPort: asInt(m['nearbyPort'], defaults.nearbyPort),
      nearbyDiscoveryPort: asInt(
        m['nearbyDiscoveryPort'],
        defaults.nearbyDiscoveryPort,
      ),
      nearbyEnabled: asBool(m['nearbyEnabled'], defaults.nearbyEnabled),
      shareOnStart: asBool(m['shareOnStart'], defaults.shareOnStart),
      haptics: asBool(m['haptics'], defaults.haptics),
      notifyPreview: asBool(m['notifyPreview'], defaults.notifyPreview),
      keepAwakeMode: mode,
      keepAwakeMinutes: normalizeKeepAwakeMinutes(
        asInt(m['keepAwakeMinutes'], defaults.keepAwakeMinutes),
      ),
    );
    if (s.port == 0) s.port = 42224;
    if (s.transferPort == 0) s.transferPort = 42225;
    if (s.sharePort == 0) s.sharePort = 42230;
    if (s.nearbyPort == 0) s.nearbyPort = 42224;
    if (s.nearbyDiscoveryPort == 0) s.nearbyDiscoveryPort = 42223;
    if (s.language.isEmpty) s.language = 'system';
    // 旧版本可能保存过内置字体或已删除的自定义字体，统一回落到系统字体。
    final customId = customFontIdOf(s.fontFamily);
    final validCustom =
        customId != null && s.customFonts.any((f) => f.id == customId);
    if (!validCustom) s.fontFamily = systemFontChoice;
    if (s.status == Presence.offline) s.status = Presence.online;
    if (s.downloadDir.isEmpty) s.downloadDir = defaults.downloadDir;
    return s;
  }
}

class SettingsStore {
  final String path;
  SettingsStore(this.path);

  Future<Settings> load(Settings defaults) async {
    final f = File(path);
    if (!await f.exists()) return defaults;
    try {
      final raw = jsonDecode(await f.readAsString());
      if (raw is! Map) return defaults;
      return Settings.fromJson(Map<String, dynamic>.from(raw), defaults);
    } catch (_) {
      return defaults;
    }
  }

  Future<void> save(Settings s) async {
    await writeAtomic(
      path,
      utf8.encode(const JsonEncoder.withIndent('  ').convert(s.toJson())),
    );
  }
}
