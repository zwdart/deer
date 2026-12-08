import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/i18n.dart';
import '../../state/chat_controller.dart';
import '../../state/update_view_model.dart';
import '../theme.dart';
import 'update_dialog.dart';

/// 关于弹框：只讲清楚「这是什么、什么版本、数据放在哪」，操作保留两个。
/// 菜单在 Navigator 之外，入口统一由 HomeViewModel 发信号后在这里弹出。
Future<void> showDeerAboutDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (_) => const DeerAboutDialog(),
  );
}

class DeerAboutDialog extends StatelessWidget {
  const DeerAboutDialog({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = appColors(context);
    final screen = MediaQuery.sizeOf(context);

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 420,
          maxHeight: screen.height * 0.86,
        ),
        child: Stack(
          children: [
            SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _brand(context, colors),
                  const SizedBox(height: 12),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Text(
                      L10n.instance.tr(
                        'chat.messages_and_files_travel_only_between_devices_on_your_lan_never_through_a_server',
                      ),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.5,
                        color: colors.muted,
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: _details(context, colors),
                  ),
                  const SizedBox(height: 18),
                  _actions(context, colors),
                ],
              ),
            ),
            Positioned(
              right: 6,
              top: 6,
              child: IconButton(
                onPressed: () => Navigator.pop(context),
                icon: Icon(Icons.close, size: 18, color: colors.muted),
                visualDensity: VisualDensity.compact,
                tooltip: L10n.instance.tr('system.close'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _brand(BuildContext context, AppColors colors) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            colors.accent.withValues(alpha: 0.16),
            colors.accent.withValues(alpha: 0.04),
          ],
        ),
      ),
      padding: const EdgeInsets.fromLTRB(24, 26, 24, 20),
      child: Column(
        children: [
          Container(
            width: 68,
            height: 68,
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: colors.background,
              borderRadius: BorderRadius.circular(20),
              boxShadow: [
                BoxShadow(
                  color: colors.accent.withValues(alpha: 0.22),
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: Image.asset(
                'assets/icon.png',
                width: 60,
                height: 60,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => Icon(
                  Icons.pets,
                  size: 40,
                  color: colors.accent,
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'deer',
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w700,
              color: colors.text,
              letterSpacing: 0.3,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            L10n.instance.tr('system.about_deer'),
            style: TextStyle(fontSize: 12, color: colors.faint),
          ),
        ],
      ),
    );
  }

  Widget _details(BuildContext context, AppColors colors) {
    final chat = context.watch<ChatController>();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: colors.panel,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        children: [
          _row(
            context,
            colors,
            L10n.instance.tr('ui.version'),
            chat.version,
          ),
          _row(
            context,
            colors,
            L10n.instance.tr('ui.protocol_version'),
            'zchat v1',
          ),
          _row(
            context,
            colors,
            L10n.instance.tr('ui.identity_id'),
            chat.profile.id,
          ),
        ],
      ),
    );
  }

  Widget _row(BuildContext context, AppColors colors, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 78,
            child: Text(
              label,
              style: TextStyle(fontSize: 12, color: colors.muted),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: SelectableText(
              value,
              style: TextStyle(fontSize: 12.5, color: colors.text),
            ),
          ),
        ],
      ),
    );
  }

  Widget _actions(BuildContext context, AppColors colors) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 22),
      child: Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () {
                final update = context.read<UpdateViewModel>();
                update.reset();
                update.check(localVersion: context.read<ChatController>().version);
                showUpdateDialog(context, update);
              },
              icon: const Icon(Icons.system_update_alt, size: 17),
              label: Text(L10n.instance.tr('update.check_for_updates')),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () => launchUrl(
                Uri.parse('https://github.com/zwdart/deer'),
                mode: LaunchMode.externalApplication,
              ),
              icon: const Icon(Icons.public, size: 17),
              label: Text(L10n.instance.tr('ui.project_page')),
            ),
          ),
        ],
      ),
    );
  }
}
