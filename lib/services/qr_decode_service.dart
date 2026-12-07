import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:zxing2/qrcode.dart';

/// 从本地图片文件识别二维码内容（纯 Dart，覆盖桌面与移动端）。
///
/// 与 `mobile_scanner` 的摄像头扫码互补：本服务不依赖相机权限或平台插件，
/// Windows / macOS / Linux / Android / iOS 均可使用。
class QrDecodeService {
  QrDecodeService._();

  /// 解码图片文件里第一个二维码，失败返回 null。
  static Future<String?> decodeFile(String path) async {
    try {
      final bytes = await File(path).readAsBytes();
      return decodeBytes(bytes);
    } catch (_) {
      return null;
    }
  }

  /// 解码内存图片字节里的第一个二维码，失败返回 null。
  static String? decodeBytes(Uint8List bytes) {
    try {
      final image = img.decodeImage(bytes);
      if (image == null) return null;
      // getBytes() 可能返回带偏移的视图，直接 asInt32List() 会因 4 字节对齐
      // 要求而失败；复制一份保证 offset = 0。
      final rgba = Uint8List.fromList(
        image.convert(numChannels: 4).getBytes(order: img.ChannelOrder.rgba),
      );
      final source = RGBLuminanceSource(
        image.width,
        image.height,
        rgba.buffer.asInt32List(),
      );
      final bitmap = BinaryBitmap(HybridBinarizer(source));
      final result = QRCodeReader().decode(bitmap);
      final text = result.text.trim();
      return text.isEmpty ? null : text;
    } catch (_) {
      return null;
    }
  }
}
