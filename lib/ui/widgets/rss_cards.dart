import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/i18n.dart';
import '../../core/image_cache.dart';
import '../../core/image_utils.dart';
import '../../core/rss_models.dart';
import '../../rss/rss_offline.dart';
import '../../services/image_store.dart';
import '../../state/rss_controller.dart';
import '../theme.dart';

/// 订阅源头像：优先用站点自带的 icon，缺失时退化成名称首字母。
class FeedAvatar extends StatelessWidget {
  final FeedSource feed;
  final double size;

  const FeedAvatar({super.key, required this.feed, this.size = 38});

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    final clipRRect = ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.28),
      child: SizedBox(
        width: size,
        height: size,
        child: feed.iconUrl.isEmpty
            ? null
            : CachedNetworkImage(
                imageUrl: feed.iconUrl,
                cacheManager: ImageCacheService.instance.manager,
                memCacheWidth: (size * MediaQuery.devicePixelRatioOf(context))
                    .round(),
                fit: BoxFit.cover,
                placeholder: (_, _) => Container(color: c.panel),
                errorWidget: (_, _, _) => const SizedBox.shrink(),
              ),
      ),
    );
    if (feed.iconUrl.isNotEmpty) return clipRRect;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: avatarColor(
          feed.hostName.isEmpty ? feed.title : feed.hostName,
          c,
        ).withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(size * 0.28),
        border: Border.all(color: c.border),
      ),
      alignment: Alignment.center,
      child: Text(
        feed.avatarText,
        style: TextStyle(
          fontSize: size * 0.44,
          fontWeight: FontWeight.w700,
          color: avatarColor(
            feed.hostName.isEmpty ? feed.title : feed.hostName,
            c,
          ),
        ),
      ),
    );
  }
}

class RemoteImage extends StatelessWidget {
  final String url;
  final double height;
  final double radius;

  const RemoteImage({
    super.key,
    required this.url,
    this.height = 74,
    this.radius = 12,
  });

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: CachedNetworkImage(
        imageUrl: url,
        cacheManager: ImageCacheService.instance.manager,
        memCacheWidth: 480,
        height: height,
        width: double.infinity,
        fit: BoxFit.cover,
        placeholder: (_, _) => Container(height: height, color: c.panel),
        errorWidget: (_, _, _) => Container(height: height, color: c.panel),
      ),
    );
  }
}

/// 详情页专用图片组件：完整显示（按比例自适应宽度）。
/// 点击交给调用方（进全屏看图），桌面端保留右键「保存图片」。
class DetailImage extends StatefulWidget {
  final String url;
  final double radius;

  /// 图片的 alt/title：加载失败时显示出来，说明这张图原本是什么。
  final String alt;

  /// 点击图片的回调；为空时只保留右键保存。
  final VoidCallback? onTap;

  const DetailImage({
    super.key,
    required this.url,
    this.radius = 12,
    this.alt = '',
    this.onTap,
  });

  @override
  State<DetailImage> createState() => _DetailImageState();
}

class _DetailImageState extends State<DetailImage> {
  bool _saving = false;

  Future<void> _saveImage() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      // 离线仓库或图片缓存里已有原图时直接读，不再走一次网络。
      final bytes = await loadImageBytes(widget.url);
      if (!mounted) return;
      if (bytes == null) {
        _showSnack(tr('image.download_failed'));
        return;
      }
      final result = await saveImageBytes(bytes, sourceUrl: widget.url);
      if (!mounted) return;
      if (result == null) {
        _showSnack(tr('image.save_failed'));
        return;
      }
      // 用户在另存为里点了取消：不提示成功也不提示失败。
      if (result.cancelled) return;
      if (result.target == ImageSaveTarget.gallery) {
        _showSnack(tr('image.saved_gallery'));
        return;
      }
      _showSnack(
        trf('image.saved_to_path', [result.path]),
        actionLabel: tr('image.open_folder'),
        onAction: () => _openFolder(result.path),
      );
    } catch (_) {
      if (mounted) _showSnack(tr('image.save_failed'));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// 用系统文件管理器打开保存位置，方便在隐藏的应用数据目录里找到文件。
  Future<void> _openFolder(String filePath) async {
    try {
      await launchUrl(Uri.directory(p.dirname(filePath)));
    } catch (_) {}
  }

  void _showSnack(
    String msg, {
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      action: actionLabel == null || onAction == null
          ? null
          : SnackBarAction(label: actionLabel, onPressed: onAction),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    final offline = RssOfflineImages.instance.fileFor(widget.url);
    // 徽章/logo 这类 SVG 走矢量渲染；其余图片仍是原有位图链路。
    final svg = isSvgUrl(widget.url);
    // 破图时把 alt 显示出来，比一个孤零零的图标更能说明内容。
    final brokenLabel = widget.alt.trim();
    Widget brokenBox(double height) => Container(
      height: height,
      color: c.panel,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.broken_image_outlined, color: c.muted, size: 24),
          if (brokenLabel.isNotEmpty) ...[
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                brokenLabel,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: c.muted),
              ),
            ),
          ],
        ],
      ),
    );
    final broken = brokenBox(160);
    // SVG 多是徽章，占位和失败都按小尺寸处理，避免顶开正文。
    final svgBroken = brokenBox(40);
    final loading = Container(
      height: 160,
      color: c.panel,
      alignment: Alignment.center,
      child: SizedBox(
        width: 24,
        height: 24,
        child: CircularProgressIndicator(strokeWidth: 2, color: c.accent),
      ),
    );
    final svgLoading = Container(
      height: 40,
      color: c.panel,
      alignment: Alignment.center,
      child: SizedBox(
        width: 16,
        height: 16,
        child: CircularProgressIndicator(strokeWidth: 2, color: c.accent),
      ),
    );
    // SvgPicture 内部是 FittedBox，在「宽度撑满、高度不限」的约束下会把
    // 43×20 的徽章按比例放大成几百像素。套一层 Align 给它松约束，就能按
    // 原始尺寸显示；超大的矢量图也会自动缩到可用宽度内。
    final svgImage = Align(
      alignment: Alignment.centerLeft,
      child: offline != null
          ? SvgPicture.file(
              offline,
              fit: BoxFit.contain,
              alignment: Alignment.centerLeft,
              placeholderBuilder: (_) => svgLoading,
              errorBuilder: (_, _, _) => svgBroken,
            )
          : SvgPicture.network(
              widget.url,
              fit: BoxFit.contain,
              alignment: Alignment.centerLeft,
              placeholderBuilder: (_) => svgLoading,
              errorBuilder: (_, _, _) => svgBroken,
            ),
    );
    // 位图解码失败后再嗅一次内容：有些站点返回 SVG，但地址既没有 .svg 后缀，
    // 也不是已知的徽章域名，只有拿到字节才能判断。
    final sniffed = _SvgSniffedImage(url: widget.url, failed: broken);
    final rasterImage = offline != null
        ? Image.file(
            offline,
            width: double.infinity,
            fit: BoxFit.fitWidth,
            errorBuilder: (_, _, _) => sniffed,
          )
        : CachedNetworkImage(
            imageUrl: widget.url,
            cacheManager: ImageCacheService.instance.manager,
            memCacheWidth: 1080,
            width: double.infinity,
            fit: BoxFit.fitWidth,
            placeholder: (_, _) => loading,
            errorWidget: (_, _, _) => sniffed,
          );
    final image = Semantics(
      label: brokenLabel,
      image: true,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(widget.radius),
        child: svg ? svgImage : rasterImage,
      ),
    );

    return GestureDetector(
      onTap: widget.onTap,
      onSecondaryTapDown: (details) {
        showMenu(
          context: context,
          position: RelativeRect.fromLTRB(
            details.globalPosition.dx,
            details.globalPosition.dy,
            details.globalPosition.dx,
            details.globalPosition.dy,
          ),
          items: [
            PopupMenuItem(
              value: 'save',
              enabled: !_saving,
              child: Row(
                children: [
                  Icon(Icons.download, size: 18, color: c.text),
                  const SizedBox(width: 8),
                  Text(_saving ? tr('image.saving') : tr('image.save_image')),
                ],
              ),
            ),
          ],
        ).then((value) {
          if (value == 'save') _saveImage();
        });
      },
      child: image,
    );
  }
}

/// 位图解码失败后的兜底：读回原图字节，确认是 SVG 就改用矢量渲染。
/// CachedNetworkImage 失败时文件通常已经落到磁盘缓存，这里基本不会再走网络。
class _SvgSniffedImage extends StatefulWidget {
  final String url;
  final Widget failed;

  const _SvgSniffedImage({required this.url, required this.failed});

  @override
  State<_SvgSniffedImage> createState() => _SvgSniffedImageState();
}

class _SvgSniffedImageState extends State<_SvgSniffedImage> {
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    _sniff();
  }

  Future<void> _sniff() async {
    final bytes = await loadImageBytes(widget.url);
    if (!mounted || bytes == null || !isSvgBytes(bytes)) return;
    setState(() => _bytes = bytes);
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    if (bytes == null) return widget.failed;
    return Align(
      alignment: Alignment.centerLeft,
      child: SvgPicture.memory(
        bytes,
        fit: BoxFit.contain,
        alignment: Alignment.centerLeft,
      ),
    );
  }
}

/// 信息流卡片：标题 + 摘要 + 出处，配图在右侧缩略。
class ArticleFlowCard extends StatelessWidget {
  final RssArticle article;
  final FeedSource? feed;
  final bool showImage;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  const ArticleFlowCard({
    super.key,
    required this.article,
    required this.feed,
    required this.showImage,
    required this.onTap,
    required this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    final title = article.title.isEmpty ? tr('ui.untitled') : article.title;
    final hasImage = showImage && article.imageUrl.isNotEmpty;
    return Material(
      color: c.panel,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        onLongPress: onLongPress,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: c.border),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 16,
                              height: 1.32,
                              fontWeight: FontWeight.w600,
                              color: article.isRead ? c.muted : c.text,
                            ),
                          ),
                        ),
                        if (article.isStarred) ...[
                          const SizedBox(width: 6),
                          Icon(Icons.star, size: 15, color: c.accent),
                        ],
                      ],
                    ),
                    if (article.summary.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        article.summary,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.45,
                          color: c.muted,
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        if (!article.isRead) ...[
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: c.accent,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                        ],
                        if (feed != null) ...[
                          FeedAvatar(feed: feed!, size: 16),
                          const SizedBox(width: 6),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 150),
                            child: Text(
                              feed!.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 11.5, color: c.faint),
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        Text(
                          feedTimeLabel(article.sortAt),
                          style: TextStyle(fontSize: 11.5, color: c.faint),
                        ),
                        const Spacer(),
                      ],
                    ),
                  ],
                ),
              ),
              if (hasImage) ...[
                const SizedBox(width: 12),
                SizedBox(
                  width: 104,
                  child: RemoteImage(url: article.imageUrl, height: 74),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 订阅卡片：名称、未读数、同步状态，二级操作收进右下角菜单。
class SubscriptionCard extends StatelessWidget {
  final FeedSource feed;
  final VoidCallback onTap;
  final VoidCallback onMenu;
  final VoidCallback? onLongPress;

  /// 多选模式下用勾选图标替代菜单按钮，点击卡片切换选中状态。
  final bool selecting;
  final bool selected;

  const SubscriptionCard({
    super.key,
    required this.feed,
    required this.onTap,
    required this.onMenu,
    this.onLongPress,
    this.selecting = false,
    this.selected = false,
  });

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    final failed = feed.lastSyncError != null && feed.lastSyncError!.isNotEmpty;
    final Color borderColor;
    if (selecting && selected) {
      borderColor = c.accent;
    } else if (!feed.syncEnabled) {
      borderColor = c.border.withValues(alpha: 0.6);
    } else {
      borderColor = c.border;
    }
    return Material(
      color: c.panel,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        onLongPress: onLongPress,
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 14, 8, 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: borderColor,
              width: selecting && selected ? 1.4 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FeedAvatar(feed: feed, size: 36),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          feed.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: feed.syncEnabled ? c.text : c.faint,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          feed.hostName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, color: c.faint),
                        ),
                      ],
                    ),
                  ),
                  if (selecting)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 4, 8, 0),
                      child: Icon(
                        selected
                            ? Icons.check_circle
                            : Icons.radio_button_unchecked,
                        size: 20,
                        color: selected ? c.accent : c.faint,
                      ),
                    )
                  else
                    IconButton(
                      tooltip: tr('rss.feed_actions'),
                      onPressed: onMenu,
                      icon: const Icon(Icons.more_horiz, size: 19),
                      visualDensity: VisualDensity.compact,
                      color: c.muted,
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  if (feed.unreadCount > 0)
                    UnreadPill(count: feed.unreadCount)
                  else
                    Text(
                      tr('ui.no_unread'),
                      style: TextStyle(fontSize: 11.5, color: c.faint),
                    ),
                  if (!feed.syncEnabled) ...[
                    const SizedBox(width: 6),
                    const SyncPausedPill(),
                  ],
                  const Spacer(),
                  if (feed.offlineEnabled)
                    Padding(
                      padding: const EdgeInsets.only(right: 5),
                      child: Tooltip(
                        message: tr('rss.offline_available'),
                        child: Icon(
                          Icons.download_for_offline_outlined,
                          size: 14,
                          color: c.faint,
                        ),
                      ),
                    ),
                  if (failed)
                    Icon(Icons.error_outline, size: 14, color: c.danger),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class FolderCard extends StatelessWidget {
  final RssFolder folder;
  final VoidCallback onTap;
  final VoidCallback onMenu;

  const FolderCard({
    super.key,
    required this.folder,
    required this.onTap,
    required this.onMenu,
  });

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    return Material(
      color: c.panel,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 14, 8, 12),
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
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: c.accent.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(Icons.folder_open, size: 19, color: c.accent),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      folder.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: tr('rss.folder_actions'),
                    onPressed: onMenu,
                    icon: const Icon(Icons.more_horiz, size: 19),
                    visualDensity: VisualDensity.compact,
                    color: c.muted,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Text(
                    trf('rss.arg_0__feeds', [folder.sourceCount]),
                    style: TextStyle(fontSize: 11.5, color: c.faint),
                  ),
                  const SizedBox(width: 8),
                  if (folder.unreadCount > 0)
                    UnreadPill(count: folder.unreadCount),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class UnreadPill extends StatelessWidget {
  final int count;

  const UnreadPill({super.key, required this.count});

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: c.accent.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        trf('ui.arg_0__unread', [count]),
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: c.accent,
        ),
      ),
    );
  }
}

/// 暂停同步的订阅源徽标。
class SyncPausedPill extends StatelessWidget {
  const SyncPausedPill({super.key});

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: c.muted.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.pause_circle_outline, size: 12, color: c.muted),
          const SizedBox(width: 3),
          Text(
            tr('rss.sync_paused'),
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: c.muted,
            ),
          ),
        ],
      ),
    );
  }
}

/// 顶部范围切换：全部 / 待读。收藏已拆到独立的「收藏」入口。
class ScopeChips extends StatelessWidget {
  final RssScope scope;
  final int totalUnread;
  final ValueChanged<RssScope> onChanged;

  const ScopeChips({
    super.key,
    required this.scope,
    required this.totalUnread,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    Widget chip(RssScope value, String label, int count) {
      final selected = scope == value;
      return InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: () => onChanged(value),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? c.accent : c.panel,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: selected ? c.accent : c.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: selected ? c.onAccent : c.muted,
                ),
              ),
              if (count > 0) ...[
                const SizedBox(width: 5),
                Text(
                  count > 99 ? '99+' : '$count',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: selected ? c.onAccent : c.faint,
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        chip(RssScope.all, tr('ui.all'), 0),
        chip(RssScope.unread, tr('ui.to_read'), totalUnread),
      ],
    );
  }
}

/// 详情页顶栏的订阅信息，点击可回到该订阅源的信息流。
class FeedLine extends StatelessWidget {
  final FeedSource? feed;
  final VoidCallback? onTap;

  const FeedLine({super.key, required this.feed, this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    if (feed == null) return const SizedBox.shrink();
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            FeedAvatar(feed: feed!, size: 22),
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                feed!.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: c.text),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 同步或离线图片预取进行中时在列表顶部显示的细进度条。
class SyncBanner extends StatelessWidget {
  const SyncBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    final rss = context.watch<RssController>();
    final prefetching = !rss.syncing && rss.offlinePrefetching;
    if (!rss.syncing && !prefetching) return const SizedBox.shrink();
    final done = rss.syncing ? rss.syncDone : rss.offlineImageDone;
    final total = rss.syncing ? rss.syncTotal : rss.offlineImageTotal;
    final progress = total == 0 ? null : done / total;
    final String label;
    if (rss.syncing) {
      label = rss.syncTarget == null
          ? tr('rss.syncing')
          : trf('ui.arg_0___arg_1___arg_2_3', [
              rss.syncTarget!,
              rss.syncDone,
              rss.syncTotal,
            ]);
    } else if (total > 0) {
      label = trf('ui.arg_0___arg_1___arg_2_3', [
        tr('rss.prefetching_images'),
        done,
        total,
      ]);
    } else {
      label = tr('rss.prefetching_images');
    }
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
      decoration: BoxDecoration(
        color: c.panel,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.border),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: c.muted),
            ),
          ),
          if (progress != null)
            Text(
              '${(progress * 100).round()}%',
              style: TextStyle(fontSize: 11.5, color: c.faint),
            ),
        ],
      ),
    );
  }
}

/// 文章时间标签：直接显示具体时间，不用「x 分钟前」这类相对表述。
/// 相对时间在同步刚结束时全都显示成「刚刚」，容易被误认为抓取时间。
String feedTimeLabel(DateTime time) {
  final local = time.toLocal();
  final now = DateTime.now();
  final hm =
      '${local.hour.toString().padLeft(2, '0')}:'
      '${local.minute.toString().padLeft(2, '0')}';
  if (local.year == now.year) {
    return L10n.instance.english
        ? '${local.month}/${local.day} $hm'
        : '${local.month}月${local.day}日 $hm';
  }
  return '${local.year}/${local.month}/${local.day} $hm';
}
