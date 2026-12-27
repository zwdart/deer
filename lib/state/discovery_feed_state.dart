import '../core/rss_models.dart';
import '../rss/pubrss_client.dart';

/// 一次目录查询的不可变描述。
///
/// 搜索词与分类可以叠加（分类内搜索）：两者都为空即「全部」。
/// [key] 是不含页码的查询身份，用来丢弃切换查询后迟到的旧响应。
class PubrssQuery {
  final String search;
  final String category;
  final int page;
  final int size;

  const PubrssQuery({
    this.search = '',
    this.category = '',
    this.page = 1,
    this.size = 12,
  });

  bool get isAll => search.isEmpty && category.isEmpty;

  String get key => '$search\u0000$category';

  PubrssQuery copyWith({String? search, String? category, int? page, int? size}) {
    return PubrssQuery(
      search: search ?? this.search,
      category: category ?? this.category,
      page: page ?? this.page,
      size: size ?? this.size,
    );
  }
}

/// 加载更多时按 url 去重：服务端数据变动时不重复卡片，也不修改原列表。
List<RecommendedFeed> appendFeeds(
  List<RecommendedFeed> existing,
  Iterable<RecommendedFeed> incoming,
) {
  final merged = List<RecommendedFeed>.of(existing);
  final seen = existing.map((e) => e.url).toSet();
  for (final feed in incoming) {
    if (seen.add(feed.url)) merged.add(feed);
  }
  return merged;
}

/// 本地兜底：离线或服务端不可用时，从内置精选里按当前查询过滤。
List<RecommendedFeed> localFallback(
  PubrssQuery query,
  List<RecommendedFeed> catalog,
) {
  final q = query.search.toLowerCase();
  final cat = query.category;
  return catalog.where((f) {
    if (cat.isNotEmpty && f.category != cat) return false;
    if (q.isEmpty) return true;
    return [
      f.name,
      f.url,
      f.host,
      f.description,
      f.category,
    ].any((field) => field.toLowerCase().contains(q));
  }).toList();
}

/// 从本地兜底列表推导分类计数，计数口径与服务端分面一致：
/// 只受搜索词影响，不受选中分类影响——但兜底列表已按分类过滤，
/// 因此这里基于完整目录重算，保证标签稳定。
List<PubrssFacet> facetsFromCatalog(
  PubrssQuery query,
  List<RecommendedFeed> catalog,
) {
  final q = query.search.toLowerCase();
  final counts = <String, int>{};
  for (final f in catalog) {
    if (q.isNotEmpty &&
        ![f.name, f.url, f.host, f.description, f.category]
            .any((field) => field.toLowerCase().contains(q))) {
      continue;
    }
    final name = f.category.trim();
    if (name.isEmpty) continue;
    counts[name] = (counts[name] ?? 0) + 1;
  }
  final facets = counts.entries
      .map((e) => PubrssFacet(e.key, e.value))
      .toList()
    ..sort((a, b) {
      final byCount = b.count.compareTo(a.count);
      return byCount != 0 ? byCount : a.name.compareTo(b.name);
    });
  return facets;
}

/// 发现页的查询状态机。
///
/// 纯逻辑、不依赖 Flutter，便于单测。UI 只需：
/// 1. 调用一个动作方法拿到目标 [PubrssQuery]；
/// 2. 用它发请求；
/// 3. 把结果交给 [applySuccess] / [applyFailure]。
///
/// 「全部 / 分类 / 搜索」统一走替换式加载；「加载更多」走追加。
/// 分类标签始终来自服务端分面，切换分类不会让它塌陷，翻页也不会漂移。
class DiscoveryFeedState {
  PubrssQuery query;
  List<RecommendedFeed> items = const [];
  List<PubrssFacet> categories = const [];
  int page = 1;
  int totalPages = 1;
  bool loading = true;
  bool loadingMore = false;
  bool offline = false;

  /// 是否回退到了本地精选目录（首次加载/切换查询失败时）。
  /// 刷新失败但保留了已有列表时为 false，界面据此区分提示文案。
  bool fellBackToLocal = false;

  /// 当前 [items] 对应的查询 key；用于判断刷新失败时旧列表是否仍属于当前查询。
  String? _itemsKey;

  DiscoveryFeedState({PubrssQuery? query}) : query = query ?? const PubrssQuery();

  bool get canLoadMore =>
      !offline && !loading && !loadingMore && page < totalPages;

  bool get isAll => query.isAll;

  /// 切换分类（null / 空 = 全部），保留搜索词，回到第 1 页。
  PubrssQuery chooseCategory(String? name) {
    final q = query.copyWith(category: name?.trim() ?? '', page: 1);
    query = q;
    loading = true;
    loadingMore = false;
    return q;
  }

  /// 设置搜索词，保留分类，回到第 1 页。
  PubrssQuery chooseSearch(String word) {
    final q = query.copyWith(search: word.trim(), page: 1);
    query = q;
    loading = true;
    loadingMore = false;
    return q;
  }

  /// 重新加载当前查询（重试 / 下拉刷新），替换列表。
  PubrssQuery reload() {
    final q = query.copyWith(page: 1);
    query = q;
    loading = true;
    loadingMore = false;
    return q;
  }

  /// 加载下一页；当前不该加载时返回 null。
  PubrssQuery? loadMore() {
    if (!canLoadMore) return null;
    final q = query.copyWith(page: page + 1);
    query = q;
    loadingMore = true;
    return q;
  }

  /// 应用成功响应。[forQuery] 用于丢弃查询已切换后迟到的旧响应。
  void applySuccess(
    PubrssResult result, {
    required PubrssQuery forQuery,
    required bool append,
  }) {
    if (!_isCurrent(forQuery)) return;
    items = append ? appendFeeds(items, result.items) : List.unmodifiable(result.items);
    _itemsKey = forQuery.key;
    categories = result.categories;
    page = result.page ?? forQuery.page;
    totalPages = result.totalPages ?? 1;
    loading = false;
    loadingMore = false;
    offline = false;
    fellBackToLocal = false;
  }

  /// 应用失败响应：
  /// - 首次加载 / 切换查询失败：替换式回退到本地精选并进入离线态；
  /// - 刷新或加载更多失败且已有当前查询的列表：保留旧列表与分面，只标记离线，
  ///   避免网络抖动把服务端列表覆盖成少量本地精选。
  void applyFailure({
    required PubrssQuery forQuery,
    required bool append,
    required List<RecommendedFeed> catalog,
  }) {
    if (!_isCurrent(forQuery)) return;
    final keepItems = items.isNotEmpty && _itemsKey == query.key;
    if (!append && !keepItems) {
      items = List.unmodifiable(localFallback(forQuery, catalog));
      categories = facetsFromCatalog(forQuery, catalog);
      page = 1;
      totalPages = 1;
    } else if (append) {
      categories = facetsFromCatalog(forQuery, catalog);
      page = 1;
      totalPages = 1;
    }
    loading = false;
    loadingMore = false;
    offline = true;
    fellBackToLocal = !keepItems;
  }

  bool _isCurrent(PubrssQuery forQuery) =>
      forQuery.key == query.key && forQuery.page == query.page;
}
