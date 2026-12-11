import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_html/flutter_html.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:url_launcher/url_launcher.dart';

import '../theme.dart';
import 'rss_cards.dart';

const String _imgMarker = 'deer-img-src';

/// 空白、零宽空格等不可见字符：只含这些字符的 <p> 视作占位段落。
final RegExp _invisibleChars = RegExp(r'[\s\u200b]');

/// 节点里是否还有可见内容。
/// 公众号源常用 `<p><br/></p>` 占位，一个空段落会独占一整行，
/// 是正文间隔过大的主因。图片/分隔线/表格等算内容，不会误删。
bool _hasVisibleContent(dom.Node node) {
  if (node is dom.Text) {
    return node.text.replaceAll(_invisibleChars, '').isNotEmpty;
  }
  if (node is dom.Element) {
    // 图片在上面已被换成占位元素，必须算内容，否则会连图一起丢掉。
    if (node.localName == _imgMarker) return true;
    // 这些元素自身就是有意义的内容。
    const meaningful = {
      'img',
      'hr',
      'table',
      'svg',
      'canvas',
      'iframe',
      'video',
      'audio',
    };
    if (meaningful.contains(node.localName)) return true;
    // <br> 只是正文中间的换行，不算内容；其余元素递归检查子节点。
    if (node.localName == 'br') return false;
    for (final child in node.nodes) {
      if (_hasVisibleContent(child)) return true;
    }
  }
  return false;
}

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

  // 只含 <br>/空白的占位段落会独占一整行，是公众号源正文间隔过大的主因。
  // 在整棵树上过滤，<section>/<div> 里嵌套的空段落也能一起清掉。
  for (final p in fragment.querySelectorAll('p').toList()) {
    if (!_hasVisibleContent(p)) p.remove();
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

/// 全屏看图的图片序列：封面图排在前面，正文图按出现顺序接上，按 URL 去重。
/// 封面图常常和正文首图是同一张，去重后滑到第二张不会重复。
List<String> mergeGalleryImages(
  List<String> leading,
  Iterable<RssBlock> blocks,
) {
  final out = <String>[];
  final seen = <String>{};
  void add(String url) {
    final value = url.trim();
    if (value.isEmpty) return;
    if (seen.add(value)) out.add(value);
  }

  for (final url in leading) {
    add(url);
  }
  for (final block in blocks) {
    if (block is RssImageBlock) add(block.url);
  }
  return out;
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

  /// 正文之外的图（详情页顶部的封面图），排在看图序列的最前面。
  final List<String> leadingImages;

  /// 点击正文图片：回调携带该文章的完整图片序列与当前图下标。
  /// 为空时图片只做展示，不响应点击。
  final void Function(List<String> urls, int index)? onImageTap;

  /// 图片序列算出后回调一次，方便页面把封面图的点击也接到同一序列上。
  final ValueChanged<List<String>>? onImagesReady;

  const RssHtmlSliver({
    super.key,
    required this.html,
    required this.fontSize,
    required this.lineHeight,
    this.baseUrl,
    this.showImages = true,
    this.padding = EdgeInsets.zero,
    this.leadingImages = const [],
    this.onImageTap,
    this.onImagesReady,
  });

  @override
  State<RssHtmlSliver> createState() => _RssHtmlSliverState();
}

class _RssHtmlSliverState extends State<RssHtmlSliver> {
  /// HTML 解析（含图片拆分）是长文详情页里最贵的一步，
  /// 缓存下来，只有正文真的变了才重新解析，避免重建时反复 parse。
  late List<RssBlock> _blocks;

  /// 全屏看图用的有序序列：封面图 + 正文图，按 URL 去重。
  late List<String> _imageUrls;

  @override
  void initState() {
    super.initState();
    _parse();
  }

  void _parse() {
    _blocks = splitRssHtml(widget.html, baseUrl: widget.baseUrl);
    _imageUrls = mergeGalleryImages(widget.leadingImages, _blocks);
    final ready = widget.onImagesReady;
    if (ready != null) {
      // 不能在 build 期间同步回调，交给下一帧。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ready(_imageUrls);
      });
    }
  }

  @override
  void didUpdateWidget(covariant RssHtmlSliver oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.html != widget.html ||
        oldWidget.baseUrl != widget.baseUrl ||
        !listEquals(oldWidget.leadingImages, widget.leadingImages)) {
      _parse();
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
              fontSize: fontSize,
              height: widget.lineHeight,
              color: c.muted,
            ),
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
            final tap = widget.onImageTap;
            return Padding(
              padding: EdgeInsets.symmetric(vertical: fontSize * 0.6),
              child: DetailImage(
                url: block.url,
                radius: 12,
                onTap: tap == null
                    ? null
                    : () => tap(_imageUrls, _imageUrls.indexOf(block.url)),
              ),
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
  // 行盒之间靠 lineHeight 撑开，文字之间实际留白约 (lineHeight - 1) 个字高。
  // 段间距取这个留白的 1.3 倍：比行间距稍大，肉眼能分出段落又不至于松散。
  // 跟随字号/行高设置自适应，相邻 margin 折叠后取单份即可。
  final paragraphGap = fontSize * (lineHeight - 1) * 1.3;
  final paragraphStyle = base.copyWith(
    margin: Margins.symmetric(vertical: paragraphGap),
  );
  // 微信公众号正文用 class/label 标记标题，而不是标准的 h1/h2。
  // flutter_html 3 的选择器走 html 包的 qs.matches，支持 class 与属性选择器；
  // 这些规则必须放在 'p' 之后，merge 时才能覆盖基础段落样式。
  final bigTitleStyle = paragraphStyle.copyWith(
    fontSize: FontSize(fontSize * 1.22),
    fontWeight: FontWeight.w700,
  );
  final smallTitleStyle = paragraphStyle.copyWith(
    fontSize: FontSize(fontSize * 1.1),
    fontWeight: FontWeight.w600,
  );
  final imageNoteStyle = paragraphStyle.copyWith(
    fontSize: FontSize(fontSize * 0.9),
    color: c.muted,
  );
  return {
    'body': base,
    'p': paragraphStyle,
    '.text-big-title': bigTitleStyle,
    '[label="大标题"]': bigTitleStyle,
    '.text-sm-title': smallTitleStyle,
    '[label="小标题"]': smallTitleStyle,
    '.text-img-note': imageNoteStyle,
    '[label="图片备注"]': imageNoteStyle,
    'h1': base.copyWith(
      fontSize: FontSize(fontSize * 1.3),
      fontWeight: FontWeight.w700,
      margin: Margins.symmetric(vertical: fontSize * 0.1),
    ),
    'h2': base.copyWith(
      fontSize: FontSize(fontSize * 1.18),
      fontWeight: FontWeight.w700,
      margin: Margins.symmetric(vertical: fontSize * 0.1),
    ),
    'h3': base.copyWith(
      fontSize: FontSize(fontSize * 1.08),
      fontWeight: FontWeight.w600,
      margin: Margins.symmetric(vertical: fontSize * 0.1),
    ),
    'a': base.copyWith(color: c.accent),
    'li': base.copyWith(margin: Margins.symmetric(vertical: fontSize * 0.1)),
    'blockquote': base.copyWith(
      color: c.muted,
      border: Border(left: BorderSide(color: c.accent, width: 3)),
      margin: Margins.symmetric(vertical: fontSize * 0.1),
      padding: HtmlPaddings.only(left: 12),
    ),
    'pre': base.copyWith(
      fontSize: FontSize(fontSize * 0.86),
      backgroundColor: c.panel,
      padding: HtmlPaddings.symmetric(horizontal: 10, vertical: 2),
    ),
    'code': base.copyWith(fontSize: FontSize(fontSize * 0.86)),
    'img': base.copyWith(display: Display.none),
  };
}
