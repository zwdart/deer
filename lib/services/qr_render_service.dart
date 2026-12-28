import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../core/qr_style.dart';

QrEyeStyle qrEyeStyleFor(QrStyle style) => QrEyeStyle(
  eyeShape: style.roundEyes ? QrEyeShape.circle : QrEyeShape.square,
  color: Color(style.foreground),
);

QrDataModuleStyle qrDataModuleStyleFor(QrStyle style) => QrDataModuleStyle(
  dataModuleShape: style.roundDots
      ? QrDataModuleShape.circle
      : QrDataModuleShape.square,
  color: Color(style.foreground),
);

/// 中心图标在码面上的几何尺寸：logo 是图标本身，padding 是白边。
class QrIconGeometry {
  final double logo;
  final double padding;

  const QrIconGeometry({required this.logo, required this.padding});

  double get block => logo + padding * 2;
  double get radius => logo * 0.24;
}

/// [codeSide] 是二维码图形（不含静区）的边长。
QrIconGeometry qrIconGeometry(double codeSide, double scale) {
  return QrIconGeometry(logo: codeSide * scale, padding: codeSide * 0.018);
}

/// 构造并校验二维码容量：QrCode.fromData 本身不查长度，构造 QrImage 才真正
/// 校验，超长时返回 null，避免渲染阶段抛异常。
QrCode? tryBuildQrCode(String data, {required bool highEcc}) {
  if (data.isEmpty) return null;
  try {
    final code = QrCode.fromData(
      data: data,
      errorCorrectLevel: highEcc
          ? QrErrorCorrectLevel.H
          : QrErrorCorrectLevel.M,
    );
    QrImage(code);
    return code;
  } catch (_) {
    return null;
  }
}

const double _cardWidth = 720;
const double _cardHeight = 920;

/// 把文本渲染成卡片式二维码 PNG（浅色画布 + 白色圆角卡片 + 品牌页脚）。
///
/// 二维码静区、中心图标比例与页面预览保持同一套参数；
/// 带中心图标时使用最高容错级别。
Future<Uint8List> renderQrCardPng({
  required String data,
  required QrStyle style,
  ui.Image? centerIcon,
  ui.Image? brandIcon,
  String caption = '',
}) async {
  final painter = QrPainter(
    data: data,
    version: QrVersions.auto,
    errorCorrectionLevel: centerIcon == null
        ? QrErrorCorrectLevel.M
        : QrErrorCorrectLevel.H,
    gapless: true,
    eyeStyle: qrEyeStyleFor(style),
    dataModuleStyle: qrDataModuleStyleFor(style),
  );

  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);

  // 画布底色比卡片略深一档，让圆角卡片的层次显出来。
  canvas.drawRect(
    const ui.Rect.fromLTWH(0, 0, _cardWidth, _cardHeight),
    ui.Paint()..color = const Color(0xFFF1F3F8),
  );

  final card = ui.RRect.fromRectAndRadius(
    const ui.Rect.fromLTWH(24, 24, _cardWidth - 48, _cardHeight - 48),
    const ui.Radius.circular(34),
  );
  canvas.drawRRect(
    card.shift(const ui.Offset(0, 8)),
    ui.Paint()
      ..color = const Color(0x1F222B3A)
      ..maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, 18),
  );
  canvas.drawRRect(card, ui.Paint()..color = Colors.white);
  canvas.drawRRect(
    card,
    ui.Paint()
      ..style = ui.PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = const Color(0xFFE7E9F0),
  );

  // 二维码静区：用样式背景色铺一块圆角底，四周留出约 4% 的安静边。
  const qrBlock = ui.Rect.fromLTWH(60, 76, 600, 600);
  canvas.drawRRect(
    ui.RRect.fromRectAndRadius(qrBlock, const ui.Radius.circular(24)),
    ui.Paint()..color = Color(style.background),
  );
  const codeSide = 512.0;
  canvas.save();
  canvas.translate(
    qrBlock.left + (qrBlock.width - codeSide) / 2,
    qrBlock.top + (qrBlock.height - codeSide) / 2,
  );
  canvas.drawPicture(painter.toPicture(codeSide));
  canvas.restore();

  if (centerIcon != null) {
    final geo = qrIconGeometry(codeSide, style.iconScale);
    final center = qrBlock.center;
    final block = ui.Rect.fromCenter(
      center: center,
      width: geo.block,
      height: geo.block,
    );
    canvas.drawRRect(
      ui.RRect.fromRectAndRadius(block, ui.Radius.circular(geo.radius)),
      ui.Paint()..color = Color(style.background),
    );
    final dst = block.deflate(geo.padding);
    final scale = math.min(
      dst.width / centerIcon.width,
      dst.height / centerIcon.height,
    );
    canvas.drawImageRect(
      centerIcon,
      ui.Rect.fromLTWH(
        0,
        0,
        centerIcon.width.toDouble(),
        centerIcon.height.toDouble(),
      ),
      ui.Rect.fromCenter(
        center: dst.center,
        width: centerIcon.width * scale,
        height: centerIcon.height * scale,
      ),
      ui.Paint()..filterQuality = ui.FilterQuality.high,
    );
  }

  // 页脚：细分割线 + 品牌图标与字标，弱化的扫码说明。
  const dividerY = 722.0;
  canvas.drawLine(
    const ui.Offset(104, dividerY),
    const ui.Offset(_cardWidth - 104, dividerY),
    ui.Paint()
      ..color = const Color(0xFFECEEF4)
      ..strokeWidth = 1,
  );

  final wordmark = _paragraph(
    'deer',
    size: 26,
    color: const Color(0xFF23262B),
    weight: ui.FontWeight.w700,
    letterSpacing: 0.2,
    // 字标与图标并排、由调用方计算水平位置，必须左对齐；
    // 若沿用居中对齐，字形会被推到 200px 排版框中间，形成一大段空隙。
    align: ui.TextAlign.left,
  );
  wordmark.layout(const ui.ParagraphConstraints(width: 200));

  final note = caption.isEmpty
      ? null
      : _paragraph(
          caption,
          size: 13.5,
          color: const Color(0xFF9AA0AA),
          weight: ui.FontWeight.w500,
          letterSpacing: 0.2,
        );
  note?.layout(const ui.ParagraphConstraints(width: 480));

  // 品牌行与说明作为一个整体，在分割线和卡片底部之间垂直居中；
  // 图标与字标按各自高度居中对齐，间距收紧，避免底部显得零散。
  const iconSide = 34.0;
  final gap = brandIcon == null ? 0.0 : 7.0;
  final rowHeight = math.max(iconSide, wordmark.height);
  final rowWidth = (brandIcon == null ? 0.0 : iconSide + gap) +
      wordmark.maxIntrinsicWidth;
  const cardBottom = 896.0;
  final noteGap = note == null ? 0.0 : 12.0;
  final blockHeight = rowHeight + noteGap + (note?.height ?? 0);
  final rowTop = (dividerY + cardBottom) / 2 - blockHeight / 2;
  final left = (_cardWidth - rowWidth) / 2;

  if (brandIcon != null) {
    final dst = ui.Rect.fromLTWH(
      left,
      rowTop + (rowHeight - iconSide) / 2,
      iconSide,
      iconSide,
    );
    canvas.save();
    canvas.clipRRect(
      ui.RRect.fromRectAndRadius(dst, const ui.Radius.circular(8)),
    );
    final cover = math.max(
      iconSide / brandIcon.width,
      iconSide / brandIcon.height,
    );
    final srcSide = iconSide / cover;
    canvas.drawImageRect(
      brandIcon,
      ui.Rect.fromCenter(
        center: ui.Offset(brandIcon.width / 2, brandIcon.height / 2),
        width: srcSide,
        height: srcSide,
      ),
      dst,
      ui.Paint()..filterQuality = ui.FilterQuality.high,
    );
    canvas.restore();
  }
  canvas.drawParagraph(
    wordmark,
    ui.Offset(
      left + (brandIcon == null ? 0.0 : iconSide + gap),
      rowTop + (rowHeight - wordmark.height) / 2,
    ),
  );

  if (note != null) {
    canvas.drawParagraph(
      note,
      ui.Offset((_cardWidth - 480) / 2, rowTop + rowHeight + noteGap),
    );
  }

  final image = await recorder.endRecording().toImage(
    _cardWidth.toInt(),
    _cardHeight.toInt(),
  );
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return bytes!.buffer.asUint8List();
}

ui.Paragraph _paragraph(
  String text, {
  required double size,
  required Color color,
  required ui.FontWeight weight,
  double letterSpacing = 0,
  ui.TextAlign align = ui.TextAlign.center,
}) {
  final builder =
      ui.ParagraphBuilder(
          ui.ParagraphStyle(
            textAlign: align,
            textDirection: ui.TextDirection.ltr,
            fontSize: size,
            fontWeight: weight,
          ),
        )
        ..pushStyle(
          ui.TextStyle(
            color: color,
            fontSize: size,
            fontWeight: weight,
            letterSpacing: letterSpacing,
          ),
        )
        ..addText(text);
  return builder.build();
}
