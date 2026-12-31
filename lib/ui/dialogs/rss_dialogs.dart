import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:gal/gal.dart';
import 'package:http/http.dart' as http;
import 'package:qr_flutter/qr_flutter.dart';
import 'package:provider/provider.dart';
import 'package:flutter/services.dart'
    show Clipboard, ClipboardData, rootBundle;
import 'package:share_plus/share_plus.dart';
import '../../core/i18n.dart';
import '../../core/image_cache.dart';
import '../../core/notes.dart';
import '../../core/rss_models.dart';
import '../../core/rss_settings.dart';
import '../../core/share_text.dart';
import '../../services/url_opener.dart';
import '../../rss/pubrss_client.dart';
import '../../rss/rss_probe.dart';
import '../../rss/rss_sync_bundle.dart';
import '../../state/home_view_model.dart';
import '../../state/notes_controller.dart';
import '../../state/rss_controller.dart';
import '../adaptive.dart';
import '../navigation.dart';
import '../screens/note_editor_screen.dart';
import '../screens/pubrss_share_screen.dart';
import '../screens/qr_scanner_screen.dart';
import '../theme.dart';
import '../widgets/about_links.dart';
import '../widgets/feed_probe_panel.dart';
import 'dialogs.dart';

enum RssFeedAction {
  sync,
  readAll,
  info,
  moveToFolder,
  edit,
  pause,
  offline,
  clear,
  delete,
}

enum RssFolderAction { rename, members, readAll, delete }

enum RssArticleAction { star, unread, note, original, copy, share, delete }

enum RssMoreAction {
  newFolder,
  scanFeed,
  importOpml,
  importCsv,
  exportOpml,
  exportCsv,
  markAllRead,
  clearHistory,
  feeds,
  backup,
  settings,
}

/// 订阅源管理页的「更多」：只保留备份/导入导出，不与资讯阅读工具混在一起。
enum FeedLibraryAction {
  importOpml,
  importCsv,
  exportOpml,
  exportCsv,
  backup,
  exportSync,
  importSync,
}

/// 桌面用对话框、移动端用底部抽屉，承载资讯模块的二级表单。
///
/// [trailing] 渲染在标题行右侧（例如添加订阅里的扫码按钮），
/// 没有标题时直接浮在内容上方右侧。
Future<T?> showRssSheet<T>({
  required BuildContext context,
  String? title,
  Widget? trailing,
  required Widget child,
}) {
  if (AppPlatform.isDesktop) {
    return showDialog<T>(
      context: context,
      builder: (dialogContext) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460, maxHeight: 620),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 20, 22, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (title != null || trailing != null) ...[
                  Row(
                    children: [
                      Expanded(
                        child: title == null
                            ? const SizedBox.shrink()
                            : Text(
                                title,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                      ),
                      ?trailing,
                    ],
                  ),
                  const SizedBox(height: 14),
                ],
                Flexible(child: SingleChildScrollView(child: child)),
              ],
            ),
          ),
        ),
      ),
    );
  }
  return showModalBottomSheet<T>(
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
              maxHeight: MediaQuery.of(sheetContext).size.height * 0.86,
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (title != null || trailing != null) ...[
                    Row(
                      children: [
                        Expanded(
                          child: title == null
                              ? const SizedBox.shrink()
                              : Text(
                                  title,
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                        ),
                        ?trailing,
                      ],
                    ),
                    const SizedBox(height: 14),
                  ],
                  Flexible(child: SingleChildScrollView(child: child)),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

// ==================== 添加订阅 ====================

Future<String?> showAddFeedSheet(
  BuildContext context,
  RssController rss,
) async {
  // 扫码走独立的扫描页，先收起弹框，避免扫描页叠在弹框之上。
  void startScan() {
    Navigator.of(context).pop();
    if (context.mounted) scanFeedFromQr(context);
  }

  final title = await showRssSheet<String>(
    context: context,
    title: tr('rss.add_a_feed'),
    trailing: IconButton(
      onPressed: startScan,
      icon: const Icon(Icons.qr_code_scanner, size: 21),
      tooltip: tr('rss.scan_feed_title'),
      visualDensity: VisualDensity.compact,
    ),
    child: _AddFeedView(rss: rss),
  );
  if (title != null && context.mounted) {
    showAppSnack(context, trf('ui.added__arg_0', [title]));
  }
  return title;
}

class _AddFeedView extends StatefulWidget {
  final RssController rss;

  const _AddFeedView({required this.rss});

  @override
  State<_AddFeedView> createState() => _AddFeedViewState();
}

class _AddFeedViewState extends State<_AddFeedView> {
  final TextEditingController _url = TextEditingController();
  final TextEditingController _title = TextEditingController();
  bool _busy = false;

  bool _probing = false;
  FeedProbeResult? _probeResult;

  @override
  void dispose() {
    _url.dispose();
    _title.dispose();
    super.dispose();
  }

  /// 添加前先探测：结果与详情弹框共用同一块面板。
  Future<void> _probe() async {
    if (_probing || _url.text.trim().isEmpty) return;
    setState(() {
      _probing = true;
      _probeResult = null;
    });
    final result = await FeedProber.probe(_url.text);
    if (!mounted) return;
    setState(() {
      _probing = false;
      _probeResult = result;
    });
  }

  Future<void> _submit(String url, String name) async {
    if (_busy) return;
    final value = url.trim();
    if (value.isEmpty) return;
    setState(() => _busy = true);
    final feed = await widget.rss.addFeed(value, title: name.trim());
    if (!mounted) return;
    if (feed == null) {
      setState(() => _busy = false);
      final message =
          widget.rss.error ?? tr('device.could_not_add_it_check_the_url');
      widget.rss.clearError();
      showAppSnack(context, message);
      return;
    }
    Navigator.pop(context, feed.title);
  }

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: _url,
          autofocus: true,
          keyboardType: TextInputType.url,
          minLines: 1,
          maxLines: 2,
          decoration: InputDecoration(
            labelText: tr('rss.feed_url'),
            hintText: 'https://example.com/feed.xml',
            hintStyle: TextStyle(color: c.faint),
            suffixIcon: _probing
                ? Padding(
                    padding: const EdgeInsets.all(12),
                    child: SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: c.accent,
                      ),
                    ),
                  )
                : IconButton(
                    tooltip: tr('rss.probe'),
                    onPressed: _probe,
                    icon: Icon(Icons.wifi_find, size: 18, color: c.accent),
                  ),
          ),
          onChanged: (_) {
            // 地址变了，旧结果不再对应当前输入。
            if (_probeResult != null) setState(() => _probeResult = null);
          },
          onSubmitted: (value) => _submit(value, _title.text),
        ),
        FeedProbePanel(
          checking: _probing,
          result: _probeResult,
          onRetry: _probe,
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _title,
          decoration: InputDecoration(labelText: tr('ui.name_optional')),
          onSubmitted: (value) => _submit(_url.text, value),
        ),
        const SizedBox(height: 16),
        Text(
          tr('rss.or_pick_one_from_the_suggestions'),
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: c.muted,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final preset in RssController.recommended)
              ActionChip(
                label: Text(preset.name),
                onPressed: _busy
                    ? null
                    : () {
                        _url.text = preset.url;
                        _title.text = preset.name;
                        _submit(preset.url, preset.name);
                      },
              ),
          ],
        ),
        const SizedBox(height: 18),
        FilledButton.icon(
          onPressed: _busy ? null : () => _submit(_url.text, _title.text),
          icon: _busy
              ? const SizedBox(
                  width: 15,
                  height: 15,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.add),
          label: Text(_busy ? tr('ui.fetching') : tr('rss.add_and_subscribe')),
        ),
      ],
    );
  }
}

// ==================== 订阅源 ====================

Future<void> showFeedMenu(
  BuildContext context,
  RssController rss,
  FeedSource feed,
) async {
  final id = feed.id;
  if (id == null) return;
  final action = await showAdaptiveActionSheet<RssFeedAction>(
    context,
    title: feed.title,
    message: feed.hostName,
    actions: [
      AdaptiveSheetAction(
        value: RssFeedAction.sync,
        label: tr('rss.sync_now'),
        icon: Icons.refresh,
      ),
      AdaptiveSheetAction(
        value: RssFeedAction.readAll,
        label: tr('ui.mark_everything_read'),
        icon: Icons.done_all,
      ),
      AdaptiveSheetAction(
        value: RssFeedAction.info,
        label: tr('rss.feed_details'),
        icon: Icons.info_outline,
      ),
      AdaptiveSheetAction(
        value: RssFeedAction.moveToFolder,
        label: tr('rss.move_to_folder'),
        icon: Icons.drive_file_move_outlined,
      ),
      AdaptiveSheetAction(
        value: RssFeedAction.edit,
        label: tr('rss.edit_feed'),
        icon: Icons.edit_outlined,
      ),
      AdaptiveSheetAction(
        value: RssFeedAction.pause,
        label: feed.syncEnabled
            ? tr('rss.pause_syncing')
            : tr('rss.resume_syncing'),
        icon: feed.syncEnabled
            ? Icons.pause_circle_outline
            : Icons.play_circle_outline,
      ),
      AdaptiveSheetAction(
        value: RssFeedAction.offline,
        label: feed.offlineEnabled
            ? tr('rss.disable_offline_prefetch')
            : tr('rss.enable_offline_prefetch'),
        icon: feed.offlineEnabled
            ? Icons.cloud_off_outlined
            : Icons.download_for_offline_outlined,
      ),
      AdaptiveSheetAction(
        value: RssFeedAction.clear,
        label: tr('rss.clear_articles'),
        icon: Icons.cleaning_services_outlined,
      ),
      AdaptiveSheetAction(
        value: RssFeedAction.delete,
        label: tr('rss.unsubscribe'),
        icon: Icons.delete_outline,
        destructive: true,
      ),
    ],
  );
  if (action == null || !context.mounted) return;
  switch (action) {
    case RssFeedAction.sync:
      await rss.syncOne(id);
    case RssFeedAction.readAll:
      await rss.markFeedRead(id);
    case RssFeedAction.edit:
      await showRssSheet<void>(
        context: context,
        title: tr('rss.edit_feed'),
        child: _FeedEditorView(rss: rss, feed: feed),
      );
    case RssFeedAction.info:
      await showFeedDetailsDialog(
        context,
        name: feed.title,
        url: feed.url,
        siteUrl: feed.siteUrl,
        category: feed.category,
        feedType: feed.feedType,
        iconUrl: feed.iconUrl,
      );
    case RssFeedAction.moveToFolder:
      final target = await showMoveToFolderSheet(context, rss);
      final folderId = target?.id;
      if (target == null || folderId == null || !context.mounted) return;
      await rss.moveFeedsToFolder({id}, folderId);
      if (context.mounted) {
        showAppSnack(context, trf('rss.moved_to__arg_0', [target.name]));
      }
    case RssFeedAction.pause:
      await rss.setFeedSyncEnabled(feed, !feed.syncEnabled);
    case RssFeedAction.offline:
      await rss.setFeedOfflineEnabled(feed, !feed.offlineEnabled);
    case RssFeedAction.clear:
      final ok = await confirmAction(
        context,
        title: tr('rss.clear_articles'),
        message: trf(
          'rss.clear_saved_articles_from__arg_0__the_next_sync_refetches_them',
          [feed.title],
        ),
      );
      if (ok) await rss.clearFeedArticles(id);
    case RssFeedAction.delete:
      final ok = await confirmAction(
        context,
        title: tr('rss.unsubscribe'),
        message: trf('rss.remove__arg_0__and_its_saved_articles', [feed.title]),
        destructive: true,
      );
      if (ok) {
        await rss.deleteFeed(id);
        if (context.mounted) showAppSnack(context, tr('rss.unsubscribed'));
      }
  }
}

class _FeedEditorView extends StatefulWidget {
  final RssController rss;
  final FeedSource feed;

  const _FeedEditorView({required this.rss, required this.feed});

  @override
  State<_FeedEditorView> createState() => _FeedEditorViewState();
}

class _FeedEditorViewState extends State<_FeedEditorView> {
  late final TextEditingController _title = TextEditingController(
    text: widget.feed.title,
  );
  late final TextEditingController _url = TextEditingController(
    text: widget.feed.url,
  );
  late final TextEditingController _site = TextEditingController(
    text: widget.feed.siteUrl,
  );
  late String _type = widget.feed.feedType;

  @override
  void dispose() {
    _title.dispose();
    _url.dispose();
    _site.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final feed = widget.feed;
    final name = _title.text.trim();
    final link = _url.text.trim();
    if (name.isNotEmpty) feed.title = name;
    if (link.isNotEmpty) feed.url = link;
    feed.siteUrl = _site.text.trim();
    feed.feedType = _type;
    await widget.rss.updateFeed(feed);
    if (!mounted) return;
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    const options = <String, String>{
      'rss2': 'RSS 2.0',
      'rss1': 'RSS 1.0',
      'atom': 'Atom',
      'json': 'JSON Feed',
    };
    final error = widget.feed.lastSyncError ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: _title,
          decoration: InputDecoration(labelText: tr('ui.name')),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _url,
          keyboardType: TextInputType.url,
          minLines: 1,
          maxLines: 2,
          decoration: InputDecoration(labelText: tr('rss.feed_address')),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _site,
          keyboardType: TextInputType.url,
          decoration: InputDecoration(
            labelText: tr('device.site_url_optional'),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          tr('ui.format'),
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: c.muted,
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final entry in options.entries)
              ChoiceChip(
                label: Text(entry.value),
                selected: _type == entry.key,
                onSelected: (_) => setState(() => _type = entry.key),
              ),
          ],
        ),
        if (error.isNotEmpty) ...[
          const SizedBox(height: 14),
          Text(
            '${tr('rss.last_sync_failed')}：$error',
            style: TextStyle(fontSize: 12, color: c.danger, height: 1.4),
          ),
        ],
        const SizedBox(height: 18),
        FilledButton(onPressed: _save, child: Text(tr('ui.save'))),
      ],
    );
  }
}

// ==================== 文件夹 ====================

Future<void> showFolderMenu(
  BuildContext context,
  RssController rss,
  RssFolder folder,
) async {
  final id = folder.id;
  if (id == null) return;
  final action = await showAdaptiveActionSheet<RssFolderAction>(
    context,
    title: folder.name,
    actions: [
      AdaptiveSheetAction(
        value: RssFolderAction.members,
        label: tr('chat.manage_feeds'),
        icon: Icons.group_outlined,
      ),
      AdaptiveSheetAction(
        value: RssFolderAction.readAll,
        label: tr('ui.mark_everything_read'),
        icon: Icons.done_all,
      ),
      AdaptiveSheetAction(
        value: RssFolderAction.rename,
        label: tr('ui.rename_2'),
        icon: Icons.edit_outlined,
      ),
      AdaptiveSheetAction(
        value: RssFolderAction.delete,
        label: tr('rss.delete_folder'),
        icon: Icons.delete_outline,
        destructive: true,
      ),
    ],
  );
  if (action == null || !context.mounted) return;
  switch (action) {
    case RssFolderAction.members:
      await showRssSheet<void>(
        context: context,
        title: trf('ui.manage__arg_0', [folder.name]),
        child: _FolderMembersView(rss: rss, folder: folder),
      );
    case RssFolderAction.readAll:
      final confirmed = await confirmAction(
        context,
        title: tr('ui.mark_everything_read'),
        message: trf('ui.mark__arg_0__unread_articles_as_read', [
          folder.unreadCount,
        ]),
      );
      if (!confirmed) return;
      final members = await rss.folderSources(id);
      await rss.markFeedsRead(members.map((s) => s.id).whereType<int>().toSet());
    case RssFolderAction.rename:
      final name = await promptText(
        context,
        title: tr('rss.rename_folder'),
        label: tr('ui.name'),
        initial: folder.name,
      );
      if (name != null && name.isNotEmpty) {
        final renamed = await rss.renameFolder(id, name, folder.description);
        if (!renamed && context.mounted) {
          final message = rss.error ?? tr('rss.folder_name_exists');
          rss.clearError();
          showAppSnack(context, message);
        }
      }
    case RssFolderAction.delete:
      final ok = await confirmAction(
        context,
        title: tr('rss.delete_folder'),
        message: trf('rss.removing__arg_0__keeps_its_feeds', [folder.name]),
        destructive: true,
      );
      if (ok) await rss.deleteFolder(id);
  }
}

class _FolderMembersView extends StatefulWidget {
  final RssController rss;
  final RssFolder folder;

  const _FolderMembersView({required this.rss, required this.folder});

  @override
  State<_FolderMembersView> createState() => _FolderMembersViewState();
}

class _FolderMembersViewState extends State<_FolderMembersView> {
  Set<int> _selected = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final members = await widget.rss.folderSources(widget.folder.id!);
    if (!mounted) return;
    setState(() => _selected = members.map((s) => s.id!).toSet());
  }

  Future<void> _save() async {
    await widget.rss.setFolderMembers(widget.folder.id!, _selected);
    if (!mounted) return;
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    final feeds = widget.rss.feeds;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (feeds.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Text(
              tr('rss.there_are_no_feeds_to_add_yet'),
              style: TextStyle(fontSize: 13, color: c.muted),
            ),
          )
        else
          for (final feed in feeds)
            CheckboxListTile(
              value: _selected.contains(feed.id),
              onChanged: (value) => setState(() {
                final id = feed.id;
                if (id == null) return;
                if (value ?? false) {
                  _selected = {..._selected, id};
                } else {
                  _selected = {..._selected}..remove(id);
                }
              }),
              controlAffinity: ListTileControlAffinity.leading,
              dense: true,
              title: Text(
                feed.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                feed.hostName,
                style: TextStyle(fontSize: 11.5, color: c.faint),
              ),
            ),
        const SizedBox(height: 14),
        FilledButton(onPressed: _save, child: Text(tr('ui.save'))),
      ],
    );
  }
}

/// 批量移动订阅源：选择一个目标文件夹，也可直接在弹层里新建后立即作为目标。
Future<RssFolder?> showMoveToFolderSheet(
  BuildContext context,
  RssController rss,
) {
  return showRssSheet<RssFolder>(
    context: context,
    title: tr('rss.move_to_folder'),
    child: _MoveToFolderView(rss: rss),
  );
}

class _MoveToFolderView extends StatelessWidget {
  final RssController rss;

  const _MoveToFolderView({required this.rss});

  Future<void> _createFolder(BuildContext context) async {
    final name = await promptText(
      context,
      title: tr('rss.new_folder'),
      label: tr('ui.name'),
    );
    if (name == null || name.isEmpty || !context.mounted) return;
    final folder = await rss.createFolder(name);
    if (!context.mounted) return;
    if (folder == null || folder.id == null) {
      final message = rss.error ?? tr('rss.folder_name_exists');
      rss.clearError();
      showAppSnack(context, message);
      return;
    }
    Navigator.pop(context, folder);
  }

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    final folders = rss.folders;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (folders.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Text(
              tr('rss.no_folders_yet_create_one_to_group_your_feeds'),
              style: TextStyle(fontSize: 13, color: c.muted, height: 1.4),
            ),
          )
        else
          for (final folder in folders)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: Icon(Icons.folder_outlined, size: 20, color: c.accent),
              title: Text(
                folder.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                trf('rss.arg_0__feeds', [folder.sourceCount]),
                style: TextStyle(fontSize: 11.5, color: c.faint),
              ),
              onTap: () => Navigator.pop(context, folder),
            ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: () => _createFolder(context),
          icon: const Icon(Icons.create_new_folder_outlined, size: 18),
          label: Text(tr('rss.new_folder')),
        ),
      ],
    );
  }
}

// ==================== 文章 ====================

/// 文章操作项：菜单与详情页的其他入口共用同一份定义。
/// 顺序按使用习惯排：收藏/分享/复制/浏览这类内容动作在上，
/// 写笔记（跳新页）次之，已读/删除这类管理动作在下并单独成组。
List<AdaptiveSheetAction<RssArticleAction>> articleMenuActions(
  RssArticle article,
) {
  final actions = tr('rss.menu_section_actions');
  final manage = tr('rss.menu_section_manage');
  return [
    AdaptiveSheetAction(
      value: RssArticleAction.star,
      label: article.isStarred ? tr('rss.unstar') : tr('rss.star'),
      icon: article.isStarred ? Icons.star : Icons.star_border,
      section: actions,
    ),
    AdaptiveSheetAction(
      value: RssArticleAction.share,
      label: tr('share.share_2'),
      icon: Icons.share_outlined,
      section: actions,
    ),
    AdaptiveSheetAction(
      value: RssArticleAction.copy,
      label: tr('ui.copy_link'),
      icon: Icons.copy,
      section: actions,
    ),
    AdaptiveSheetAction(
      value: RssArticleAction.original,
      label: tr('ui.open_in_browser_2'),
      icon: Icons.open_in_new,
      section: actions,
    ),
    AdaptiveSheetAction(
      value: RssArticleAction.note,
      label: tr('notes.write_note'),
      icon: Icons.edit_note,
      section: actions,
    ),
    AdaptiveSheetAction(
      value: RssArticleAction.unread,
      label: article.isRead ? tr('ui.mark_unread') : tr('ui.mark_read'),
      icon: article.isRead ? Icons.mark_email_unread_outlined : Icons.done_all,
      section: manage,
    ),
    AdaptiveSheetAction(
      value: RssArticleAction.delete,
      label: tr('ui.delete'),
      icon: Icons.delete_outline,
      destructive: true,
      section: manage,
    ),
  ];
}

/// 返回执行过的动作，详情页可据此决定是否退出。
Future<RssArticleAction?> showArticleMenu(
  BuildContext context,
  RssController rss,
  RssArticle article,
) async {
  final action = await showAdaptiveActionSheet<RssArticleAction>(
    context,
    title: article.title,
    actions: articleMenuActions(article),
  );
  if (action == null || !context.mounted) return action;
  return runArticleAction(context, rss, article, action);
}

/// 执行单个文章操作；菜单的副作用集中在这里，便于其他入口复用。
Future<RssArticleAction?> runArticleAction(
  BuildContext context,
  RssController rss,
  RssArticle article,
  RssArticleAction action,
) async {
  if (!context.mounted) return action;
  switch (action) {
    case RssArticleAction.star:
      await rss.toggleStar(article);
    case RssArticleAction.unread:
      await rss.setRead(article, read: !article.isRead);
    case RssArticleAction.note:
      String feedTitle = '';
      for (final feed in rss.feeds) {
        if (feed.id == article.feedId) {
          feedTitle = feed.title;
          break;
        }
      }
      await Navigator.of(context).push<void>(
        adaptivePageRoute(
          NoteEditorScreen(
            draft: NoteDraft(
              title: article.title,
              sourceTitle: feedTitle,
              sourceUrl: article.link,
              sourceId: article.id?.toString() ?? '',
            ),
          ),
        ),
      );
    case RssArticleAction.copy:
      await Clipboard.setData(
        ClipboardData(
          text: article.link.isEmpty ? article.title : article.link,
        ),
      );
    case RssArticleAction.share:
      await SharePlus.instance.share(
        ShareParams(
          text: buildArticleShareText(
            title: article.title,
            link: article.link,
          ),
        ),
      );
    case RssArticleAction.original:
      await openInBrowser(context, article.link);
    case RssArticleAction.delete:
      final ok = await confirmAction(
        context,
        title: tr('rss.delete_article'),
        message: tr('rss.it_only_comes_back_after_the_next_sync'),
        destructive: true,
      );
      if (ok) await rss.deleteArticle(article);
  }
  return action;
}

Future<void> openInBrowser(BuildContext context, String url) async {
  final uri = Uri.tryParse(url);
  if (uri == null || !uri.hasScheme) {
    if (context.mounted) {
      showAppSnack(context, tr('ui.no_source_link_available'));
    }
    return;
  }
  await openUrl(url);
}

// ==================== 订阅源二维码 ====================

const _qrInk = Color(0xFF111111);
const _qrMuted = Color(0xFF9AA0AA);

Future<ui.Image> _loadAssetUiImage(String asset) async {
  final data = await rootBundle.load(asset);
  final codec = await ui.instantiateImageCodec(
    data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
  );
  final frame = await codec.getNextFrame();
  return frame.image;
}

/// 下载并解码订阅源图标；无 URL、非 http(s) 或加载失败时返回 null，调用方回退到文字。
Future<ui.Image?> _loadQrIconImage(String iconUrl) async {
  final trimmed = iconUrl.trim();
  if (trimmed.isEmpty) return null;
  final uri = Uri.tryParse(trimmed);
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
    return null;
  }
  try {
    final response = await http
        .get(uri, headers: {'User-Agent': 'deer-rss'})
        .timeout(const Duration(seconds: 8));
    if (response.statusCode != 200 || response.bodyBytes.isEmpty) return null;
    final codec = await ui.instantiateImageCodec(response.bodyBytes);
    return (await codec.getNextFrame()).image;
  } catch (_) {
    return null;
  }
}

/// 参考公众号关注卡：纯白底、圆形品牌字标、居中的大二维码、底部浅灰提示。
/// 用 dart:ui 直接绘制而非截屏，高分屏依然清晰。
Future<Uint8List> _renderQrCard({
  required String url,
  required String name,
  required String rssid,
  String iconUrl = '',
  double scale = 1.0,
}) async {
  const width = 720.0;
  const height = 960.0;
  const qrSize = 540.0;
  const logoSize = 84.0;

  final qr = await QrPainter(
    data: url,
    version: QrVersions.auto,
    errorCorrectionLevel: QrErrorCorrectLevel.H,
    eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: _qrInk),
    dataModuleStyle: const QrDataModuleStyle(
      dataModuleShape: QrDataModuleShape.square,
      color: _qrInk,
    ),
  ).toImage(qrSize * scale);
  final iconImage = await _loadQrIconImage(iconUrl);
  final deerLogo = await _loadAssetUiImage('assets/icon.png');

  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder)..scale(scale);

  // 纯白背景。
  canvas.drawRect(
    Rect.fromLTWH(0, 0, width, height),
    ui.Paint()..color = Colors.white,
  );

  void text(
    String value, {
    required double top,
    required double fontSize,
    required ui.FontWeight weight,
    required Color color,
    double left = 0,
    double maxWidth = width,
    ui.TextAlign align = ui.TextAlign.center,
  }) {
    final builder =
        ui.ParagraphBuilder(
          ui.ParagraphStyle(
            fontSize: fontSize,
            fontWeight: weight,
            textAlign: align,
            maxLines: 1,
            ellipsis: '…',
          ),
        )..pushStyle(
          ui.TextStyle(color: color, fontSize: fontSize, fontWeight: weight),
        );
    builder.addText(value);
    final paragraph = builder.build()
      ..layout(ui.ParagraphConstraints(width: maxWidth));
    canvas.drawParagraph(paragraph, ui.Offset(left, top));
  }

  // 按段落实际高度居中，避免中文默认行高导致字标看起来偏下。
  void centeredText(
    String value, {
    required double centerY,
    required double fontSize,
    required ui.FontWeight weight,
    required Color color,
    required double left,
    required double maxWidth,
  }) {
    final builder =
        ui.ParagraphBuilder(
          ui.ParagraphStyle(
            fontSize: fontSize,
            fontWeight: weight,
            textAlign: ui.TextAlign.center,
            maxLines: 1,
            ellipsis: '…',
          ),
        )..pushStyle(
          ui.TextStyle(color: color, fontSize: fontSize, fontWeight: weight),
        );
    builder.addText(value);
    final paragraph = builder.build()
      ..layout(ui.ParagraphConstraints(width: maxWidth));
    canvas.drawParagraph(
      paragraph,
      ui.Offset(left, centerY - paragraph.height / 2),
    );
  }

  void drawCircleImage(ui.Image image, Offset center, double radius) {
    final side = image.width < image.height
        ? image.width.toDouble()
        : image.height.toDouble();
    final src = Rect.fromCenter(
      center: Offset(image.width / 2, image.height / 2),
      width: side,
      height: side,
    );
    final dst = Rect.fromCircle(center: center, radius: radius);
    canvas.save();
    canvas.clipPath(ui.Path()..addOval(dst));
    canvas.drawImageRect(
      image,
      src,
      dst,
      ui.Paint()..filterQuality = ui.FilterQuality.high,
    );
    canvas.restore();
  }

  final title = name.trim().isEmpty ? '订阅源' : name.trim();
  final avatarText = title.characters.first.toUpperCase();
  const avatarTop = 72.0;
  const avatarLeft = 100.0;

  // 顶部品牌头像：优先订阅源图标，缺失时回退到白色字标。
  final avatarCenter = Offset(
    avatarLeft + logoSize / 2,
    avatarTop + logoSize / 2,
  );
  if (iconImage != null) {
    canvas.drawCircle(
      avatarCenter,
      logoSize / 2,
      ui.Paint()..color = Colors.white,
    );
    drawCircleImage(iconImage, avatarCenter, logoSize / 2);
  } else {
    canvas.drawCircle(avatarCenter, logoSize / 2, ui.Paint()..color = _qrInk);
    centeredText(
      avatarText,
      centerY: avatarCenter.dy,
      fontSize: 46,
      weight: ui.FontWeight.w700,
      color: Colors.white,
      left: avatarLeft,
      maxWidth: logoSize,
    );
  }

  // 名称 + 应用 logo（直接画在文字右侧）。
  final nameStyle =
      ui.ParagraphBuilder(
        ui.ParagraphStyle(
          fontSize: 40,
          fontWeight: ui.FontWeight.w600,
          textAlign: ui.TextAlign.left,
        ),
      )..pushStyle(
        ui.TextStyle(
          color: _qrInk,
          fontSize: 40,
          fontWeight: ui.FontWeight.w600,
        ),
      );
  nameStyle.addText(title);
  final nameParagraph = nameStyle.build()
    ..layout(const ui.ParagraphConstraints(width: width - 260));
  final nameLeft = avatarLeft + logoSize + 26;
  final nameWidth = nameParagraph.maxIntrinsicWidth.clamp(0.0, 420.0);
  canvas.drawParagraph(nameParagraph, ui.Offset(nameLeft, avatarTop + 14));
  const headerLogoSize = 36.0;
  final headerLogoLeft = nameLeft + nameWidth + 18;
  final headerLogoTop =
      avatarTop + 14 + (nameParagraph.height - headerLogoSize) / 2;
  canvas.drawImageRect(
    deerLogo,
    Rect.fromLTWH(0, 0, deerLogo.width.toDouble(), deerLogo.height.toDouble()),
    Rect.fromLTWH(
      headerLogoLeft,
      headerLogoTop,
      headerLogoSize,
      headerLogoSize,
    ),
    ui.Paint()..filterQuality = ui.FilterQuality.high,
  );

  // 中部二维码：白底方形，绘制到卡片内。
  const qrLeft = (width - qrSize) / 2;
  const qrTop = 236.0;
  canvas.drawImageRect(
    qr,
    Rect.fromLTWH(0, 0, qr.width.toDouble(), qr.height.toDouble()),
    const Rect.fromLTWH(qrLeft, qrTop, qrSize, qrSize),
    ui.Paint()..filterQuality = ui.FilterQuality.high,
  );

  // 二维码中心黑色圆形 logo，白色字标。
  final center = qrLeft + qrSize / 2;
  final centerY = qrTop + qrSize / 2;
  // 图标与文字共用同一尺寸：内圆 36，白底 41，只留一圈细间隔。
  const centerLogoRadius = 36.0;
  const centerBadgeRadius = centerLogoRadius + 5.0;
  canvas.drawCircle(
    Offset(center, centerY),
    centerBadgeRadius,
    ui.Paint()..color = Colors.white,
  );
  if (iconImage != null) {
    drawCircleImage(iconImage, Offset(center, centerY), centerLogoRadius);
  } else {
    canvas.drawCircle(
      Offset(center, centerY),
      centerLogoRadius,
      ui.Paint()..color = _qrInk,
    );
    centeredText(
      avatarText,
      centerY: centerY,
      fontSize: 32,
      weight: ui.FontWeight.w700,
      color: Colors.white,
      left: center - centerLogoRadius,
      maxWidth: centerLogoRadius * 2,
    );
  }

  // 底部浅灰提示文案。
  text(
    tr('rss.qr_follow_hint'),
    top: 800,
    fontSize: 26,
    weight: ui.FontWeight.w400,
    color: _qrMuted,
  );
  if (rssid.isNotEmpty) {
    text(
      rssid,
      top: 844,
      fontSize: 18,
      weight: ui.FontWeight.w500,
      color: const Color(0xFFC2C6CD),
    );
  }

  final picture = recorder.endRecording();
  final image = await picture.toImage(
    (width * scale).round(),
    (height * scale).round(),
  );
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  if (data == null) throw const PubrssException('二维码生成失败');
  return Uint8List.fromList(
    data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
  );
}

/// 把订阅源分享二维码导出为一张带名称与编号的海报 PNG。
///
/// 手机端直接写入系统相册；桌面端弹保存对话框，取消时回退到应用导出目录。
Future<void> _saveQrImage(
  BuildContext context, {
  required String name,
  required String url,
  String rssid = '',
  String iconUrl = '',
}) async {
  final rss = context.read<RssController>();
  try {
    final bytes = await _renderQrCard(
      url: url,
      name: name,
      rssid: rssid,
      iconUrl: iconUrl,
      scale: rss.settings.qrImageScale,
    );
    final safe = name.replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '').trim();
    final baseName = 'deer-qr-${safe.isEmpty ? 'feed' : safe}';

    if (AppPlatform.isMobile) {
      // gal 会根据图片字节自动补扩展名，传入的名字不要带 .png。
      await Gal.putImageBytes(bytes, name: baseName);
      if (context.mounted) {
        showAppSnack(context, tr('rss.qr_saved_to_gallery'));
      }
      return;
    }

    final fileName = '$baseName.png';
    Uri? target;
    try {
      target = await FilePicker.saveFile(
        fileName: fileName,
        bytes: bytes,
        mimeType: 'image/png',
        dialogTitle: tr('rss.save_qr_code'),
      );
    } catch (_) {
      target = null;
    }
    late String saved;
    if (target == null) {
      saved = await rss.writeBinaryFile(fileName, bytes);
    } else {
      saved = target.scheme == 'file' ? target.toFilePath() : target.path;
    }
    if (context.mounted) {
      await showFileReadyDialog(
        context,
        title: tr('rss.qr_saved'),
        path: saved,
        sharePath: saved,
      );
    }
  } catch (e) {
    if (context.mounted) {
      showAppSnack(context, trf('ui.could_not_write__arg_0', ['$e']));
    }
  }
}

/// 展示订阅源分享二维码：白色海报式布局 + 底部保存按钮。
Future<void> showFeedQrDialog(
  BuildContext context, {
  required String name,
  required String url,
  String rssid = '',
  String iconUrl = '',
}) {
  final title = name.trim().isEmpty ? tr('rss.feed') : name.trim();
  final avatarText = title.characters.first.toUpperCase();

  Widget textAvatar(double size, double fontSize) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: const BoxDecoration(color: _qrInk, shape: BoxShape.circle),
      child: Text(
        avatarText,
        style: TextStyle(
          color: Colors.white,
          fontSize: fontSize,
          fontWeight: FontWeight.w700,
          height: 1,
        ),
      ),
    );
  }

  Widget feedAvatar(double size, double fontSize) {
    final icon = iconUrl.trim();
    if (icon.isEmpty) return textAvatar(size, fontSize);
    return SizedBox(
      width: size,
      height: size,
      child: ClipOval(
        child: CachedNetworkImage(
          imageUrl: icon,
          cacheManager: ImageCacheService.instance.manager,
          fit: BoxFit.cover,
          placeholder: (_, _) => textAvatar(size, fontSize),
          errorWidget: (_, _, _) => textAvatar(size, fontSize),
        ),
      ),
    );
  }

  return showDialog<void>(
    context: context,
    builder: (dialogContext) {
      return Dialog(
        backgroundColor: Colors.white,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 26, 24, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // 顶部品牌行：圆形字标/图标 + 名称 + 应用 logo。
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    feedAvatar(44, 24),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: _qrInk,
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                          height: 1,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: Image.asset(
                        'assets/icon.png',
                        width: 22,
                        height: 22,
                        fit: BoxFit.cover,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 22),
                // 中央二维码：叠加与导出图片一致的圆形字标。
                Stack(
                  alignment: Alignment.center,
                  children: [
                    QrImageView(
                      data: url,
                      version: QrVersions.auto,
                      errorCorrectionLevel: QrErrorCorrectLevel.H,
                      size: 226,
                      backgroundColor: Colors.white,
                      eyeStyle: const QrEyeStyle(
                        eyeShape: QrEyeShape.square,
                        color: _qrInk,
                      ),
                      dataModuleStyle: const QrDataModuleStyle(
                        dataModuleShape: QrDataModuleShape.square,
                        color: _qrInk,
                      ),
                    ),
                    Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.08),
                            blurRadius: 6,
                          ),
                        ],
                      ),
                      alignment: Alignment.center,
                      child: feedAvatar(42, 24),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Text(
                  tr('rss.qr_follow_hint'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13, color: _qrMuted),
                ),
                if (rssid.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SelectableText(
                        rssid,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFFB8BEC8),
                          fontFeatures: [FontFeature.tabularFigures()],
                          letterSpacing: 0.4,
                        ),
                      ),
                      InkWell(
                        onTap: () async {
                          await Clipboard.setData(ClipboardData(text: rssid));
                          if (dialogContext.mounted) {
                            showAppSnack(dialogContext, tr('ui.copied'));
                          }
                        },
                        borderRadius: BorderRadius.circular(6),
                        child: const Padding(
                          padding: EdgeInsets.all(4),
                          child: Icon(Icons.copy, size: 13, color: _qrMuted),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 18),
                FilledButton.tonalIcon(
                  onPressed: () async {
                    Navigator.pop(dialogContext);
                    await _saveQrImage(
                      context,
                      name: name,
                      url: url,
                      rssid: rssid,
                      iconUrl: iconUrl,
                    );
                  },
                  icon: const Icon(Icons.save_outlined, size: 16),
                  label: Text(tr('ui.save')),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

// ==================== 订阅源详情 ====================

/// 打开订阅源详情弹框（推荐源、已订阅源共用）：
/// 完整信息展示，URL 等文本可选中复制，底部提供订阅/退订切换。
Future<void> showFeedDetailsDialog(
  BuildContext context, {
  required String name,
  required String url,
  String siteUrl = '',
  String category = '',
  String description = '',
  String note = '',
  String tags = '',
  String language = '',
  String feedType = '',
  String rssid = '',
  String shareUrl = '',
  String iconUrl = '',
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => _FeedDetailsDialog(
      name: name,
      url: url,
      siteUrl: siteUrl,
      category: category,
      description: description,
      note: note,
      tags: tags,
      language: language,
      feedType: feedType,
      rssid: rssid,
      shareUrl: shareUrl,
      iconUrl: iconUrl,
    ),
  );
}

class _FeedDetailsDialog extends StatefulWidget {
  final String name;
  final String url;
  final String siteUrl;
  final String category;
  final String description;
  final String note;
  final String tags;
  final String language;
  final String feedType;
  final String rssid;
  final String shareUrl;
  final String iconUrl;

  const _FeedDetailsDialog({
    required this.name,
    required this.url,
    this.siteUrl = '',
    this.category = '',
    this.description = '',
    this.note = '',
    this.tags = '',
    this.language = '',
    this.feedType = '',
    this.rssid = '',
    this.shareUrl = '',
    this.iconUrl = '',
  });

  @override
  State<_FeedDetailsDialog> createState() => _FeedDetailsDialogState();
}

class _FeedDetailsDialogState extends State<_FeedDetailsDialog> {
  bool _busy = false;

  bool _probing = false;
  FeedProbeResult? _probeResult;

  /// 实时检测这个 RSS 地址，结果就地展示在地址行下方。
  Future<void> _probe() async {
    if (_probing) return;
    setState(() {
      _probing = true;
      _probeResult = null;
    });
    final result = await FeedProber.probe(widget.url);
    if (!mounted) return;
    setState(() {
      _probing = false;
      _probeResult = result;
    });
  }

  Future<void> _subscribe(RssController rss) async {
    if (_busy || _existingFeedByUrl(rss, widget.url) != null) return;
    setState(() => _busy = true);
    final result = await rss.addFeed(widget.url, title: widget.name);
    if (!mounted) return;
    setState(() => _busy = false);
    if (result == null) {
      final message = rss.error ?? tr('device.could_not_add_it_check_the_url');
      rss.clearError();
      showAppSnack(context, message);
    } else {
      showAppSnack(context, trf('rss.subscribed_to__arg_0', [widget.name]));
    }
  }

  /// 已订阅源的「查看」：此刻才拉取。
  /// 拉到文章提示数量并跳转；无新文章静默跳转；报错提示原因并留在弹框。
  Future<void> _viewArticles(RssController rss, FeedSource feed) async {
    final id = feed.id;
    if (_busy || id == null) return;
    if (rss.syncing) {
      showAppSnack(context, tr('rss.sync_in_progress'));
      return;
    }
    setState(() => _busy = true);
    final added = await rss.syncOne(id);
    if (!mounted) return;
    setState(() => _busy = false);
    if (added > 0) {
      showAppSnack(context, trf('rss.fetched__arg_0__articles', [added]));
    } else {
      // syncOne 的异常写 error，网络 / 解析失败写源的 lastSyncError。
      final failure =
          rss.error ??
          rss.feeds
              .where((f) => f.id == id)
              .map((f) => f.lastSyncError)
              .firstWhere((e) => e != null && e.isNotEmpty, orElse: () => null);
      if (failure != null && failure.isNotEmpty) {
        // 先消费掉，避免资讯页再弹一次同样的错误。
        rss.clearError();
        showAppSnack(context, trf('rss.sync_failed__arg_0', [failure]));
        // 报错留在弹框，方便用户重试；只有成功才跳转。
        return;
      }
    }
    context.read<HomeViewModel>().select(0);
    await rss.openScope(RssScope.feed, feedId: id);
    if (!mounted) return;
    Navigator.of(context).pop();
    // 详情可能从「我的订阅」入栈页打开，再退回主框架才能看到资讯页。
    deerNavigatorKey.currentState?.maybePop();
  }

  Future<void> _unsubscribe(RssController rss, FeedSource feed) async {
    if (_busy || feed.id == null) return;
    // 取消订阅会连同本地已抓取的文章一起删除，先确认一次。
    final ok = await confirmAction(
      context,
      title: tr('rss.unsubscribe'),
      message: trf('rss.remove__arg_0__and_its_saved_articles', [widget.name]),
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    await rss.deleteFeed(feed.id!);
    if (!mounted) return;
    setState(() => _busy = false);
    showAppSnack(context, tr('rss.unsubscribed'));
  }

  @override
  Widget build(BuildContext context) {
    final rss = context.watch<RssController>();
    final c = appColors(context);
    final existing = _existingFeedByUrl(rss, widget.url);
    final tint = avatarColor(widget.name, c);
    final description = tr(widget.description);
    final category = tr(widget.category);

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 520,
          maxHeight: MediaQuery.of(context).size.height * 0.85,
        ),
        child: Material(
          color: c.panel,
          elevation: 8,
          shadowColor: Colors.black.withValues(alpha: 0.35),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: c.border),
          ),
          // 头部与底部按钮固定，中间信息（含检测结果）可滚动，
          // 避免检测面板把分类等行挤出屏幕。
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 18, 22, 0),
                child: Row(
                  // 名称下方没有分类等副标题时，让名称与左侧图标垂直居中，
                  // 避免顶部对齐时图标下方留白过多；有副标题时仍按顶部对齐。
                  crossAxisAlignment: category.isEmpty
                      ? CrossAxisAlignment.center
                      : CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: tint.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: tint.withValues(alpha: 0.28)),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        _initialOf(widget.name),
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: tint,
                        ),
                      ),
                    ),
                    const SizedBox(width: 13),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              color: c.text,
                            ),
                          ),
                          if (category.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              category,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, color: c.faint),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    // 主操作放右上角，不再单设关闭图标（点遮罩 / 返回键关闭）。
                    if (existing != null)
                      FilledButton(
                        onPressed: _busy
                            ? null
                            : () => _viewArticles(rss, existing),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(64, 36),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: _busy
                            ? SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: c.onAccent,
                                ),
                              )
                            : Text(tr('rss.view_articles')),
                      )
                    else
                      FilledButton(
                        onPressed: _busy ? null : () => _subscribe(rss),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(64, 36),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: _busy
                            ? SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: c.onAccent,
                                ),
                              )
                            : Text(tr('rss.subscribe')),
                      ),
                  ],
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(22, 0, 22, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (description.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        SelectableText(
                          description,
                          style: TextStyle(
                            fontSize: 13,
                            height: 1.55,
                            color: c.muted,
                          ),
                        ),
                      ],
                      if (widget.note.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Text(
                          tr('rss.feed_note'),
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: c.faint,
                          ),
                        ),
                        const SizedBox(height: 4),
                        SelectableText(
                          widget.note,
                          style: TextStyle(
                            fontSize: 13,
                            height: 1.55,
                            color: c.muted,
                          ),
                        ),
                      ],
                      Divider(color: c.border, height: 30),
                      _FeedInfoRow(
                        label: tr('rss.feed_url'),
                        value: widget.url,
                        onProbe: _probe,
                      ),
                      FeedProbePanel(
                        checking: _probing,
                        result: _probeResult,
                        onRetry: _probe,
                      ),
                      if (widget.siteUrl.isNotEmpty)
                        _FeedInfoRow(
                          label: tr('rss.website'),
                          value: widget.siteUrl,
                          onOpen: () => openInBrowser(context, widget.siteUrl),
                        ),
                      if (widget.category.isNotEmpty)
                        _FeedInfoRow(
                          label: tr('rss.category'),
                          value: category,
                        ),
                      if (widget.feedType.isNotEmpty)
                        _FeedInfoRow(
                          label: tr('rss.feed_type'),
                          value: _feedTypeLabel(widget.feedType),
                        ),
                      if (widget.language.isNotEmpty)
                        _FeedInfoRow(
                          label: tr('rss.language'),
                          value: widget.language,
                        ),
                      if (widget.tags.isNotEmpty)
                        _FeedInfoRow(label: tr('rss.tags'), value: widget.tags),
                    ],
                  ),
                ),
              ),
              // 主操作已放右上角，这里只留次要操作（固定在底部）。
              if (widget.shareUrl.isNotEmpty || existing != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 8, 22, 14),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (widget.shareUrl.isNotEmpty)
                          OutlinedButton.icon(
                            onPressed: () => showFeedQrDialog(
                              context,
                              name: widget.name,
                              url: widget.shareUrl,
                              rssid: widget.rssid,
                              iconUrl: widget.iconUrl,
                            ),
                            icon: const Icon(Icons.qr_code, size: 16),
                            label: Text(tr('rss.qr_code')),
                          ),
                        if (existing != null)
                          OutlinedButton.icon(
                            onPressed: _busy
                                ? null
                                : () => _unsubscribe(rss, existing),
                            icon: const Icon(Icons.check, size: 16),
                            label: Text(tr('rss.unsubscribe')),
                          ),
                      ],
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

/// 详情弹框里的信息行：标签 + 可选中文本 + 检测/打开操作。
class _FeedInfoRow extends StatelessWidget {
  final String label;
  final String value;
  final VoidCallback? onProbe;
  final VoidCallback? onOpen;

  const _FeedInfoRow({
    required this.label,
    required this.value,
    this.onProbe,
    this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: c.faint,
                  ),
                ),
              ),
              if (onOpen != null)
                _MiniIconButton(
                  tooltip: tr('ui.open_in_browser_2'),
                  icon: Icons.open_in_new,
                  onPressed: onOpen!,
                ),
              if (onProbe != null)
                _MiniIconButton(
                  tooltip: tr('rss.probe'),
                  icon: Icons.wifi_find,
                  onPressed: onProbe!,
                ),
            ],
          ),
          const SizedBox(height: 2),
          SelectableText(
            value,
            style: TextStyle(fontSize: 12.5, height: 1.45, color: c.muted),
          ),
        ],
      ),
    );
  }
}

class _MiniIconButton extends StatelessWidget {
  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;

  const _MiniIconButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon, size: 15),
      color: c.faint,
      visualDensity: VisualDensity.compact,
      style: IconButton.styleFrom(
        minimumSize: const Size(28, 28),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    );
  }
}

/// Feed 类型展示文案：auto 走本地化，其余用协议标准名。
String _feedTypeLabel(String type) {
  switch (type.toLowerCase()) {
    case 'rss2':
      return 'RSS 2.0';
    case 'rss1':
      return 'RSS 1.0';
    case 'atom':
      return 'Atom';
    case 'auto':
      return tr('rss.auto_detect');
  }
  return type;
}

/// 归一化 URL 后比较本地订阅，忽略协议、大小写与末尾斜杠差异。
String _normalizeFeedUrl(String url) {
  var s = url.trim().toLowerCase();
  if (s.startsWith('https://')) s = s.substring(8);
  if (s.startsWith('http://')) s = s.substring(7);
  if (s.endsWith('/')) s = s.substring(0, s.length - 1);
  return s;
}

FeedSource? _existingFeedByUrl(RssController rss, String url) {
  final target = _normalizeFeedUrl(url);
  for (final f in rss.feeds) {
    if (_normalizeFeedUrl(f.url) == target) return f;
  }
  return null;
}

String _initialOf(String name) {
  for (final r in name.trim().runes) {
    final ch = String.fromCharCode(r);
    if (ch.trim().isNotEmpty) return ch.toUpperCase();
  }
  return '?';
}

// ==================== 精选订阅源说明 ====================

/// 「精选订阅源」页的说明弹框：展示提示信息与「关于 deer」卡片。
Future<void> showCuratedIntroDialog(
  BuildContext context, {
  required String title,
  String? body,
}) {
  return showRssSheet<void>(
    context: context,
    child: _CuratedIntroView(title: title, body: body),
  );
}

/// 头部 + 提示信息 + 「关于 deer」卡片；服务端若下发自定义正文，用它替换本地要点，
/// 避免同一段信息说两遍。
class _CuratedIntroView extends StatelessWidget {
  final String title;

  /// 服务端文案；为空时用本地要点。
  final String? body;

  const _CuratedIntroView({required this.title, this.body});

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    final serverText = (body ?? '').trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: c.accent.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(13),
                border: Border.all(color: c.accent.withValues(alpha: 0.26)),
              ),
              alignment: Alignment.center,
              child: Icon(Icons.rss_feed, size: 20, color: c.accent),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: c.text,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    tr('rss.intro_subtitle'),
                    style: TextStyle(fontSize: 12, color: c.faint),
                  ),
                ],
              ),
            ),
            if (AppPlatform.isDesktop)
              IconButton(
                tooltip: tr('system.close'),
                onPressed: () => Navigator.pop(context),
                icon: Icon(Icons.close, size: 18, color: c.muted),
                style: IconButton.styleFrom(
                  minimumSize: const Size(32, 32),
                  padding: EdgeInsets.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
          ],
        ),
        const SizedBox(height: 14),
        if (serverText.isNotEmpty) ...[
          SelectableText(
            serverText,
            style: TextStyle(fontSize: 13, height: 1.6, color: c.muted),
          ),
        ] else ...[
          _IntroPoint(
            icon: Icons.verified_outlined,
            text: tr('rss.intro_curated_point'),
          ),
          _IntroPoint(
            icon: Icons.touch_app_outlined,
            text: tr('rss.intro_tap_point'),
          ),
          _IntroPoint(
            icon: Icons.lock_outline,
            text: tr('rss.intro_local_point'),
          ),
        ],
        const SizedBox(height: 16),
        AboutDeerCard(onOpen: (url) => openInBrowser(context, url)),
      ],
    );
  }
}

class _IntroPoint extends StatelessWidget {
  final IconData icon;
  final String text;

  const _IntroPoint({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: c.accent.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Icon(icon, size: 14, color: c.accent),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(
                text,
                style: TextStyle(fontSize: 12.5, height: 1.5, color: c.muted),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ==================== 更多菜单 ====================

Future<RssMoreAction?> showRssMoreMenu(
  BuildContext context,
  RssController rss,
) async {
  final action = await showAdaptiveActionSheet<RssMoreAction>(
    context,
    title: tr('rss.news_tools'),
    // 资讯页只保留阅读整理：订阅管理在「订阅源」页，备份导出也移过去了。
    actions: [
      AdaptiveSheetAction(
        value: RssMoreAction.markAllRead,
        label: tr('ui.mark_everything_read'),
        icon: Icons.done_all,
        section: tr('rss.tools_group_reading'),
      ),
      AdaptiveSheetAction(
        value: RssMoreAction.clearHistory,
        label: tr('rss.clean_up_articles'),
        icon: Icons.cleaning_services_outlined,
        section: tr('rss.tools_group_reading'),
      ),
      AdaptiveSheetAction(
        value: RssMoreAction.feeds,
        label: tr('rss.my_feeds'),
        icon: Icons.rss_feed_outlined,
        section: tr('rss.tools_group_subscriptions'),
      ),
      AdaptiveSheetAction(
        value: RssMoreAction.settings,
        label: tr('rss.news_settings'),
        icon: Icons.tune,
        section: tr('rss.tools_group_preferences'),
      ),
    ],
  );
  if (action == null) return null;
  if (!context.mounted) return action;
  switch (action) {
    case RssMoreAction.newFolder:
      final name = await promptText(
        context,
        title: tr('rss.new_folder'),
        label: tr('ui.name'),
      );
      if (name != null && name.isNotEmpty) await rss.createFolder(name);
    case RssMoreAction.scanFeed:
      await scanFeedFromQr(context);
    case RssMoreAction.importOpml:
      await _importFile(context, rss, false);
    case RssMoreAction.importCsv:
      await _importFile(context, rss, true);
    case RssMoreAction.exportOpml:
      final opml = await rss.exportOpml();
      if (!context.mounted) break;
      await _exportFile(context, rss, opml, 'deer_rss.opml');
    case RssMoreAction.exportCsv:
      final csvText = await rss.exportCsv();
      if (!context.mounted) break;
      await _exportFile(context, rss, csvText, 'deer_rss.csv');
    case RssMoreAction.markAllRead:
      final ok = await confirmAction(
        context,
        title: tr('ui.mark_everything_read'),
        message: trf('ui.mark__arg_0__unread_articles_as_read', [
          rss.totalUnread,
        ]),
      );
      if (ok) await rss.markAllRead();
    case RssMoreAction.clearHistory:
      await _clearHistory(context, rss);
    case RssMoreAction.feeds:
      break;
    case RssMoreAction.backup:
      final path = await rss.backupNow();
      if (context.mounted) {
        await showFileReadyDialog(
          context,
          title: tr('ui.backup_done'),
          path: path,
        );
      }
    case RssMoreAction.settings:
      break;
  }
  return action;
}

/// 订阅源页的备份/导入导出菜单，复用资讯工具已有的文件读写逻辑。
Future<FeedLibraryAction?> showFeedLibraryMenu(
  BuildContext context,
  RssController rss,
) async {
  final action = await showAdaptiveActionSheet<FeedLibraryAction>(
    context,
    title: tr('rss.tools_group_backup'),
    actions: [
      AdaptiveSheetAction(
        value: FeedLibraryAction.exportSync,
        label: tr('rss.export_sync'),
        icon: Icons.sync_alt,
        section: tr('rss.tools_group_sync'),
      ),
      AdaptiveSheetAction(
        value: FeedLibraryAction.importSync,
        label: tr('rss.import_sync'),
        icon: Icons.file_download_outlined,
        section: tr('rss.tools_group_sync'),
      ),
      AdaptiveSheetAction(
        value: FeedLibraryAction.importOpml,
        label: tr('rss.import_opml'),
        icon: Icons.rss_feed_outlined,
        section: tr('rss.tools_group_subscriptions'),
      ),
      AdaptiveSheetAction(
        value: FeedLibraryAction.importCsv,
        label: tr('ui.import_csv'),
        icon: Icons.table_chart_outlined,
        section: tr('rss.tools_group_subscriptions'),
      ),
      AdaptiveSheetAction(
        value: FeedLibraryAction.backup,
        label: tr('rss.back_up_now'),
        icon: Icons.backup_outlined,
        section: tr('rss.tools_group_backup'),
      ),
      AdaptiveSheetAction(
        value: FeedLibraryAction.exportOpml,
        label: tr('rss.export_opml'),
        icon: Icons.rss_feed_outlined,
        section: tr('rss.tools_group_backup'),
      ),
      AdaptiveSheetAction(
        value: FeedLibraryAction.exportCsv,
        label: tr('ui.export_csv'),
        icon: Icons.table_chart_outlined,
        section: tr('rss.tools_group_backup'),
      ),
    ],
  );
  if (action == null || !context.mounted) return action;
  switch (action) {
    case FeedLibraryAction.importOpml:
      await _importFile(context, rss, false);
    case FeedLibraryAction.importCsv:
      await _importFile(context, rss, true);
    case FeedLibraryAction.backup:
      final path = await rss.backupNow();
      if (context.mounted) {
        await showFileReadyDialog(
          context,
          title: tr('ui.backup_done'),
          path: path,
        );
      }
    case FeedLibraryAction.exportOpml:
      final opml = await rss.exportOpml();
      if (!context.mounted) break;
      await _exportFile(context, rss, opml, 'deer_rss.opml');
    case FeedLibraryAction.exportCsv:
      final csvText = await rss.exportCsv();
      if (!context.mounted) break;
      await _exportFile(context, rss, csvText, 'deer_rss.csv');
    case FeedLibraryAction.exportSync:
      await _exportSyncBundle(context, rss);
    case FeedLibraryAction.importSync:
      await _importSyncBundle(context, rss);
  }
  return action;
}

/// 导出数据包：默认全选 RSS 与记事本（等于一键），想裁剪时取消某一项。
Future<void> _exportSyncBundle(BuildContext context, RssController rss) async {
  var includeNotes = true;
  final confirmed = await showRssSheet<bool>(
    context: context,
    title: tr('rss.export_sync'),
    child: StatefulBuilder(
      builder: (sheetContext, setState) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('rss.export_bundle_rss_hint')),
          const SizedBox(height: 4),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: includeNotes,
            onChanged: (v) => setState(() => includeNotes = v ?? true),
            title: Text(tr('rss.export_bundle_notes')),
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => Navigator.pop(sheetContext, false),
                child: Text(tr('ui.cancel')),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: () => Navigator.pop(sheetContext, true),
                child: Text(tr('rss.export_sync')),
              ),
            ],
          ),
        ],
      ),
    ),
  );
  if (confirmed != true || !context.mounted) return;
  final notesCsv =
      includeNotes ? context.read<NotesController>().exportCsv() : null;
  final path = await rss.exportSyncBundle(notesCsv: notesCsv);
  if (context.mounted) {
    await showFileReadyDialog(
      context,
      title: tr('rss.sync_export_done'),
      path: path,
    );
  }
}

Future<void> _importSyncBundle(
  BuildContext context,
  RssController rss,
) async {
  final picked = await FilePicker.pickFiles(
    type: FileType.custom,
    allowedExtensions: const ['deersync'],
  );
  final path = picked.isEmpty ? null : picked.first.path;
  if (path == null || !context.mounted) return;
  await importDeerBundleFromPath(context, path);
}

/// 从路径导入 deer 数据包，供「导入同步包」与近聊文件消息共用。
Future<void> importDeerBundleFromPath(
  BuildContext context,
  String path,
) async {
  List<int> bytes;
  try {
    bytes = await File(path).readAsBytes();
  } catch (_) {
    if (context.mounted) showAppSnack(context, tr('rss.sync_invalid'));
    return;
  }
  if (!context.mounted) return;
  await importDeerBundleFromBytes(context, bytes);
}

/// 从字节导入 deer 数据包：校验 → 摘要确认 → 合并 RSS 与可选记事本 → 结果提示。
Future<void> importDeerBundleFromBytes(
  BuildContext context,
  List<int> bytes,
) async {
  RssSyncBundle parsed;
  try {
    parsed = RssSyncBundle.decode(Uint8List.fromList(bytes));
  } catch (_) {
    if (context.mounted) showAppSnack(context, tr('rss.sync_invalid'));
    return;
  }
  if (!context.mounted) return;
  final message = StringBuffer(trf('rss.sync_import_confirm_msg', [
    '${parsed.feeds.length}',
    '${parsed.states.length}',
  ]));
  if (parsed.notesCsv != null) {
    message.write(' ');
    message.write(tr('rss.sync_import_notes_hint'));
  }
  final ok = await confirmAction(
    context,
    title: tr('rss.import_sync'),
    message: message.toString(),
    confirm: tr('rss.sync_import_confirm'),
  );
  if (!ok || !context.mounted) return;
  final rss = context.read<RssController>();
  final (added, folders, states) = await rss.importSyncBundle(bytes);
  final notesAdded = parsed.notesCsv == null
      ? 0
      : (await context.read<NotesController>().importCsv(parsed.notesCsv!)).$1;
  if (!context.mounted) return;
  showAppSnack(
    context,
    parsed.notesCsv == null
        ? trf('rss.sync_imported', ['$added', '$folders', '$states'])
        : trf('rss.sync_imported_with_notes',
            ['$added', '$folders', '$states', '$notesAdded']),
  );
}

/// 扫一扫关注订阅源：直接打开扫码页，页内可选图片识别，全平台一致。
Future<void> scanFeedFromQr(BuildContext context) async {
  final raw = await Navigator.of(context).push<String>(
    adaptivePageRoute(QrScannerScreen(hint: tr('rss.scan_feed_hint'))),
  );
  if (!context.mounted || raw == null || raw.trim().isEmpty) return;
  if (PubrssClient.parseShareRssid(raw) == null) {
    showAppSnack(context, tr('rss.scan_invalid_code'));
    return;
  }
  await Navigator.of(context)
      .push<void>(adaptivePageRoute(PubrssShareScreen(raw: raw)));
}

Future<void> _importFile(
  BuildContext context,
  RssController rss,
  bool csv,
) async {
  final picked = await FilePicker.pickFiles(
    type: FileType.custom,
    allowedExtensions: csv ? const ['csv'] : const ['opml', 'xml'],
  );
  final path = picked.isEmpty ? null : picked.first.path;
  if (path == null) return;
  String text;
  try {
    text = await File(path).readAsString();
  } catch (e) {
    if (context.mounted) {
      showAppSnack(context, trf('ui.could_not_read_the_file__arg_0', ['$e']));
    }
    return;
  }
  final (added, folders) = csv
      ? await rss.importCsv(text)
      : await rss.importOpml(text);
  if (!context.mounted) return;
  showAppSnack(
    context,
    trf('rss.added__arg_0__feeds_and__arg_1__folders', [added, folders]),
  );
}

Future<void> _exportFile(
  BuildContext context,
  RssController rss,
  String content,
  String filename,
) async {
  final bytes = utf8.encode(content);
  Uri? target;
  try {
    target = await FilePicker.saveFile(
      fileName: filename,
      bytes: bytes,
      mimeType: filename.endsWith('.csv') ? 'text/csv' : 'text/x-opml',
      dialogTitle: tr('rss.export_feeds'),
    );
  } catch (_) {
    target = null;
  }
  String saved;
  if (target == null) {
    try {
      saved = await rss.writeExport(filename, content);
    } catch (e) {
      if (context.mounted) {
        showAppSnack(context, trf('ui.could_not_write__arg_0', ['$e']));
      }
      return;
    }
  } else {
    // saveFile(bytes:) 已在各平台写入文件。Android 返回的是 content URI 的
    // 路径片段（如 /document/primary:Download/x.opml），用 dart:io 再写一次
    // 会抛 PathNotFoundException。
    saved = target.scheme == 'file' ? target.toFilePath() : target.path;
  }
  // 移动端如果拿到的是 content URI 路径片段，准备一份应用内副本用于分享。
  var sharePath = saved;
  if (AppPlatform.isMobile && !File(saved).existsSync()) {
    try {
      sharePath = await rss.writeExport(filename, content);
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

Future<void> _clearHistory(BuildContext context, RssController rss) async {
  final option = await showAdaptiveActionSheet<String>(
    context,
    title: tr('rss.clean_up_articles'),
    message: tr('rss.deletes_synced_articles_but_keeps_the_subscription'),
    actions: [
      AdaptiveSheetAction(value: '7', label: tr('ui.keep_the_last_7_days')),
      AdaptiveSheetAction(value: '30', label: tr('ui.keep_the_last_30_days')),
      AdaptiveSheetAction(
        value: 'all',
        label: tr('ui.clear_all'),
        destructive: true,
      ),
    ],
  );
  if (option == null) return;
  if (option != 'all') {
    final days = int.parse(option);
    final removed = await rss.clearHistory(
      before: DateTime.now().subtract(Duration(days: days)),
    );
    if (context.mounted) {
      showAppSnack(context, trf('ui.removed__arg_0__articles', [removed]));
    }
    return;
  }
  if (!context.mounted) return;
  final ok = await confirmAction(
    context,
    title: tr('ui.clear_all'),
    message: tr(
      'rss.deletes_every_saved_article_the_next_sync_fetches_them_again',
    ),
    destructive: true,
  );
  if (!ok) return;
  final removed = await rss.clearHistory();
  if (context.mounted) {
    showAppSnack(context, trf('ui.removed__arg_0__articles', [removed]));
  }
}

// ==================== 公共源池接口凭据 ====================

/// 设置页的统一入口：填写公共源池接口的服务地址与 AppKey / AppSecret。
/// 代码里不再内置凭据，未填写时推荐页请求会直接失败并回退本地精选。
Future<bool> showPubrssCredentialsDialog(BuildContext context) async {
  final viewKey = GlobalKey<_PubrssCredentialsViewState>();
  final saved = await showRssSheet<bool>(
    context: context,
    title: tr('rss.pool_api'),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          onPressed: () => viewKey.currentState?.copyFields(),
          icon: const Icon(Icons.content_copy, size: 20),
          tooltip: tr('rss.pool_copy'),
          visualDensity: VisualDensity.compact,
        ),
        IconButton(
          onPressed: () => viewKey.currentState?.pasteFields(),
          icon: const Icon(Icons.content_paste, size: 20),
          tooltip: tr('rss.pool_paste'),
          visualDensity: VisualDensity.compact,
        ),
      ],
    ),
    child: _PubrssCredentialsView(key: viewKey),
  );
  return saved ?? false;
}

class _PubrssCredentialsView extends StatefulWidget {
  const _PubrssCredentialsView({super.key});

  @override
  State<_PubrssCredentialsView> createState() => _PubrssCredentialsViewState();
}

class _PubrssCredentialsViewState extends State<_PubrssCredentialsView> {
  late final TextEditingController _base;
  late final TextEditingController _key;
  late final TextEditingController _secret;
  late String _env;
  bool _busy = false;
  bool _testing = false;
  ({bool ok, String message})? _testResult;

  @override
  void initState() {
    super.initState();
    final s = context.read<RssController>().settings;
    _env = s.pubrssEnv;
    _base = TextEditingController(text: s.activePubrss.baseUrl);
    _key = TextEditingController(text: s.activePubrss.appKey);
    _secret = TextEditingController(text: s.activePubrss.appSecret);
  }

  @override
  void dispose() {
    _base.dispose();
    _key.dispose();
    _secret.dispose();
    super.dispose();
  }

  /// 把当前输入框内容写进指定环境的字段。
  void _writeEnv(RssSettings s, String env) {
    final base = _base.text.trim();
    final key = _key.text.trim();
    final secret = _secret.text.trim();
    if (env == 'test') {
      s.testBaseUrl = base;
      s.testAppKey = key;
      s.testAppSecret = secret;
    } else {
      s.pubrssBaseUrl = base;
      s.appKey = key;
      s.appSecret = secret;
    }
  }

  /// 切换环境：先落盘当前输入框（避免未保存编辑丢失），再切换激活环境并加载对应参数。
  Future<void> _switchEnv(String next) async {
    if (_busy || next == _env) return;
    setState(() => _busy = true);
    final rss = context.read<RssController>();
    await rss.update((s) {
      _writeEnv(s, _env);
      s.pubrssEnv = next;
    });
    if (!mounted) return;
    final active = rss.settings.activePubrss;
    setState(() {
      _env = next;
      _testResult = null;
      _busy = false;
    });
    _base.text = active.baseUrl;
    _key.text = active.appKey;
    _secret.text = active.appSecret;
  }

  Future<void> _submit() async {
    if (_busy) return;
    setState(() => _busy = true);
    final rss = context.read<RssController>();
    await rss.update((s) {
      _writeEnv(s, _env);
      s.pubrssEnv = _env;
    });
    if (!mounted) return;
    Navigator.pop(context, true);
  }

  /// 用当前输入框的参数试连一次接口，不落盘，结果内联展示。
  Future<void> _testConnection() async {
    if (_busy || _testing) return;
    setState(() {
      _testing = true;
      _testResult = null;
    });
    try {
      final result = await PubrssClient(
        baseUrl: _base.text.trim(),
        appKey: _key.text.trim(),
        appSecret: _secret.text.trim(),
      ).fetchSources(page: 1, size: 1);
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testResult = (
          ok: true,
          message: trf('rss.pool_test_ok', ['${result.total ?? result.items.length}']),
        );
      });
    } catch (e) {
      if (!mounted) return;
      final msg = e is PubrssException ? e.message : '$e';
      setState(() {
        _testing = false;
        _testResult = (ok: false, message: trf('rss.pool_test_fail', [msg]));
      });
    }
  }

  /// 复制当前三项参数：按 服务地址 / AppKey / AppSecret 顺序用换行分隔。
  Future<void> copyFields() async {
    final text = [
      _base.text.trim(),
      _key.text.trim(),
      _secret.text.trim(),
    ].join('\n');
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    showAppSnack(context, tr('rss.pool_copied'));
  }

  /// 从剪贴板粘贴并覆盖三项参数，只改输入框、不自动落盘。
  Future<void> pasteFields() async {
    if (_busy) return;
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    if (!mounted) return;
    if (text.trim().isEmpty) {
      showAppSnack(context, tr('rss.pool_paste_empty'));
      return;
    }
    final lines = text.split('\n').map((e) => e.trim()).toList();
    setState(() {
      _base.text = lines.isNotEmpty ? lines[0] : '';
      _key.text = lines.length > 1 ? lines[1] : '';
      _secret.text = lines.length > 2 ? lines[2] : '';
      _testResult = null;
    });
    showAppSnack(context, tr('rss.pool_pasted'));
  }

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          tr('rss.pool_api_desc'),
          style: TextStyle(fontSize: 12, height: 1.5, color: c.muted),
        ),
        const SizedBox(height: 14),
        // 正式 / 测试分段切换：唯一决定当前编辑与生效的环境。
        Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: c.panel,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: c.border),
          ),
          child: Row(
            children: [
              Expanded(
                child: _EnvTab(
                  label: tr('rss.pool_env_prod'),
                  selected: _env == 'prod',
                  enabled: !_busy,
                  onTap: () => _switchEnv('prod'),
                ),
              ),
              Expanded(
                child: _EnvTab(
                  label: tr('rss.pool_env_test'),
                  selected: _env == 'test',
                  enabled: !_busy,
                  onTap: () => _switchEnv('test'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _base,
          autofocus: true,
          autocorrect: false,
          enableSuggestions: false,
          keyboardType: TextInputType.url,
          decoration: InputDecoration(
            labelText: tr('rss.pool_base_url'),
            hintText: 'https://www.dart.xin',
            hintStyle: TextStyle(color: c.faint),
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _key,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: tr('rss.app_key'),
            hintText: 'ak-...',
            hintStyle: TextStyle(color: c.faint),
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _secret,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: tr('rss.app_secret'),
            hintText: 'sk-...',
            hintStyle: TextStyle(color: c.faint),
          ),
          onSubmitted: (_) => _submit(),
        ),
        if (_testResult != null) ...[
          const SizedBox(height: 12),
          Text(
            _testResult!.message,
            style: TextStyle(
              fontSize: 12,
              height: 1.4,
              color: _testResult!.ok ? c.accent : c.danger,
            ),
          ),
        ],
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: (_busy || _testing) ? null : _testConnection,
                child: _testing
                    ? const SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(tr('rss.pool_test_connection')),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton(
                onPressed: _busy ? null : _submit,
                child: Text(tr('ui.save')),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// 正式 / 测试分段切换标签。
class _EnvTab extends StatelessWidget {
  final String label;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  const _EnvTab({
    required this.label,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    return Material(
      color: selected ? c.accent : Colors.transparent,
      borderRadius: BorderRadius.circular(7),
      child: InkWell(
        borderRadius: BorderRadius.circular(7),
        onTap: enabled ? onTap : null,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: selected ? c.onAccent : c.muted,
            ),
          ),
        ),
      ),
    );
  }
}
