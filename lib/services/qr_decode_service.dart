import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:zxing2/qrcode.dart';

/// 从本地图片文件识别二维码内容（纯 Dart，覆盖桌面与移动端）。
///
/// 与 `mobile_scanner` 的摄像头扫码互补：本服务不依赖相机权限或平台插件，
/// Windows / macOS / Linux / Android / iOS 均可使用。
class QrDecodeService {
  QrDecodeService._();

  /// 单次识别的最长等待时间。模糊或超大图片的解码可能非常慢，
  /// 超时直接放弃并返回 null，避免界面一直转圈。
  static const Duration timeout = Duration(seconds: 10);

  /// 解码前的最大边长：超过则等比缩小，识别更快也更稳定。
  static const int maxSide = 1800;

  /// 超过这个大小的文件直接跳过，防止读取大图占满内存。
  static const int maxFileBytes = 40 * 1024 * 1024;

  /// 解码图片文件里第一个二维码，失败返回 null。
  static Future<String?> decodeFile(String path) async {
    try {
      final file = File(path);
      if (await file.length() > maxFileBytes) return null;
      final bytes = await file.readAsBytes();
      return await decodeBytesAsync(bytes);
    } catch (_) {
      return null;
    }
  }

  /// 在后台 isolate 解码内存图片字节，失败或超时返回 null。
  ///
  /// 解码（尤其是模糊图片）计算量很大，必须放在独立 isolate 里，
  /// 否则会阻塞 UI 线程，表现为选完图片后整个 App 卡死。
  static Future<String?> decodeBytesAsync(Uint8List bytes) async {
    final port = ReceivePort();
    Isolate? isolate;
    try {
      isolate = await Isolate.spawn(
        _decodeEntry,
        _DecodeRequest(bytes, port.sendPort),
        onExit: port.sendPort,
        onError: port.sendPort,
        errorsAreFatal: true,
      );
      final message = await port.first.timeout(timeout);
      return message is String && message.isNotEmpty ? message : null;
    } catch (_) {
      return null;
    } finally {
      isolate?.kill(priority: Isolate.immediate);
      port.close();
    }
  }

  /// 同步解码，只在 isolate 内部调用，避免误在 UI 线程使用。
  static String? decodeSync(Uint8List bytes) {
    try {
      var image = img.decodeImage(bytes);
      if (image == null) return null;

      // 大图先等比缩小：二维码本身不需要那么高的分辨率，缩小后识别更快。
      final longest = math.max(image.width, image.height);
      if (longest > maxSide) {
        final ratio = maxSide / longest;
        image = img.copyResize(
          image,
          width: math.max(1, (image.width * ratio).round()),
          height: math.max(1, (image.height * ratio).round()),
          interpolation: img.Interpolation.average,
        );
      }

      final direct = _decodeImage(image);
      if (direct != null) return direct;

      // 截图、拍屏幕时二维码常只占画面一小块，整图自适应阈值容易被大片背景
      // 干扰。失败后裁出中心区域再试一次即可，不做多尺度或滑窗（成本高、收益低）。
      final cropWidth = (image.width * 0.7).round();
      final cropHeight = (image.height * 0.7).round();
      if (cropWidth < 40 || cropHeight < 40) return null;
      final cropped = img.copyCrop(
        image,
        x: ((image.width - cropWidth) / 2).round(),
        y: ((image.height - cropHeight) / 2).round(),
        width: cropWidth,
        height: cropHeight,
      );
      return _decodeImage(cropped);
    } catch (_) {
      return null;
    }
  }

  /// 对单张位图依次尝试两种二值化算法。
  static String? _decodeImage(img.Image image) {
    // getBytes() 可能返回带偏移的视图，直接 asInt32List() 会因 4 字节对齐
    // 要求而失败；复制一份保证 offset = 0。
    final rgba = Uint8List.fromList(
      image.convert(numChannels: 4).getBytes(order: img.ChannelOrder.rgba),
    );
    final pixels = rgba.buffer.asInt32List();
    final source = RGBLuminanceSource(image.width, image.height, pixels);

    // 模糊图片用局部自适应阈值经常失败，再回退一次全局直方图算法。
    for (final binarizer in <Binarizer Function(LuminanceSource)>[
      HybridBinarizer.new,
      GlobalHistogramBinarizer.new,
    ]) {
      try {
        final bitmap = BinaryBitmap(binarizer(source));
        final text = QRCodeReader().decode(bitmap).text.trim();
        if (text.isNotEmpty) return text;
      } catch (_) {
        // 换一种二值化算法再试。
      }
    }
    return null;
  }
}

class _DecodeRequest {
  final Uint8List bytes;
  final SendPort reply;

  const _DecodeRequest(this.bytes, this.reply);
}

/// isolate 入口：识别完成后把结果回传，失败回传 null。
void _decodeEntry(_DecodeRequest request) {
  request.reply.send(QrDecodeService.decodeSync(request.bytes));
}
