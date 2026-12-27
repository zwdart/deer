import 'dart:convert';
import 'dart:io';

import 'package:deer/core/paths.dart';
import 'package:deer/core/recommended_feeds.dart';
import 'package:deer/core/rss_models.dart';
import 'package:deer/core/rss_settings.dart';
import 'package:deer/rss/pubrss_client.dart';
import 'package:deer/state/discovery_feed_state.dart';
import 'package:deer/state/home_view_model.dart';
import 'package:deer/state/rss_controller.dart';
import 'package:deer/ui/dialogs/rss_dialogs.dart'
    show showCuratedIntroDialog, showPubrssCredentialsDialog;
import 'package:deer/ui/screens/feeds_screen.dart';
import 'package:deer/ui/screens/recommended_feeds_screen.dart';
import 'package:deer/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

/// 不碰数据库的假控制器：订阅/退订只改内存列表并通知监听者。
class _FakeRssController extends RssController {
  _FakeRssController(super.paths) {
    // 测试里不访问公共源池，显式清空凭据让推荐页走本地精选。
    settings
      ..appKey = ''
      ..appSecret = '';
  }

  int _nextId = 100;
  int? movedFolderId;
  Set<int> movedIds = {};

  // 「查看」按需同步的可控结果。
  int syncOneCalls = 0;
  int? syncedFeedId;
  int syncOneResult = 0;
  String? syncOneError;

  @override
  Future<FeedSource?> addFeed(String url, {String title = ''}) async {
    final feed = FeedSource(id: _nextId++, title: title, url: url);
    feeds = [...feeds, feed];
    notifyListeners();
    return feed;
  }

  @override
  Future<int> syncOne(int feedId) async {
    syncOneCalls++;
    syncedFeedId = feedId;
    if (syncOneError != null) {
      error = syncOneError;
      notifyListeners();
    }
    return syncOneResult;
  }

  @override
  Future<void> deleteFeed(int id) async {
    feeds = feeds.where((f) => f.id != id).toList();
    notifyListeners();
  }

  @override
  Future<void> moveFeedsToFolder(Set<int> feedIds, int folderId) async {
    movedFolderId = folderId;
    movedIds = {...feedIds};
    notifyListeners();
  }

  @override
  Future<void> openScope(RssScope next, {int? feedId, int? folderId}) async {
    scope = next;
    scopeFeedId = feedId;
    scopeFolderId = folderId;
    notifyListeners();
  }

  /// 测试里不落盘、不重排同步定时器，只改内存设置。
  @override
  Future<void> update(void Function(RssSettings) edit) async {
    edit(settings);
    notifyListeners();
  }
}

class _FakeAssetBundle extends AssetBundle {
  _FakeAssetBundle(this._assets);

  final Map<String, String> _assets;

  @override
  Future<ByteData> load(String key) async {
    final text = _assets[key];
    if (text == null) throw FlutterError('missing asset: $key');
    return ByteData.sublistView(Uint8List.fromList(utf8.encode(text)));
  }
}

AppPaths _testPaths() {
  final dir = Directory.systemTemp.createTempSync('deer_rss_ui_');
  addTearDown(() => dir.deleteSync(recursive: true));
  return AppPaths()..dataDir = dir.path;
}

Future<HomeViewModel> _pumpScreen(
  WidgetTester tester,
  RssController rss, {
  PubrssClient? client,
}) async {
  tester.view.physicalSize = const Size(1280, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final home = HomeViewModel();
  addTearDown(home.dispose);

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<RssController>.value(value: rss),
        ChangeNotifierProvider<HomeViewModel>.value(value: home),
      ],
      child: MaterialApp(
        theme: buildAppTheme(
          brightness: Brightness.light,
          platform: TargetPlatform.linux,
        ),
        home: RecommendedFeedsScreen(client: client),
      ),
    ),
  );
  // 首次加载会请求公共源接口；测试环境 HTTP 立即失败，回退到本地精选。
  await tester.pumpAndSettle();
  return home;
}

Map<String, dynamic> _sourceJson(String title) => {
  'rssid': 'aB3kM9qRsTuv',
  'title': title,
  'feed_url': 'https://example.com/feed.xml',
  'site_url': 'https://example.com',
  'description': '描述',
  'category': '科技',
  'share_url': '',
  'note': '备注',
};

http.Response _pubrssOk(List<Map<String, dynamic>> items) => http.Response(
  jsonEncode({
    'code': 0,
    'data': {
      'items': items,
      'page': 1,
      'totalPages': 1,
      'categories': [
        {'name': '科技', 'count': 1},
      ],
    },
  }),
  200,
  headers: {'content-type': 'application/json'},
);

/// 构造可计数的公共源假服务：第 n 次请求由 [respond] 决定返回。
({PubrssClient client, int Function() calls}) _mockPubrssClient(
  http.Response Function(int call) respond,
) {
  var calls = 0;
  final httpClient = MockClient((request) async {
    calls++;
    return respond(calls);
  });
  return (
    client: PubrssClient(
      appKey: 'ak-test',
      appSecret: 'sk-test',
      baseUrl: 'https://example.test',
      httpClient: httpClient,
    ),
    calls: () => calls,
  );
}

Finder _dialogText(String text) =>
    find.descendant(of: find.byType(Dialog), matching: find.text(text));

/// 按下标签定位输入框，不依赖字段顺序（弹框新增字段时不会误伤测试）。
Finder _field(String label) => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.labelText == label,
);

/// 以桌面尺寸挂载独立的订阅源管理页。
Future<HomeViewModel> _pumpFeedsScreen(
  WidgetTester tester,
  RssController rss, {
  Size size = const Size(1280, 2600),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final home = HomeViewModel();
  addTearDown(home.dispose);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<RssController>.value(value: rss),
        ChangeNotifierProvider<HomeViewModel>.value(value: home),
      ],
      child: MaterialApp(
        theme: buildAppTheme(
          brightness: Brightness.light,
          platform: TargetPlatform.linux,
        ),
        home: const FeedsScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return home;
}

void main() {
  testWidgets('已订阅卡片只保留右上角图标，不再显示按钮或标签', (tester) async {
    final rss = _FakeRssController(_testPaths());
    final first = RssController.recommended.first;
    await rss.addFeed(first.url, title: first.name);

    await _pumpScreen(tester, rss);

    final total = RssController.recommended.length;
    expect(find.text('订阅'), findsNWidgets(total - 1));
    expect(find.text('已订阅'), findsNothing);
    expect(find.text('取消订阅'), findsNothing);
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
  });

  testWidgets('点「订阅」按钮直接订阅且不弹详情', (tester) async {
    final rss = _FakeRssController(_testPaths());
    await _pumpScreen(tester, rss);

    final feed = RssController.recommended[1];
    final card = find
        .ancestor(of: find.text(feed.name), matching: find.byType(InkWell))
        .first;
    await tester.tap(find.descendant(of: card, matching: find.text('订阅')));
    await tester.pumpAndSettle();

    expect(find.byType(Dialog), findsNothing);
    expect(rss.feeds.map((f) => f.url), contains(feed.url));
    // 订阅成功的卡片去掉按钮，只留右上角已订阅图标。
    expect(find.text('已订阅'), findsNothing);
    expect(
      find.text('订阅'),
      findsNWidgets(RssController.recommended.length - 1),
    );
  });

  testWidgets('点卡片打开详情弹框，地址可检测、信息不再有复制图标', (tester) async {
    final rss = _FakeRssController(_testPaths());
    await _pumpScreen(tester, rss);

    final feed = RssController.recommended[2];
    await tester.tap(find.text(feed.name));
    await tester.pumpAndSettle();

    // 点击卡片只打开详情，不会顺手订阅。
    expect(rss.feeds, isEmpty);
    expect(find.byType(Dialog), findsOneWidget);
    expect(_dialogText(feed.name), findsOneWidget);
    expect(_dialogText('RSS 地址'), findsOneWidget);
    expect(_dialogText(feed.url), findsOneWidget);
    expect(
      find.descendant(of: find.byType(Dialog), matching: find.byTooltip('复制')),
      findsNothing,
    );
    expect(
      find.descendant(of: find.byType(Dialog), matching: find.byTooltip('检测')),
      findsOneWidget,
    );
  });

  testWidgets('详情弹框内支持订阅/取消订阅切换', (tester) async {
    final rss = _FakeRssController(_testPaths());
    await _pumpScreen(tester, rss);

    final feed = RssController.recommended[2];
    await tester.tap(find.text(feed.name));
    await tester.pumpAndSettle();

    // 未订阅 → 点「订阅」→ 按钮变为「取消订阅」。
    await tester.tap(_dialogText('订阅'));
    await tester.pumpAndSettle();
    expect(rss.feeds.map((f) => f.url), contains(feed.url));
    expect(_dialogText('取消订阅'), findsOneWidget);

    // 点「取消订阅」→ 先确认 → 退订后按钮还原为「订阅」。
    await tester.tap(_dialogText('取消订阅'));
    await tester.pumpAndSettle();
    expect(find.text('确定'), findsOneWidget);
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();

    expect(rss.feeds, isEmpty);
    expect(_dialogText('订阅'), findsOneWidget);
  });

  testWidgets('订阅源页点卡片回到资讯页只看该源的信息流', (tester) async {
    final rss = _FakeRssController(_testPaths());
    final feed = RssController.recommended[1];
    await rss.addFeed(feed.url, title: feed.name);

    final home = await _pumpFeedsScreen(tester, rss);

    // 点击订阅源卡片：不弹详情，直接回到资讯页只看该源。
    await tester.tap(find.text(feed.name));
    await tester.pumpAndSettle();

    expect(find.byType(Dialog), findsNothing);
    expect(rss.scope, RssScope.feed);
    expect(rss.scopeFeedId, rss.feeds.single.id);
    expect(home.index, 0);
  });

  testWidgets('点文件夹卡片同样回到资讯页信息流', (tester) async {
    final rss = _FakeRssController(_testPaths());
    await rss.addFeed('https://a.example/feed', title: '源 A');
    rss.folders = [RssFolder(id: 1, name: '科技')];

    final home = await _pumpFeedsScreen(tester, rss);
    expect(find.text('添加订阅源'), findsOneWidget);

    await tester.tap(find.text('科技'));
    await tester.pumpAndSettle();

    expect(rss.scope, RssScope.folder);
    expect(rss.scopeFolderId, 1);
    // 回到资讯页看该文件夹的信息流。
    expect(home.index, 0);
  });

  testWidgets('订阅源信息收进卡片菜单，点「订阅源详情」才弹出', (tester) async {
    final rss = _FakeRssController(_testPaths());
    final feed = RssController.recommended[1];
    await rss.addFeed(feed.url, title: feed.name);

    await _pumpFeedsScreen(tester, rss);

    await tester.tap(find.byTooltip('订阅源操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('订阅源详情'));
    await tester.pumpAndSettle();

    expect(find.byType(Dialog), findsOneWidget);
    expect(_dialogText(feed.url), findsOneWidget);
  });

  testWidgets('卡片菜单支持把订阅源移到文件夹', (tester) async {
    final rss = _FakeRssController(_testPaths());
    final feed = RssController.recommended[1];
    await rss.addFeed(feed.url, title: feed.name);
    rss.folders = [RssFolder(id: 7, name: '科技')];

    await _pumpFeedsScreen(tester, rss);

    await tester.tap(find.byTooltip('订阅源操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移到文件夹'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(Dialog), matching: find.text('科技')),
    );
    await tester.pumpAndSettle();

    expect(rss.movedFolderId, 7);
    expect(rss.movedIds, {rss.feeds.single.id});
    expect(find.text('已移到「科技」'), findsOneWidget);
  });

  testWidgets('详情弹框已订阅源提供「查看」与「取消订阅」', (tester) async {
    final rss = _FakeRssController(_testPaths());
    final feed = RssController.recommended[1];
    await rss.addFeed(feed.url, title: feed.name);

    await _pumpFeedsScreen(tester, rss);

    await tester.tap(find.byTooltip('订阅源操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('订阅源详情'));
    await tester.pumpAndSettle();

    expect(_dialogText('关闭'), findsNothing);
    expect(_dialogText('查看'), findsOneWidget);
    expect(_dialogText('取消订阅'), findsOneWidget);
  });

  testWidgets('「查看」拉到文章后提示数量并跳到该源信息流', (tester) async {
    final rss = _FakeRssController(_testPaths());
    final feed = RssController.recommended[1];
    await rss.addFeed(feed.url, title: feed.name);
    rss.syncOneResult = 3;
    final home = await _pumpScreen(tester, rss);

    await tester.tap(find.text(feed.name));
    await tester.pumpAndSettle();
    await tester.tap(_dialogText('查看'));
    await tester.pumpAndSettle();

    expect(rss.syncOneCalls, 1);
    expect(rss.syncedFeedId, rss.feeds.single.id);
    expect(rss.scope, RssScope.feed);
    expect(rss.scopeFeedId, rss.feeds.single.id);
    expect(home.index, 0);
    expect(find.byType(Dialog), findsNothing);
    expect(find.text('已拉取 3 篇文章'), findsOneWidget);
  });

  testWidgets('「查看」无新文章时静默跳转，不弹提示', (tester) async {
    final rss = _FakeRssController(_testPaths());
    final feed = RssController.recommended[1];
    await rss.addFeed(feed.url, title: feed.name);
    rss.syncOneResult = 0;
    await _pumpScreen(tester, rss);

    await tester.tap(find.text(feed.name));
    await tester.pumpAndSettle();
    await tester.tap(_dialogText('查看'));
    await tester.pumpAndSettle();

    expect(rss.syncOneCalls, 1);
    expect(rss.scope, RssScope.feed);
    expect(rss.scopeFeedId, rss.feeds.single.id);
    expect(find.byType(Dialog), findsNothing);
    expect(find.text('本次没有拉取到新文章'), findsNothing);
    expect(find.text('已拉取 0 篇文章'), findsNothing);
  });

  testWidgets('「查看」拉取失败时提示原因，留在弹框不跳转', (tester) async {
    final rss = _FakeRssController(_testPaths());
    final feed = RssController.recommended[1];
    await rss.addFeed(feed.url, title: feed.name);
    rss.syncOneError = '网络连接超时';
    await _pumpScreen(tester, rss);

    await tester.tap(find.text(feed.name));
    await tester.pumpAndSettle();
    await tester.tap(_dialogText('查看'));
    await tester.pumpAndSettle();

    expect(rss.syncOneCalls, 1);
    expect(rss.scope, RssScope.all);
    expect(find.byType(Dialog), findsOneWidget);
    expect(find.text('同步失败：网络连接超时'), findsOneWidget);
    expect(rss.error, isNull);
  });

  testWidgets('窄屏下详情弹框底部按钮不溢出', (tester) async {
    final rss = _FakeRssController(_testPaths());
    final feed = RssController.recommended[1];
    await rss.addFeed(feed.url, title: feed.name);

    await _pumpFeedsScreen(tester, rss, size: const Size(360, 800));

    await tester.tap(find.byTooltip('订阅源操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('订阅源详情'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(_dialogText(feed.url), findsOneWidget);
    expect(_dialogText('取消订阅'), findsOneWidget);
  });

  testWidgets('小屏下检测结果展开后弹框限高、头部与底部按钮仍可见', (tester) async {
    final rss = _FakeRssController(_testPaths());
    final feed = RssController.recommended[1];
    await rss.addFeed(feed.url, title: feed.name);

    // 极小的屏幕：内容（含检测结果面板）必然超过弹框高度上限。
    await _pumpFeedsScreen(tester, rss, size: const Size(360, 300));

    await tester.tap(find.byTooltip('订阅源操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('订阅源详情'));
    await tester.pumpAndSettle();

    // 展开检测结果面板（测试环境网络失败，面板显示失败原因与重试）。
    await tester.tap(
      find.descendant(of: find.byType(Dialog), matching: find.byTooltip('检测')),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);

    // 头部主操作与底部次操作都固定：即使中间内容很长，两者仍在屏幕内，
    // 且间距被压缩在受限的弹框高度里，而不是被内容顶出屏幕。
    expect(_dialogText('查看'), findsOneWidget);
    expect(_dialogText('取消订阅'), findsOneWidget);
    final head = tester.getRect(_dialogText('查看'));
    final foot = tester.getRect(_dialogText('取消订阅'));
    expect(head.top, greaterThanOrEqualTo(0));
    expect(head.bottom, lessThanOrEqualTo(300));
    expect(foot.top, greaterThanOrEqualTo(0));
    expect(foot.bottom, lessThanOrEqualTo(300));
    expect(foot.top - head.bottom, lessThan(220));
  });

  testWidgets('订阅卡片支持批量选择并移到文件夹', (tester) async {
    final rss = _FakeRssController(_testPaths());
    await rss.addFeed('https://a.example/feed', title: '源 A');
    await rss.addFeed('https://b.example/feed', title: '源 B');
    rss.folders = [RssFolder(id: 1, name: '科技')];

    await _pumpFeedsScreen(tester, rss);

    // 添加入口只在列表磁贴里，不再有右下角 FAB。
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(find.text('添加订阅源'), findsOneWidget);

    // 进入批量选择，点卡片选中一个订阅源。
    await tester.tap(find.byTooltip('批量选择'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('源 A'));
    await tester.pumpAndSettle();
    expect(find.text('已选 1 项'), findsOneWidget);

    // 移到「科技」文件夹。
    await tester.tap(find.text('移到文件夹'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(Dialog), matching: find.text('科技')),
    );
    await tester.pumpAndSettle();

    expect(rss.movedFolderId, 1);
    expect(rss.movedIds, {rss.feeds.first.id});
    expect(find.text('已选 1 项'), findsNothing);
    expect(find.text('已将 1 个订阅源移到「科技」'), findsOneWidget);

    // 长按卡片也能进入批量选择，取消后恢复普通浏览。
    await tester.longPress(find.text('源 B'));
    await tester.pumpAndSettle();
    expect(find.text('已选 1 项'), findsOneWidget);
    await tester.tap(find.byTooltip('取消'));
    await tester.pumpAndSettle();
    expect(find.text('已选 1 项'), findsNothing);
  });

  testWidgets('订阅列表为空时只保留列表内的添加入口', (tester) async {
    final rss = _FakeRssController(_testPaths());

    await _pumpFeedsScreen(tester, rss);

    expect(find.byType(FloatingActionButton), findsNothing);

    expect(find.byType(FloatingActionButton), findsNothing);
    expect(find.text('添加订阅源'), findsOneWidget);
    expect(find.byTooltip('批量选择'), findsNothing);
  });

  testWidgets('添加订阅源表单提供地址检测入口', (tester) async {
    final rss = _FakeRssController(_testPaths());
    await _pumpFeedsScreen(tester, rss);

    await tester.tap(find.text('添加订阅源'));
    await tester.pumpAndSettle();

    expect(find.text('添加并订阅'), findsOneWidget);
    expect(find.byTooltip('检测'), findsOneWidget);
    expect(find.byTooltip('复制'), findsNothing);
  });

  testWidgets('卡片占位：仅无描述时显示 logo + deer，有描述不显示', (tester) async {
    final original = RssController.recommended;
    addTearDown(() => RssController.recommended = original);

    const raw = '''
    [
      {"title": "有描述源", "url": "https://a.com/feed", "category": "科技", "description": "这里是一段介绍文案"},
      {"title": "无描述源", "url": "https://b.com/feed", "category": "科技"}
    ]
    ''';
    await RssController.loadRecommended(
      bundle: _FakeAssetBundle({recommendedFeedsAsset: raw}),
    );
    final rss = _FakeRssController(_testPaths());
    addTearDown(rss.dispose);
    await _pumpScreen(tester, rss);

    // 只有无描述卡片显示 logo + deer 占位；有描述卡片只显示正文。
    expect(find.byType(Image), findsOneWidget);
    expect(find.text('deer'), findsOneWidget);
    expect(find.text('这里是一段介绍文案'), findsOneWidget);
  });

  testWidgets('长介绍卡片按三行省略且不溢出', (tester) async {
    final original = RssController.recommended;
    addTearDown(() => RssController.recommended = original);

    const raw = '''
    [
      {"title": "长文源", "url": "https://long.com/feed", "category": "科技", "description": "这是一段非常非常长的介绍文字，用来验证卡片在收紧高度后最多只显示三行并且省略号正常出现，绝不能发生纵向溢出或者把卡片撑高，需要完整的覆盖多行内容的场景"}
    ]
    ''';
    await RssController.loadRecommended(
      bundle: _FakeAssetBundle({recommendedFeedsAsset: raw}),
    );
    final rss = _FakeRssController(_testPaths());
    addTearDown(rss.dispose);
    await _pumpScreen(tester, rss);

    expect(find.text('长文源'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('右上角按钮：桌面端多一个刷新，仍无「换一批」「更多」', (tester) async {
    final rss = _FakeRssController(_testPaths());
    await _pumpScreen(tester, rss);

    expect(find.byTooltip('搜索'), findsOneWidget);
    expect(find.byTooltip('扫一扫'), findsOneWidget);
    // 说明是顶栏图标，列表底部不再有文字按钮。
    expect(find.byTooltip('精选订阅源'), findsOneWidget);
    expect(find.widgetWithText(TextButton, '精选订阅源'), findsNothing);
    // 桌面端额外提供刷新按钮（鼠标拖拽不触发下拉刷新）。
    expect(find.byTooltip('刷新'), findsOneWidget);
    expect(find.byIcon(Icons.refresh), findsOneWidget);
    // 翻页只走列表底部的「加载更多」，顶栏不再有「换一批」。
    expect(find.byTooltip('换一批'), findsNothing);
    expect(find.byTooltip('更多'), findsNothing);

    // 搜索图标展开输入框；再次点击关闭并恢复。
    await tester.tap(find.byTooltip('搜索'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    await tester.tap(find.byTooltip('关闭搜索'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('桌面端刷新按钮重新拉取公共源并替换列表', (tester) async {
    final rss = _FakeRssController(_testPaths());
    final mock = _mockPubrssClient(
      (call) => _pubrssOk([_sourceJson(call == 1 ? '旧源' : '刷新后的新源')]),
    );
    await _pumpScreen(tester, rss, client: mock.client);
    expect(find.text('旧源'), findsOneWidget);
    expect(mock.calls(), 1);

    await tester.tap(find.byTooltip('刷新'));
    await tester.pumpAndSettle();
    expect(mock.calls(), 2);
    expect(find.text('旧源'), findsNothing);
    expect(find.text('刷新后的新源'), findsOneWidget);
  });

  testWidgets('下拉刷新重新拉取列表并替换内容', (tester) async {
    final rss = _FakeRssController(_testPaths());
    final mock = _mockPubrssClient(
      (call) => _pubrssOk([_sourceJson(call == 1 ? '旧源' : '下拉后的新源')]),
    );
    await _pumpScreen(tester, rss, client: mock.client);
    expect(find.text('旧源'), findsOneWidget);

    // 测试窗口高 2600，刷新触发阈值约视口 25%（≈650px），需拖过阈值。
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 900));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(mock.calls(), 2);
    expect(find.text('下拉后的新源'), findsOneWidget);
  });

  testWidgets('刷新失败保留已有列表并提示当前为上次加载的内容', (tester) async {
    final rss = _FakeRssController(_testPaths());
    final mock = _mockPubrssClient((call) {
      if (call == 1) return _pubrssOk([_sourceJson('已有源')]);
      return http.Response('server down', 500);
    });
    await _pumpScreen(tester, rss, client: mock.client);
    expect(find.text('已有源'), findsOneWidget);

    await tester.tap(find.byTooltip('刷新'));
    await tester.pumpAndSettle();
    expect(mock.calls(), 2);
    // 旧列表不被本地精选覆盖。
    expect(find.text('已有源'), findsOneWidget);
    expect(find.text('服务器暂时不可用，当前显示上次加载的列表。'), findsOneWidget);
  });

  testWidgets('「说明」弹框展示标题与要点，不放数字卡和文字按钮', (tester) async {
    final rss = _FakeRssController(_testPaths());
    await _pumpScreen(tester, rss);

    // 「说明」走右上角图标。
    await tester.tap(find.byTooltip('精选订阅源'));
    await tester.pumpAndSettle();

    expect(_dialogText('精选订阅源'), findsOneWidget);
    expect(_dialogText('管理员维护的公共 RSS 源池'), findsOneWidget);
    // 接口不可用时走本地兜底：只展示三条要点，不再展示规模数字卡。
    expect(_dialogText('按分类浏览，滚到底点「加载更多」继续看下一页。'), findsOneWidget);
    expect(_dialogText('点击卡片查看详情，订阅与退订都在详情里完成。'), findsOneWidget);
    expect(_dialogText('订阅和内容只保存在这台设备上，不会上传。'), findsOneWidget);
    // 底部改为「关于 deer」卡片：四个快捷入口，不再有复制链接/打开浏览器按钮。
    expect(_dialogText('关于 deer'), findsOneWidget);
    expect(_dialogText('官网'), findsOneWidget);
    expect(_dialogText('小店'), findsOneWidget);
    expect(_dialogText('赞助'), findsOneWidget);
    expect(_dialogText('发现'), findsOneWidget);
    expect(find.byTooltip('复制链接'), findsNothing);
    expect(find.byTooltip('在浏览器中打开'), findsNothing);
    expect(_dialogText('${RssController.recommended.length}'), findsNothing);
    expect(_dialogText('本批展示'), findsNothing);
    expect(_dialogText('公共源池'), findsNothing);
    expect(_dialogText('本地精选'), findsNothing);
    expect(_dialogText('关闭'), findsNothing);
    expect(_dialogText('确定'), findsNothing);
  });

  testWidgets('窄窗口下说明弹框不溢出', (tester) async {
    final rss = _FakeRssController(_testPaths());
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ChangeNotifierProvider<RssController>.value(
        value: rss,
        child: MaterialApp(
          theme: buildAppTheme(
            brightness: Brightness.light,
            platform: TargetPlatform.linux,
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => showCuratedIntroDialog(
                    context,
                    title: '精选订阅源',
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(_dialogText('精选订阅源'), findsOneWidget);
    expect(_dialogText('关于 deer'), findsOneWidget);
    expect(tester.getRect(find.byType(Dialog)).width, lessThanOrEqualTo(420));
  });

  testWidgets('公共源池凭据弹框保存后写入设置并关闭', (tester) async {
    final rss = _FakeRssController(_testPaths());
    await tester.pumpWidget(
      ChangeNotifierProvider<RssController>.value(
        value: rss,
        child: MaterialApp(
          theme: buildAppTheme(
            brightness: Brightness.light,
            platform: TargetPlatform.linux,
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => showPubrssCredentialsDialog(context),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(_dialogText('公共源池接口'), findsOneWidget);

    await tester.enterText(_field('服务地址'), ' https://rss.example.com ');
    await tester.enterText(_field('AppKey'), ' ak-123 ');
    await tester.enterText(_field('AppSecret'), 'sk-456');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    // 前后空白会被去掉，设置里不留脏数据。
    expect(rss.settings.pubrssBaseUrl, 'https://rss.example.com');
    expect(rss.settings.appKey, 'ak-123');
    expect(rss.settings.appSecret, 'sk-456');
    expect(find.byType(Dialog), findsNothing);
  });

  Future<RssController> pumpCredentialsDialog(WidgetTester tester) async {
    final rss = _FakeRssController(_testPaths());
    await tester.pumpWidget(
      ChangeNotifierProvider<RssController>.value(
        value: rss,
        child: MaterialApp(
          theme: buildAppTheme(
            brightness: Brightness.light,
            platform: TargetPlatform.linux,
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => showPubrssCredentialsDialog(context),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return rss;
  }

  testWidgets('正式/测试两套参数独立保存，切换即生效', (tester) async {
    final rss = await pumpCredentialsDialog(tester);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(_dialogText('正式'), findsOneWidget);
    expect(_dialogText('测试'), findsOneWidget);

    // 填正式参数后切到「测试」：正式参数应落盘，激活环境立即变为测试。
    await tester.enterText(_field('服务地址'), 'https://prod.example.com');
    await tester.enterText(_field('AppKey'), 'ak-prod');
    await tester.enterText(_field('AppSecret'), 'sk-prod');
    await tester.tap(_dialogText('测试'));
    await tester.pumpAndSettle();

    expect(rss.settings.pubrssEnv, 'test');
    expect(rss.settings.appKey, 'ak-prod');
    expect(rss.settings.pubrssBaseUrl, 'https://prod.example.com');
    expect(rss.settings.activePubrss.appKey, isEmpty);

    // 填测试参数并保存：只覆盖测试环境，正式环境不受影响。
    await tester.enterText(_field('服务地址'), 'https://test.example.com');
    await tester.enterText(_field('AppKey'), 'ak-test');
    await tester.enterText(_field('AppSecret'), 'sk-test');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    expect(rss.settings.pubrssEnv, 'test');
    expect(rss.settings.testBaseUrl, 'https://test.example.com');
    expect(rss.settings.testAppKey, 'ak-test');
    expect(rss.settings.testAppSecret, 'sk-test');
    expect(rss.settings.appKey, 'ak-prod');
    expect(rss.settings.appSecret, 'sk-prod');
    expect(rss.settings.activePubrss.appKey, 'ak-test');

    // 重新打开，切回「正式」：激活环境再次生效，输入框回填正式参数。
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(_dialogText('正式'));
    await tester.pumpAndSettle();
    expect(rss.settings.pubrssEnv, 'prod');
    expect(rss.settings.activePubrss.appKey, 'ak-prod');
    expect(tester.widget<TextField>(_field('AppKey')).controller?.text,
        'ak-prod');
  });

  testWidgets('测试连接按钮展示连接结果', (tester) async {
    final rss = await pumpCredentialsDialog(tester);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.widgetWithText(OutlinedButton, '测试连接'), findsOneWidget);
    await tester.enterText(_field('服务地址'), 'not-a-url');
    await tester.tap(find.widgetWithText(OutlinedButton, '测试连接'));
    await tester.pumpAndSettle();

    expect(_dialogText('连接失败：公共源服务地址无效'), findsOneWidget);
    // 试连不落盘。
    expect(rss.settings.pubrssBaseUrl, 'https://www.dart.xin');
  });

  testWidgets('右上角复制/粘贴整包搬运三项参数，粘贴不自动落盘',
      (tester) async {
    final rss = await pumpCredentialsDialog(tester);
    String? clipboard;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard = (call.arguments as Map)['text'] as String?;
        return null;
      }
      if (call.method == 'Clipboard.getData') {
        return clipboard == null
            ? null
            : <String, dynamic>{'text': clipboard};
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    // 预置一份已保存的参数，用于验证粘贴不会自动落盘覆盖。
    rss.settings
      ..pubrssBaseUrl = 'https://saved.example.com'
      ..appKey = 'ak-saved'
      ..appSecret = 'sk-saved';
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.enterText(_field('服务地址'), 'https://copy.example.com');
    await tester.enterText(_field('AppKey'), 'ak-copy');
    await tester.enterText(_field('AppSecret'), 'sk-copy');

    // 复制按 服务地址 / AppKey / AppSecret 顺序换行写入剪贴板。
    await tester.tap(find.byTooltip('复制三项参数'));
    await tester.pumpAndSettle();
    expect(clipboard, 'https://copy.example.com\nak-copy\nsk-copy');

    // 改乱输入框后粘贴覆盖，只改输入框、不自动落盘。
    await tester.enterText(_field('AppKey'), 'ak-dirty');
    await tester.tap(find.byTooltip('粘贴覆盖三项参数'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(_field('服务地址')).controller?.text,
        'https://copy.example.com');
    expect(tester.widget<TextField>(_field('AppKey')).controller?.text,
        'ak-copy');
    expect(tester.widget<TextField>(_field('AppSecret')).controller?.text,
        'sk-copy');
    expect(rss.settings.appKey, 'ak-saved');

    // 空剪贴板不覆盖现有输入。
    clipboard = '';
    await tester.enterText(_field('AppKey'), 'ak-keep');
    await tester.tap(find.byTooltip('粘贴覆盖三项参数'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(_field('AppKey')).controller?.text,
        'ak-keep');
  });

  test('精选从 JSON asset 加载，缺项/重复被过滤，失败时保留当前列表', () async {
    final original = RssController.recommended;
    addTearDown(() => RssController.recommended = original);

    const raw = '''
    [
      {"title": "测试源", "url": "https://example.com/feed", "category": "科技", "description": "描述"},
      {"title": "缺地址", "url": ""},
      {"title": "重复源", "url": "https://example.com/feed"}
    ]
    ''';
    await RssController.loadRecommended(
      bundle: _FakeAssetBundle({recommendedFeedsAsset: raw}),
    );
    expect(RssController.recommended, hasLength(1));
    expect(RssController.recommended.single.name, '测试源');
    expect(RssController.recommended.single.category, '科技');

    // asset 缺失、JSON 损坏、空列表：都不改动当前列表。
    await RssController.loadRecommended(bundle: _FakeAssetBundle({}));
    expect(RssController.recommended.single.name, '测试源');
    await RssController.loadRecommended(
      bundle: _FakeAssetBundle({recommendedFeedsAsset: 'not json'}),
    );
    expect(RssController.recommended.single.name, '测试源');
    await RssController.loadRecommended(
      bundle: _FakeAssetBundle({recommendedFeedsAsset: '[]'}),
    );
    expect(RssController.recommended.single.name, '测试源');
  });

  test('加载更多追加时按 url 去重', () {
    RecommendedFeed feed(String name, String url) => RecommendedFeed(name, url);
    final existing = [
      feed('A', 'https://a.com/feed'),
      feed('B', 'https://b.com/feed'),
    ];
    final merged = appendFeeds(existing, [
      feed('B2', 'https://b.com/feed'), // 与 B 同 url，跳过
      feed('C', 'https://c.com/feed'),
      feed('C2', 'https://c.com/feed'), // 同批次内重复，跳过
    ]);
    expect(merged.map((f) => f.name), ['A', 'B', 'C']);
    // 原列表不被修改。
    expect(existing.length, 2);
  });
}
