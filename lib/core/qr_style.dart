import 'dart:convert';
import 'dart:io';

import 'helpers.dart';

/// 二维码外观。颜色用 ARGB int 存储，方便直接写 JSON。
class QrStyle {
  final int foreground;
  final int background;
  final String dotShape;
  final String eyeShape;
  final double iconScale;

  const QrStyle({
    this.foreground = 0xFF111111,
    this.background = 0xFFFFFFFF,
    this.dotShape = 'square',
    this.eyeShape = 'square',
    this.iconScale = 0.16,
  });

  bool get roundDots => dotShape == 'circle';
  bool get roundEyes => eyeShape == 'circle';

  QrStyle copyWith({
    int? foreground,
    int? background,
    String? dotShape,
    String? eyeShape,
    double? iconScale,
  }) {
    return QrStyle(
      foreground: foreground ?? this.foreground,
      background: background ?? this.background,
      dotShape: dotShape ?? this.dotShape,
      eyeShape: eyeShape ?? this.eyeShape,
      iconScale: iconScale ?? this.iconScale,
    );
  }

  Map<String, Object?> toJson() => {
    'foreground': foreground,
    'background': background,
    'dotShape': dotShape,
    'eyeShape': eyeShape,
    'iconScale': iconScale,
  };

  factory QrStyle.fromJson(Map<String, Object?> json) {
    final fg = json['foreground'];
    final bg = json['background'];
    final scale = json['iconScale'];
    final rawScale = scale is num ? scale.toDouble() : 0.16;
    final iconScale = rawScale < 0.12
        ? 0.12
        : (rawScale > 0.22 ? 0.22 : rawScale);
    return QrStyle(
      foreground: fg is int ? fg : 0xFF111111,
      background: bg is int ? bg : 0xFFFFFFFF,
      dotShape: json['dotShape'] == 'circle' ? 'circle' : 'square',
      eyeShape: json['eyeShape'] == 'circle' ? 'circle' : 'square',
      iconScale: iconScale,
    );
  }
}

class QrStyleStore {
  final String path;

  QrStyleStore(this.path);

  Future<QrStyle> load() async {
    try {
      final file = File(path);
      if (!await file.exists()) return const QrStyle();
      final raw = jsonDecode(await file.readAsString());
      if (raw is Map<String, Object?>) return QrStyle.fromJson(raw);
    } catch (_) {}
    return const QrStyle();
  }

  Future<void> save(QrStyle style) async {
    try {
      await writeAtomic(path, utf8.encode(jsonEncode(style.toJson())));
    } catch (_) {}
  }
}
