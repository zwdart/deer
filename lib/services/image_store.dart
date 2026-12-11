import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:gal/gal.dart';
import 'package:http/http.dart' as http;
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/image_cache.dart';
import '../rss/rss_offline.dart';

/// 图片保存去向：手机写系统相册，桌面写成用户选定的文件。
enum ImageSaveTarget { gallery, file }

class ImageSaveResult {
  final ImageSaveTarget target;

  /// 写入相册时为空字符串；桌面端是最终落盘的绝对路径。
  final String path;

  const ImageSaveResult.gallery()
    : target = ImageSaveTarget.gallery,
      path = '';

  const ImageSaveResult.file(this.path) : target = ImageSaveTarget.file;
}

/// 读取一张网络图片的字节：离线仓库 → 图片缓存 → 网络，逐级回退。
///
/// 全屏查看和保存共用这一份字节，长按保存时不会再下载一次。
Future<Uint8List?> loadImageBytes(String url) async {
  if (url.isEmpty) return null;
  // 离线仓库里已有原图时直接读，不走网络也不读缓存。
  final offline = RssOfflineImages.instance.fileFor(url);
  if (offline != null) {
    try {
      if (await offline.exists()) return await offline.readAsBytes();
    } catch (_) {}
  }
  try {
    final cached = await ImageCacheService.instance.manager.getSingleFile(url);
    if (await cached.exists()) return await cached.readAsBytes();
  } catch (_) {}
  try {
    final response = await http.get(Uri.parse(url));
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return response.bodyBytes;
    }
  } catch (_) {}
  return null;
}

/// 把图片存到设备上：手机直接进系统相册，桌面弹「另存为」。
///
/// 桌面端取消另存为时回退到下载目录，保证点过一次之后确实拿到一份文件；
/// 两条路都失败才返回 null。
Future<ImageSaveResult?> saveImageBytes(
  Uint8List bytes, {
  required String sourceUrl,
}) async {
  final base = 'deer_img_${DateTime.now().millisecondsSinceEpoch}';
  if (Platform.isAndroid || Platform.isIOS) {
    try {
      // gal 会按图片字节自行补扩展名，名字里不要带后缀。
      await Gal.putImageBytes(bytes, name: base);
      return const ImageSaveResult.gallery();
    } catch (_) {
      return null;
    }
  }

  final ext = guessImageExt(sourceUrl);
  final fileName = '$base$ext';
  Uri? target;
  try {
    target = await FilePicker.saveFile(
      fileName: fileName,
      bytes: bytes,
      mimeType: lookupMimeType('a$ext') ?? 'image/$ext'.replaceAll('.', ''),
      dialogTitle: fileName,
    );
  } catch (_) {
    target = null;
  }
  if (target != null) {
    return ImageSaveResult.file(
      target.scheme == 'file' ? target.toFilePath() : target.path,
    );
  }
  final dir = await _targetDir();
  if (dir == null) return null;
  final saved = p.join(dir, fileName);
  try {
    await File(saved).writeAsBytes(bytes);
  } catch (_) {
    return null;
  }
  return ImageSaveResult.file(saved);
}

/// 按 URL 后缀猜扩展名；猜不出时按 PNG 处理。
String guessImageExt(String url) {
  final segments = (Uri.tryParse(url)?.pathSegments ?? const <String>[])
      .where((s) => s.isNotEmpty)
      .toList();
  final seg = segments.isEmpty ? null : segments.last;
  if (seg != null) {
    final dot = seg.lastIndexOf('.');
    if (dot > 0 && dot < seg.length - 1) {
      final ext = seg.substring(dot).toLowerCase();
      // .php/.ashx 之类的动态后缀不是图片格式，长度也通常超过 6。
      if (ext.length <= 6) return ext;
    }
  }
  return '.png';
}

Future<String?> _targetDir() async {
  try {
    final dir = await getDownloadsDirectory();
    if (dir != null) return dir.path;
  } catch (_) {}
  try {
    final dir = await getApplicationDocumentsDirectory();
    return dir.path;
  } catch (_) {
    return null;
  }
}
