import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/i18n.dart';
import '../../core/qr_style.dart';
import '../../services/qr_render_service.dart';
import 'qr_color_picker.dart' show showQrColorPicker;
import 'rss_dialogs.dart' show showRssSheet;
import '../theme.dart';

const _presets = <(String, QrStyle)>[
  ('qr.preset_classic', QrStyle()),
  (
    'qr.preset_round',
    QrStyle(dotShape: 'circle', eyeShape: 'circle', iconScale: 0.16),
  ),
  (
    'qr.preset_brand',
    QrStyle(
      foreground: 0xFF3F5BD9,
      dotShape: 'circle',
      eyeShape: 'square',
      iconScale: 0.16,
    ),
  ),
];

const _inks = <int>[
  0xFF111111,
  0xFF2E3A59,
  0xFF3F5BD9,
  0xFF0F6B6B,
  0xFF2F6B4F,
  0xFF5B3E96,
  0xFF8C3A3A,
  0xFF8A5A1F,
];

const _backgrounds = <int>[0xFFFFFFFF, 0xFFFAF7F1, 0xFFF1F5FA];

const _iconSizes = <(double, String)>[
  (0.14, 'qr.size_small'),
  (0.16, 'qr.size_medium'),
  (0.19, 'qr.size_large'),
];

Future<QrStyle?> showQrStyleSheet(
  BuildContext context, {
  required QrStyle initial,
  required String data,
  ui.Image? centerIcon,
}) {
  return showRssSheet<QrStyle>(
    context: context,
    title: tr('qr.style_title'),
    child: _QrStyleSheet(initial: initial, data: data, centerIcon: centerIcon),
  );
}

class _QrStyleSheet extends StatefulWidget {
  final QrStyle initial;
  final String data;
  final ui.Image? centerIcon;

  const _QrStyleSheet({
    required this.initial,
    required this.data,
    required this.centerIcon,
  });

  @override
  State<_QrStyleSheet> createState() => _QrStyleSheetState();
}

class _QrStyleSheetState extends State<_QrStyleSheet> {
  late QrStyle _draft;

  @override
  void initState() {
    super.initState();
    _draft = widget.initial;
  }

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(child: _preview(c)),
        const SizedBox(height: 10),
        _label(c, tr('qr.style_preset')),
        const SizedBox(height: 5),
        Row(
          children: [
            for (final (index, preset) in _presets.indexed) ...[
              if (index > 0) const SizedBox(width: 8),
              Expanded(
                child: _choice(
                  c,
                  label: tr(preset.$1),
                  selected: _samePreset(_draft, preset.$2),
                  onTap: () => setState(() => _draft = preset.$2),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 10),
        _label(c, tr('qr.dot_color')),
        const SizedBox(height: 5),
        Wrap(
          spacing: 12,
          runSpacing: 10,
          children: [
            for (final ink in _inks)
              _swatch(
                c,
                color: Color(ink),
                selected: _draft.foreground == ink,
                onTap: () => setState(
                  () => _draft = _draft.copyWith(foreground: ink),
                ),
              ),
            _customSwatch(c),
          ],
        ),
        const SizedBox(height: 10),
        _label(c, tr('qr.background')),
        const SizedBox(height: 5),
        Row(
          children: [
            for (final bg in _backgrounds) ...[
              _swatch(
                c,
                color: Color(bg),
                selected: _draft.background == bg,
                onTap: () => setState(
                  () => _draft = _draft.copyWith(background: bg),
                ),
              ),
              const SizedBox(width: 12),
            ],
          ],
        ),
        const SizedBox(height: 10),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _group(
                c,
                tr('qr.dot_shape'),
                square: !_draft.roundDots,
                onSquare: () => setState(
                  () => _draft = _draft.copyWith(dotShape: 'square'),
                ),
                onRound: () => setState(
                  () => _draft = _draft.copyWith(dotShape: 'circle'),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _group(
                c,
                tr('qr.eye_shape'),
                square: !_draft.roundEyes,
                onSquare: () => setState(
                  () => _draft = _draft.copyWith(eyeShape: 'square'),
                ),
                onRound: () => setState(
                  () => _draft = _draft.copyWith(eyeShape: 'circle'),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _label(c, tr('qr.icon_size')),
        const SizedBox(height: 5),
        Row(
          children: [
            for (final (index, item) in _iconSizes.indexed) ...[
              if (index > 0) const SizedBox(width: 8),
              Expanded(
                child: _choice(
                  c,
                  label: tr(item.$2),
                  selected: (_draft.iconScale - item.$1).abs() < 0.005,
                  onTap: () => setState(
                    () => _draft = _draft.copyWith(iconScale: item.$1),
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            TextButton(
              onPressed: () => setState(() => _draft = const QrStyle()),
              child: Text(tr('qr.style_reset')),
            ),
            const Spacer(),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(_draft),
              child: Text(tr('qr.style_done')),
            ),
          ],
        ),
      ],
    );
  }

  bool _samePreset(QrStyle a, QrStyle b) =>
      a.foreground == b.foreground &&
      a.background == b.background &&
      a.dotShape == b.dotShape &&
      a.eyeShape == b.eyeShape &&
      (a.iconScale - b.iconScale).abs() < 0.005;

  Widget _preview(AppColors c) {
    final text = widget.data;
    final qr = tryBuildQrCode(text, highEcc: widget.centerIcon != null);
    Widget body;
    if (text.isEmpty) {
      body = Center(
        child: Icon(Icons.qr_code_2, size: 32, color: c.faint),
      );
    } else if (qr == null) {
      body = Center(
        child: Text(
          tr('qr.too_long'),
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 11.5, color: c.faint),
        ),
      );
    } else {
      body = LayoutBuilder(
        builder: (context, box) {
          const padding = 9.0;
          final side = box.maxWidth;
          final codeSide = side - padding * 2;
          final geo = qrIconGeometry(codeSide, _draft.iconScale);
          return Stack(
            alignment: Alignment.center,
            children: [
              Positioned.fill(
                child: QrImageView.withQr(
                  qr: qr,
                  gapless: true,
                  padding: const EdgeInsets.all(padding),
                  backgroundColor: Color(_draft.background),
                  eyeStyle: qrEyeStyleFor(_draft),
                  dataModuleStyle: qrDataModuleStyleFor(_draft),
                ),
              ),
              if (widget.centerIcon != null)
                Container(
                  width: geo.block,
                  height: geo.block,
                  padding: EdgeInsets.all(geo.padding),
                  decoration: BoxDecoration(
                    color: Color(_draft.background),
                    borderRadius: BorderRadius.circular(geo.radius),
                  ),
                  child: RawImage(image: widget.centerIcon, fit: BoxFit.contain),
                ),
            ],
          );
        },
      );
    }
    return Container(
      width: 112,
      height: 112,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Color(_draft.background),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.border),
      ),
      child: body,
    );
  }

  Widget _label(AppColors c, String text) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w600,
        color: c.muted,
      ),
    );
  }

  Widget _group(
    AppColors c,
    String label, {
    required bool square,
    required VoidCallback onSquare,
    required VoidCallback onRound,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _label(c, label),
        const SizedBox(height: 5),
        Row(
          children: [
            Expanded(
              child: _choice(
                c,
                label: tr('qr.shape_square'),
                selected: square,
                onTap: onSquare,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _choice(
                c,
                label: tr('qr.shape_circle'),
                selected: !square,
                onTap: onRound,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _choice(
    AppColors c, {
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected
              ? c.accent.withValues(alpha: 0.12)
              : c.background,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? c.accent.withValues(alpha: 0.5) : c.border,
          ),
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            color: selected ? c.accent : c.muted,
          ),
        ),
      ),
    );
  }

  Widget _swatch(
    AppColors c, {
    required Color color,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(
            color: selected ? c.accent : c.border,
            width: selected ? 2 : 1,
          ),
        ),
        child: selected
            ? Icon(
                Icons.check,
                size: 17,
                color: color.computeLuminance() > 0.6
                    ? const Color(0xFF30343B)
                    : Colors.white,
              )
            : null,
      ),
    );
  }

  Widget _customSwatch(AppColors c) {
    final custom = !_inks.contains(_draft.foreground);
    final color = Color(_draft.foreground);
    final dotBorder = color.computeLuminance() > 0.7
        ? const Color(0xFF30343B)
        : Colors.white;
    return GestureDetector(
      key: const ValueKey('qr-custom-color'),
      onTap: _pickCustomColor,
      child: Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 9),
        decoration: BoxDecoration(
          color: custom ? c.accent.withValues(alpha: 0.12) : c.background,
          borderRadius: BorderRadius.circular(15),
          border: Border.all(
            color: custom ? c.accent.withValues(alpha: 0.5) : c.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 13,
              height: 13,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: custom ? color : null,
                gradient: custom
                    ? null
                    : const SweepGradient(
                        colors: [
                          Color(0xFFFF5A5F),
                          Color(0xFFFFD166),
                          Color(0xFF4CD964),
                          Color(0xFF4CC9F0),
                          Color(0xFF4C6FFF),
                          Color(0xFFB05CFF),
                          Color(0xFFFF5A5F),
                        ],
                      ),
                border: Border.all(
                  color: custom ? dotBorder : Colors.white,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              tr('qr.custom_color'),
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: custom ? FontWeight.w600 : FontWeight.w400,
                color: custom ? c.accent : c.muted,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickCustomColor() async {
    final picked = await showQrColorPicker(
      context,
      initial: Color(_draft.foreground),
      background: Color(_draft.background),
    );
    if (picked == null || !mounted) return;
    setState(() => _draft = _draft.copyWith(foreground: picked.toARGB32()));
  }
}
