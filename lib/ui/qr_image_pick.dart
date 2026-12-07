import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../core/i18n.dart';
import '../services/qr_decode_service.dart';
import 'dialogs/dialogs.dart';
import 'theme.dart';

/// 选择本地图片并识别其中的二维码。
///
/// 识别在后台 isolate 执行，期间显示一个轻量进度层，避免用户以为没响应。
/// 返回识别到的文本；用户取消返回 null；识别失败返回空字符串。
Future<String?> pickQrImageFromDevice(BuildContext context) async {
  String? path;
  try {
    final picked = await FilePicker.pickFiles(type: FileType.image);
    path = picked.isEmpty ? null : picked.first.path;
  } catch (e) {
    if (context.mounted) {
      showAppSnack(context, trf('ui.could_not_read_the_file__arg_0', ['$e']));
    }
    return null;
  }
  if (path == null || !context.mounted) return null;

  return showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _DecodeDialog(path: path!),
  );
}

class _DecodeDialog extends StatefulWidget {
  final String path;

  const _DecodeDialog({required this.path});

  @override
  State<_DecodeDialog> createState() => _DecodeDialogState();
}

class _DecodeDialogState extends State<_DecodeDialog> {
  @override
  void initState() {
    super.initState();
    // 解码本身已经放到独立 isolate，这里只负责等待结果并关闭自己。
    QrDecodeService.decodeFile(widget.path).then((value) {
      if (mounted) Navigator.of(context).pop(value ?? '');
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    return PopScope(
      canPop: false,
      child: Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 64),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 20),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2, color: c.accent),
              ),
              const SizedBox(width: 14),
              Flexible(
                child: Text(
                  tr('share.decoding_image'),
                  style: TextStyle(fontSize: 13.5, color: c.text),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
