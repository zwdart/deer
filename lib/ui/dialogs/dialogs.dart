import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/models.dart';
import '../../services/folder_opener.dart';
import '../../state/group_draft_model.dart';
import '../adaptive.dart';
import '../theme.dart';
import '../widgets/avatar.dart';
import '../../core/i18n.dart';

Future<String?> promptText(
  BuildContext context, {
  required String title,
  String label = '',
  String initial = '',
  String? confirm,
  /// 传默认值时显示「恢复默认」按钮：只把输入框填成默认值，仍需用户确认。
  String? resetValue,
  bool multiline = false,
  int maxLines = 1,
}) {
  final dialog = _PromptDialog(
    title: title,
    label: label,
    initial: initial,
    confirmLabel: confirm ?? L10n.instance.tr('ui.ok'),
    resetValue: resetValue,
    multiline: multiline,
    maxLines: maxLines,
  );
  return AppPlatform.usesCupertino
      ? showCupertinoDialog<String>(context: context, builder: (_) => dialog)
      : showDialog<String>(context: context, builder: (_) => dialog);
}

/// 输入框弹框：控制器由 State 持有，等路由真正移除后再释放，
/// 避免退场动画期间用到已 dispose 的 TextEditingController。
class _PromptDialog extends StatefulWidget {
  final String title;
  final String label;
  final String initial;
  final String confirmLabel;
  final String? resetValue;
  final bool multiline;
  final int maxLines;

  const _PromptDialog({
    required this.title,
    required this.label,
    required this.initial,
    required this.confirmLabel,
    required this.resetValue,
    required this.multiline,
    required this.maxLines,
  });

  @override
  State<_PromptDialog> createState() => _PromptDialogState();
}

class _PromptDialogState extends State<_PromptDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() => Navigator.pop(context, _controller.text.trim());

  @override
  Widget build(BuildContext context) {
    if (AppPlatform.usesCupertino) {
      return CupertinoAlertDialog(
        title: Text(widget.title),
        content: Padding(
          padding: const EdgeInsets.only(top: 12),
          child: CupertinoTextField(
            controller: _controller,
            autofocus: true,
            maxLines: widget.multiline ? widget.maxLines : 1,
            minLines: widget.multiline ? 2 : 1,
            placeholder: widget.label.isEmpty ? null : widget.label,
          ),
        ),
        actions: [
          if (widget.resetValue != null)
            CupertinoDialogAction(
              onPressed: () => _controller.text = widget.resetValue!,
              child: Text(L10n.instance.tr('ui.restore_default')),
            ),
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(context),
            child: Text(L10n.instance.tr('ui.cancel')),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: _submit,
            child: Text(widget.confirmLabel),
          ),
        ],
      );
    }
    final c = appColors(context);
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLines: widget.multiline ? widget.maxLines : 1,
        minLines: widget.multiline ? 2 : 1,
        decoration: InputDecoration(
          labelText: widget.label.isEmpty ? null : widget.label,
          hintStyle: TextStyle(color: c.faint),
        ),
        onSubmitted: widget.multiline ? null : (_) => _submit(),
      ),
      actions: [
        if (widget.resetValue != null)
          TextButton(
            onPressed: () => _controller.text = widget.resetValue!,
            child: Text(L10n.instance.tr('ui.restore_default')),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(L10n.instance.tr('ui.cancel')),
        ),
        FilledButton(onPressed: _submit, child: Text(widget.confirmLabel)),
      ],
    );
  }
}

Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  String? message,
  String? confirm,
  bool destructive = false,
}) async {
  final confirmLabel = confirm ?? L10n.instance.tr('ui.ok');
  final result = AppPlatform.usesCupertino
      ? await showCupertinoDialog<bool>(
          context: context,
          builder: (context) {
            return CupertinoAlertDialog(
              title: Text(title),
              content: message == null ? null : Text(message),
              actions: [
                CupertinoDialogAction(
                  onPressed: () => Navigator.pop(context, false),
                  child: Text(L10n.instance.tr('ui.cancel')),
                ),
                CupertinoDialogAction(
                  isDestructiveAction: destructive,
                  isDefaultAction: !destructive,
                  onPressed: () => Navigator.pop(context, true),
                  child: Text(confirmLabel),
                ),
              ],
            );
          },
        )
      : await showDialog<bool>(
          context: context,
          builder: (context) {
            final c = appColors(context);
            return AlertDialog(
              title: Text(title),
              content: message == null
                  ? null
                  : Text(
                      message,
                      style: TextStyle(color: c.muted, height: 1.4),
                    ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: Text(L10n.instance.tr('ui.cancel')),
                ),
                FilledButton(
                  style: destructive
                      ? FilledButton.styleFrom(backgroundColor: c.danger)
                      : null,
                  onPressed: () => Navigator.pop(context, true),
                  child: Text(confirmLabel),
                ),
              ],
            );
          },
        );
  return result ?? false;
}

class GroupDraft {
  final String name;
  final List<String> members;

  GroupDraft(this.name, this.members);
}

Future<GroupDraft?> showGroupDraftDialog(
  BuildContext context, {
  required List<Peer> candidates,
  String initialName = '',
  Set<String> initialMembers = const {},
  String? title,
  String? confirm,
}) {
  return showDialog<GroupDraft>(
    context: context,
    builder: (context) {
      return ChangeNotifierProvider<GroupDraftModel>(
        create: (_) => GroupDraftModel(
          initialName: initialName,
          initialMembers: initialMembers,
        ),
        child: _GroupDraftDialog(
          candidates: candidates,
          title: title ?? L10n.instance.tr('chat.new_group_3'),
          confirm: confirm ?? L10n.instance.tr('ui.create'),
        ),
      );
    },
  );
}

class _GroupDraftDialog extends StatelessWidget {
  final List<Peer> candidates;
  final String title;
  final String confirm;

  const _GroupDraftDialog({
    required this.candidates,
    required this.title,
    required this.confirm,
  });

  @override
  Widget build(BuildContext context) {
    final model = context.watch<GroupDraftModel>();
    final c = appColors(context);
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (AppPlatform.usesCupertino)
          CupertinoTextField(
            controller: model.name,
            autofocus: true,
            placeholder: L10n.instance.tr('chat.group_name'),
          )
        else
          TextField(
            controller: model.name,
            autofocus: true,
            decoration: InputDecoration(
              labelText: L10n.instance.tr('chat.group_name'),
            ),
          ),
        const SizedBox(height: 16),
        Text(
          L10n.instance.tr('chat.select_members'),
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: c.muted,
          ),
        ),
        const SizedBox(height: 8),
        if (candidates.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              L10n.instance.tr(
                'chat.no_devices_online_yet_you_can_add_members_later',
              ),
              style: TextStyle(color: c.faint, fontSize: 13),
            ),
          )
        else
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 300),
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final peer in candidates)
                    CheckboxListTile(
                      value: model.isSelected(peer.id),
                      onChanged: (_) => model.toggle(peer.id),
                      controlAffinity: ListTileControlAffinity.leading,
                      secondary: PeerAvatar(
                        name: peer.displayName,
                        avatar: peer.avatar,
                        status: peer.status,
                        linkState: peer.linkState,
                        size: 34,
                      ),
                      title: Text(
                        peer.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        peer.linkOnline
                            ? L10n.instance.tr(presenceLabelKey(peer.status))
                            : L10n.instance.tr(
                                linkStateLabelKey(peer.linkState),
                              ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    );

    if (AppPlatform.usesCupertino) {
      return CupertinoAlertDialog(
        title: Text(title),
        content: SizedBox(width: 320, child: content),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(context),
            child: Text(L10n.instance.tr('ui.cancel')),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () {
              final name = model.trimmedName;
              if (name.isEmpty) return;
              Navigator.pop(context, GroupDraft(name, model.selected.toList()));
            },
            child: Text(confirm),
          ),
        ],
      );
    }

    return AlertDialog(
      title: Text(title),
      content: SizedBox(width: 420, child: content),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(L10n.instance.tr('ui.cancel')),
        ),
        FilledButton(
          onPressed: () {
            final name = model.trimmedName;
            if (name.isEmpty) return;
            Navigator.pop(context, GroupDraft(name, model.selected.toList()));
          },
          child: Text(confirm),
        ),
      ],
    );
  }
}

void showAppSnack(BuildContext context, String text) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}

Future<void> showTextInfo(
  BuildContext context, {
  required String title,
  required String value,
}) {
  if (AppPlatform.usesCupertino) {
    return showCupertinoDialog<void>(
      context: context,
      builder: (context) {
        return CupertinoAlertDialog(
          title: Text(title),
          content: SingleChildScrollView(child: Text(value)),
          actions: [
            CupertinoDialogAction(
              isDefaultAction: true,
              onPressed: () => Navigator.pop(context),
              child: Text(L10n.instance.tr('system.close')),
            ),
          ],
        );
      },
    );
  }
  return showDialog<void>(
    context: context,
    builder: (context) {
      final c = appColors(context);
      return AlertDialog(
        title: Text(title),
        content: SelectableText(
          value,
          style: TextStyle(color: c.muted, height: 1.45),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: Text(L10n.instance.tr('system.close')),
          ),
        ],
      );
    },
  );
}

/// 文件生成成功后的提示：展示可复制的路径，并按平台提供后续操作。
/// [sharePath] 为实际分享用的本地文件，移动端拿到 content URI 时传入本地副本。
Future<void> showFileReadyDialog(
  BuildContext context, {
  required String title,
  required String path,
  String? sharePath,
}) {
  final actionLabel = AppPlatform.isDesktop
      ? tr('ui.open_folder')
      : tr('share.share_file');

  Future<void> copyPath(BuildContext dialogContext) async {
    await Clipboard.setData(ClipboardData(text: path));
    if (dialogContext.mounted) {
      showAppSnack(dialogContext, tr('ui.path_copied'));
    }
  }

  Future<void> runAction(BuildContext dialogContext) async {
    if (AppPlatform.isDesktop) {
      final opened = await FolderOpener.open(path);
      if (!opened && dialogContext.mounted) {
        showAppSnack(dialogContext, tr('ui.could_not_open_download_folder'));
      }
      return;
    }
    Navigator.pop(dialogContext);
    try {
      await SharePlus.instance.share(
        ShareParams(files: [XFile(sharePath ?? path)]),
      );
    } catch (_) {}
  }

  Widget pathBox(BuildContext boxContext) {
    final c = appColors(boxContext);
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: c.panel,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: c.border),
      ),
      child: SelectableText(
        path,
        style: TextStyle(fontSize: 12, height: 1.45, color: c.text),
      ),
    );
  }

  if (AppPlatform.usesCupertino) {
    return showCupertinoDialog<void>(
      context: context,
      builder: (dialogContext) => CupertinoAlertDialog(
        title: Text(title),
        content: Padding(
          padding: const EdgeInsets.only(top: 10),
          child: pathBox(dialogContext),
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => copyPath(dialogContext),
            child: Text(tr('ui.copy_path')),
          ),
          CupertinoDialogAction(
            onPressed: () => runAction(dialogContext),
            child: Text(actionLabel),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(tr('system.close')),
          ),
        ],
      ),
    );
  }
  return showDialog<void>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            pathBox(dialogContext),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => copyPath(dialogContext),
                icon: const Icon(Icons.copy_outlined, size: 16),
                label: Text(tr('ui.copy_path')),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(tr('system.close')),
          ),
          FilledButton(
            onPressed: () => runAction(dialogContext),
            child: Text(actionLabel),
          ),
        ],
      );
    },
  );
}
