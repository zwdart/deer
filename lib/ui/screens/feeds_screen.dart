import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/i18n.dart';
import '../../core/rss_models.dart';
import '../../state/home_view_model.dart';
import '../../state/rss_controller.dart';
import '../adaptive.dart';
import '../dialogs/dialogs.dart';
import '../dialogs/rss_dialogs.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/rss_cards.dart';

/// 独立的订阅源管理页：文件夹、订阅卡片、批量整理与导入导出。
/// 资讯页只负责阅读，这里集中处理「我的订阅」。
class FeedsScreen extends StatefulWidget {
  const FeedsScreen({super.key});

  @override
  State<FeedsScreen> createState() => _FeedsScreenState();
}

class _FeedsScreenState extends State<FeedsScreen> {
  bool _selecting = false;
  final Set<int> _selectedFeedIds = {};

  Future<void> _more(RssController rss) async {
    await showFeedLibraryMenu(context, rss);
  }

  /// 点卡片回到资讯页并只看该范围；本页是入栈页面，先退回主框架。
  void _viewScope(
    RssController rss,
    RssScope next, {
    int? feedId,
    int? folderId,
  }) {
    context.read<HomeViewModel>().select(0);
    rss.openScope(next, feedId: feedId, folderId: folderId);
    Navigator.of(context).maybePop();
  }

  Future<void> _newFolder(RssController rss) async {
    final name = await promptText(
      context,
      title: tr('rss.new_folder'),
      label: tr('ui.name'),
    );
    if (name == null || name.isEmpty || !mounted) return;
    final folder = await rss.createFolder(name);
    if (folder == null && mounted) {
      final message = rss.error ?? tr('rss.folder_name_exists');
      rss.clearError();
      showAppSnack(context, message);
    }
  }

  void _enterSelection(FeedSource feed) {
    final id = feed.id;
    if (id == null) return;
    setState(() {
      _selecting = true;
      _selectedFeedIds.add(id);
    });
  }

  void _toggleSelected(FeedSource feed) {
    final id = feed.id;
    if (id == null) return;
    setState(() {
      if (!_selectedFeedIds.remove(id)) _selectedFeedIds.add(id);
    });
  }

  void _exitSelection() {
    setState(() {
      _selecting = false;
      _selectedFeedIds.clear();
    });
  }

  Future<void> _moveSelectedFeeds(RssController rss) async {
    final ids = {..._selectedFeedIds};
    if (ids.isEmpty) return;
    final folder = await showMoveToFolderSheet(context, rss);
    final folderId = folder?.id;
    if (folder == null || folderId == null || !mounted) return;
    await rss.moveFeedsToFolder(ids, folderId);
    if (!mounted) return;
    setState(() {
      _selecting = false;
      _selectedFeedIds.clear();
    });
    showAppSnack(
      context,
      trf('rss.moved__arg_0__feeds_to__arg_1', [ids.length, folder.name]),
    );
  }

  Future<void> _markSelectedFeedsRead(RssController rss) async {
    final ids = {..._selectedFeedIds};
    if (ids.isEmpty) return;
    final unread = rss.feeds
        .where((f) => f.id != null && ids.contains(f.id))
        .fold<int>(0, (sum, f) => sum + f.unreadCount);
    final ok = await confirmAction(
      context,
      title: tr('ui.mark_read'),
      message: trf('ui.mark__arg_0__unread_articles_as_read', [unread]),
    );
    if (!ok || !mounted) return;
    await rss.markFeedsRead(ids);
    if (!mounted) return;
    setState(() {
      _selecting = false;
      _selectedFeedIds.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final rss = context.watch<RssController>();
    final c = appColors(context);
    final folders = rss.folders;
    // 暂停同步的源排在最后，让常用订阅始终在前面。
    final feeds = [
      ...rss.feeds.where((f) => f.syncEnabled),
      ...rss.feeds.where((f) => !f.syncEnabled),
    ];

    return Scaffold(
      appBar: DeerAppBar(
        title: Text(
          tr('rss.my_feeds'),
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        actions: [
          IconAction(
            icon: Icons.add,
            tooltip: tr('rss.add_a_feed'),
            onPressed: () => showAddFeedSheet(context, rss),
          ),
          IconAction(
            icon: rss.syncing ? Icons.sync : Icons.refresh,
            tooltip: tr('rss.sync_all_feeds'),
            onPressed: rss.syncing ? null : () => rss.syncAll(),
          ),
          IconAction(
            icon: Icons.more_horiz,
            tooltip: tr('ui.more'),
            onPressed: () => _more(rss),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: _ConstrainedColumn(
        child: RefreshIndicator(
          onRefresh: () => rss.syncAll(),
          child: CustomScrollView(
            slivers: [
              const SliverToBoxAdapter(child: SizedBox(height: 8)),
              const SliverPadding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 0),
                sliver: SliverToBoxAdapter(child: SyncBanner()),
              ),
              if (folders.isNotEmpty) ...[
                SliverToBoxAdapter(
                  child: _SectionHeader(
                    title: tr('rss.folders'),
                    trailing: TextButton.icon(
                      onPressed: () => _newFolder(rss),
                      icon: const Icon(Icons.add, size: 17),
                      label: Text(tr('ui.new')),
                    ),
                  ),
                ),
                _cardsGrid(
                  count: folders.length,
                  builder: (context, index) => FolderCard(
                    folder: folders[index],
                    onTap: () => _viewScope(
                      rss,
                      RssScope.folder,
                      folderId: folders[index].id,
                    ),
                    onMenu: () => showFolderMenu(context, rss, folders[index]),
                  ),
                ),
              ],
              SliverToBoxAdapter(
                child: _SectionHeader(
                  title: _selecting
                      ? trf('rss.arg_0__selected', [_selectedFeedIds.length])
                      : tr('rss.feed'),
                  trailing: _selecting
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (AppPlatform.isDesktop)
                              TextButton.icon(
                                onPressed: _selectedFeedIds.isEmpty
                                    ? null
                                    : () => _markSelectedFeedsRead(rss),
                                icon: const Icon(Icons.done_all, size: 17),
                                label: Text(tr('ui.mark_read')),
                              )
                            else
                              IconButton(
                                tooltip: tr('ui.mark_read'),
                                onPressed: _selectedFeedIds.isEmpty
                                    ? null
                                    : () => _markSelectedFeedsRead(rss),
                                icon: const Icon(Icons.done_all, size: 19),
                                visualDensity: VisualDensity.compact,
                                color: c.muted,
                              ),
                            TextButton.icon(
                              onPressed: _selectedFeedIds.isEmpty
                                  ? null
                                  : () => _moveSelectedFeeds(rss),
                              icon: const Icon(
                                Icons.drive_file_move_outlined,
                                size: 17,
                              ),
                              label: Text(tr('rss.move_to_folder')),
                            ),
                            IconButton(
                              tooltip: tr('ui.cancel'),
                              onPressed: _exitSelection,
                              icon: const Icon(Icons.close, size: 19),
                              visualDensity: VisualDensity.compact,
                              color: c.muted,
                            ),
                          ],
                        )
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              trf('ui.arg_0__items', [feeds.length]),
                              style: TextStyle(fontSize: 11.5, color: c.faint),
                            ),
                            if (feeds.isNotEmpty)
                              IconButton(
                                tooltip: tr('rss.select_feeds'),
                                onPressed: () =>
                                    setState(() => _selecting = true),
                                icon: const Icon(Icons.checklist, size: 18),
                                visualDensity: VisualDensity.compact,
                                color: c.muted,
                              ),
                            // 移动端操作栏空间有限：同步按钮在 AppBar 和下拉刷新里都有，
                            // 这里只保留图标化的「新建文件夹」，避免窄屏溢出。
                            if (folders.isEmpty)
                              IconButton(
                                tooltip: tr('rss.new_folder'),
                                onPressed: () => _newFolder(rss),
                                icon: const Icon(
                                  Icons.create_new_folder_outlined,
                                  size: 18,
                                ),
                                visualDensity: VisualDensity.compact,
                                color: c.muted,
                              ),
                            if (AppPlatform.isDesktop)
                              TextButton(
                                onPressed: () => rss.syncAll(),
                                child: Text(tr('rss.sync_all')),
                              ),
                          ],
                        ),
                ),
              ),
              _cardsGrid(
                count: feeds.length + 1,
                builder: (context, index) {
                  if (index == feeds.length) return const _AddFeedTile();
                  final feed = feeds[index];
                  return SubscriptionCard(
                    feed: feed,
                    selecting: _selecting,
                    selected:
                        feed.id != null && _selectedFeedIds.contains(feed.id),
                    onLongPress: _selecting
                        ? null
                        : () => _enterSelection(feed),
                    onTap: () {
                      if (_selecting) {
                        _toggleSelected(feed);
                      } else {
                        _viewScope(rss, RssScope.feed, feedId: feed.id);
                      }
                    },
                    onMenu: () => showFeedMenu(context, rss, feed),
                  );
                },
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 96)),
            ],
          ),
        ),
      ),
    );
  }

  SliverPadding _cardsGrid({
    required int count,
    required Widget Function(BuildContext context, int index) builder,
  }) {
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      sliver: SliverGrid(
        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: MediaQuery.sizeOf(context).width < 480
              ? 400
              : 300,
          mainAxisExtent: 116,
          crossAxisSpacing: 12,
          mainAxisSpacing: 12,
        ),
        delegate: SliverChildBuilderDelegate(builder, childCount: count),
      ),
    );
  }
}

/// 桌面端限制列宽，移动端铺满。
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

class _SectionHeader extends StatelessWidget {
  final String title;
  final Widget? trailing;

  const _SectionHeader({required this.title, this.trailing});

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 10, 6),
      child: Row(
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: c.text,
            ),
          ),
          const Spacer(),
          ?trailing,
        ],
      ),
    );
  }
}

class _AddFeedTile extends StatelessWidget {
  const _AddFeedTile();

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    final rss = context.read<RssController>();
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () => showAddFeedSheet(context, rss),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: c.border),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.add_circle_outline, size: 22, color: c.accent),
              const SizedBox(height: 8),
              Text(
                tr('rss.add_a_feed'),
                style: TextStyle(fontSize: 12.5, color: c.muted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
