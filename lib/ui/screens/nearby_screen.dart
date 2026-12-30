import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/i18n.dart';
import '../../core/models.dart' show relativeSeenText;
import '../../nearby/nearby_controller.dart';
import '../../nearby/nearby_models.dart';
import '../adaptive.dart';
import '../dialogs/dialogs.dart';
import '../qr_image_pick.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'nearby_chat_screen.dart';
import 'nearby_files_screen.dart';
import 'nearby_group_chat_screen.dart';
import 'nearby_info_dialogs.dart';
import 'nearby_qr_dialog.dart';
import 'qr_scanner_screen.dart';

/// 会话列表里的摘要。历史数据中的 `[语音]`/`[文件]` 标记是固定中文，
/// 展示时映射成当前语言，避免英文界面出现中文；存储格式保持不变。
String localizeNearbySummary(String raw) {
  if (raw == '[语音]') return tr('nearby.summary_voice');
  if (raw.startsWith('[文件]')) {
    final name = raw.substring('[文件]'.length).trim();
    final label = tr('nearby.summary_file');
    return name.isEmpty ? label : '$label $name';
  }
  return raw;
}

/// 展示扫描到的二维码内容；若是有效近聊地址且用户点了「聊天」返回 true。
Future<bool> showNearbyScanResultDialog(
  BuildContext context,
  String raw, {
  String? selfId,
}) async {
  final content = raw.trim();
  final target = parseNearbyTarget(content);
  final isSelf = target?.id != null && target!.id == selfId;
  final startChat = await showDialog<bool>(
    context: context,
    builder: (_) =>
        _ScanResultDialog(content: content, target: target, isSelf: isSelf),
  );
  return startChat ?? false;
}

/// 「近聊快传」：同一局域网内连接、发文字、发文件。
/// 停留在近聊任一页面且开关开启时保持低频发现，关闭开关或切后台即停止。
class NearbyScreen extends StatefulWidget {
  const NearbyScreen({super.key});

  @override
  State<NearbyScreen> createState() => _NearbyScreenState();
}

class _NearbyScreenState extends State<NearbyScreen> {
  NearbyController? _nearby;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nearby = context.read<NearbyController>();
    if (!identical(nearby, _nearby)) {
      _nearby?.leaveNearby();
      _nearby = nearby;
      nearby.enterNearby();
    }
  }

  @override
  void dispose() {
    _nearby?.leaveNearby();
    super.dispose();
  }

  Future<void> _tapDevice(NearbyController c, NearbyDevice device) async {
    final staged = c.draft != null && !c.draft!.isEmpty;
    final canViewHistory =
        device.hasHistory || c.messagesOf(device.id).isNotEmpty;
    if (device.isConnecting) {
      // 正在连接的历史设备也允许先进入查看记录，连接完成后页面会自动更新。
      if (canViewHistory && !staged) {
        await _openChat(device.id);
      }
      return;
    }
    var id = device.id;
    if (!device.isConnected) {
      // 有历史的设备直接进入会话查看记录，同时后台尝试连接一次；
      // 没历史的附近新设备保持“先连接成功再进入”的原有行为。
      if (canViewHistory && !staged) {
        unawaited(c.connectDevice(device).catchError((_) => null));
        await _openChat(id);
        return;
      }
      id = await c.connectDevice(device) ?? '';
      if (!mounted) return;
      if (id.isEmpty) {
        showAppSnack(context, tr('nearby.connect_failed'));
        return;
      }
    }
    if (staged) unawaited(c.sendDraftTo(id));
    if (!mounted) return;
    await _openChat(id);
  }

  Future<void> _openChat(String id) async {
    await openNearbyChatScreen(context, id);
  }

  Future<void> _openGroup(String groupId) async {
    await openNearbyGroupChatScreen(context, groupId);
  }

  /// 关闭开关前如有活跃连接或传输，先确认避免误触中断。
  Future<void> _toggleConnection(NearbyController c) async {
    if (!c.enabled) {
      await c.setEnabled(true);
      return;
    }
    final busy =
        c.transferActive ||
        c.sortedDevices().any(
          (d) =>
              d.link == NearbyLink.connected ||
              d.link == NearbyLink.connecting,
        );
    if (busy) {
      final ok = await confirmAction(
        context,
        title: tr('nearby.connection_off_title'),
        message: tr('nearby.connection_off_confirm'),
        confirm: tr('nearby.close'),
        destructive: true,
      );
      if (!ok || !mounted) return;
    }
    await c.setEnabled(false);
  }

  /// 用户主动扫码/输入地址/加入群聊时若开关关闭，先确认开启。
  Future<bool> _confirmEnabled(NearbyController c) async {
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

  Future<void> _newGroup(NearbyController c) async {
    final existing = c.sortedGroups().length;
    final base = tr('nearby.group_default_name');
    final defaultName = existing == 0 ? base : '$base ${existing + 1}';
    final result = await showDialog<_NewGroupResult>(
      context: context,
      builder: (_) =>
          _NewGroupDialog(devices: c.sortedDevices(), defaultName: defaultName),
    );
    if (!mounted || result == null) return;
    final group = c.createGroup(name: result.name, memberIds: result.memberIds);
    if (!mounted) return;
    await _openGroup(group.id);
  }

  Future<void> _deleteRecentDevice(
    NearbyController c,
    NearbyDevice device,
  ) async {
    final ok = await confirmAction(
      context,
      title: tr('nearby.remove_recent'),
      message: trf('nearby.remove_recent_confirm', [device.displayName]),
      confirm: tr('ui.remove_3'),
      destructive: true,
    );
    if (!ok || !mounted) return;
    final removed = await c.deleteRecentDevices({device.id});
    if (!mounted || removed == 0) return;
    showAppSnack(context, trf('nearby.removed_devices', [removed]));
  }

  Future<void> _clearRecent(
    NearbyController c,
    List<NearbyDevice> recent,
  ) async {
    if (recent.isEmpty) return;
    final ok = await confirmAction(
      context,
      title: tr('nearby.clear_recent'),
      message: trf('nearby.clear_recent_confirm', ['${recent.length}']),
      confirm: tr('ui.clear_3'),
      destructive: true,
    );
    if (!ok || !mounted) return;
    final removed = await c.deleteRecentDevices(
      recent.map((d) => d.id).toSet(),
    );
    if (!mounted || removed == 0) return;
    showAppSnack(context, trf('nearby.removed_devices', [removed]));
  }

  Future<void> _connectRaw(
    NearbyController c,
    String raw, {
    bool fromScan = false,
  }) async {
    final target = parseNearbyTarget(raw);
    if (target == null) {
      showAppSnack(
        context,
        tr(fromScan ? 'nearby.invalid_qr' : 'nearby.invalid_address'),
      );
      return;
    }
    if (!await _confirmEnabled(c) || !mounted) return;
    final staged = c.draft != null && !c.draft!.isEmpty;
    final id = await c.connectAddress(raw);
    if (!mounted) return;
    if (id == null) {
      showAppSnack(context, tr('nearby.connect_failed'));
      return;
    }
    if (staged) unawaited(c.sendDraftTo(id));
    if (!mounted) return;
    await _openChat(id);
  }

  Future<void> _scan(NearbyController c) async {
    final raw = await Navigator.of(context).push<String>(
      adaptivePageRoute(QrScannerScreen(hint: tr('nearby.scan_hint'))),
    );
    if (!mounted || raw == null || raw.trim().isEmpty) return;
    await _handleScanned(c, raw, fromScan: true);
  }

  Future<void> _handleScanned(
    NearbyController c,
    String raw, {
    required bool fromScan,
  }) async {
    final content = raw.trim();
    final target = parseNearbyTarget(content);
    if (target != null && target.isGroup) {
      await _joinGroupByScan(c, content, target);
      return;
    }
    await _connectRaw(c, content, fromScan: fromScan);
  }

  Future<void> _joinGroupByScan(
    NearbyController c,
    String raw,
    NearbyTarget target,
  ) async {
    final gid = target.groupId;
    if (gid == null || gid.isEmpty) return;
    if (target.id != null && target.id == c.selfId) {
      showAppSnack(context, tr('nearby.join_self_qr'));
      return;
    }
    if (c.group(gid) != null) {
      await _openGroup(gid);
      return;
    }
    if (!await _confirmEnabled(c) || !mounted) return;
    final joinedId = await showNearbyGroupJoinDialog(context, c, raw, target);
    if (!mounted || joinedId == null || joinedId.isEmpty) return;
    showAppSnack(context, tr('nearby.joined_group'));
    await _openGroup(joinedId);
  }

  /// 桌面端「扫一扫」：没有摄像头，直接从图片识别二维码。
  Future<void> _scanImage(NearbyController c) async {
    final raw = await pickQrImageFromDevice(context);
    if (!mounted || raw == null) return;
    final content = raw.trim();
    if (content.isEmpty) {
      showAppSnack(context, tr('rss.no_qr_found'));
      return;
    }
    final target = parseNearbyTarget(content);
    if (target != null && target.isGroup) {
      await _joinGroupByScan(c, content, target);
      return;
    }
    final startChat = await showNearbyScanResultDialog(
      context,
      content,
      selfId: c.selfId,
    );
    if (!mounted || !startChat) return;
    await _connectRaw(c, content, fromScan: true);
  }

  Future<void> _manualInput(NearbyController c) async {
    final raw = await showDialog<String>(
      context: context,
      builder: (_) => const _AddressDialog(),
    );
    if (!mounted || raw == null) return;
    await _connectRaw(c, raw);
  }

  Future<void> _showAddressQr(NearbyController c) async {
    if (!c.enabled) {
      showAppSnack(context, tr('nearby.connection_off_qr_hint'));
      return;
    }
    final payload = c.qrPayload;
    final address = '${c.lanIp}:${c.port}';
    final colors = appColors(context);
    await showNearbyQrDialog(
      context,
      title: tr('nearby.address_qr'),
      payload: payload,
      caption: address,
      hint: tr('nearby.qr_scan_hint'),
      copyValue: payload.isEmpty ? null : address,
      info: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: colors.background,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: colors.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              tr('nearby.my_address'),
              style: TextStyle(fontSize: 11, color: colors.muted),
            ),
            const SizedBox(height: 2),
            Text(
              address,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: colors.text,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<NearbyController>();
    final colors = appColors(context);
    final now = DateTime.now();
    final all = c.sortedDevices();
    final active = all.where((d) => d.link != NearbyLink.disconnected).toList();
    // 关闭开关后不再展示「在附近」；历史记录和群聊保留。
    final nearby = c.enabled
        ? all
              .where(
                (d) => d.link == NearbyLink.disconnected && d.isFresh(now),
              )
              .toList()
        : <NearbyDevice>[];
    final recent = all
        .where((d) => d.link == NearbyLink.disconnected && !d.isFresh(now))
        .toList();
    final groups = c.sortedGroups();
    final empty =
        active.isEmpty && nearby.isEmpty && recent.isEmpty && groups.isEmpty;

    return Scaffold(
      appBar: DeerAppBar(
        title: Text(tr('nearby.title')),
        actions: [
          if (AppPlatform.isMobile)
            IconAction(
              icon: Icons.qr_code_scanner,
              tooltip: tr('nearby.scan'),
              onPressed: () => _scan(c),
            ),
          IconAction(
            // 近聊连接总开关：开启时高亮，关闭后停发现、断开并拒绝新连接。
            icon: c.enabled ? Icons.wifi : Icons.wifi_off,
            tooltip: tr(
              c.enabled ? 'nearby.connection_turn_off' : 'nearby.connection_turn_on',
            ),
            color: c.enabled ? colors.accent : null,
            onPressed: () => _toggleConnection(c),
          ),
          PopupMenuButton<String>(
            tooltip: tr('ui.more'),
            onSelected: (value) {
              switch (value) {
                case 'qr':
                  _showAddressQr(c);
                  break;
                case 'manual':
                  _manualInput(c);
                  break;
                case 'scan':
                  _scanImage(c);
                  break;
                case 'cache':
                  unawaited(
                    Navigator.of(context).push<void>(
                      adaptivePageRoute(const NearbyFilesScreen()),
                    ),
                  );
                  break;
                case 'about':
                  unawaited(showNearbyAboutDialog(context));
                  break;
              }
            },
            itemBuilder: (_) => [
              if (AppPlatform.isDesktop)
                PopupMenuItem(value: 'scan', child: Text(tr('nearby.scan'))),
              PopupMenuItem(value: 'qr', child: Text(tr('nearby.address_qr'))),
              PopupMenuItem(
                value: 'manual',
                child: Text(tr('nearby.enter_address')),
              ),
              PopupMenuItem(
                value: 'cache',
                child: Text(tr('nearby.clear_cache')),
              ),
              PopupMenuItem(value: 'about', child: Text(tr('nearby.about'))),
            ],
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          if (c.draft != null && !c.draft!.isEmpty) ...[
            const SizedBox(height: 12),
            _DraftCard(controller: c),
          ],
          const SizedBox(height: 4),
          _GroupSectionHeader(onCreate: () => _newGroup(c)),
          if (groups.isNotEmpty) ...[
            for (final g in groups)
              _GroupTile(group: g, onTap: () => _openGroup(g.id)),
            const SizedBox(height: 6),
          ],
          const SizedBox(height: 6),
          if (empty)
            _EmptyNearby(
              enabled: c.enabled,
              onEnable: () => c.setEnabled(true),
              onScan: AppPlatform.isMobile ? () => _scan(c) : null,
              onManual: () => _manualInput(c),
            )
          else ...[
            if (!c.enabled) ...[
              _ConnectionOffCard(onEnable: () => c.setEnabled(true)),
              const SizedBox(height: 10),
            ],
            if (active.isNotEmpty) ...[
              _SectionLabel(tr('nearby.connected')),
              for (final d in active)
                _DeviceTile(device: d, now: now, onTap: () => _tapDevice(c, d)),
              const SizedBox(height: 10),
            ],
            if (nearby.isNotEmpty) ...[
              _SectionLabel(tr('nearby.nearby')),
              for (final d in nearby)
                _DeviceTile(device: d, now: now, onTap: () => _tapDevice(c, d)),
              const SizedBox(height: 10),
            ],
            if (recent.isNotEmpty) ...[
              _RecentSectionHeader(
                onClear: () => _clearRecent(c, recent),
              ),
              for (final d in recent)
                _DeviceTile(
                  device: d,
                  now: now,
                  onTap: () => _tapDevice(c, d),
                  onRemove: () => _deleteRecentDevice(c, d),
                ),
            ],
            if (nearby.isEmpty && active.isEmpty && c.enabled) ...[
              const SizedBox(height: 16),
              Center(
                child: Text(
                  tr('nearby.searching'),
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: colors.muted),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _NewGroupResult {
  final String name;
  final List<String> memberIds;

  const _NewGroupResult({required this.name, required this.memberIds});
}

class _NewGroupDialog extends StatefulWidget {
  final List<NearbyDevice> devices;
  final String defaultName;

  const _NewGroupDialog({required this.devices, required this.defaultName});

  @override
  State<_NewGroupDialog> createState() => _NewGroupDialogState();
}

class _NewGroupDialogState extends State<_NewGroupDialog> {
  late final TextEditingController _name;
  final Set<String> _selected = {};

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.defaultName);
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = appColors(context);
    return AlertDialog(
      title: Text(tr('nearby.new_group')),
      content: SizedBox(
        width: 320,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _name,
              autofocus: true,
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(labelText: tr('nearby.group_name')),
            ),
            const SizedBox(height: 10),
            Text(
              tr('nearby.group_self_hint'),
              style: TextStyle(fontSize: 12, color: colors.muted, height: 1.4),
            ),
            const SizedBox(height: 12),
            Text(
              tr('nearby.group_members_optional'),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: colors.text,
              ),
            ),
            const SizedBox(height: 4),
            if (widget.devices.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(
                  tr('nearby.group_no_devices'),
                  style: TextStyle(fontSize: 12, color: colors.muted),
                ),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 220),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final d in widget.devices)
                        CheckboxListTile(
                          value: _selected.contains(d.id),
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          title: Text(
                            d.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            d.platformLabel,
                            style: TextStyle(fontSize: 11, color: colors.muted),
                          ),
                          onChanged: (checked) {
                            setState(() {
                              if (checked == true) {
                                _selected.add(d.id);
                              } else {
                                _selected.remove(d.id);
                              }
                            });
                          },
                        ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('ui.cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(
            context,
            _NewGroupResult(
              name: _name.text.trim(),
              memberIds: _selected.toList(),
            ),
          ),
          child: Text(tr('ui.create')),
        ),
      ],
    );
  }
}

class _GroupSectionHeader extends StatelessWidget {
  final VoidCallback onCreate;

  const _GroupSectionHeader({required this.onCreate});

  @override
  Widget build(BuildContext context) {
    final colors = appColors(context);
    return Row(
      children: [
        Expanded(child: _SectionLabel(tr('nearby.groups'))),
        TextButton.icon(
          onPressed: onCreate,
          icon: Icon(Icons.add, size: 17, color: colors.accent),
          label: Text(
            tr('nearby.new_group'),
            style: TextStyle(fontSize: 12.5, color: colors.accent),
          ),
          style: TextButton.styleFrom(
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            minimumSize: const Size(0, 32),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ),
      ],
    );
  }
}

class _GroupTile extends StatelessWidget {
  final NearbyGroup group;
  final VoidCallback onTap;

  const _GroupTile({required this.group, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final colors = appColors(context);
    final count = trf('nearby.group_member_count', ['${group.memberCount}']);
    final subtitle = group.lastMessage.isEmpty
        ? count
        : '$count · ${localizeNearbySummary(group.lastMessage)}';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: colors.panel,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: colors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: colors.accent.withValues(alpha: 0.14),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.group_outlined,
                    size: 20,
                    color: colors.accent,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        group.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: colors.text,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11.5, color: colors.muted),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(Icons.chevron_right, size: 18, color: colors.muted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DraftCard extends StatelessWidget {
  final NearbyController controller;

  const _DraftCard({required this.controller});

  @override
  Widget build(BuildContext context) {
    final colors = appColors(context);
    final draft = controller.draft!;
    final label = draft.files.isNotEmpty
        ? trf('nearby.draft_files', [
            trf('nearby.file_count', ['${draft.files.length}']),
          ])
        : tr('nearby.draft_text');
    final detail = draft.summary;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
      decoration: BoxDecoration(
        color: colors.accent.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colors.accent.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: [
          Icon(Icons.outbox_outlined, size: 18, color: colors.accent),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '$label · ${tr('nearby.draft_hint')}',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: colors.text,
                  ),
                ),
                if (draft.text.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    detail,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: colors.muted),
                  ),
                ],
              ],
            ),
          ),
          TextButton(
            onPressed: controller.clearDraft,
            child: Text(tr('nearby.draft_clear')),
          ),
        ],
      ),
    );
  }
}

class _EmptyNearby extends StatelessWidget {
  final bool enabled;
  final VoidCallback onEnable;
  final VoidCallback? onScan;
  final VoidCallback onManual;

  const _EmptyNearby({
    required this.enabled,
    required this.onEnable,
    this.onScan,
    required this.onManual,
  });

  @override
  Widget build(BuildContext context) {
    final colors = appColors(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 16),
      child: Column(
        children: [
          SizedBox(
            width: 30,
            height: 30,
            child: enabled
                ? const CircularProgressIndicator(strokeWidth: 2.4)
                : Icon(Icons.wifi_off, color: colors.muted),
          ),
          const SizedBox(height: 16),
          Text(
            enabled ? tr('nearby.searching') : tr('nearby.connection_off'),
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: colors.text,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            enabled ? tr('nearby.empty_hint') : tr('nearby.connection_off_hint'),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, color: colors.muted, height: 1.4),
          ),
          const SizedBox(height: 18),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            alignment: WrapAlignment.center,
            children: [
              if (!enabled)
                FilledButton.icon(
                  onPressed: onEnable,
                  icon: const Icon(Icons.wifi, size: 18),
                  label: Text(tr('nearby.connection_on')),
                ),
              if (onScan != null)
                FilledButton.icon(
                  onPressed: onScan,
                  icon: const Icon(Icons.qr_code_scanner, size: 18),
                  label: Text(tr('nearby.scan')),
                ),
              OutlinedButton.icon(
                onPressed: onManual,
                icon: const Icon(Icons.edit_location_alt_outlined, size: 18),
                label: Text(tr('nearby.enter_address')),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 列表非空但连接开关已关闭时的提示条，保留历史记录并给出开启入口。
class _ConnectionOffCard extends StatelessWidget {
  final VoidCallback onEnable;

  const _ConnectionOffCard({required this.onEnable});

  @override
  Widget build(BuildContext context) {
    final colors = appColors(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      decoration: BoxDecoration(
        color: colors.panel,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.border),
      ),
      child: Row(
        children: [
          Icon(Icons.wifi_off, size: 16, color: colors.muted),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              tr('nearby.connection_off'),
              style: TextStyle(fontSize: 12.5, color: colors.muted),
            ),
          ),
          TextButton(
            onPressed: onEnable,
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            child: Text(tr('nearby.connection_on')),
          ),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  final String text;

  const _SectionLabel(this.text);

  @override
  Widget build(BuildContext context) {
    final colors = appColors(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: colors.muted,
        ),
      ),
    );
  }
}

class _RecentSectionHeader extends StatelessWidget {
  final VoidCallback onClear;

  const _RecentSectionHeader({required this.onClear});

  @override
  Widget build(BuildContext context) {
    final colors = appColors(context);
    return Row(
      children: [
        Expanded(child: _SectionLabel(tr('nearby.recent'))),
        TextButton(
          onPressed: onClear,
          style: TextButton.styleFrom(
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            minimumSize: const Size(0, 32),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: Text(
            tr('nearby.clear_recent'),
            style: TextStyle(fontSize: 12.5, color: colors.muted),
          ),
        ),
      ],
    );
  }
}

class _DeviceTile extends StatelessWidget {
  final NearbyDevice device;
  final DateTime now;
  final VoidCallback onTap;
  final VoidCallback? onRemove;

  const _DeviceTile({
    required this.device,
    required this.now,
    required this.onTap,
    this.onRemove,
  });

  IconData get _platformIcon {
    switch (device.platform.toLowerCase()) {
      case 'android':
        return Icons.android;
      case 'ios':
        return Icons.phone_iphone;
      case 'windows':
        return Icons.desktop_windows_outlined;
      case 'macos':
        return Icons.laptop_mac;
      case 'linux':
        return Icons.computer;
      default:
        return Icons.devices_other;
    }
  }

  String _subtitle() {
    if (device.isConnecting) return tr('nearby.connecting');
    if (device.isConnected) {
      return device.lastMessage.isEmpty
          ? tr('nearby.connected')
          : localizeNearbySummary(device.lastMessage);
    }
    if (device.isFresh(now)) return tr('nearby.nearby');
    final rel = relativeSeenText(device.lastConnectedAt, now);
    return trf('nearby.last_connected', [rel]);
  }

  @override
  Widget build(BuildContext context) {
    final colors = appColors(context);
    final connected = device.isConnected;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: colors.panel,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: colors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onRemove,
          onSecondaryTap: onRemove,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: connected
                        ? colors.accent.withValues(alpha: 0.14)
                        : colors.background,
                    shape: BoxShape.circle,
                    border: Border.all(color: colors.border),
                  ),
                  child: Icon(
                    _platformIcon,
                    size: 20,
                    color: connected ? colors.accent : colors.muted,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        device.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: colors.text,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _subtitle(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: connected ? colors.accent : colors.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (device.isConnecting)
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else
                  Icon(
                    connected || device.hasHistory
                        ? Icons.chat_bubble_outline
                        : Icons.link,
                    size: 18,
                    color: connected ? colors.accent : colors.muted,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ScanResultDialog extends StatelessWidget {
  final String content;
  final NearbyTarget? target;
  final bool isSelf;

  const _ScanResultDialog({
    required this.content,
    required this.target,
    required this.isSelf,
  });

  @override
  Widget build(BuildContext context) {
    final colors = appColors(context);
    final t = target;
    final canChat = t != null && !isSelf;
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 300,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                tr('nearby.scan_result'),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: colors.text,
                ),
              ),
              const SizedBox(height: 14),
              if (t != null) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: colors.background,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: colors.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if ((t.name ?? '').isNotEmpty)
                        Text(
                          t.name!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: colors.text,
                          ),
                        ),
                      if ((t.platform ?? '').isNotEmpty) ...[
                        if ((t.name ?? '').isNotEmpty)
                          const SizedBox(height: 2),
                        Text(
                          nearbyPlatformLabel(t.platform!),
                          style: TextStyle(fontSize: 12, color: colors.muted),
                        ),
                      ],
                      const SizedBox(height: 4),
                      Text(
                        '${t.ip}:${t.port}',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: colors.text,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
              ],
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 120),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: colors.background,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: colors.border),
                  ),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      content,
                      style: TextStyle(fontSize: 12, color: colors.text),
                    ),
                  ),
                ),
              ),
              if (t == null) ...[
                const SizedBox(height: 8),
                Text(
                  tr('nearby.scan_not_nearby'),
                  style: TextStyle(fontSize: 12, color: colors.muted),
                ),
              ] else if (isSelf) ...[
                const SizedBox(height: 8),
                Text(
                  tr('nearby.scan_self'),
                  style: TextStyle(fontSize: 12, color: colors.muted),
                ),
              ],
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: Text(tr('nearby.close')),
                  ),
                  if (canChat) ...[
                    const SizedBox(width: 4),
                    FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: Text(tr('nearby.chat')),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AddressDialog extends StatefulWidget {
  const _AddressDialog();

  @override
  State<_AddressDialog> createState() => _AddressDialogState();
}

class _AddressDialogState extends State<_AddressDialog> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _controller.text.trim();
    if (value.isEmpty) return;
    Navigator.pop(context, value);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tr('nearby.enter_address')),
      content: SizedBox(
        width: 320,
        child: TextField(
          controller: _controller,
          autofocus: true,
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submit(),
          decoration: InputDecoration(
            labelText: tr('nearby.address_label'),
            hintText: tr('nearby.address_hint'),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('ui.cancel')),
        ),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _controller,
          builder: (context, value, _) => FilledButton(
            onPressed: value.text.trim().isEmpty ? null : _submit,
            child: Text(tr('device.connect')),
          ),
        ),
      ],
    );
  }
}
