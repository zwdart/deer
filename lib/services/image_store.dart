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

  /// 用户在「另存为」里点了取消：既不算成功也不算失败，调用方不要弹提示。
  final bool cancelled;

  const ImageSaveResult.gallery()
    : target = ImageSaveTarget.gallery,
      path = '',
      cancelled = false;

  const ImageSaveResult.file(this.path)
    : target = ImageSaveTarget.file,
      cancelled = false;

  const ImageSaveResult.cancelled()
    : target = ImageSaveTarget.file,
      path = '',
      cancelled = true;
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

/// 桌面端「保存图片」的固定落点：应用数据目录下的 images/。
///
/// 这里是各平台用户数据目录（Linux `~/.local/share/<app>`、macOS
/// `~/Library/Application Support/<bundle id>`、Windows `%APPDATA%\<app>`），
/// 不需要任何额外权限，也不会像 Downloads / Desktop 那样触发 macOS 的 TCC 授权。
Future<Directory?> imageSaveDirectory() async {
  try {
    final base = await getApplicationSupportDirectory();
    final dir = Directory(p.join(base.path, 'images'));
    await dir.create(recursive: true);
    return dir;
  } catch (_) {
    return null;
  }
}

/// 可读、可排序的文件名：deer_img_20261211_143205.png
String imageFileName(String sourceUrl, {DateTime? now}) {
  final t = now ?? DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  final stamp = '${t.year}${two(t.month)}${two(t.day)}_'
      '${two(t.hour)}${two(t.minute)}${two(t.second)}';
  return 'deer_img_$stamp${guessImageExt(sourceUrl)}';
}

/// 默认保存：手机进系统相册，桌面写入 [imageSaveDirectory]，不弹任何对话框。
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

  final dir = await imageSaveDirectory();
  if (dir == null) return null;
  final saved = p.join(dir.path, imageFileName(sourceUrl));
  try {
    await File(saved).writeAsBytes(bytes);
  } catch (_) {
    return null;
  }
  return ImageSaveResult.file(saved);
}

/// 「另存为…」：桌面弹文件选择器让用户挑位置；取消返回
/// [ImageSaveResult.cancelled]；选择器本身不可用时回退到默认目录。
/// 移动端没有另存为的概念，等同于 [saveImageBytes]。
Future<ImageSaveResult?> saveImageBytesAs(
  Uint8List bytes, {
  required String sourceUrl,
}) async {
  if (Platform.isAndroid || Platform.isIOS) {
    return saveImageBytes(bytes, sourceUrl: sourceUrl);
  }

  final ext = guessImageExt(sourceUrl);
  final fileName = imageFileName(sourceUrl);
  Uri? target;
  try {
    target = await FilePicker.saveFile(
      fileName: fileName,
      bytes: bytes,
      mimeType: lookupMimeType('a$ext') ?? 'image/$ext'.replaceAll('.', ''),
      dialogTitle: fileName,
    );
  } catch (_) {
    // 选择器不可用（缺少 portal 等）时退回固定目录，保证还是能存下来。
    return saveImageBytes(bytes, sourceUrl: sourceUrl);
  }
  if (target == null) return const ImageSaveResult.cancelled();
  return ImageSaveResult.file(
    target.scheme == 'file' ? target.toFilePath() : target.path,
  );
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
