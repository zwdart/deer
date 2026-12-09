import 'dart:convert';
import 'dart:io';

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
  bool shareOnStart;
  bool haptics;
  bool notifyPreview;
  KeepAwakeMode keepAwakeMode;
  int keepAwakeMinutes;

  Settings({
    this.appearance = 'system',
    this.language = 'system',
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
    this.shareOnStart = false,
    this.haptics = true,
    this.notifyPreview = true,
    this.keepAwakeMode = KeepAwakeMode.smart,
    this.keepAwakeMinutes = 10,
  });

  Map<String, dynamic> toJson() => {
        'appearance': appearance,
        if (language.isNotEmpty) 'language': language,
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
    final s = Settings(
      appearance: asString(m['appearance'], defaults.appearance),
      language: asString(m['language'], defaults.language),
      status: presenceFrom(m['status']),
      notifications: asBool(m['notifications'], defaults.notifications),
      autoDownloadImages:
          asBool(m['autoDownloadImages'], defaults.autoDownloadImages),
      closeToTray: asBool(m['closeToTray'], defaults.closeToTray),
      discovery: asBool(m['discovery'], defaults.discovery),
      port: asInt(m['port'], defaults.port),
      transferPort: asInt(m['transferPort'], defaults.transferPort),
      downloadDir: asString(m['downloadDir']),
      shareDir: asString(m['shareDir']),
      uploadDir: asString(m['uploadDir']),
      sharePort: asInt(m['sharePort'], defaults.sharePort),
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
    if (s.language.isEmpty) s.language = 'system';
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
    await writeAtomic(path, utf8.encode(const JsonEncoder.withIndent('  ').convert(s.toJson())));
  }
}
