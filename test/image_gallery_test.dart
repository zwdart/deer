import 'dart:convert';
import 'dart:io';

import 'package:deer/services/image_store.dart';
import 'package:deer/ui/screens/image_gallery_screen.dart';
import 'package:deer/ui/theme.dart';
import 'package:deer/ui/widgets/rss_html_body.dart';
import 'package:flutter/gestures.dart';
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
  bool? canShareFile,
  Future<void> Function(String path)? onSendToNearby,
  Future<Directory> Function()? tempDirProvider,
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
        canShareFile: canShareFile,
        onSendToNearby: onSendToNearby,
        tempDirProvider: tempDirProvider,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

AnimatedOpacity _topBar(WidgetTester tester) => tester
    .widget<AnimatedOpacity>(find.byKey(const ValueKey('gallery-top-bar')));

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

  testWidgets('桌面端可以用鼠标拖动切换上一张 / 下一张', (tester) async {
    await _pumpGallery(tester);

    final center = tester.getCenter(find.byType(PageView));
    final drag = await tester.startGesture(
      center,
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveBy(const Offset(-260, 0));
    await tester.pump();
    await drag.moveBy(const Offset(-260, 0));
    await tester.pump();
    await drag.up();
    await tester.pumpAndSettle();
    expect(find.text('2 / 3'), findsOneWidget);

    final back = await tester.startGesture(
      center,
      kind: PointerDeviceKind.mouse,
    );
    await back.moveBy(const Offset(260, 0));
    await tester.pump();
    await back.moveBy(const Offset(260, 0));
    await tester.pump();
    await back.up();
    await tester.pumpAndSettle();
    expect(find.text('1 / 3'), findsOneWidget);
  });

  testWidgets('桌面端左右箭头可以切换上一张 / 下一张', (tester) async {
    await _pumpGallery(tester);

    await tester.tap(find.byIcon(Icons.chevron_right));
    await tester.pumpAndSettle();
    expect(find.text('2 / 3'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.chevron_left));
    await tester.pumpAndSettle();
    expect(find.text('1 / 3'), findsOneWidget);
  });

  testWidgets('只有一张图时不显示张数', (tester) async {
    await _pumpGallery(tester, count: 1);

    expect(find.byKey(const ValueKey('gallery-top-bar')), findsOneWidget);
    // 单张图时桌面端的左右箭头也不显示。
    expect(find.byKey(const ValueKey('gallery-arrows')), findsNothing);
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

    final center = tester.getCenter(find.byType(PageView));
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(center);
    await tester.pumpAndSettle();

    // 放大后横向拖动是平移图片，不应该翻页。
    final drag = await tester.startGesture(
      center,
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveBy(const Offset(-300, 0));
    await tester.pump();
    await drag.up();
    await tester.pumpAndSettle();
    expect(find.text('1 / 3'), findsOneWidget);
  });

  testWidgets('未放大时双指捏合缩放不误翻页', (tester) async {
    await _pumpGallery(tester);

    final center = tester.getCenter(find.byType(PageView));
    final first = await tester.startGesture(center + const Offset(-30, 0));
    final second = await tester.startGesture(center + const Offset(30, 0));
    await tester.pump();
    // 两指同时大幅横向移动，模拟捏合/误触，不应触发翻页。
    await first.moveBy(const Offset(-150, 0));
    await second.moveBy(const Offset(150, 0));
    await tester.pump();
    await first.up();
    await second.up();
    await tester.pumpAndSettle();

    expect(find.text('1 / 3'), findsOneWidget);
  });

  testWidgets('长按弹出操作菜单：保存、发送给朋友、复制链接；支持分享时含分享图片', (tester) async {
    await _pumpGallery(tester, canShareFile: true);

    await tester.longPress(find.byType(PageView));
    await tester.pumpAndSettle();

    expect(find.text('保存图片到本地'), findsOneWidget);
    expect(find.text('分享图片'), findsOneWidget);
    expect(find.text('发送给朋友'), findsOneWidget);
    expect(find.text('复制链接'), findsOneWidget);
  });

  testWidgets('平台不支持文件分享时隐藏「分享图片」，其余菜单项保留', (tester) async {
    await _pumpGallery(tester, canShareFile: false);

    await tester.longPress(find.byType(PageView));
    await tester.pumpAndSettle();

    expect(find.text('保存图片到本地'), findsOneWidget);
    expect(find.text('分享图片'), findsNothing);
    expect(find.text('发送给朋友'), findsOneWidget);
    expect(find.text('复制链接'), findsOneWidget);
  });

  testWidgets('「发送给朋友」把落盘的图片路径交给近聊草稿流程', (tester) async {
    String? stagedPath;
    await _pumpGallery(
      tester,
      canShareFile: false,
      tempDirProvider: () async => Directory.systemTemp,
      onSendToNearby: (path) async {
        stagedPath = path;
      },
    );

    await tester.longPress(find.byType(PageView));
    await tester.pumpAndSettle();
    await tester.tap(find.text('发送给朋友'));
    // 落盘是真实文件 IO：pump 推进 widget 的 async 链，runAsync 让真实 IO 完成。
    for (var i = 0; i < 30 && stagedPath == null; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    await tester.pumpAndSettle();

    expect(stagedPath, isNotNull);
    expect(stagedPath, endsWith('.png'));
    expect(File(stagedPath!).existsSync(), isTrue);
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

  test('默认保存文件名：可读时间戳 + 原图扩展名', () {
    final now = DateTime(2026, 12, 11, 14, 32, 5);
    expect(
      imageFileName('https://img.test/a.png', now: now),
      'deer_img_20261211_143205.png',
    );
    expect(
      imageFileName('https://img.test/no-ext', now: now),
      'deer_img_20261211_143205.png',
    );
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
