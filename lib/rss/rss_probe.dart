import '../core/rss_models.dart';
import 'rss_fetcher.dart';
import 'rss_parser.dart';

/// 一次实时检测的快照：要么拿到解析结果，要么带一条失败原因。
///
/// 只描述「这个地址现在能不能用」，不写库、不订阅，因此详情弹框和
/// 手动添加订阅源都能直接复用。
class FeedProbeResult {
  final ParsedFeed? feed;
  final String? error;

  const FeedProbeResult._({this.feed, this.error});

  factory FeedProbeResult.success(ParsedFeed feed) =>
      FeedProbeResult._(feed: feed);

  factory FeedProbeResult.failure(String error) =>
      FeedProbeResult._(error: error);

  bool get ok => feed != null;

  int get articleCount => feed?.articles.length ?? 0;

  /// 面板只列前几条标题，避免把弹框撑成一篇长文章列表。
  List<RssArticle> get preview => feed?.articles.take(5).toList() ?? const [];
}

/// 检测订阅源：实时抓取 + 解析，返回可展示的结果。
///
/// 刻意不套用 RssController 的同步逻辑（那会写库、改计数）；
/// 这里只做一次只读探测，[fetch] 可注入以便测试。
class FeedProber {
  /// 直接抓取用户输入的 URL，不经过任何中间服务器。
  static Future<FeedResponse> _fetch(String url) => RssFetcher.fetch(url);

  static Future<FeedProbeResult> probe(
    String url, {
    Future<FeedResponse> Function(String url)? fetch,
  }) async {
    final value = url.trim();
    if (value.isEmpty) {
      return FeedProbeResult.failure('地址为空');
    }
    final response = await (fetch ?? _fetch)(value);
    if (response.error != null) {
      return FeedProbeResult.failure(response.error!);
    }
    final body = response.body;
    if (body == null) {
      return FeedProbeResult.failure('没有响应内容');
    }
    final parsed = RssParser.parse(body, baseUrl: value);
    if (parsed == null) {
      return FeedProbeResult.failure('无法解析订阅内容');
    }
    return FeedProbeResult.success(parsed);
  }
}
