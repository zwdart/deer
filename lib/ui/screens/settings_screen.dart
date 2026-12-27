import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/fonts.dart';
import '../../core/helpers.dart';
import '../../core/i18n.dart';
import '../../core/image_cache.dart';
import '../../core/models.dart';
import '../../core/settings.dart';
import '../../services/url_opener.dart';
import '../../state/chat_controller.dart';
import '../../state/rss_controller.dart';
import '../../state/update_view_model.dart';
import '../adaptive.dart';
import '../dialogs/about_dialog.dart';
import '../dialogs/about_links_dialog.dart';
import '../dialogs/dialogs.dart';
import '../dialogs/font_dialog.dart';
import '../dialogs/rss_dialogs.dart' show showPubrssCredentialsDialog;
import '../dialogs/update_dialog.dart';
import '../dialogs/update_source_dialog.dart';
import '../theme.dart';
import '../widgets/avatar.dart';
import '../widgets/common.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final ScrollController _scroll = ScrollController();
  final List<_SettingsTab> _tabs = const [
    _SettingsTab('ui.profile', Icons.person_outline, Icons.person),
    _SettingsTab('ui.appearance', Icons.palette_outlined, Icons.palette),
    _SettingsTab('system.about', Icons.info_outline, Icons.info),
    _SettingsTab(
      'chat.messages_2',
      Icons.chat_bubble_outline,
      Icons.chat_bubble,
    ),
    _SettingsTab(
      'ui.desktop',
      Icons.desktop_windows_outlined,
      Icons.desktop_windows,
    ),
    _SettingsTab('network.network', Icons.lan_outlined, Icons.lan),
    _SettingsTab('ui.data', Icons.storage_outlined, Icons.storage),
    _SettingsTab('rss.news', Icons.newspaper_outlined, Icons.newspaper),
  ];
  late final List<GlobalKey> _sectionKeys = List.generate(
    _tabs.length,
    (_) => GlobalKey(),
  );
  int _active = 0;
  bool _jumping = false;
  int _jumpSeq = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<ChatController>().refreshDbStats();
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = appColors(context);
    final view = _buildScrollView(context);
    return Scaffold(
      appBar: DeerAppBar(title: Text(L10n.instance.tr('settings.settings'))),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final showSidebar =
              AppPlatform.isDesktop && constraints.maxWidth >= 720;
          if (!showSidebar) return view;
          return Row(
            children: [
              _buildSidebar(colors),
              Container(width: 1, color: colors.border),
              Expanded(child: view),
            ],
          );
        },
      ),
    );
  }

  Widget _buildScrollView(BuildContext context) {
    final c = context.watch<ChatController>();
    final colors = appColors(context);
    final stats = c.dbStats;

    final view = SingleChildScrollView(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ProfileCard(key: _sectionKeys[0], controller: c),
          const SizedBox(height: 14),
          SectionCard(
            key: _sectionKeys[1],
            title: L10n.instance.tr('ui.appearance'),
            child: Column(
              children: [
                _ChoiceRow(
                  label: L10n.instance.tr('settings.theme'),
                  child: AdaptiveSegmentedControl(
                    segments: [
                      AdaptiveSegment(
                        'system',
                        L10n.instance.tr('settings.use_system_setting'),
                      ),
                      AdaptiveSegment('light', L10n.instance.tr('ui.light')),
                      AdaptiveSegment('dark', L10n.instance.tr('ui.dark')),
                    ],
                    selected: c.settings.appearance,
                    onChanged: c.setAppearance,
                  ),
                ),
                const SizedBox(height: 10),
                _ChoiceRow(
                  label: L10n.instance.tr('settings.language'),
                  child: AdaptiveSegmentedControl(
                    segments: [
                      AdaptiveSegment('system', L10n.instance.tr('ui.system')),
                      AdaptiveSegment('zh', L10n.instance.tr('ui.chinese')),
                      AdaptiveSegment('en', 'English'),
                    ],
                    selected: c.settings.language,
                    onChanged: c.setLanguage,
                  ),
                ),
                const SizedBox(height: 10),
                _ChoiceRow(
                  label: L10n.instance.tr('settings.font'),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => showFontDialog(context),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 6,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _fontChoiceLabel(c),
                            style: TextStyle(
                              fontSize: 13,
                              color: colors.muted,
                            ),
                          ),
                          Icon(
                            Icons.chevron_right,
                            size: 18,
                            color: colors.muted,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const Divider(height: 24),
                _SwitchRow(
                  label: L10n.instance.tr('ui.haptic_feedback'),
                  subtitle: L10n.instance.tr(
                    'ui.use_light_vibration_for_actions',
                  ),
                  value: c.settings.haptics,
                  onChanged: c.setHaptics,
                ),
                _ChoiceRow(
                  label: L10n.instance.tr('ui.keep_the_screen_awake'),
                  subtitle: L10n.instance.tr('settings.keep_awake_hint'),
                  child: AdaptiveSegmentedControl(
                    segments: [
                      AdaptiveSegment(
                        KeepAwakeMode.off.name,
                        L10n.instance.tr('settings.keep_awake_off'),
                      ),
                      AdaptiveSegment(
                        KeepAwakeMode.smart.name,
                        L10n.instance.tr('settings.keep_awake_smart'),
                      ),
                      AdaptiveSegment(
                        KeepAwakeMode.always.name,
                        L10n.instance.tr('settings.keep_awake_always'),
                      ),
                    ],
                    selected: c.settings.keepAwakeMode.name,
                    onChanged: (v) => c.setKeepAwakeMode(
                      KeepAwakeMode.values.byName(v),
                    ),
                  ),
                ),
                if (c.settings.keepAwakeMode == KeepAwakeMode.smart)
                  _ChoiceRow(
                    label: L10n.instance.tr('settings.keep_awake_idle_for'),
                    child: AdaptiveSegmentedControl(
                      segments: [
                        for (final m in keepAwakeMinuteOptions)
                          AdaptiveSegment('$m', trf('ui.arg_0__min', [m])),
                      ],
                      selected: '${c.settings.keepAwakeMinutes}',
                      onChanged: (v) => c.setKeepAwakeMinutes(int.parse(v)),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          SectionCard(
            key: _sectionKeys[2],
            title: L10n.instance.tr('system.about'),
            trailing: IconButton(
              onPressed: () => showAboutDeerDialog(context, version: c.version),
              icon: Icon(Icons.info_outline, size: 18, color: colors.muted),
              tooltip: L10n.instance.tr('system.about_deer'),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 28, height: 28),
              visualDensity: VisualDensity.compact,
            ),
            child: Column(
              children: [
                InfoRow(label: L10n.instance.tr('ui.apply'), value: 'deer'),
                InfoRow(
                  label: L10n.instance.tr('ui.version'),
                  value: c.version,
                ),
                InfoRow(
                  label: L10n.instance.tr('ui.identity_id'),
                  value: c.profile.id,
                ),
                InfoRow(
                  label: L10n.instance.tr('ui.protocol_version'),
                  value: 'zchat v1',
                ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _AboutIconButton(
                      icon: Icons.system_update_alt,
                      tooltip: L10n.instance.tr('update.check_for_updates'),
                      onTap: () {
                        final update = context.read<UpdateViewModel>();
                        update.reset();
                        update.check(localVersion: c.version);
                        showUpdateDialog(context, update);
                      },
                    ),
                    const SizedBox(width: 18),
                    _AboutIconButton(
                      icon: Icons.dns_outlined,
                      tooltip: L10n.instance.tr('update.source_settings'),
                      onTap: () => showUpdateSourceDialog(context),
                    ),
                    const SizedBox(width: 18),
                    _AboutIconButton(
                      icon: Icons.public,
                      tooltip: L10n.instance.tr('ui.project_page'),
                      onTap: () => openUrl('https://github.com/zwdart/deer'),
                    ),
                    const SizedBox(width: 18),
                    _AboutIconButton(
                      icon: Icons.link_rounded,
                      tooltip: L10n.instance.tr('about.links_edit'),
                      onTap: () => showAboutLinksDialog(context),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  L10n.instance.tr(
                    'chat.messages_and_files_travel_only_between_devices_on_your_lan_never_through_a_server',
                  ),
                  style: TextStyle(
                    fontSize: 12,
                    color: colors.muted,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          SectionCard(
            key: _sectionKeys[3],
            title: L10n.instance.tr('chat.messages_2'),
            child: Column(
              children: [
                _SwitchRow(
                  label: L10n.instance.tr('settings.notifications'),
                  subtitle: L10n.instance.tr(
                    'chat.show_system_notifications_for_new_messages',
                  ),
                  value: c.settings.notifications,
                  onChanged: c.setNotifications,
                ),
                _SwitchRow(
                  label: L10n.instance.tr('settings.notification_preview'),
                  subtitle: L10n.instance.tr(
                    'chat.show_message_content_in_notifications',
                  ),
                  value: c.settings.notifyPreview,
                  onChanged: c.setNotifyPreview,
                ),
                _SwitchRow(
                  label: L10n.instance.tr('image.auto_download_images'),
                  subtitle: L10n.instance.tr(
                    'image.automatically_fetch_images_when_opening_a_chat',
                  ),
                  value: c.settings.autoDownloadImages,
                  onChanged: c.setAutoDownloadImages,
                ),
                const Divider(height: 20),
                InfoRow(
                  label: L10n.instance.tr('share.downloads'),
                  value: c.settings.downloadDir,
                  trailing: TextButton(
                    onPressed: () => _pickDownloadDir(context, c),
                    child: Text(L10n.instance.tr('ui.change')),
                  ),
                ),
              ],
            ),
          ),
          if (AppPlatform.isDesktop) ...[
            const SizedBox(height: 14),
            SectionCard(
              key: _sectionKeys[4],
              title: L10n.instance.tr('ui.desktop'),
              child: Column(
                children: [
                  _SwitchRow(
                    label: L10n.instance.tr(
                      'settings.keep_running_in_the_tray_when_the_window_closes',
                    ),
                    subtitle: L10n.instance.tr(
                      'chat.keep_receiving_messages_in_the_background_after_closing',
                    ),
                    value: c.settings.closeToTray,
                    onChanged: c.setCloseToTray,
                  ),
                  _SwitchRow(
                    label: L10n.instance.tr(
                      'share.share_automatically_on_startup',
                    ),
                    subtitle: L10n.instance.tr(
                      'share.automatically_start_file_sharing_when_the_app_opens',
                    ),
                    value: c.settings.shareOnStart,
                    onChanged: c.setShareOnStart,
                  ),
                  InfoRow(
                    label: L10n.instance.tr('share.shared_folder'),
                    value: c.settings.shareDir.isEmpty
                        ? L10n.instance.tr('settings.not_set')
                        : c.settings.shareDir,
                    trailing: TextButton(
                      onPressed: () => _pickShareDir(context, c),
                      child: Text(L10n.instance.tr('ui.change')),
                    ),
                  ),
                  InfoRow(
                    label: L10n.instance.tr('share.upload_folder'),
                    value: c.settings.uploadDir.isEmpty
                        ? L10n.instance.tr('settings.not_set')
                        : c.settings.uploadDir,
                    trailing: TextButton(
                      onPressed: () => _pickUploadDir(context, c),
                      child: Text(L10n.instance.tr('ui.change')),
                    ),
                  ),
                  InfoRow(
                    label: L10n.instance.tr('ui.data_folder'),
                    value: c.dataDir,
                    trailing: TextButton(
                      onPressed: () => _openDataDir(context, c),
                      child: Text(L10n.instance.tr('ui.open')),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 14),
          SectionCard(
            key: _sectionKeys[5],
            title: L10n.instance.tr('network.network'),
            child: Column(
              children: [
                _SwitchRow(
                  label: L10n.instance.tr('device.auto_discovery'),
                  subtitle: L10n.instance.tr(
                    'device.find_lan_devices_via_udp_broadcast',
                  ),
                  value: c.settings.discovery,
                  onChanged: c.setDiscovery,
                ),
                InfoRow(
                  label: L10n.instance.tr('device.local_address'),
                  value: c.localIps.isEmpty
                      ? L10n.instance.tr('ui.unknown')
                      : c.localIps.join(', '),
                ),
                InfoRow(
                  label: L10n.instance.tr('chat.chat_port'),
                  value: '${c.settings.port}',
                  trailing: TextButton(
                    onPressed: () => _editPort(
                      context,
                      c,
                      title: L10n.instance.tr('chat.change_chat_port'),
                      initial: c.settings.port,
                      onSaved: (port) async {
                        c.settings.port = port;
                        await c.restartNetwork();
                      },
                    ),
                    child: Text(L10n.instance.tr('ui.change_2')),
                  ),
                ),
                InfoRow(
                  label: L10n.instance.tr('device.transfer_port'),
                  value: '${c.settings.transferPort}',
                  trailing: TextButton(
                    onPressed: () => _editPort(
                      context,
                      c,
                      title: L10n.instance.tr('device.change_transfer_port'),
                      initial: c.settings.transferPort,
                      onSaved: (port) async {
                        c.settings.transferPort = port;
                        await c.restartNetwork();
                      },
                    ),
                    child: Text(L10n.instance.tr('ui.change_2')),
                  ),
                ),
                InfoRow(
                  label: L10n.instance.tr('share.share_port'),
                  value: '${c.settings.sharePort}',
                  trailing: TextButton(
                    onPressed: () => _editPort(
                      context,
                      c,
                      title: L10n.instance.tr('share.change_sharing_port'),
                      initial: c.settings.sharePort,
                      onSaved: c.setSharePort,
                    ),
                    child: Text(L10n.instance.tr('ui.change_2')),
                  ),
                ),
                InfoRow(
                  label: L10n.instance.tr('ui.file_transfer_service'),
                  value: (c.transfer?.running ?? false)
                      ? L10n.instance.tr('ui.running')
                      : L10n.instance.tr('ui.not_running'),
                ),
                InfoRow(
                  label: L10n.instance.tr('share.file_sharing_service'),
                  value: c.shareRunning
                      ? L10n.instance.tr('ui.running')
                      : L10n.instance.tr('ui.stopped'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          SectionCard(
            key: _sectionKeys[6],
            title: L10n.instance.tr('ui.data'),
            child: Column(
              children: [
                InfoRow(
                  label: L10n.instance.tr('chat.chats'),
                  value: '${stats?.conversations ?? 0}',
                ),
                InfoRow(
                  label: L10n.instance.tr('chat.messages_2'),
                  value: '${stats?.messages ?? 0}',
                ),
                InfoRow(
                  label: L10n.instance.tr('ui.database_size'),
                  value: humanSize(stats?.bytes ?? 0),
                ),
                if (stats != null)
                  InfoRow(
                    label: L10n.instance.tr('ui.database_location'),
                    value: stats.path,
                  ),
                const Divider(height: 20),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    Icons.auto_fix_high_outlined,
                    color: colors.muted,
                  ),
                  title: Text(L10n.instance.tr('ui.compact_database')),
                  subtitle: Text(
                    L10n.instance.tr(
                      'chat.reclaim_space_and_optimize_chat_history',
                    ),
                  ),
                  onTap: c.vacuumDatabase,
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    Icons.cleaning_services_outlined,
                    color: colors.danger,
                  ),
                  title: Text(
                    L10n.instance.tr('chat.clear_all_chat_history_2'),
                    style: TextStyle(color: colors.danger),
                  ),
                  subtitle: Text(
                    L10n.instance.tr('settings.keep_contacts_and_settings'),
                  ),
                  onTap: () async {
                    if (await confirmAction(
                      context,
                      title: L10n.instance.tr('chat.clear_all_chat_history_3'),
                      message: L10n.instance.tr(
                        'chat.all_messages_on_this_device_will_be_deleted_and_cannot_be_recovered',
                      ),
                      confirm: L10n.instance.tr('ui.clear_3'),
                      destructive: true,
                    )) {
                      c.clearAllHistory();
                    }
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          _NewsSection(key: _sectionKeys[7]),
        ],
      ),
    );

    if (!AppPlatform.isDesktop) return view;
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (!_jumping) _syncActive();
        return false;
      },
      child: view,
    );
  }

  Widget _buildSidebar(AppColors colors) {
    return Container(
      width: 210,
      color: colors.sidebar,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(10, 16, 10, 16),
        children: [
          for (var i = 0; i < _tabs.length; i++)
            _SettingsTabButton(
              tab: _tabs[i],
              selected: i == _active,
              onTap: () => _jumpTo(i),
            ),
        ],
      ),
    );
  }

  Future<void> _jumpTo(int index) async {
    final ctx = _sectionKeys[index].currentContext;
    if (ctx == null) return;
    setState(() => _active = index);
    final seq = ++_jumpSeq;
    _jumping = true;
    await Scrollable.ensureVisible(
      ctx,
      alignment: 0,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
    if (!mounted || seq != _jumpSeq) return;
    _jumping = false;
    _syncActive();
  }

  void _syncActive() {
    if (!_scroll.hasClients) return;
    final offset = _scroll.offset;
    final max = _scroll.position.maxScrollExtent;
    var active = 0;
    if (max > 0 && offset >= max - 2) {
      active = _sectionKeys.length - 1;
    } else {
      for (var i = 0; i < _sectionKeys.length; i++) {
        final target = _sectionOffset(i);
        if (target != null && offset + 12 >= target) active = i;
      }
    }
    if (active != _active && mounted) setState(() => _active = active);
  }

  double? _sectionOffset(int index) {
    final ctx = _sectionKeys[index].currentContext;
    final render = ctx?.findRenderObject();
    if (render == null) return null;
    final viewport = RenderAbstractViewport.maybeOf(render);
    return viewport?.getOffsetToReveal(render, 0).offset;
  }

  Future<void> _pickShareDir(BuildContext context, ChatController c) async {
    try {
      // ignore: deprecated_member_use
      final dir = await FilePicker.getDirectoryPath(
        dialogTitle: L10n.instance.tr('share.choose_shared_folder'),
        initialDirectory: c.settings.shareDir.isEmpty
            ? null
            : c.settings.shareDir,
      );
      if (dir == null || dir.isEmpty) return;
      await c.setShareDirs(dir, c.settings.uploadDir);
    } catch (e) {
      if (context.mounted) {
        showAppSnack(
          context,
          trf('ui.could_not_choose_directory__arg_0', ['$e']),
        );
      }
    }
  }

  Future<void> _pickUploadDir(BuildContext context, ChatController c) async {
    try {
      // ignore: deprecated_member_use
      final dir = await FilePicker.getDirectoryPath(
        dialogTitle: L10n.instance.tr('share.choose_upload_folder'),
        initialDirectory: c.settings.uploadDir.isEmpty
            ? null
            : c.settings.uploadDir,
      );
      if (dir == null || dir.isEmpty) return;
      await c.setShareDirs(c.settings.shareDir, dir);
    } catch (e) {
      if (context.mounted) {
        showAppSnack(
          context,
          trf('ui.could_not_choose_directory__arg_0', ['$e']),
        );
      }
    }
  }

  Future<void> _openDataDir(BuildContext context, ChatController c) async {
    try {
      final ok = await launchUrl(
        Uri.file(c.dataDir),
        mode: LaunchMode.externalApplication,
      );
      if (!ok && context.mounted) {
        showAppSnack(context, c.dataDir);
      }
    } catch (e) {
      if (context.mounted) {
        showAppSnack(
          context,
          trf('ui.could_not_open_directory__arg_0', ['$e']),
        );
      }
    }
  }

  Future<void> _pickDownloadDir(BuildContext context, ChatController c) async {
    try {
      // ignore: deprecated_member_use
      final dir = await FilePicker.getDirectoryPath(
        dialogTitle: L10n.instance.tr('share.choose_download_folder'),
        initialDirectory: c.settings.downloadDir.isEmpty
            ? null
            : c.settings.downloadDir,
      );
      if (dir == null || dir.isEmpty) return;
      await c.setDownloadDir(dir);
    } catch (e) {
      if (context.mounted) {
        showAppSnack(
          context,
          trf('ui.could_not_choose_directory__arg_0', ['$e']),
        );
      }
    }
  }

  Future<void> _editPort(
    BuildContext context,
    ChatController c, {
    required String title,
    required int initial,
    required Future<void> Function(int) onSaved,
  }) async {
    final value = await promptText(
      context,
      title: title,
      label: L10n.instance.tr('device.port_1024_65535'),
      initial: '$initial',
    );
    if (value == null) return;
    final port = int.tryParse(value);
    if (port == null || port < 1024 || port > 65535) {
      if (context.mounted) {
        showAppSnack(context, L10n.instance.tr('device.enter_a_valid_port'));
      }
      return;
    }
    await onSaved(port);
  }
}

class _SettingsTab {
  final String labelKey;
  final IconData icon;
  final IconData selectedIcon;

  const _SettingsTab(this.labelKey, this.icon, this.selectedIcon);
}

class _SettingsTabButton extends StatelessWidget {
  final _SettingsTab tab;
  final bool selected;
  final VoidCallback onTap;

  const _SettingsTabButton({
    required this.tab,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: selected ? c.accent.withValues(alpha: 0.12) : null,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              Icon(
                selected ? tab.selectedIcon : tab.icon,
                size: 18,
                color: selected ? c.accent : c.muted,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  L10n.instance.tr(tab.labelKey),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected ? c.accent : c.text,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ProfileCard extends StatelessWidget {
  final ChatController controller;

  const ProfileCard({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    final profile = controller.profile;
    final status = profile.status;
    return Material(
      color: c.panel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: c.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 8, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: () => _editAvatar(context),
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        PeerAvatar(
                          name: profile.name,
                          avatar: profile.avatar,
                          // 状态统一由下面的胶囊展示，头像角标只留换头像入口。
                          showStatus: false,
                          size: 56,
                        ),
                        Positioned(
                          right: -2,
                          bottom: -2,
                          child: Container(
                            width: 21,
                            height: 21,
                            decoration: BoxDecoration(
                              color: c.accent,
                              shape: BoxShape.circle,
                              border: Border.all(color: c.background, width: 2),
                            ),
                            child: Icon(
                              Icons.photo_camera,
                              size: 11,
                              color: c.onAccent,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _editProfile(context),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            profile.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: c.text,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            profile.signature.isEmpty
                                ? L10n.instance.tr(
                                    'ui.tap_to_edit_your_profile',
                                  )
                                : profile.signature,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: c.muted),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: L10n.instance.tr('ui.edit_profile'),
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _editProfile(context),
                  icon: Icon(Icons.edit_outlined, size: 18, color: c.muted),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Text(
                  L10n.instance.tr('ui.status'),
                  style: TextStyle(fontSize: 12, color: c.muted),
                ),
                const SizedBox(width: 8),
                // 用 MenuAnchor 自绘菜单：PopupMenuButton 自带的内边距和
                // InkWell 悬停高亮会在胶囊外圈留一圈灰框，很不干净。
                MenuAnchor(
                  consumeOutsideTap: true,
                  alignmentOffset: const Offset(0, 34),
                  style: MenuStyle(
                    backgroundColor: WidgetStatePropertyAll(c.background),
                    surfaceTintColor: const WidgetStatePropertyAll(
                      Colors.transparent,
                    ),
                    elevation: const WidgetStatePropertyAll(0),
                    side: WidgetStatePropertyAll(BorderSide(color: c.border)),
                    padding: const WidgetStatePropertyAll(
                      EdgeInsets.symmetric(vertical: 4, horizontal: 4),
                    ),
                    shape: WidgetStatePropertyAll(
                      RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: BorderSide(color: c.border),
                      ),
                    ),
                  ),
                  menuChildren: [
                    for (final p in presenceOptions)
                      MenuItemButton(
                        onPressed: () => controller.setStatus(p),
                        leadingIcon: StatusDot(status: p, size: 8),
                        trailingIcon: p == status
                            ? Icon(Icons.check, size: 15, color: c.accent)
                            : null,
                        style: ButtonStyle(
                          minimumSize: const WidgetStatePropertyAll(
                            Size(132, 34),
                          ),
                          padding: const WidgetStatePropertyAll(
                            EdgeInsets.symmetric(horizontal: 12),
                          ),
                          textStyle: const WidgetStatePropertyAll(
                            TextStyle(fontSize: 13),
                          ),
                          // 默认 overlay 是灰色，会盖掉下面的强调色底色。
                          overlayColor: const WidgetStatePropertyAll(
                            Colors.transparent,
                          ),
                          backgroundColor: WidgetStateProperty.resolveWith(
                            (states) =>
                                states.contains(WidgetState.hovered) ||
                                    states.contains(WidgetState.focused)
                                ? c.accent.withValues(alpha: 0.08)
                                : Colors.transparent,
                          ),
                          shape: WidgetStatePropertyAll(
                            RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(9),
                            ),
                          ),
                        ),
                        child: Text(L10n.instance.tr(presenceLabelKey(p))),
                      ),
                  ],
                  builder: (context, menu, _) => MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => menu.isOpen ? menu.close() : menu.open(),
                      // 胶囊和文字等宽，不再像下拉框那样占满整行。
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(10, 5, 5, 5),
                        decoration: BoxDecoration(
                          color: c.background,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: c.border),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            StatusDot(status: status, size: 8),
                            const SizedBox(width: 7),
                            Text(
                              L10n.instance.tr(presenceLabelKey(status)),
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                color: c.text,
                              ),
                            ),
                            Icon(
                              Icons.arrow_drop_down,
                              size: 18,
                              color: c.faint,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// 名称和签名合并到一个弹框里编辑，改完一次保存。
  Future<void> _editProfile(BuildContext context) async {
    final result = await showDialog<({String name, String signature})>(
      context: context,
      builder: (_) => _EditProfileDialog(
        name: controller.profile.name,
        signature: controller.profile.signature,
      ),
    );
    if (result == null) return;
    await controller.updateProfile(
      name: result.name,
      signature: result.signature,
    );
  }

  Future<void> _editAvatar(BuildContext context) async {
    final action = await showAdaptiveActionSheet<String>(
      context,
      title: L10n.instance.tr('ui.change_avatar'),
      actions: [
        AdaptiveSheetAction(
          value: 'gallery',
          icon: Icons.photo_library_outlined,
          label: AppPlatform.isDesktop
              ? L10n.instance.tr('image.choose_image')
              : L10n.instance.tr('image.choose_from_library'),
        ),
        if (AppPlatform.isMobile)
          AdaptiveSheetAction(
            value: 'camera',
            icon: Icons.photo_camera_outlined,
            label: L10n.instance.tr('image.take_photo'),
          ),
        if (controller.profile.avatar.isNotEmpty)
          AdaptiveSheetAction(
            value: 'clear',
            icon: Icons.delete_outline,
            label: L10n.instance.tr('ui.remove_avatar'),
            destructive: true,
          ),
      ],
    );
    if (action == null || !context.mounted) return;
    if (action == 'clear') {
      await controller.clearAvatar();
      return;
    }
    try {
      if (action == 'gallery' && AppPlatform.isDesktop) {
        final result = await FilePicker.pickFiles(type: FileType.image);
        final path = result.isEmpty ? null : result.first.path;
        if (path == null) return;
        final bytes = await File(path).readAsBytes();
        await controller.setAvatarBytes(bytes);
        return;
      }
      final picker = ImagePicker();
      final XFile? image;
      if (action == 'camera') {
        image = await picker.pickImage(source: ImageSource.camera);
      } else {
        image = await picker.pickImage(source: ImageSource.gallery);
      }
      if (image == null) return;
      final bytes = await File(image.path).readAsBytes();
      await controller.setAvatarBytes(bytes);
    } catch (e) {
      if (context.mounted) {
        showAppSnack(
          context,
          trf('update.could_not_update_avatar__arg_0', ['$e']),
        );
      }
    }
  }
}

/// 名称和签名的合并编辑弹框；控制器随弹框生命周期释放。
class _EditProfileDialog extends StatefulWidget {
  final String name;
  final String signature;

  const _EditProfileDialog({required this.name, required this.signature});

  @override
  State<_EditProfileDialog> createState() => _EditProfileDialogState();
}

class _EditProfileDialogState extends State<_EditProfileDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.name,
  );
  late final TextEditingController _signature = TextEditingController(
    text: widget.signature,
  );

  @override
  void dispose() {
    _name.dispose();
    _signature.dispose();
    super.dispose();
  }

  void _save() {
    Navigator.pop(context, (
      name: _name.text.trim(),
      signature: _signature.text.trim(),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    return AlertDialog(
      title: Text(L10n.instance.tr('ui.edit_profile')),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _name,
              autofocus: true,
              textInputAction: TextInputAction.next,
              onSubmitted: (_) => FocusScope.of(context).nextFocus(),
              decoration: InputDecoration(
                labelText: L10n.instance.tr('ui.name'),
                hintStyle: TextStyle(color: c.faint),
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _signature,
              minLines: 2,
              maxLines: 3,
              decoration: InputDecoration(
                labelText: L10n.instance.tr('ui.bio_2'),
                hintStyle: TextStyle(color: c.faint),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(L10n.instance.tr('ui.cancel')),
        ),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _name,
          builder: (context, value, _) => FilledButton(
            onPressed: value.text.trim().isEmpty ? null : _save,
            child: Text(L10n.instance.tr('ui.save')),
          ),
        ),
      ],
    );
  }
}

/// 资讯（本地订阅）设置：同步节奏、阅读排版与备份。
class _NewsSection extends StatelessWidget {
  const _NewsSection({super.key});

  @override
  Widget build(BuildContext context) {
    final rss = context.watch<RssController>();
    final settings = rss.settings;
    final colors = appColors(context);
    final backup = rss.store.lastBackupAt;
    return SectionCard(
      title: L10n.instance.tr('rss.news'),
      subtitle: L10n.instance.tr('rss.feeds_and_articles_stay_on_this_device'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SwitchRow(
            label: L10n.instance.tr('rss.auto_sync'),
            subtitle: L10n.instance.tr(
              'rss.fetch_every_feed_on_a_fixed_schedule',
            ),
            value: settings.autoSync,
            onChanged: (value) => rss.update((s) => s.autoSync = value),
          ),
          _ChoiceRow(
            label: L10n.instance.tr('rss.sync_interval'),
            child: AdaptiveSegmentedControl(
              segments: [
                AdaptiveSegment('10', L10n.instance.tr('ui.10_min')),
                AdaptiveSegment('30', L10n.instance.tr('ui.30_min')),
                AdaptiveSegment('60', L10n.instance.tr('ui.1_hour')),
                AdaptiveSegment('360', L10n.instance.tr('ui.6_hours')),
              ],
              selected: '${settings.syncIntervalMinutes}',
              onChanged: (value) => rss.update(
                (s) => s.syncIntervalMinutes = int.tryParse(value) ?? 30,
              ),
            ),
          ),
          const Divider(height: 24),
          _SwitchRow(
            label: L10n.instance.tr('ui.mark_read_on_open'),
            value: settings.markReadOnOpen,
            onChanged: (value) => rss.update((s) => s.markReadOnOpen = value),
          ),
          _SwitchRow(
            label: L10n.instance.tr('image.show_images'),
            value: settings.showImages,
            onChanged: (value) => rss.update((s) => s.showImages = value),
          ),
          _SwitchRow(
            label: L10n.instance.tr('rss.wifi_only_prefetch'),
            subtitle: L10n.instance.tr('rss.wifi_only_prefetch_desc'),
            value: settings.wifiOnlyPrefetch,
            onChanged: (value) => rss.update((s) => s.wifiOnlyPrefetch = value),
          ),
          _SwitchRow(
            label: L10n.instance.tr('rss.newest_first'),
            subtitle: L10n.instance.tr(
              'system.when_off_older_articles_come_first',
            ),
            value: settings.newestFirst,
            onChanged: (value) => rss.update((s) => s.newestFirst = value),
          ),
          const Divider(height: 24),
          _SwitchRow(
            label: L10n.instance.tr('rss.auto_backup'),
            subtitle: L10n.instance.tr(
              'rss.write_an_opml_copy_to_the_backup_folder_after_each_sync',
            ),
            value: settings.autoBackup,
            onChanged: (value) => rss.update((s) => s.autoBackup = value),
          ),
          _ChoiceRow(
            label: L10n.instance.tr('rss.keep_articles'),
            child: AdaptiveSegmentedControl(
              segments: [
                AdaptiveSegment('0', L10n.instance.tr('ui.keep_all')),
                AdaptiveSegment('30', L10n.instance.tr('ui.30_days')),
                AdaptiveSegment('90', L10n.instance.tr('ui.90_days')),
                AdaptiveSegment('180', L10n.instance.tr('ui.180_days')),
              ],
              selected: '${settings.keepDays}',
              onChanged: (value) =>
                  rss.update((s) => s.keepDays = int.tryParse(value) ?? 0),
            ),
          ),
          _ChoiceRow(
            label: L10n.instance.tr('rss.qr_quality'),
            child: AdaptiveSegmentedControl(
              segments: [
                AdaptiveSegment(
                  'standard',
                  L10n.instance.tr('rss.qr_quality_standard'),
                ),
                AdaptiveSegment(
                  'high',
                  L10n.instance.tr('rss.qr_quality_high'),
                ),
                AdaptiveSegment(
                  'ultra',
                  L10n.instance.tr('rss.qr_quality_ultra'),
                ),
              ],
              selected: settings.qrImageQuality,
              onChanged: (value) => rss.update((s) => s.qrImageQuality = value),
            ),
          ),
          InfoRow(
            label: L10n.instance.tr('ui.last_backup'),
            value: backup == null
                ? L10n.instance.tr('ui.never')
                : '${backup.month}/${backup.day} ${formatClock(backup)}',
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.backup_outlined, color: colors.muted),
            title: Text(L10n.instance.tr('rss.back_up_now')),
            subtitle: Text(
              L10n.instance.tr('rss.save_current_subscriptions_as_opml'),
            ),
            onTap: () async {
              final path = await rss.backupNow();
              if (!context.mounted) return;
              await showFileReadyDialog(
                context,
                title: L10n.instance.tr('ui.backup_done'),
                path: path,
              );
            },
          ),
          const Divider(height: 24),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.key_outlined, color: colors.muted),
            title: Text(L10n.instance.tr('rss.pool_api')),
            subtitle: Text(
              '${L10n.instance.tr(settings.pubrssEnv == 'test' ? 'rss.pool_env_test' : 'rss.pool_env_prod')} · '
              '${settings.activePubrss.appKey.trim().isNotEmpty && settings.activePubrss.appSecret.trim().isNotEmpty ? L10n.instance.tr('rss.pool_api_set') : L10n.instance.tr('rss.pool_api_unset')}',
            ),
            onTap: () => showPubrssCredentialsDialog(context),
          ),
          const Divider(height: 24),
          const _ImageCacheRow(),
        ],
      ),
    );
  }
}

String _fontChoiceLabel(ChatController c) {
  final choice = c.settings.fontFamily;
  if (choice == systemFontChoice) {
    return L10n.instance.tr('settings.font_system');
  }
  final id = customFontIdOf(choice);
  if (id != null) {
    for (final font in c.settings.customFonts) {
      if (font.id == id) return font.name;
    }
  }
  return L10n.instance.tr('settings.font_system');
}

class _ChoiceRow extends StatelessWidget {
  final String label;
  final String? subtitle;
  final Widget child;

  const _ChoiceRow({required this.label, required this.child, this.subtitle});

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    final labelWidget = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w500,
            color: c.text,
          ),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 2),
          Text(
            subtitle!,
            style: TextStyle(fontSize: 12, color: c.muted, height: 1.35),
          ),
        ],
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // 窄屏时标签独占一行，控件换到下一行左对齐并限制在卡宽内，
          // 不再缩小后贴右，移动端看起来更自然。
          if (constraints.maxWidth < 400) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                labelWidget,
                const SizedBox(height: 8),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: constraints.maxWidth),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: child,
                  ),
                ),
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: labelWidget),
              const SizedBox(width: 12),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: child,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  final String label;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  const _SwitchRow({
    required this.label,
    required this.value,
    required this.onChanged,
    this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    return InkWell(
      // 整行可点，开关本体较小也不影响操作手感。
      onTap: () => onChanged(!value),
      borderRadius: BorderRadius.circular(10),
      hoverColor: c.accent.withValues(alpha: 0.05),
      splashColor: Colors.transparent,
      highlightColor: Colors.transparent,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      style: TextStyle(fontSize: 11.5, color: c.muted),
                    ),
                  ],
                ],
              ),
            ),
            AdaptiveSwitch(value: value, onChanged: onChanged),
          ],
        ),
      ),
    );
  }
}

/// 常规图片缓存占用 + 一键清理。离线收藏图片是固定副本，不在这里删。
class _ImageCacheRow extends StatefulWidget {
  const _ImageCacheRow();

  @override
  State<_ImageCacheRow> createState() => _ImageCacheRowState();
}

class _ImageCacheRowState extends State<_ImageCacheRow> {
  int? _regular;
  int? _offline;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final rss = context.read<RssController>();
    final regular = await ImageCacheService.instance.diskSize();
    final offline = await rss.offlineImageSize();
    if (!mounted) return;
    setState(() {
      _regular = regular;
      _offline = offline;
    });
  }

  Future<void> _clear() async {
    final ok = await confirmAction(
      context,
      title: L10n.instance.tr('image.clear_cache'),
      message: L10n.instance.tr('image.clear_cache_confirm'),
      destructive: true,
    );
    if (!ok) return;
    await ImageCacheService.instance.clear();
    if (!mounted) return;
    showAppSnack(context, L10n.instance.tr('image.cache_cleared'));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final colors = appColors(context);
    final regular = _regular;
    final offline = _offline;
    var subtitle = '…';
    if (regular != null) {
      subtitle =
          '${L10n.instance.tr('image.cache_usage')} ${humanSize(regular)}';
      if (offline != null) {
        subtitle +=
            ' · ${L10n.instance.tr('rss.offline_images_usage')} ${humanSize(offline)}';
      }
    }
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(Icons.image_outlined, color: colors.muted),
      title: Text(L10n.instance.tr('image.image_cache')),
      subtitle: Text(subtitle),
      trailing: TextButton(
        onPressed: _clear,
        child: Text(L10n.instance.tr('image.clear_cache')),
      ),
    );
  }
}

/// 关于卡片底部的圆形图标按钮，提示文案放在 Tooltip 里。
class _AboutIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const _AboutIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    return Tooltip(
      message: tooltip,
      child: Material(
        color: c.background,
        shape: CircleBorder(side: BorderSide(color: c.border)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 40,
            height: 40,
            child: Icon(icon, size: 19, color: c.muted),
          ),
        ),
      ),
    );
  }
}
