import 'dart:convert';

import 'package:deer/ui/screens/image_gallery_screen.dart';
import 'package:deer/ui/theme.dart';
import 'package:deer/ui/widgets/rss_html_body.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// 1x1 透明 PNG：测试里代替网络图片，避免真的发请求。
final Uint8List _pixel = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQ'
  'DwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

Future<void> _pumpGallery(
  WidgetTester tester, {
  int count = 3,
  int initialIndex = 0,
}) async {
  final urls = [for (var i = 0; i < count; i++) 'https://img.test/$i.png'];
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(
        brightness: Brightness.light,
        platform: TargetPlatform.linux,
      ),
      home: ImageGalleryScreen(
        urls: urls,
        initialIndex: initialIndex,
        title: '测试文章',
        loader: (_) async => _pixel,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

AnimatedOpacity _topBar(WidgetTester tester) =>
    tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity));

void main() {
  testWidgets('全屏看图显示当前张数与总张数，左右滑动切换', (tester) async {
    await _pumpGallery(tester);

    expect(find.text('1 / 3'), findsOneWidget);

    // 未放大时水平拖动交给 PageView 翻页。
    await tester.fling(find.byType(PageView), const Offset(-420, 0), 1200);
    await tester.pumpAndSettle();
    expect(find.text('2 / 3'), findsOneWidget);

    await tester.fling(find.byType(PageView), const Offset(420, 0), 1200);
    await tester.pumpAndSettle();
    expect(find.text('1 / 3'), findsOneWidget);
  });

  testWidgets('只有一张图时不显示张数', (tester) async {
    await _pumpGallery(tester, count: 1);

    expect(find.byType(AnimatedOpacity), findsOneWidget);
    expect(find.textContaining(' / '), findsNothing);
  });

  testWidgets('点一下切换顶部操作条，保持只有图的观感', (tester) async {
    await _pumpGallery(tester);

    expect(_topBar(tester).opacity, 1);
    // 单击要等双击判定超时才生效，这里把时间推过去再检查。
    await tester.tap(find.byType(PageView));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(_topBar(tester).opacity, 0);
    await tester.tap(find.byType(PageView));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(_topBar(tester).opacity, 1);
  });

  testWidgets('双击放大后锁住翻页，避免拖动图片时误翻页', (tester) async {
    await _pumpGallery(tester);

    expect(
      tester.widget<PageView>(find.byType(PageView)).physics,
      isA<PageScrollPhysics>(),
    );

    final center = tester.getCenter(find.byType(PageView));
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(center);
    await tester.pumpAndSettle();

    expect(
      tester.widget<PageView>(find.byType(PageView)).physics,
      isA<NeverScrollableScrollPhysics>(),
    );
  });

  testWidgets('长按弹出操作菜单：保存、分享、复制链接', (tester) async {
    await _pumpGallery(tester);

    await tester.longPress(find.byType(PageView));
    await tester.pumpAndSettle();

    expect(find.text('保存图片到本地'), findsOneWidget);
    expect(find.text('分享图片'), findsOneWidget);
    expect(find.text('复制链接'), findsOneWidget);
  });

  testWidgets('长按菜单里复制链接会写入剪贴板并提示', (tester) async {
    // 拦截平台通道：剪贴板调用在测试的假时钟里不会自己完成，需要同步应答。
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          calls.add(call);
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );

    await _pumpGallery(tester, initialIndex: 1);

    await tester.longPress(find.byType(PageView));
    await tester.pumpAndSettle();
    await tester.tap(find.text('复制链接'));
    await tester.pumpAndSettle();

    final copied = calls.where((c) => c.method == 'Clipboard.setData');
    expect(copied, hasLength(1));
    expect(
      (copied.single.arguments as Map)['text'],
      'https://img.test/1.png',
    );
    expect(find.text('已复制'), findsOneWidget);
  });

  test('看图序列：封面图优先、正文图按顺序接上、按 URL 去重', () {
    final urls = mergeGalleryImages(
      ['https://a.test/cover.png'],
      [
        RssImageBlock('https://a.test/cover.png'),
        RssTextBlock('<p>正文</p>'),
        RssImageBlock('https://a.test/2.png'),
        RssImageBlock('https://a.test/2.png'),
        RssImageBlock('  '),
      ],
    );

    expect(urls, ['https://a.test/cover.png', 'https://a.test/2.png']);
  });
}
