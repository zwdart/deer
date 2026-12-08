import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/i18n.dart';
import '../../state/rss_controller.dart';
import '../adaptive.dart';
import '../navigation.dart';
import '../theme.dart';

/// 「关于 deer」独立弹框：只讲 RSS 相关的三件事，附版本与四个快捷网址。
Future<void> showAboutDeerDialog(BuildContext context, {String version = ''}) {
  // 菜单项位于 MenuBar 自己的 Overlay 里、没有 Navigator 祖先，
  // 弹框统一挂到应用的主 Navigator 上。
  final navigatorContext = deerNavigatorKey.currentContext ?? context;
  return showDialog<void>(
    context: navigatorContext,
    builder: (context) {
      final c = appColors(context);
      // 四个快捷入口的地址来自设置，用户可在设置页修改。
      final settings = context.read<RssController>().settings;
      return Dialog(
        backgroundColor: c.background,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        insetPadding: EdgeInsets.symmetric(
          horizontal: AppPlatform.isMobile ? 14 : 24,
          vertical: 24,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: c.border),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(26, 24, 26, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              c.accent,
                              c.accent.withValues(alpha: 0.72),
                            ],
                          ),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        alignment: Alignment.center,
                        child: Icon(
                          Icons.newspaper_rounded,
                          size: 23,
                          color: c.onAccent,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'deer',
                              style: TextStyle(
                                fontSize: 21,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.4,
                                color: c.text,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              tr('about.tagline'),
                              style: TextStyle(fontSize: 12, color: c.muted),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: tr('system.close'),
                        onPressed: () => Navigator.of(context).pop(),
                        icon: Icon(
                          Icons.close_rounded,
                          size: 18,
                          color: c.faint,
                        ),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(
                          width: 28,
                          height: 28,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 22),
                  _feature(
                    c,
                    icon: Icons.rss_feed_rounded,
                    title: tr('about.feed_title'),
                    body: tr('about.feed_body'),
                  ),
                  const SizedBox(height: 8),
                  _feature(
                    c,
                    icon: Icons.auto_stories_rounded,
                    title: tr('about.read_title'),
                    body: tr('about.read_body'),
                  ),
                  const SizedBox(height: 8),
                  _feature(
                    c,
                    icon: Icons.qr_code_rounded,
                    title: tr('about.discover_title'),
                    body: tr('about.discover_body'),
                  ),
                  const SizedBox(height: 18),
                  Divider(height: 1, color: c.border),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      _linkButton(
                        c,
                        icon: Icons.language_rounded,
                        label: tr('about.link_website'),
                        url: settings.websiteUrl,
                      ),
                      _linkButton(
                        c,
                        icon: Icons.home_outlined,
                        label: tr('about.link_homepage'),
                        url: settings.homepageUrl,
                      ),
                      _linkButton(
                        c,
                        icon: Icons.favorite_outline,
                        label: tr('about.link_sponsor'),
                        url: settings.sponsorUrl,
                      ),
                      _linkButton(
                        c,
                        icon: Icons.explore_outlined,
                        label: tr('about.link_discover'),
                        url: settings.discoverUrl,
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Center(
                    child: Text(
                      version.isEmpty
                          ? tr('about.version')
                          : '${tr('about.version')} $version',
                      style: TextStyle(fontSize: 11, color: c.faint),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

Widget _linkButton(
  AppColors c, {
  required IconData icon,
  required String label,
  required String url,
}) {
  return Expanded(
    child: InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () =>
          launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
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
              child: Icon(icon, size: 19, color: c.accent),
            ),
            const SizedBox(height: 6),
            Text(label, style: TextStyle(fontSize: 11, color: c.muted)),
          ],
        ),
      ),
    ),
  );
}

Widget _feature(
  AppColors c, {
  required IconData icon,
  required String title,
  required String body,
}) {
  return Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: c.panel,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: c.border),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: c.accent.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(9),
          ),
          alignment: Alignment.center,
          child: Icon(icon, size: 17, color: c.accent),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: c.text,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                body,
                style: TextStyle(fontSize: 12, height: 1.5, color: c.muted),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
