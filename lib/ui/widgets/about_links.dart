import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/i18n.dart';
import '../../services/url_opener.dart';
import '../../state/rss_controller.dart';
import '../theme.dart';

/// 「关于 deer」里四个快捷入口之一：图标 + 文案 + 打开的地址。
class AboutLink {
  final IconData icon;
  final String labelKey;
  final String url;

  const AboutLink({
    required this.icon,
    required this.labelKey,
    required this.url,
  });
}

/// 四个快捷入口的定义（顺序、图标、文案键、地址来源）只维护这一份。
/// 关于弹框与文章详情底部共用，新增或调整入口时两端同步生效。
List<AboutLink> aboutLinks({
  required String websiteUrl,
  required String homepageUrl,
  required String sponsorUrl,
  required String discoverUrl,
}) => [
  AboutLink(
    icon: Icons.language_rounded,
    labelKey: 'about.link_website',
    url: websiteUrl,
  ),
  AboutLink(
    icon: Icons.storefront_outlined,
    labelKey: 'about.link_homepage',
    url: homepageUrl,
  ),
  AboutLink(
    icon: Icons.favorite_outline,
    labelKey: 'about.link_sponsor',
    url: sponsorUrl,
  ),
  AboutLink(
    icon: Icons.explore_outlined,
    labelKey: 'about.link_discover',
    url: discoverUrl,
  ),
];

/// 四个入口横向均分的一行（原「关于 deer」弹框里的 `_linkButton`）。
///
/// 样式保持原样：38×38 圆角图标底 + 11px 标签，四列等宽。
/// 传 [onOpen] 可自定义打开方式（文章页用它走带失败提示的 `openInBrowser`），
/// 不传则沿用关于弹框的 `openUrl`。
class AboutLinksRow extends StatelessWidget {
  final List<AboutLink> links;
  final ValueChanged<String>? onOpen;

  const AboutLinksRow({super.key, required this.links, this.onOpen});

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    return Row(
      children: [
        for (final link in links)
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () {
                final open = onOpen;
                if (open != null) {
                  open(link.url);
                } else {
                  openUrl(link.url);
                }
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: c.accent.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      alignment: Alignment.center,
                      child: Icon(link.icon, size: 19, color: c.accent),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      tr(link.labelKey),
                      style: TextStyle(fontSize: 11, color: c.muted),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// 「关于 deer」卡片：小竖条标题 + 细线 + 四个快捷入口。
///
/// 文章详情底部与「精选订阅源」说明弹框共用这一份，样式与入口定义保持一致。
class AboutDeerCard extends StatelessWidget {
  /// 入口点击方式；不传则按各入口地址直接打开。
  final ValueChanged<String>? onOpen;

  const AboutDeerCard({super.key, this.onOpen});

  @override
  Widget build(BuildContext context) {
    // 只订阅这四个地址：后台同步等无关通知不会重建这张卡片。
    final (website, homepage, sponsor, discover) = context
        .select<RssController, (String, String, String, String)>(
          (r) => (
            r.settings.websiteUrl,
            r.settings.homepageUrl,
            r.settings.sponsorUrl,
            r.settings.discoverUrl,
          ),
        );
    final c = appColors(context);
    return Material(
      color: c.panel,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: c.border),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 4,
                  height: 12,
                  decoration: BoxDecoration(
                    color: c.accent,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  tr('about.card_title'),
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.2,
                    color: c.text,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            // 不用 Divider：它的内部结构会被正文分割线测试的 Container 谓词命中。
            Container(height: 1, color: c.border),
            const SizedBox(height: 4),
            AboutLinksRow(
              links: aboutLinks(
                websiteUrl: website,
                homepageUrl: homepage,
                sponsorUrl: sponsor,
                discoverUrl: discover,
              ),
              onOpen: onOpen,
            ),
          ],
        ),
      ),
    );
  }
}
