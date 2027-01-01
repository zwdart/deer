import 'dart:io';

import 'package:flutter/services.dart';
import 'package:pasteboard/pasteboard.dart';

class MobileBridge {
  static const MethodChannel _channel = MethodChannel('xin.dart.deer/mobile');

  static bool get isMobile => Platform.isAndroid || Platform.isIOS;

  static bool get isDesktop =>
      Platform.isLinux || Platform.isWindows || Platform.isMacOS;

  static Future<void> acquireMulticast() async {
    if (!isMobile) return;
    try {
      await _channel.invokeMethod<void>('acquireMulticast');
    } catch (_) {}
  }

  static Future<void> releaseMulticast() async {
    if (!isMobile) return;
    try {
      await _channel.invokeMethod<void>('releaseMulticast');
    } catch (_) {}
  }

  static Future<Uint8List?> clipboardImage() async {
    if (isDesktop) {
      try {
        return await Pasteboard.image;
      } catch (_) {
        return null;
      }
    }
    if (!isMobile) return null;
    try {
      final result = await _channel.invokeMethod<Uint8List>(
        'getClipboardImage',
      );
      return result;
    } catch (_) {
      return null;
    }
  }

  static Future<String?> deviceLabel() async {
    if (isDesktop) {
      try {
        final host = Platform.localHostname.trim();
        return host.isEmpty ? null : host;
      } catch (_) {
        return null;
      }
    }
    if (!isMobile) return null;
    try {
      return await _channel.invokeMethod<String>('deviceLabel');
    } catch (_) {
      return null;
    }
  }

  /// 把已下载文件另存到公共下载目录 `Download/xin.dart.deer`，返回展示路径。
  /// Android 10+ 走 MediaStore，无需存储权限；旧系统写入失败时返回 null。
  static Future<String?> saveToPublicDownloads(
    String path,
    String name,
    String mime,
  ) async {
    if (!Platform.isAndroid) return null;
    try {
      return await _channel.invokeMethod<String>('saveToPublicDownloads', {
        'path': path,
        'name': name,
        'mime': mime,
      });
    } catch (_) {
      return null;
    }
  }

  /// Android 上弹出系统选择器，让用户挑选浏览器打开网页链接。
  /// 返回 false 表示没有可用应用或通道不可用，调用方应回退 url_launcher。
  static Future<bool> openUrlWithChooser(String url) async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('openUrlWithChooser', {
        'url': url,
      }) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 打开接收文件所在目录。Android 打开公共 `Download/xin.dart.deer`，
  /// iOS 打开应用 Documents 目录（需在 Files 中显示）。
  static Future<bool> openFolder(String path) async {
    if (!Platform.isAndroid && !Platform.isIOS) return false;
    try {
      return await _channel.invokeMethod<bool>('openFolder', {'path': path}) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Android 8+ 是否已授予「安装未知应用」权限。非 Android 视为允许。
  static Future<bool> canInstallUnknownApps() async {
    if (!Platform.isAndroid) return true;
    try {
      return await _channel.invokeMethod<bool>('canInstallUnknownApps') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 打开系统「安装未知应用」授权页，返回是否成功跳转。
  static Future<bool> openInstallPermissionSettings() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('openInstallPermissionSettings') ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// 把本地 APK 交给系统「软件包安装程序」安装。
  ///
  /// 返回原生结果 map，包含 status：
  /// ok / permission / no_installer / missing / error（可带 detail、settingsOpened）。
  static Future<Map<String, dynamic>?> installApk(String path) async {
    if (!Platform.isAndroid) return null;
    try {
      final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'installApk',
        {'path': path},
      );
      if (raw == null) return null;
      return raw.map((key, value) => MapEntry(key.toString(), value));
    } catch (_) {
      return null;
    }
  }
}
