import 'package:deer/core/rss_models.dart';
import 'package:deer/rss/pubrss_client.dart';
import 'package:deer/state/discovery_feed_state.dart';
import 'package:flutter_test/flutter_test.dart';

RecommendedFeed feed(String name, String url, String category) =>
    RecommendedFeed(name, url, category: category);

PubrssResult result(
  List<RecommendedFeed> items, {
  List<PubrssFacet> facets = const [],
  int page = 1,
  int totalPages = 1,
}) {
  return PubrssResult(
    items: items,
    categories: facets,
    page: page,
    totalPages: totalPages,
  );
}

void main() {
  group('PubrssQuery', () {
    test('分类与搜索可叠加，key 不含页码', () {
      const base = PubrssQuery(search: 'AI', category: '科技', page: 1);
      expect(base.isAll, isFalse);
      expect(base.copyWith(page: 2).key, base.key);
      expect(base.copyWith(search: '').key, isNot(base.key));
      expect(const PubrssQuery().isAll, isTrue);
    });
  });

  group('DiscoveryFeedState', () {
    final facets = [
      const PubrssFacet('科技', 42),
      const PubrssFacet('财经', 31),
    ];

    test('切换分类是替换式加载，分类标签保持完整', () {
      final s = DiscoveryFeedState();
      // 首次全部
      final first = s.query;
      s.applySuccess(result([feed('A', 'https://a.com/f', '科技')], facets: facets),
          forQuery: first, append: false);
      expect(s.items, hasLength(1));
      expect(s.categories.map((f) => f.name), ['科技', '财经']);

      // 点「科技」
      final tech = s.chooseCategory('科技');
      expect(tech.category, '科技');
      expect(tech.page, 1);
      expect(s.loading, isTrue);
      s.applySuccess(result([feed('B', 'https://b.com/f', '科技')], facets: facets),
          forQuery: tech, append: false);
      expect(s.items.map((f) => f.name), ['B']); // 替换而非追加
      // 关键：选中分类后标签仍是全集，没有塌陷成单项。
      expect(s.categories.map((f) => f.name), ['科技', '财经']);
    });

    test('点已选分类回到全部', () {
      final s = DiscoveryFeedState();
      s.chooseCategory('科技');
      final back = s.chooseCategory(''); // UI 层把「再点一次」转成 ''
      expect(back.isAll, isTrue);
    });

    test('搜索保留分类，清空搜索不丢分类', () {
      final s = DiscoveryFeedState();
      final tech = s.chooseCategory('科技');
      s.applySuccess(result([], facets: facets), forQuery: tech, append: false);

      final searched = s.chooseSearch('AI');
      expect(searched.search, 'AI');
      expect(searched.category, '科技'); // 分类叠加保留
      expect(searched.page, 1);

      final cleared = s.chooseSearch('');
      expect(cleared.search, isEmpty);
      expect(cleared.category, '科技'); // 清空搜索不重置分类
    });

    test('加载更多追加并按 url 去重，末页后不可再加载', () {
      final s = DiscoveryFeedState();
      s.applySuccess(
        result([feed('A', 'https://a.com/f', '科技')],
            facets: facets, page: 1, totalPages: 2),
        forQuery: s.query,
        append: false,
      );
      final next = s.loadMore();
      expect(next, isNotNull);
      expect(next!.page, 2);
      // 第二页含重复 url A，应被去重。
      s.applySuccess(
        result([
          feed('A2', 'https://a.com/f', '科技'),
          feed('C', 'https://c.com/f', '科技'),
        ], facets: facets, page: 2, totalPages: 2),
        forQuery: next,
        append: true,
      );
      expect(s.items.map((f) => f.name), ['A', 'C']);
      expect(s.canLoadMore, isFalse);
      expect(s.loadMore(), isNull);
    });

    test('过期的迟到响应被丢弃，不覆盖当前查询的结果', () {
      final s = DiscoveryFeedState();
      final old = s.query; // 全部
      final current = s.chooseCategory('科技'); // 已切到科技
      // 旧的「全部」请求此刻才回来
      s.applySuccess(result([feed('STALE', 'https://s.com/f', '')], facets: facets),
          forQuery: old, append: false);
      expect(s.items, isEmpty); // 没有被旧响应污染

      s.applySuccess(result([feed('FRESH', 'https://f.com/f', '科技')], facets: facets),
          forQuery: current, append: false);
      expect(s.items.single.name, 'FRESH');
    });

    test('离线兜底按分类与关键词过滤，并禁用加载更多', () {
      final catalog = [
        feed('虎嗅', 'https://huxiu.com/f', '科技'),
        feed('财新', 'https://caixin.com/f', '财经'),
      ];
      final s = DiscoveryFeedState();
      final target = s.chooseCategory('财经');
      s.applyFailure(forQuery: target, append: false, catalog: catalog);
      expect(s.items.map((f) => f.name), ['财新']);
      expect(s.offline, isTrue);
      expect(s.fellBackToLocal, isTrue);
      expect(s.canLoadMore, isFalse);
      // 兜底分类计数来自完整目录，仍稳定。
      expect(s.categories.map((f) => f.name), containsAll(['科技', '财经']));
    });

    test('刷新失败保留当前查询的列表与分面，不回落本地精选', () {
      final s = DiscoveryFeedState();
      final first = s.query;
      s.applySuccess(
        result([
          feed('A', 'https://a.com/f', '科技'),
        ], facets: facets, page: 1, totalPages: 2),
        forQuery: first,
        append: false,
      );

      final refresh = s.reload();
      expect(refresh.page, 1);
      expect(s.loading, isTrue);

      s.applyFailure(
        forQuery: refresh,
        append: false,
        catalog: [feed('本地', 'https://local.com/f', '财经')],
      );
      expect(s.items.map((f) => f.name), ['A']); // 保留服务端列表
      expect(s.categories.map((f) => f.name), ['科技', '财经']); // 保留服务端分面
      expect(s.offline, isTrue);
      expect(s.fellBackToLocal, isFalse);
      expect(s.loading, isFalse);

      // 再次刷新成功：清离线态并替换为新列表。
      final again = s.reload();
      s.applySuccess(
        result([
          feed('B', 'https://b.com/f', '科技'),
        ], facets: facets, page: 1, totalPages: 1),
        forQuery: again,
        append: false,
      );
      expect(s.items.map((f) => f.name), ['B']);
      expect(s.offline, isFalse);
      expect(s.fellBackToLocal, isFalse);
    });

    test('切换查询失败仍回退本地精选并标记 fellBackToLocal', () {
      final s = DiscoveryFeedState();
      final first = s.query;
      s.applySuccess(
        result([
          feed('A', 'https://a.com/f', '科技'),
        ], facets: facets),
        forQuery: first,
        append: false,
      );

      final finance = s.chooseCategory('财经');
      s.applyFailure(
        forQuery: finance,
        append: false,
        catalog: [feed('本地', 'https://local.com/f', '财经')],
      );
      expect(s.items.map((f) => f.name), ['本地']);
      expect(s.offline, isTrue);
      expect(s.fellBackToLocal, isTrue);
    });

    test('加载更多失败保留已加载列表且不标记本地兜底', () {
      final s = DiscoveryFeedState();
      final first = s.query;
      s.applySuccess(
        result([
          feed('A', 'https://a.com/f', '科技'),
        ], facets: facets, page: 1, totalPages: 2),
        forQuery: first,
        append: false,
      );

      final more = s.loadMore()!;
      s.applyFailure(
        forQuery: more,
        append: true,
        catalog: [feed('本地', 'https://local.com/f', '财经')],
      );
      expect(s.items.map((f) => f.name), ['A']);
      expect(s.offline, isTrue);
      expect(s.fellBackToLocal, isFalse);
    });
  });

  group('本地兜底纯函数', () {
    final catalog = [
      feed('虎嗅', 'https://huxiu.com/f', '科技'),
      feed('财新', 'https://caixin.com/f', '财经'),
    ];

    test('localFallback 同时应用分类与关键词', () {
      final q = PubrssQuery(search: '虎', category: '科技');
      expect(localFallback(q, catalog).map((f) => f.name), ['虎嗅']);
      final mismatch = PubrssQuery(search: '虎', category: '财经');
      expect(localFallback(mismatch, catalog), isEmpty);
    });

    test('facetsFromCatalog 按数量降序、名称升序', () {
      final c = [
        feed('A', 'https://a.com/f', '科技'),
        feed('B', 'https://b.com/f', '科技'),
        feed('C', 'https://c.com/f', '财经'),
      ];
      final facets = facetsFromCatalog(const PubrssQuery(), c);
      expect(facets.map((f) => f.name), ['科技', '财经']);
      expect(facets.first.count, 2);
    });
  });
}
