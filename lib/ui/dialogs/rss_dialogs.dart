import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/i18n.dart';
import '../../core/rss_models.dart';
import '../../state/rss_controller.dart';
import '../adaptive.dart';
import '../theme.dart';
import 'dialogs.dart';

enum RssFeedAction { sync, readAll, info, moveToFolder, edit, pause, offline, clear, delete }

enum RssFolderAction { rename, members, delete }

enum RssArticleAction { star, unread, original, copy, share, delete }

enum RssMoreAction {
  newFolder,
  importOpml,
  importCsv,
  exportOpml,
  exportCsv,
  markAllRead,
  clearHistory,
  backup,
  settings,
}

/// 桌面用对话框、移动端用底部抽屉，承载资讯模块的二级表单。
Future<T?> showRssSheet<T>({
  required BuildContext context,
  String? title,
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
                if (title != null) ...[
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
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
                  if (title != null) ...[
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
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

Future<String?> showAddFeedSheet(BuildContext context, RssController rss) async {
  final title = await showRssSheet<String>(
    context: context,
    title: tr('rss.add_a_feed'),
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

  @override
  void dispose() {
    _url.dispose();
    _title.dispose();
    super.dispose();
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
      final message = widget.rss.error ?? tr('device.could_not_add_it_check_the_url');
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
          ),
          onSubmitted: (value) => _submit(value, _title.text),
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
        label: feed.syncEnabled ? tr('rss.pause_syncing') : tr('rss.resume_syncing'),
        icon: feed.syncEnabled ? Icons.pause_circle_outline : Icons.play_circle_outline,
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
        message: trf('rss.clear_saved_articles_from__arg_0__the_next_sync_refetches_them', [feed.title]),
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
  late final TextEditingController _title =
      TextEditingController(text: widget.feed.title);
  late final TextEditingController _url =
      TextEditingController(text: widget.feed.url);
  late final TextEditingController _site =
      TextEditingController(text: widget.feed.siteUrl);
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
          decoration: InputDecoration(labelText: tr('device.site_url_optional')),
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
              title: Text(feed.title, maxLines: 1, overflow: TextOverflow.ellipsis),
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
              title: Text(folder.name, maxLines: 1, overflow: TextOverflow.ellipsis),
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

/// 返回执行过的动作，详情页可据此决定是否退出。
Future<RssArticleAction?> showArticleMenu(
  BuildContext context,
  RssController rss,
  RssArticle article,
) async {
  final action = await showAdaptiveActionSheet<RssArticleAction>(
    context,
    title: article.title,
    actions: [
      AdaptiveSheetAction(
        value: RssArticleAction.star,
        label: article.isStarred ? tr('rss.unstar') : tr('rss.star'),
        icon: article.isStarred ? Icons.star : Icons.star_border,
      ),
      AdaptiveSheetAction(
        value: RssArticleAction.unread,
        label: tr('ui.mark_unread'),
        icon: Icons.mark_email_unread_outlined,
      ),
      AdaptiveSheetAction(
        value: RssArticleAction.copy,
        label: tr('ui.copy_link'),
        icon: Icons.copy,
      ),
      AdaptiveSheetAction(
        value: RssArticleAction.share,
        label: tr('share.share_2'),
        icon: Icons.share_outlined,
      ),
      AdaptiveSheetAction(
        value: RssArticleAction.original,
        label: tr('ui.open_in_browser_2'),
        icon: Icons.open_in_new,
      ),
      AdaptiveSheetAction(
        value: RssArticleAction.delete,
        label: tr('ui.delete'),
        icon: Icons.delete_outline,
        destructive: true,
      ),
    ],
  );
  if (action == null) return null;
  if (!context.mounted) return action;
  switch (action) {
    case RssArticleAction.star:
      await rss.toggleStar(article);
    case RssArticleAction.unread:
      await rss.setRead(article, read: false);
    case RssArticleAction.copy:
      await Clipboard.setData(
        ClipboardData(text: article.link.isEmpty ? article.title : article.link),
      );
    case RssArticleAction.share:
      await SharePlus.instance.share(
        ShareParams(
          text: article.link.isEmpty
              ? article.title
              : '${article.title}\n${article.link}',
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
    if (context.mounted) showAppSnack(context, tr('ui.no_source_link_available'));
    return;
  }
  await launchUrl(uri, mode: LaunchMode.externalApplication);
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
  String tags = '',
  String language = '',
  String feedType = '',
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => _FeedDetailsDialog(
      name: name,
      url: url,
      siteUrl: siteUrl,
      category: category,
      description: description,
      tags: tags,
      language: language,
      feedType: feedType,
    ),
  );
}

class _FeedDetailsDialog extends StatefulWidget {
  final String name;
  final String url;
  final String siteUrl;
  final String category;
  final String description;
  final String tags;
  final String language;
  final String feedType;

  const _FeedDetailsDialog({
    required this.name,
    required this.url,
    this.siteUrl = '',
    this.category = '',
    this.description = '',
    this.tags = '',
    this.language = '',
    this.feedType = '',
  });

  @override
  State<_FeedDetailsDialog> createState() => _FeedDetailsDialogState();
}

class _FeedDetailsDialogState extends State<_FeedDetailsDialog> {
  bool _busy = false;

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    showAppSnack(context, tr('ui.copied'));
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
        constraints: const BoxConstraints(maxWidth: 520),
        child: Material(
          color: c.panel,
          elevation: 8,
          shadowColor: Colors.black.withValues(alpha: 0.35),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: c.border),
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(22, 18, 22, 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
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
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.name,
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              color: c.text,
                            ),
                          ),
                          const SizedBox(height: 4),
                          if (widget.category.isNotEmpty)
                            Text(
                              category,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, color: c.faint),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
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
                if (description.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  SelectableText(
                    description,
                    style: TextStyle(fontSize: 13, height: 1.55, color: c.muted),
                  ),
                ],
                Divider(color: c.border, height: 30),
                _FeedInfoRow(
                  label: tr('rss.feed_url'),
                  value: widget.url,
                  onCopy: () => _copy(widget.url),
                ),
                if (widget.siteUrl.isNotEmpty)
                  _FeedInfoRow(
                    label: tr('rss.website'),
                    value: widget.siteUrl,
                    onCopy: () => _copy(widget.siteUrl),
                    onOpen: () => openInBrowser(context, widget.siteUrl),
                  ),
                if (widget.category.isNotEmpty)
                  _FeedInfoRow(
                    label: tr('rss.category'),
                    value: category,
                    onCopy: () => _copy(category),
                  ),
                if (widget.feedType.isNotEmpty)
                  _FeedInfoRow(
                    label: tr('rss.feed_type'),
                    value: _feedTypeLabel(widget.feedType),
                    onCopy: () => _copy(_feedTypeLabel(widget.feedType)),
                  ),
                if (widget.language.isNotEmpty)
                  _FeedInfoRow(
                    label: tr('rss.language'),
                    value: widget.language,
                    onCopy: () => _copy(widget.language),
                  ),
                if (widget.tags.isNotEmpty)
                  _FeedInfoRow(
                    label: tr('rss.tags'),
                    value: widget.tags,
                    onCopy: () => _copy(widget.tags),
                  ),
                const SizedBox(height: 16),
                Align(
                  alignment: Alignment.centerRight,
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (existing != null)
                        OutlinedButton.icon(
                          onPressed:
                              _busy ? null : () => _unsubscribe(rss, existing),
                          icon: _busy
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.check, size: 16),
                          label: Text(tr('rss.unsubscribe')),
                        )
                      else
                        FilledButton.icon(
                          onPressed: _busy ? null : () => _subscribe(rss),
                          icon: _busy
                              ? SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: c.onAccent,
                                  ),
                                )
                              : const Icon(Icons.add, size: 16),
                          label: Text(
                            _busy ? tr('rss.subscribing') : tr('rss.subscribe'),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 详情弹框里的信息行：标签 + 可选中复制的文本 + 复制/打开操作。
class _FeedInfoRow extends StatelessWidget {
  final String label;
  final String value;
  final VoidCallback? onCopy;
  final VoidCallback? onOpen;

  const _FeedInfoRow({
    required this.label,
    required this.value,
    this.onCopy,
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
              if (onCopy != null)
                _MiniIconButton(
                  tooltip: tr('ui.copy'),
                  icon: Icons.content_copy,
                  onPressed: onCopy!,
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

/// 「精选订阅源」页的说明弹框：规模数字一眼可见，要点替代整段说明文字。
Future<void> showCuratedIntroDialog(
  BuildContext context, {
  required String title,
  required int batchCount,
  int? poolTotal,
  String? body,
  bool offline = false,
  bool loading = false,
}) {
  return showRssSheet<void>(
    context: context,
    child: _CuratedIntroView(
      title: title,
      body: body,
      batchCount: batchCount,
      poolTotal: poolTotal,
      offline: offline,
      loading: loading,
    ),
  );
}

/// 头部 + 规模数字 + 三条要点；服务端若下发自定义正文，用它替换本地要点，
/// 避免同一段信息说两遍。
class _CuratedIntroView extends StatelessWidget {
  final String title;

  /// 服务端文案；为空时用本地要点。
  final String? body;
  final int batchCount;
  final int? poolTotal;
  final bool offline;
  final bool loading;

  const _CuratedIntroView({
    required this.title,
    required this.batchCount,
    required this.offline,
    required this.loading,
    this.body,
    this.poolTotal,
  });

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
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: _IntroStat(
                value: loading ? '—' : '$batchCount',
                label: tr('rss.intro_batch'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _IntroStat(
                value: offline
                    ? tr('rss.offline_fallback')
                    : (poolTotal == null ? '—' : '$poolTotal'),
                label: tr('rss.intro_pool'),
                color: offline ? c.danger : null,
                compact: offline,
              ),
            ),
          ],
        ),
        if (serverText.isNotEmpty) ...[
          const SizedBox(height: 16),
          SelectableText(
            serverText,
            style: TextStyle(fontSize: 13, height: 1.6, color: c.muted),
          ),
        ] else ...[
          const SizedBox(height: 12),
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
      ],
    );
  }
}

/// 规模数字卡：数值在上、标签在下，居中两行。
class _IntroStat extends StatelessWidget {
  final String value;
  final String label;
  final Color? color;

  /// 文案型数值（如「本地精选」）用更小字号，避免挤成两行。
  final bool compact;

  const _IntroStat({
    required this.value,
    required this.label,
    this.color,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      decoration: BoxDecoration(
        color: c.panel,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.border),
      ),
      child: Column(
        children: [
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: compact ? 15 : 20,
              fontWeight: FontWeight.w700,
              height: 1.15,
              color: color ?? c.text,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11.5, color: c.faint),
          ),
        ],
      ),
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
    actions: [
      AdaptiveSheetAction(
        value: RssMoreAction.newFolder,
        label: tr('rss.new_folder'),
        icon: Icons.create_new_folder_outlined,
      ),
      AdaptiveSheetAction(
        value: RssMoreAction.importOpml,
        label: tr('rss.import_opml'),
        icon: Icons.file_download_outlined,
      ),
      AdaptiveSheetAction(
        value: RssMoreAction.importCsv,
        label: tr('ui.import_csv'),
        icon: Icons.file_download_outlined,
      ),
      AdaptiveSheetAction(
        value: RssMoreAction.exportOpml,
        label: tr('rss.export_opml'),
        icon: Icons.file_upload_outlined,
      ),
      AdaptiveSheetAction(
        value: RssMoreAction.exportCsv,
        label: tr('ui.export_csv'),
        icon: Icons.file_upload_outlined,
      ),
      AdaptiveSheetAction(
        value: RssMoreAction.markAllRead,
        label: tr('ui.mark_everything_read'),
        icon: Icons.done_all,
      ),
      AdaptiveSheetAction(
        value: RssMoreAction.clearHistory,
        label: tr('rss.clean_up_articles'),
        icon: Icons.cleaning_services_outlined,
      ),
      AdaptiveSheetAction(
        value: RssMoreAction.backup,
        label: tr('rss.back_up_now'),
        icon: Icons.backup_outlined,
      ),
      AdaptiveSheetAction(
        value: RssMoreAction.settings,
        label: tr('rss.news_settings'),
        icon: Icons.tune,
      ),
    ],
  );
  if (action == null) return null;
  if (!context.mounted) return action;
  switch (action) {
    case RssMoreAction.newFolder:
      final name = await promptText(context, title: tr('rss.new_folder'), label: tr('ui.name'));
      if (name != null && name.isNotEmpty) await rss.createFolder(name);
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
        message: trf('ui.mark__arg_0__unread_articles_as_read', [rss.totalUnread]),
      );
      if (ok) await rss.markAllRead();
    case RssMoreAction.clearHistory:
      await _clearHistory(context, rss);
    case RssMoreAction.backup:
      await rss.backupNow();
      if (context.mounted) showAppSnack(context, tr('ui.backup_written_to_your_device'));
    case RssMoreAction.settings:
      break;
  }
  return action;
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
    if (context.mounted) showAppSnack(context, trf('ui.could_not_read_the_file__arg_0', ['$e']));
    return;
  }
  final (added, folders) =
      csv ? await rss.importCsv(text) : await rss.importOpml(text);
  if (!context.mounted) return;
  showAppSnack(context, trf('rss.added__arg_0__feeds_and__arg_1__folders', [added, folders]));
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
      if (context.mounted) showAppSnack(context, trf('ui.could_not_write__arg_0', ['$e']));
      return;
    }
  } else {
    // saveFile(bytes:) 已在各平台写入文件。Android 返回的是 content URI 的
    // 路径片段（如 /document/primary:Download/x.opml），用 dart:io 再写一次
    // 会抛 PathNotFoundException。
    saved = target.scheme == 'file' ? target.toFilePath() : target.path;
  }
  if (context.mounted) showAppSnack(context, '${tr('ui.exported_to')}$saved');
}

Future<void> _clearHistory(BuildContext context, RssController rss) async {
  final option = await showAdaptiveActionSheet<String>(
    context,
    title: tr('rss.clean_up_articles'),
    message: tr('rss.deletes_synced_articles_but_keeps_the_subscription'),
    actions: [
      AdaptiveSheetAction(value: '7', label: tr('ui.keep_the_last_7_days')),
      AdaptiveSheetAction(value: '30', label: tr('ui.keep_the_last_30_days')),
      AdaptiveSheetAction(value: 'all', label: tr('ui.clear_all'), destructive: true),
    ],
  );
  if (option == null) return;
  if (option != 'all') {
    final days = int.parse(option);
    final removed = await rss.clearHistory(
      before: DateTime.now().subtract(Duration(days: days)),
    );
    if (context.mounted) showAppSnack(context, trf('ui.removed__arg_0__articles', [removed]));
    return;
  }
  if (!context.mounted) return;
  final ok = await confirmAction(
    context,
    title: tr('ui.clear_all'),
    message: tr('rss.deletes_every_saved_article_the_next_sync_fetches_them_again'),
    destructive: true,
  );
  if (!ok) return;
  final removed = await rss.clearHistory();
  if (context.mounted) showAppSnack(context, trf('ui.removed__arg_0__articles', [removed]));
}

// ==================== 公共源池接口凭据 ====================

/// 设置页的统一入口：填写公共源池接口的 AppKey / AppSecret。
/// 代码里不再内置凭据，未填写时推荐页请求会直接失败并回退本地精选。
Future<bool> showPubrssCredentialsDialog(BuildContext context) async {
  final saved = await showRssSheet<bool>(
    context: context,
    title: tr('rss.pool_api'),
    child: const _PubrssCredentialsView(),
  );
  return saved ?? false;
}

class _PubrssCredentialsView extends StatefulWidget {
  const _PubrssCredentialsView();

  @override
  State<_PubrssCredentialsView> createState() => _PubrssCredentialsViewState();
}

class _PubrssCredentialsViewState extends State<_PubrssCredentialsView> {
  late final TextEditingController _key;
  late final TextEditingController _secret;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final settings = context.read<RssController>().settings;
    _key = TextEditingController(text: settings.appKey);
    _secret = TextEditingController(text: settings.appSecret);
  }

  @override
  void dispose() {
    _key.dispose();
    _secret.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    setState(() => _busy = true);
    final rss = context.read<RssController>();
    await rss.update((s) {
      s.appKey = _key.text.trim();
      s.appSecret = _secret.text.trim();
    });
    if (!mounted) return;
    Navigator.pop(context, true);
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
        TextField(
          controller: _key,
          autofocus: true,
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
        const SizedBox(height: 18),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: Text(tr('ui.save')),
        ),
      ],
    );
  }
}
