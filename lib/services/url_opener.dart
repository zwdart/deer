import 'dart:io';

import 'package:url_launcher/url_launcher.dart';

import 'mobile_bridge.dart';

/// 外链打开入口。
///
/// Android 上用系统选择器让用户挑浏览器；其他平台沿用系统默认行为。
/// 只放行常见的可打开协议，避免把 javascript: 之类交给系统。
Future<bool> openUrl(String value) async {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return false;
  final uri = Uri.tryParse(trimmed);
  if (uri == null) return false;
  final scheme = uri.scheme.toLowerCase();
  const allowed = {'http', 'https', 'mailto', 'tel'};
  if (!allowed.contains(scheme)) return false;

  if (Platform.isAndroid && (scheme == 'http' || scheme == 'https')) {
    final opened = await MobileBridge.openUrlWithChooser(trimmed);
    if (opened) return true;
    // 没有可用浏览器或通道异常时回退原逻辑，保证链接仍能被打开。
  }

  try {
    return await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {
    return false;
  }
}
