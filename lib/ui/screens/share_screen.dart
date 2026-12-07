import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/i18n.dart';
import '../../services/qr_decode_service.dart';
import '../../state/chat_controller.dart';
import '../adaptive.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'qr_scanner_screen.dart';

class ShareScreen extends StatelessWidget {
  const ShareScreen({super.key});

  /// 文件共享只在本机电脑上提供，手机端只做接收方。
  static bool get _canHost => !AppPlatform.isMobile;

  @override
  Widget build(BuildContext context) {
    final c = context.watch<ChatController>();
    final colors = appColors(context);
    final running = c.shareRunning;
    final urls = c.shareUrls();

    return Scaffold(
      appBar: DeerAppBar(
        title: Text(L10n.instance.tr('share.file_sharing')),
        actions: [
          if (AppPlatform.isMobile)
            IconAction(
              icon: Icons.qr_code_scanner,
              tooltip: L10n.instance.tr('share.scan_sharing_qr_code'),
              onPressed: () => _scan(context, c),
            ),
          const SizedBox(width: 4),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: running
                    ? [
                        colors.accent.withValues(alpha: 0.18),
                        colors.accent.withValues(alpha: 0.05),
                      ]
                    : [colors.panel, colors.panel],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: running
                    ? colors.accent.withValues(alpha: 0.28)
                    : colors.border,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(
                        color: (running ? colors.accent : colors.faint)
                            .withValues(alpha: 0.15),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        running ? Icons.wifi : Icons.wifi_off,
                        color: running ? colors.accent : colors.faint,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            running ? L10n.instance.tr('share.sharing_2') : L10n.instance.tr('share.file_sharing_is_off_2'),
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            running
                                ? trf('device.port__arg_0__reachable_on_lan', [c.sharePortActual])
                                : _canHost
                                ? L10n.instance.tr('share.once_enabled_files_can_be_downloaded_or_uploaded_from_a_browser')
                                : L10n.instance.tr('share.file_sharing_desktop_only'),
                            style: TextStyle(
                              fontSize: 12,
                              color: colors.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    AdaptiveSwitch(
                      value: running,
                      // 手机端没有可共享的目录，直接禁用开启。
                      onChanged: _canHost
                          ? (value) async {
                              if (value) {
                                await c.startShare();
                              } else {
                                await c.stopShare();
                              }
                            }
                          : null,
                    ),
                  ],
                ),
                if (running && urls.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  Center(
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: QrImageView(
                        data: urls.first,
                        version: QrVersions.auto,
                        size: 190,
                        backgroundColor: Colors.white,
                        eyeStyle: const QrEyeStyle(
                          eyeShape: QrEyeShape.square,
                          color: Colors.black,
                        ),
                        dataModuleStyle: const QrDataModuleStyle(
                          dataModuleShape: QrDataModuleShape.square,
                          color: Colors.black,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  for (final url in urls)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () async {
                          await Clipboard.setData(ClipboardData(text: url));
                          if (context.mounted) showAppSnack(context, L10n.instance.tr('ui.link_copied'));
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 9,
                          ),
                          decoration: BoxDecoration(
                            color: colors.background.withValues(alpha: 0.55),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: colors.border),
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.link, size: 16, color: colors.accent),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  url,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: colors.text,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                              Icon(
                                Icons.copy,
                                size: 14,
                                color: colors.faint,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  const SizedBox(height: 6),
                  _CompactActions(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () async {
                            final uri = Uri.tryParse(urls.first);
                            if (uri == null) return;
                            await launchUrl(
                              uri,
                              mode: LaunchMode.externalApplication,
                            );
                          },
                          icon: const Icon(Icons.open_in_browser, size: 18),
                          label: Text(L10n.instance.tr('ui.open_web_page')),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: () async {
                            final url = c.shareUrl();
                            if (url.isEmpty) return;
                            if (c.activeConvId.isEmpty) {
                              showAppSnack(context, L10n.instance.tr('chat.open_a_chat_first_2'));
                              return;
                            }
                            c.sendTextTo(
                              c.activeConvId,
                              '${L10n.instance.tr('share.i_shared_a_folder_with_zchat')}$url',
                            );
                            showAppSnack(context, L10n.instance.tr('share.sharing_link_sent'));
                          },
                          icon: const Icon(Icons.send_outlined, size: 18),
                          label: Text(L10n.instance.tr('chat.send_to_chat')),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 18),
          SectionCard(
            title: L10n.instance.tr('share.shared_folder'),
            subtitle: L10n.instance.tr('ui.others_can_browse_and_download_files_here_in_a_browser'),
            child: _DirectoryRow(
              icon: Icons.folder_open_outlined,
              label: L10n.instance.tr('ui.directory'),
              value: c.settings.shareDir,
              placeholder: L10n.instance.tr('ui.not_selected_transfer_downloads_only'),
              onPick: () => _pickDir(
                context,
                c,
                initial: c.settings.shareDir,
                title: L10n.instance.tr('share.choose_shared_folder'),
                onPicked: (dir) => c.setShareDirs(dir, c.settings.uploadDir),
              ),
              onClear: c.settings.shareDir.isEmpty
                  ? null
                  : () => c.setShareDirs('', c.settings.uploadDir),
            ),
          ),
          const SizedBox(height: 12),
          SectionCard(
            title: L10n.instance.tr('share.upload_folder'),
            subtitle: L10n.instance.tr('share.once_enabled_browsers_can_upload_files_to_this_directory'),
            child: _DirectoryRow(
              icon: Icons.upload_file_outlined,
              label: L10n.instance.tr('ui.directory'),
              value: c.settings.uploadDir,
              placeholder: L10n.instance.tr('share.uploads_off'),
              onPick: () => _pickDir(
                context,
                c,
                initial: c.settings.uploadDir,
                title: L10n.instance.tr('share.choose_upload_folder'),
                onPicked: (dir) =>
                    c.setShareDirs(c.settings.shareDir, dir),
              ),
              onClear: c.settings.uploadDir.isEmpty
                  ? null
                  : () => c.setShareDirs(c.settings.shareDir, ''),
            ),
          ),
          const SizedBox(height: 12),
          SectionCard(
            title: L10n.instance.tr('settings.service_settings'),
            child: Column(
              children: [
                InfoRow(
                  label: L10n.instance.tr('share.share_port'),
                  value: '${c.settings.sharePort}',
                  trailing: TextButton(
                    onPressed: () async {
                      final value = await promptText(
                        context,
                        title: L10n.instance.tr('share.change_sharing_port'),
                        label: L10n.instance.tr('device.port_1024_65535'),
                        initial: '${c.settings.sharePort}',
                      );
                      if (value == null) return;
                      final port = int.tryParse(value);
                      if (port == null || port < 1024 || port > 65535) {
                        if (context.mounted) {
                          showAppSnack(context, L10n.instance.tr('device.enter_a_valid_port'));
                        }
                        return;
                      }
                      await c.setSharePort(port);
                    },
                    child: Text(L10n.instance.tr('ui.change_2')),
                  ),
                ),
                InfoRow(
                  label: L10n.instance.tr('device.local_address'),
                  value: c.localIps.isEmpty ? L10n.instance.tr('ui.unknown') : c.localIps.join(', '),
                ),
                InfoRow(
                  label: L10n.instance.tr('ui.status'),
                  value: running ? L10n.instance.tr('ui.running') : L10n.instance.tr('ui.stopped'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SectionCard(
            title: L10n.instance.tr('device.receive_files_from_other_devices'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  L10n.instance.tr('share.scan_the_qr_code_shown_on_another_device_to_download_files_from_their_sharing_page'),
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.45,
                    color: colors.muted,
                  ),
                ),
                const SizedBox(height: 14),
                _CompactActions(
                  children: [
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: () => _scan(context, c),
                        icon: const Icon(Icons.qr_code_scanner, size: 18),
                        label: Text(L10n.instance.tr('ui.scan')),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _scanFromImage(context, c),
                        icon: const Icon(Icons.image_outlined, size: 18),
                        label: Text(
                          L10n.instance.tr('share.scan_from_image'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 摄像头扫码：取到内容后与图片识别走同一套结果处理。
  Future<void> _scan(BuildContext context, ChatController c) async {
    final value = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(builder: (_) => const QrScannerScreen()),
    );
    if (!context.mounted) return;
    await _handleScanned(context, c, value);
  }

  /// 从本地图片识别二维码：不依赖相机，桌面端同样可用。
  Future<void> _scanFromImage(BuildContext context, ChatController c) async {
    String? path;
    try {
      final picked = await FilePicker.pickFiles(type: FileType.image);
      path = picked.isEmpty ? null : picked.first.path;
    } catch (e) {
      if (context.mounted) {
        showAppSnack(context, trf('ui.could_not_read_the_file__arg_0', ['$e']));
      }
      return;
    }
    if (path == null || !context.mounted) return;
    final value = await QrDecodeService.decodeFile(path);
    if (!context.mounted) return;
    if (value == null || value.trim().isEmpty) {
      showAppSnack(context, L10n.instance.tr('share.no_qr_found'));
      return;
    }
    await _handleScanned(context, c, value);
  }

  /// 统一处理扫码/识别到的内容：链接进结果页，其余按 IP 手动连接。
  Future<void> _handleScanned(
    BuildContext context,
    ChatController c,
    String? value,
  ) async {
    if (value == null || value.trim().isEmpty || !context.mounted) return;
    if (value.startsWith('http://') || value.startsWith('https://')) {
      if (Uri.tryParse(value) == null) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => _ScanResultScreen(url: value),
        ),
      );
      return;
    }
    final manual = await promptText(
      context,
      title: L10n.instance.tr('ui.scan_result'),
      label: L10n.instance.tr('device.ip_or_ip_port'),
      initial: value,
      confirm: L10n.instance.tr('device.connect'),
    );
    if (manual == null || manual.isEmpty || !context.mounted) return;
    try {
      final peer = await c.manualConnect(manual);
      c.ensureDirect(peer);
      if (context.mounted) showAppSnack(context, trf('device.connected_to__arg_0', [peer.displayName]));
    } catch (e) {
      if (context.mounted) showAppSnack(context, trf('device.connection_failed__arg_0', ['$e']));
    }
  }

  Future<void> _pickDir(
    BuildContext context,
    ChatController c, {
    required String initial,
    required String title,
    required Future<void> Function(String) onPicked,
  }) async {
    try {
      // ignore: deprecated_member_use
      final dir = await FilePicker.getDirectoryPath(
        dialogTitle: title,
        initialDirectory: initial.isEmpty ? null : initial,
      );
      if (dir == null || dir.isEmpty) return;
      await onPicked(dir);
    } catch (e) {
      if (context.mounted) showAppSnack(context, trf('ui.could_not_choose_directory__arg_0', ['$e']));
    }
  }
}

class _DirectoryRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final String placeholder;
  final VoidCallback onPick;
  final VoidCallback? onClear;

  const _DirectoryRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.placeholder,
    required this.onPick,
    this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    final name = value.isEmpty ? '' : p.basename(value);
    return Row(
      children: [
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: c.background,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: c.border),
          ),
          child: Icon(icon, size: 19, color: c.muted),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: TextStyle(fontSize: 11, color: c.faint)),
              const SizedBox(height: 2),
              Text(
                value.isEmpty ? placeholder : (name.isEmpty ? value : name),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  color: value.isEmpty ? c.faint : c.text,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
        TextButton(onPressed: onPick, child: Text(L10n.instance.tr('ui.select'))),
        if (onClear != null)
          IconButton(
            tooltip: L10n.instance.tr('ui.clear_2'),
            onPressed: onClear,
            icon: const Icon(Icons.close, size: 18),
          ),
      ],
    );
  }
}

/// 文件共享扫码结果页：展示识别到的链接，由用户决定分享或打开。
class _ScanResultScreen extends StatelessWidget {
  final String url;

  const _ScanResultScreen({required this.url});

  Future<void> _share() async {
    await SharePlus.instance.share(ShareParams(text: url));
  }

  Future<void> _open(BuildContext context) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (e) {
      if (!context.mounted) return;
      showAppSnack(context, L10n.instance.trf('ui.could_not_write__arg_0', ['$e']));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    return Scaffold(
      appBar: DeerAppBar(title: Text(L10n.instance.tr('ui.scan_result'))),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 28, 20, 12),
                children: [
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 520),
                      child: Column(
                        children: [
                          Container(
                            width: 52,
                            height: 52,
                            decoration: BoxDecoration(
                              color: c.accent.withValues(alpha: 0.12),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.qr_code_2,
                              size: 26,
                              color: c.accent,
                            ),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            L10n.instance.tr('share.link_from_qr_code'),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: c.muted,
                            ),
                          ),
                          const SizedBox(height: 16),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 14,
                            ),
                            decoration: BoxDecoration(
                              color: c.panel,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: c.border),
                            ),
                            child: SelectableText(
                              url,
                              style: TextStyle(
                                fontSize: 14,
                                height: 1.5,
                                color: c.text,
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            L10n.instance.tr('share.long_press_to_copy'),
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 11.5, color: c.faint),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
              child: _CompactActions(
                center: true,
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _share,
                      icon: const Icon(Icons.share_outlined, size: 18),
                      label: Text(L10n.instance.tr('ui.share')),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () => _open(context),
                      icon: const Icon(Icons.open_in_new, size: 18),
                      label: Text(L10n.instance.tr('ui.open')),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 操作按钮组：限制最大宽度，避免在宽屏上拉满整行。
class _CompactActions extends StatelessWidget {
  final List<Widget> children;
  final bool center;

  const _CompactActions({required this.children, this.center = false});

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: center ? Alignment.center : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340),
        child: Row(children: children),
      ),
    );
  }
}
