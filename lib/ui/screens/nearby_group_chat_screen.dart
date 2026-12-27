import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/i18n.dart';
import '../../nearby/nearby_controller.dart';
import '../../nearby/nearby_models.dart';
import '../adaptive.dart';
import '../theme.dart';
import 'nearby_chat_screen.dart';
import 'nearby_message_actions.dart';

/// 群聊会话：复用近聊的消息气泡、输入区与文件传输状态。
class NearbyGroupChatScreen extends StatefulWidget {
  final String groupId;

  const NearbyGroupChatScreen({super.key, required this.groupId});

  @override
  State<NearbyGroupChatScreen> createState() => _NearbyGroupChatScreenState();
}

class _NearbyGroupChatScreenState extends State<NearbyGroupChatScreen> {
  final TextEditingController _input = TextEditingController();

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _sendText(NearbyController c) async {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    _input.clear();
    unawaited(c.sendGroupText(widget.groupId, text));
  }

  Future<void> _pickAttachments(NearbyController c) {
    return pickNearbyAttachments(
      context,
      (paths) => c.sendGroupFiles(widget.groupId, paths),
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
        currentGroupId: widget.groupId,
        globalPosition: globalPosition,
      ),
    );
  }

  Future<void> _confirmClear(NearbyController c) async {
    if (c.groupMessagesOf(widget.groupId).isEmpty) return;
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
    if (confirmed == true) c.clearGroupMessages(widget.groupId);
  }

  Future<void> _confirmDelete(NearbyController c) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tr('nearby.delete_group')),
        content: Text(tr('nearby.delete_group_confirm')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(tr('ui.cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(tr('ui.delete')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    c.deleteGroup(widget.groupId);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<NearbyController>();
    final colors = appColors(context);
    final group = c.group(widget.groupId);
    final messages = c.groupMessagesOf(widget.groupId);
    final title = group?.displayName ?? tr('nearby.group_default_name');
    final memberCount = group?.memberCount ?? 1;

    return Scaffold(
      appBar: DeerAppBar(
        actions: [
          PopupMenuButton<String>(
            tooltip: tr('ui.more'),
            onSelected: (value) {
              if (value == 'clear') _confirmClear(c);
              if (value == 'delete') _confirmDelete(c);
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'clear',
                child: Text(tr('chat.clear_chat_history_2')),
              ),
              PopupMenuItem(
                value: 'delete',
                child: Text(tr('nearby.delete_group')),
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
              trf('nearby.group_member_count', ['$memberCount']),
              style: TextStyle(fontSize: 11, color: colors.muted),
            ),
          ],
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: messages.isEmpty
                ? Center(
                    child: Text(
                      tr('nearby.group_empty_hint'),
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
                        key: ValueKey('${m.senderId}-${m.id}'),
                        message: m,
                        onMenu: (pos) => _openMessageMenu(c, m, pos),
                        senderName: !m.mine && m.senderName.trim().isNotEmpty
                            ? m.senderName
                            : null,
                        failedLabel: tr('nearby.group_partial_failed'),
                        onRetry:
                            m.mine && m.status == NearbyMessageStatus.failed
                            ? () => unawaited(
                                c.retryGroupMessage(widget.groupId, m.id),
                              )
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

/// 从近聊页进入群聊会话。
Future<void> openNearbyGroupChatScreen(BuildContext context, String groupId) {
  return Navigator.of(context).push<void>(
    adaptivePageRoute(NearbyGroupChatScreen(groupId: groupId)),
  );
}
