import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/i18n.dart';
import '../../core/image_utils.dart';
import '../../core/rss_models.dart';
import '../../services/keep_awake_service.dart';
import '../../state/rss_controller.dart';
import '../adaptive.dart';
import '../dialogs/rss_dialogs.dart';
import '../theme.dart';
import '../widgets/about_links.dart';
import '../widgets/common.dart';
import '../widgets/rss_cards.dart';
import '../widgets/rss_html_body.dart';
import 'image_gallery_screen.dart';

/// 新闻客户端风格的文章详情：封面、标题、出处、正文列、底部操作条。
class RssReaderScreen extends StatefulWidget {
  final RssArticle article;

  /// 从收藏页进入时带上当前列表，保持上一篇/下一篇的来源一致。
  final List<RssArticle>? articles;

  const RssReaderScreen({super.key, required this.article, this.articles});

  @override
  State<RssReaderScreen> createState() => _RssReaderScreenState();
}

class _RssReaderScreenState extends State<RssReaderScreen> {
  final ScrollController _scroller = ScrollController();
  RssArticle? _full;
  RssController? _rss;

  /// 阅读进度用 ValueNotifier 单独驱动那根 2px 进度条。
  /// 之前用 setState，每滚动 1% 就重建整个页面（含全文 HTML 重新解析排版），
  /// 长文下滚动会明显掉帧。
  final ValueNotifier<double> _progress = ValueNotifier<double>(0);

  /// 正文图片序列（封面 + 正文，已去重），由正文 Sliver 解析后回填，
  /// 供封面图和正文图共用同一个全屏看图入口。
  List<String>? _galleryUrls;

  /// 点开全屏看图：只有一张时也能横滑（单张时没有计数）。
  void _openGallery(List<String> urls, int index, RssArticle article) {
    if (urls.isEmpty) return;
    openImageGallery(
      context,
      urls: urls,
      initialIndex: index.clamp(0, urls.length - 1),
      title: article.title,
    );
  }

  @override
  void initState() {
    super.initState();
    _rss = context.read<RssController>();
    // 长文阅读时用户可能长时间不触碰屏幕，阅读页保持常亮。
    KeepAwakeService.instance.holdLease('rss_reader');
    _scroller.addListener(_onScroll);
    _load();
  }

  @override
  void dispose() {
    KeepAwakeService.instance.releaseLease('rss_reader');
    _scroller
      ..removeListener(_onScroll)
      ..dispose();
    _progress.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroller.hasClients) return;
    final position = _scroller.position;
    final max = position.maxScrollExtent;
    final next = max <= 0 ? 1.0 : (position.pixels / max).clamp(0.0, 1.0);
    // 滚动过程中持续记录，退出或切到下一篇后重进可回到这里。
    // 记录的是滚动偏移本身：不依赖懒加载估算出的总高度，回位更稳；
    // 回到顶部时存 0，下次进来就是从顶部开始。
    final id = widget.article.id;
    if (id != null && _rss != null) {
      _rss!.saveReadOffset(id, position.pixels);
    }
    if ((next - _progress.value).abs() < 0.01) return;
    _progress.value = next;
  }

  Future<void> _load() async {
    final rss = context.read<RssController>();
    final id = widget.article.id;
    if (id == null) return;
    final fresh = await rss.article(id);
    if (!mounted) return;
    setState(() => _full = fresh);
    if (fresh != null &&
        !fresh.isRead &&
        rss.settings.markReadOnOpen) {
      await rss.setRead(fresh, read: true);
      if (mounted) _full = fresh.copyWith(isRead: true);
    }
    final saved = rss.readOffset(id);
    if (saved == null || saved <= 0 || !mounted) return;
    // 等正文布局完成后再恢复，否则 maxScrollExtent 还是 0。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroller.hasClients) return;
      final max = _scroller.position.maxScrollExtent;
      if (max <= 0) return;
      // 存的就是滚动偏移，夹到当前有效范围内直接用。
      _scroller.jumpTo(saved.clamp(0.0, max));
      _onScroll();
    });
  }

  /// 当前文章在当前列表里的下标，-1 表示列表里已没有这条
  /// （例如刚标为未读并从「待读」以外的范围进入）。
  int _indexInStream(RssController rss) {
    final id = widget.article.id;
    if (id == null) return -1;
    final articles = widget.articles ?? rss.articles;
    for (var i = 0; i < articles.length; i++) {
      if (articles[i].id == id) return i;
    }
    return -1;
  }

  void _gotoArticle(RssController rss, int index) {
    final articles = widget.articles ?? rss.articles;
    if (index < 0 || index >= articles.length || !context.mounted) return;
    final next = articles[index];
    if (next.id == null || next.id == widget.article.id) return;
    // 替换而不是压栈：连续翻多篇后按返回仍直接回到列表。
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) =>
            RssReaderScreen(article: next, articles: widget.articles),
      ),
    );
  }

  /// 手机端的「更多」：把不适合放在标题栏的翻页与排版合并进同一张菜单。
  /// 返回文章动作以便和桌面端共用后续的退出判断。
  Future<RssArticleAction?> _showReaderMenu(
    BuildContext context,
    RssController rss,
    RssArticle article,
    int streamIndex,
  ) async {
    final articles = widget.articles ?? rss.articles;
    final hasPrev = streamIndex > 0;
    final hasNext =
        streamIndex >= 0 && streamIndex + 1 < articles.length;
    final choice = await showAdaptiveActionSheet<Object>(
      context,
      title: article.title,
      actions: [
        if (hasPrev)
          AdaptiveSheetAction(
            value: _ReaderMenuAction.previous,
            label: tr('rss.previous_article'),
            icon: Icons.keyboard_arrow_up,
            section: tr('rss.menu_section_read'),
          ),
        if (hasNext)
          AdaptiveSheetAction(
            value: _ReaderMenuAction.next,
            label: tr('rss.next_article'),
            icon: Icons.keyboard_arrow_down,
            section: tr('rss.menu_section_read'),
          ),
        AdaptiveSheetAction(
          value: _ReaderMenuAction.typography,
          label: tr('ui.type_and_display'),
          icon: Icons.text_format,
          section: tr('rss.menu_section_read'),
        ),
        ...articleMenuActions(article),
      ],
    );
    if (choice == null || !context.mounted) return null;
    switch (choice) {
      case _ReaderMenuAction.previous:
        _gotoArticle(rss, streamIndex - 1);
        return null;
      case _ReaderMenuAction.next:
        _gotoArticle(rss, streamIndex + 1);
        return null;
      case _ReaderMenuAction.typography:
        if (context.mounted) await _showTypographySheet(context, rss);
        return null;
      case RssArticleAction action:
        return runArticleAction(context, rss, article, action);
    }
    return null;
  }

  Future<void> _openFeed(RssController rss) async {
    final feed = _feed(rss);
    if (feed?.id == null) return;
    Navigator.pop(context);
    await rss.openScope(RssScope.feed, feedId: feed!.id);
  }

  FeedSource? _feed(RssController rss) {
    for (final feed in rss.feeds) {
      if (feed.id == widget.article.feedId) return feed;
    }
    return null;
  }

  /// 收藏状态以 controller 里的文章列表为准：setStarred 用 copyWith 生成新对象，
  /// [_full] 持有的还是旧实例，直接读会显示过期状态。
  /// 星标切换后文章可能被移出当前列表（例如收藏页取消收藏），此时用 [_starredOverride] 兜底。
  bool? _starredOverride;

  bool _starred(RssController rss) {
    final article = _full ?? widget.article;
    final id = article.id;
    if (id != null) {
      for (final a in rss.articles) {
        if (a.id == id) return a.isStarred;
      }
    }
    return _starredOverride ?? article.isStarred;
  }

  /// 菜单显示和操作使用最新的已读 / 星标状态，避免 [_full] 里是加载时的旧值。
  RssArticle _effectiveArticle(RssController rss) {
    final base = _full ?? widget.article;
    final id = base.id;
    var isRead = base.isRead;
    bool? starred;
    if (id != null) {
      for (final a in rss.articles) {
        if (a.id == id) {
          isRead = a.isRead;
          starred = a.isStarred;
          break;
        }
      }
    }
    final isStarredNow = starred ?? _starredOverride ?? base.isStarred;
    if (isRead == base.isRead && isStarredNow == base.isStarred) return base;
    return base.copyWith(isRead: isRead, isStarred: isStarredNow);
  }

  Future<void> _toggleStar(
    RssController rss,
    RssArticle article,
    bool starred,
  ) async {
    final next = !starred;
    if (mounted) setState(() => _starredOverride = next);
    await rss.setStarred(article, starred: next);
  }

  @override
  Widget build(BuildContext context) {
    // 只订阅真正影响本页渲染的字段，不再 watch 整个 RssController。
    // 后台同步每抓完一个源都会 notifyListeners，全量 watch 会让详情页反复整页重建。
    final rss = context.read<RssController>();
    final (fontSize, lineHeight, showImages, contentWidth) = context
        .select<RssController, (int, double, bool, int)>(
          (r) => (
            r.settings.fontSize,
            r.settings.lineHeight,
            r.settings.showImages,
            r.settings.contentWidth,
          ),
        );
    final c = appColors(context);
    final article = _full ?? widget.article;
    // feed 的标题 / 站点 / 收藏状态作为触发条件；对象本身用 read 取最新值。
    final (_, feedSiteUrl, isStarred) = context
        .select<RssController, (String, String, bool)>((r) {
          final f = _feed(r);
          return (f?.title ?? '', f?.siteUrl ?? '', _starred(r));
        });
    final feed = _feed(rss);
    final streamIndex = _indexInStream(rss);
    final hasPrev = streamIndex > 0;
    final hasNext = streamIndex >= 0 && streamIndex + 1 < rss.articles.length;
    // 按可用宽度而不是设备类型收纳：手机和窄窗口都只有收藏+更多。
    final compact = MediaQuery.sizeOf(context).width < 600;
    // 正文可能是几十万字符，只取一次，避免 build 里重复 trim 复制大字符串。
    final body = _body(article);
    final imageUrl = article.imageUrl;

    return Scaffold(
      appBar: DeerAppBar(
        toolbarHeight: 46,
        titleWidget: feed == null
            ? Text(
                tr('ui.article'),
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              )
            : FeedLine(feed: feed, onTap: () => _openFeed(rss)),
        actions: [
          // 手机端标题空间有限：只留收藏和更多，翻页/排版收进底部菜单。
          if (!compact) ...[
            IconAction(
              icon: Icons.keyboard_arrow_up,
              tooltip: tr('rss.previous_article'),
              onPressed: hasPrev
                  ? () => _gotoArticle(rss, streamIndex - 1)
                  : null,
            ),
            IconAction(
              icon: Icons.keyboard_arrow_down,
              tooltip: tr('rss.next_article'),
              onPressed: hasNext
                  ? () => _gotoArticle(rss, streamIndex + 1)
                  : null,
            ),
          ],
          IconAction(
            icon: isStarred ? Icons.star : Icons.star_border,
            tooltip: isStarred ? tr('rss.unstar') : tr('rss.star'),
            color: isStarred ? c.accent : null,
            onPressed: () => _toggleStar(rss, article, isStarred),
          ),
          if (!compact)
            IconAction(
              icon: Icons.text_format,
              tooltip: tr('ui.type_and_display'),
              onPressed: () => _showTypographySheet(context, rss),
            ),
          IconAction(
            icon: Icons.more_horiz,
            tooltip: tr('ui.more'),
            onPressed: () async {
              final current = _effectiveArticle(rss);
              final wasRead = current.isRead;
              final action = compact
                  ? await _showReaderMenu(context, rss, current, streamIndex)
                  : await showArticleMenu(context, rss, current);
              if (!context.mounted) return;
              if (action == RssArticleAction.star && mounted) {
                setState(() => _starredOverride = !current.isStarred);
              }
              // 删除后留着没意义；从已读改回未读也应退回列表。
              // 但把未读标为已读是正常阅读动作，不该打断当前页。
              if (action == RssArticleAction.delete ||
                  (action == RssArticleAction.unread && wasRead)) {
                Navigator.pop(context);
              }
            },
          ),
          const SizedBox(width: 2),
        ],
      ),
      body: Column(
        children: [
          ValueListenableBuilder<double>(
            valueListenable: _progress,
            builder: (context, value, _) => LinearProgressIndicator(
              value: value,
              minHeight: 2,
              backgroundColor: c.border,
            ),
          ),
          Expanded(
            child: SelectionArea(
              // 列宽约束放在滚动视图内部：视图本身铺满整个宽度，
              // 鼠标滚轮落在正文两侧的空白处同样能翻页。
              child: LayoutBuilder(
                builder: (context, box) {
                  final gutter = math.max(
                    0.0,
                    (box.maxWidth - contentWidth) / 2,
                  );
                  return CustomScrollView(
                    controller: _scroller,
                    slivers: [
                      // 封面是整宽大图的位置，SVG 多是徽章/logo：按原始尺寸摆在这里
                      // 只是一个小角标，不如不显示；正文里仍会正常渲染。
                      if (showImages && imageUrl.isNotEmpty && !isSvgUrl(imageUrl))
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(gutter, 4, gutter, 0),
                            child: DetailImage(
                              url: imageUrl,
                              alt: article.title,
                              radius: 0,
                              // 封面点击进全屏看图，序列里含正文的所有图。
                              onTap: () => _openGallery(
                                _galleryUrls ?? [imageUrl],
                                0,
                                article,
                              ),
                            ),
                          ),
                        ),
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(
                          gutter + 20,
                          20,
                          gutter + 20,
                          8,
                        ),
                        sliver: SliverList.list(
                          children: [
                            Text(
                              article.title.isEmpty
                                  ? tr('ui.untitled')
                                  : article.title,
                              style: TextStyle(
                                fontSize: 23,
                                height: 1.32,
                                fontWeight: FontWeight.w700,
                                color: c.text,
                              ),
                            ),
                            const SizedBox(height: 12),
                            _MetaLine(article: article, feed: feed),
                            const SizedBox(height: 16),
                          ],
                        ),
                      ),
                      if (body.trim().isEmpty)
                        SliverPadding(
                          padding: EdgeInsets.symmetric(
                            horizontal: gutter + 20,
                          ),
                          sliver: SliverToBoxAdapter(
                            child: Text(
                              tr('ui.this_item_only_has_a_summary'),
                              style: TextStyle(
                                fontSize: fontSize - 1.0,
                                color: c.muted,
                                height: 1.6,
                              ),
                            ),
                          ),
                        )
                      else
                        RssHtmlSliver(
                          html: body,
                          baseUrl: article.link.isNotEmpty
                              ? article.link
                              : (feedSiteUrl.isEmpty ? null : feedSiteUrl),
                          fontSize: fontSize.toDouble(),
                          lineHeight: lineHeight,
                          showImages: showImages,
                          leadingImages: showImages && imageUrl.isNotEmpty
                              ? [imageUrl]
                              : const [],
                          onImagesReady: (urls) => _galleryUrls = urls,
                          onImageTap: (urls, index) =>
                              _openGallery(urls, index, article),
                          padding: EdgeInsets.symmetric(
                            horizontal: gutter + 20,
                          ),
                        ),
                      if (article.link.isNotEmpty)
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(
                            gutter + 20,
                            6,
                            gutter + 20,
                            0,
                          ),
                          sliver: SliverToBoxAdapter(
                            child: OutlinedButton.icon(
                              onPressed: () =>
                                  openInBrowser(context, article.link),
                              icon: const Icon(Icons.open_in_new, size: 17),
                              label: Text(tr('ui.read_original')),
                            ),
                          ),
                        ),
                      // 「关于 deer」卡片：不依赖原文链接，摘要文章同样展示。
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(
                          gutter + 20,
                          article.link.isNotEmpty ? 18 : 6,
                          gutter + 20,
                          0,
                        ),
                        sliver: SliverToBoxAdapter(
                          child: AboutDeerCard(
                            onOpen: (url) => openInBrowser(context, url),
                          ),
                        ),
                      ),
                      const SliverPadding(padding: EdgeInsets.only(bottom: 28)),
                    ],
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _body(RssArticle article) {
    if (article.content.trim().isNotEmpty) return article.content;
    return article.summary;
  }
}

class _MetaLine extends StatelessWidget {
  final RssArticle article;
  final FeedSource? feed;

  const _MetaLine({required this.article, required this.feed});

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    final parts = <String>[
      if (feed != null && feed!.title.isNotEmpty) feed!.title,
      if (article.author.trim().isNotEmpty) article.author.trim(),
      feedTimeLabel(article.sortAt),
    ];
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final part in parts)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
            decoration: BoxDecoration(
              color: c.panel,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: c.border),
            ),
            child: Text(part, style: TextStyle(fontSize: 11.5, color: c.muted)),
          ),
      ],
    );
  }
}

Future<void> _showTypographySheet(
  BuildContext context,
  RssController rss,
) async {
  await showRssSheet<void>(
    context: context,
    title: tr('ui.type_and_display'),
    child: _TypographyView(rss: rss),
  );
}

class _TypographyView extends StatelessWidget {
  final RssController rss;

  const _TypographyView({required this.rss});

  @override
  Widget build(BuildContext context) {
    // 弹框是独立路由，不会跟随详情页的 watch 重建，需要自己监听设置变化。
    return ListenableBuilder(
      listenable: rss,
      builder: (context, _) {
        final settings = rss.settings;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Text(
                  tr('ui.text_size'),
                  style: TextStyle(
                    fontSize: 13,
                    color: appColors(context).muted,
                  ),
                ),
                const Spacer(),
                Text(
                  '${settings.fontSize}',
                  style: const TextStyle(fontSize: 13),
                ),
              ],
            ),
            Slider(
              value: settings.fontSize.toDouble(),
              min: 14,
              max: 24,
              divisions: 10,
              label: '${settings.fontSize}',
              onChanged: (value) =>
                  rss.update((s) => s.fontSize = value.round()),
            ),
            Row(
              children: [
                Text(
                  tr('ui.line_height'),
                  style: TextStyle(
                    fontSize: 13,
                    color: appColors(context).muted,
                  ),
                ),
                const Spacer(),
                Text(
                  settings.lineHeight.toStringAsFixed(2),
                  style: const TextStyle(fontSize: 13),
                ),
              ],
            ),
            Slider(
              value: settings.lineHeight,
              min: 1.4,
              max: 2.2,
              divisions: 8,
              label: settings.lineHeight.toStringAsFixed(2),
              onChanged: (value) => rss.update((s) => s.lineHeight = value),
            ),
            Row(
              children: [
                Text(
                  tr('ui.column_width'),
                  style: TextStyle(
                    fontSize: 13,
                    color: appColors(context).muted,
                  ),
                ),
                const Spacer(),
                Text(
                  '${settings.contentWidth}',
                  style: const TextStyle(fontSize: 13),
                ),
              ],
            ),
            Slider(
              value: settings.contentWidth.toDouble(),
              min: 480,
              max: 1000,
              divisions: 26,
              label: '${settings.contentWidth}',
              onChanged: (value) =>
                  rss.update((s) => s.contentWidth = value.round()),
            ),
            SwitchListTile(
              value: settings.showImages,
              onChanged: (value) => rss.update((s) => s.showImages = value),
              title: Text(tr('image.show_images')),
              dense: true,
              contentPadding: EdgeInsets.zero,
            ),
            SwitchListTile(
              value: settings.markReadOnOpen,
              onChanged: (value) => rss.update((s) => s.markReadOnOpen = value),
              title: Text(tr('ui.mark_read_on_open')),
              dense: true,
              contentPadding: EdgeInsets.zero,
            ),
          ],
        );
      },
    );
  }
}

/// 「更多」菜单里只属于详情页的条目。
enum _ReaderMenuAction { previous, next, typography }
