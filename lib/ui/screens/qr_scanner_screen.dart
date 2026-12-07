import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../core/i18n.dart';
import '../adaptive.dart';
import '../dialogs/dialogs.dart';
import '../qr_image_pick.dart';

/// 通用扫码页：默认用摄像头扫描，底部提供「从图片识别」入口。
///
/// 识别到内容后通过 `Navigator.pop(value)` 返回，调用方自行处理；
/// 页面内不做业务判断，方便订阅源、文件共享等场景复用。
class QrScannerScreen extends StatefulWidget {
  const QrScannerScreen({super.key, this.hint});

  /// 取景框下方的提示文案，为空时用默认文案。
  final String? hint;

  @override
  State<QrScannerScreen> createState() => _QrScannerScreenState();
}

class _QrScannerScreenState extends State<QrScannerScreen> {
  final MobileScannerController _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
    facing: CameraFacing.back,
    // 只识别二维码：少跑其他码制的检测，扫码更快也更准。
    formats: const [BarcodeFormat.qrCode],
  );
  bool _handled = false;
  bool _picking = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_handled) return;
    for (final barcode in capture.barcodes) {
      final value = barcode.rawValue;
      if (value != null && value.isNotEmpty) {
        _handled = true;
        Navigator.of(context).pop(value);
        return;
      }
    }
  }

  /// 从相册/本地文件选图识别，桌面端同样可用。
  Future<void> _pickImage() async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      final raw = await pickQrImageFromDevice(context);
      if (!mounted || raw == null) return;
      if (raw.trim().isEmpty) {
        showAppSnack(context, L10n.instance.tr('rss.no_qr_found'));
        return;
      }
      _handled = true;
      Navigator.of(context).pop(raw);
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(L10n.instance.tr('ui.scan_qr_code')),
        actions: [
          // 桌面端通常没有可用摄像头，隐藏相机相关按钮。
          if (AppPlatform.isMobile) ...[
            IconButton(
              tooltip: L10n.instance.tr('ui.switch_camera'),
              onPressed: _controller.switchCamera,
              icon: const Icon(Icons.cameraswitch_outlined),
            ),
            IconButton(
              tooltip: L10n.instance.tr('ui.flash'),
              onPressed: _controller.toggleTorch,
              icon: ValueListenableBuilder<MobileScannerState>(
                valueListenable: _controller,
                builder: (context, state, _) => Icon(
                  state.torchState == TorchState.on
                      ? Icons.flash_on
                      : Icons.flash_off_outlined,
                ),
              ),
            ),
          ],
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: _onDetect,
            errorBuilder: (context, error) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(32, 32, 32, 120),
                  child: Text(
                    trf('image.could_not_start_camera__arg_0', [error.errorDetails?.message ?? error.errorCode.name]),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70),
                  ),
                ),
              );
            },
          ),
          Center(
            child: Container(
              width: 240,
              height: 240,
              decoration: BoxDecoration(
                border: Border.all(color: Colors.white, width: 2),
                borderRadius: BorderRadius.circular(20),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      widget.hint ??
                          (AppPlatform.isMobile
                              ? L10n.instance.tr('share.place_the_sharing_qr_code_inside_the_frame')
                              : L10n.instance.tr('share.scan_desktop_hint')),
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white70, fontSize: 13),
                    ),
                    const SizedBox(height: 16),
                    TextButton.icon(
                      onPressed: _picking ? null : _pickImage,
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.white,
                        backgroundColor: Colors.white.withValues(alpha: 0.14),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 11,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                      icon: _picking
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.photo_library_outlined, size: 18),
                      label: Text(
                        L10n.instance.tr('share.scan_from_image'),
                        style: const TextStyle(fontSize: 13.5),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
