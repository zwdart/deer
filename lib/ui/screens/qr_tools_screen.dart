import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/i18n.dart';
import '../../core/qr_style.dart';
import '../../services/keep_awake_service.dart';
import '../../services/url_opener.dart';
import '../../state/rss_controller.dart';
import '../adaptive.dart';
import '../dialogs/dialogs.dart';
import '../dialogs/qr_style_sheet.dart';
import '../../services/qr_render_service.dart';
import '../qr_image_pick.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/feature_about_dialog.dart';
import 'qr_scanner_screen.dart';

enum _QrMode { generate, recognize }

/// 二维码「关于」：生成与识别说明及底部统一的「关于 deer」卡片。
Future<void> showQrToolsAboutDialog(BuildContext context) {
  return showFeatureAboutDialog(
    context,
    icon: Icons.qr_code_2,
    title: tr('qr.about_title'),
    subtitle: tr('qr.about_subtitle'),
    points: [
      FeatureAboutPoint(icon: Icons.qr_code_2, text: tr('qr.about_generate')),
      FeatureAboutPoint(
        icon: Icons.qr_code_scanner,
        text: tr('qr.about_recognize'),
      ),
      FeatureAboutPoint(icon: Icons.lock_outline, text: tr('qr.about_local')),
    ],
  );
}

/// 独立的二维码工具：文本生成（可加中心图标）与扫码/图片识别。
/// 生成侧直接出图，识别侧在原页面展示结果，减少来回跳转。
class QrToolsScreen extends StatefulWidget {
  const QrToolsScreen({super.key});

  @override
  State<QrToolsScreen> createState() => _QrToolsScreenState();
}

class _QrToolsScreenState extends State<QrToolsScreen> {
  final TextEditingController _text = TextEditingController();

  _QrMode _mode = _QrMode.generate;
  bool _useCenterIcon = false;
  bool _saving = false;
  ui.Image? _deerIcon;
  ui.Image? _customIcon;
  String? _recognized;
  QrStyle _style = const QrStyle();
  late final QrStyleStore _styleStore;

  @override
  void initState() {
    super.initState();
    _text.addListener(_onTextChanged);
    _styleStore = QrStyleStore(
      context.read<RssController>().paths.qrStylePath,
    );
    // 展示二维码供扫码时保持屏幕常亮。
    KeepAwakeService.instance.holdLease('qr_tools');
    _loadStyle();
    _loadDeerIcon();
  }

  @override
  void dispose() {
    KeepAwakeService.instance.releaseLease('qr_tools');
    _text
      ..removeListener(_onTextChanged)
      ..dispose();
    _deerIcon?.dispose();
    _customIcon?.dispose();
    super.dispose();
  }

  void _onTextChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadDeerIcon() async {
    try {
      final data = await rootBundle.load('assets/icon.png');
      final codec = await ui.instantiateImageCodec(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        targetWidth: 256,
      );
      final image = (await codec.getNextFrame()).image;
      if (!mounted) {
        image.dispose();
        return;
      }
      setState(() => _deerIcon = image);
    } catch (_) {
      // 图标加载失败时仍可生成不带中心图标的二维码。
    }
  }

  ui.Image? get _centerIcon =>
      _useCenterIcon ? (_customIcon ?? _deerIcon) : null;

  String get _styleSummary {
    final dots = tr(_style.roundDots ? 'qr.dots_round' : 'qr.dots_square');
    final eyes = tr(_style.roundEyes ? 'qr.eyes_round' : 'qr.eyes_square');
    return '$dots · $eyes';
  }

  Future<void> _loadStyle() async {
    final style = await _styleStore.load();
    if (mounted) setState(() => _style = style);
  }

  Future<void> _openStyleSheet() async {
    final updated = await showQrStyleSheet(
      context,
      initial: _style,
      data: _text.text.trim(),
      centerIcon: _centerIcon,
    );
    if (updated == null || !mounted) return;
    setState(() => _style = updated);
    await _styleStore.save(updated);
  }

  QrCode? _buildQrCode(String data) =>
      tryBuildQrCode(data, highEcc: _centerIcon != null);

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    if (text.isEmpty) return;
    _text.text = text;
    _text.selection = TextSelection.collapsed(offset: text.length);
  }

  Future<void> _pickCustomIcon() async {
    try {
      final picked = await FilePicker.pickFiles(type: FileType.image);
      final path = picked.isEmpty ? null : picked.first.path;
      if (path == null) return;
      final bytes = await File(path).readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: 256);
      final image = (await codec.getNextFrame()).image;
      if (!mounted) {
        image.dispose();
        return;
      }
      setState(() {
        _customIcon?.dispose();
        _customIcon = image;
        _useCenterIcon = true;
      });
    } catch (e) {
      if (mounted) {
        showAppSnack(context, trf('ui.could_not_read_the_file__arg_0', ['$e']));
      }
    }
  }

  Future<void> _copyText(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) showAppSnack(context, tr('qr.copied'));
  }

  Future<void> _saveImage() async {
    final text = _text.text.trim();
    if (text.isEmpty) {
      showAppSnack(context, tr('qr.empty_input'));
      return;
    }
    if (_buildQrCode(text) == null) {
      showAppSnack(context, tr('qr.too_long'));
      return;
    }
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final bytes = await renderQrCardPng(
        data: text,
        style: _style,
        centerIcon: _centerIcon,
        brandIcon: _deerIcon,
        caption: tr('qr.card_caption'),
      );
      if (!mounted) return;
      final rss = context.read<RssController>();
      final base = 'deer-qr-${DateTime.now().millisecondsSinceEpoch}';
      if (AppPlatform.isMobile) {
        // gal 会自动补扩展名，这里不要带 .png。
        await Gal.putImageBytes(bytes, name: base);
        if (mounted) showAppSnack(context, tr('qr.saved_gallery'));
        return;
      }
      final fileName = '$base.png';
      Uri? target;
      try {
        target = await FilePicker.saveFile(
          fileName: fileName,
          bytes: bytes,
          mimeType: 'image/png',
          dialogTitle: tr('rss.save_qr_code'),
        );
      } catch (_) {
        target = null;
      }
      final saved = target == null
          ? await rss.writeBinaryFile(fileName, bytes)
          : (target.scheme == 'file' ? target.toFilePath() : target.path);
      if (mounted) {
        await showFileReadyDialog(
          context,
          title: tr('rss.qr_saved'),
          path: saved,
          sharePath: saved,
        );
      }
    } catch (e) {
      if (mounted) {
        showAppSnack(context, trf('ui.could_not_write__arg_0', ['$e']));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _scanCamera() async {
    final value = await Navigator.of(context).push<String>(
      adaptivePageRoute(const QrScannerScreen()),
    );
    if (!mounted || value == null || value.trim().isEmpty) return;
    setState(() => _recognized = value.trim());
  }

  Future<void> _scanImage() async {
    final value = await pickQrImageFromDevice(context);
    if (!mounted || value == null) return;
    if (value.trim().isEmpty) {
      showAppSnack(context, tr('share.no_qr_found'));
      return;
    }
    setState(() => _recognized = value.trim());
  }

  bool _isLink(String text) {
    final uri = Uri.tryParse(text);
    return uri != null && (uri.scheme == 'http' || uri.scheme == 'https');
  }

  Future<void> _openLink(String text) async {
    await openUrl(text);
  }

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    return Scaffold(
      appBar: DeerAppBar(
        title: Text(tr('qr.title')),
        actions: [
          IconAction(
            icon: Icons.info_outline,
            tooltip: tr('system.about'),
            onPressed: () => showQrToolsAboutDialog(context),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              children: [
                _modeTabs(c),
                Expanded(
                  child: _mode == _QrMode.generate
                      ? _buildGenerate(c)
                      : _buildRecognize(c),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _modeTabs(AppColors c) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 10),
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: c.panel,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.border),
      ),
      child: Row(
        children: [
          for (final mode in _QrMode.values)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _mode = mode),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _mode == mode ? c.background : Colors.transparent,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: _mode == mode ? c.border : Colors.transparent,
                    ),
                  ),
                  child: Text(
                    mode == _QrMode.generate
                        ? tr('qr.generate')
                        : tr('qr.recognize'),
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: _mode == mode
                          ? FontWeight.w600
                          : FontWeight.w400,
                      color: _mode == mode ? c.text : c.muted,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildGenerate(AppColors c) {
    final text = _text.text.trim();
    final icon = _centerIcon;
    final qr = _buildQrCode(text);
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [
              _panel(
                c,
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _text,
                      minLines: 3,
                      maxLines: 6,
                      keyboardType: TextInputType.multiline,
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.45,
                        color: c.text,
                      ),
                      decoration: InputDecoration(
                        hintText: tr('qr.input_hint'),
                        hintStyle: TextStyle(fontSize: 14, color: c.faint),
                        border: InputBorder.none,
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        TextButton.icon(
                          onPressed: _paste,
                          icon: const Icon(Icons.content_paste, size: 16),
                          label: Text(
                            tr('ui.paste'),
                            style: const TextStyle(fontSize: 12.5),
                          ),
                        ),
                        if (_text.text.isNotEmpty)
                          TextButton.icon(
                            onPressed: () => _text.clear(),
                            icon: const Icon(
                              Icons.backspace_outlined,
                              size: 16,
                            ),
                            label: Text(
                              tr('ui.clear_2'),
                              style: const TextStyle(fontSize: 12.5),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              _panel(
                c,
                padding: const EdgeInsets.all(16),
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 320),
                    child: _preview(c, text, qr, icon),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _openStyleSheet,
                child: _panel(
                  c,
                  Row(
                    children: [
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: c.background,
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(color: c.border),
                        ),
                        child: Icon(
                          Icons.palette_outlined,
                          size: 17,
                          color: c.accent,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              tr('qr.style_title'),
                              style: TextStyle(fontSize: 14, color: c.text),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              _styleSummary,
                              style: TextStyle(fontSize: 11.5, color: c.muted),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        tr('qr.style_button'),
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: c.accent,
                        ),
                      ),
                      Icon(Icons.chevron_right, size: 18, color: c.faint),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              _panel(
                c,
                Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                tr('qr.center_icon'),
                                style: TextStyle(fontSize: 14, color: c.text),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                tr('qr.center_icon_desc'),
                                style: TextStyle(
                                  fontSize: 11.5,
                                  height: 1.4,
                                  color: c.muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        AdaptiveSwitch(
                          value: _useCenterIcon,
                          onChanged: (value) =>
                              setState(() => _useCenterIcon = value),
                        ),
                      ],
                    ),
                    if (_useCenterIcon)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Row(
                          children: [
                            _iconChip(
                              c,
                              selected: _customIcon == null,
                              label: tr('qr.deer_icon'),
                              avatar: ClipRRect(
                                borderRadius: BorderRadius.circular(4),
                                child: Image.asset(
                                  'assets/icon.png',
                                  width: 18,
                                  height: 18,
                                  fit: BoxFit.cover,
                                ),
                              ),
                              onTap: () =>
                                  setState(() => _customIcon = null),
                            ),
                            const SizedBox(width: 8),
                            _iconChip(
                              c,
                              selected: _customIcon != null,
                              label: tr('qr.custom_icon'),
                              avatar: _customIcon != null
                                  ? RawImage(
                                      image: _customIcon,
                                      width: 18,
                                      height: 18,
                                      fit: BoxFit.cover,
                                    )
                                  : Icon(
                                      Icons.image_outlined,
                                      size: 18,
                                      color: c.muted,
                                    ),
                              onTap: _pickCustomIcon,
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        // 保存与复制常驻底部，长内容或小屏也不用先滚动找按钮。
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: text.isEmpty ? null : () => _copyText(text),
                  icon: const Icon(Icons.copy, size: 18),
                  label: Text(tr('ui.copy')),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  onPressed: _saving ? null : _saveImage,
                  icon: _saving
                      ? SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: c.onAccent,
                          ),
                        )
                      : const Icon(Icons.download_rounded, size: 18),
                  label: Text(tr('qr.save_image')),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _iconChip(
    AppColors c, {
    required bool selected,
    required String label,
    required Widget avatar,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: selected
                ? c.accent.withValues(alpha: 0.12)
                : c.background,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? c.accent.withValues(alpha: 0.5) : c.border,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              avatar,
              const SizedBox(width: 7),
              Flexible(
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
            ],
          ),
        ),
      ),
    );
  }

  Widget _preview(
    AppColors c,
    String text,
    QrCode? qr,
    ui.Image? icon,
  ) {
    Widget body;
    if (text.isEmpty) {
      body = _previewHint(c, Icons.qr_code_2, tr('qr.preview_placeholder'));
    } else if (qr == null) {
      body = _previewHint(c, Icons.error_outline, tr('qr.too_long'));
    } else {
      body = LayoutBuilder(
        builder: (context, box) {
          final side = box.maxWidth;
          const inset = 0.04;
          final geo = qrIconGeometry(side * (1 - inset * 2), _style.iconScale);
          return Stack(
            alignment: Alignment.center,
            children: [
              Positioned.fill(
                child: QrImageView.withQr(
                  qr: qr,
                  gapless: true,
                  padding: EdgeInsets.all(side * inset),
                  backgroundColor: Color(_style.background),
                  eyeStyle: qrEyeStyleFor(_style),
                  dataModuleStyle: qrDataModuleStyleFor(_style),
                ),
              ),
              if (icon != null)
                Container(
                  width: geo.block,
                  height: geo.block,
                  padding: EdgeInsets.all(geo.padding),
                  decoration: BoxDecoration(
                    color: Color(_style.background),
                    borderRadius: BorderRadius.circular(geo.radius),
                  ),
                  child: RawImage(image: icon, fit: BoxFit.contain),
                ),
            ],
          );
        },
      );
    }
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Color(_style.background),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.border),
      ),
      child: AspectRatio(aspectRatio: 1, child: body),
    );
  }

  Widget _previewHint(AppColors c, IconData icon, String text) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 34, color: const Color(0xFFB9BEC7)),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Text(
              text,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 12,
                height: 1.5,
                color: Color(0xFF8C9199),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRecognize(AppColors c) {
    final result = _recognized;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
      children: [
        _panel(
          c,
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (AppPlatform.isMobile) ...[
                FilledButton.icon(
                  onPressed: _scanCamera,
                  icon: const Icon(Icons.qr_code_scanner, size: 18),
                  label: Text(tr('rss.scan_from_camera')),
                ),
                const SizedBox(height: 10),
              ],
              OutlinedButton.icon(
                onPressed: _scanImage,
                icon: const Icon(Icons.image_outlined, size: 18),
                label: Text(tr('share.scan_from_image')),
              ),
              const SizedBox(height: 10),
              Text(
                tr('qr.desktop_hint'),
                style: TextStyle(fontSize: 11.5, height: 1.45, color: c.muted),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _panel(
          c,
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.text_snippet_outlined, size: 17, color: c.muted),
                  const SizedBox(width: 8),
                  Text(
                    tr('qr.result'),
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: c.text,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (result == null)
                Text(
                  tr('qr.result_placeholder'),
                  style: TextStyle(fontSize: 12.5, height: 1.5, color: c.faint),
                )
              else ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: c.background,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: c.border),
                  ),
                  child: SelectableText(
                    result,
                    style: TextStyle(fontSize: 13.5, height: 1.5, color: c.text),
                  ),
                ),
                const SizedBox(height: 12),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final copy = OutlinedButton.icon(
                      onPressed: () => _copyText(result),
                      icon: const Icon(Icons.copy, size: 17),
                      label: Text(tr('ui.copy')),
                    );
                    final share = OutlinedButton.icon(
                      onPressed: () => SharePlus.instance.share(
                        ShareParams(text: result),
                      ),
                      icon: const Icon(Icons.share_outlined, size: 17),
                      label: Text(tr('ui.share')),
                    );
                    const gap = SizedBox(width: 10);
                    if (!_isLink(result)) {
                      return Row(
                        children: [
                          Expanded(child: copy),
                          gap,
                          Expanded(child: share),
                        ],
                      );
                    }
                    final open = FilledButton.icon(
                      onPressed: () => _openLink(result),
                      icon: const Icon(Icons.open_in_new, size: 17),
                      label: Text(tr('qr.open_link')),
                    );
                    // 窄屏三按钮并排会把“打开链接”挤到换行、行高不齐。
                    if (constraints.maxWidth >= 420) {
                      return Row(
                        children: [
                          Expanded(child: copy),
                          gap,
                          Expanded(child: share),
                          gap,
                          Expanded(child: open),
                        ],
                      );
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        open,
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(child: copy),
                            gap,
                            Expanded(child: share),
                          ],
                        ),
                      ],
                    );
                  },
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _panel(AppColors c, Widget child, {EdgeInsets? padding}) {
    return Container(
      padding: padding ?? const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.panel,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.border),
      ),
      child: child,
    );
  }
}
