import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/i18n.dart';
import '../../state/chat_controller.dart';
import '../../state/home_view_model.dart';
import '../../state/notes_controller.dart';
import '../../state/rss_controller.dart';
import '../../state/update_view_model.dart';
import '../adaptive.dart';
import '../dialogs/about_dialog.dart';
import '../dialogs/update_dialog.dart';
import '../navigation.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'settings_screen.dart' show ProfileCard;

/// 「我的」：个人资料、订阅管理、通信与共享、应用设置的统一入口。
/// 主 tab 只保留阅读相关页面，工具类功能收在这里。
class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final chat = context.watch<ChatController>();
    final rss = context.watch<RssController>();
    final notes = context.watch<NotesController>();
    final home = context.read<HomeViewModel>();
    final c = appColors(context);

    return Scaffold(
      appBar: DeerAppBar(
        automaticallyImplyLeading: false,
        title: Text(
          tr('ui.mine'),
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        actions: [
          IconAction(
            icon: Icons.info_outline,
            tooltip: tr('system.about_deer'),
            onPressed: () =>
                showAboutDeerDialog(context, version: chat.version),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: _ConstrainedColumn(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            ProfileCard(controller: chat),
            const SizedBox(height: 14),
            _MenuGroup(
              children: [
                _MenuTile(
                  icon: Icons.rss_feed_outlined,
                  title: tr('rss.my_feeds'),
                  subtitle: trf('ui.arg_0__items', [rss.feeds.length]),
                  onTap: () => openFeedsScreen(context),
                ),
              ],
            ),
            const SizedBox(height: 14),
            _MenuGroup(
              children: [
                _MenuTile(
                  icon: Icons.sticky_note_2_outlined,
                  title: tr('notes.title'),
                  subtitle: trf('notes.arg_0__notes', [notes.count]),
                  onTap: () => openNotesScreen(context),
                ),
                _MenuTile(
                  icon: Icons.qr_code_2,
                  title: tr('qr.title'),
                  subtitle: tr('qr.tile_subtitle'),
                  onTap: () => openQrToolsScreen(context),
                ),
              ],
            ),
            const SizedBox(height: 14),
            _MenuGroup(
              children: [
                _MenuTile(
                  icon: Icons.forum_outlined,
                  title: tr('chat.messages_2'),
                  trailing: chat.totalUnread > 0
                      ? UnreadBadge(count: chat.totalUnread, muted: false)
                      : null,
                  onTap: home.openChats,
                ),
                _MenuTile(
                  icon: Icons.devices_other_outlined,
                  title: tr('device.discover'),
                  onTap: home.openDevices,
                ),
                _MenuTile(
                  icon: Icons.folder_shared_outlined,
                  title: tr('share.file_sharing'),
                  subtitle: chat.shareRunning
                      ? tr('ui.running')
                      : tr('share.file_sharing_is_off_2'),
                  trailing: chat.shareRunning
                      ? Icon(Icons.circle, size: 8, color: c.accent)
                      : null,
                  onTap: home.openShare,
                ),
              ],
            ),
            const SizedBox(height: 14),
            _MenuGroup(
              children: [
                _MenuTile(
                  icon: Icons.settings_outlined,
                  title: tr('settings.settings'),
                  onTap: home.openSettings,
                ),
                _MenuTile(
                  icon: Icons.system_update_alt,
                  title: tr('update.check_for_updates'),
                  subtitle: chat.version.isEmpty ? null : chat.version,
                  onTap: () {
                    final update = context.read<UpdateViewModel>();
                    update.reset();
                    update.check(localVersion: chat.version);
                    showUpdateDialog(context, update);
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

class _MenuGroup extends StatelessWidget {
  final List<Widget> children;

  const _MenuGroup({required this.children});

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    return Material(
      color: c.panel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: c.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) Divider(height: 1, indent: 52, color: c.border),
            children[i],
          ],
        ],
      ),
    );
  }
}

class _MenuTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback onTap;

  const _MenuTile({
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    return ListTile(
      leading: Icon(icon, size: 21, color: c.muted),
      minLeadingWidth: 24,
      horizontalTitleGap: 12,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      visualDensity: VisualDensity.compact,
      title: Text(title, style: const TextStyle(fontSize: 14)),
      subtitle: subtitle == null
          ? null
          : Text(subtitle!, style: const TextStyle(fontSize: 11.5)),
      trailing: trailing,
      onTap: onTap,
    );
  }
}

class _ConstrainedColumn extends StatelessWidget {
  final Widget child;

  const _ConstrainedColumn({required this.child});

  @override
  Widget build(BuildContext context) {
    if (!AppPlatform.isDesktop) return child;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 780),
        child: child,
      ),
    );
  }
}
