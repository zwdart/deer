import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../../core/helpers.dart';
import '../../core/i18n.dart';
import '../../nearby/nearby_controller.dart';
import '../../nearby/nearby_models.dart';
import '../../services/apk_installer.dart';
import '../../services/folder_opener.dart';
import '../adaptive.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import 'nearby_info_dialogs.dart';
import 'nearby_message_actions.dart';

class NearbyAttachmentChoice {
  final String value;
  final IconData icon;
  final String labelKey;

  const NearbyAttachmentChoice(this.value, this.icon, this.labelKey);
}

/// 聊天底部附件选项；移动端额外提供拍照发送。
List<NearbyAttachmentChoice> nearbyAttachmentChoices({bool? mobile}) {
  final isMobile = mobile ?? AppPlatform.isMobile;
  return [
    if (isMobile)
      const NearbyAttachmentChoice(
        'camera',
        Icons.photo_camera_outlined,
        'nearby.take_photo_send',
      ),
    const NearbyAttachmentChoice(
      'image',
      Icons.image_outlined,
      'nearby.pick_image',
    ),
    const NearbyAttachmentChoice(
      'file',
      Icons.insert_drive_file_outlined,
      'nearby.pick_file',
    ),
  ];
}

Future<String?> _takeCameraPhoto() async {
  final image = await ImagePicker().pickImage(source: ImageSource.camera);
  return image?.path;
}

/// 拍一张照片并交给发送回调；取消拍照不发送。
Future<void> sendNearbyCameraPhoto(
  BuildContext context,
  Future<int> Function(List<String> paths) sendPaths, {
  Future<String?> Function()? takePhoto,
}) async {
  try {
    final path = await (takePhoto ?? _takeCameraPhoto)();
    if (path == null || path.isEmpty || !context.mounted) return;
    final count = await sendPaths([path]);
    if (count == 0 && context.mounted) {
      showAppSnack(context, tr('nearby.file_unavailable'));
    }
  } catch (e) {
    if (context.mounted) {
      showAppSnack(context, trf('image.could_not_take_photo__arg_0', ['$e']));
    }
  }
}

/// 手机端单个文件发送上限；桌面端直接读原路径，不做硬限制。
const nearbyMobileMaxFileSize = 1024 * 1024 * 1024;

bool _nearbyAttachmentPicking = false;

/// 把系统选择器的异常映射成用户能看懂的提示文案。
String nearbyAttachmentErrorKey(Object error) {
  if (error is PlatformException && error.code == 'already_active') {
    return 'nearby.picker_busy';
  }
  return 'nearby.pick_failed';
}

Future<void> _deletePickedTempCopy(String path, String? temporaryDir) async {
  try {
    final tmpPath =
        temporaryDir ?? (await getTemporaryDirectory()).path;
    if (tmpPath.isEmpty) return;
    final normalizedPath = p.normalize(File(path).absolute.path);
    final normalizedTmp = p.normalize(Directory(tmpPath).absolute.path);
    if (!p.isWithin(normalizedTmp, normalizedPath)) return;
    final file = File(normalizedPath);
    if (await file.exists()) await file.delete();
  } catch (_) {}
}

/// 选择拍照、图片或文件并交给发送回调，近聊单聊与群聊共用。
Future<void> pickNearbyAttachments(
  BuildContext context,
  Future<int> Function(List<String> paths) sendPaths, {
  Future<List<String>> Function(bool imageOnly)? pickPaths,
  ValueChanged<bool>? onBusyChanged,
  ValueChanged<bool>? onReadingChanged,
  bool? mobile,
  String? temporaryDir,
  int maxMobileFileSize = nearbyMobileMaxFileSize,
}) async {
  if (_nearbyAttachmentPicking) return;
  _nearbyAttachmentPicking = true;
  onBusyChanged?.call(true);
  try {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        final colors = appColors(sheetContext);
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final option in nearbyAttachmentChoices())
                ListTile(
                  leading: Icon(option.icon, color: colors.accent),
                  title: Text(tr(option.labelKey)),
                  onTap: () => Navigator.pop(sheetContext, option.value),
                ),
              const SizedBox(height: 6),
            ],
          ),
        );
      },
    );
    if (choice == null || !context.mounted) return;
    if (choice == 'camera') {
      await sendNearbyCameraPhoto(context, sendPaths);
      return;
    }
    var reading = false;
    void setReading(bool value) {
      if (reading == value) return;
      reading = value;
      onReadingChanged?.call(value);
    }

    setReading(true);
    List<String> paths;
    try {
      if (pickPaths != null) {
        paths = await pickPaths(choice == 'image');
      } else {
        final files = await FilePicker.pickFiles(
          type: choice == 'image' ? FileType.image : FileType.any,
        );
        paths = files
            .map((f) => f.path)
            .whereType<String>()
            .where((p) => p.isNotEmpty)
            .toList();
      }
    } catch (e) {
      if (context.mounted) {
        showAppSnack(context, tr(nearbyAttachmentErrorKey(e)));
      }
      return;
    } finally {
      setReading(false);
    }
    if (!context.mounted || paths.isEmpty) return;
    if (mobile ?? AppPlatform.isMobile) {
      final allowed = <String>[];
      var skipped = false;
      for (final path in paths) {
        int? size;
        try {
          size = await File(path).length();
        } catch (_) {}
        if (size != null && size > maxMobileFileSize) {
          skipped = true;
          await _deletePickedTempCopy(path, temporaryDir);
          continue;
        }
        allowed.add(path);
      }
      if (skipped && context.mounted) {
        showAppSnack(context, tr('nearby.file_too_large_1gb'));
      }
      if (allowed.isEmpty || !context.mounted) return;
      paths = allowed;
    }
    final count = await sendPaths(paths);
    if (count == 0 && context.mounted) {
      showAppSnack(context, tr('nearby.file_unavailable'));
    }
  } finally {
    _nearbyAttachmentPicking = false;
    onBusyChanged?.call(false);
  }
}

/// 处理桌面端拖入的文件路径：过滤空路径后交给发送函数，全部无效时轻提示。
Future<void> sendNearbyDroppedFiles(
  BuildContext context,
  List<String> paths,
  Future<int> Function(List<String> paths) sendPaths,
) async {
  final cleaned = paths
      .map((p) => p.trim())
      .where((p) => p.isNotEmpty)
      .toList();
  if (cleaned.isEmpty) return;
  int count;
  try {
    count = await sendPaths(cleaned);
  } catch (_) {
    count = 0;
  }
  if (count == 0 && context.mounted) {
    showAppSnack(context, tr('nearby.drop_no_files'));
  }
}

/// 桌面端聊天页文件拖拽区：拖动文件进入时显示提示遮罩，放下即发送。
class NearbyDropArea extends StatefulWidget {
  final Widget child;
  final Future<int> Function(List<String> paths) onSendPaths;

  /// 会话断开时关闭发送，仅允许查看历史；拖入文件时提示先重连。
  final bool enabled;

  const NearbyDropArea({
    super.key,
    required this.child,
    required this.onSendPaths,
    this.enabled = true,
  });

  @override
  State<NearbyDropArea> createState() => _NearbyDropAreaState();
}

class _NearbyDropAreaState extends State<NearbyDropArea> {
  bool _dragging = false;

  Future<void> _onDrop(DropDoneDetails detail) async {
    if (!mounted) return;
    setState(() => _dragging = false);
    if (!widget.enabled) {
      showAppSnack(context, tr('nearby.composer_disconnected'));
      return;
    }
    final paths = detail.files.map((f) => f.path).toList();
    await sendNearbyDroppedFiles(context, paths, widget.onSendPaths);
  }

  @override
  Widget build(BuildContext context) {
    if (!AppPlatform.isDesktop) return widget.child;
    final colors = appColors(context);
    return DropTarget(
      enable: true,
      onDragEntered: (_) {
        if (!widget.enabled) return;
        if (!_dragging) setState(() => _dragging = true);
      },
      onDragExited: (_) {
        if (_dragging) setState(() => _dragging = false);
      },
      onDragDone: _onDrop,
      child: Stack(
        children: [
          widget.child,
          if (_dragging)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  color: colors.accent.withValues(alpha: 0.12),
                  alignment: Alignment.center,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: colors.panel,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: colors.accent),
                    ),
                    child: Text(
                      tr('ui.release_to_send_files'),
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: colors.accent,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 近聊会话：只做文字与文件。
class NearbyChatScreen extends StatefulWidget {
  final String peerId;

  const NearbyChatScreen({super.key, required this.peerId});

  @override
  State<NearbyChatScreen> createState() => _NearbyChatScreenState();
}

class _NearbyChatScreenState extends State<NearbyChatScreen> {
  final TextEditingController _input = TextEditingController();
  NearbyController? _nearby;
  bool _pickingAttachments = false;
  bool _readingFile = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nearby = context.read<NearbyController>();
    if (_nearby != nearby) {
      if (_nearby?.activeChatId == widget.peerId) _nearby!.activeChatId = '';
      _nearby = nearby;
      nearby.activeChatId = widget.peerId;
    }
  }

  @override
  void dispose() {
    if (_nearby?.activeChatId == widget.peerId) _nearby!.activeChatId = '';
    _input.dispose();
    super.dispose();
  }

  Future<void> _sendText(NearbyController c) async {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    _input.clear();
    unawaited(c.sendText(widget.peerId, text));
  }

  Future<void> _confirmClear(NearbyController c) async {
    if (c.messagesOf(widget.peerId).isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tr('chat.clear_chat_history_2')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(tr('ui.cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(tr('ui.clear_3')),
          ),
        ],
      ),
    );
    if (confirmed == true) c.clearMessages(widget.peerId);
  }

  Future<void> _pickAttachments(NearbyController c) async {
    if (_pickingAttachments) return;
    setState(() => _pickingAttachments = true);
    try {
      await pickNearbyAttachments(
        context,
        (paths) => c.sendFiles(widget.peerId, paths),
        onReadingChanged: (reading) {
          if (mounted) setState(() => _readingFile = reading);
        },
      );
    } finally {
      if (mounted) {
        setState(() {
          _pickingAttachments = false;
          _readingFile = false;
        });
      }
    }
  }

  void _openMessageMenu(
    NearbyController c,
    NearbyMessage m,
    Offset globalPosition,
  ) {
    unawaited(
      showNearbyMessageMenu(
        context,
        c,
        m,
        currentPeerId: widget.peerId,
        globalPosition: globalPosition,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<NearbyController>();
    final device = c.device(widget.peerId);
    final colors = appColors(context);
    final messages = c.messagesOf(widget.peerId);
    final title = device?.displayName ?? tr('nearby.title');
    final link = device?.link ?? NearbyLink.disconnected;
    final connected = link == NearbyLink.connected;

    return Scaffold(
      appBar: DeerAppBar(
        actions: [
          PopupMenuButton<String>(
            tooltip: tr('ui.more'),
            onSelected: (value) {
              if (value == 'about') {
                unawaited(showNearbyPeerInfoDialog(context, c, widget.peerId));
              } else if (value == 'clear') {
                _confirmClear(c);
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'about', child: Text(tr('nearby.about'))),
              PopupMenuItem(value: 'clear', child: Text(tr('ui.clear_3'))),
            ],
          ),
          const SizedBox(width: 4),
        ],
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(
              device?.platformLabel ?? '',
              style: TextStyle(fontSize: 11, color: colors.muted),
            ),
          ],
        ),
      ),
      body: NearbyDropArea(
        enabled: connected,
        onSendPaths: (paths) => c.sendFiles(widget.peerId, paths),
        child: Column(
          children: [
            if (link != NearbyLink.connected)
              _DisconnectedBar(
                connecting: link == NearbyLink.connecting,
                onReconnect: device == null
                    ? null
                    : () => c.connectDevice(device),
              ),
            Expanded(
              child: messages.isEmpty
                  ? Center(
                      child: Text(
                        tr('nearby.input_hint'),
                        style: TextStyle(fontSize: 13, color: colors.faint),
                      ),
                    )
                  : ListView.builder(
                      reverse: true,
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                      itemCount: messages.length,
                      itemBuilder: (_, index) {
                        final i = messages.length - 1 - index;
                        final m = messages[i];
                        final previous = i > 0 ? messages[i - 1] : null;
                        final time = DateTime.fromMillisecondsSinceEpoch(
                          m.ts,
                        );
                        final showDate =
                            previous == null ||
                            !sameDay(
                              DateTime.fromMillisecondsSinceEpoch(
                                previous.ts,
                              ),
                              time,
                            );
                        final bubble = NearbyMessageBubble(
                          message: m,
                          onMenu: (pos) => _openMessageMenu(c, m, pos),
                          onRetry:
                              m.mine &&
                                  m.status == NearbyMessageStatus.failed
                              ? () => c.retryMessage(widget.peerId, m.id)
                              : null,
                          showTransferStats: true,
                          transferSpeed: c.transferSpeedFor(m.id),
                        );
                        if (!showDate) return bubble;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            NearbyDateChip(ts: m.ts),
                            bubble,
                          ],
                        );
                      },
                    ),
            ),
            NearbyComposer(
              controller: _input,
              enabled: connected,
              busy: _pickingAttachments,
              reading: _readingFile,
              onPick: () => _pickAttachments(c),
              onSend: () => _sendText(c),
            ),
          ],
        ),
      ),
    );
  }
}

class _DisconnectedBar extends StatelessWidget {
  final bool connecting;
  final VoidCallback? onReconnect;

  const _DisconnectedBar({required this.connecting, required this.onReconnect});

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: c.panel,
        border: Border(bottom: BorderSide(color: c.border)),
      ),
      child: Row(
        children: [
          Icon(Icons.link_off, size: 16, color: c.muted),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              connecting
                  ? tr('nearby.connecting')
                  : tr('nearby.chat_disconnected'),
              style: TextStyle(fontSize: 12, color: c.muted),
            ),
          ),
          if (connecting)
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else if (onReconnect != null)
            TextButton(
              onPressed: onReconnect,
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              child: Text(tr('nearby.reconnect')),
            ),
        ],
      ),
    );
  }
}

class NearbyMessageBubble extends StatelessWidget {
  final NearbyMessage message;
  final VoidCallback? onRetry;
  final void Function(Offset globalPosition)? onMenu;
  final String? senderName;
  final String? failedLabel;

  /// 单聊开启：文件发送时显示速度、剩余时间与更精确的百分比。
  final bool showTransferStats;
  final double? transferSpeed;

  const NearbyMessageBubble({
    super.key,
    required this.message,
    this.onRetry,
    this.onMenu,
    this.senderName,
    this.failedLabel,
    this.showTransferStats = false,
    this.transferSpeed,
  });

  Future<void> _openFile(BuildContext context) async {
    if (message.filePath.isEmpty) return;
    if (Platform.isAndroid &&
        ApkInstaller.isApk(message.fileName.isNotEmpty
            ? message.fileName
            : message.filePath)) {
      final error = await ApkInstaller.install(message.filePath);
      if (error != null && context.mounted) showAppSnack(context, tr(error));
      return;
    }
    final ok = await FolderOpener.open(message.filePath);
    if (!ok && context.mounted) {
      showAppSnack(context, tr('ui.could_not_open_download_folder'));
    }
  }

  bool get _showImagePreview {
    if (message.kind != NearbyMessageKind.file || !message.isImage) {
      return false;
    }
    final path = message.filePath;
    if (path.isEmpty) return false;
    if (!message.mine && message.status != NearbyMessageStatus.sent) {
      return false;
    }
    try {
      return File(path).existsSync();
    } catch (_) {
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = appColors(context);
    final mine = message.mine;
    final screen = MediaQuery.of(context).size;
    final maxWidth = screen.width * 0.76;

    Widget bubble;
    if (message.kind == NearbyMessageKind.text) {
      final bg = mine ? colors.accent : colors.panel;
      final fg = mine ? Colors.white : colors.text;
      bubble = Container(
        constraints: BoxConstraints(maxWidth: maxWidth),
        margin: const EdgeInsets.only(top: 4),
        padding: const EdgeInsets.fromLTRB(12, 9, 12, 8),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(14),
          border: mine ? null : Border.all(color: colors.border),
        ),
        child: Text(
          message.text,
          style: TextStyle(fontSize: 14, height: 1.4, color: fg),
        ),
      );
    } else if (_showImagePreview) {
      final imgMaxWidth = AppPlatform.isMobile
          ? math.min(screen.width * 0.72, 220.0)
          : math.min(screen.width * 0.6, 280.0);
      final imgMaxHeight = AppPlatform.isMobile ? 280.0 : 320.0;
      bubble = Padding(
        padding: const EdgeInsets.only(top: 4),
        child: _NearbyImageAttachment(
          message: message,
          colors: colors,
          mine: mine,
          maxWidth: imgMaxWidth,
          maxHeight: imgMaxHeight,
          showTransferStats: showTransferStats,
          transferSpeed: transferSpeed,
          onOpen: () => _openFile(context),
          fallback: _buildFileCard(context, colors, maxWidth),
        ),
      );
    } else {
      bubble = Padding(
        padding: const EdgeInsets.only(top: 4),
        child: _buildFileCard(context, colors, maxWidth),
      );
    }
    final interactiveBubble = onMenu == null
        ? bubble
        : GestureDetector(
            behavior: HitTestBehavior.opaque,
            onLongPressStart: (details) => onMenu!(details.globalPosition),
            onSecondaryTapDown: AppPlatform.isDesktop
                ? (details) => onMenu!(details.globalPosition)
                : null,
            child: bubble,
          );
    final footer = _footer(context, colors, mine);

    if (!mine && senderName != null && senderName!.trim().isNotEmpty) {
      return Align(
        alignment: Alignment.centerLeft,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 1),
              child: Text(
                senderName!.trim(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: colors.muted),
              ),
            ),
            interactiveBubble,
            footer,
          ],
        ),
      );
    }

    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Column(
        crossAxisAlignment: mine
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [interactiveBubble, footer],
      ),
    );
  }

  Widget _footer(BuildContext context, AppColors colors, bool mine) {
    final failed = message.status == NearbyMessageStatus.failed;
    final String? statusTooltip = !mine
        ? null
        : switch (message.status) {
            NearbyMessageStatus.sending => tr('nearby.sending'),
            NearbyMessageStatus.sent => tr('nearby.sent'),
            NearbyMessageStatus.failed => tr('nearby.send_failed_retry'),
          };
    final Color? dotColor = !mine
        ? null
        : switch (message.status) {
            NearbyMessageStatus.sending => colors.faint,
            NearbyMessageStatus.sent => colors.accent,
            NearbyMessageStatus.failed => colors.danger,
          };
    final time = formatClock(
      DateTime.fromMillisecondsSinceEpoch(message.ts),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 4, left: 4, right: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (dotColor != null) ...[
            Tooltip(
              message: statusTooltip ?? '',
              child: Container(
                key: ValueKey('nearby-status-dot-${message.id}'),
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: dotColor,
                  shape: BoxShape.circle,
                ),
              ),
            ),
            const SizedBox(width: 4),
          ],
          if (mine && failed) ...[
            GestureDetector(
              // 文案缩短后补一点内边距，保证移动端容易点中。
              behavior: HitTestBehavior.opaque,
              onTap: onRetry,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 4,
                  vertical: 2,
                ),
                child: Text(
                  failedLabel ?? tr('nearby.send_failed_retry'),
                  style: TextStyle(
                    fontSize: 10,
                    color: colors.danger,
                    decoration: TextDecoration.underline,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 5),
          ] else if (!mine && failed) ...[
            Text(
              tr('nearby.receive_failed'),
              style: TextStyle(fontSize: 10, color: colors.muted),
            ),
            const SizedBox(width: 5),
          ],
          Text(
            time,
            style: TextStyle(fontSize: 10, color: colors.faint),
          ),
        ],
      ),
    );
  }

  Widget _buildFileCard(
    BuildContext context,
    AppColors colors,
    double maxWidth,
  ) {
    final mine = message.mine;
    final progress = message.status == NearbyMessageStatus.sending
        ? message.progress
        : null;
    final icon = message.isImage
        ? Icons.image_outlined
        : Icons.insert_drive_file_outlined;
    final card = Container(
      constraints: BoxConstraints(maxWidth: maxWidth),
      padding: const EdgeInsets.fromLTRB(10, 10, 12, 10),
      decoration: BoxDecoration(
        color: colors.panel,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(
          color: mine
              ? colors.accent.withValues(alpha: 0.35)
              : colors.border,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: colors.accent.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 20, color: colors.accent),
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  message.fileName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.25,
                    color: colors.text,
                  ),
                ),
                const SizedBox(height: 3),
                if (progress != null)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: progress > 0 ? progress : null,
                          minHeight: 4,
                          backgroundColor: colors.border,
                          color: colors.accent,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        _nearbyProgressLabel(
                          message,
                          showTransferStats: showTransferStats,
                          transferSpeed: transferSpeed,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 10.5, color: colors.muted),
                      ),
                    ],
                  )
                else
                  Text(
                    formatFileSize(message.fileSize),
                    style: TextStyle(fontSize: 10.5, color: colors.muted),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: message.status == NearbyMessageStatus.sent
          ? () => _openFile(context)
          : null,
      child: card,
    );
  }
}

/// 按图片原始宽高比计算完整展示尺寸，不裁切、不强行放大。
Size nearbyImageDisplaySize({
  required int imageWidth,
  required int imageHeight,
  required double maxWidth,
  required double maxHeight,
}) {
  if (imageWidth <= 0 || imageHeight <= 0 || maxWidth <= 0 || maxHeight <= 0) {
    return Size.zero;
  }
  final scale = math.min(
    1.0,
    math.min(maxWidth / imageWidth, maxHeight / imageHeight),
  );
  return Size(imageWidth * scale, imageHeight * scale);
}

String _nearbyProgressLabel(
  NearbyMessage message, {
  required bool showTransferStats,
  double? transferSpeed,
}) {
  final progress = message.progress;
  if (!showTransferStats) {
    return '${(progress * 100).round()}% · ${formatFileSize(message.fileSize)}';
  }
  final percent = (progress * 100).floor().clamp(0, 99);
  final speed = transferSpeed;
  if (speed == null || speed <= 0) {
    return '$percent% · ${tr('nearby.transfer_calculating')}';
  }
  final remainingBytes = (message.fileSize - message.transferredBytes).clamp(
    0,
    message.fileSize,
  );
  final seconds = (remainingBytes / speed).ceil();
  final remaining = seconds > 3600
      ? tr('nearby.remaining_over_hour')
      : trf('nearby.remaining_time', [
          formatTransferDuration(Duration(seconds: seconds)),
        ]);
  return '$percent% · ${formatTransferSpeed(speed)} · $remaining';
}

/// 图片消息：按比例完整展示缩略图，名称与大小放在方框外，发送中显示进度。
class _NearbyImageAttachment extends StatefulWidget {
  final NearbyMessage message;
  final AppColors colors;
  final bool mine;
  final double maxWidth;
  final double maxHeight;
  final bool showTransferStats;
  final double? transferSpeed;
  final VoidCallback onOpen;
  final Widget fallback;

  const _NearbyImageAttachment({
    required this.message,
    required this.colors,
    required this.mine,
    required this.maxWidth,
    required this.maxHeight,
    required this.showTransferStats,
    required this.transferSpeed,
    required this.onOpen,
    required this.fallback,
  });

  @override
  State<_NearbyImageAttachment> createState() => _NearbyImageAttachmentState();
}

class _NearbyImageAttachmentState extends State<_NearbyImageAttachment> {
  String? _resolveKey;
  ImageProvider? _provider;
  ImageStream? _stream;
  ImageStreamListener? _listener;
  Size? _displaySize;
  bool _failed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _startResolve();
  }

  @override
  void didUpdateWidget(covariant _NearbyImageAttachment oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.message.filePath != widget.message.filePath ||
        oldWidget.maxWidth != widget.maxWidth ||
        oldWidget.maxHeight != widget.maxHeight) {
      _detach();
      _startResolve();
    }
  }

  void _detach() {
    final listener = _listener;
    final stream = _stream;
    if (listener != null && stream != null) {
      stream.removeListener(listener);
    }
    _listener = null;
    _stream = null;
    _provider = null;
    _displaySize = null;
    _failed = false;
    _resolveKey = null;
  }

  void _startResolve() {
    final path = widget.message.filePath;
    final dpr = MediaQuery.of(context).devicePixelRatio;
    final cacheWidth = (widget.maxWidth * dpr).round().clamp(1, 4096);
    final key = '$path|$cacheWidth';
    if (_resolveKey == key) return;
    _detach();
    _resolveKey = key;
    final provider = ResizeImage.resizeIfNeeded(
      cacheWidth,
      null,
      FileImage(File(path)),
    );
    final stream = provider.resolve(createLocalImageConfiguration(context));
    final listener = ImageStreamListener(
      (info, _) {
        if (!mounted || _resolveKey != key) return;
        final size = nearbyImageDisplaySize(
          imageWidth: info.image.width,
          imageHeight: info.image.height,
          maxWidth: widget.maxWidth,
          maxHeight: widget.maxHeight,
        );
        setState(() {
          _provider = provider;
          _displaySize = size;
          _failed = false;
        });
      },
      onError: (_, _) {
        if (!mounted || _resolveKey != key) return;
        setState(() {
          _provider = null;
          _displaySize = null;
          _failed = true;
        });
      },
    );
    _stream = stream;
    _listener = listener;
    stream.addListener(listener);
  }

  @override
  void dispose() {
    _detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) return widget.fallback;
    final colors = widget.colors;
    final provider = _provider;
    final display = _displaySize;
    if (provider == null || display == null) {
      return Container(
        key: const ValueKey('nearby-image-loading'),
        width: math.min(160, widget.maxWidth),
        height: math.min(110, widget.maxHeight),
        decoration: BoxDecoration(
          color: colors.panel,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: colors.border),
        ),
        alignment: Alignment.center,
        child: Icon(Icons.image_outlined, size: 24, color: colors.faint),
      );
    }
    final message = widget.message;
    final progress = message.status == NearbyMessageStatus.sending
        ? message.progress
        : null;
    final progressWidth = math.min(
      widget.maxWidth,
      math.max(120.0, display.width),
    );
    return Column(
      crossAxisAlignment: widget.mine
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: message.status == NearbyMessageStatus.sent
              ? widget.onOpen
              : null,
          child: Container(
            width: display.width,
            height: display.height,
            decoration: BoxDecoration(
              color: colors.panel,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: widget.mine
                    ? colors.accent.withValues(alpha: 0.35)
                    : colors.border,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Image(
              image: provider,
              width: display.width,
              height: display.height,
              fit: BoxFit.contain,
              filterQuality: FilterQuality.medium,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
          ),
        ),
        const SizedBox(height: 4),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: widget.maxWidth),
          child: Text(
            '${message.fileName} · ${formatFileSize(message.fileSize)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: colors.muted),
          ),
        ),
        if (progress != null) ...[
          const SizedBox(height: 4),
          SizedBox(
            width: progressWidth,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: progress > 0 ? progress : null,
                    minHeight: 4,
                    backgroundColor: colors.border,
                    color: colors.accent,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  _nearbyProgressLabel(
                    message,
                    showTransferStats: widget.showTransferStats,
                    transferSpeed: widget.transferSpeed,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 10.5, color: colors.muted),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// 跨天消息的时间分隔标签。
class NearbyDateChip extends StatelessWidget {
  final int ts;

  const NearbyDateChip({super.key, required this.ts});

  @override
  Widget build(BuildContext context) {
    final colors = appColors(context);
    final time = DateTime.fromMillisecondsSinceEpoch(ts);
    final now = DateTime.now();
    String label;
    if (sameDay(time, now)) {
      label = tr('ui.today');
    } else if (sameDay(time, now.subtract(const Duration(days: 1)))) {
      label = tr('ui.yesterday');
    } else if (time.year == now.year) {
      label = trf('ui.arg_0___arg_1_2', [time.month, time.day]);
    } else {
      label = trf('ui.arg_0___arg_1___arg_2_2', [
        time.year,
        time.month,
        time.day,
      ]);
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
          decoration: BoxDecoration(
            color: colors.panel,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            label,
            style: TextStyle(fontSize: 10.5, color: colors.muted),
          ),
        ),
      ),
    );
  }
}

class NearbyComposer extends StatelessWidget {
  final TextEditingController controller;
  final VoidCallback onPick;
  final VoidCallback onSend;

  /// 附件选择流程进行中；此时禁用入口并显示加载状态。
  final bool busy;

  /// 系统选择器已返回、仍在读取/复制文件。
  final bool reading;

  /// 当前是否允许发送；断开连接后仅查看历史，输入与附件入口禁用。
  final bool enabled;

  const NearbyComposer({
    super.key,
    required this.controller,
    required this.onPick,
    required this.onSend,
    this.busy = false,
    this.reading = false,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    final colors = appColors(context);
    final input = TextField(
      controller: controller,
      enabled: enabled,
      minLines: 1,
      maxLines: 4,
      textInputAction: TextInputAction.newline,
      decoration: InputDecoration(
        hintText: enabled
            ? tr('nearby.input_hint')
            : tr('nearby.composer_disconnected'),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 10,
        ),
        filled: true,
        fillColor: colors.panel,
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(20),
          borderSide: BorderSide(color: colors.border),
        ),
        disabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(20),
          borderSide: BorderSide(color: colors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(20),
          borderSide: BorderSide(color: colors.accent),
        ),
      ),
    );
    void sendOnEnter() {
      if (!enabled) return;
      // 输入法组词时回车用于确认候选，不发送。
      final composing = controller.value.composing;
      if (composing.isValid && !composing.isCollapsed) return;
      if (controller.text.trim().isEmpty) return;
      onSend();
    }

    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
        decoration: BoxDecoration(
          color: colors.background,
          border: Border(top: BorderSide(color: colors.border)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (reading)
              Padding(
                padding: const EdgeInsets.only(left: 6, bottom: 6),
                child: Row(
                  children: [
                    SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: colors.accent,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      tr('nearby.reading_file'),
                      style: TextStyle(fontSize: 11.5, color: colors.muted),
                    ),
                  ],
                ),
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                IconButton(
                  tooltip: tr('nearby.send_file_or_image'),
                  onPressed: (busy || !enabled) ? null : onPick,
                  icon: busy
                      ? SizedBox(
                          key: const ValueKey('nearby-attach-busy'),
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: colors.accent,
                          ),
                        )
                      : Icon(
                          Icons.add_circle_outline,
                          color: enabled ? colors.accent : colors.faint,
                        ),
                ),
                Expanded(
                  // 桌面端 Enter 发送、Shift+Enter 换行；移动端回车换行。
                  child: AppPlatform.isDesktop
                      ? CallbackShortcuts(
                          bindings: {
                            const SingleActivator(LogicalKeyboardKey.enter):
                                sendOnEnter,
                            const SingleActivator(
                              LogicalKeyboardKey.numpadEnter,
                            ):
                                sendOnEnter,
                          },
                          child: input,
                        )
                      : input,
                ),
                const SizedBox(width: 6),
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: controller,
                  builder: (context, value, _) {
                    final canSend =
                        enabled && value.text.trim().isNotEmpty;
                    return IconButton.filled(
                      onPressed: canSend ? onSend : null,
                      icon: const Icon(Icons.arrow_upward, size: 20),
                    );
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 从近聊页进入会话。
Future<void> openNearbyChatScreen(BuildContext context, String peerId) {
  return Navigator.of(context)
      .push<void>(adaptivePageRoute(NearbyChatScreen(peerId: peerId)));
}
