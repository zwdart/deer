import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../rss/rss_probe.dart';
import '../theme.dart';

/// 订阅源检测结果：检测中 / 成功（文章数 + 前几条标题）/ 失败（原因 + 重试）。
///
/// 详情弹框和手动添加 URL 共用这一块，保证两处的反馈一致。
class FeedProbePanel extends StatelessWidget {
  final bool checking;
  final FeedProbeResult? result;
  final VoidCallback onRetry;

  const FeedProbePanel({
    super.key,
    this.checking = false,
    this.result,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    if (!checking && result == null) return const SizedBox.shrink();
    final c = appColors(context);

    if (checking) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2, color: c.accent),
            ),
            const SizedBox(width: 10),
            Text(
              tr('rss.probing'),
              style: TextStyle(fontSize: 12, color: c.muted),
            ),
          ],
        ),
      );
    }

    final probe = result!;
    if (!probe.ok) {
      return Container(
        margin: const EdgeInsets.only(top: 6),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: c.danger.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: c.danger.withValues(alpha: 0.25)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(
                trf('rss.probe_failed__arg_0', [probe.error ?? '']),
                style: TextStyle(fontSize: 12, height: 1.4, color: c.danger),
              ),
            ),
            TextButton(
              onPressed: onRetry,
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 24),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                tr('ui.retry'),
                style: TextStyle(fontSize: 12, color: c.danger),
              ),
            ),
          ],
        ),
      );
    }

    final count = probe.articleCount;
    return Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: c.panel,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            count > 0
                ? trf('rss.probe_ok__arg_0', [count])
                : tr('rss.probe_empty'),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: c.accent,
            ),
          ),
          for (final article in probe.preview) ...[
            const SizedBox(height: 5),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.article_outlined, size: 12, color: c.faint),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    article.title.trim().isEmpty
                        ? article.link
                        : article.title.trim(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: c.muted),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
