import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../theme.dart';
import 'about_links.dart';

/// 「关于」弹框里的一条说明：圆形图标 + 文字。
class FeatureAboutPoint {
  final IconData icon;
  final String text;

  const FeatureAboutPoint({required this.icon, required this.text});
}

/// 功能页统一的「关于」弹框：标题区、说明列表和底部「关于 deer」卡片。
Future<void> showFeatureAboutDialog(
  BuildContext context, {
  required IconData icon,
  required String title,
  required String subtitle,
  required List<FeatureAboutPoint> points,
}) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) {
      final colors = appColors(dialogContext);
      return Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: 360,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(dialogContext).height * 0.78,
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: colors.accent.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: colors.accent.withValues(alpha: 0.26),
                          ),
                        ),
                        alignment: Alignment.center,
                        child: Icon(icon, size: 20, color: colors.accent),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: colors.text,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              subtitle,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: colors.faint,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: tr('system.close'),
                        onPressed: () => Navigator.pop(dialogContext),
                        icon: Icon(Icons.close, size: 18, color: colors.muted),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Flexible(
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final point in points)
                            _AboutPoint(icon: point.icon, text: point.text),
                          const SizedBox(height: 12),
                          const AboutDeerCard(),
                        ],
                      ),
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

class _AboutPoint extends StatelessWidget {
  final IconData icon;
  final String text;

  const _AboutPoint({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    final colors = appColors(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: colors.accent.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Icon(icon, size: 14, color: colors.accent),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(
                text,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.5,
                  color: colors.muted,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
