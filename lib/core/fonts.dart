import 'dart:typed_data';

/// 用户导入的本地字体。文件存放在数据目录的 fonts/ 下，设置里只记录文件名。
class CustomFont {
  final String id;
  final String name;
  final String file;

  const CustomFont({
    required this.id,
    required this.name,
    required this.file,
  });

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'file': file};

  factory CustomFont.fromJson(Map<String, dynamic> m) => CustomFont(
        id: (m['id'] as String?)?.trim() ?? '',
        name: (m['name'] as String?)?.trim() ?? '',
        file: (m['file'] as String?)?.trim() ?? '',
      );
}

/// 默认跟随系统字体；导入的字体通过 `custom:<id>` 选择。
const systemFontChoice = 'system';

const _customPrefix = 'custom:';

String customFontChoice(String id) => '$_customPrefix$id';

String? customFontIdOf(String choice) =>
    choice.startsWith(_customPrefix)
        ? choice.substring(_customPrefix.length)
        : null;

String customFontFamily(String id) => 'deer_custom_$id';

/// 主题使用的字体族；null 表示跟随系统。
String? fontFamilyName(String choice) {
  final id = customFontIdOf(choice);
  return id == null ? null : customFontFamily(id);
}

const maxFontBytes = 30 << 20;

/// Flutter 引擎只能加载单文件 TTF/OTF，woff2/ttc 一律拒绝。
bool isSupportedFontBytes(Uint8List bytes) {
  if (bytes.length < 4) return false;
  if (bytes[0] == 0 && bytes[1] == 1 && bytes[2] == 0 && bytes[3] == 0) {
    return true;
  }
  final tag = String.fromCharCodes(bytes.sublist(0, 4));
  return tag == 'OTTO' || tag == 'true';
}
