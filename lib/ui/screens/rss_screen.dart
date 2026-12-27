import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/i18n.dart';
import '../../core/rss_models.dart';
import '../../state/rss_controller.dart';
import '../adaptive.dart';
import '../dialogs/dialogs.dart';
import '../dialogs/rss_dialogs.dart';
import '../navigation.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/rss_cards.dart';

/// 资讯页标题弹框里除筛选范围外的额外动作。
enum _ScopeMenuAction { feeds }

/// 资讯标签页：只负责阅读信息流。
/// 订阅源管理拆到「订阅源」页，收藏回看拆到「收藏」页。
class RssScreen extends StatefulWidget {
  const RssScreen({super.key});

  @override
  State<RssScreen> createState() => _RssScreenState();
}

class _RssScreenState extends State<RssScreen> {
  final ScrollController _scroller = ScrollController();
  final TextEditingController _search = TextEditingController();
  bool _searching = false;

  /// 待提示的控制器错误；避免在 build 阶段清理错误触发再次通知。
  String? _pendingError;

  @override
  void initState() {
    super.initState();
    _scroller.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scroller
      ..removeListener(_onScroll)
      ..dispose();
    _search.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroller.hasClients) return;
    final position = _scroller.position;
    if (position.pixels >= position.maxScrollExtent - 320) {
      context.read<RssController>().loadMore();
    }
  }

  void _exitSearch(RssController rss) {
    setState(() => _searching = false);
    _search.clear();
    rss.openScope(RssScope.all);
  }

  Future<void> _openArticle(RssController rss, RssArticle article) async {
    if (article.id == null) return;
    if (rss.settings.markReadOnOpen && !article.isRead) {
      await rss.setRead(article, read: true);
    }
    if (!mounted) return;
    await openRssReader(context, article);
  }

  Future<void> _more(RssController rss) async {
    final action = await showRssMoreMenu(context, rss);
    if (!mounted) return;
    switch (action) {
      case RssMoreAction.settings:
        openSettingsScreen(context);
      case RssMoreAction.feeds:
        openFeedsScreen(context);
      default:
        break;
    }
  }

  Future<void> _pickScope(RssController rss) async {
    final selected = await showAdaptiveActionSheet<Object>(
      context,
      title: tr('rss.news'),
      actions: [
        AdaptiveSheetAction<Object>(
          value: RssScope.all,
          label: tr('ui.all'),
          icon: rss.scope == RssScope.all
              ? Icons.check
              : Icons.all_inclusive,
        ),
        AdaptiveSheetAction<Object>(
          value: RssScope.unread,
          label: rss.totalUnread > 0
              ? '${tr('ui.to_read')} · ${rss.totalUnread > 99 ? '99+' : rss.totalUnread}'
              : tr('ui.to_read'),
          icon: rss.scope == RssScope.unread ? Icons.check : Icons.done_all,
        ),
        AdaptiveSheetAction<Object>(
          value: _ScopeMenuAction.feeds,
          label: tr('rss.my_feeds'),
          icon: Icons.rss_feed_outlined,
          section: tr('rss.tools_group_subscriptions'),
        ),
      ],
    );
    if (selected == null || !mounted) return;
    if (selected is RssScope) {
      await rss.openScope(selected);
    } else if (selected == _ScopeMenuAction.feeds) {
      await openFeedsScreen(context);
    }
  }

  /// 主动刷新当前范围：单源/文件夹只同步自身，全部/待读等维持全量。
  /// 同步完成后列表重载并回到顶部；已暂停或正在同步时给出轻提示。
  Future<void> _refresh(RssController rss) async {
    final outcome = await rss.refreshCurrentScope();
    if (!mounted) return;
    switch (outcome) {
      case RssRefreshOutcome.busy:
        showAppSnack(context, tr('rss.sync_in_progress'));
      case RssRefreshOutcome.paused:
        showAppSnack(context, tr(_pausedMessageKey(rss.scope)));
      case RssRefreshOutcome.refreshed:
        if (_scroller.hasClients) _scroller.jumpTo(0);
      case RssRefreshOutcome.empty:
        break;
    }
  }

  String _pausedMessageKey(RssScope scope) {
    switch (scope) {
      case RssScope.feed:
        return 'rss.sync_paused_feed';
      case RssScope.folder:
        return 'rss.sync_paused_folder';
      default:
        return 'rss.sync_paused_all';
    }
  }

  @override
  Widget build(BuildContext context) {
    final rss = context.watch<RssController>();
    final inSubScope =
        rss.scope == RssScope.feed ||
        rss.scope == RssScope.folder ||
        rss.scope == RssScope.search;
    final scopeLabel = rss.scope == RssScope.unread
        ? rss.totalUnread > 0
            ? '${tr('ui.to_read')} · ${rss.totalUnread > 99 ? '99+' : rss.totalUnread}'
            : tr('ui.to_read')
        : tr('ui.all');

    return Scaffold(
      appBar: DeerAppBar(
        automaticallyImplyLeading: false,
        leading: inSubScope
            ? IconButton(
                tooltip: tr('ui.back_2'),
                onPressed: () =>
                    _searching ? _exitSearch(rss) : rss.openScope(RssScope.all),
                icon: Icon(adaptiveBackIcon, size: 21),
              )
            : null,
        title: inSubScope
            ? Text(
                rss.scopeTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              )
            : FilterTitle(
                title: tr('rss.news'),
                value: scopeLabel,
                onTap: () => _pickScope(rss),
                buttonKey: const ValueKey('news-scope-filter'),
              ),
        actions: [
          IconAction(
            icon: _searching ? Icons.close : Icons.search,
            tooltip: _searching
                ? tr('system.close_search')
                : tr('rss.search_saved_articles'),
            onPressed: () => _searching
                ? _exitSearch(rss)
                : setState(() => _searching = true),
          ),
          // 刷新入口：桌面端用顶栏按钮（鼠标拖拽默认不触发下拉刷新），
          // 移动端靠列表下拉刷新（空状态另有「立即同步」按钮）。
          if (AppPlatform.isDesktop)
            IconAction(
              icon: rss.syncing ? Icons.sync : Icons.refresh,
              tooltip: tr(
                rss.scope == RssScope.feed || rss.scope == RssScope.folder
                    ? 'rss.sync_current_scope'
                    : 'rss.sync_all_feeds',
              ),
              onPressed: rss.syncing ? null : () => _refresh(rss),
            ),
          IconAction(
            icon: Icons.more_horiz,
            tooltip: tr('ui.more'),
            onPressed: () => _more(rss),
          ),
          const SizedBox(width: 4),
        ],
        bottom: _searching
            ? PreferredSize(
                preferredSize: const Size.fromHeight(72),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: TextField(
                    controller: _search,
                    autofocus: true,
                    decoration: InputDecoration(
                      hintText: tr('ui.search_titles_and_text'),
                      prefixIcon: const Icon(Icons.search, size: 19),
                      isDense: true,
                      suffixIcon: IconButton(
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: () => rss.openScope(RssScope.all),
                      ),
                    ),
                    onSubmitted: (value) {
                      if (value.trim().isEmpty) return;
                      rss.search(value);
                    },
                  ),
                ),
              )
            : null,
      ),
      body: _ConstrainedColumn(child: _buildStream(rss)),
    );
  }

  Widget _buildStream(RssController rss) {
    final error = rss.error;
    if (error != null && error != _pendingError) {
      _pendingError = error;
      // 清理错误会 notifyListeners，必须等本帧构建结束再做；
      // 在 build 中调用会让 Provider 在构建期间标脏，release 下可能丢失后续重建。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_pendingError == error) _pendingError = null;
        final controller = context.read<RssController>();
        if (controller.error != error) return;
        controller.clearError();
        showAppSnack(context, error);
      });
    }
    if (rss.articles.isEmpty) {
      return rss.loading
          ? const Center(child: CircularProgressIndicator())
          : _EmptyByScope(rss: rss, onRefresh: () => _refresh(rss));
    }
    return RefreshIndicator(
      onRefresh: () => _refresh(rss),
      child: CustomScrollView(
        controller: _scroller,
        slivers: [
          const SliverPadding(padding: EdgeInsets.only(top: 10)),
          const SliverPadding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 4),
            sliver: SliverToBoxAdapter(child: SyncBanner()),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            sliver: SliverList(
              delegate: SliverChildBuilderDelegate((context, index) {
                final article = rss.articles[index];
                FeedSource? feed;
                for (final f in rss.feeds) {
                  if (f.id == article.feedId) {
                    feed = f;
                    break;
                  }
                }
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: ArticleFlowCard(
                    article: article,
                    feed: feed,
                    showImage: rss.settings.showImages,
                    onTap: () => _openArticle(rss, article),
                    onLongPress: () => showArticleMenu(context, rss, article),
                  ),
                );
              }, childCount: rss.articles.length),
            ),
          ),
          SliverToBoxAdapter(child: _streamFooter(rss: rss)),
        ],
      ),
    );
  }

  Widget _streamFooter({required RssController rss}) {
    final c = appColors(context);
    return SizedBox(
      height: 92,
      child: Center(
        child: rss.loading
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : (rss.hasMore
                  ? TextButton(
                      onPressed: () => rss.loadMore(),
                      child: Text(tr('ui.load_more')),
                    )
                  : Text(
                      tr('ui.that_s_everything'),
                      style: TextStyle(fontSize: 12, color: c.faint),
                    )),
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

class _EmptyByScope extends StatelessWidget {
  final RssController rss;
  final Future<void> Function() onRefresh;

  const _EmptyByScope({required this.rss, required this.onRefresh});

  @override
  Widget build(BuildContext context) {
    if (rss.feeds.isEmpty) {
      return EmptyState(
        icon: Icons.rss_feed_outlined,
        title: tr('rss.no_feeds_yet'),
        message: tr(
          'rss.add_an_rss_or_atom_url_everything_stays_on_this_device',
        ),
        action: OutlinedButton.icon(
          onPressed: () => openFeedsScreen(context),
          icon: const Icon(Icons.rss_feed_outlined),
          label: Text(tr('rss.my_feeds')),
        ),
      );
    }
    switch (rss.scope) {
      case RssScope.unread:
        return EmptyState(
          icon: Icons.done_all,
          title: tr('ui.all_read'),
          message: tr('rss.sync_again_to_pick_up_new_articles'),
          action: OutlinedButton.icon(
            onPressed: () => onRefresh(),
            icon: const Icon(Icons.refresh, size: 18),
            label: Text(tr('rss.sync_now')),
          ),
        );
      case RssScope.starred:
        return EmptyState(
          icon: Icons.star_border,
          title: tr('rss.nothing_starred'),
          message: tr(
            'rss.long_press_an_article_and_choose_star_to_keep_it_here',
          ),
        );
      case RssScope.search:
        return EmptyState(
          icon: Icons.search_off,
          title: tr('ui.nothing_found'),
          message: tr('rss.search_covers_articles_already_on_this_device'),
        );
      case RssScope.feed:
      case RssScope.folder:
        return EmptyState(
          icon: Icons.article_outlined,
          title: tr('rss.nothing_here_yet'),
          message: tr('ui.pull_to_refresh_or_use_the_refresh_button_above'),
          action: FilledButton.icon(
            onPressed: () => onRefresh(),
            icon: const Icon(Icons.refresh),
            label: Text(tr('rss.sync_now')),
          ),
        );
      case RssScope.all:
        return EmptyState(
          icon: Icons.article_outlined,
          title: tr('rss.no_articles_yet'),
          message: tr(
            'rss.use_refresh_above_or_long_press_a_feed_card_to_sync_it_alone',
          ),
          action: FilledButton.icon(
            onPressed: () => onRefresh(),
            icon: const Icon(Icons.refresh),
            label: Text(tr('rss.sync_now')),
          ),
        );
    }
  }
}
