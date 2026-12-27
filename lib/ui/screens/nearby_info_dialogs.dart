import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/i18n.dart';
import '../../nearby/nearby_controller.dart';
import '../../nearby/nearby_models.dart';
import '../theme.dart';
import '../widgets/feature_about_dialog.dart';

String _addressText(String ip, int port) {
  final host = ip.trim();
  if (host.isEmpty) return tr('device.address_unknown');
  return port > 0 ? '$host:$port' : host;
}

String _statusText(NearbyLink? link) {
  if (link == NearbyLink.connected) return tr('nearby.connected');
  if (link == NearbyLink.connecting) return tr('nearby.connecting');
  return tr('device.not_connected');
}

/// 近聊快传「关于」：连接说明与底部统一的「关于 deer」卡片。
Future<void> showNearbyAboutDialog(BuildContext context) {
  return showFeatureAboutDialog(
    context,
    icon: Icons.wifi_tethering,
    title: tr('nearby.about_title'),
    subtitle: tr('nearby.about_subtitle'),
    points: [
      FeatureAboutPoint(
        icon: Icons.wifi_find,
        text: tr('nearby.about_discovery'),
      ),
      FeatureAboutPoint(icon: Icons.add_link, text: tr('nearby.about_connect')),
      FeatureAboutPoint(
        icon: Icons.lock_outline,
        text: tr('nearby.about_direct'),
      ),
    ],
  );
}

/// 单聊「关于」：展示对方设备名称、平台、地址与连接状态。
Future<void> showNearbyPeerInfoDialog(
  BuildContext context,
  NearbyController controller,
  String peerId,
) {
  final device = controller.device(peerId);
  final typedName = device?.name.trim() ?? '';
  final name = typedName.isNotEmpty
      ? typedName
      : (device?.displayName ?? tr('device.unknown_device'));
  final platform = device?.platformLabel ?? nearbyPlatformLabel('');
  final address = device == null
      ? _addressText('', 0)
      : _addressText(device.ip, device.port);
  final status = _statusText(device?.link);

  return showDialog<void>(
    context: context,
    builder: (dialogContext) {
      final colors = appColors(dialogContext);
      return Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: 320,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  tr('nearby.peer_info'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: colors.text,
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: colors.background,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: colors.border),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _InfoRow(label: tr('ui.name'), value: name),
                      _InfoRow(label: tr('ui.platform'), value: platform),
                      _InfoRow(
                        label: tr('nearby.address_label'),
                        value: address,
                      ),
                      _InfoRow(label: tr('ui.status'), value: status),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => Navigator.pop(dialogContext),
                    child: Text(tr('nearby.close')),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// 群聊邀请二维码弹框：任何群成员都可以展示，扫码即可加入群聊。
Future<void> showNearbyGroupInviteDialog(
  BuildContext context,
  NearbyController controller,
  String groupId,
) {
  if (controller.group(groupId) == null) return Future.value();
  return showDialog<void>(
    context: context,
    builder: (_) =>
        _GroupInviteDialog(controller: controller, groupId: groupId),
  );
}

String nearbyGroupJoinErrorKey(NearbyGroupJoinError? error) {
  switch (error) {
    case NearbyGroupJoinError.invalid:
      return 'nearby.join_invalid_qr';
    case NearbyGroupJoinError.self:
      return 'nearby.join_self_qr';
    case NearbyGroupJoinError.unreachable:
      return 'nearby.join_unreachable';
    case NearbyGroupJoinError.timeout:
      return 'nearby.join_timeout';
    case NearbyGroupJoinError.notFound:
    case null:
      return 'nearby.join_not_found';
  }
}

/// 扫码识别到群二维码后的确认弹框；加入成功返回群 ID，取消返回 null。
Future<String?> showNearbyGroupJoinDialog(
  BuildContext context,
  NearbyController controller,
  String raw,
  NearbyTarget target,
) {
  return showDialog<String>(
    context: context,
    builder: (_) => _GroupJoinDialog(
      controller: controller,
      raw: raw,
      target: target,
    ),
  );
}

class _GroupInviteDialog extends StatelessWidget {
  final NearbyController controller;
  final String groupId;

  const _GroupInviteDialog({required this.controller, required this.groupId});

  @override
  Widget build(BuildContext context) {
    final colors = appColors(context);
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 280,
        child: ListenableBuilder(
          listenable: controller,
          builder: (context, _) {
            final group = controller.group(groupId);
            if (group == null) {
              return Padding(
                padding: const EdgeInsets.all(20),
                child: Text(
                  tr('nearby.join_not_found'),
                  style: TextStyle(fontSize: 13, color: colors.muted),
                ),
              );
            }
            final payload = controller.groupQrPayload(groupId);
            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    tr('nearby.invite_group_title'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: colors.text,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      color: colors.background,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: colors.border),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            group.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: colors.text,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          trf('nearby.group_member_count', [
                            '${group.memberCount}',
                          ]),
                          style: TextStyle(fontSize: 12, color: colors.muted),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (payload.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 28),
                      child: Text(
                        tr('nearby.no_wifi'),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13,
                          color: colors.muted,
                          height: 1.4,
                        ),
                      ),
                    )
                  else ...[
                    Center(
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: QrImageView(
                          data: payload,
                          version: QrVersions.auto,
                          size: 196,
                          backgroundColor: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      tr('nearby.group_qr_hint'),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        color: colors.muted,
                        height: 1.4,
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(tr('nearby.close')),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _GroupJoinDialog extends StatefulWidget {
  final NearbyController controller;
  final String raw;
  final NearbyTarget target;

  const _GroupJoinDialog({
    required this.controller,
    required this.raw,
    required this.target,
  });

  @override
  State<_GroupJoinDialog> createState() => _GroupJoinDialogState();
}

class _GroupJoinDialogState extends State<_GroupJoinDialog> {
  bool _joining = false;
  String _errorKey = '';

  Future<void> _join() async {
    if (_joining) return;
    setState(() {
      _joining = true;
      _errorKey = '';
    });
    final result = await widget.controller.joinGroupByQr(widget.raw);
    if (!mounted) return;
    final groupId = result.groupId;
    if (result.ok && groupId != null && groupId.isNotEmpty) {
      Navigator.pop(context, groupId);
      return;
    }
    setState(() {
      _joining = false;
      _errorKey = nearbyGroupJoinErrorKey(result.error);
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = appColors(context);
    final target = widget.target;
    final groupName = (target.groupName ?? '').trim().isNotEmpty
        ? target.groupName!.trim()
        : tr('nearby.group_default_name');
    final inviter = (target.name ?? '').trim();
    final address = '${target.ip}:${target.port}';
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
                tr('nearby.join_group'),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: colors.text,
                ),
              ),
              const SizedBox(height: 14),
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
                    Text(
                      groupName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: colors.text,
                      ),
                    ),
                    const SizedBox(height: 4),
                    if (inviter.isNotEmpty) ...[
                      Text(
                        trf('nearby.invited_by', [inviter]),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: colors.muted),
                      ),
                      const SizedBox(height: 2),
                    ],
                    Text(
                      address,
                      style: TextStyle(
                        fontSize: 12,
                        color: colors.muted,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              if (_errorKey.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  tr(_errorKey),
                  key: const ValueKey('nearby-join-error'),
                  style: TextStyle(
                    fontSize: 12,
                    color: colors.danger,
                    height: 1.4,
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _joining
                        ? null
                        : () => Navigator.pop(context),
                    child: Text(tr('ui.cancel')),
                  ),
                  const SizedBox(width: 4),
                  FilledButton(
                    onPressed: _joining ? null : _join,
                    child: Text(
                      tr(
                        _joining
                            ? 'nearby.joining_group'
                            : 'nearby.join_group',
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 群聊「关于」：展示群名、成员数与本机、各成员的平台、地址和连接状态。
Future<void> showNearbyGroupInfoDialog(
  BuildContext context,
  NearbyController controller,
  String groupId,
) {
  final group = controller.group(groupId);
  if (group == null) return Future.value();

  final selfName = controller.deviceName().trim();
  final rows = <_GroupMemberRowData>[
    _GroupMemberRowData(
      name: selfName.isEmpty ? tr('device.unknown_device') : selfName,
      platform: nearbyPlatformLabel(currentPlatformName()),
      address: _addressText(controller.lanIp, controller.port),
      status: '',
      isSelf: true,
      connected: true,
    ),
    for (final member in group.members) _memberRow(controller, member),
  ];

  return showDialog<void>(
    context: context,
    builder: (_) => _GroupInfoDialog(
      groupName: group.displayName,
      memberCount: group.memberCount,
      rows: rows,
    ),
  );
}

class _GroupInfoDialog extends StatefulWidget {
  final String groupName;
  final int memberCount;
  final List<_GroupMemberRowData> rows;

  const _GroupInfoDialog({
    required this.groupName,
    required this.memberCount,
    required this.rows,
  });

  @override
  State<_GroupInfoDialog> createState() => _GroupInfoDialogState();
}

class _GroupInfoDialogState extends State<_GroupInfoDialog> {
  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = appColors(context);
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 320,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.72,
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  tr('nearby.group_info'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: colors.text,
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: colors.background,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: colors.border),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          widget.groupName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: colors.text,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        trf('nearby.group_member_count', [
                          '${widget.memberCount}',
                        ]),
                        style: TextStyle(fontSize: 12, color: colors.muted),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: Scrollbar(
                    controller: _scrollController,
                    thumbVisibility: true,
                    radius: const Radius.circular(8),
                    // 关掉平台自动加的滚动条，避免桌面端同时出现两条。
                    child: ScrollConfiguration(
                      behavior: ScrollConfiguration.of(context)
                          .copyWith(scrollbars: false),
                      child: SingleChildScrollView(
                        controller: _scrollController,
                        padding: const EdgeInsets.only(right: 10),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (var i = 0; i < widget.rows.length; i++) ...[
                              if (i > 0)
                                Divider(height: 1, color: colors.border),
                              _GroupMemberRow(data: widget.rows[i]),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(tr('nearby.close')),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

_GroupMemberRowData _memberRow(
  NearbyController controller,
  NearbyGroupMember member,
) {
  final device = controller.device(member.id);
  final typedName = device?.name.trim() ?? '';
  final name = typedName.isNotEmpty ? typedName : member.displayName;
  final platform = nearbyPlatformLabel(
    device != null && device.platform.isNotEmpty
        ? device.platform
        : member.platform,
  );
  final ip = device != null && device.ip.isNotEmpty ? device.ip : member.ip;
  final port = device != null && device.port > 0 ? device.port : member.port;
  final link = device?.link ?? NearbyLink.disconnected;
  return _GroupMemberRowData(
    name: name,
    platform: platform,
    address: _addressText(ip, port),
    status: _statusText(link),
    isSelf: false,
    connected: link == NearbyLink.connected,
  );
}

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;

  const _InfoRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final colors = appColors(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 48,
            child: Text(
              label,
              style: TextStyle(fontSize: 12, color: colors.muted),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: colors.text,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _GroupMemberRowData {
  final String name;
  final String platform;
  final String address;
  final String status;
  final bool isSelf;
  final bool connected;

  const _GroupMemberRowData({
    required this.name,
    required this.platform,
    required this.address,
    required this.status,
    required this.isSelf,
    required this.connected,
  });
}

class _GroupMemberRow extends StatelessWidget {
  final _GroupMemberRowData data;

  const _GroupMemberRow({required this.data});

  @override
  Widget build(BuildContext context) {
    final colors = appColors(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: data.connected
                  ? colors.accent.withValues(alpha: 0.14)
                  : colors.panel,
              shape: BoxShape.circle,
              border: Border.all(color: colors.border),
            ),
            child: Icon(
              data.isSelf ? Icons.person_outline : Icons.devices,
              size: 16,
              color: data.connected ? colors.accent : colors.muted,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        data.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: colors.text,
                        ),
                      ),
                    ),
                    if (data.isSelf) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: colors.accent.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          tr('nearby.self_label'),
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            color: colors.accent,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  '${data.platform} · ${data.address}',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: colors.muted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          if (!data.isSelf) ...[
            const SizedBox(width: 8),
            Text(
              data.status,
              style: TextStyle(
                fontSize: 11,
                color: data.connected ? colors.accent : colors.muted,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
