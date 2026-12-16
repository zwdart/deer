import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

/// 常见「地址里不带 .svg 后缀」的徽章站点，返回的就是 image/svg+xml。
const Set<String> _svgOnlyHosts = {
  'img.shields.io',
  'badgen.net',
  'flat.badgen.net',
  'badge.fury.io',
};

/// 这个地址是不是 SVG。Flutter 内置解码器只认位图，SVG 必须走 flutter_svg，
/// 否则会直接落到破图占位。
bool isSvgUrl(String url) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null) return false;
  if (uri.path.toLowerCase().endsWith('.svg')) return true;
  return _svgOnlyHosts.contains(uri.host.toLowerCase());
}

/// 按内容判断 SVG：离线仓和全屏看图拿到的是一段字节，扩展名和域名都不在了。
bool isSvgBytes(Uint8List bytes) {
  if (bytes.isEmpty) return false;
  var head = String.fromCharCodes(
    bytes.length > 1024 ? bytes.sublist(0, 1024) : bytes,
  ).toLowerCase();
  if (head.startsWith('\ufeff')) head = head.substring(1);
  head = head.trimLeft();
  if (head.startsWith('<svg')) return true;
  return head.startsWith('<?xml') && head.contains('<svg');
}

Future<(int, int)?> imageDimensions(Uint8List bytes) async {
  try {
    final codec = await ui.instantiateImageCodec(bytes);
    try {
      final frame = await codec.getNextFrame();
      final w = frame.image.width;
      final h = frame.image.height;
      frame.image.dispose();
      return (w, h);
    } finally {
      codec.dispose();
    }
  } catch (_) {
    return null;
  }
}

Future<Uint8List?> makeAvatarPng(Uint8List bytes, {int maxSize = 192}) async {
  try {
    final codec = await ui.instantiateImageCodec(bytes);
    try {
      final frame = await codec.getNextFrame();
      final src = frame.image;
      final scale = math.min(
        1.0,
        maxSize / math.max(src.width, src.height).toDouble(),
      );
      final w = math.max(1, (src.width * scale).round());
      final h = math.max(1, (src.height * scale).round());
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      final paint = ui.Paint()..filterQuality = ui.FilterQuality.high;
      canvas.drawImageRect(
        src,
        ui.Rect.fromLTWH(0, 0, src.width.toDouble(), src.height.toDouble()),
        ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
        paint,
      );
      final picture = recorder.endRecording();
      final out = await picture.toImage(w, h);
      final data = await out.toByteData(format: ui.ImageByteFormat.png);
      picture.dispose();
      out.dispose();
      src.dispose();
      return data?.buffer.asUint8List();
    } finally {
      codec.dispose();
    }
  } catch (_) {
    return null;
  }
}
