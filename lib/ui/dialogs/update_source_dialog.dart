import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/i18n.dart';
import '../../state/rss_controller.dart';
import '../theme.dart';

/// 编辑版本更新源地址。留空使用 GitHub 官方更新。
Future<void> showUpdateSourceDialog(BuildContext context) {
  final rss = context.read<RssController>();
  final controller = TextEditingController(text: rss.settings.updateBaseUrl);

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
                      Icon(Icons.dns_outlined, size: 20, color: c.accent),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          tr('update.source_title'),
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
                    tr('update.source_hint'),
                    style: TextStyle(fontSize: 12, color: c.muted, height: 1.4),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: controller,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: InputDecoration(
                      labelText: tr('update.source_label'),
                      hintText: tr('update.source_placeholder'),
                      hintStyle: TextStyle(color: c.faint),
                      prefixIcon: Icon(Icons.link_rounded, size: 18),
                      isDense: true,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      TextButton(
                        onPressed: () => controller.clear(),
                        child: Text(tr('update.source_reset')),
                      ),
                      const Spacer(),
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: Text(tr('ui.cancel')),
                      ),
                      const SizedBox(width: 4),
                      FilledButton(
                        onPressed: () async {
                          await rss.update(
                            (s) => s.updateBaseUrl = _normalize(controller.text),
                          );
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
  ).whenComplete(controller.dispose);
}

String _normalize(String raw) {
  final value = raw.trim().replaceAll(RegExp(r'/+$'), '');
  if (value.isEmpty) return '';
  if (value.startsWith('http://') || value.startsWith('https://')) {
    return value;
  }
  return 'https://$value';
}
