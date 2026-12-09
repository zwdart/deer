import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/i18n.dart';
import '../../core/notes.dart';
import '../../state/notes_controller.dart';
import '../adaptive.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// 纯文本笔记编辑：停止输入后自动保存，返回时兜底落盘。
class NoteEditorScreen extends StatefulWidget {
  final Note? note;
  final NoteDraft? draft;

  const NoteEditorScreen({super.key, this.note, this.draft});

  @override
  State<NoteEditorScreen> createState() => _NoteEditorScreenState();
}

class _NoteEditorScreenState extends State<NoteEditorScreen> {
  late final NotesController _notes;
  late final TextEditingController _title;
  late final TextEditingController _body;
  late final DateTime _createdAt;
  late final String _sourceTitle;
  late final String _sourceUrl;
  late final String _sourceId;

  Note? _note;
  bool _userEdited = false;
  bool _saving = false;
  bool _savedOnce = false;
  Timer? _debounce;
  late String _lastTitle;
  late String _lastBody;

  @override
  void initState() {
    super.initState();
    _notes = context.read<NotesController>();
    _note = widget.note;
    _createdAt = widget.note?.createdAt ?? DateTime.now();
    _sourceTitle =
        widget.note?.sourceTitle ?? widget.draft?.sourceTitle ?? '';
    _sourceUrl = widget.note?.sourceUrl ?? widget.draft?.sourceUrl ?? '';
    _sourceId = widget.note?.sourceId ?? widget.draft?.sourceId ?? '';
    _title = TextEditingController(
      text: widget.note?.title ?? widget.draft?.title ?? '',
    );
    _body = TextEditingController(text: widget.note?.body ?? '');
    _lastTitle = _title.text;
    _lastBody = _body.text;
    _title.addListener(_onChanged);
    _body.addListener(_onChanged);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    final pending = _pendingSave();
    if (pending != null) unawaited(_notes.save(pending));
    _title
      ..removeListener(_onChanged)
      ..dispose();
    _body
      ..removeListener(_onChanged)
      ..dispose();
    super.dispose();
  }

  void _onChanged() {
    // 光标/选区变化也会通知，只认文本真正发生变化。
    if (_title.text == _lastTitle && _body.text == _lastBody) return;
    _lastTitle = _title.text;
    _lastBody = _body.text;
    _userEdited = true;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 600), _persist);
    if (mounted) setState(() {});
  }

  /// 需要写库的变化；没有实际内容或与已保存一致时返回 null。
  Note? _pendingSave() {
    final title = _title.text;
    final body = _body.text;
    // 从文章带入标题但还没输入时，不留空笔记。
    if (_note == null && !_userEdited) return null;
    if (_note == null && title.trim().isEmpty && body.trim().isEmpty) {
      return null;
    }
    if (_note != null &&
        _note!.title == title &&
        _note!.body == body) {
      return null;
    }
    final base = _note ??
        Note(
          createdAt: _createdAt,
          updatedAt: DateTime.now(),
          sourceTitle: _sourceTitle,
          sourceUrl: _sourceUrl,
          sourceId: _sourceId,
        );
    return base.copyWith(
      title: title,
      body: body,
      updatedAt: DateTime.now(),
    );
  }

  Future<void> _persist() async {
    _debounce?.cancel();
    _debounce = null;
    final pending = _pendingSave();
    if (pending == null) return;
    if (mounted) setState(() => _saving = true);
    final saved = await _notes.save(pending);
    if (!mounted) return;
    setState(() {
      _note = saved;
      _saving = false;
      _savedOnce = true;
    });
  }

  Future<void> _togglePin() async {
    await _persist();
    final note = _note;
    if (note == null) return;
    await _notes.togglePin(note);
    if (!mounted) return;
    setState(() {
      _note = note.copyWith(pinned: !note.pinned);
    });
  }

  Future<void> _delete() async {
    final note = _note;
    if (note == null) return;
    final ok = await confirmAction(
      context,
      title: tr('notes.delete'),
      destructive: true,
    );
    if (!ok || !mounted) return;
    _debounce?.cancel();
    await _notes.remove(note);
    if (!mounted) return;
    Navigator.pop(context);
    showAppSnack(context, tr('notes.deleted'));
  }

  Future<void> _openSource() async {
    final uri = Uri.tryParse(_sourceUrl);
    if (uri == null || !uri.hasScheme) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    final note = _note;
    final showSource = _sourceTitle.isNotEmpty || _sourceUrl.isNotEmpty;

    final content = Column(
      children: [
        if (showSource)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            color: c.panel,
            child: Row(
              children: [
                Icon(Icons.article_outlined, size: 15, color: c.muted),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    trf('notes.source_line', [
                      _sourceTitle.isEmpty ? _sourceUrl : _sourceTitle,
                    ]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: c.muted),
                  ),
                ),
                if (_sourceUrl.isNotEmpty)
                  TextButton(
                    onPressed: _openSource,
                    child: Text(tr('notes.open_original')),
                  ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          child: TextField(
            controller: _title,
            autofocus: (widget.draft?.title ?? '').isEmpty,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            decoration: InputDecoration(
              hintText: tr('notes.title_hint'),
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              filled: false,
              isCollapsed: true,
            ),
          ),
        ),
        Divider(height: 16, color: c.border),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
            child: TextField(
              controller: _body,
              autofocus: (widget.draft?.title ?? '').isNotEmpty,
              expands: true,
              maxLines: null,
              minLines: null,
              textAlignVertical: TextAlignVertical.top,
              keyboardType: TextInputType.multiline,
              style: const TextStyle(fontSize: 14.5, height: 1.6),
              decoration: InputDecoration(
                hintText: tr('notes.body_hint'),
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                isCollapsed: true,
              ),
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
          alignment: Alignment.centerLeft,
          child: Row(
            children: [
              Text(
                trf('notes.arg_0__chars', [_body.text.trim().runes.length]),
                style: TextStyle(fontSize: 11.5, color: c.muted),
              ),
              const Spacer(),
              Text(
                _saving
                    ? tr('notes.saving')
                    : _savedOnce
                        ? tr('notes.saved')
                        : '',
                style: TextStyle(fontSize: 11.5, color: c.muted),
              ),
            ],
          ),
        ),
      ],
    );

    return Scaffold(
      appBar: DeerAppBar(
        title: Text(
          note == null ? tr('notes.new_note') : tr('notes.title'),
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
        actions: [
          if (note != null) ...[
            IconAction(
              icon: note.pinned
                  ? Icons.push_pin
                  : Icons.push_pin_outlined,
              tooltip: note.pinned ? tr('notes.unpin') : tr('notes.pin'),
              color: note.pinned ? c.accent : null,
              onPressed: _togglePin,
            ),
            IconAction(
              icon: Icons.delete_outline,
              tooltip: tr('notes.delete'),
              onPressed: _delete,
            ),
          ],
          const SizedBox(width: 2),
        ],
      ),
      body: AppPlatform.isDesktop
          ? Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 780),
                child: content,
              ),
            )
          : content,
    );
  }
}
