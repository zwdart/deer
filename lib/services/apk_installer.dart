import 'dart:io';

import 'mobile_bridge.dart';

/// 把聊天接收的 APK 交给系统「软件包安装程序」安装。
///
/// [ApkInstaller.install] 返回 null 表示已成功拉起安装流程；
/// 否则返回 i18n key，调用方用 [tr] 转换后展示给用户。
class ApkInstaller {
  static bool isApk(String name) =>
      name.toLowerCase().endsWith('.apk');

  static Future<String?> install(String path) async {
    if (!Platform.isAndroid) return 'update.could_not_open_the_package';
    final result = await MobileBridge.installApk(path);
    switch (result?['status']) {
      case 'ok':
        return null;
      case 'permission':
        return result!['settingsOpened'] == 'true'
            ? 'update.allow_unknown_sources'
            : 'update.cannot_open_install_settings';
      case 'no_installer':
        return 'ui.no_apk_installer';
      case 'missing':
        return 'update.package_missing';
      default:
        return 'update.could_not_open_the_package';
    }
  }
}
