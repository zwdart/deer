import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../core/helpers.dart';
import '../core/i18n.dart';
import '../core/paths.dart';
import '../core/recommended_feeds.dart';
import '../core/rss_database.dart';
import '../core/rss_models.dart';
import '../core/rss_settings.dart';
import '../rss/rss_fetcher.dart';
import '../rss/rss_importer.dart';
import '../rss/rss_offline.dart';
import '../rss/rss_parser.dart';
import '../rss/rss_sync_bundle.dart';

enum RssScope { all, unread, starred, feed, folder, search }

/// 用户主动刷新当前范围的结果，供界面决定是否提示。
enum RssRefreshOutcome {
  /// 已同步并重载当前列表。
  refreshed,

  /// 当前范围内的订阅源均已暂停同步，未发起请求。
  paused,

  /// 已有同步任务在进行中。
  busy,

  /// 当前范围没有可同步的订阅源（如没有订阅、文件夹为空）。
  empty,
}

/// 本地 RSS 的唯一状态入口：订阅源、文件夹、信息流、同步。
/// 所有数据都在本机 SQLite，抓取只走用户自己添加的地址。
class RssController extends ChangeNotifier {
  static const int pageSize = 24;
  static const int _syncBatchSize = 4;
  static const int _failureBackoff = 3;

  final AppPaths paths;
  final RssDatabase db;
  final RssSettingsStore store;

  RssController(this.paths)
    : db = RssDatabase(paths.rssDatabasePath),
      store = RssSettingsStore(paths.rssSettingsPath);

  RssSettings settings = RssSettings();

  List<FeedSource> feeds = [];
  List<RssFolder> folders = [];
  List<RssArticle> articles = [];

  RssScope scope = RssScope.all;
  int? scopeFeedId;
  int? scopeFolderId;
  String keyword = '';

  bool loading = false;
  bool syncing = false;
  bool hasMore = true;
  int totalUnread = 0;
  int starredTotal = 0;
  int syncDone = 0;
  int syncTotal = 0;
  String? syncTarget;
  String? error;

  /// 星标/离线源图片的后台预取进度，SyncBanner 复用同一条横幅展示。
  bool offlinePrefetching = false;
  int offlineImageDone = 0;
  int offlineImageTotal = 0;

  static const int offlinePerFeedLimit = 40;

  int? _cursorSortAt;
  int? _cursorId;
  final Map<int, int> _failures = {};
  final Map<int, List<FeedSource>> _folderMembers = {};
  int _cycle = 0;
  Timer? _timer;
  Timer? _offlineTimer;
  bool _disposed = false;

  /// 内置兜底精选，仅在 JSON asset 不可用时生效。
  static const List<RecommendedFeed> _builtInRecommended = [
    RecommendedFeed(
      '虎嗅网',
      'https://rss.huxiu.com',
      category: '商业科技',
      description: '聚焦科技与商业的深度报道和观点。',
    ),
    RecommendedFeed(
      '钛媒体',
      'https://www.tmtpost.com/feed',
      category: '商业科技',
      description: 'TMT 领域的产业资讯、公司动态与评论。',
    ),
    RecommendedFeed(
      '美团技术团队',
      'https://tech.meituan.com/rss.xml',
      category: '技术博客',
      description: '一线工程师分享的架构、算法与工程实践。',
    ),
    RecommendedFeed(
      '阮一峰的网络日志',
      'https://www.ruanyifeng.com/blog/atom.xml',
      category: '技术博客',
      description: '每周分享科技、编程与互联网的观察。',
    ),
    RecommendedFeed(
      '别的',
      'https://www.biede.com/feed/',
      category: '独立博客',
      description: '关于产品、设计与互联网的独立观察。',
    ),
    RecommendedFeed(
      'Nature',
      'https://www.nature.com/nature.rss',
      category: '科学',
      description: '国际顶级科学期刊的最新研究摘要。',
    ),
    RecommendedFeed(
      'Hacker News',
      'https://news.ycombinator.com/rss',
      category: '英文资讯',
      description: '全球开发者关注的技术社区热帖。',
    ),
    RecommendedFeed(
      'The Verge',
      'https://www.theverge.com/rss/index.xml',
      category: '英文资讯',
      description: '消费科技、数码产品与行业新闻。',
    ),
  ];

  /// 当前精选，仅在「推荐」页和「添加订阅」里作为候选，不会自动写入数据库或联网。
  /// 启动时由 [loadRecommended] 从 JSON asset 覆盖；失败则保留内置兜底。
  static List<RecommendedFeed> recommended = _builtInRecommended;

  /// 在 runApp 前调用一次。加载失败或内容为空时不改动当前列表。
  static Future<void> loadRecommended({
    AssetBundle? bundle,
    String asset = recommendedFeedsAsset,
  }) async {
    final loaded = await loadRecommendedFeeds(bundle: bundle, asset: asset);
    if (loaded != null) recommended = loaded;
  }

  bool get disposed => _disposed;

  FeedSource? get currentFeed {
    final id = scopeFeedId;
    if (id == null) return null;
    for (final feed in feeds) {
      if (feed.id == id) return feed;
    }
    return null;
  }

  RssFolder? get currentFolder {
    final id = scopeFolderId;
    if (id == null) return null;
    for (final folder in folders) {
      if (folder.id == id) return folder;
    }
    return null;
  }

  String get scopeTitle {
    switch (scope) {
      case RssScope.all:
        return tr('ui.everything');
      case RssScope.unread:
        return tr('ui.to_read');
      case RssScope.starred:
        return tr('rss.star');
      case RssScope.feed:
        return currentFeed?.title ?? tr('rss.feed');
      case RssScope.folder:
        return currentFolder?.name ?? tr('rss.folders');
      case RssScope.search:
        return trf('ui.search__arg_0', [keyword]);
    }
  }

  // ==================== 生命周期 ====================

  Future<void> init() async {
    try {
      await db.open();
    } catch (e) {
      error = trf('rss.could_not_open_the_news_database__arg_0', ['$e']);
      return;
    }
    settings = await store.load();
    if (settings.keepDays > 0) {
      await db.clearHistory(
        before: DateTime.now().subtract(Duration(days: settings.keepDays)),
      );
    }
    // 历史版本把文章与未读计数分两步写，异常中断可能留下漂移；启动时校准一次。
    await db.recountAllUnread();
    await refreshCounters();
    await loadFeeds();
    await loadFolders();
    await openScope(RssScope.all);
    _applyTimer();
    unawaited(_maybeAutoBackup());
    _scheduleOfflinePrefetch(delay: const Duration(seconds: 3));
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _offlineTimer?.cancel();
    unawaited(db.close());
    super.dispose();
  }

  void _applyTimer() {
    _timer?.cancel();
    _timer = null;
    if (!settings.autoSync) return;
    _timer = Timer.periodic(
      Duration(minutes: settings.syncIntervalMinutes),
      (_) => syncAll(),
    );
  }

  // ==================== 读取 ====================

  Future<void> loadFeeds() async {
    feeds = await db.feedSources();
    notifyListeners();
  }

  Future<void> loadFolders() async {
    folders = await db.folders();
    notifyListeners();
  }

  Future<void> refreshCounters() async {
    totalUnread = await db.totalUnread();
    starredTotal = await db.starredCount();
    notifyListeners();
  }

  RssFilter get _scopeFilter {
    switch (scope) {
      case RssScope.all:
        return const RssFilter();
      case RssScope.unread:
        return const RssFilter(unread: true);
      case RssScope.starred:
        return const RssFilter(starred: true);
      case RssScope.feed:
        return RssFilter(feedId: scopeFeedId);
      case RssScope.folder:
        return RssFilter(
          feedIds: feedsForFolder(scopeFolderId).map((f) => f.id!).toList(),
        );
      case RssScope.search:
        return RssFilter(keyword: keyword);
    }
  }

  List<FeedSource> feedsForFolder(int? folderId) {
    if (folderId == null) return feeds;
    final ids = <int>{};
    for (final folder in folders) {
      if (folder.id != folderId) continue;
      // folderSources 只在打开文件夹时按需查询，这里用缓存的成员列表
      for (final feed in _folderMembers[folderId] ?? const <FeedSource>[]) {
        ids.add(feed.id!);
      }
    }
    return feeds.where((f) => ids.contains(f.id)).toList();
  }

  Future<void> openScope(RssScope next, {int? feedId, int? folderId}) async {
    scope = next;
    scopeFeedId = feedId;
    scopeFolderId = folderId;
    if (next != RssScope.search) keyword = '';
    if (next == RssScope.folder && folderId != null) {
      _folderMembers[folderId] = await db.folderSources(folderId);
    }
    loading = true;
    error = null;
    articles = [];
    _cursorSortAt = null;
    _cursorId = null;
    hasMore = true;
    notifyListeners();
    await _fetchPage();
    loading = false;
    notifyListeners();
  }

  Future<void> reload() async {
    _cursorSortAt = null;
    _cursorId = null;
    hasMore = true;
    await _fetchPage();
    notifyListeners();
  }

  Future<void> _fetchPage() async {
    final page = await _query(limit: pageSize);
    articles = page;
    _advanceCursor(page);
  }

  Future<void> loadMore() async {
    if (!hasMore || loading) return;
    loading = true;
    notifyListeners();
    final more = await _query(limit: pageSize);
    if (more.isEmpty) {
      hasMore = false;
    } else {
      articles = [...articles, ...more];
      _advanceCursor(more);
    }
    loading = false;
    notifyListeners();
  }

  Future<List<RssArticle>> _query({required int limit}) {
    return db.articles(
      _scopeFilter,
      limit: limit,
      beforeSortAt: _cursorSortAt,
      beforeId: _cursorId,
      oldestFirst: !settings.newestFirst,
    );
  }

  /// 收藏页专用：读取星标文章，不改变全局信息流 scope。
  /// 收藏页是独立主入口，不能借用 articles/scope，否则切换 tab 会互相污染。
  Future<List<RssArticle>> loadStarredArticles({int limit = 200}) {
    return db.articles(
      const RssFilter(starred: true),
      limit: limit,
      oldestFirst: !settings.newestFirst,
    );
  }

  void _advanceCursor(List<RssArticle> page) {
    hasMore = page.length >= pageSize;
    if (page.isEmpty) return;
    final last = page.last;
    _cursorSortAt = last.sortAt.millisecondsSinceEpoch;
    _cursorId = last.id;
  }

  Future<void> search(String value) async {
    final text = value.trim();
    if (text.isEmpty) return;
    keyword = text;
    await openScope(RssScope.search);
  }

  // ==================== 同步 ====================

  /// 拉取单个源。返回新增条数。
  Future<int> syncFeed(FeedSource source) async {
    final id = source.id;
    if (id == null) return 0;
    // 本地没有文章时不带条件请求头：否则旧 ETag / Last-Modified 会让服务端
    // 回 304，清空文章后永远同步不回来。只有已有文章才走条件请求省流量。
    final hasLocal = await db.feedArticleCount(id) > 0;
    var result = await RssFetcher.fetch(
      source.url,
      etag: hasLocal ? source.etag : null,
      ifModifiedSince: hasLocal
          ? (_httpDate(source.lastModifiedHeader) ?? source.lastSyncedAt)
          : null,
    );
    if (result.notModified && !hasLocal) {
      // 极端情况（无条件请求仍回 304）强制重拉一次，并清掉旧标记。
      await db.noteFetchHeaders(id);
      result = await RssFetcher.fetch(source.url, etag: '', ifModifiedSince: null);
    }
    if (result.notModified) {
      await db.noteSyncResult(id);
      _failures[id] = 0;
      return 0;
    }
    final body = result.body;
    if (result.error != null || body == null) {
      await db.noteSyncResult(id, error: result.error ?? '未知错误');
      _failures[id] = (_failures[id] ?? 0) + 1;
      return 0;
    }

    final parsed = RssParser.parse(body, feedId: id, baseUrl: source.url);
    if (parsed == null) {
      await db.noteSyncResult(id, error: tr('rss.could_not_parse_the_feed'));
      _failures[id] = (_failures[id] ?? 0) + 1;
      return 0;
    }

    // 旧→新写入，整批一个事务；逐条 await 的往返次数从 2N 降到 1 次事务。
    final added = await db.insertArticles(parsed.articles.reversed.toList());

    if (source.iconUrl.isEmpty && parsed.imageUrl.isNotEmpty) {
      source.iconUrl = parsed.imageUrl;
      await db.updateFeedSource(source);
    }
    if (source.siteUrl.isEmpty && parsed.siteUrl.isNotEmpty) {
      source.siteUrl = parsed.siteUrl;
      await db.updateFeedSource(source);
    }
    if (source.feedType != parsed.feedType && parsed.feedType.isNotEmpty) {
      source.feedType = parsed.feedType;
      await db.updateFeedSource(source);
    }

    await db.noteFetchHeaders(
      id,
      etag: result.etag,
      lastModified: result.lastModified,
    );
    await db.noteSyncResult(id);
    _failures[id] = 0;
    return added;
  }

  /// 服务端 Last-Modified 是 RFC 1123 字符串；解析失败时退回本机同步时间。
  DateTime? _httpDate(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      return HttpDate.parse(raw);
    } catch (_) {
      return null;
    }
  }

  /// 拉取单个源的文章，返回本次新增条数（失败或无更新为 0）。
  Future<int> syncOne(int feedId) async {
    if (syncing) return 0;
    final matches = feeds.where((f) => f.id == feedId);
    if (matches.isEmpty) return 0;
    final source = matches.first;
    syncing = true;
    syncTarget = source.title;
    syncDone = 0;
    syncTotal = 1;
    error = null;
    notifyListeners();
    var added = 0;
    try {
      added = await syncFeed(source);
    } catch (e) {
      error = trf('rss.sync_failed__arg_0', ['$e']);
    }
    syncing = false;
    syncTarget = null;
    await loadFeeds();
    folders = await db.folders();
    await refreshCounters();
    // 列表非空时不重建：后台/单源同步不该把用户正在看的位置顶回顶部。
    if (articles.isEmpty) await reload();
    notifyListeners();
    _scheduleOfflinePrefetch(delay: const Duration(seconds: 1));
    return added;
  }

  /// 同步所有启用的源。连续失败达到阈值的源降频到每三轮一次。
  Future<void> syncAll({List<int>? only}) async {
    if (syncing) return;
    final didSync = await _syncSources(
      feeds
          .where((f) => f.syncEnabled && f.id != null)
          .where((f) => only == null || only.contains(f.id))
          .toList(),
      force: false,
    );
    if (!didSync) return;
    // 用户正在阅读列表时只更新角标/计数，不重建列表、不清分页游标。
    // 新文章由未读数和下拉刷新承接，避免同步定时器把阅读位置顶掉。
    if (articles.isEmpty) await reload();
  }

  /// 用户主动刷新当前范围：
  /// 单源只同步该源，文件夹只同步文件夹内启用同步的源，其余维持全量；
  /// 完成后重载当前列表，让新文章立刻可见（界面负责回到顶部）。
  Future<RssRefreshOutcome> refreshCurrentScope() async {
    if (syncing) return RssRefreshOutcome.busy;

    final List<FeedSource> targets;
    switch (scope) {
      case RssScope.feed:
        final feed = currentFeed;
        if (feed == null) return RssRefreshOutcome.empty;
        if (!feed.syncEnabled) return RssRefreshOutcome.paused;
        targets = [feed];
      case RssScope.folder:
        final folderId = scopeFolderId;
        if (folderId == null) return RssRefreshOutcome.empty;
        // 每次刷新前重新读取成员，避免文件夹增删源后缓存过期。
        _folderMembers[folderId] = await db.folderSources(folderId);
        final members = feedsForFolder(folderId);
        if (members.isEmpty) return RssRefreshOutcome.empty;
        final enabled = members
            .where((f) => f.syncEnabled && f.id != null)
            .toList();
        if (enabled.isEmpty) return RssRefreshOutcome.paused;
        targets = enabled;
      case RssScope.all:
      case RssScope.unread:
      case RssScope.search:
      case RssScope.starred:
        final enabled = feeds
            .where((f) => f.syncEnabled && f.id != null)
            .toList();
        if (enabled.isEmpty) {
          return feeds.isEmpty
              ? RssRefreshOutcome.empty
              : RssRefreshOutcome.paused;
        }
        targets = enabled;
    }

    // 主动刷新无视失败降频：用户明确要求重试时应该真的发起请求。
    await _syncSources(targets, force: true);
    final targetIds = targets.map((f) => f.id).toSet();
    final failed = feeds
        .where((f) =>
            targetIds.contains(f.id) &&
            f.lastSyncError != null &&
            f.lastSyncError!.isNotEmpty)
        .toList();
    if (failed.length == targets.length && failed.isNotEmpty) {
      // 全部目标都失败时把原因交给界面提示，避免刷新后毫无反馈。
      error = trf('rss.sync_failed__arg_0', [failed.first.lastSyncError!]);
    }
    // 错过了后台同步的列表这里重新查询，保证新文章立刻出现。
    await reload();
    return RssRefreshOutcome.refreshed;
  }

  /// 拉取给定订阅源；[force] 为 true 时忽略失败降频。
  /// 返回是否实际执行了同步。
  Future<bool> _syncSources(
    List<FeedSource> sources, {
    required bool force,
  }) async {
    final candidates = sources
        .where((f) => f.id != null)
        .where(
          (f) =>
              force ||
              (_failures[f.id] ?? 0) < _failureBackoff ||
              _cycle % 3 == 0,
        )
        .toList();
    if (candidates.isEmpty) return false;

    _cycle++;
    syncing = true;
    error = null;
    syncDone = 0;
    syncTotal = candidates.length;
    syncTarget = tr('rss.syncing');
    notifyListeners();

    for (var i = 0; i < candidates.length; i += _syncBatchSize) {
      final batch = candidates.sublist(
        i,
        (i + _syncBatchSize).clamp(0, candidates.length),
      );
      await Future.wait(
        batch.map((source) async {
          try {
            await syncFeed(source);
          } catch (e) {
            debugPrint('rss sync ${source.url} failed: $e');
          }
          syncDone++;
          notifyListeners();
        }),
      );
    }

    syncing = false;
    syncTarget = null;
    await loadFeeds();
    folders = await db.folders();
    await refreshCounters();
    if (scope == RssScope.folder && scopeFolderId != null) {
      _folderMembers[scopeFolderId!] = await db.folderSources(scopeFolderId!);
    }
    notifyListeners();
    _scheduleOfflinePrefetch(delay: const Duration(seconds: 1));
    return true;
  }

  // ==================== 订阅源 ====================

  /// 只添加订阅源，不抓取文章——文章由用户在详情弹框点「查看」时按需同步，
  /// 避免订阅瞬间卡在网络请求上。URL 已存在时返回 null 并给出提示。
  Future<FeedSource?> addFeed(String url, {String title = ''}) async {
    var clean = url.trim();
    if (clean.isEmpty) return null;
    if (!clean.contains('://')) clean = 'https://$clean';
    final existing = await db.feedSourceByUrl(clean);
    if (existing != null) {
      error = tr('rss.this_feed_is_already_added');
      notifyListeners();
      return null;
    }
    final source = FeedSource(
      title: title.trim().isEmpty ? _titleFromUrl(clean) : title.trim(),
      url: clean,
      siteUrl: _originOf(clean),
    );
    final id = await db.insertFeedSource(source);
    if (id == null || id == 0) {
      error = tr('device.could_not_add_it_check_the_url');
      notifyListeners();
      return null;
    }
    final saved = await db.feedSource(id);
    if (saved == null) return null;
    feeds = [...feeds, saved];
    notifyListeners();
    await _assignDefaultFolder(id);
    await loadFeeds();
    await refreshCounters();
    return await db.feedSource(id);
  }

  Future<void> updateFeed(FeedSource source) async {
    await db.updateFeedSource(source);
    await loadFeeds();
    notifyListeners();
  }

  Future<void> setFeedSyncEnabled(FeedSource source, bool enabled) async {
    final id = source.id;
    if (id == null) return;
    await db.setSyncEnabled(id, enabled);
    await loadFeeds();
    notifyListeners();
  }

  Future<void> setFeedOfflineEnabled(FeedSource source, bool enabled) async {
    final id = source.id;
    if (id == null) return;
    await db.setOfflineEnabled(id, enabled);
    source.offlineEnabled = enabled;
    await loadFeeds();
    notifyListeners();
    _scheduleOfflinePrefetch(delay: const Duration(seconds: 1));
  }

  Future<void> deleteFeed(int id) async {
    await db.deleteFeedSource(id);
    if (scopeFeedId == id) {
      await openScope(RssScope.all);
    }
    await loadFeeds();
    await loadFolders();
    await refreshCounters();
    notifyListeners();
    _scheduleOfflinePrefetch();
  }

  Future<void> reorderFeeds(List<int> ids) async {
    await db.reorderFeedSources(ids);
    await loadFeeds();
    notifyListeners();
  }

  // ==================== 文件夹 ====================

  /// 添加订阅或导入时未指定文件夹，默认归入「默认」文件夹（不存在则自动创建）。
  Future<void> _assignDefaultFolder(int feedId) async {
    try {
      final folder = await _ensureDefaultFolder();
      final folderId = folder?.id;
      if (folderId == null) return;
      await db.addSourceToFolder(folderId, feedId);
      await loadFolders();
      notifyListeners();
    } catch (e) {
      debugPrint('rss default folder failed: $e');
    }
  }

  Future<RssFolder?> _ensureDefaultFolder() async {
    final name = tr('rss.default_folder');
    for (final folder in folders) {
      if (folder.name == name) return folder;
    }
    final created = RssFolder(name: name);
    final id = await db.insertFolder(created);
    if (id == 0) return null;
    created.id = id;
    return created;
  }

  Future<RssFolder?> createFolder(
    String name, {
    String description = '',
  }) async {
    final title = name.trim();
    if (title.isEmpty) return null;
    if (_folderNameTaken(title)) {
      error = tr('rss.folder_name_exists');
      notifyListeners();
      return null;
    }
    final folder = RssFolder(name: title, description: description.trim());
    folder.id = await db.insertFolder(folder);
    await loadFolders();
    notifyListeners();
    return folder;
  }

  /// 返回 false 表示重命名失败（名称为空或与其它文件夹重名）。
  Future<bool> renameFolder(int id, String name, String description) async {
    final title = name.trim();
    if (title.isEmpty) return false;
    if (_folderNameTaken(title, exceptId: id)) {
      error = tr('rss.folder_name_exists');
      notifyListeners();
      return false;
    }
    await db.updateFolder(
      RssFolder(id: id, name: title, description: description.trim()),
    );
    await loadFolders();
    notifyListeners();
    return true;
  }

  /// 文件夹名称唯一（比较前已 trim），重命名时排除自身。
  bool _folderNameTaken(String name, {int? exceptId}) {
    for (final folder in folders) {
      if (folder.id == exceptId) continue;
      if (folder.name == name) return true;
    }
    return false;
  }

  Future<void> deleteFolder(int id) async {
    await db.deleteFolder(id);
    _folderMembers.remove(id);
    if (scope == RssScope.folder && scopeFolderId == id) {
      await openScope(RssScope.all);
    }
    await loadFolders();
    await refreshCounters();
    notifyListeners();
  }

  Future<List<FeedSource>> folderSources(int folderId) =>
      db.folderSources(folderId);

  /// 设置文件夹成员：勾进来的订阅源会从其它文件夹移出，一个源只属于一个文件夹。
  Future<void> setFolderMembers(int folderId, Set<int> sourceIds) async {
    final current = await db.folderSources(folderId);
    final currentIds = current.map((s) => s.id).toSet();
    for (final feed in current.where((s) => !sourceIds.contains(s.id))) {
      await db.removeSourceFromFolder(folderId, feed.id!);
    }
    for (final id in sourceIds.where((id) => !currentIds.contains(id))) {
      await db.addSourceToFolder(folderId, id);
    }
    _folderMembers.clear();
    await loadFolders();
    if (scope == RssScope.folder && scopeFolderId != null) {
      _folderMembers[scopeFolderId!] = await db.folderSources(scopeFolderId!);
      await reload();
    }
    notifyListeners();
  }

  /// 批量把订阅源移动到指定文件夹：先从原有文件夹移除，再加入目标文件夹。
  Future<void> moveFeedsToFolder(Set<int> feedIds, int folderId) async {
    if (feedIds.isEmpty) return;
    await db.moveSourcesToFolder(folderId, feedIds.toList());
    _folderMembers.clear();
    await loadFolders();
    final scopeId = scopeFolderId;
    if (scope == RssScope.folder && scopeId != null) {
      _folderMembers[scopeId] = await db.folderSources(scopeId);
      await reload();
    }
    notifyListeners();
  }

  // ==================== 文章 ====================

  /// 每篇文章的阅读位置（滚动像素偏移）。只在内存里保留：
  /// 退出详情、切换上/下一篇后重进能恢复，重启应用后从头开始。
  /// 写内存很便宜，所以滚动时持续记录，而不是等 dispose。
  final Map<int, double> readOffsets = {};

  /// 阅读位置直接记滚动偏移（像素）：不依赖懒加载列表按已构建块估算的总高度，
  /// 存多少回多少，行为比按比例换算更可预测。
  void saveReadOffset(int id, double offset) => readOffsets[id] = offset;

  double? readOffset(int id) => readOffsets[id];

  Future<RssArticle?> article(int id) => db.article(id);

  Future<void> setRead(RssArticle article, {required bool read}) async {
    final id = article.id;
    if (id == null) return;
    await db.markRead(id, read: read);
    articles = [
      for (final a in articles)
        if (a.id == id) a.copyWith(isRead: read) else a,
    ];
    folders = await db.folders();
    await loadFeeds();
    totalUnread = await db.totalUnread();
    notifyListeners();
  }

  Future<void> setStarred(RssArticle article, {required bool starred}) async {
    final id = article.id;
    if (id == null) return;
    await db.setStarred(id, starred: starred);
    articles = [
      for (final a in articles)
        if (a.id == id) a.copyWith(isStarred: starred) else a,
    ];
    if (scope == RssScope.starred && !starred) {
      articles.removeWhere((a) => a.id == id);
    }
    starredTotal = await db.starredCount();
    notifyListeners();
    _scheduleOfflinePrefetch();
  }

  Future<void> toggleStar(RssArticle article) =>
      setStarred(article, starred: !article.isStarred);

  Future<void> deleteArticle(RssArticle article) async {
    final id = article.id;
    if (id == null) return;
    await db.deleteArticle(id);
    articles.removeWhere((a) => a.id == id);
    folders = await db.folders();
    await loadFeeds();
    totalUnread = await db.totalUnread();
    starredTotal = await db.starredCount();
    notifyListeners();
    _scheduleOfflinePrefetch();
  }

  Future<void> markFeedRead(int feedId) async => markFeedsRead({feedId});

  /// 批量把多个订阅源标为已读：单事务落库 + 末尾一次通知，避免多次全页重建。
  Future<void> markFeedsRead(Set<int> feedIds) async {
    if (feedIds.isEmpty) return;
    await db.markFeedsRead(feedIds);
    if (scope == RssScope.unread) {
      articles.removeWhere((a) => feedIds.contains(a.feedId));
    } else {
      articles = [
        for (final a in articles)
          if (feedIds.contains(a.feedId)) a.copyWith(isRead: true) else a,
      ];
    }
    folders = await db.folders();
    await loadFeeds();
    totalUnread = await db.totalUnread();
    notifyListeners();
  }

  Future<void> markAllRead() async {
    final ids = feeds
        .where((f) => f.unreadCount > 0)
        .map((f) => f.id)
        .whereType<int>()
        .toSet();
    await db.markFeedsRead(ids);
    if (scope == RssScope.unread) {
      articles = [];
    } else {
      articles = [for (final a in articles) a.copyWith(isRead: true)];
    }
    folders = await db.folders();
    await loadFeeds();
    totalUnread = 0;
    notifyListeners();
  }

  Future<void> clearFeedArticles(int feedId) async {
    await db.clearFeedArticles(feedId);
    folders = await db.folders();
    await loadFeeds();
    if (scopeFeedId == feedId || scope == RssScope.all) {
      await reload();
    } else {
      articles.removeWhere((a) => a.feedId == feedId);
    }
    totalUnread = await db.totalUnread();
    starredTotal = await db.starredCount();
    notifyListeners();
    _scheduleOfflinePrefetch();
  }

  Future<int> clearHistory({DateTime? before}) async {
    final removed = await db.clearHistory(before: before);
    totalUnread = await db.totalUnread();
    folders = await db.folders();
    await loadFeeds();
    await reload();
    notifyListeners();
    _scheduleOfflinePrefetch();
    return removed;
  }

  // ==================== 离线图片 ====================

  Future<int> offlineImageSize() => RssOfflineImages.instance.diskSize();

  void _scheduleOfflinePrefetch({Duration delay = const Duration(seconds: 2)}) {
    if (_disposed || !RssOfflineImages.instance.ready) return;
    _offlineTimer?.cancel();
    _offlineTimer = Timer(delay, () => unawaited(_runOfflinePrefetch()));
  }

  /// 离线图片的覆盖范围：全部星标 + 每个离线源最近 [offlinePerFeedLimit] 篇。
  Future<List<OfflineImageTask>> _offlineTargets() async {
    final rows = await db.offlineArticles(perFeedLimit: offlinePerFeedLimit);
    final tasks = <OfflineImageTask>[];
    final seen = <String>{};
    void add(String? url, String referer) {
      if (url == null || !seen.add(url)) return;
      tasks.add(OfflineImageTask(url, referer: referer));
    }

    for (final article in rows) {
      final base = article.link.isEmpty ? null : article.link;
      final referer = article.link;
      add(resolveRssImageUrl(article.imageUrl, base), referer);
      for (final url in rssImageUrls(article.content, baseUrl: base)) {
        add(url, referer);
      }
    }
    return tasks;
  }

  /// 先按数据库当前需要的 URL 对账删旧图，再补齐缺的。
  /// 同一时间只跑一轮；失败静默，阅读时仍会走常规缓存懒加载兜底。
  Future<void> _runOfflinePrefetch() async {
    if (_disposed || !RssOfflineImages.instance.ready) return;
    if (offlinePrefetching || syncing) return;
    if (RssOfflinePrefetcher.instance.running) return;
    try {
      final tasks = await _offlineTargets();
      await RssOfflineImages.instance.reconcile(
        tasks.map((t) => t.url).toSet(),
      );
      final missing = [
        for (final task in tasks)
          if (!RssOfflineImages.instance.contains(task.url)) task,
      ];
      if (missing.isEmpty || _disposed) return;
      if (!await prefetchNetworkAllowed(wifiOnly: settings.wifiOnlyPrefetch)) {
        return;
      }
      if (_disposed) return;

      offlinePrefetching = true;
      offlineImageDone = 0;
      offlineImageTotal = missing.length;
      notifyListeners();

      var lastNotify = DateTime.now();
      await RssOfflinePrefetcher.instance.prefetch(
        missing,
        networkAllowed: () =>
            prefetchNetworkAllowed(wifiOnly: settings.wifiOnlyPrefetch),
        onProgress: (done, total) {
          if (_disposed) return;
          offlineImageDone = done;
          offlineImageTotal = total;
          final now = DateTime.now();
          if (done >= total ||
              now.difference(lastNotify) >= const Duration(milliseconds: 400)) {
            lastNotify = now;
            notifyListeners();
          }
        },
      );
    } catch (e) {
      debugPrint('rss offline prefetch failed: $e');
    } finally {
      if (offlinePrefetching) {
        offlinePrefetching = false;
        if (!_disposed) notifyListeners();
      }
    }
  }

  // ==================== 导入导出 ====================

  Future<String> exportOpml() async {
    final members = <int, List<FeedSource>>{};
    for (final folder in folders) {
      members[folder.id!] = await db.folderSources(folder.id!);
    }
    return RssExchange.exportOpml(feeds, folders, members);
  }

  Future<String> exportCsv() async {
    final folderOf = <String, String>{};
    for (final folder in folders) {
      for (final source in await db.folderSources(folder.id!)) {
        folderOf[source.url] = folder.name;
      }
    }
    return RssExchange.exportCsv(feeds, folderOf: folderOf);
  }

  Future<String> writeExport(String filename, String content) async {
    final dir = Directory(paths.rssExportDir);
    if (!await dir.exists()) await dir.create(recursive: true);
    final file = File(p.join(dir.path, _safeName(filename)));
    await file.writeAsString(content);
    return file.path;
  }

  /// 把二进制文件（如二维码 PNG）写到应用导出目录，返回展示给用户的路径。
  Future<String> writeBinaryFile(String filename, Uint8List bytes) async {
    final dir = Directory(paths.rssExportDir);
    if (!await dir.exists()) await dir.create(recursive: true);
    final file = File(p.join(dir.path, _safeName(filename)));
    await file.writeAsBytes(bytes);
    return file.path;
  }

  /// 返回 (新增订阅数, 新建文件夹数)
  Future<(int, int)> importOpml(String text) async {
    final parsed = RssExchange.parseOpml(text);
    return _applyImport(parsed.sources, parsed.folders);
  }

  Future<(int, int)> importCsv(String text) async {
    final parsed = RssExchange.parseCsvWithFolders(text);
    return _applyImport(parsed.sources, parsed.folders);
  }

  /// 导出跨端数据包（gzip JSON），返回落盘文件路径。
  /// 含订阅、文件夹归属与已读/星标状态；可选附带记事本 CSV 文本。
  /// 不含正文、本地 id 与阅读偏好。
  Future<String> exportSyncBundle({String? notesCsv}) async {
    final feedRows = feeds
        .map((f) => SyncFeed(
              url: f.url,
              title: f.title,
              siteUrl: f.siteUrl,
              feedType: f.feedType,
              syncEnabled: f.syncEnabled,
              offlineEnabled: f.offlineEnabled,
              sortOrder: f.sortOrder,
            ))
        .toList();
    final folderRows = <SyncFolder>[];
    for (final folder in folders) {
      final members = await db.folderSources(folder.id!);
      folderRows.add(SyncFolder(
        folder.name,
        members.map((s) => s.url).toList(),
      ));
    }
    final states = await db.exportArticleStates();
    final bundle = RssSyncBundle(
      createdAt: DateTime.now(),
      feeds: feedRows,
      folders: folderRows,
      states: states,
      notesCsv: notesCsv,
    );
    final stamp = DateTime.now()
        .toIso8601String()
        .replaceAll(':', '-')
        .split('.')
        .first;
    return writeBinaryFile('deer-rss-$stamp.deersync', bundle.encode());
  }

  /// 导入跨端同步包，返回 (新增订阅数, 新建文件夹数, 状态变更数)。
  /// 订阅/文件夹复用 [_applyImport] 的并集逻辑，状态按 (url, guid) 取 OR。
  Future<(int, int, int)> importSyncBundle(List<int> bytes) async {
    final bundle = RssSyncBundle.decode(Uint8List.fromList(bytes));
    final sources = bundle.feeds
        .map((f) => FeedSource(
              title: f.title.isNotEmpty ? f.title : f.url,
              url: f.url,
              siteUrl: f.siteUrl,
              feedType: f.feedType,
              syncEnabled: f.syncEnabled,
              offlineEnabled: f.offlineEnabled,
              sortOrder: f.sortOrder,
            ))
        .toList();
    final folderDefs =
        bundle.folders.map((f) => OpmlFolder(f.name, f.urls)).toList();
    final (added, createdFolders) = await _applyImport(sources, folderDefs);
    final stateChanges = await db.mergeArticleStates(bundle.states);
    await refreshCounters();
    notifyListeners();
    return (added, createdFolders, stateChanges);
  }

  Future<(int, int)> _applyImport(
    List<FeedSource> sources,
    List<OpmlFolder> folderDefs,
  ) async {
    final idByUrl = <String, int>{};
    final addedIds = <int>[];
    var added = 0;
    for (final source in sources) {
      final existing = await db.feedSourceByUrl(source.url);
      if (existing != null) {
        idByUrl[source.url] = existing.id!;
        continue;
      }
      final id = await db.insertFeedSource(source);
      if (id == null || id == 0) continue;
      idByUrl[source.url] = id;
      addedIds.add(id);
      added++;
    }

    var createdFolders = 0;
    final groupedIds = <int>{};
    for (final def in folderDefs) {
      final ids = def.urls.map((u) => idByUrl[u]).whereType<int>().toList();
      if (ids.isEmpty) continue;
      RssFolder? folder;
      for (final f in folders) {
        if (f.name == def.name) {
          folder = f;
          break;
        }
      }
      if (folder == null) {
        final folderId = await db.insertFolder(RssFolder(name: def.name));
        if (folderId == 0) continue;
        folder = RssFolder(id: folderId, name: def.name);
        folders = [...folders, folder];
        createdFolders++;
      }
      for (final id in ids) {
        await db.addSourceToFolder(folder.id!, id);
        groupedIds.add(id);
      }
    }

    final ungrouped = addedIds.where((id) => !groupedIds.contains(id)).toList();
    if (ungrouped.isNotEmpty) {
      final hadDefault = folders.any((f) => f.name == tr('rss.default_folder'));
      final folder = await _ensureDefaultFolder();
      final folderId = folder?.id;
      if (folderId != null) {
        if (!hadDefault) createdFolders++;
        for (final id in ungrouped) {
          await db.addSourceToFolder(folderId, id);
        }
      }
    }

    await loadFeeds();
    await loadFolders();
    await refreshCounters();
    notifyListeners();
    return (added, createdFolders);
  }

  /// 备份当前订阅为 OPML，返回落盘文件路径。
  Future<String> backupNow() async {
    final dir = Directory(paths.rssBackupDir);
    if (!await dir.exists()) await dir.create(recursive: true);
    final stamp = DateTime.now()
        .toIso8601String()
        .replaceAll(':', '-')
        .split('.')
        .first;
    final members = <int, List<FeedSource>>{};
    for (final folder in folders) {
      members[folder.id!] = await db.folderSources(folder.id!);
    }
    final file = File(p.join(dir.path, 'rss_$stamp.opml'));
    await file.writeAsString(RssExchange.exportOpml(feeds, folders, members));

    final backups =
        (await dir.list().where((e) => e is File).toList())
            .where(
              (e) =>
                  p.basename(e.path).startsWith('rss_') &&
                  e.path.endsWith('.opml'),
            )
            .toList()
          ..sort((a, b) => b.path.compareTo(a.path));
    for (final old in backups.skip(3)) {
      try {
        await File(old.path).delete();
      } catch (_) {}
    }
    await store.save(settings, backupAt: DateTime.now());
    return file.path;
  }

  Future<void> _maybeAutoBackup() async {
    if (!settings.autoBackup) return;
    final last = store.lastBackupAt;
    if (last != null && DateTime.now().difference(last).inDays < 7) return;
    try {
      await backupNow();
    } catch (e) {
      debugPrint('rss backup failed: $e');
    }
  }

  // ==================== 设置 ====================

  Future<void> update(void Function(RssSettings) edit) async {
    edit(settings);
    await store.save(settings);
    _applyTimer();
    notifyListeners();
  }

  void clearError() {
    error = null;
    notifyListeners();
  }

  static String _titleFromUrl(String url) {
    final host = urlHost(url);
    if (host.isEmpty) return url;
    return host.replaceFirst('www.', '');
  }

  static String _originOf(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return '';
    return '${uri.scheme}://${uri.host}';
  }

  static String _safeName(String name) =>
      name.replaceAll(RegExp(r'[/\\:*?"<>|]'), '_');
}
