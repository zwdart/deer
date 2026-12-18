import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:flutter/foundation.dart';

/// Platforms supported by the updater.
///
/// The caller decides the target platform explicitly through
/// [UpdateService.check] and [UpdateService.selectAsset]. This keeps asset
/// selection deterministic and easy to test for every release platform.
enum UpdatePlatform {
  android,
  ios,
  macOS,
  windows,
  linux;

  static UpdatePlatform get current {
    if (kIsWeb) return UpdatePlatform.linux;
    if (Platform.isAndroid) return UpdatePlatform.android;
    if (Platform.isIOS) return UpdatePlatform.ios;
    if (Platform.isMacOS) return UpdatePlatform.macOS;
    if (Platform.isWindows) return UpdatePlatform.windows;
    return UpdatePlatform.linux;
  }

  String get id => name;

  /// Best-effort host CPU architecture used to pick between `x64`, `arm64`
  /// and similar packages in the same release.
  String get architecture {
    if (kIsWeb) return '';
    final abi = ffi.Abi.current().toString().toLowerCase();
    if (abi.contains('arm64')) return 'arm64';
    if (abi.contains('arm')) return 'arm';
    if (abi.contains('x64') || abi.contains('amd64')) return 'x64';
    if (abi.contains('ia32') || abi.contains('x86')) return 'x86';
    return '';
  }

  /// 当前应用是以哪种安装包运行的（目前只对 Linux 有意义）。
  ///
  /// 用来优先推同格式的更新：deb/rpm 用户被推 AppImage 后，系统里会多出
  /// 一份独立程序，设置和自启动都不一致；AppImage 用户也不该被推 deb。
  String? get preferredPackageExtension {
    if (this != UpdatePlatform.linux) return null;
    // AppImage 运行时会注入 APPIMAGE 环境变量，值是 AppImage 文件路径。
    final appImage = Platform.environment['APPIMAGE'];
    if (appImage != null && appImage.isNotEmpty) return '.appimage';
    // deb / rpm 都装在 /opt/<app>/ 下，只能按发行版区分。
    if (Platform.resolvedExecutable.startsWith('/opt/')) {
      return _linuxDistroPackage;
    }
    return null;
  }

  /// deb 和 rpm 的安装位置相同，按发行版决定该推哪种包。
  String get _linuxDistroPackage {
    try {
      final text = File('/etc/os-release').readAsStringSync();
      String field(String key) {
        final match = RegExp('^$key=(.*)\$', multiLine: true).firstMatch(text);
        return (match?.group(1) ?? '').replaceAll('"', '').toLowerCase();
      }

      final os = '${field('ID')} ${field('ID_LIKE')}';
      if (os.contains('arch')) return '.pkg.tar.zst';
      const rpmLike = [
        'fedora',
        'rhel',
        'centos',
        'suse',
        'rocky',
        'almalinux',
        'amzn',
      ];
      if (rpmLike.any(os.contains)) return '.rpm';
    } catch (_) {
      // 读不到 os-release 时按最常见的 deb 处理。
    }
    return '.deb';
  }

  /// Asset extensions that can be installed or unpacked on this platform.
  List<String> get extensions => switch (this) {
        UpdatePlatform.android => const ['.apk'],
        UpdatePlatform.ios => const ['.ipa', '.zip'],
        UpdatePlatform.macOS => const ['.dmg', '.pkg', '.zip'],
        UpdatePlatform.windows => const ['.exe', '.msi', '.zip'],
        UpdatePlatform.linux => const [
            '.appimage',
            '.deb',
            '.rpm',
            '.pkg.tar.zst',
            '.tar.gz',
            '.tar.xz',
            '.zip',
          ],
      };

  /// Name fragments used to avoid selecting another platform's package.
  List<String> get nameHints => switch (this) {
        UpdatePlatform.android => const ['android', 'apk'],
        UpdatePlatform.ios => const ['ios', 'iphone', 'ipad', 'ipa'],
        UpdatePlatform.macOS => const ['macos', 'mac', 'darwin', 'dmg'],
        UpdatePlatform.windows => const ['windows', 'win', 'win64', 'exe'],
        UpdatePlatform.linux => const ['linux', 'appimage', 'deb', 'rpm'],
      };

  /// Architecture hints that should receive a small preference.
  List<String> get architectureHints => switch (this) {
        UpdatePlatform.android => const ['universal', 'arm64', 'aarch64', 'arm'],
        UpdatePlatform.ios => const ['universal', 'arm64'],
        UpdatePlatform.macOS => const ['universal', 'arm64', 'x64', 'x86_64'],
        UpdatePlatform.windows => const ['x64', 'x86_64', 'amd64', 'win64'],
        UpdatePlatform.linux => const ['x64', 'x86_64', 'amd64'],
      };
}
