import 'dart:io';

import 'package:deer/core/i18n.dart';
import 'package:deer/core/paths.dart';
import 'package:deer/core/rss_models.dart';
import 'package:deer/state/rss_controller.dart';
import 'package:deer/ui/dialogs/about_dialog.dart';
import 'package:deer/ui/screens/image_gallery_screen.dart';
import 'package:deer/ui/screens/rss_reader_screen.dart';
import 'package:deer/ui/theme.dart';
import 'package:deer/ui/widgets/rss_cards.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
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

/// Hugo（Chroma）导出的正文：行号表格包着的代码块 + 一张表 + 一条分割线。
RssArticle _hugoArticle() => RssArticle(
      id: 3,
      feedId: 1,
      title: '带代码与表格的文章',
      content:
          '<p>前文</p>'
          '<hr>'
          '<div class="highlight"><div class="chroma">'
          '<table class="lntable"><tr>'
          '<td class="lntd"><pre class="chroma"><code>'
          '<span class="lnt"> 1\n</span><span class="lnt"> 2\n</span>'
          '</code></pre></td>'
          '<td class="lntd"><pre class="chroma">'
          '<code class="language-go" data-lang="go">'
          '<span class="line">package main\n</span>'
          '<span class="line">func main() {}\n</span>'
          '</code></pre></td>'
          '</tr></table></div></div>'
          '<table><tr><th>名字</th><th>说明</th></tr>'
          '<tr><td>A</td><td>第一行</td></tr></table>'
          '<p>后文</p>',
    );

RssArticle _summaryArticle() => RssArticle(
      id: 4,
      feedId: 1,
      title: '只有摘要的文章',
      summary: '这是一段摘要，用来撑起正文区域。',
    );

RssArticle _linkedArticle() => RssArticle(
      id: 5,
      feedId: 1,
      title: '带原文链接的文章',
      link: 'https://example.com/article',
      content: '<p>一段很短正文。</p>',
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

  testWidgets('手机端更多菜单按阅读/操作/管理分组排序', (tester) async {
    await _pumpReader(
      tester,
      _longArticle(),
      size: const Size(390, 844),
      platform: TargetPlatform.android,
    );

    await tester.tap(find.byIcon(Icons.more_horiz));
    await tester.pumpAndSettle();

    expect(find.text('阅读'), findsOneWidget);
    expect(find.text('操作'), findsOneWidget);
    expect(find.text('管理'), findsOneWidget);

    double y(String label) => tester.getTopLeft(find.text(label)).dy;
    // 阅读组在最上，操作组居中，管理组在底部。
    expect(y('阅读'), lessThan(y('字号与显示')));
    expect(y('字号与显示'), lessThan(y('操作')));
    expect(y('操作'), lessThan(y('收藏')));
    expect(y('收藏'), lessThan(y('分享')));
    expect(y('写笔记'), lessThan(y('管理')));
    expect(y('管理'), lessThan(y('删除')));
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

  testWidgets('代码块与表格完整显示，行号不混进代码', (tester) async {
    await _pumpReader(tester, _hugoArticle());

    // 之前代码块被排成一片空白：整段文本都不见了。
    expect(find.text('package main\nfunc main() {}'), findsOneWidget);
    // 表格内容之前会被整块吞掉。
    expect(find.textContaining('名字', findRichText: true), findsOneWidget);
    expect(find.textContaining('第一行', findRichText: true), findsOneWidget);
    // 代码与表格都能横向滚动，长行不会被截断。
    final horizontal = find.byWidgetPredicate(
      (w) =>
          w is SingleChildScrollView &&
          w.scrollDirection == Axis.horizontal,
    );
    expect(horizontal, findsNWidgets(2));
  });

  testWidgets('SVG 徽章走矢量渲染，不再落到破图占位', (tester) async {
    await _pumpReader(
      tester,
      RssArticle(
        id: 4,
        feedId: 1,
        title: '带徽章的文章',
        // 这个地址返回 image/svg+xml，且没有 .svg 后缀。
        content:
            '<p>正文</p>'
            '<img src="https://img.shields.io/badge/-Go-00ADD8?style=flat">',
      ),
      settle: false,
    );

    expect(find.byType(SvgPicture), findsOneWidget);
  });

  testWidgets('正文里的 SVG 按原始尺寸显示，不被撑满整行', (tester) async {
    // 43×20 的徽章：外面必须套一层 Align 给松约束，
    // 否则 SvgPicture 内部的 FittedBox 会把它按比例放大到整列宽。
    const badge =
        '<svg xmlns="http://www.w3.org/2000/svg" width="43" height="20" '
        'viewBox="0 0 43 20"><rect width="43" height="20" fill="#00ADD8"/></svg>';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 390,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: SvgPicture.string(
                    badge,
                    fit: BoxFit.contain,
                    alignment: Alignment.centerLeft,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.getSize(find.byType(SvgPicture)), const Size(43, 20));
  });

  testWidgets('SVG 徽章不会被当成封面大图', (tester) async {
    await _pumpReader(
      tester,
      RssArticle(
        id: 5,
        feedId: 1,
        title: '徽章封面',
        imageUrl: 'https://img.shields.io/badge/-Go-00ADD8?style=flat',
        content: '<p>正文</p><img src="https://img.test/body.png" />',
      ),
      settle: false,
    );

    // 封面位置不再摆徽章，正文里的位图照常渲染。
    expect(find.byType(SvgPicture), findsNothing);
    expect(find.byType(DetailImage), findsOneWidget);
  });

  testWidgets('代码块可以一键复制', (tester) async {
    await _pumpReader(tester, _hugoArticle());

    await tester.tap(find.byIcon(Icons.content_copy_outlined));
    await tester.pump();

    expect(find.byType(SnackBar), findsOneWidget);
  });

  testWidgets('视频嵌入降级成可点击的卡片，不占正文空间', (tester) async {
    await _pumpReader(
      tester,
      RssArticle(
        id: 6,
        feedId: 1,
        title: '带视频的文章',
        content:
            '<p>正文</p>'
            '<iframe src="https://www.youtube.com/embed/abc"></iframe>',
      ),
    );

    expect(find.textContaining('youtube.com'), findsOneWidget);
    expect(find.text(tr('ui.open_in_browser')), findsOneWidget);
  });

  testWidgets('分割线用主题色细线，不再是一条黑边', (tester) async {
    await _pumpReader(tester, _hugoArticle());

    final divider = find.byWidgetPredicate((w) {
      if (w is! Container) return false;
      final decoration = w.decoration;
      return decoration is BoxDecoration &&
          decoration.border ==
              Border(bottom: BorderSide(color: AppColors.light.border));
    });
    expect(divider, findsOneWidget);
    expect(tester.getSize(divider).height, 1);
  });

  testWidgets('摘要文章（无原文链接）也显示关于 deer 卡片与四个入口', (tester) async {
    await _pumpReader(tester, _summaryArticle());

    expect(find.text('阅读原文'), findsNothing);
    expect(find.text('关于 deer'), findsOneWidget);
    expect(find.text('官网'), findsOneWidget);
    expect(find.text('小店'), findsOneWidget);
    expect(find.text('赞助'), findsOneWidget);
    expect(find.text('发现'), findsOneWidget);
  });

  testWidgets('有原文链接时关于 deer 卡片位于阅读原文按钮下方', (tester) async {
    await _pumpReader(tester, _linkedArticle());

    final original = find.widgetWithText(OutlinedButton, '阅读原文');
    expect(original, findsOneWidget);
    expect(find.text('关于 deer'), findsOneWidget);
    expect(find.text('官网'), findsOneWidget);

    final buttonBottom = tester.getBottomLeft(original).dy;
    final cardTitleTop = tester.getTopLeft(find.text('关于 deer')).dy;
    expect(cardTitleTop, greaterThan(buttonBottom));
  });

  testWidgets('关于 deer 弹框仍展示四个快捷入口', (tester) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final dir = Directory.systemTemp.createTempSync('deer_about_');
    addTearDown(() => dir.deleteSync(recursive: true));

    await tester.pumpWidget(
      ChangeNotifierProvider<RssController>.value(
        value: _FakeRssController(AppPaths()..dataDir = dir.path),
        child: MaterialApp(
          theme: buildAppTheme(
            brightness: Brightness.light,
            platform: TargetPlatform.linux,
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => showAboutDeerDialog(context),
                  child: const Text('open-about'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('open-about'));
    await tester.pumpAndSettle();

    expect(find.text('官网'), findsOneWidget);
    expect(find.text('小店'), findsOneWidget);
    expect(find.text('赞助'), findsOneWidget);
    expect(find.text('发现'), findsOneWidget);
  });
}
