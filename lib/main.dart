import 'dart:io';

import 'package:flutter/material.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:window_manager/window_manager.dart';

import 'app.dart';
import 'core/paths.dart';
import 'rss/rss_offline.dart';
import 'nearby/nearby_controller.dart';
import 'services/desktop_service.dart';
import 'services/share_intake.dart';
import 'state/chat_controller.dart';
import 'state/home_view_model.dart';
import 'state/rss_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (DesktopService.supported) {
    await windowManager.ensureInitialized();
    if (Platform.isLinux || Platform.isWindows || Platform.isMacOS) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }
  }
  final paths = AppPaths();
  await paths.init();
  final controller = ChatController(paths);
  await controller.init();
  final nearby = NearbyController(
    paths,
    deviceName: () => controller.profile.name,
    preferredPort: controller.settings.nearbyPort,
    discoveryPort: controller.settings.nearbyDiscoveryPort,
    enabled: controller.settings.nearbyEnabled,
    onEnabledChanged: (enabled) async {
      await controller.setSettings((s) => s.nearbyEnabled = enabled);
    },
  );
  await nearby.init();
  // 解码后的位图内存 LRU：默认 1000 张/100MB，RSS 正文多图会挤掉聊天图片。
  PaintingBinding.instance.imageCache
    ..maximumSize = 800
    ..maximumSizeBytes = 128 << 20;
  await RssOfflineImages.instance.init(paths.rssOfflineImagesDir);
  await RssController.loadRecommended();
  final rss = RssController(paths);
  await rss.init();
  final home = HomeViewModel();
  final desktop = DesktopService(
    controller: controller,
    home: home,
    nearby: nearby,
  );
  await desktop.init();
  runApp(
    DeerApp(
      controller: controller,
      nearby: nearby,
      rss: rss,
      home: home,
      desktop: desktop,
    ),
  );
  // 系统分享（Android）等首帧完成后再接入，保证导航器与回调已就绪。
  WidgetsBinding.instance.addPostFrameCallback((_) {
    ShareIntake.instance.start(nearby);
  });
}
