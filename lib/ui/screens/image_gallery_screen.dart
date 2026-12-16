import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/i18n.dart';
import '../../core/image_utils.dart';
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

  /// 自己用 Listener 识别横向滑动，而不是依赖 PageView 的拖动：
  /// 页内的 GestureDetector / InteractiveViewer 会赢下手势竞技场，
  /// PageView 根本收不到拖动（鼠标和触摸都一样，桌面端点不动就是这个原因）。
  int? _trackPointer;
  double _dragDx = 0;
  double _dragDy = 0;
  bool _swipeHandled = false;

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

  /// 滑动判定：只跟踪第一根手指 / 鼠标，横向位移超过阈值就翻页。
  /// 放大状态下不翻页，拖动交给 InteractiveViewer 平移图片。
  void _onPointerDown(PointerDownEvent event) {
    if (_trackPointer != null) return;
    _trackPointer = event.pointer;
    _dragDx = 0;
    _dragDy = 0;
    _swipeHandled = false;
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (event.pointer != _trackPointer || _swipeHandled || _zoomed) return;
    _dragDx += event.delta.dx;
    _dragDy += event.delta.dy;
  }

  void _onPointerUp(PointerEvent event) {
    if (event.pointer != _trackPointer) return;
    final dx = _dragDx;
    final dy = _dragDy;
    _trackPointer = null;
    if (_swipeHandled || _zoomed) return;
    // 横向位移要明显大于纵向，避免轻微斜拖就翻页。
    if (dx.abs() < 60 || dx.abs() <= dy.abs()) return;
    _swipeHandled = true;
    _go(dx < 0 ? 1 : -1);
  }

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
        if (!AppPlatform.isMobile)
          AdaptiveSheetAction(
            value: 'saveAs',
            label: tr('image.save_as'),
            icon: Icons.save_alt,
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
      case 'saveAs':
        await _saveAs(url);
      case 'share':
        await _share(url);
      case 'copy':
        await _copyLink(url);
    }
  }

  Future<void> _save(String url) async {
    await _saveWith(url, as: false);
  }

  Future<void> _saveAs(String url) async {
    await _saveWith(url, as: true);
  }

  Future<void> _saveWith(String url, {required bool as}) async {
    final bytes = await _load(url);
    if (!mounted) return;
    if (bytes == null) {
      _snack(tr('image.download_failed'));
      return;
    }
    final result = as
        ? await saveImageBytesAs(bytes, sourceUrl: url)
        : await saveImageBytes(bytes, sourceUrl: url);
    if (!mounted) return;
    if (result == null) {
      _snack(tr('image.save_failed'));
      return;
    }
    // 用户在另存为里点了取消：不提示成功也不提示失败。
    if (result.cancelled) return;
    if (result.target == ImageSaveTarget.gallery) {
      _snack(tr('image.saved_gallery'));
      return;
    }
    _snack(
      trf('image.saved_to_path', [result.path]),
      actionLabel: tr('image.open_folder'),
      onAction: () => _openFolder(result.path),
    );
  }

  /// 用系统文件管理器打开保存位置，方便用户在隐藏的应用数据目录里找到文件。
  Future<void> _openFolder(String filePath) async {
    try {
      await launchUrl(Uri.directory(p.dirname(filePath)));
    } catch (_) {}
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

  void _snack(
    String message, {
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        content: Text(message),
        action: actionLabel == null || onAction == null
            ? null
            : SnackBarAction(label: actionLabel, onPressed: onAction),
      ));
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
              // 翻页由外层 Listener 的横向滑动判定驱动，PageView 本身不接管手势。
              Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: _onPointerDown,
                onPointerMove: _onPointerMove,
                onPointerUp: _onPointerUp,
                onPointerCancel: _onPointerUp,
                child: PageView.builder(
                  controller: _controller,
                  itemCount: _count,
                  physics: const NeverScrollableScrollPhysics(),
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
              ),
              // 桌面端加左右箭头：鼠标拖拽在部分设备上不直观，箭头作为明确入口。
              if (AppPlatform.isDesktop && _count > 1)
                IgnorePointer(
                  ignoring: !_chrome,
                  child: AnimatedOpacity(
                    key: const ValueKey('gallery-arrows'),
                    opacity: _chrome ? 1 : 0,
                    duration: const Duration(milliseconds: 160),
                    child: _DesktopArrows(
                      canPrev: _index > 0,
                      canNext: _index < _count - 1,
                      onPrev: () => _go(-1),
                      onNext: () => _go(1),
                    ),
                  ),
                ),
              // 顶部只有关闭和计数，点一下全隐藏，保持"只有图"的观感。
              IgnorePointer(
                ignoring: !_chrome,
                child: AnimatedOpacity(
                  key: const ValueKey('gallery-top-bar'),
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

class _DesktopArrows extends StatelessWidget {
  final bool canPrev;
  final bool canNext;
  final VoidCallback onPrev;
  final VoidCallback onNext;

  const _DesktopArrows({
    required this.canPrev,
    required this.canNext,
    required this.onPrev,
    required this.onNext,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.only(left: 12),
            child: _ArrowButton(
              icon: Icons.chevron_left,
              tooltip: tr('ui.previous'),
              onPressed: canPrev ? onPrev : null,
            ),
          ),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: Padding(
            padding: const EdgeInsets.only(right: 12),
            child: _ArrowButton(
              icon: Icons.chevron_right,
              tooltip: tr('ui.next'),
              onPressed: canNext ? onNext : null,
            ),
          ),
        ),
      ],
    );
  }
}

class _ArrowButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  const _ArrowButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.black38,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: SizedBox(
            width: 40,
            height: 40,
            child: Icon(
              icon,
              size: 26,
              color: enabled ? Colors.white : Colors.white24,
            ),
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
      // 未放大时用 IgnorePointer 屏蔽 InteractiveViewer 的手势：
      // 它的 scale 手势识别器会赢下竞技场，导致 PageView 永远收不到拖动
      // （鼠标和触摸都一样），翻页就彻底失效了。放大后（双击进入）再打开。
      child: IgnorePointer(
        ignoring: !_zoomed,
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
                // 徽章/logo 的 SVG 不能被位图解码器处理，交给矢量渲染。
                if (isSvgBytes(bytes)) {
                  return SvgPicture.memory(
                    bytes,
                    fit: BoxFit.contain,
                    width: MediaQuery.sizeOf(context).width,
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
      ),
    );
  }
}
