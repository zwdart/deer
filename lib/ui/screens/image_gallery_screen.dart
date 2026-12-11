import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/i18n.dart';
import '../../services/image_store.dart';
import '../adaptive.dart';

/// 图片字节加载器，测试里可替换成内存数据，避免真的走网络。
typedef ImageBytesLoader = Future<Uint8List?> Function(String url);

/// 打开全屏看图：只有图和计数，点一下切换是否显示顶部操作条。
Future<void> openImageGallery(
  BuildContext context, {
  required List<String> urls,
  int initialIndex = 0,
  String? title,
}) {
  if (urls.isEmpty) return Future.value();
  return Navigator.of(
    context,
  ).push(adaptivePageRoute<void>(ImageGalleryScreen(
    urls: urls,
    initialIndex: initialIndex,
    title: title,
  )));
}

class ImageGalleryScreen extends StatefulWidget {
  final List<String> urls;
  final int initialIndex;

  /// 只作为分享时的附文，不在界面上显示，保持全屏干净。
  final String? title;

  /// 测试注入；为空时走 [loadImageBytes]（离线仓库 → 缓存 → 网络）。
  final ImageBytesLoader? loader;

  const ImageGalleryScreen({
    super.key,
    required this.urls,
    this.initialIndex = 0,
    this.title,
    this.loader,
  });

  @override
  State<ImageGalleryScreen> createState() => _ImageGalleryScreenState();
}

class _ImageGalleryScreenState extends State<ImageGalleryScreen> {
  late final PageController _controller;
  late int _index;

  /// 当前页放大后要把翻页手势让给拖动图片，否则一拖就翻页。
  bool _zoomed = false;
  bool _chrome = true;

  /// 同一张图可能被查看、保存、分享多次，字节只取一次。
  final Map<String, Uint8List> _bytes = {};

  int get _count => widget.urls.length;

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex.clamp(0, widget.urls.length - 1);
    _controller = PageController(initialPage: _index);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<Uint8List?> _load(String url) async {
    final cached = _bytes[url];
    if (cached != null) return cached;
    final bytes = await (widget.loader ?? loadImageBytes)(url);
    if (bytes != null && mounted) _bytes[url] = bytes;
    return bytes;
  }

  void _go(int delta) {
    final target = (_index + delta).clamp(0, _count - 1);
    if (target == _index) return;
    _controller.animateToPage(
      target,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  void _toggleChrome() => setState(() => _chrome = !_chrome);

  Future<void> _showActions() async {
    final url = widget.urls[_index];
    final action = await showAdaptiveActionSheet<String>(
      context,
      actions: [
        AdaptiveSheetAction(
          value: 'save',
          label: AppPlatform.isMobile
              ? tr('image.save_to_gallery')
              : tr('image.save_image'),
          icon: Icons.download_outlined,
        ),
        AdaptiveSheetAction(
          value: 'share',
          label: tr('image.share_image'),
          icon: Icons.share_outlined,
        ),
        AdaptiveSheetAction(
          value: 'copy',
          label: tr('ui.copy_link'),
          icon: Icons.link,
        ),
      ],
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'save':
        await _save(url);
      case 'share':
        await _share(url);
      case 'copy':
        await _copyLink(url);
    }
  }

  Future<void> _save(String url) async {
    final bytes = await _load(url);
    if (!mounted) return;
    if (bytes == null) {
      _snack(tr('image.download_failed'));
      return;
    }
    final result = await saveImageBytes(bytes, sourceUrl: url);
    if (!mounted) return;
    if (result == null) {
      _snack(tr('image.save_failed'));
      return;
    }
    _snack(
      result.target == ImageSaveTarget.gallery
          ? tr('image.saved_gallery')
          : trf('image.saved_to_path', [result.path]),
    );
  }

  Future<void> _share(String url) async {
    final bytes = await _load(url);
    if (!mounted) return;
    if (bytes == null) {
      _snack(tr('image.download_failed'));
      return;
    }
    try {
      final dir = await getTemporaryDirectory();
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final file = File(
        p.join(dir.path, 'deer_share_$stamp${guessImageExt(url)}'),
      );
      await file.writeAsBytes(bytes);
      await SharePlus.instance.share(
        ShareParams(files: [XFile(file.path)], text: widget.title),
      );
    } catch (_) {
      // 桌面端没有可用的分享目标时，退化成复制链接，至少能贴到别处。
      await _copyLink(url, message: tr('image.share_failed_link_copied'));
    }
  }

  Future<void> _copyLink(String url, {String? message}) async {
    await Clipboard.setData(ClipboardData(text: url));
    if (!mounted) return;
    _snack(message ?? tr('ui.copied'));
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).maybePop(),
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _go(-1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => _go(1),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            children: [
              PageView.builder(
                controller: _controller,
                itemCount: _count,
                physics: _zoomed
                    ? const NeverScrollableScrollPhysics()
                    : const PageScrollPhysics(),
                onPageChanged: (value) => setState(() {
                  _index = value;
                  _zoomed = false;
                }),
                itemBuilder: (context, index) => _GalleryPage(
                  url: widget.urls[index],
                  loader: _load,
                  onTap: _toggleChrome,
                  onLongPress: _showActions,
                  onZoomChanged: (value) {
                    if (_zoomed != value) setState(() => _zoomed = value);
                  },
                ),
              ),
              // 顶部只有关闭和计数，点一下全隐藏，保持"只有图"的观感。
              IgnorePointer(
                ignoring: !_chrome,
                child: AnimatedOpacity(
                  opacity: _chrome ? 1 : 0,
                  duration: const Duration(milliseconds: 160),
                  child: _TopBar(
                    count: _count,
                    index: _index,
                    onClose: () => Navigator.of(context).maybePop(),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  final int count;
  final int index;
  final VoidCallback onClose;

  const _TopBar({
    required this.count,
    required this.index,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
        // 高度固定成一条，不铺满屏幕，否则会盖住整页、连图片都点不到。
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Tooltip(
              message: tr('system.close'),
              child: GestureDetector(
                onTap: onClose,
                child: Container(
                  width: 36,
                  height: 36,
                  decoration: const BoxDecoration(
                    color: Colors.black38,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.close,
                    size: 19,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
            Expanded(
              // heightFactor 让 Expanded 里的 Center 只占子控件高度，
              // 否则 Center 会撑满整个可用高度，把下面整页图都挡住。
              child: Center(
                heightFactor: 1,
                child: count > 1
                    ? Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black38,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '${index + 1} / $count',
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: Colors.white,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ),
            // 与左侧关闭按钮等宽，保证计数居中。
            const SizedBox(width: 36),
          ],
        ),
      ),
    );
  }
}

class _GalleryPage extends StatefulWidget {
  final String url;
  final ImageBytesLoader loader;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final ValueChanged<bool> onZoomChanged;

  const _GalleryPage({
    required this.url,
    required this.loader,
    required this.onTap,
    required this.onLongPress,
    required this.onZoomChanged,
  });

  @override
  State<_GalleryPage> createState() => _GalleryPageState();
}

class _GalleryPageState extends State<_GalleryPage> {
  final TransformationController _transform = TransformationController();
  late Future<Uint8List?> _bytes;
  Offset? _doubleTapAt;
  bool _zoomed = false;

  @override
  void initState() {
    super.initState();
    _bytes = widget.loader(widget.url);
    _transform.addListener(_onTransform);
  }

  @override
  void dispose() {
    _transform
      ..removeListener(_onTransform)
      ..dispose();
    super.dispose();
  }

  void _onTransform() {
    final zoomed = _transform.value.getMaxScaleOnAxis() > 1.02;
    if (zoomed == _zoomed) return;
    setState(() => _zoomed = zoomed);
    widget.onZoomChanged(zoomed);
  }

  /// 双击在 1x 与 2x 之间切换，缩放锚点落在双击位置，
  /// 平移量限制在 (1-s)×边长内，放大后画面始终铺满视口不留黑边。
  void _toggleZoom() {
    if (_transform.value.getMaxScaleOnAxis() > 1.02) {
      _transform.value = Matrix4.identity();
      return;
    }
    final point = _doubleTapAt ?? Offset.zero;
    const scale = 2.0;
    _transform.value = Matrix4.identity()
      ..translateByDouble(point.dx * (1 - scale), point.dy * (1 - scale), 0, 1)
      ..scaleByDouble(scale, scale, scale, 1);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      onDoubleTapDown: (details) => _doubleTapAt = details.localPosition,
      onDoubleTap: _toggleZoom,
      child: InteractiveViewer(
        transformationController: _transform,
        minScale: 1,
        maxScale: 4,
        // 未放大时把水平拖动让给 PageView 翻页，放大后才允许拖动图片。
        panEnabled: _zoomed,
        child: Center(
          child: FutureBuilder<Uint8List?>(
            future: _bytes,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white38,
                  ),
                );
              }
              final bytes = snapshot.data;
              if (bytes == null) {
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.broken_image_outlined,
                      size: 34,
                      color: Colors.white30,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      tr('image.download_failed'),
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: Colors.white54,
                      ),
                    ),
                  ],
                );
              }
              return Image.memory(
                bytes,
                fit: BoxFit.contain,
                gaplessPlayback: true,
                // 手机上的超长图按 2048 宽解码，避免原图直接吃光内存。
                cacheWidth: 2048,
              );
            },
          ),
        ),
      ),
    );
  }
}
