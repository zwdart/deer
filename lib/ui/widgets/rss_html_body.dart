import 'package:flutter/material.dart';
import 'package:flutter_html/flutter_html.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:url_launcher/url_launcher.dart';

import '../theme.dart';
import 'rss_cards.dart';

const String _imgMarker = 'deer-img-src';

sealed class RssBlock;

/// 一段仍然适合交给 flutter_html 排版的正文。
class RssTextBlock implements RssBlock {
  final String html;

  RssTextBlock(this.html);
}

/// 单独成块的配图，交给整宽的缓存图片组件，避免原始尺寸溢出。
class RssImageBlock implements RssBlock {
  final String url;

  RssImageBlock(this.url);
}

/// 把正文里的图片拆出来单独渲染：flutter_html 3 的图片会按原始尺寸排版，
/// 宽图会溢出，这里统一改成整宽卡片，其余片段仍交给 Html 排版。
List<RssBlock> splitRssHtml(String input, {String? baseUrl}) {
  final blocks = <RssBlock>[];
  late final dom.DocumentFragment fragment;
  try {
    fragment = html_parser.parseFragment(input);
  } catch (_) {
    return [if (input.trim().isNotEmpty) RssTextBlock(input)];
  }

  for (final img in fragment.querySelectorAll('img').toList()) {
    // 懒加载站点的 src 常是 data: 占位图，真图在 data-src / data-original。
    // 优先选能解析成 http(s) 的地址，离线仓库存的也是同一地址。
    final candidates = [
      img.attributes['src'],
      img.attributes['data-src'],
      img.attributes['data-original'],
    ];
    var raw = '';
    for (final candidate in candidates) {
      final value = (candidate ?? '').trim();
      if (value.isEmpty) continue;
      final resolved = _absolute(value, baseUrl);
      final uri = Uri.tryParse(resolved);
      if (uri != null && (uri.isScheme('http') || uri.isScheme('https'))) {
        raw = value;
        break;
      }
      if (raw.isEmpty) raw = value;
    }
    // 顶层节点的 parent 是 DocumentFragment，`parent` 只返回 Element，
    // 这里必须用 parentNode，否则正文开头的图片会被当成无父节点删掉。
    if (raw.isEmpty || img.parentNode == null) {
      img.remove();
      continue;
    }
    img.replaceWith(
      dom.Element.tag(_imgMarker)..attributes['src'] = _absolute(raw, baseUrl),
    );
  }

  final buffer = <dom.Node>[];
  void flush() {
    if (buffer.isEmpty) return;
    // Node.toString() 只是调试表示（文本会带引号、元素只有开标签），
    // 必须交给 html 包的序列化器生成真正的 HTML。
    final wrapper = dom.Element.tag('div');
    wrapper.nodes.addAll(buffer);
    buffer.clear();
    final html = wrapper.innerHtml.trim();
    if (html.isEmpty) return;
    blocks.add(RssTextBlock(html));
  }

  void walk(dom.Node node) {
    if (node is dom.Element) {
      if (node.localName == _imgMarker) {
        flush();
        final url = node.attributes['src'] ?? '';
        if (url.isNotEmpty) blocks.add(RssImageBlock(url));
        return;
      }
      if (node.querySelector(_imgMarker) != null) {
        for (final child in node.nodes.toList()) {
          walk(child);
        }
        return;
      }
    }
    buffer.add(node);
  }

  for (final node in fragment.nodes.toList()) {
    walk(node);
  }
  flush();
  return blocks;
}

String _absolute(String src, String? baseUrl) {
  final uri = Uri.tryParse(src);
  if (uri == null) return src;
  if (uri.hasScheme) return src;
  final base = baseUrl == null ? null : Uri.tryParse(baseUrl);
  if (base == null || !base.hasScheme) return src;
  try {
    return base.resolveUri(uri).toString();
  } catch (_) {
    return src;
  }
}

/// 正文 Sliver：每段文本/图片是独立列表项，滑到视口附近才构建并发起下载。
/// 详情页之前用 Column 一次性挂载所有图片，长文会瞬间发起几十个请求。
class RssHtmlSliver extends StatefulWidget {
  final String html;
  final String? baseUrl;
  final double fontSize;
  final double lineHeight;
  final bool showImages;
  final EdgeInsetsGeometry padding;

  const RssHtmlSliver({
    super.key,
    required this.html,
    required this.fontSize,
    required this.lineHeight,
    this.baseUrl,
    this.showImages = true,
    this.padding = EdgeInsets.zero,
  });

  @override
  State<RssHtmlSliver> createState() => _RssHtmlSliverState();
}

class _RssHtmlSliverState extends State<RssHtmlSliver> {
  /// HTML 解析（含图片拆分）是长文详情页里最贵的一步，
  /// 缓存下来，只有正文真的变了才重新解析，避免重建时反复 parse。
  late List<RssBlock> _blocks;

  @override
  void initState() {
    super.initState();
    _blocks = splitRssHtml(widget.html, baseUrl: widget.baseUrl);
  }

  @override
  void didUpdateWidget(covariant RssHtmlSliver oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.html != widget.html || oldWidget.baseUrl != widget.baseUrl) {
      _blocks = splitRssHtml(widget.html, baseUrl: widget.baseUrl);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    final fontSize = widget.fontSize;
    final blocks = _blocks;
    if (blocks.isEmpty) {
      return SliverPadding(
        padding: widget.padding,
        sliver: SliverToBoxAdapter(
          child: Text(
            ' ',
            style: TextStyle(
                fontSize: fontSize, height: widget.lineHeight, color: c.muted),
          ),
        ),
      );
    }
    final styles = _styles(c, fontSize, widget.lineHeight);
    return SliverPadding(
      padding: widget.padding,
      sliver: SliverList.builder(
        itemCount: blocks.length,
        itemBuilder: (context, index) {
          final block = blocks[index];
          if (block is RssImageBlock) {
            if (!widget.showImages) return const SizedBox.shrink();
            return Padding(
              padding: EdgeInsets.symmetric(vertical: fontSize * 0.6),
              child: DetailImage(url: block.url, radius: 12),
            );
          }
          final text = block as RssTextBlock;
          // 每个文本块单独隔离重绘，滚动时不会整篇一起重绘。
          return RepaintBoundary(
            child: Html(
              data: text.html,
              style: styles,
              onLinkTap: (url, attributes, element) {
                _openLink(url ?? attributes['href']);
              },
            ),
          );
        },
      ),
    );
  }

  void _openLink(String? link) {
    final value = link;
    if (value == null) return;
    final uri = Uri.tryParse(value);
    if (uri == null || !uri.hasScheme) return;
    launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}

Map<String, Style> _styles(AppColors c, double fontSize, double lineHeight) {
  final base = Style(
    fontSize: FontSize(fontSize),
    lineHeight: LineHeight(lineHeight),
    color: c.text,
    margin: Margins.zero,
    padding: HtmlPaddings.zero,
  );
  return {
    'body': base,
    'p': base.copyWith(margin: Margins.symmetric(vertical: fontSize * 0.55)),
    'h1': base.copyWith(
      fontSize: FontSize(fontSize * 1.3),
      fontWeight: FontWeight.w700,
      margin: Margins.symmetric(vertical: fontSize * 0.6),
    ),
    'h2': base.copyWith(
      fontSize: FontSize(fontSize * 1.18),
      fontWeight: FontWeight.w700,
      margin: Margins.symmetric(vertical: fontSize * 0.55),
    ),
    'h3': base.copyWith(
      fontSize: FontSize(fontSize * 1.08),
      fontWeight: FontWeight.w600,
      margin: Margins.symmetric(vertical: fontSize * 0.5),
    ),
    'a': base.copyWith(color: c.accent),
    'li': base.copyWith(margin: Margins.symmetric(vertical: fontSize * 0.2)),
    'blockquote': base.copyWith(
      color: c.muted,
      border: Border(left: BorderSide(color: c.accent, width: 3)),
      margin: Margins.symmetric(vertical: fontSize * 0.55),
      padding: HtmlPaddings.only(left: 12),
    ),
    'pre': base.copyWith(
      fontSize: FontSize(fontSize * 0.86),
      backgroundColor: c.panel,
      padding: HtmlPaddings.all(10),
    ),
    'code': base.copyWith(fontSize: FontSize(fontSize * 0.86)),
    'img': base.copyWith(display: Display.none),
  };
}
