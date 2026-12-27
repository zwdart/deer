import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/i18n.dart';
import '../../core/rss_models.dart';
import '../../rss/pubrss_client.dart';
import '../../state/rss_controller.dart';
import '../adaptive.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';

/// 扫码/图片识别后的订阅源详情页：读取服务端公开元数据，一键关注到本地。
class PubrssShareScreen extends StatefulWidget {
  /// 二维码解析出的原始内容，可以是分享 URL 或纯 rssid。
  final String raw;

  const PubrssShareScreen({super.key, required this.raw});

  @override
  State<PubrssShareScreen> createState() => _PubrssShareScreenState();
}

class _PubrssShareScreenState extends State<PubrssShareScreen> {
  RecommendedFeed? _feed;

  /// 实际读到数据的服务器，用于标注来源。
  String? _server;

  /// 来源服务器不是本地设置里的那台（即别人自建的部署）。
  bool _remoteServer = false;
  String? _error;
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final settings = context.read<RssController>().settings;
      final baseUrl = settings.activePubrss.baseUrl;
      final result = await PubrssClient(
        appKey: '',
        appSecret: '',
        baseUrl: baseUrl,
      ).fetchSharedSource(widget.raw);
      if (!mounted) return;
      setState(() {
        _feed = result.feed;
        _server = result.server;
        _remoteServer = !_sameOrigin(result.server, baseUrl);
        _loading = false;
      });
    } on PubrssException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = tr('ui.load_failed');
        _loading = false;
      });
    }
  }

  Future<void> _subscribe(RssController rss) async {
    final feed = _feed;
    if (feed == null || _busy) return;
    setState(() => _busy = true);
    final result = await rss.addFeed(feed.url, title: feed.name);
    if (!mounted) return;
    setState(() => _busy = false);
    if (result == null) {
      final message = rss.error ?? tr('device.could_not_add_it_check_the_url');
      rss.clearError();
      showAppSnack(context, message);
    } else {
      showAppSnack(context, trf('rss.subscribed_to__arg_0', [feed.name]));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    final rss = context.watch<RssController>();
    final feed = _feed;
    final existing = feed == null ? null : _existing(rss, feed.url);

    return Scaffold(
      appBar: DeerAppBar(
        title: Text(tr('rss.scan_follow_title')),
        actions: [
          IconButton(
            tooltip: tr('ui.refresh'),
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.link_off, size: 44, color: c.muted),
                    const SizedBox(height: 16),
                    Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: c.muted, fontSize: 14),
                    ),
                    const SizedBox(height: 18),
                    FilledButton.tonal(
                      onPressed: _load,
                      child: Text(tr('ui.retry')),
                    ),
                  ],
                ),
              ),
            )
          : feed == null
          ? const SizedBox.shrink()
          : SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _header(feed, c),
                      const SizedBox(height: 18),
                      if (feed.description.isNotEmpty)
                        SelectableText(
                          feed.description,
                          style: TextStyle(
                            fontSize: 14,
                            height: 1.6,
                            color: c.muted,
                          ),
                        ),
                      if (feed.note.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Text(
                          tr('rss.feed_note'),
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: c.faint,
                          ),
                        ),
                        const SizedBox(height: 4),
                        SelectableText(
                          feed.note,
                          style: TextStyle(
                            fontSize: 14,
                            height: 1.6,
                            color: c.muted,
                          ),
                        ),
                      ],
                      const SizedBox(height: 18),
                      if (_server != null)
                        _infoRow(
                          tr('rss.source_server'),
                          _serverLabel,
                          c,
                          note: _remoteServer
                              ? tr('rss.source_server_remote')
                              : null,
                        ),
                      _infoRow(tr('rss.feed_url'), feed.url, c),
                      if (feed.siteUrl.isNotEmpty)
                        _infoRow(tr('rss.website'), feed.siteUrl, c),
                      if (feed.category.isNotEmpty)
                        _infoRow(tr('rss.category'), feed.category, c),
                      if (feed.language.isNotEmpty)
                        _infoRow(tr('rss.language'), feed.language, c),
                      if (feed.tags.isNotEmpty)
                        _infoRow(tr('rss.tags'), feed.tags, c),
                      const SizedBox(height: 26),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: existing != null || _busy
                              ? null
                              : () => _subscribe(rss),
                          icon: _busy
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : Icon(
                                  existing != null ? Icons.check : Icons.add,
                                  size: 18,
                                ),
                          label: Text(
                            existing != null
                                ? tr('rss.followed')
                                : tr('rss.scan_follow'),
                          ),
                        ),
                      ),
                      if (existing != null && existing.id != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: TextButton(
                            onPressed: () async {
                              await rss.openScope(
                                RssScope.feed,
                                feedId: existing.id,
                              );
                              if (context.mounted) Navigator.pop(context);
                            },
                            child: Text(tr('rss.view_articles')),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }

  Widget _header(RecommendedFeed feed, AppColors c) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(
            color: c.accent.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(15),
            border: Border.all(color: c.accent.withValues(alpha: 0.25)),
          ),
          alignment: Alignment.center,
          child: Text(
            feed.name.trim().isEmpty ? 'R' : feed.name.trim().substring(0, 1),
            style: TextStyle(
              fontSize: 21,
              fontWeight: FontWeight.w700,
              color: c.accent,
            ),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                feed.name,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: c.text,
                ),
              ),
              const SizedBox(height: 5),
              Text(feed.host, style: TextStyle(fontSize: 12, color: c.faint)),
            ],
          ),
        ),
      ],
    );
  }

  /// 来源服务器的展示文案：域名，带非默认端口时一并显示。
  String get _serverLabel {
    final uri = Uri.tryParse(_server ?? '');
    if (uri == null || uri.host.isEmpty) return _server ?? '';
    return uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;
  }

  /// 两个服务地址是否同一来源：忽略大小写、结尾斜杠与默认端口。
  static bool _sameOrigin(String a, String b) {
    String norm(String value) {
      var s = value.trim().toLowerCase();
      while (s.endsWith('/')) {
        s = s.substring(0, s.length - 1);
      }
      if (s.startsWith('https://') && s.endsWith(':443')) {
        s = s.substring(0, s.length - 4);
      } else if (s.startsWith('http://') && s.endsWith(':80')) {
        s = s.substring(0, s.length - 3);
      }
      return s;
    }

    return norm(a) == norm(b);
  }

  Widget _infoRow(String label, String value, AppColors c, {String? note}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(fontSize: 12, color: c.faint)),
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: SelectableText(
                  value,
                  style: TextStyle(fontSize: 13, color: c.text),
                ),
              ),
              if (note != null) ...[
                const SizedBox(width: 8),
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Text(
                    note,
                    style: TextStyle(fontSize: 11, color: c.faint),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  FeedSource? _existing(RssController rss, String url) {
    String norm(String s) {
      var v = s.trim().toLowerCase();
      if (v.startsWith('https://')) v = v.substring(8);
      if (v.startsWith('http://')) v = v.substring(7);
      if (v.endsWith('/')) v = v.substring(0, v.length - 1);
      return v;
    }

    final target = norm(url);
    for (final f in rss.feeds) {
      if (norm(f.url) == target) return f;
    }
    return null;
  }
}
