import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_html/flutter_html.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:url_launcher/url_launcher.dart';

import '../../core/i18n.dart';
import '../../core/image_urls.dart';
import '../theme.dart';
import 'rss_cards.dart';

const String _imgMarker = 'deer-img-src';
const String _codeMarker = 'deer-code-block';
const String _tableMarker = 'deer-table-block';
const String _embedMarker = 'deer-embed-src';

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
    // 图片/代码/表格/嵌入内容在上面已被换成占位元素，必须算内容，
    // 否则会连内容一起丢掉。
    if (node.localName == _imgMarker ||
        node.localName == _codeMarker ||
        node.localName == _tableMarker ||
        node.localName == _embedMarker) {
      return true;
    }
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

  /// 原始 alt/title：加载失败时能说明这张图是什么，不至于只剩一个破图标。
  final String alt;

  RssImageBlock(this.url, [this.alt = '']);
}

/// 站外视频/播放器：flutter_html 不支持 iframe，整块内容会被丢掉，
/// 这里降级成一张「在浏览器中打开」的卡片。
class RssEmbedBlock implements RssBlock {
  final String url;

  RssEmbedBlock(this.url);
}

/// 单独成块的代码：Hugo（Chroma）把代码排成「行号列 + 代码列」的双 pre 表格，
/// flutter_html 会把整块排成一片空白，长行也没有滚动。
/// 这里抽成纯文本，用等宽字体横向滚动的面板自己渲染。
class RssCodeBlock implements RssBlock {
  final String code;
  final String language;

  RssCodeBlock(this.code, [this.language = '']);
}

/// 表格单元格：保留片段 HTML，渲染时仍交给 Html，粗体与行内代码不会丢。
class RssTableCell {
  final String html;

  /// 表头单元格（<th>）：内容加粗、底色用面板色。
  final bool header;

  const RssTableCell(this.html, {this.header = false});
}

/// 表格块：flutter_html 3 不支持 table，整块内容会被直接吞掉（正文里最常见的丢内容），
/// 所以先拆成行与单元格，再按行列自己排版。
class RssTableBlock implements RssBlock {
  final List<List<RssTableCell>> rows;

  RssTableBlock(this.rows);
}

/// 图片地址：懒加载站点的 src 常是 data: 占位图，真图在 data-src / srcset 里。
/// 优先选能解析成 http(s) 的地址，离线仓库存的也是同一地址。
String? _imageUrl(dom.Element img, String? baseUrl) {
  final candidates = imageSrcCandidates(img.attributes);
  // <picture><source srcset> 里的地址比 img 自己的 src 更可信，补在候选末尾。
  final picture = img.parent;
  if (picture != null && picture.localName == 'picture') {
    for (final source in picture.querySelectorAll('source')) {
      final fromSet = imageSrcFromSrcset(source.attributes['srcset']);
      if (fromSet != null) candidates.add(fromSet);
    }
  }
  var raw = '';
  for (final candidate in candidates) {
    final value = candidate.trim();
    if (value.isEmpty) continue;
    final resolved = _absolute(value, baseUrl);
    final uri = Uri.tryParse(resolved);
    if (uri != null && (uri.isScheme('http') || uri.isScheme('https'))) {
      raw = value;
      break;
    }
    if (raw.isEmpty) raw = value;
  }
  return raw.isEmpty ? null : _absolute(raw, baseUrl);
}

/// 向上找最近的 table：嵌套表格的行/单元格不能算到外层表格里。
dom.Element? _ownerTable(dom.Node node) {
  var parent = node.parentNode;
  while (parent != null) {
    if (parent is dom.Element && parent.localName == 'table') return parent;
    parent = parent.parentNode;
  }
  return null;
}

/// 代码块里真正装代码的元素：Hugo 行号表格里代码在最后一列，
/// 普通 <pre> 则是它自己。
dom.Element _codeSource(dom.Element root) {
  final candidates = <dom.Element>[
    if (root.localName == 'pre') root,
    ...root.querySelectorAll('pre'),
  ];
  if (candidates.isEmpty) return root;
  for (final pre in candidates) {
    final code = pre.querySelector('code');
    if (code != null && code.classes.any((c) => c.startsWith('language-'))) {
      return pre;
    }
  }
  return candidates.last;
}

/// 抽代码纯文本：保留原始换行与缩进，只去掉首尾的空行。
String _codeText(dom.Element source) {
  final holder = source.localName == 'pre'
      ? (source.querySelector('code') ?? source)
      : source;
  final text = holder.text.replaceAll('\r\n', '\n');
  return text
      .replaceFirst(RegExp(r'^\n+'), '')
      .replaceFirst(RegExp(r'\n+$'), '');
}

String _codeLanguage(dom.Element source) {
  final code = source.querySelector('code');
  final declared = (code?.attributes['data-lang'] ?? '').trim();
  if (declared.isNotEmpty) return declared;
  for (final name in code?.classes ?? const <String>{}) {
    if (name.startsWith('language-')) {
      return name.substring('language-'.length);
    }
  }
  return (source.attributes['data-lang'] ?? '').trim();
}

/// 单元格里的图片保留成 <img>（表格内不拆块），只把地址补成绝对路径。
void _resolveImages(dom.Element root, String? baseUrl) {
  for (final img in root.querySelectorAll('img').toList()) {
    final url = _imageUrl(img, baseUrl);
    if (url == null) {
      img.remove();
      continue;
    }
    img
      ..attributes['src'] = url
      ..attributes.remove('data-src')
      ..attributes.remove('data-original');
  }
}

/// iframe / video / audio 的播放地址。
String? _mediaSrc(dom.Element element) {
  final direct = (element.attributes['src'] ?? '').trim();
  if (direct.isNotEmpty) return direct;
  for (final source in element.querySelectorAll('source')) {
    final src = (source.attributes['src'] ?? '').trim();
    if (src.isNotEmpty) return src;
  }
  return null;
}

/// 已知视频站点的域名后缀：只有这些 iframe 才值得降级成卡片，
/// 统计/广告类 iframe 直接丢掉，不占正文空间。
const List<String> _videoHosts = [
  'youtube.com',
  'youtu.be',
  'youtube-nocookie.com',
  'vimeo.com',
  'bilibili.com',
  'youku.com',
  'v.qq.com',
  'ixigua.com',
];

bool _isVideoFrame(String url) {
  final host = (Uri.tryParse(url)?.host ?? '').toLowerCase();
  if (host.isEmpty) return false;
  for (final suffix in _videoHosts) {
    if (host == suffix || host.endsWith('.$suffix')) return true;
  }
  return false;
}

/// 把正文拆成「文本 / 图片 / 代码 / 表格」四种块：
/// flutter_html 3 按原始尺寸排图片（宽图溢出）、不支持 table（内容整块丢失）、
/// 遇到带行号表格的代码块还会排成一片空白，这几类必须自己渲染；
/// 其余片段仍交给 Html 排版，尽量不改变原有观感。
List<RssBlock> splitRssHtml(String input, {String? baseUrl}) {
  final blocks = <RssBlock>[];
  late final dom.DocumentFragment fragment;
  try {
    fragment = html_parser.parseFragment(input);
  } catch (_) {
    return [if (input.trim().isNotEmpty) RssTextBlock(input)];
  }

  // 1. 代码块：先于表格处理，Hugo 的行号表格本身就是一张 table。
  for (final highlight in fragment.querySelectorAll('.highlight').toList()) {
    // 有些站点拿 .highlight 当文字高亮底色用，没有 pre 就不是代码块，
    // 留给 Html 照常排版，避免把普通段落塞进代码面板。
    if (highlight.querySelector('pre') == null) continue;
    final source = _codeSource(highlight);
    final text = _codeText(source);
    if (text.isEmpty) {
      highlight.remove();
      continue;
    }
    highlight.replaceWith(
      dom.Element.tag(_codeMarker)
        ..attributes['data-code'] = text
        ..attributes['data-lang'] = _codeLanguage(source),
    );
  }

  // 2. 表格：flutter_html 没有 table 支持，不拆出来的话整块内容都看不到。
  final tables = <List<List<RssTableCell>>>[];
  for (final table in fragment.querySelectorAll('table').toList()) {
    // 嵌在单元格里的表格随外层一起序列化进单元格，单独拆会重复成一块。
    if (_ownerTable(table) != null) continue;
    final rows = <List<RssTableCell>>[];
    for (final tr in table.querySelectorAll('tr')) {
      if (!identical(_ownerTable(tr), table)) continue;
      final cells = <RssTableCell>[];
      for (final cell in tr.children.whereType<dom.Element>()) {
        if (cell.localName != 'td' && cell.localName != 'th') continue;
        _resolveImages(cell, baseUrl);
        final header = cell.localName == 'th';
        final html = cell.innerHtml.trim();
        cells.add(
          RssTableCell(
            // th 没有内置样式，包一层 strong 让表头读起来有层级。
            header && html.isNotEmpty ? '<strong>$html</strong>' : html,
            header: header,
          ),
        );
      }
      if (cells.isNotEmpty) rows.add(cells);
    }
    if (rows.isEmpty) {
      table.remove();
      continue;
    }
    // 列数不齐时补空单元格，渲染时才能按同一套列宽对齐。
    final columns = rows.fold<int>(
      0,
      (max, row) => row.length > max ? row.length : max,
    );
    for (final row in rows) {
      while (row.length < columns) {
        row.add(const RssTableCell(''));
      }
    }
    tables.add(rows);
    table.replaceWith(
      dom.Element.tag(_tableMarker)
        ..attributes['data-index'] = '${tables.length - 1}',
    );
  }

  // 3. 没有 .highlight 包裹的独立 pre，同样抽成代码块。
  for (final pre in fragment.querySelectorAll('pre').toList()) {
    final text = _codeText(pre);
    if (text.isEmpty) {
      pre.remove();
      continue;
    }
    pre.replaceWith(
      dom.Element.tag(_codeMarker)
        ..attributes['data-code'] = text
        ..attributes['data-lang'] = _codeLanguage(pre),
    );
  }

  // 4. 图片拆成独立块，交给整宽的缓存图片组件。
  for (final img in fragment.querySelectorAll('img').toList()) {
    final url = _imageUrl(img, baseUrl);
    // 顶层节点的 parent 是 DocumentFragment，`parent` 只返回 Element，
    // 这里必须用 parentNode，否则正文开头的图片会被当成无父节点删掉。
    if (url == null || img.parentNode == null) {
      img.remove();
      continue;
    }
    img.replaceWith(
      dom.Element.tag(_imgMarker)
        ..attributes['src'] = url
        ..attributes['alt'] =
            (img.attributes['alt'] ?? img.attributes['title'] ?? '').trim(),
    );
  }

  // 5. 嵌入内容：video/audio 一律保留；iframe 只在确认是视频播放器时才
  // 降级成卡片，广告/统计类 iframe 直接丢掉（本来也不会显示）。
  for (final element
      in fragment.querySelectorAll('iframe, video, audio').toList()) {
    final src = _mediaSrc(element);
    final resolved = src == null ? null : _absolute(src, baseUrl);
    final keep = resolved != null &&
        (element.localName != 'iframe' || _isVideoFrame(resolved));
    if (!keep || element.parentNode == null) {
      element.remove();
      continue;
    }
    element.replaceWith(
      dom.Element.tag(_embedMarker)..attributes['src'] = resolved,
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
        if (url.isNotEmpty) {
          blocks.add(RssImageBlock(url, node.attributes['alt'] ?? ''));
        }
        return;
      }
      if (node.localName == _embedMarker) {
        flush();
        final url = node.attributes['src'] ?? '';
        if (url.isNotEmpty) blocks.add(RssEmbedBlock(url));
        return;
      }
      if (node.localName == _codeMarker) {
        flush();
        final code = node.attributes['data-code'] ?? '';
        if (code.trim().isNotEmpty) {
          blocks.add(RssCodeBlock(code, node.attributes['data-lang'] ?? ''));
        }
        return;
      }
      if (node.localName == _tableMarker) {
        flush();
        final index = int.tryParse(node.attributes['data-index'] ?? '');
        if (index != null && index >= 0 && index < tables.length) {
          blocks.add(RssTableBlock(tables[index]));
        }
        return;
      }
      if (node.querySelector(_imgMarker) != null ||
          node.querySelector(_codeMarker) != null ||
          node.querySelector(_tableMarker) != null ||
          node.querySelector(_embedMarker) != null) {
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
                alt: block.alt,
                radius: 12,
                onTap: tap == null
                    ? null
                    : () => tap(_imageUrls, _imageUrls.indexOf(block.url)),
              ),
            );
          }
          if (block is RssEmbedBlock) {
            return Padding(
              padding: EdgeInsets.symmetric(vertical: fontSize * 0.5),
              child: _EmbedCard(
                url: block.url,
                fontSize: fontSize,
                colors: c,
                onTap: () => _openLink(block.url),
              ),
            );
          }
          if (block is RssCodeBlock) {
            return Padding(
              padding: EdgeInsets.symmetric(vertical: fontSize * 0.5),
              child: _CodeBlockView(
                block: block,
                fontSize: fontSize,
                colors: c,
              ),
            );
          }
          if (block is RssTableBlock) {
            return _TableView(
              block: block,
              styles: _styles(
                c,
                fontSize,
                widget.lineHeight,
                hideImages: false,
              ),
              fontSize: fontSize,
              colors: c,
              onLinkTap: _openLink,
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
    final value = link?.trim();
    // 文内锚点没有对应的滚动实现，点了也不会有反应，直接忽略。
    if (value == null || value.isEmpty || value.startsWith('#')) return;
    // 相对地址（含 //host/x 这种协议相对写法）用文章地址补全。
    final resolved = _absolute(value, widget.baseUrl);
    final uri = Uri.tryParse(resolved);
    if (uri == null) return;
    // 只放行常见的可打开协议，避免 javascript: 之类被直接交给系统。
    const allowed = {'http', 'https', 'mailto', 'tel'};
    if (!allowed.contains(uri.scheme)) return;
    launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}

/// 站外视频/播放器：flutter_html 渲染不了 iframe，这里给一张可点击的卡片，
/// 至少能带着用户去浏览器里看。
class _EmbedCard extends StatelessWidget {
  final String url;
  final double fontSize;
  final AppColors colors;
  final VoidCallback onTap;

  const _EmbedCard({
    required this.url,
    required this.fontSize,
    required this.colors,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final host = Uri.tryParse(url)?.host ?? url;
    return Material(
      color: colors.panel,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            border: Border.all(color: colors.border),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              Icon(Icons.play_circle_outline, size: 22, color: colors.accent),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      host,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: fontSize * 0.86, color: colors.text),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      tr('ui.open_in_browser'),
                      style: TextStyle(fontSize: fontSize * 0.78, color: colors.muted),
                    ),
                  ],
                ),
              ),
              Icon(Icons.open_in_new, size: 16, color: colors.muted),
            ],
          ),
        ),
      ),
    );
  }
}

/// 代码块：等宽字体 + 横向滚动，保留原始缩进与换行，长行不会被截断。
class _CodeBlockView extends StatelessWidget {
  final RssCodeBlock block;
  final double fontSize;
  final AppColors colors;

  const _CodeBlockView({
    required this.block,
    required this.fontSize,
    required this.colors,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: colors.panel,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.border),
      ),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 标题行：左边是语言，右边是复制。长按代码本身也能复制。
          Row(
            children: [
              if (block.language.isNotEmpty)
                Text(
                  block.language,
                  style: TextStyle(
                    fontSize: fontSize * 0.7,
                    color: colors.faint,
                    letterSpacing: 0.6,
                  ),
                ),
              const Spacer(),
              IconButton(
                onPressed: () => _copy(context),
                icon: const Icon(Icons.content_copy_outlined),
                iconSize: 15,
                color: colors.muted,
                tooltip: tr('ui.copy'),
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
              ),
            ],
          ),
          const SizedBox(height: 4),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onLongPress: () => _copy(context),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Text(
                block.code,
                softWrap: false,
                style: TextStyle(
                  // Flutter 只认小写的通用族名，桌面端再退回常见的等宽字体。
                  fontFamily: 'monospace',
                  fontFamilyFallback: const [
                    'Menlo',
                    'Consolas',
                    'DejaVu Sans Mono',
                    'Liberation Mono',
                    'Courier New',
                  ],
                  fontSize: fontSize * 0.86,
                  height: 1.5,
                  color: colors.text,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _copy(BuildContext context) {
    Clipboard.setData(ClipboardData(text: block.code));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(tr('ui.copied')),
          duration: const Duration(seconds: 2),
        ),
      );
  }
}

/// 表格：按行列自己排版。单元格仍交给 Html，粗体与行内代码不会丢；
/// 列宽均分，行之间用细线分隔，颜色跟着主题走。
class _TableView extends StatelessWidget {
  final RssTableBlock block;
  final Map<String, Style> styles;
  final double fontSize;
  final AppColors colors;
  final void Function(String? link) onLinkTap;

  const _TableView({
    required this.block,
    required this.styles,
    required this.fontSize,
    required this.colors,
    required this.onLinkTap,
  });

  @override
  Widget build(BuildContext context) {
    final rows = block.rows;
    final columns = rows.fold<int>(
      0,
      (max, row) => row.length > max ? row.length : max,
    );
    if (columns == 0) return const SizedBox.shrink();
    final padding = EdgeInsets.symmetric(
      horizontal: fontSize * 0.5,
      vertical: fontSize * 0.35,
    );
    return Container(
      width: double.infinity,
      margin: EdgeInsets.symmetric(vertical: fontSize * 0.5),
      decoration: BoxDecoration(
        border: Border.all(color: colors.border),
        borderRadius: BorderRadius.circular(8),
      ),
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (context, constraints) {
          // 手机屏宽放不下多列表格：列宽有下限，宁可横向滚动，
          // 也不要把每格挤成一列窄字、把整张表拉成十几屏高。
          final available = constraints.maxWidth / columns;
          final columnWidth = available < fontSize * 11
              ? fontSize * 11
              : available;
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: columnWidth * columns,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var r = 0; r < rows.length; r++)
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: rows[r].isNotEmpty && rows[r].first.header
                            ? colors.panel
                            : null,
                        border: r == 0
                            ? null
                            : Border(
                                top: BorderSide(
                                  color: colors.border,
                                  width: 0.5,
                                ),
                              ),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final cell in rows[r])
                            SizedBox(
                              width: columnWidth,
                              child: Padding(
                                padding: padding,
                                child: cell.html.isEmpty
                                    ? const SizedBox.shrink()
                                    : Html(
                                        data: cell.html,
                                        style: styles,
                                        onLinkTap:
                                            (url, attributes, element) =>
                                                onLinkTap(
                                                  url ?? attributes['href'],
                                                ),
                                      ),
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

Map<String, Style> _styles(
  AppColors c,
  double fontSize,
  double lineHeight, {
  bool hideImages = true,
}) {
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
    'h4': base.copyWith(
      fontSize: FontSize(fontSize * 1.02),
      fontWeight: FontWeight.w600,
      margin: Margins.symmetric(vertical: fontSize * 0.1),
    ),
    // 内置样式给 h4~h6 的上下留白是 1.33em，比正文段落大出一截，
    // 博客里小标题一多，正文就显出大片空白，这里统一压到和 h3 一致。
    'h5': base.copyWith(
      fontSize: FontSize(fontSize * 0.98),
      fontWeight: FontWeight.w600,
      margin: Margins.symmetric(vertical: fontSize * 0.1),
    ),
    'h6': base.copyWith(
      fontSize: FontSize(fontSize * 0.94),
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
    // flutter_html 的默认 hr 是四条黑边组成的方块，深色主题下就是一道刺眼黑线，
    // 这里改成只留一条主题色的下边线，并收掉默认的 0.5em 留白。
    'hr': base.copyWith(
      border: Border(bottom: BorderSide(color: c.border)),
      height: Height(1),
      margin: Margins.symmetric(vertical: fontSize * 0.9),
    ),
    'pre': base.copyWith(
      fontSize: FontSize(fontSize * 0.86),
      backgroundColor: c.panel,
      padding: HtmlPaddings.symmetric(horizontal: 10, vertical: 2),
    ),
    'code': base.copyWith(
      // 内置样式用的是 'Monospace'（大写），Flutter 侧匹配不到通用族名，
      // 行内代码会退回正文字体，等宽效果全丢。
      fontFamily: 'monospace',
      fontFamilyFallback: const [
        'Menlo',
        'Consolas',
        'DejaVu Sans Mono',
        'Liberation Mono',
        'Courier New',
      ],
      fontSize: FontSize(fontSize * 0.88),
      backgroundColor: c.panel,
    ),
    if (hideImages) 'img': base.copyWith(display: Display.none),
  };
}
