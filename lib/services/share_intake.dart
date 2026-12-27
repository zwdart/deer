import 'dart:async';
import 'dart:io';

import 'package:share_handler/share_handler.dart';

import '../nearby/nearby_controller.dart';

/// 接收 Android 系统分享面板投递过来的文字 / 文件：
/// 直接进入「近聊快传」作为待发内容，选一台设备即连即发。
/// 其他平台没有系统的「分享目标」机制，直接跳过。
class ShareIntake {
  ShareIntake._();

  static final ShareIntake instance = ShareIntake._();

  NearbyController? _controller;
  StreamSubscription<SharedMedia>? _sub;
  final Map<String, DateTime> _recent = <String, DateTime>{};
  bool _started = false;

  Future<void> start(NearbyController controller) async {
    if (_started || !Platform.isAndroid) return;
    _started = true;
    _controller = controller;
    try {
      final initial = await ShareHandler.instance.getInitialSharedMedia();
      if (initial != null) {
        // 取过一次就清掉，避免热重启 / 回到应用时重复投放。
        await ShareHandler.instance.resetInitialSharedMedia();
        _handle(initial);
      }
      _sub = ShareHandler.instance.sharedMediaStream.listen(_handle);
    } catch (_) {
      // 插件未注册（例如桌面端构建）时静默跳过，不影响启动。
    }
  }

  void _handle(SharedMedia media) {
    final controller = _controller;
    if (controller == null) return;
    final text = media.content?.trim() ?? '';
    final files = <String>[];
    for (final attachment in media.attachments ?? const <SharedAttachment?>[]) {
      final path = attachment?.path ?? '';
      if (path.isNotEmpty) files.add(path);
    }
    if (text.isEmpty && files.isEmpty) return;

    // 同一次分享可能同时从 initial 和 stream 各来一次：短时间内的相同内容去重。
    final key = '$text|${files.join('|')}';
    if (_isDuplicate(key)) return;

    controller
        .stageSharedContent(text: text, files: files)
        .catchError((_) {});
  }

  /// 5 秒内收到相同内容视为同一次分享的重复投递。
  bool _isDuplicate(String key) {
    final now = DateTime.now();
    _recent.removeWhere(
      (_, at) => now.difference(at) > const Duration(seconds: 5),
    );
    if (_recent.containsKey(key)) return true;
    _recent[key] = now;
    return false;
  }

  Future<void> dispose() async {
    await _sub?.cancel();
    _sub = null;
    _controller = null;
  }
}
