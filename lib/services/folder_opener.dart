import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import 'mobile_bridge.dart';

/// 在系统文件管理器中打开文件所在目录。
class FolderOpener {
  static Future<bool> open(String path) async {
    var dir = path;
    try {
      if (!await Directory(dir).exists()) dir = p.dirname(dir);
      if (!await Directory(dir).exists()) return false;
    } catch (_) {
      return false;
    }
    if (Platform.isAndroid || Platform.isIOS) {
      return MobileBridge.openFolder(dir);
    }
    if (Platform.isWindows) {
      try {
        await Process.run('explorer', [dir]);
        return true;
      } catch (_) {
        return false;
      }
    }
    try {
      if (await launchUrl(Uri.directory(dir))) return true;
    } catch (_) {}
    // macOS 沙箱内不能启动子进程，只能依赖 url_launcher。
    if (Platform.isMacOS) return false;
    try {
      final result = await Process.run('xdg-open', [dir]);
      return result.exitCode == 0;
    } catch (_) {
      return false;
    }
  }
}
