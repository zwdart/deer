import 'dart:ui' as ui;

import 'package:deer/core/qr_style.dart';
import 'package:deer/services/qr_decode_service.dart';
import 'package:deer/services/qr_render_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const text = 'https://deer.example/share?id=42&from=qr';

  Future<ui.Image> deerIcon() async {
    final data = await rootBundle.load('assets/icon.png');
    final codec = await ui.instantiateImageCodec(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      targetWidth: 256,
    );
    return (await codec.getNextFrame()).image;
  }

  testWidgets('默认卡片样式可以原样识别', (tester) async {
    final bytes = await tester.runAsync(
      () => renderQrCardPng(data: text, style: const QrStyle()),
    );

    expect(QrDecodeService.decodeSync(bytes!), text);
  });

  testWidgets('中文内容能原样识别', (tester) async {
    const chinese = '近聊快传 · deer 二维码';
    final bytes = await tester.runAsync(
      () => renderQrCardPng(data: chinese, style: const QrStyle()),
    );

    expect(QrDecodeService.decodeSync(bytes!), chinese);
  });

  testWidgets('圆点品牌色带中心图标仍可识别', (tester) async {
    final icon = await tester.runAsync(deerIcon);
    final bytes = await tester.runAsync(
      () => renderQrCardPng(
        data: text,
        style: const QrStyle(
          foreground: 0xFF2E3A59,
          background: 0xFFFAF7F1,
          dotShape: 'circle',
          eyeShape: 'circle',
          iconScale: 0.17,
        ),
        centerIcon: icon,
        brandIcon: icon,
        caption: '扫码查看',
      ),
    );

    expect(QrDecodeService.decodeSync(bytes!), text);
  });
}
