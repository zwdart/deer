import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/i18n.dart';
import '../../core/rss_models.dart';
import '../../rss/pubrss_client.dart';
import '../../state/discovery_feed_state.dart';
import '../../state/rss_controller.dart';
import '../adaptive.dart';
import '../dialogs/dialogs.dart';
import '../dialogs/rss_dialogs.dart'
    show scanFeedFromQr, showCuratedIntroDialog, showFeedDetailsDialog;
import '../theme.dart';
import '../widgets/common.dart';

/// 「推荐」菜单：优先从服务端公共池拉一批 RSS/Atom 订阅源，离线时用本地精选兜底。
/// 顶部介绍信息改为 AppBar 上的「说明」按钮点击弹框，不再常驻。
class RecommendedFeedsScreen extends StatefulWidget {
  /// 测试可注入预配置的客户端；不传时按当前设置里的服务地址与凭据新建。
  final PubrssClient? client;

  const RecommendedFeedsScreen({super.key, this.client});

  @override
  State<RecommendedFeedsScreen> createState() => _RecommendedFeedsScreenState();
}

class _RecommendedFeedsScreenState extends State<RecommendedFeedsScreen> {
  final Set<String> _busy = {};

  /// 查询状态机：全部 / 分类 / 搜索统一为一次 [PubrssQuery]，
  /// 分类标签来自服务端分面，切换分类不会塌陷。
  final DiscoveryFeedState _feed = DiscoveryFeedState();

  // 搜索：展开后 350ms 防抖请求服务端 q；空词时回到当前分类的全部。
  bool _searching = false;
  final TextEditingController _search = TextEditingController();
  Timer? _searchDebounce;

  // 接口可选返回的介绍文案；为 null 时 _showIntro() fallback 到本地 i18n。
  String? _introTitle;
  String? _introBody;

  bool _subscribed(RssController rss, RecommendedFeed feed) =>
      _existingFeed(rss, feed) != null;

  Future<void> _subscribe(RssController rss, RecommendedFeed feed) async {
    if (_busy.contains(feed.url) || _subscribed(rss, feed)) return;
    setState(() => _busy.add(feed.url));
    final result = await rss.addFeed(feed.url, title: feed.name);
    if (!mounted) return;
    setState(() => _busy.remove(feed.url));
    if (result == null) {
      final message = rss.error ?? tr('device.could_not_add_it_check_the_url');
      rss.clearError();
      showAppSnack(context, message);
    } else {
      showAppSnack(context, trf('rss.subscribed_to__arg_0', [feed.name]));
    }
  }

  /// 点击卡片（订阅按钮以外的区域）：打开详情弹框，订阅/退订都在弹框里操作。
  Future<void> _openDetails(RecommendedFeed feed) {
    return showRecommendedFeedDialog(context, feed);
  }

  @override
  void initState() {
    super.initState();
    _fetch(_feed.query);
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  /// 按给定查询发一次请求。[append] 由调用方在变更状态机后决定：
  /// 换分类 / 搜索 / 重试都是替换，只有「加载更多」追加。
  Future<void> _fetch(PubrssQuery target, {bool append = false}) async {
    try {
      final settings = context.read<RssController>().settings;
      final env = settings.activePubrss;
      final client = widget.client ??
          PubrssClient(
            appKey: env.appKey,
            appSecret: env.appSecret,
            baseUrl: env.baseUrl,
          );
      final result = await client.fetchSources(
        search: target.search.isEmpty ? null : target.search,
        category: target.category.isEmpty ? null : target.category,
        page: target.page,
        size: target.size,
      );
      if (!mounted) return;
      setState(() {
        _feed.applySuccess(result, forQuery: target, append: append);
        if (result.introTitle != null) _introTitle = result.introTitle;
        if (result.introBody != null) _introBody = result.introBody;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _feed.applyFailure(
          forQuery: target,
          append: append,
          catalog: RssController.recommended,
        );
      });
    }
  }

  Future<void> _pickCategory() async {
    // 用空串代表「全部」，避免 null 与弹框取消冲突。
    final selected = await showAdaptiveActionSheet<String>(
      context,
      title: tr('rss.category'),
      actions: [
        AdaptiveSheetAction(
          value: '',
          label: tr('ui.all'),
          icon: _feed.query.category.isEmpty
              ? Icons.check
              : Icons.all_inclusive,
        ),
        for (final facet in _feed.categories)
          AdaptiveSheetAction(
            value: facet.name,
            label: '${tr(facet.name)} · ${facet.count}',
            icon: _feed.query.category == facet.name ? Icons.check : null,
          ),
      ],
    );
    if (selected == null || !mounted) return;
    final target = _feed.chooseCategory(selected);
    setState(() {});
    _fetch(target);
  }

  /// 手动刷新：回到第 1 页并替换列表（保留当前分类与搜索词）。
  /// 请求期间忽略重复触发；返回 Future 供 RefreshIndicator 收起指示器。
  Future<void> _refresh() async {
    if (_feed.loading) return;
    final target = _feed.reload();
    setState(() {});
    await _fetch(target);
  }

  /// 加载更多：把下一页追加到列表末尾；到末页后按钮自动消失。
  void _loadMore() {
    final target = _feed.loadMore();
    if (target == null) return;
    setState(() {});
    _fetch(target, append: true);
  }

  void _onSearchChanged(String value) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 350), () {
      if (!mounted) return;
      final target = _feed.chooseSearch(value);
      setState(() {});
      _fetch(target);
    });
  }

  void _toggleSearch() {
    if (_searching) {
      _searchDebounce?.cancel();
      _search.clear();
      setState(() => _searching = false);
      final target = _feed.chooseSearch('');
      _fetch(target);
    } else {
      setState(() => _searching = true);
    }
  }

  void _showIntro() {
    showCuratedIntroDialog(
      context,
      title: _introTitle ?? tr('rss.intro_title'),
      body: _introBody,
    );
  }

  @override
  Widget build(BuildContext context) {
    final rss = context.watch<RssController>();
    final c = appColors(context);

    return Scaffold(
      appBar: DeerAppBar(
        title: _feed.categories.isEmpty
            ? Text(
                tr('rss.discover'),
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              )
            : FilterTitle(
                title: tr('rss.discover'),
                value: _feed.query.category.isEmpty
                    ? tr('ui.all')
                    : tr(_feed.query.category),
                onTap: _pickCategory,
                buttonKey: const ValueKey('discover-category-filter'),
              ),
        // 右上角图标：搜索、扫一扫、说明；桌面端额外提供刷新按钮
        // （鼠标拖拽默认不触发下拉刷新），移动端靠下拉刷新，顶栏保持三按钮。
        // 翻页交给列表底部的「加载更多」，说明作为图标放回顶栏，不占列表末尾。
        actions: [
          IconButton(
            tooltip: _searching ? tr('system.close_search') : tr('ui.search'),
            icon: Icon(_searching ? Icons.close : Icons.search),
            onPressed: _toggleSearch,
          ),
          if (AppPlatform.isDesktop)
            IconButton(
              tooltip: tr('ui.refresh'),
              icon: Icon(_feed.loading ? Icons.sync : Icons.refresh),
              onPressed: _feed.loading ? null : _refresh,
            ),
          IconButton(
            tooltip: tr('rss.scan_feed_title'),
            icon: const Icon(Icons.qr_code_scanner),
            onPressed: () => scanFeedFromQr(context),
          ),
          IconButton(
            tooltip: tr('rss.intro_title'),
            icon: const Icon(Icons.info_outline),
            onPressed: _showIntro,
          ),
          const SizedBox(width: 4),
        ],
        bottom: _searching
            ? PreferredSize(
                preferredSize: const Size.fromHeight(56),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: TextField(
                    controller: _search,
                    autofocus: true,
                    onChanged: _onSearchChanged,
                    decoration: InputDecoration(
                      hintText: tr('rss.search_public_sources'),
                      prefixIcon: const Icon(Icons.search, size: 19),
                      isDense: true,
                      suffixIcon: IconButton(
                        tooltip: tr('ui.clear_2'),
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: () {
                          _search.clear();
                          _searchDebounce?.cancel();
                          final target = _feed.chooseSearch('');
                          setState(() {});
                          _fetch(target);
                        },
                      ),
                    ),
                  ),
                ),
              )
            : null,
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: RefreshIndicator(
            onRefresh: _refresh,
            child: CustomScrollView(
            // 列表不满一屏时也能触发下拉刷新。
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              const SliverToBoxAdapter(child: SizedBox(height: 12)),
              // 刷新/切换查询期间保留旧列表时，顶部细进度条给出反馈。
              if (_feed.loading && _feed.items.isNotEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                    child: LinearProgressIndicator(minHeight: 2, color: c.accent),
                  ),
                ),
              // loading 指示 + 离线/错误 banner
              if (_feed.offline)
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  sliver: SliverToBoxAdapter(
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: c.danger.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: c.danger.withValues(alpha: 0.3),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.wifi_off, color: c.danger, size: 18),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              _feed.fellBackToLocal
                                  ? tr('rss.server_failed')
                                  : tr('rss.server_failed_keep_list'),
                              style: TextStyle(fontSize: 12.5, color: c.muted),
                            ),
                          ),
                          TextButton(
                            onPressed: _refresh,
                            child: Text(tr('rss.retry')),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              if (_feed.loading && _feed.items.isEmpty)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.only(top: 80),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                ),
              if (!_feed.loading || _feed.items.isNotEmpty) ...[
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                  sliver: SliverGrid(
                    gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: MediaQuery.sizeOf(context).width < 480
                          ? 420
                          : 360,
                      // 紧凑卡片：宽约 360、高 152（宽高比约 2.4:1），优先减少纵向占用。
                      mainAxisExtent: 152,
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 12,
                    ),
                    delegate: SliverChildBuilderDelegate((context, index) {
                      final feed = _feed.items[index];
                      return _RecommendCard(
                        feed: feed,
                        subscribed: _subscribed(rss, feed),
                        busy: _busy.contains(feed.url),
                        onSubscribe: () => _subscribe(rss, feed),
                        onOpen: () => _openDetails(feed),
                      );
                    }, childCount: _feed.items.length),
                  ),
                ),
                if (_feed.items.isEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 60),
                      child: Column(
                        children: [
                          Icon(Icons.search_off, size: 34, color: c.faint),
                          const SizedBox(height: 10),
                          Text(
                            _search.text.trim().isNotEmpty
                                ? trf('rss.no_sources_found__arg_0', [
                                    _search.text.trim(),
                                  ])
                                : tr(
                                    'rss.no_recommendations_in_this_category_yet',
                                  ),
                            style: TextStyle(fontSize: 13, color: c.muted),
                          ),
                        ],
                      ),
                    ),
                  ),
                // 加载更多：稳定分页逐页追加，避免一次铺满长列表。
                if (_feed.items.isNotEmpty && !_feed.offline && !_feed.loading)
                  SliverToBoxAdapter(
                    child: SizedBox(
                      height: 60,
                      child: Center(
                        child: _feed.loadingMore
                            ? SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: c.accent,
                                ),
                              )
                            : _feed.canLoadMore
                                ? TextButton(
                                    onPressed: _loadMore,
                                    child: Text(tr('ui.load_more')),
                                  )
                                : Text(
                                    tr('ui.that_s_everything'),
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: c.faint,
                                    ),
                                  ),
                      ),
                    ),
                  ),
                // 说明改成顶栏图标后，列表末尾留出一点空白收尾。
                const SliverToBoxAdapter(child: SizedBox(height: 28)),
              ],
            ],
          ),
          ),
        ),
      ),
    );
  }
}

class _RecommendCard extends StatelessWidget {
  final RecommendedFeed feed;
  final bool subscribed;
  final bool busy;

  /// 卡片本体点击：打开详情弹框。
  final VoidCallback onOpen;

  /// 订阅按钮：只负责订阅，退订在详情弹框里。
  final VoidCallback onSubscribe;

  const _RecommendCard({
    required this.feed,
    required this.subscribed,
    required this.busy,
    required this.onOpen,
    required this.onSubscribe,
  });

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    final tint = avatarColor(feed.name, c);
    return Material(
      color: c.panel,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: busy ? null : onOpen,
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: c.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: tint.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(color: tint.withValues(alpha: 0.28)),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      _initialOf(feed.name),
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: tint,
                      ),
                    ),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          feed.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: c.text,
                          ),
                        ),
                        if (feed.category.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Text(
                            tr(feed.category),
                            style: TextStyle(fontSize: 11.5, color: c.faint),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (subscribed)
                    Icon(Icons.check_circle, size: 18, color: c.accent),
                ],
              ),
              const SizedBox(height: 8),
              Expanded(
                child: feed.description.isEmpty
                    ? const _BrandWatermark()
                    : Text(
                        tr(feed.description),
                        // 最多三行，超出省略，避免卡片被撑高。
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.35,
                          color: c.muted,
                        ),
                      ),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      feed.host,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: c.faint),
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (!subscribed)
                    _SubscribeButton(busy: busy, onPressed: onSubscribe),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 无介绍时的品牌占位：居中显示 logo + deer，填补卡片中部空白。
/// 忽略点击，卡片整体仍可打开详情。
class _BrandWatermark extends StatelessWidget {
  const _BrandWatermark();

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    return IgnorePointer(
      child: Center(
        child: Opacity(
          opacity: 0.34,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Image.asset(
                  'assets/icon.png',
                  width: 26,
                  height: 26,
                  fit: BoxFit.cover,
                ),
              ),
              const SizedBox(width: 7),
              Text(
                'deer',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.4,
                  color: c.text,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 卡片右下角的订阅按钮：紧凑胶囊形，尺寸与普通状态标签接近。
class _SubscribeButton extends StatelessWidget {
  final bool busy;
  final VoidCallback onPressed;

  const _SubscribeButton({required this.busy, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: busy ? null : onPressed,
      style: FilledButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: const StadiumBorder(),
        textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (busy)
            const SizedBox(
              width: 13,
              height: 13,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else
            const Icon(Icons.add, size: 14),
          const SizedBox(width: 4),
          Text(busy ? tr('rss.subscribing') : tr('rss.subscribe')),
        ],
      ),
    );
  }
}

/// 打开推荐源详情弹框（与资讯页订阅源共用同一详情弹框）。
Future<void> showRecommendedFeedDialog(
  BuildContext context,
  RecommendedFeed feed,
) {
  return showFeedDetailsDialog(
    context,
    name: feed.name,
    url: feed.url,
    siteUrl: feed.siteUrl,
    category: feed.category,
    description: feed.description,
    tags: feed.tags,
    language: feed.language,
    feedType: feed.feedType,
    rssid: feed.rssid,
    shareUrl: feed.shareUrl,
    iconUrl: feed.iconUrl,
  );
}

/// 归一化 URL 后比较本地订阅，忽略协议、大小写与末尾斜杠差异。
String _normalizeFeedUrl(String url) {
  var s = url.trim().toLowerCase();
  if (s.startsWith('https://')) s = s.substring(8);
  if (s.startsWith('http://')) s = s.substring(7);
  if (s.endsWith('/')) s = s.substring(0, s.length - 1);
  return s;
}

FeedSource? _existingFeed(RssController rss, RecommendedFeed feed) {
  final target = _normalizeFeedUrl(feed.url);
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
