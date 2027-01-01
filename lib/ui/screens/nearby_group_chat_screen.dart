import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/helpers.dart';
import '../../core/i18n.dart';
import '../../nearby/nearby_controller.dart';
import '../../nearby/nearby_models.dart';
import '../../services/nearby_voice.dart';
import '../adaptive.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import 'nearby_chat_screen.dart';
import 'nearby_image_gallery.dart';
import 'nearby_info_dialogs.dart';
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
  NearbyController? _nearby;
  bool _pickingAttachments = false;
  bool _readingFile = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nearby = context.read<NearbyController>();
    if (_nearby != nearby) {
      _nearby?.leaveNearby();
      _nearby = nearby;
      nearby.enterNearby();
    }
  }

  @override
  void dispose() {
    _nearby?.leaveNearby();
    unawaited(NearbyVoicePlayer.instance.stop());
    _input.dispose();
    super.dispose();
  }

  Future<void> _sendText(NearbyController c) async {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    _input.clear();
    unawaited(c.sendGroupText(widget.groupId, text));
  }

  Future<void> _pickAttachments(NearbyController c) async {
    if (_pickingAttachments) return;
    setState(() => _pickingAttachments = true);
    try {
      await pickNearbyAttachments(
        context,
        (paths) => c.sendGroupFiles(widget.groupId, paths),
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
        currentGroupId: widget.groupId,
        globalPosition: globalPosition,
      ),
    );
  }

  Future<void> _renameGroup(NearbyController c) async {
    final group = c.group(widget.groupId);
    if (group == null) return;
    final name = await promptText(
      context,
      title: tr('ui.rename_group'),
      label: tr('nearby.group_name'),
      initial: group.name,
    );
    if (name == null || !mounted) return;
    c.renameGroup(widget.groupId, name);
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
          IconButton(
            tooltip: tr('nearby.invite_group'),
            icon: const Icon(Icons.person_add_alt_1_outlined),
            onPressed: () => unawaited(
              showNearbyGroupInviteDialog(context, c, widget.groupId),
            ),
          ),
          PopupMenuButton<String>(
            tooltip: tr('ui.more'),
            onSelected: (value) {
              if (value == 'about') {
                unawaited(
                  showNearbyGroupInfoDialog(context, c, widget.groupId),
                );
              }
              if (value == 'rename') unawaited(_renameGroup(c));
              if (value == 'clear') _confirmClear(c);
              if (value == 'delete') _confirmDelete(c);
            },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'about', child: Text(tr('nearby.about'))),
              PopupMenuItem(value: 'clear', child: Text(tr('ui.clear_3'))),
              PopupMenuItem(value: 'delete', child: Text(tr('ui.delete'))),
              PopupMenuItem(
                value: 'rename',
                child: Text(tr('ui.rename_group')),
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
      body: NearbyDropArea(
        enabled: c.enabled,
        onSendPaths: (paths) => c.sendGroupFiles(widget.groupId, paths),
        child: Column(
          children: [
            if (!c.enabled)
              NearbyConnectionOffBar(
                onEnable: () => unawaited(c.setEnabled(true)),
              ),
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
                        final i = messages.length - 1 - index;
                        final m = messages[i];
                        final previous = i > 0 ? messages[i - 1] : null;
                        final showDate =
                            previous == null ||
                            !sameDay(
                              DateTime.fromMillisecondsSinceEpoch(
                                previous.ts,
                              ),
                              DateTime.fromMillisecondsSinceEpoch(m.ts),
                            );
                        final bubble = NearbyMessageBubble(
                          key: ValueKey('${m.senderId}-${m.id}'),
                          message: m,
                          onMenu: (pos) => _openMessageMenu(c, m, pos),
                          onOpenImage: () => openNearbyImageGallery(
                            context,
                            messages: messages,
                            messageId: m.id,
                          ),
                          senderName: !m.mine && m.senderName.trim().isNotEmpty
                              ? m.senderName
                              : null,
                          // 有成员已收到、有成员失败时提示“部分未送达”，
                          // 全部失败仍用通用的“发送失败，点击重试”。
                          failedLabel:
                              m.groupDelivery.values.any(
                                (s) => s == NearbyMessageStatus.sent,
                              ) &&
                                  m.groupDelivery.values.any(
                                    (s) => s == NearbyMessageStatus.failed,
                                  )
                              ? tr('nearby.group_partial_failed')
                              : tr('nearby.send_failed_retry'),
                          onRetry:
                              m.mine &&
                                  m.status == NearbyMessageStatus.failed
                              ? () => unawaited(
                                  c.retryGroupMessage(widget.groupId, m.id),
                                )
                              : null,
                        );
                        if (!showDate) return bubble;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [NearbyDateChip(ts: m.ts), bubble],
                        );
                      },
                    ),
            ),
            NearbyComposer(
              controller: _input,
              enabled: c.enabled,
              busy: _pickingAttachments,
              reading: _readingFile,
              onPick: () => _pickAttachments(c),
              onSend: () => _sendText(c),
              createVoicePath: c.newVoiceRecordingPath,
              onSendVoice: (path, durationMs) {
                unawaited(c.sendGroupVoice(widget.groupId, path, durationMs));
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// 从近聊页进入群聊会话。
Future<void> openNearbyGroupChatScreen(BuildContext context, String groupId) {
  return Navigator.of(context)
      .push<void>(adaptivePageRoute(NearbyGroupChatScreen(groupId: groupId)));
}
