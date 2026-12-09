import 'dart:io';

import 'package:deer/core/fonts.dart';
import 'package:deer/core/paths.dart';
import 'package:deer/services/font_library.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late AppPaths paths;
  late FontLibrary library;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('deer_fonts_');
    paths = AppPaths()..dataDir = dir.path;
    library = FontLibrary(paths);
  });

  tearDown(() => dir.deleteSync(recursive: true));

  Future<File> writeSource(List<int> bytes, {String name = 'test.ttf'}) async {
    final f = File('${dir.path}${Platform.pathSeparator}$name');
    await f.writeAsBytes(bytes);
    return f;
  }

  test('后台导入字体文件落盘，删除后文件消失', () async {
    // 最小 TTF 头，只校验魔数，不加载进引擎（引擎加载需要真实字体）。
    final src = await writeSource([0, 1, 0, 0, 0, 0, 0, 0]);
    final font = await library.importFont(
      sourcePath: src.path,
      fileName: 'My Font.ttf',
    );
    expect(font.name, 'My Font');
    expect(library.fileOf(font).existsSync(), isTrue);

    await library.delete(font);
    expect(library.fileOf(font).existsSync(), isFalse);
  });

  test('拒绝非 TTF/OTF 内容', () async {
    final src = await writeSource(const [0x3C, 0x21, 0x64, 0x6F]);
    expect(
      () => library.importFont(sourcePath: src.path, fileName: 'a.ttf'),
      throwsA(
        isA<FontImportException>().having(
          (e) => e.error,
          'error',
          FontImportError.unsupported,
        ),
      ),
    );
  });

  test('超过大小上限的字体被拒绝', () async {
    final src = await writeSource([
      0,
      1,
      0,
      0,
      ...List<int>.filled(maxFontBytes + 1, 0),
    ]);
    expect(
      () => library.importFont(sourcePath: src.path, fileName: 'big.ttf'),
      throwsA(
        isA<FontImportException>().having(
          (e) => e.error,
          'error',
          FontImportError.tooLarge,
        ),
      ),
    );
  });
}
