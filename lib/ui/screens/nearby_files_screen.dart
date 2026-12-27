import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/helpers.dart';
import '../../core/i18n.dart';
import '../../nearby/nearby_controller.dart';
import '../../nearby/nearby_models.dart';
import '../adaptive.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';
import '../widgets/common.dart';

enum _SortField { time, size }

/// 「清理缓存」：查看并删除应用内的近聊文件副本。
class NearbyFilesScreen extends StatefulWidget {
  const NearbyFilesScreen({super.key});

  @override
  State<NearbyFilesScreen> createState() => _NearbyFilesScreenState();
}

class _NearbyFilesScreenState extends State<NearbyFilesScreen> {
  NearbyController? _controller;
  List<NearbyManagedFile>? _files;
  bool _selecting = false;
  bool _deleting = false;
  final Set<String> _selected = <String>{};
  _SortField _sortField = _SortField.time;
  bool _ascending = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = context.read<NearbyController>();
    if (identical(controller, _controller)) return;
    _controller = controller;
    _load();
  }

  Future<void> _load() async {
    final controller = _controller;
    if (controller == null) return;
    List<NearbyManagedFile> files = const [];
    try {
      files = await controller.nearbyManagedFiles();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _files = files;
      final deletable = {
        for (final f in files)
          if (f.deletable) f.path,
      };
      _selected.removeWhere((path) => !deletable.contains(path));
      if (_selecting && _selected.isEmpty) _selecting = false;
    });
  }

  List<NearbyManagedFile> _sorted(List<NearbyManagedFile> files) {
    final list = List<NearbyManagedFile>.of(files);
    list.sort((a, b) {
      final primary = _sortField == _SortField.size
          ? a.size.compareTo(b.size)
          : a.modifiedAt.compareTo(b.modifiedAt);
      if (primary != 0) return _ascending ? primary : -primary;
      final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      if (byName != 0) return byName;
      return a.path.compareTo(b.path);
    });
    return list;
  }

  void _toggleSort(_SortField field) {
    setState(() {
      if (_sortField == field) {
        _ascending = !_ascending;
      } else {
        _sortField = field;
        _ascending = false;
      }
    });
  }

  void _enterSelecting() {
    if (_deleting) return;
    setState(() {
      _selecting = true;
      _selected.clear();
    });
  }

  void _exitSelecting() {
    if (_deleting) return;
    setState(() {
      _selecting = false;
      _selected.clear();
    });
  }

  void _toggleFile(NearbyManagedFile file) {
    if (!_selecting || _deleting || !file.deletable) return;
    setState(() {
      if (!_selected.remove(file.path)) _selected.add(file.path);
    });
  }

  void _toggleSelectAll(List<NearbyManagedFile> files) {
    if (_deleting) return;
    final deletable = [
      for (final f in files)
        if (f.deletable) f.path,
    ];
    setState(() {
      if (deletable.isNotEmpty && deletable.every(_selected.contains)) {
        _selected.clear();
      } else {
        _selected
          ..clear()
          ..addAll(deletable);
      }
    });
  }

  Future<void> _deleteFiles(
    List<NearbyManagedFile> targets, {
    required bool all,
  }) async {
    if (_deleting) return;
    final deletable = targets.where((f) => f.deletable).toList();
    if (deletable.isEmpty) return;
    final bytes = deletable.fold<int>(0, (sum, f) => sum + f.size);
    final activeCount = all ? targets.where((f) => f.active).length : 0;
    var message = all
        ? trf('nearby.cache_delete_all_message', [
            '${deletable.length}',
            humanSize(bytes),
          ])
        : deletable.length == 1
        ? trf('nearby.cache_delete_one_message', [
            deletable.first.name,
            humanSize(bytes),
          ])
        : trf('nearby.cache_delete_many_message', [
            '${deletable.length}',
            humanSize(bytes),
          ]);
    if (activeCount > 0) {
      message = '$message\n${trf('nearby.cache_active_kept', ['$activeCount'])}';
    }
    if (deletable.any((f) => f.referenced)) {
      message = '$message\n\n${tr('nearby.cache_referenced_warning')}';
    }
    final confirmed = await confirmAction(
      context,
      title: tr('nearby.cache_delete_title'),
      message: message,
      confirm: tr('ui.delete'),
      destructive: true,
    );
    if (confirmed != true || !mounted) return;
    final controller = _controller;
    if (controller == null) return;
    setState(() => _deleting = true);
    NearbyFileDeleteResult result;
    try {
      result = await controller.deleteNearbyFiles(
        targets.map((f) => f.path).toList(),
      );
    } catch (_) {
      result = const NearbyFileDeleteResult(skipped: 1);
    }
    if (!mounted) return;
    setState(() {
      _selected.removeAll(targets.map((f) => f.path));
      if (_selected.isEmpty) _selecting = false;
      _deleting = false;
    });
    await _load();
    if (!mounted) return;
    showAppSnack(context, _deleteMessage(result));
  }

  String _deleteMessage(NearbyFileDeleteResult result) {
    if (result.deleted <= 0) {
      return result.skipped > 0
          ? tr('nearby.cache_nothing_deleted_in_use')
          : tr('nearby.cache_nothing_deleted');
    }
    if (result.skipped > 0) {
      return trf('nearby.cache_deleted_partial', [
        '${result.deleted}',
        humanSize(result.freedBytes),
        '${result.skipped}',
      ]);
    }
    return trf('nearby.cache_deleted', [
      '${result.deleted}',
      humanSize(result.freedBytes),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final colors = appColors(context);
    final files = _sorted(_files ?? const <NearbyManagedFile>[]);
    final deletableCount = files.where((f) => f.deletable).length;
    final selectedCount = files
        .where((f) => f.deletable && _selected.contains(f.path))
        .length;
    final allSelected =
        deletableCount > 0 && selectedCount == deletableCount;

    return Scaffold(
      appBar: DeerAppBar(
        leading: _selecting
            ? IconButton(
                tooltip: tr('ui.done'),
                onPressed: _deleting ? null : _exitSelecting,
                icon: const Icon(Icons.close, size: 20),
              )
            : null,
        title: Text(
          _selecting
              ? trf('nearby.cache_selected', ['${_selected.length}'])
              : tr('nearby.clear_cache'),
        ),
        actions: [
          if (_files != null && files.isNotEmpty)
            if (_selecting)
              TextButton(
                onPressed: _deleting || deletableCount == 0
                    ? null
                    : () => _toggleSelectAll(files),
                child: Text(
                  allSelected
                      ? tr('nearby.cache_deselect_all')
                      : tr('ui.select_all'),
                ),
              )
            else
              TextButton(
                onPressed: _deleting || deletableCount == 0
                    ? null
                    : _enterSelecting,
                child: Text(tr('nearby.cache_select')),
              ),
          const SizedBox(width: 4),
        ],
      ),
      bottomNavigationBar: _selecting
          ? _buildBottomBar(colors, files)
          : null,
      body: _buildBody(colors, files, deletableCount),
    );
  }

  Widget _buildBody(
    AppColors colors,
    List<NearbyManagedFile> files,
    int deletableCount,
  ) {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              if (_files == null)
                const Padding(
                  padding: EdgeInsets.only(top: 80),
                  child: Center(child: CircularProgressIndicator()),
                )
              else ...[
                _buildSummaryCard(colors, files, deletableCount),
                if (files.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 48),
                    child: EmptyState(
                      icon: Icons.cleaning_services_outlined,
                      title: tr('nearby.cache_empty_title'),
                      message: tr('nearby.cache_empty_hint'),
                    ),
                  )
                else ...[
                  const SizedBox(height: 14),
                  _buildSortRow(colors),
                  const SizedBox(height: 8),
                  for (final file in files) _buildFileCard(colors, file),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSummaryCard(
    AppColors colors,
    List<NearbyManagedFile> files,
    int deletableCount,
  ) {
    final totalBytes = files.fold<int>(0, (sum, f) => sum + f.size);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 10, 14),
      decoration: BoxDecoration(
        color: colors.panel,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      humanSize(totalBytes),
                      style: TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w700,
                        color: colors.text,
                        height: 1.1,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      trf('nearby.file_count', ['${files.length}']),
                      style: TextStyle(fontSize: 12.5, color: colors.muted),
                    ),
                  ],
                ),
              ),
              TextButton.icon(
                onPressed: _deleting || _selecting || deletableCount == 0
                    ? null
                    : () => _deleteFiles(files, all: true),
                icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                label: Text(tr('nearby.cache_delete_all')),
                style: TextButton.styleFrom(
                  foregroundColor: colors.danger,
                  disabledForegroundColor: colors.faint,
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            tr('nearby.cache_hint'),
            style: TextStyle(fontSize: 11.5, color: colors.muted, height: 1.35),
          ),
        ],
      ),
    );
  }

  Widget _buildSortRow(AppColors colors) {
    Widget chip(String label, _SortField field) {
      final selected = _sortField == field;
      return Material(
        color: selected
            ? colors.accent.withValues(alpha: 0.12)
            : colors.panel,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(
            color: selected
                ? colors.accent.withValues(alpha: 0.45)
                : colors.border,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _toggleSort(field),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected ? colors.accent : colors.muted,
                  ),
                ),
                const SizedBox(width: 3),
                Icon(
                  selected
                      ? (_ascending ? Icons.arrow_upward : Icons.arrow_downward)
                      : Icons.swap_vert,
                  size: 14,
                  color: selected ? colors.accent : colors.faint,
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        Text(
          tr('nearby.cache_sort'),
          style: TextStyle(fontSize: 12, color: colors.muted),
        ),
        const SizedBox(width: 8),
        chip(tr('nearby.cache_sort_time'), _SortField.time),
        const SizedBox(width: 8),
        chip(tr('nearby.cache_sort_size'), _SortField.size),
      ],
    );
  }

  Widget _buildFileCard(AppColors colors, NearbyManagedFile file) {
    final selected = _selected.contains(file.path);
    final sourceColor = file.source == NearbyManagedFileSource.received
        ? colors.muted
        : colors.accent;
    final content = Row(
      children: [
        if (_selecting)
          Padding(
            padding: const EdgeInsets.only(right: 2),
            child: Checkbox(
              key: ValueKey('nearby-cache-checkbox-${file.path}'),
              value: selected,
              onChanged: file.deletable && !_deleting
                  ? (_) => _toggleFile(file)
                  : null,
            ),
          ),
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: colors.accent.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(
            _fileIcon(file.name),
            size: 19,
            color: colors.accent,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                file.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: colors.text,
                ),
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '${humanSize(file.size)} · ${_formatTime(file.modifiedAt)}',
                    style: TextStyle(fontSize: 11.5, color: colors.muted),
                  ),
                  _CacheTag(
                    label: _sourceLabel(file.source),
                    color: sourceColor,
                  ),
                  if (file.referenced)
                    _CacheTag(
                      label: tr('nearby.cache_referenced'),
                      color: colors.muted,
                    ),
                  if (file.active)
                    _CacheTag(
                      label: tr('nearby.cache_in_use'),
                      color: colors.accent,
                    ),
                ],
              ),
            ],
          ),
        ),
        if (!_selecting) ...[
          const SizedBox(width: 6),
          if (file.active)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Tooltip(
                message: tr('nearby.cache_in_use'),
                child: Icon(Icons.lock_outline, size: 17, color: colors.faint),
              ),
            )
          else
            IconButton(
              key: ValueKey('nearby-cache-delete-${file.path}'),
              tooltip: tr('ui.delete'),
              onPressed: _deleting
                  ? null
                  : () => _deleteFiles([file], all: false),
              icon: Icon(Icons.delete_outline, size: 19, color: colors.muted),
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
              padding: EdgeInsets.zero,
            ),
        ],
      ],
    );

    return Container(
      key: ValueKey('nearby-cache-item-${file.path}'),
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: colors.panel,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: _selecting && selected
              ? colors.accent.withValues(alpha: 0.55)
              : colors.border,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: _selecting && file.deletable ? () => _toggleFile(file) : null,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              _selecting ? 4 : 12,
              10,
              _selecting ? 10 : 4,
              10,
            ),
            child: content,
          ),
        ),
      ),
    );
  }

  Widget _buildBottomBar(
    AppColors colors,
    List<NearbyManagedFile> files,
  ) {
    final selectedFiles = [
      for (final f in files)
        if (f.deletable && _selected.contains(f.path)) f,
    ];
    final bytes = selectedFiles.fold<int>(0, (sum, f) => sum + f.size);
    final summary = selectedFiles.isEmpty
        ? tr('nearby.cache_select_hint')
        : '${trf('nearby.cache_selected', ['${selectedFiles.length}'])} · ${humanSize(bytes)}';
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        decoration: BoxDecoration(
          color: colors.background,
          border: Border(top: BorderSide(color: colors.border)),
        ),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    summary,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, color: colors.muted),
                  ),
                ),
                const SizedBox(width: 12),
                FilledButton.icon(
                  onPressed: _deleting || selectedFiles.isEmpty
                      ? null
                      : () => _deleteFiles(selectedFiles, all: false),
                  style: FilledButton.styleFrom(
                    backgroundColor: colors.danger,
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: colors.panel,
                    disabledForegroundColor: colors.faint,
                    visualDensity: VisualDensity.compact,
                  ),
                  icon: const Icon(Icons.delete_outline, size: 18),
                  label: Text(
                    selectedFiles.isEmpty
                        ? tr('ui.delete')
                        : trf('nearby.cache_delete_count', [
                            '${selectedFiles.length}',
                          ]),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _sourceLabel(NearbyManagedFileSource source) {
    switch (source) {
      case NearbyManagedFileSource.sent:
        return tr('nearby.cache_source_sent');
      case NearbyManagedFileSource.received:
        return tr('nearby.cache_source_received');
      case NearbyManagedFileSource.staged:
        return tr('nearby.cache_source_staged');
    }
  }

  String _formatTime(DateTime time) {
    final t = time.toLocal();
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final hm = '${two(t.hour)}:${two(t.minute)}';
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(t.year, t.month, t.day);
    final diff = today.difference(day).inDays;
    if (diff == 0) return '${tr('ui.today')} $hm';
    if (diff == 1) return '${tr('ui.yesterday')} $hm';
    if (t.year == now.year) return '${two(t.month)}-${two(t.day)} $hm';
    return '${t.year}-${two(t.month)}-${two(t.day)} $hm';
  }

  IconData _fileIcon(String name) {
    final dot = name.lastIndexOf('.');
    final ext = dot >= 0 ? name.substring(dot + 1).toLowerCase() : '';
    if (const {
      'jpg',
      'jpeg',
      'png',
      'gif',
      'webp',
      'bmp',
      'heic',
    }.contains(ext)) {
      return Icons.image_outlined;
    }
    if (const {'mp4', 'mov', 'mkv', 'avi', 'webm'}.contains(ext)) {
      return Icons.video_file_outlined;
    }
    if (const {'mp3', 'wav', 'm4a', 'flac', 'aac', 'ogg'}.contains(ext)) {
      return Icons.audio_file_outlined;
    }
    if (const {'zip', 'rar', '7z', 'tar', 'gz'}.contains(ext)) {
      return Icons.folder_zip_outlined;
    }
    if (const {
      'pdf',
      'doc',
      'docx',
      'xls',
      'xlsx',
      'ppt',
      'pptx',
      'txt',
      'md',
      'csv',
    }.contains(ext)) {
      return Icons.description_outlined;
    }
    if (ext == 'apk') return Icons.android_outlined;
    return Icons.insert_drive_file_outlined;
  }
}

class _CacheTag extends StatelessWidget {
  final String label;
  final Color color;

  const _CacheTag({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          height: 1.1,
          fontWeight: FontWeight.w500,
          color: color,
        ),
      ),
    );
  }
}
