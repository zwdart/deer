import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/i18n.dart';
import '../../core/notes.dart';
import '../../state/notes_controller.dart';
import '../adaptive.dart';
import '../dialogs/dialogs.dart';
import '../navigation.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/feature_about_dialog.dart';
import '../widgets/rss_cards.dart' show feedTimeLabel;

/// 记事本「关于」：本地保存、整理与导入导出说明及底部统一的「关于 deer」卡片。
Future<void> showNotesAboutDialog(BuildContext context) {
  return showFeatureAboutDialog(
    context,
    icon: Icons.sticky_note_2_outlined,
    title: tr('notes.about_title'),
    subtitle: tr('notes.about_subtitle'),
    points: [
      FeatureAboutPoint(icon: Icons.edit_note, text: tr('notes.about_local')),
      FeatureAboutPoint(
        icon: Icons.push_pin_outlined,
        text: tr('notes.about_organize'),
      ),
      FeatureAboutPoint(icon: Icons.import_export, text: tr('notes.about_csv')),
    ],
  );
}

/// 本地笔记本列表：搜索、置顶、长按菜单、CSV 导入导出。
class NotesScreen extends StatefulWidget {
  const NotesScreen({super.key});

  @override
  State<NotesScreen> createState() => _NotesScreenState();
}

class _NotesScreenState extends State<NotesScreen> {
  final TextEditingController _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _openMenu(BuildContext context, NotesController notes) async {
    final action = await showAdaptiveActionSheet<String>(
      context,
      title: tr('notes.title'),
      actions: [
        AdaptiveSheetAction(
          value: 'export',
          label: tr('ui.export_csv'),
          icon: Icons.file_upload_outlined,
        ),
        AdaptiveSheetAction(
          value: 'import',
          label: tr('ui.import_csv'),
          icon: Icons.file_download_outlined,
        ),
        AdaptiveSheetAction(
          value: 'about',
          label: tr('system.about'),
          icon: Icons.info_outline,
        ),
      ],
    );
    if (action == null || !context.mounted) return;
    if (action == 'export') {
      await _exportCsv(context, notes);
    } else if (action == 'import') {
      await _importCsv(context, notes);
    } else {
      await showNotesAboutDialog(context);
    }
  }

  Future<void> _exportCsv(BuildContext context, NotesController notes) async {
    final stamp = DateTime.now().toIso8601String().substring(0, 10);
    final filename = 'notes_$stamp.csv';
    final content = notes.exportCsv();
    final bytes = utf8.encode(content);

    Uri? target;
    try {
      target = await FilePicker.saveFile(
        fileName: filename,
        bytes: bytes,
        mimeType: 'text/csv',
        dialogTitle: tr('notes.export_title'),
      );
    } catch (_) {
      target = null;
    }

    String saved;
    if (target == null) {
      try {
        saved = await notes.writeExport(filename, content);
      } catch (e) {
        if (context.mounted) {
          showAppSnack(context, trf('ui.could_not_write__arg_0', ['$e']));
        }
        return;
      }
    } else {
      saved = target.scheme == 'file' ? target.toFilePath() : target.path;
    }

    // 移动端拿到 content URI 时再准备本地副本用于分享。
    var sharePath = saved;
    if (AppPlatform.isMobile && !File(saved).existsSync()) {
      try {
        sharePath = await notes.writeExport(filename, content);
      } catch (_) {}
    }
    if (context.mounted) {
      await showFileReadyDialog(
        context,
        title: tr('ui.export_done'),
        path: saved,
        sharePath: sharePath,
      );
    }
  }

  Future<void> _importCsv(BuildContext context, NotesController notes) async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['csv'],
    );
    if (picked.isEmpty) return;
    final file = picked.first;
    List<int> bytes;
    try {
      bytes = await file.readAsBytes();
    } catch (_) {
      if (context.mounted) showAppSnack(context, tr('notes.import_failed'));
      return;
    }
    final text = decodeNotesCsv(bytes);
    final parsedOk = notesFromCsv(text).isNotEmpty;
    final (added, skipped) = await notes.importCsv(text);
    if (!context.mounted) return;
    if (!parsedOk) {
      showAppSnack(context, tr('notes.import_failed'));
    } else {
      showAppSnack(context, trf('notes.imported', [added, skipped]));
    }
  }

  Future<void> _itemMenu(
    BuildContext context,
    NotesController notes,
    Note note,
  ) async {
    final action = await showAdaptiveActionSheet<String>(
      context,
      title: note.displayTitle.isEmpty
          ? tr('notes.untitled')
          : note.displayTitle,
      actions: [
        AdaptiveSheetAction(
          value: 'pin',
          label: note.pinned ? tr('notes.unpin') : tr('notes.pin'),
          icon: note.pinned ? Icons.push_pin : Icons.push_pin_outlined,
        ),
        AdaptiveSheetAction(
          value: 'delete',
          label: tr('notes.delete'),
          icon: Icons.delete_outline,
          destructive: true,
        ),
      ],
    );
    if (action == null || !context.mounted) return;
    if (action == 'pin') {
      await notes.togglePin(note);
      return;
    }
    final removed = await notes.remove(note);
    if (removed == null || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(tr('notes.deleted')),
          action: SnackBarAction(
            label: tr('ui.undo'),
            onPressed: () => notes.restore(removed),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final notes = context.watch<NotesController>();
    final c = appColors(context);
    final items = notes.visibleNotes;
    final body = Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: TextField(
            controller: _search,
            onChanged: notes.setQuery,
            style: const TextStyle(fontSize: 13.5),
            decoration: InputDecoration(
              hintText: tr('notes.search_hint'),
              prefixIcon: Icon(Icons.search, size: 18, color: c.muted),
              isDense: true,
              filled: true,
              fillColor: c.panel,
              contentPadding: const EdgeInsets.symmetric(vertical: 10),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: c.border),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: c.border),
              ),
            ),
          ),
        ),
        Expanded(
          child: !notes.loaded
              ? const SizedBox.shrink()
              : items.isEmpty
              ? _EmptyNotes(searching: notes.query.trim().isNotEmpty)
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
                  itemCount: items.length,
                  separatorBuilder: (_, _) =>
                      Divider(height: 1, color: c.border),
                  itemBuilder: (context, i) => _NoteRow(
                    note: items[i],
                    onTap: () => openNoteEditor(context, note: items[i]),
                    onLongPress: () => _itemMenu(context, notes, items[i]),
                  ),
                ),
        ),
      ],
    );

    return Scaffold(
      appBar: DeerAppBar(
        title: Text(
          tr('notes.title'),
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        actions: [
          IconAction(
            icon: Icons.add,
            tooltip: tr('notes.new_note'),
            onPressed: () => openNoteEditor(context),
          ),
          IconAction(
            icon: Icons.more_horiz,
            tooltip: tr('ui.more'),
            onPressed: () => _openMenu(context, notes),
          ),
          const SizedBox(width: 2),
        ],
      ),
      body: AppPlatform.isDesktop
          ? Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 780),
                child: body,
              ),
            )
          : body,
    );
  }
}

class _NoteRow extends StatelessWidget {
  final Note note;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  const _NoteRow({
    required this.note,
    required this.onTap,
    required this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    final title = note.displayTitle;
    final preview = note.body.trim().replaceAll(RegExp(r'\s+'), ' ');
    final source = note.sourceTitle.isNotEmpty
        ? '${note.sourceTitle} · ${feedTimeLabel(note.updatedAt)}'
        : feedTimeLabel(note.updatedAt);
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 11),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (note.pinned) ...[
                  Icon(Icons.push_pin, size: 13, color: c.accent),
                  const SizedBox(width: 4),
                ],
                Expanded(
                  child: Text(
                    title.isEmpty ? tr('notes.untitled') : title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      color: title.isEmpty ? c.muted : c.text,
                    ),
                  ),
                ),
              ],
            ),
            if (preview.isNotEmpty) ...[
              const SizedBox(height: 3),
              Text(
                preview,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, height: 1.4, color: c.muted),
              ),
            ],
            const SizedBox(height: 4),
            Text(
              source,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: c.muted),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyNotes extends StatelessWidget {
  final bool searching;

  const _EmptyNotes({required this.searching});

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              searching ? Icons.search_off : Icons.sticky_note_2_outlined,
              size: 40,
              color: c.muted,
            ),
            const SizedBox(height: 10),
            Text(
              searching ? tr('notes.no_results') : tr('notes.empty'),
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
            if (!searching) ...[
              const SizedBox(height: 6),
              Text(
                tr('notes.empty_hint'),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12.5, height: 1.5, color: c.muted),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
