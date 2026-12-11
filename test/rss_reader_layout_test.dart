import 'dart:io';

import 'package:deer/core/paths.dart';
import 'package:deer/core/rss_models.dart';
import 'package:deer/state/rss_controller.dart';
import 'package:deer/ui/screens/image_gallery_screen.dart';
import 'package:deer/ui/screens/rss_reader_screen.dart';
import 'package:deer/ui/theme.dart';
import 'package:deer/ui/widgets/rss_cards.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

/// 不碰数据库的假控制器：详情页取全文返回 null，直接用传入的文章渲染。
class _FakeRssController extends RssController {
  _FakeRssController(super.paths);

  @override
  Future<RssArticle?> article(int id) async => null;

  @override
  Future<void> setRead(RssArticle article, {required bool read}) async {}
}

RssArticle _longArticle() => RssArticle(
      id: 1,
      feedId: 1,
      title: '一篇足够长的文章',
      content: List.generate(
        40,
        (index) => '<p>第 $index 段正文，用来把页面撑出可滚动的范围。</p>',
      ).join(),
    );

RssArticle _imageArticle() => RssArticle(
      id: 2,
      feedId: 1,
      title: '带图的文章',
      imageUrl: 'https://img.test/cover.png',
      content: '<p>正文第一段。</p><img src="https://img.test/body.png" />',
    );

Future<void> _pumpReader(
  WidgetTester tester,
  RssArticle article, {
  Size size = const Size(1400, 1000),
  TargetPlatform platform = TargetPlatform.linux,
  // 带网络图片时占位用的 CircularProgressIndicator 一直在动，
  // pumpAndSettle 永远等不到静止，这类用例改用固定时长推进。
  bool settle = true,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final dir = Directory.systemTemp.createTempSync('deer_reader_');
  addTearDown(() => dir.deleteSync(recursive: true));

  await tester.pumpWidget(
    ChangeNotifierProvider<RssController>.value(
      value: _FakeRssController(AppPaths()..dataDir = dir.path),
      child: MaterialApp(
        theme: buildAppTheme(
          brightness: Brightness.light,
          platform: platform,
        ),
        home: RssReaderScreen(article: article),
      ),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }
}

Future<void> _wheel(WidgetTester tester, Offset at) async {
  final pointer = TestPointer(1, PointerDeviceKind.mouse)..hover(at);
  await tester.sendEventToBinding(pointer.scroll(const Offset(0, 120)));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('正文两侧空白处滚轮也能滚动', (tester) async {
    await _pumpReader(tester, _longArticle());

    // 滚动视图铺满整个窗口宽度，列宽靠内部留白居中。
    expect(tester.getSize(find.byType(CustomScrollView)).width, 1400);
    final position = tester.state<ScrollableState>(find.byType(Scrollable)).position;
    expect(position.pixels, 0);

    // 左侧空白（正文列从 (1400-720)/2=340 开始）与右侧空白都应能翻页。
    await _wheel(tester, const Offset(80, 500));
    expect(position.pixels, greaterThan(0));

    final scrolled = position.pixels;
    await _wheel(tester, const Offset(1320, 500));
    expect(position.pixels, greaterThan(scrolled));
  });

  testWidgets('正文列宽仍受设置限制', (tester) async {
    await _pumpReader(tester, _longArticle());

    final title = find.text('一篇足够长的文章');
    // 默认列宽 720：左边缘 = (1400-720)/2 + 20 内边距。
    expect(tester.getTopLeft(title).dx, closeTo(360, 0.5));
    expect(tester.getSize(title).width, closeTo(680, 0.5));
  });

  testWidgets('手机端顶部只留收藏与更多，翻页排版收进菜单', (tester) async {
    await _pumpReader(
      tester,
      _longArticle(),
      size: const Size(390, 844),
      platform: TargetPlatform.android,
    );

    expect(find.byIcon(Icons.star_border), findsOneWidget);
    expect(find.byIcon(Icons.more_horiz), findsOneWidget);
    expect(find.byIcon(Icons.keyboard_arrow_up), findsNothing);
    expect(find.byIcon(Icons.keyboard_arrow_down), findsNothing);
    expect(find.byIcon(Icons.text_format), findsNothing);

    await tester.tap(find.byIcon(Icons.more_horiz));
    await tester.pumpAndSettle();
    // 菜单里仍能找到排版与翻页入口（只有一篇文章时翻页项隐藏）。
    expect(find.text('字号与显示'), findsOneWidget);
  });

  testWidgets('点击封面图进入全屏看图，序列含正文图', (tester) async {
    await _pumpReader(tester, _imageArticle(), settle: false);

    // 封面 + 正文各一张，说明正文图已被拆成独立块。
    expect(find.byType(DetailImage), findsNWidgets(2));

    await tester.tap(find.byType(DetailImage).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(ImageGalleryScreen), findsOneWidget);
    expect(find.text('1 / 2'), findsOneWidget);
  });

  testWidgets('点击正文图进入全屏并定位到该张', (tester) async {
    await _pumpReader(tester, _imageArticle(), settle: false);

    // 正文图排在封面之后，直接点它应该落在第 2 张。
    await tester.tap(find.byType(DetailImage).last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(ImageGalleryScreen), findsOneWidget);
    expect(find.text('2 / 2'), findsOneWidget);
  });
}
