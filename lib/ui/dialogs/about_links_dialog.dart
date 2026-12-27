import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/i18n.dart';
import '../../core/rss_settings.dart';
import '../../state/rss_controller.dart';
import '../theme.dart';

/// 编辑「关于 deer」弹框里四个快捷入口的地址。
Future<void> showAboutLinksDialog(BuildContext context) {
  final rss = context.read<RssController>();
  final settings = rss.settings;
  final fields = <_LinkField>[
    _LinkField(
      icon: Icons.language_rounded,
      labelKey: 'about.link_website',
      controller: TextEditingController(text: settings.websiteUrl),
      fallback: RssSettings.defaultWebsiteUrl,
    ),
    _LinkField(
      icon: Icons.storefront_outlined,
      labelKey: 'about.link_homepage',
      controller: TextEditingController(text: settings.homepageUrl),
      fallback: RssSettings.defaultHomepageUrl,
    ),
    _LinkField(
      icon: Icons.favorite_outline,
      labelKey: 'about.link_sponsor',
      controller: TextEditingController(text: settings.sponsorUrl),
      fallback: RssSettings.defaultSponsorUrl,
    ),
    _LinkField(
      icon: Icons.explore_outlined,
      labelKey: 'about.link_discover',
      controller: TextEditingController(text: settings.discoverUrl),
      fallback: RssSettings.defaultDiscoverUrl,
    ),
  ];

  return showDialog<void>(
    context: context,
    builder: (context) {
      final c = appColors(context);
      return Dialog(
        backgroundColor: c.background,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: c.border),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 22, 24, 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(Icons.link_rounded, size: 20, color: c.accent),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          tr('about.links_title'),
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: c.text,
                          ),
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
                  const SizedBox(height: 6),
                  Text(
                    tr('about.links_hint'),
                    style: TextStyle(fontSize: 12, color: c.muted, height: 1.4),
                  ),
                  const SizedBox(height: 16),
                  for (final field in fields) ...[
                    TextField(
                      controller: field.controller,
                      keyboardType: TextInputType.url,
                      decoration: InputDecoration(
                        labelText: tr(field.labelKey),
                        prefixIcon: Icon(field.icon, size: 18),
                        isDense: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      TextButton(
                        onPressed: () {
                          for (final field in fields) {
                            field.controller.text = field.fallback;
                          }
                        },
                        child: Text(tr('about.links_reset')),
                      ),
                      const Spacer(),
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: Text(tr('ui.cancel')),
                      ),
                      const SizedBox(width: 4),
                      FilledButton(
                        onPressed: () async {
                          await rss.update((s) {
                            s.websiteUrl = _normalize(
                              fields[0].controller.text,
                              fields[0].fallback,
                            );
                            s.homepageUrl = _normalize(
                              fields[1].controller.text,
                              fields[1].fallback,
                            );
                            s.sponsorUrl = _normalize(
                              fields[2].controller.text,
                              fields[2].fallback,
                            );
                            s.discoverUrl = _normalize(
                              fields[3].controller.text,
                              fields[3].fallback,
                            );
                          });
                          if (context.mounted) Navigator.of(context).pop();
                        },
                        child: Text(tr('ui.save')),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  ).whenComplete(() {
    for (final field in fields) {
      field.controller.dispose();
    }
  });
}

String _normalize(String raw, String fallback) {
  final value = raw.trim();
  if (value.isEmpty) return fallback;
  if (value.startsWith('http://') || value.startsWith('https://')) {
    return value;
  }
  return 'https://$value';
}

class _LinkField {
  final IconData icon;
  final String labelKey;
  final TextEditingController controller;
  final String fallback;

  _LinkField({
    required this.icon,
    required this.labelKey,
    required this.controller,
    required this.fallback,
  });
}
