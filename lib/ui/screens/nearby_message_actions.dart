import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/i18n.dart';
import '../../nearby/nearby_controller.dart';
import '../../nearby/nearby_models.dart';
import '../adaptive.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';

enum _NearbyMessageAction { copyFull, selectText, share, forward, copyPath }

class _NearbyMenuEntry {
  final _NearbyMessageAction action;
  final IconData icon;
  final String label;

  const _NearbyMenuEntry(this.action, this.icon, this.label);
}

class _NearbyForwardTarget {
  final String id;
  final bool isGroup;
  final String displayName;

  const _NearbyForwardTarget({
    required this.id,
    required this.isGroup,
    required this.displayName,
  });
}

/// 长按或右键消息气泡后的操作菜单，单聊与群聊共用。
/// 桌面端在点击位置弹出菜单，移动端仍为底部弹层。
Future<void> showNearbyMessageMenu(
  BuildContext context,
  NearbyController controller,
  NearbyMessage message, {
  String? currentPeerId,
  String? currentGroupId,
  Offset? globalPosition,
}) async {
  final isText = message.kind == NearbyMessageKind.text;
  if (!isText && message.status != NearbyMessageStatus.sent) return;

  final entries = <_NearbyMenuEntry>[
    if (isText) ...[
      _NearbyMenuEntry(
        _NearbyMessageAction.copyFull,
        Icons.copy_outlined,
        tr('nearby.copy_full'),
      ),
      _NearbyMenuEntry(
        _NearbyMessageAction.selectText,
        Icons.text_fields,
        tr('nearby.select_text'),
      ),
    ],
    // Linux 的 share_plus 不支持文件分享，文件消息直接不显示。
    if (isText || !AppPlatform.isLinux)
      _NearbyMenuEntry(
        _NearbyMessageAction.share,
        Icons.share_outlined,
        tr('ui.share'),
      ),
    _NearbyMenuEntry(
      _NearbyMessageAction.forward,
      Icons.forward_outlined,
      tr('nearby.forward'),
    ),
    if (!isText)
      _NearbyMenuEntry(
        _NearbyMessageAction.copyPath,
        Icons.link,
        tr('ui.copy_path'),
      ),
  ];

  final action = AppPlatform.isDesktop
      ? await _showDesktopMessageMenu(context, entries, globalPosition)
      : await showAdaptiveActionSheet<_NearbyMessageAction>(
          context,
          title: tr('nearby.message_actions'),
          actions: [
            for (final e in entries)
              AdaptiveSheetAction(
                value: e.action,
                icon: e.icon,
                label: e.label,
              ),
          ],
        );
  if (action == null || !context.mounted) return;

  switch (action) {
    case _NearbyMessageAction.copyFull:
      await Clipboard.setData(ClipboardData(text: message.text));
      if (context.mounted) showAppSnack(context, tr('ui.copied'));
      break;
    case _NearbyMessageAction.selectText:
      final selected = await showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        useSafeArea: true,
        builder: (_) => _NearbyTextSelectionSheet(text: message.text),
      );
      if (selected == null || selected.isEmpty || !context.mounted) return;
      await Clipboard.setData(ClipboardData(text: selected));
      if (context.mounted) showAppSnack(context, tr('ui.copied'));
      break;
    case _NearbyMessageAction.share:
      await _shareNearbyMessage(context, message);
      break;
    case _NearbyMessageAction.forward:
      await _forwardNearbyMessage(
        context,
        controller,
        message,
        currentPeerId: currentPeerId,
        currentGroupId: currentGroupId,
      );
      break;
    case _NearbyMessageAction.copyPath:
      await _copyNearbyMessagePath(context, message.filePath);
      break;
  }
}

Future<_NearbyMessageAction?> _showDesktopMessageMenu(
  BuildContext context,
  List<_NearbyMenuEntry> entries,
  Offset? globalPosition,
) {
  final overlay = Overlay.of(context).context.findRenderObject();
  final size = overlay is RenderBox && overlay.hasSize
      ? overlay.size
      : MediaQuery.sizeOf(context);
  final anchor = globalPosition ?? Offset(size.width / 2, size.height / 2);
  final dx = anchor.dx.clamp(0.0, size.width);
  final dy = anchor.dy.clamp(0.0, size.height);
  final colors = appColors(context);
  // showMenu 自身会把菜单夹在屏幕内（保留 8px 边距），保证完整可见。
  return showMenu<_NearbyMessageAction>(
    context: context,
    position: RelativeRect.fromLTRB(dx, dy, size.width - dx, size.height - dy),
    items: [
      for (final e in entries)
        PopupMenuItem<_NearbyMessageAction>(
          value: e.action,
          child: Row(
            children: [
              Icon(e.icon, size: 19, color: colors.muted),
              const SizedBox(width: 12),
              Text(e.label),
            ],
          ),
        ),
    ],
  );
}

Future<void> _shareNearbyMessage(
  BuildContext context,
  NearbyMessage message,
) async {
  final isText = message.kind == NearbyMessageKind.text;
  XFile? file;
  if (isText) {
    if (message.text.trim().isEmpty) {
      if (context.mounted) showAppSnack(context, tr('nearby.share_failed'));
      return;
    }
  } else {
    final path = message.filePath;
    var exists = false;
    if (path.isNotEmpty) {
      try {
        exists = File(path).existsSync();
      } catch (_) {}
    }
    if (!exists) {
      if (context.mounted) showAppSnack(context, tr('nearby.share_missing'));
      return;
    }
    file = XFile(path);
  }
  try {
    await SharePlus.instance.share(
      isText
          ? ShareParams(text: message.text)
          : ShareParams(files: [file!], text: message.fileName),
    );
  } catch (_) {
    if (context.mounted) showAppSnack(context, tr('nearby.share_failed'));
  }
}

Future<void> _copyNearbyMessagePath(
  BuildContext context,
  String path,
) async {
  if (path.isEmpty) {
    showAppSnack(context, tr('nearby.copy_path_empty'));
    return;
  }
  // 桌面端仍校验文件有效性；移动端只查看记录中的原始路径。
  if (AppPlatform.isDesktop) {
    var exists = false;
    try {
      exists = File(path).existsSync();
    } catch (_) {}
    if (!exists) {
      showAppSnack(context, tr('nearby.copy_path_missing'));
      return;
    }
  }
  await Clipboard.setData(ClipboardData(text: path));
  if (context.mounted) showAppSnack(context, tr('ui.path_copied'));
}

Future<void> _forwardNearbyMessage(
  BuildContext context,
  NearbyController controller,
  NearbyMessage message, {
  String? currentPeerId,
  String? currentGroupId,
}) async {
  if (message.kind == NearbyMessageKind.file &&
      !await controller.canForwardMessage(message)) {
    if (context.mounted) {
      showAppSnack(context, tr('nearby.forward_missing'));
    }
    return;
  }
  if (!context.mounted) return;

  final target = await _pickNearbyForwardTarget(
    context,
    controller,
    currentPeerId: currentPeerId,
    currentGroupId: currentGroupId,
  );
  if (target == null || !context.mounted) return;

  final ok = await controller.forwardMessage(
    message,
    peerId: target.isGroup ? '' : target.id,
    groupId: target.isGroup ? target.id : '',
  );
  if (!context.mounted) return;
  if (!ok) {
    showAppSnack(
      context,
      tr(
        message.kind == NearbyMessageKind.file
            ? 'nearby.forward_missing'
            : 'nearby.forward_failed',
      ),
    );
    return;
  }
  showAppSnack(
    context,
    trf('nearby.forwarded_to', [target.displayName]),
  );
}

Future<_NearbyForwardTarget?> _pickNearbyForwardTarget(
  BuildContext context,
  NearbyController controller, {
  String? currentPeerId,
  String? currentGroupId,
}) async {
  final groups = controller
      .sortedGroups()
      .where((g) => g.id != currentGroupId)
      .toList();
  final devices = controller
      .sortedDevices()
      .where((d) => d.id != currentPeerId)
      .toList();
  if (groups.isEmpty && devices.isEmpty) {
    showAppSnack(context, tr('nearby.no_forward_targets'));
    return null;
  }

  return showAdaptiveActionSheet<_NearbyForwardTarget>(
    context,
    title: tr('nearby.forward_to'),
    actions: [
      for (final g in groups)
        AdaptiveSheetAction(
          value: _NearbyForwardTarget(
            id: g.id,
            isGroup: true,
            displayName: g.displayName,
          ),
          icon: Icons.group_outlined,
          label:
              '${g.displayName} · '
              '${trf('nearby.group_member_count', ['${g.memberCount}'])}',
          section: tr('nearby.groups'),
        ),
      for (final d in devices)
        AdaptiveSheetAction(
          value: _NearbyForwardTarget(
            id: d.id,
            isGroup: false,
            displayName: d.displayName,
          ),
          icon: d.isConnected ? Icons.devices : Icons.devices_other,
          label: d.displayName,
          section: tr('nearby.forward_devices'),
        ),
    ],
  );
}

class _NearbyTextSelectionSheet extends StatefulWidget {
  final String text;

  const _NearbyTextSelectionSheet({required this.text});

  @override
  State<_NearbyTextSelectionSheet> createState() =>
      _NearbyTextSelectionSheetState();
}

class _NearbyTextSelectionSheetState extends State<_NearbyTextSelectionSheet> {
  TextSelection _selection = const TextSelection.collapsed(offset: 0);

  String? get _selectedText {
    final selection = _selection;
    if (!selection.isValid || selection.isCollapsed) return null;
    final start = selection.start.clamp(0, widget.text.length);
    final end = selection.end.clamp(0, widget.text.length);
    if (end <= start) return null;
    return widget.text.substring(start, end);
  }

  @override
  Widget build(BuildContext context) {
    final colors = appColors(context);
    final selected = _selectedText;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.55;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tr('nearby.select_text'),
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: colors.text,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              tr('nearby.select_text_hint'),
              style: TextStyle(fontSize: 12, color: colors.muted),
            ),
            const SizedBox(height: 10),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxHeight),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colors.panel,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: colors.border),
                ),
                child: SingleChildScrollView(
                  child: SelectableText(
                    widget.text,
                    onSelectionChanged: (selection, _) {
                      if (mounted) setState(() => _selection = selection);
                    },
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.5,
                      color: colors.text,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(tr('nearby.close')),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: selected == null
                      ? null
                      : () => Navigator.pop(context, selected),
                  child: Text(tr('nearby.copy_selected')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
