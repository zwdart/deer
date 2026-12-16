/// 正文图片地址的通用识别规则。
///
/// 这里只做「从属性里挑地址」的纯字符串处理，不补全绝对路径，
/// 供 RSS 解析（选封面）和正文渲染（拆图片块）共用，避免两边规则走偏。
library;

/// 懒加载图片的地址常见落点，按优先级排列。
/// src 往往只是 data: 占位图或 1px 占位，真图在 data-* 属性里。
const List<String> imageSrcAttributes = [
  'src',
  'data-src',
  'data-original',
  'data-actualsrc',
  'data-lazy-src',
];

/// 从 srcset 里挑一个地址：站点一般按分辨率从低到高排列，取最后一个。
String? imageSrcFromSrcset(String? srcset) {
  final value = (srcset ?? '').trim();
  if (value.isEmpty) return null;
  String? candidate;
  for (final entry in value.split(',')) {
    final url = entry.trim().split(RegExp(r'\s+')).first;
    if (url.isNotEmpty) candidate = url;
  }
  return candidate;
}

/// 按优先级列出图片所有可能的地址，原样返回（未补全）。
/// 直接用 `Element.attributes` 的键类型，调用方不需要再做转换。
List<String> imageSrcCandidates(Map<Object, String> attributes) {
  final out = <String>[];
  for (final key in imageSrcAttributes) {
    final value = (attributes[key] ?? '').trim();
    if (value.isNotEmpty) out.add(value);
  }
  final fromSet = imageSrcFromSrcset(attributes['srcset']);
  if (fromSet != null) out.add(fromSet);
  return out;
}

/// 没有 baseUrl 可用时（比如选封面）挑一个最可信的地址：
/// 优先 http(s)，否则退回第一个非空值。
String? preferredImageSrc(Iterable<String> candidates) {
  String? first;
  for (final candidate in candidates) {
    final value = candidate.trim();
    if (value.isEmpty) continue;
    first ??= value;
    final uri = Uri.tryParse(value);
    if (uri != null && (uri.isScheme('http') || uri.isScheme('https'))) {
      return value;
    }
  }
  return first;
}
