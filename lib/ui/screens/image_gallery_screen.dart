import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../nearby/nearby_controller.dart';
import '../adaptive.dart';
import 'fullscreen_image_viewer.dart';

export 'fullscreen_image_viewer.dart' show ImageBytesLoader, ImageViewerItem;

/// 打开 RSS 全屏看图：只有图和计数，点一下切换是否显示顶部操作条。
Future<void> openImageGallery(
  BuildContext context, {
  required List<String> urls,
  int initialIndex = 0,
  String? title,
}) {
  if (urls.isEmpty) return Future.value();
  return Navigator.of(context).push(
    adaptivePageRoute<void>(
      ImageGalleryScreen(urls: urls, initialIndex: initialIndex, title: title),
    ),
  );
}

/// RSS 网络图片看图入口：在通用看图核心上启用网络图操作（复制链接、发送到近聊）。
class ImageGalleryScreen extends StatelessWidget {
  final List<String> urls;
  final int initialIndex;

  /// 只作为分享时的附文，不在界面上显示，保持全屏干净。
  final String? title;

  /// 测试注入；为空时走 [loadImageBytes]（离线仓库 → 缓存 → 网络）。
  final ImageBytesLoader? loader;

  /// 是否显示「分享图片」；为空时按平台能力判断（Linux / 旧 Windows 隐藏）。
  final bool? canShareFile;

  /// 测试注入「发送到近聊」；为空时交给 NearbyController.beginShare。
  final Future<void> Function(String path)? onSendToNearby;

  /// 测试注入临时目录；为空时走 [getTemporaryDirectory]。
  final Future<Directory> Function()? tempDirProvider;

  const ImageGalleryScreen({
    super.key,
    required this.urls,
    this.initialIndex = 0,
    this.title,
    this.loader,
    this.canShareFile,
    this.onSendToNearby,
    this.tempDirProvider,
  });

  @override
  Widget build(BuildContext context) {
    return FullscreenImageViewer(
      items: [for (final url in urls) ImageViewerItem.network(url)],
      initialIndex: initialIndex,
      title: title,
      loader: loader,
      canShareFile: canShareFile,
      allowSendToNearby: true,
      onSendToNearby:
          onSendToNearby ??
          (path) => context.read<NearbyController>().beginShare(files: [path]),
      allowCopyLink: true,
      tempDirProvider: tempDirProvider,
    );
  }
}
