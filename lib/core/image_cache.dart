import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 常规图片缓存：列表缩略图、头像、正文图片共用一份磁盘 LRU。
/// 默认 30 天过期、最多 400 个对象；系统临时目录可被回收，适合放可再生的缓存。
class ImageCacheService {
  ImageCacheService._();

  static final ImageCacheService instance = ImageCacheService._();

  static const String cacheKey = 'deer_images';

  late final CacheManager manager = CacheManager(
    Config(
      cacheKey,
      stalePeriod: const Duration(days: 30),
      maxNrOfCacheObjects: 400,
    ),
  );

  Future<Directory?> _dir() async {
    try {
      final tmp = await getTemporaryDirectory();
      return Directory(p.join(tmp.path, cacheKey));
    } catch (_) {
      return null;
    }
  }

  Future<int> diskSize() async {
    final dir = await _dir();
    if (dir == null || !await dir.exists()) return 0;
    var total = 0;
    try {
      await for (final entity in dir.list(recursive: true, followLinks: false)) {
        if (entity is File) {
          try {
            total += await entity.length();
          } catch (_) {}
        }
      }
    } catch (_) {}
    return total;
  }

  Future<void> clear() async {
    try {
      await manager.emptyCache();
    } catch (_) {}
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
  }
}
