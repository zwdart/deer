import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/i18n.dart';
import '../../core/qr_style.dart';
import '../../services/qr_render_service.dart';
import '../adaptive.dart';
import '../dialogs/dialogs.dart';
import '../theme.dart';

/// 展示近聊二维码（设备地址码 / 群邀请码）。
/// 点遮罩或 Esc 即可关闭，所以不再单独提供「关闭」按钮。
Future<void> showNearbyQrDialog(
  BuildContext context, {
  required String title,
  required String payload,
  required String caption,
  required String hint,
  Widget? info,
  String? copyValue,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 280,
        child: NearbyQrView(
          title: title,
          payload: payload,
          caption: caption,
          hint: hint,
          info: info,
          copyValue: copyValue,
        ),
      ),
    ),
  );
}

/// 二维码弹框内容：标题 + 二维码 + 信息 + 复制/保存。
class NearbyQrView extends StatefulWidget {
  final String title;
  final String payload;

  /// 保存图片页脚的说明文字（设备=地址，群=群名与人数）。
  final String caption;
  final String hint;
  final Widget? info;

  /// 非空时显示「复制」按钮，点击复制该文本。
  final String? copyValue;

  const NearbyQrView({
    super.key,
    required this.title,
    required this.payload,
    required this.caption,
    required this.hint,
    this.info,
    this.copyValue,
  });

  @override
  State<NearbyQrView> createState() => _NearbyQrViewState();
}

class _NearbyQrViewState extends State<NearbyQrView> {
  bool _saving = false;

  Future<void> _copy(BuildContext context) async {
    final value = widget.copyValue;
    if (value == null) return;
    await Clipboard.setData(ClipboardData(text: value));
    if (!context.mounted) return;
    showAppSnack(context, tr('nearby.copied'));
  }

  /// 保存为带品牌页脚的二维码卡片：移动端进相册，桌面端选路径保存文件。
  Future<void> _save(BuildContext context) async {
    if (_saving) return;
    setState(() => _saving = true);
    ui.Image? icon;
    try {
      icon = await _loadDeerIcon();
      final bytes = await renderQrCardPng(
        data: widget.payload,
        style: const QrStyle(),
        brandIcon: icon,
        caption: widget.caption,
      );
      if (!context.mounted) return;
      final base = 'deer-qr-${DateTime.now().millisecondsSinceEpoch}';
      if (AppPlatform.isMobile) {
        // gal 会自动补扩展名，这里不要带 .png。
        await Gal.putImageBytes(bytes, name: base);
        if (context.mounted) showAppSnack(context, tr('nearby.qr_saved'));
        return;
      }
      Uri? target;
      try {
        target = await FilePicker.saveFile(
          fileName: '$base.png',
          bytes: bytes,
          mimeType: 'image/png',
          dialogTitle: tr('nearby.save_qr'),
        );
      } catch (_) {
        target = null;
      }
      // 用户取消保存时不提示错误。
      if (target == null || !context.mounted) return;
      final saved = target.scheme == 'file' ? target.toFilePath() : target.path;
      if (!context.mounted) return;
      await showFileReadyDialog(
        context,
        title: tr('nearby.qr_saved'),
        path: saved,
        sharePath: saved,
      );
    } catch (e) {
      if (context.mounted) {
        showAppSnack(context, trf('ui.could_not_write__arg_0', ['$e']));
      }
    } finally {
      icon?.dispose();
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<ui.Image> _loadDeerIcon() async {
    final data = await rootBundle.load('assets/icon.png');
    final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
    final frame = await codec.getNextFrame();
    codec.dispose();
    return frame.image;
  }

  @override
  Widget build(BuildContext context) {
    final colors = appColors(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: colors.text,
            ),
          ),
          if (widget.payload.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Text(
                tr('nearby.no_wifi'),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: colors.muted,
                  height: 1.4,
                ),
              ),
            )
          else ...[
            const SizedBox(height: 14),
            Center(
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: QrImageView(
                  data: widget.payload,
                  version: QrVersions.auto,
                  size: 196,
                  backgroundColor: Colors.white,
                ),
              ),
            ),
            if (widget.info != null) ...[
              const SizedBox(height: 14),
              widget.info!,
            ],
            const SizedBox(height: 10),
            Text(
              widget.hint,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: colors.faint, height: 1.4),
            ),
          ],
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (widget.copyValue != null)
                TextButton(
                  onPressed: () => _copy(context),
                  child: Text(tr('nearby.copy')),
                ),
              if (widget.payload.isNotEmpty)
                FilledButton.icon(
                  onPressed: _saving ? null : () => _save(context),
                  icon: const Icon(Icons.download_rounded, size: 18),
                  label: Text(tr('nearby.save_qr')),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
