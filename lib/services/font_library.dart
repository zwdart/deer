import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../core/fonts.dart';
import '../core/paths.dart';

enum FontImportError { unsupported, tooLarge, io }

class FontImportException implements Exception {
  final FontImportError error;

  const FontImportException(this.error);

  @override
  String toString() => 'FontImportException($error)';
}

/// 管理用户导入的本地字体：复制进数据目录、注册到引擎、删除。
class FontLibrary {
  final AppPaths paths;
  final _registered = <String>{};

  FontLibrary(this.paths);

  File fileOf(CustomFont font) => File(p.join(paths.fontsDir, font.file));

  /// 在后台 isolate 里从路径读取并保存字体。文件较大时不阻塞界面。
  /// 只做复制与校验，不注册到引擎，也不改变当前选择。
  Future<CustomFont> importFont({
    required String sourcePath,
    required String fileName,
  }) {
    return Isolate.run(
      () => _importFontInIsolate(
        sourcePath: sourcePath,
        fileName: fileName,
        fontsDir: paths.fontsDir,
      ),
    );
  }

  /// 引擎注册必须留在主 isolate，但读文件放后台，避免大字体阻塞界面。
  /// 已注册过的字体直接跳过，重复切换不会再走 load。
  Future<void> register(CustomFont font) async {
    final family = customFontFamily(font.id);
    if (_registered.contains(family)) return;
    final path = fileOf(font).path;
    final data = await Isolate.run(() => File(path).readAsBytes());
    final loader = FontLoader(family)
      ..addFont(Future.value(ByteData.sublistView(data)));
    await loader.load();
    _registered.add(family);
  }

  Future<void> delete(CustomFont font) async {
    _registered.remove(customFontFamily(font.id));
    try {
      await fileOf(font).delete();
    } catch (_) {}
  }
}

/// Isolate 入口：读文件、校验格式、写入数据目录。必须是顶层函数。
Future<CustomFont> _importFontInIsolate({
  required String sourcePath,
  required String fileName,
  required String fontsDir,
}) async {
  Uint8List data;
  try {
    data = await File(sourcePath).readAsBytes();
  } catch (_) {
    throw const FontImportException(FontImportError.io);
  }
  if (data.length > maxFontBytes) {
    throw const FontImportException(FontImportError.tooLarge);
  }
  if (!isSupportedFontBytes(data)) {
    throw const FontImportException(FontImportError.unsupported);
  }
  final ext = fileName.toLowerCase().endsWith('.otf') ? 'otf' : 'ttf';
  final id = 'f${DateTime.now().microsecondsSinceEpoch}';
  final file = '$id.$ext';
  try {
    await Directory(fontsDir).create(recursive: true);
    await File(p.join(fontsDir, file)).writeAsBytes(data, flush: true);
  } catch (_) {
    throw const FontImportException(FontImportError.io);
  }
  return CustomFont(id: id, name: _displayName(fileName), file: file);
}

String _displayName(String fileName) {
  final base = p.basename(fileName);
  final dot = base.lastIndexOf('.');
  final name = (dot > 0 ? base.substring(0, dot) : base).trim();
  return name.isEmpty ? 'font' : name;
}
