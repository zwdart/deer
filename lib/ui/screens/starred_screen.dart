import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/i18n.dart';
import '../../core/rss_models.dart';
import '../../state/chat_controller.dart';
import '../../state/home_view_model.dart';
import '../../state/rss_controller.dart';
import '../adaptive.dart';
import '../dialogs/about_dialog.dart';
import '../dialogs/rss_dialogs.dart';
import '../navigation.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/rss_cards.dart';

/// 「收藏」：复用现有星标数据，不新增字段。
/// 使用独立列表，避免与资讯页共享 scope 导致切换入口时互相污染。
class StarredScreen extends StatefulWidget {
  const StarredScreen({super.key});

  @override
  State<StarredScreen> createState() => _StarredScreenState();
}

class _StarredScreenState extends State<StarredScreen> {
  HomeViewModel? _home;
  List<RssArticle> _all = const [];
  int? _feedId;
  bool _loading = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final home = context.read<HomeViewModel>();
    if (identical(home, _home)) return;
    _home?.savedRequests.removeListener(_onRequested);
    _home = home;
    home.savedRequests.addListener(_onRequested);
    _load();
  }

  @override
  void dispose() {
    _home?.savedRequests.removeListener(_onRequested);
    super.dispose();
  }

  void _onRequested() => _load();

  Future<void> _load() async {
    if (!mounted) return;
    setState(() => _loading = true);
    final rss = context.read<RssController>();
    final items = await rss.loadStarredArticles();
    if (!mounted) return;
    setState(() {
      _all = items;
      // 取消收藏后当前来源可能已经没有文章，回落到「全部」。
      if (_feedId != null && !items.any((a) => a.feedId == _feedId)) {
        _feedId = null;
      }
      _loading = false;
    });
  }

  List<RssArticle> get _visible =>
      _feedId == null ? _all : _all.where((a) => a.feedId == _feedId).toList();

  /// 只把确实有收藏文章的订阅源列为筛选项，避免一长串空来源。
  List<FeedSource> _feedsWithStarred(RssController rss) {
    final used = <int>{for (final a in _all) a.feedId};
    return [
      for (final feed in rss.feeds)
        if (feed.id != null && used.contains(feed.id)) feed,
    ];
  }

  Map<int, int> _starredCounts() {
    final counts = <int, int>{};
    for (final article in _all) {
      final id = article.feedId;
      counts[id] = (counts[id] ?? 0) + 1;
    }
    return counts;
  }

  FeedSource? _selectedFeed(List<FeedSource> feeds) {
    for (final feed in feeds) {
      if (feed.id == _feedId) return feed;
    }
    return null;
  }

  Future<void> _pickFeedFilter(List<FeedSource> feeds) async {
    final counts = _starredCounts();
    // -1 表示「全部」，因为 null 已被 showAdaptiveActionSheet 用作取消。
    final selected = await showAdaptiveActionSheet<int>(
      context,
      title: tr('rss.feed'),
      actions: [
        AdaptiveSheetAction(
          value: -1,
          label: '${tr('ui.all')} · ${_all.length}',
          icon: _feedId == null ? Icons.check : Icons.all_inclusive,
        ),
        for (final feed in feeds)
          AdaptiveSheetAction(
            value: feed.id!,
            label: '${feed.title} · ${counts[feed.id] ?? 0}',
            icon: _feedId == feed.id ? Icons.check : Icons.rss_feed_outlined,
          ),
      ],
    );
    if (selected == null || !mounted) return;
    setState(() => _feedId = selected == -1 ? null : selected);
  }

  FeedSource? _feedOf(RssController rss, RssArticle article) {
    for (final feed in rss.feeds) {
      if (feed.id == article.feedId) return feed;
    }
    return null;
  }

  Future<void> _openArticle(
    RssController rss,
    RssArticle article,
    List<RssArticle> articles,
  ) async {
    if (article.id == null) return;
    if (rss.settings.markReadOnOpen && !article.isRead) {
      await rss.setRead(article, read: true);
    }
    if (!mounted) return;
    await openRssReader(context, article, articles: articles);
    if (!mounted) return;
    await _load();
  }

  Future<void> _articleMenu(RssController rss, RssArticle article) async {
    final action = await showArticleMenu(context, rss, article);
    if (action != null && mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final rss = context.watch<RssController>();
    final c = appColors(context);
    final visible = _visible;
    final feeds = _feedsWithStarred(rss);
    final selectedFeed = _selectedFeed(feeds);

    return Scaffold(
      appBar: DeerAppBar(
        automaticallyImplyLeading: false,
        title: FilterTitle(
          title: tr('rss.saved'),
          value: selectedFeed?.title ?? tr('ui.all'),
          onTap: () => _pickFeedFilter(feeds),
          buttonKey: const ValueKey('starred-filter'),
        ),
        actions: [
          // 移动端已有下拉刷新，右上角换成与「我的」页一致的关于入口；桌面端保留刷新。
          if (AppPlatform.isDesktop)
            IconAction(
              icon: Icons.refresh,
              tooltip: tr('rss.sync_now'),
              onPressed: _load,
            )
          else
            IconAction(
              icon: Icons.info_outline,
              tooltip: tr('system.about_deer'),
              onPressed: () => showAboutDeerDialog(
                context,
                version: context.read<ChatController>().version,
              ),
            ),
          const SizedBox(width: 4),
        ],
      ),
      body: _ConstrainedColumn(
        child: RefreshIndicator(
          onRefresh: _load,
          child: CustomScrollView(
            slivers: [
              const SliverPadding(padding: EdgeInsets.only(top: 10)),
              if (_loading && _all.isEmpty)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.only(top: 80),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                )
              else if (visible.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 72),
                    child: EmptyState(
                      icon: Icons.star_border,
                      title: tr('rss.nothing_starred'),
                      message: tr(
                        'rss.long_press_an_article_and_choose_star_to_keep_it_here',
                      ),
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate((context, index) {
                      final article = visible[index];
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: ArticleFlowCard(
                          article: article,
                          feed: _feedOf(rss, article),
                          showImage: rss.settings.showImages,
                          onTap: () => _openArticle(rss, article, visible),
                          onLongPress: () => _articleMenu(rss, article),
                        ),
                      );
                    }, childCount: visible.length),
                  ),
                ),
              if (visible.isNotEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 24),
                    child: Text(
                      trf('ui.arg_0__items', [visible.length]),
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 11.5, color: c.faint),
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
