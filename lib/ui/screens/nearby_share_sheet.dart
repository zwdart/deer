import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../nearby/nearby_controller.dart';
import '../../nearby/nearby_models.dart';
import '../adaptive.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import 'nearby_chat_screen.dart';
import 'nearby_group_chat_screen.dart';
import 'nearby_info_dialogs.dart';
import 'qr_scanner_screen.dart';

/// 分享目标：单聊设备或群聊。
class NearbyShareTarget {
  final String peerId;
  final String groupId;
  final String displayName;

  const NearbyShareTarget.device({
    required this.peerId,
    required this.displayName,
  }) : groupId = '';

  const NearbyShareTarget.group({
    required this.groupId,
    required this.displayName,
  }) : peerId = '';

  bool get isGroup => groupId.isNotEmpty;
}

/// 展示统一的目标选择面板：选完即发送，取消即清理本次待发内容。
Future<void> presentNearbyShareTargets(
  BuildContext context,
  NearbyController controller,
) async {
  // 面板打开期间保持近聊发现，和进入近聊页时一样能列出附近新设备。
  controller.enterNearby();
  NearbyShareTarget? target;
  try {
    target = await showModalBottomSheet<NearbyShareTarget>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _NearbyShareTargetSheet(controller: controller),
    );
  } finally {
    controller.leaveNearby();
  }
  if (target == null) {
    controller.clearPendingShare();
    return;
  }
  final chosen = target;
  final connected = _isTargetConnected(controller, chosen);
  final sent = await controller.sendPendingShare(
    peerId: chosen.peerId,
    groupId: chosen.groupId,
  );
  if (!context.mounted) return;
  if (!sent) {
    controller.clearPendingShare();
    showAppSnack(context, tr('nearby.share_failed'));
    return;
  }
  final message = connected
      ? trf('nearby.share_sent', [chosen.displayName])
      : trf('nearby.share_saved', [chosen.displayName]);
  void openChat() {
    if (chosen.isGroup) {
      openNearbyGroupChatScreen(context, chosen.groupId);
    } else {
      openNearbyChatScreen(context, chosen.peerId);
    }
  }

  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 4),
        persist: false,
        action: SnackBarAction(label: tr('ui.view'), onPressed: openChat),
      ),
    );
}

bool _isTargetConnected(NearbyController controller, NearbyShareTarget target) {
  if (target.isGroup) {
    final group = controller.group(target.groupId);
    if (group == null) return false;
    return group.members.any(
      (m) => controller.device(m.id)?.isConnected ?? false,
    );
  }
  return controller.device(target.peerId)?.isConnected ?? false;
}

class _NearbyShareTargetSheet extends StatefulWidget {
  final NearbyController controller;

  const _NearbyShareTargetSheet({required this.controller});

  @override
  State<_NearbyShareTargetSheet> createState() =>
      _NearbyShareTargetSheetState();
}

class _NearbyShareTargetSheetState extends State<_NearbyShareTargetSheet> {
  bool _busy = false;

  Future<bool> _confirmEnabled() async {
    final c = widget.controller;
    if (c.enabled) return true;
    final ok = await confirmAction(
      context,
      title: tr('nearby.connection_off_title'),
      message: tr('nearby.connection_off_turn_on'),
      confirm: tr('nearby.connection_on'),
    );
    if (!ok || !mounted) return false;
    await c.setEnabled(true);
    return mounted;
  }

  Future<void> _scan() async {
    if (_busy) return;
    final raw = await Navigator.of(context).push<String>(
      adaptivePageRoute(QrScannerScreen(hint: tr('nearby.scan_hint'))),
    );
    if (!mounted || raw == null || raw.trim().isEmpty) return;
    await _resolveRaw(raw.trim(), fromScan: true);
  }

  Future<void> _enterAddress() async {
    if (_busy) return;
    final raw = await showNearbyAddressDialog(context);
    if (!mounted || raw == null || raw.trim().isEmpty) return;
    await _resolveRaw(raw.trim(), fromScan: false);
  }

  Future<void> _resolveRaw(String raw, {required bool fromScan}) async {
    final c = widget.controller;
    final parsed = parseNearbyTarget(raw);
    if (parsed == null) {
      showAppSnack(
        context,
        tr(fromScan ? 'nearby.invalid_qr' : 'nearby.invalid_address'),
      );
      return;
    }
    if (!await _confirmEnabled() || !mounted) return;
    if (parsed.isGroup) {
      final gid = parsed.groupId ?? '';
      if (gid.isEmpty) return;
      final existing = c.group(gid);
      if (existing != null) {
        if (mounted) {
          Navigator.pop(
            context,
            NearbyShareTarget.group(
              groupId: existing.id,
              displayName: existing.displayName,
            ),
          );
        }
        return;
      }
      final joined = await showNearbyGroupJoinDialog(context, c, raw, parsed);
      if (!mounted || joined == null || joined.isEmpty) return;
      final group = c.group(joined);
      Navigator.pop(
        context,
        NearbyShareTarget.group(
          groupId: joined,
          displayName: group?.displayName ?? tr('nearby.groups'),
        ),
      );
      return;
    }
    setState(() => _busy = true);
    try {
      final id = await c.connectAddress(raw);
      if (!mounted) return;
      if (id == null) {
        showAppSnack(context, tr('nearby.connect_failed'));
        return;
      }
      final device = c.device(id);
      Navigator.pop(
        context,
        NearbyShareTarget.device(
          peerId: id,
          displayName: device?.displayName ?? id,
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = appColors(context);
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final c = widget.controller;
        final pending = c.pendingShare;
        final groups = c.sortedGroups();
        final devices = c.sortedDevices();
        final now = DateTime.now();
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.82,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('nearby.share_to'),
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: colors.text,
                      ),
                    ),
                    if (pending != null && !pending.isEmpty) ...[
                      const SizedBox(height: 8),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: colors.background,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: colors.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (pending.files.isNotEmpty)
                              Text(
                                trf('nearby.share_files', [
                                  '${pending.files.length}',
                                ]),
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: colors.text,
                                ),
                              ),
                            if (pending.text.trim().isNotEmpty) ...[
                              if (pending.files.isNotEmpty)
                                const SizedBox(height: 3),
                              Text(
                                pending.text.trim(),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: colors.muted,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (_busy)
                const LinearProgressIndicator(minHeight: 2)
              else
                const SizedBox(height: 2),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                  children: [
                    if (groups.isEmpty && devices.isEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
                        child: Text(
                          tr('nearby.share_empty'),
                          style: TextStyle(fontSize: 13, color: colors.muted),
                        ),
                      ),
                    if (groups.isNotEmpty) ...[
                      _SectionLabel(label: tr('nearby.groups')),
                      for (final g in groups)
                        ListTile(
                          leading: CircleAvatar(
                            backgroundColor: colors.accent.withValues(
                              alpha: 0.12,
                            ),
                            child: Icon(
                              Icons.group_outlined,
                              size: 20,
                              color: colors.accent,
                            ),
                          ),
                          title: Text(
                            g.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            trf('nearby.group_member_count', [
                              '${g.memberCount}',
                            ]),
                            style: TextStyle(fontSize: 12, color: colors.muted),
                          ),
                          onTap: _busy
                              ? null
                              : () => Navigator.pop(
                                  context,
                                  NearbyShareTarget.group(
                                    groupId: g.id,
                                    displayName: g.displayName,
                                  ),
                                ),
                        ),
                    ],
                    if (devices.isNotEmpty) ...[
                      _SectionLabel(label: tr('nearby.forward_devices')),
                      for (final d in devices)
                        ListTile(
                          leading: CircleAvatar(
                            backgroundColor: colors.panel,
                            child: Icon(
                              d.isConnected
                                  ? Icons.computer_outlined
                                  : Icons.devices_other_outlined,
                              size: 20,
                              color: d.isConnected
                                  ? colors.accent
                                  : colors.muted,
                            ),
                          ),
                          title: Text(
                            d.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            d.isConnected
                                ? tr('nearby.connected')
                                : d.link == NearbyLink.connecting
                                ? tr('nearby.connecting')
                                : d.isFresh(now)
                                ? tr('nearby.nearby')
                                : tr('nearby.recent'),
                            style: TextStyle(fontSize: 12, color: colors.muted),
                          ),
                          onTap: _busy
                              ? null
                              : () => Navigator.pop(
                                  context,
                                  NearbyShareTarget.device(
                                    peerId: d.id,
                                    displayName: d.displayName,
                                  ),
                                ),
                        ),
                    ],
                  ],
                ),
              ),
              Divider(height: 1, color: colors.border),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                child: Row(
                  children: [
                    if (AppPlatform.isMobile) ...[
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _busy ? null : _scan,
                          icon: const Icon(Icons.qr_code_scanner, size: 18),
                          label: Text(tr('nearby.scan')),
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _busy ? null : _enterAddress,
                        icon: const Icon(Icons.link, size: 18),
                        label: Text(tr('nearby.enter_address')),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SectionLabel extends StatelessWidget {
  final String label;

  const _SectionLabel({required this.label});

  @override
  Widget build(BuildContext context) {
    final colors = appColors(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: colors.muted,
        ),
      ),
    );
  }
}
