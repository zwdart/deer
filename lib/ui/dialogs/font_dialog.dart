import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/fonts.dart';
import '../../core/i18n.dart';
import '../../services/font_library.dart';
import '../../state/chat_controller.dart';
import '../adaptive.dart';
import '../theme.dart';
import 'dialogs.dart';

/// 字体选择：系统字体 + 用户导入的本地字体。
/// 导入在后台 isolate 完成、只加入列表不自动切换，用户下次进来自己选。
Future<void> showFontDialog(BuildContext context) {
  if (AppPlatform.isDesktop) {
    return showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420, maxHeight: 560),
          child: const _FontPanel(),
        ),
      ),
    );
  }
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) {
      final viewInsets = MediaQuery.of(sheetContext).viewInsets.bottom;
      return SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.only(bottom: viewInsets),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.8,
            ),
            child: const _FontPanel(),
          ),
        ),
      );
    },
  );
}

class _FontPanel extends StatefulWidget {
  const _FontPanel();

  @override
  State<_FontPanel> createState() => _FontPanelState();
}

class _FontPanelState extends State<_FontPanel> {
  bool _importing = false;
  String? _switching;

  @override
  Widget build(BuildContext context) {
    final chat = context.watch<ChatController>();
    final settings = chat.settings;
    final busy = _importing || _switching != null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                tr('settings.font_pick_title'),
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(tr('ui.done')),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                children: [
                  _FontRow(
                    title: tr('settings.font_system'),
                    selected: settings.fontFamily == systemFontChoice,
                    busy: _switching == systemFontChoice,
                    enabled: !busy,
                    onTap: () => _select(context, chat, systemFontChoice),
                  ),
                  for (final font in settings.customFonts)
                    _FontRow(
                      title: font.name,
                      subtitle: tr('settings.font_local'),
                      selected:
                          settings.fontFamily == customFontChoice(font.id),
                      busy: _switching == customFontChoice(font.id),
                      enabled: !busy,
                      onTap: () =>
                          _select(context, chat, customFontChoice(font.id)),
                      onDelete: () => _delete(context, chat, font),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: busy ? null : () => _import(context, chat),
            icon: _importing
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.file_open_outlined, size: 18),
            label: Text(
              _importing
                  ? tr('settings.font_importing')
                  : tr('settings.font_import'),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _select(
    BuildContext context,
    ChatController chat,
    String choice,
  ) async {
    // 重复点当前字体或正在切换时不做事，避免重复注册大字体造成卡顿。
    if (choice == chat.settings.fontFamily || _switching != null) return;
    // 先给一帧反馈再干重活，用户不会觉得点了没反应。
    if (!mounted) return;
    setState(() => _switching = choice);
    try {
      await chat.setFontFamily(choice);
    } catch (_) {
      if (context.mounted) {
        showAppSnack(context, tr('settings.font_load_failed'));
      }
    } finally {
      if (mounted) setState(() => _switching = null);
    }
  }

  Future<void> _import(BuildContext context, ChatController chat) async {
    String? path;
    String name;
    try {
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['ttf', 'otf'],
      );
      if (picked.isEmpty) return;
      path = picked.first.path;
      name = picked.first.name;
    } catch (_) {
      if (context.mounted) {
        showAppSnack(context, tr('settings.font_import_failed'));
      }
      return;
    }
    if (path == null || !context.mounted) return;

    // 文件读取与落盘在后台 isolate 完成，期间只转圈、不卡界面，也不切换字体。
    setState(() => _importing = true);
    try {
      await chat.importFont(path, name);
      if (context.mounted) {
        showAppSnack(context, tr('settings.font_import_done'));
      }
    } on FontImportException catch (e) {
      if (!context.mounted) return;
      showAppSnack(
        context,
        tr(
          e.error == FontImportError.tooLarge
              ? 'settings.font_too_large'
              : e.error == FontImportError.unsupported
              ? 'settings.font_unsupported'
              : 'settings.font_import_failed',
        ),
      );
    } catch (_) {
      if (context.mounted) {
        showAppSnack(context, tr('settings.font_import_failed'));
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _delete(
    BuildContext context,
    ChatController chat,
    CustomFont font,
  ) async {
    final ok = await confirmAction(
      context,
      title: tr('settings.font_delete_confirm'),
      message: font.name,
      destructive: true,
    );
    if (!ok || !context.mounted) return;
    await chat.removeFont(font.id);
    if (context.mounted) showAppSnack(context, tr('settings.font_deleted'));
  }
}

class _FontRow extends StatelessWidget {
  final String title;
  final String? subtitle;
  final bool selected;
  final bool busy;
  final bool enabled;
  final VoidCallback onTap;
  final VoidCallback? onDelete;

  const _FontRow({
    required this.title,
    this.subtitle,
    required this.selected,
    this.busy = false,
    this.enabled = true,
    required this.onTap,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title, style: const TextStyle(fontSize: 14)),
      subtitle: subtitle == null
          ? null
          : Text(subtitle!, style: const TextStyle(fontSize: 11.5)),
      onTap: enabled ? onTap : null,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (busy)
            SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2, color: c.accent),
            )
          else if (selected)
            Icon(Icons.check_circle, size: 20, color: c.accent),
          if (onDelete != null) ...[
            const SizedBox(width: 2),
            IconButton(
              tooltip: tr('ui.delete'),
              icon: const Icon(Icons.delete_outline, size: 19),
              onPressed: enabled ? onDelete : null,
            ),
          ],
        ],
      ),
    );
  }
}
