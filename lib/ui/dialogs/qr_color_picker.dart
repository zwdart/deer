import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../theme.dart';

const _hueColors = <Color>[
  Color(0xFFFF0000),
  Color(0xFFFFFF00),
  Color(0xFF00FF00),
  Color(0xFF00FFFF),
  Color(0xFF0000FF),
  Color(0xFFFF00FF),
  Color(0xFFFF0000),
];

/// 自定义码点颜色：HSV 滑杆 + 十六进制输入，返回 null 表示取消。
Future<Color?> showQrColorPicker(
  BuildContext context, {
  required Color initial,
  required Color background,
}) {
  return showDialog<Color>(
    context: context,
    builder: (_) =>
        _QrColorPicker(initial: initial, background: background),
  );
}

class _QrColorPicker extends StatefulWidget {
  final Color initial;
  final Color background;

  const _QrColorPicker({required this.initial, required this.background});

  @override
  State<_QrColorPicker> createState() => _QrColorPickerState();
}

class _QrColorPickerState extends State<_QrColorPicker> {
  late HSVColor _hsv;
  late final TextEditingController _hex;
  final FocusNode _hexFocus = FocusNode();
  bool _invalidHex = false;

  Color get _color => _hsv.toColor();

  String _hexOf(Color color) {
    final rgb = color.toARGB32() & 0xFFFFFF;
    return '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
  }

  @override
  void initState() {
    super.initState();
    _hsv = HSVColor.fromColor(widget.initial);
    _hex = TextEditingController(text: _hexOf(widget.initial));
  }

  @override
  void dispose() {
    _hex.dispose();
    _hexFocus.dispose();
    super.dispose();
  }

  void _setHsv(HSVColor value) {
    setState(() {
      _hsv = value;
      final text = _hexOf(value.toColor());
      if (!_hexFocus.hasFocus && _hex.text != text) {
        _hex.text = text;
      }
    });
  }

  void _onHexChanged(String raw) {
    final match = RegExp(r'^#?([0-9a-fA-F]{6})$').firstMatch(raw.trim());
    if (match == null) {
      setState(() => _invalidHex = true);
      return;
    }
    final color = Color(0xFF000000 | int.parse(match.group(1)!, radix: 16));
    setState(() {
      _invalidHex = false;
      _hsv = HSVColor.fromColor(color);
    });
  }

  double get _contrast {
    final l1 = _color.computeLuminance();
    final l2 = widget.background.computeLuminance();
    final high = math.max(l1, l2);
    final low = math.min(l1, l2);
    return (high + 0.05) / (low + 0.05);
  }

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    final lowContrast = _contrast < 4.5;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340, maxHeight: 560),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 20, 22, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                tr('qr.color_picker_title'),
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: c.text,
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: _color,
                      shape: BoxShape.circle,
                      border: Border.all(color: c.border),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _hex,
                      focusNode: _hexFocus,
                      onChanged: _onHexChanged,
                      style: TextStyle(fontSize: 13.5, color: c.text),
                      decoration: InputDecoration(
                        labelText: tr('qr.hex_color'),
                        hintText: '#RRGGBB',
                        isDense: true,
                        errorText: _invalidHex ? tr('qr.hex_invalid') : null,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              _slider(
                c,
                label: tr('qr.hue'),
                value: _hsv.hue / 360,
                colors: _hueColors,
                onChanged: (value) => _setHsv(_hsv.withHue(value * 360)),
              ),
              const SizedBox(height: 10),
              _slider(
                c,
                label: tr('qr.saturation'),
                value: _hsv.saturation,
                colors: [
                  HSVColor.fromAHSV(1, _hsv.hue, 0, _hsv.value).toColor(),
                  HSVColor.fromAHSV(1, _hsv.hue, 1, _hsv.value).toColor(),
                ],
                onChanged: (value) => _setHsv(_hsv.withSaturation(value)),
              ),
              const SizedBox(height: 10),
              _slider(
                c,
                label: tr('qr.brightness'),
                value: _hsv.value,
                colors: [
                  HSVColor.fromAHSV(1, _hsv.hue, _hsv.saturation, 0).toColor(),
                  HSVColor.fromAHSV(1, _hsv.hue, _hsv.saturation, 1).toColor(),
                ],
                onChanged: (value) => _setHsv(_hsv.withValue(value)),
              ),
              if (lowContrast) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    const Icon(
                      Icons.warning_amber_rounded,
                      size: 15,
                      color: Color(0xFFB07A1E),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        tr('qr.color_low_contrast'),
                        style: const TextStyle(
                          fontSize: 11.5,
                          height: 1.4,
                          color: Color(0xFFB07A1E),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(tr('ui.cancel')),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop(_color),
                    child: Text(tr('ui.use')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _slider(
    AppColors c, {
    required String label,
    required double value,
    required List<Color> colors,
    required ValueChanged<double> onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: c.muted,
          ),
        ),
        const SizedBox(height: 6),
        _GradientSlider(
          value: value < 0 ? 0 : (value > 1 ? 1 : value),
          colors: colors,
          borderColor: c.border,
          thumbBorder: c.accent,
          onChanged: onChanged,
        ),
      ],
    );
  }
}

/// 自绘渐变滑杆：系统 Slider 的轨道不会透出渐变，这里直接画在背景上。
class _GradientSlider extends StatelessWidget {
  final double value;
  final List<Color> colors;
  final Color borderColor;
  final Color thumbBorder;
  final ValueChanged<double> onChanged;

  const _GradientSlider({
    required this.value,
    required this.colors,
    required this.borderColor,
    required this.thumbBorder,
    required this.onChanged,
  });

  static const double _thumb = 20;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final usable = math.max(1.0, box.maxWidth - _thumb);
        void update(Offset local) {
          final raw = (local.dx - _thumb / 2) / usable;
          onChanged(raw < 0 ? 0 : (raw > 1 ? 1 : raw));
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (details) => update(details.localPosition),
          onHorizontalDragStart: (details) => update(details.localPosition),
          onHorizontalDragUpdate: (details) => update(details.localPosition),
          child: SizedBox(
            height: 26,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  left: 0,
                  right: 0,
                  top: 4,
                  height: 18,
                  child: Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(colors: colors),
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: borderColor),
                    ),
                  ),
                ),
                Positioned(
                  left: _thumb / 2 + usable * value - _thumb / 2,
                  top: 0,
                  child: Container(
                    width: _thumb,
                    height: 26,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                      border: Border.all(color: thumbBorder, width: 2),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x33000000),
                          blurRadius: 4,
                          offset: Offset(0, 1),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
