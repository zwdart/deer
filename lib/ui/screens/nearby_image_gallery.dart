import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../nearby/nearby_models.dart';
import '../adaptive.dart';
import '../dialogs/dialogs.dart';
import 'fullscreen_image_viewer.dart';

/// 从聊天消息打开全屏看图：只收集当前会话里文件仍存在的图片，
/// 初始定位到被点中的那张，进入后可左右切换当前会话的其他图片。
Future<void> openNearbyImageGallery(
  BuildContext context, {
  required List<NearbyMessage> messages,
  required String messageId,
}) {
  final items = <ImageViewerItem>[];
  var initialIndex = -1;
  for (final message in messages) {
    if (message.kind != NearbyMessageKind.file || !message.isImage) continue;
    if (message.status != NearbyMessageStatus.sent) continue;
    final path = message.filePath;
    if (path.isEmpty) continue;
    try {
      if (!File(path).existsSync()) continue;
    } catch (_) {
      continue;
    }
    if (message.id == messageId) initialIndex = items.length;
    items.add(ImageViewerItem.local(path));
  }
  if (items.isEmpty || initialIndex < 0) {
    showAppSnack(context, tr('nearby.file_missing'));
    return Future.value();
  }
  return Navigator.of(context).push(
    adaptivePageRoute<void>(
      FullscreenImageViewer(items: items, initialIndex: initialIndex),
    ),
  );
}
