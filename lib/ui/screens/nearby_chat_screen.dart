import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/i18n.dart';
import '../../nearby/nearby_controller.dart';
import '../../nearby/nearby_models.dart';
import '../../services/folder_opener.dart';
import '../adaptive.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import 'nearby_message_actions.dart';

/// 选择图片或文件并交给发送回调，近聊单聊与群聊共用。
Future<void> pickNearbyAttachments(
  BuildContext context,
  Future<int> Function(List<String> paths) sendPaths,
) async {
  final choice = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) {
      final colors = appColors(sheetContext);
      Widget item(String value, IconData icon, String label) => ListTile(
        leading: Icon(icon, color: colors.accent),
        title: Text(label),
        onTap: () => Navigator.pop(sheetContext, value),
      );
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            item('image', Icons.image_outlined, tr('nearby.pick_image')),
            item('file', Icons.insert_drive_file_outlined, tr('nearby.pick_file')),
            const SizedBox(height: 6),
          ],
        ),
      );
    },
  );
  if (choice == null || !context.mounted) return;
  try {
    final files = await FilePicker.pickFiles(
      type: choice == 'image' ? FileType.image : FileType.any,
    );
    if (!context.mounted || files.isEmpty) return;
    final paths = files
        .map((f) => f.path)
        .whereType<String>()
        .where((p) => p.isNotEmpty)
        .toList();
    if (paths.isEmpty) return;
    final count = await sendPaths(paths);
    if (count == 0 && context.mounted) {
      showAppSnack(context, tr('nearby.file_unavailable'));
    }
  } catch (e) {
    if (context.mounted) {
      showAppSnack(context, trf('ui.could_not_choose_file__arg_0', ['$e']));
    }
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

  Future<void> _pickAttachments(NearbyController c) {
    return pickNearbyAttachments(
      context,
      (paths) => c.sendFiles(widget.peerId, paths),
    );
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

    return Scaffold(
      appBar: DeerAppBar(
        actions: [
          PopupMenuButton<String>(
            tooltip: tr('ui.more'),
            onSelected: (value) {
              if (value == 'clear') _confirmClear(c);
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'clear',
                child: Text(tr('chat.clear_chat_history_2')),
              ),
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
      body: Column(
        children: [
          if (link != NearbyLink.connected)
            _DisconnectedBar(
              connecting: link == NearbyLink.connecting,
              onReconnect: device == null ? null : () => c.connectDevice(device),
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
                      final m = messages[messages.length - 1 - index];
                      return NearbyMessageBubble(
                        message: m,
                        onMenu: (pos) => _openMessageMenu(c, m, pos),
                        onRetry: m.mine && m.status == NearbyMessageStatus.failed
                            ? () => c.retryMessage(widget.peerId, m.id)
                            : null,
                      );
                    },
                  ),
          ),
          NearbyComposer(
            controller: _input,
            onPick: () => _pickAttachments(c),
            onSend: () => _sendText(c),
          ),
        ],
      ),
    );
  }

}

class _DisconnectedBar extends StatelessWidget {
  final bool connecting;
  final VoidCallback? onReconnect;

  const _DisconnectedBar({
    required this.connecting,
    required this.onReconnect,
  });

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

  const NearbyMessageBubble({
    super.key,
    required this.message,
    this.onRetry,
    this.onMenu,
    this.senderName,
    this.failedLabel,
  });

  Future<void> _openFile(BuildContext context) async {
    if (message.filePath.isEmpty) return;
    final ok = await FolderOpener.open(message.filePath);
    if (!ok && context.mounted) {
      showAppSnack(context, tr('ui.could_not_open_download_folder'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = appColors(context);
    final mine = message.mine;
    final maxWidth = MediaQuery.of(context).size.width * 0.76;
    final bg = mine ? colors.accent : colors.panel;
    final fg = mine ? Colors.white : colors.text;
    final subFg = mine ? Colors.white70 : colors.muted;

    Widget content;
    if (message.kind == NearbyMessageKind.text) {
      content = Text(
        message.text,
        style: TextStyle(fontSize: 14, height: 1.4, color: fg),
      );
    } else {
      content = _fileContent(context, colors, fg, subFg);
    }

    Widget? status;
    if (mine) {
      if (message.status == NearbyMessageStatus.sending) {
        status = Text(
          tr('nearby.sending'),
          style: TextStyle(fontSize: 10.5, color: subFg),
        );
      } else if (message.status == NearbyMessageStatus.failed) {
        status = GestureDetector(
          onTap: onRetry,
          child: Text(
            failedLabel ?? tr('nearby.send_failed_retry'),
            style: TextStyle(
              fontSize: 10.5,
              color: mine ? Colors.white : colors.accent,
              decoration: TextDecoration.underline,
            ),
          ),
        );
      } else if (message.kind == NearbyMessageKind.text) {
        status = Text(
          tr('nearby.sent'),
          style: TextStyle(fontSize: 10.5, color: subFg),
        );
      }
    } else if (message.status == NearbyMessageStatus.failed) {
      status = Text(
        tr('nearby.receive_failed'),
        style: TextStyle(fontSize: 10.5, color: colors.muted),
      );
    }

    final bubble = Container(
      constraints: BoxConstraints(maxWidth: maxWidth),
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: EdgeInsets.fromLTRB(
        12,
        message.kind == NearbyMessageKind.file && message.isImage &&
                message.status == NearbyMessageStatus.sent
            ? 6
            : 9,
        12,
        8,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        border: mine ? null : Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment:
            mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          content,
          if (status != null) ...[const SizedBox(height: 3), status],
        ],
      ),
    );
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
          ],
        ),
      );
    }

    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: interactiveBubble,
    );
  }

  Widget _fileContent(
    BuildContext context,
    AppColors colors,
    Color fg,
    Color subFg,
  ) {
    final path = message.filePath;
    final showImage = message.isImage &&
        message.status == NearbyMessageStatus.sent &&
        path.isNotEmpty &&
        File(path).existsSync();
    final progress = message.status == NearbyMessageStatus.sending
        ? message.progress
        : null;
    final fileRow = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          showImage ? Icons.image_outlined : Icons.insert_drive_file_outlined,
          size: 22,
          color: subFg,
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                message.fileName,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: fg),
              ),
              const SizedBox(height: 2),
              if (progress != null)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 3),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: progress > 0 ? progress : null,
                        minHeight: 4,
                        backgroundColor: subFg.withValues(alpha: 0.25),
                        color: fg,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${(progress * 100).round()}% · ${formatFileSize(message.fileSize)}',
                      style: TextStyle(fontSize: 10.5, color: subFg),
                    ),
                  ],
                )
              else
                Text(
                  formatFileSize(message.fileSize),
                  style: TextStyle(fontSize: 10.5, color: subFg),
                ),
            ],
          ),
        ),
      ],
    );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: message.status == NearbyMessageStatus.sent
          ? () => _openFile(context)
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showImage) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(9),
              child: Image.file(
                File(path),
                width: 180,
                height: 180,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
            const SizedBox(height: 6),
          ],
          fileRow,
        ],
      ),
    );
  }
}

class NearbyComposer extends StatelessWidget {
  final TextEditingController controller;
  final VoidCallback onPick;
  final VoidCallback onSend;

  const NearbyComposer({
    super.key,
    required this.controller,
    required this.onPick,
    required this.onSend,
  });

  @override
  Widget build(BuildContext context) {
    final colors = appColors(context);
    final input = TextField(
      controller: controller,
      minLines: 1,
      maxLines: 4,
      textInputAction: TextInputAction.newline,
      decoration: InputDecoration(
        hintText: tr('nearby.input_hint'),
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
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(20),
          borderSide: BorderSide(color: colors.accent),
        ),
      ),
    );
    void sendOnEnter() {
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
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            IconButton(
              tooltip: tr('nearby.send_file_or_image'),
              onPressed: onPick,
              icon: Icon(Icons.add_circle_outline, color: colors.accent),
            ),
            Expanded(
              // 桌面端 Enter 发送、Shift+Enter 换行；移动端回车换行。
              child: AppPlatform.isDesktop
                  ? CallbackShortcuts(
                      bindings: {
                        const SingleActivator(LogicalKeyboardKey.enter):
                            sendOnEnter,
                        const SingleActivator(LogicalKeyboardKey.numpadEnter):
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
                final enabled = value.text.trim().isNotEmpty;
                return IconButton.filled(
                  onPressed: enabled ? onSend : null,
                  icon: const Icon(Icons.arrow_upward, size: 20),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// 从近聊页进入会话。
Future<void> openNearbyChatScreen(BuildContext context, String peerId) {
  return Navigator.of(context).push<void>(
    adaptivePageRoute(NearbyChatScreen(peerId: peerId)),
  );
}
