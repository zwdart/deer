import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/i18n.dart';
import '../../core/models.dart';
import '../../state/chat_controller.dart';
import '../../state/chats_view_model.dart';
import '../../state/home_view_model.dart';
import '../adaptive.dart';
import '../theme.dart';
import 'avatar.dart';

/// 桌面端窗口外壳：顶部菜单栏常驻在所有页面之上。
/// macOS 保留系统标题栏和红绿灯；Windows、Linux 的无边框窗口由菜单栏
/// 右侧按钮接管最小化/最大化/关闭，并在四边叠加缩放热区。
class DesktopChrome extends StatefulWidget {
  final Widget child;

  /// 菜单里的导航入口先回首页再执行，避免压在聊天、设置等路由上。
  final VoidCallback onHome;

  const DesktopChrome({
    super.key,
    required this.child,
    required this.onHome,
  });

  @override
  State<DesktopChrome> createState() => _DesktopChromeState();
}

class _DesktopChromeState extends State<DesktopChrome> {
  late final OverlayEntry _entry = OverlayEntry(builder: _buildChrome);

  @override
  void didUpdateWidget(DesktopChrome oldWidget) {
    super.didUpdateWidget(oldWidget);
    _entry.markNeedsBuild();
  }

  @override
  void dispose() {
    _entry
      ..remove()
      ..dispose();
    super.dispose();
  }

  Widget _buildChrome(BuildContext context) {
    return Column(
      children: [
        _DesktopMenuBar(onHome: widget.onHome),
        Expanded(child: widget.child),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    // 菜单栏位于 Navigator 之外，菜单弹层需要外层 Overlay 才能盖住整个窗口。
    final overlay = Overlay(initialEntries: [_entry]);
    if (AppPlatform.isMacOS) return overlay;
    return _ResizeFrame(child: overlay);
  }
}

class _DesktopMenuBar extends StatelessWidget {
  final VoidCallback onHome;

  const _DesktopMenuBar({required this.onHome});

  void _jumpToHome(VoidCallback action) {
    onHome();
    action();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: L10n.instance,
      builder: (context, _) {
        final c = appColors(context);
        final chat = context.watch<ChatController>();
        final home = context.read<HomeViewModel>();
        final chats = context.read<ChatsViewModel>();
        // 菜单按钮默认最小高度 48，会把 34px 的标题栏撑破，这里收窄。
        final buttonStyle = ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(Size(0, 34)),
          maximumSize: const WidgetStatePropertyAll(Size.infinite),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 10),
          ),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          textStyle: const WidgetStatePropertyAll(TextStyle(fontSize: 12.5)),
        );
        final content = Row(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(
                'deer',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: c.accent,
                ),
              ),
            ),
            MenuBar(
              style: MenuStyle(
                backgroundColor: WidgetStatePropertyAll(c.sidebar),
                elevation: const WidgetStatePropertyAll(0),
                padding: const WidgetStatePropertyAll(EdgeInsets.zero),
              ),
              children: [
                SubmenuButton(
                  style: buttonStyle,
                  menuChildren: [
                    MenuItemButton(
                      onPressed: () => _jumpToHome(() {
                        home.openChats();
                        chats.toggleSearch();
                      }),
                      child: Text(L10n.instance.tr('chat.search_chats_ctrl_f')),
                    ),
                    MenuItemButton(
                      onPressed: () => _jumpToHome(home.openSettings),
                      child: Text(L10n.instance.tr('settings.settings_ctrl')),
                    ),
                  ],
                  child: Text(L10n.instance.tr('ui.files')),
                ),
                SubmenuButton(
                  style: buttonStyle,
                  menuChildren: [
                    MenuItemButton(
                      onPressed: () => _jumpToHome(home.openDevices),
                      child: Text(L10n.instance.tr('device.discover')),
                    ),
                    MenuItemButton(
                      onPressed: () => _jumpToHome(home.openShare),
                      child: Text(L10n.instance.tr('share.file_sharing')),
                    ),
                  ],
                  child: Text(L10n.instance.tr('chat.chats')),
                ),
                SubmenuButton(
                  style: buttonStyle,
                  menuChildren: [
                    for (final presence in presenceOptions)
                      MenuItemButton(
                        onPressed: () => chat.setStatus(presence),
                        child: Row(
                          children: [
                            StatusDot(status: presence, size: 8),
                            const SizedBox(width: 8),
                            Text(L10n.instance.tr(presenceLabelKey(presence))),
                          ],
                        ),
                      ),
                  ],
                  child: Text(L10n.instance.tr('ui.status')),
                ),
                SubmenuButton(
                  style: buttonStyle,
                  menuChildren: [
                    MenuItemButton(
                      onPressed: () => _jumpToHome(home.openSettings),
                      child: Text(L10n.instance.tr('system.about_deer')),
                    ),
                  ],
                  child: Text(L10n.instance.tr('system.help')),
                ),
              ],
            ),
            const Spacer(),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Text(
                chat.ready
                    ? L10n.instance.tr('device.lan_direct')
                    : L10n.instance.tr('ui.starting'),
                style: TextStyle(fontSize: 11, color: c.faint),
              ),
            ),
          ],
        );
        if (AppPlatform.isMacOS) {
          return Material(
            color: c.sidebar,
            child: SizedBox(height: 34, child: content),
          );
        }
        // 按钮放在拖拽区之外，避免拖动手势和按钮点击互相抢占。
        return Material(
          color: c.sidebar,
          child: SizedBox(
            height: 34,
            child: Row(
              children: [
                Expanded(child: _DragToMoveArea(child: content)),
                const _WindowControls(),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// window_manager 自带的 DragToMoveArea 挂了 onDoubleTap，会把菜单按钮的单击
/// 拖进双击手势竞技场，点菜单有明显延迟；这里用指针时间戳自己识别双击。
class _DragToMoveArea extends StatefulWidget {
  final Widget child;

  const _DragToMoveArea({required this.child});

  @override
  State<_DragToMoveArea> createState() => _DragToMoveAreaState();
}

class _DragToMoveAreaState extends State<_DragToMoveArea> {
  DateTime? _lastDownAt;
  Offset? _lastDownPosition;

  void _handlePointerDown(PointerDownEvent event) {
    final now = DateTime.now();
    final lastAt = _lastDownAt;
    final lastPosition = _lastDownPosition;
    _lastDownAt = now;
    _lastDownPosition = event.position;
    if (lastAt == null || lastPosition == null) return;
    if (now.difference(lastAt) < kDoubleTapTimeout &&
        (event.position - lastPosition).distance < kDoubleTapSlop) {
      _lastDownAt = null;
      _lastDownPosition = null;
      _toggleMaximize();
    }
  }

  Future<void> _toggleMaximize() async {
    if (await windowManager.isMaximized()) {
      await windowManager.unmaximize();
    } else {
      await windowManager.maximize();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: _handlePointerDown,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onPanStart: (_) => windowManager.startDragging(),
        child: widget.child,
      ),
    );
  }
}

/// 无边框窗口的边沿拖拽缩放热区，最大化时禁用；
/// 同时在窗口最外圈画 1px 描边，避免窗口和桌面/其它应用糊在一起。
class _ResizeFrame extends StatefulWidget {
  final Widget child;

  const _ResizeFrame({required this.child});

  @override
  State<_ResizeFrame> createState() => _ResizeFrameState();
}

class _ResizeFrameState extends State<_ResizeFrame> with WindowListener {
  bool _maximized = false;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    windowManager.isMaximized().then((value) {
      if (mounted) setState(() => _maximized = value);
    });
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowMaximize() {
    if (mounted) setState(() => _maximized = true);
  }

  @override
  void onWindowUnmaximize() {
    if (mounted) setState(() => _maximized = false);
  }

  /// 与 Windows 11 DWM 的窗口圆角保持一致（8 逻辑像素）。
  static const double _cornerRadius = 8;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final content = CustomPaint(
      // 最大化后窗口已经贴满屏幕，再画圆角和边线会像屏幕边缘的瑕疵，直接关掉。
      foregroundPainter: _maximized
          ? null
          : _WindowBorderPainter(
              line: dark
                  ? Colors.white.withValues(alpha: 0.14)
                  : Colors.black.withValues(alpha: 0.14),
              radius: _cornerRadius,
            ),
      child: widget.child,
    );
    // Windows 11 由 DWM 直接按系统圆角裁剪整个窗口（含 Flutter 层）；
    // Linux 没有系统级圆角，只能在 Flutter 里裁剪，圆角外的像素靠
    // runner 里设置透明窗口背景透出桌面。
    final clipCorners = !_maximized && !AppPlatform.isWindows;
    return DragToResizeArea(
      resizeEdgeSize: 6,
      enableResizeEdges: _maximized ? const [] : null,
      child: clipCorners
          ? ClipRRect(
              borderRadius:
                  const BorderRadius.all(Radius.circular(_cornerRadius)),
              child: content,
            )
          : content,
    );
  }
}

/// 整窗外框：与圆角裁剪同曲率的 1px 描边。
class _WindowBorderPainter extends CustomPainter {
  final Color line;
  final double radius;

  const _WindowBorderPainter({required this.line, required this.radius});

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rrect = RRect.fromRectAndRadius(
      (Offset.zero & size).deflate(0.5),
      Radius.circular(radius),
    );
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = line,
    );
  }

  @override
  bool shouldRepaint(_WindowBorderPainter old) =>
      old.line != line || old.radius != radius;
}

class _WindowControls extends StatefulWidget {
  const _WindowControls();

  @override
  State<_WindowControls> createState() => _WindowControlsState();
}

class _WindowControlsState extends State<_WindowControls> with WindowListener {
  bool _maximized = false;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    windowManager.isMaximized().then((value) {
      if (mounted) setState(() => _maximized = value);
    });
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowMaximize() {
    if (mounted) setState(() => _maximized = true);
  }

  @override
  void onWindowUnmaximize() {
    if (mounted) setState(() => _maximized = false);
  }

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _WindowButton(
          icon: Icons.remove,
          color: c.muted,
          hoverColor: c.text.withValues(alpha: 0.07),
          onTap: windowManager.minimize,
        ),
        _WindowButton(
          icon: _maximized ? Icons.filter_none : Icons.crop_square,
          color: c.muted,
          hoverColor: c.text.withValues(alpha: 0.07),
          onTap: () {
            if (_maximized) {
              windowManager.unmaximize();
            } else {
              windowManager.maximize();
            }
          },
        ),
        _WindowButton(
          icon: Icons.close,
          color: c.muted,
          hoverColor: c.danger,
          hoverIconColor: Colors.white,
          onTap: windowManager.close,
        ),
      ],
    );
  }
}

class _WindowButton extends StatefulWidget {
  final IconData icon;
  final Color color;
  final Color hoverColor;
  final Color? hoverIconColor;
  final VoidCallback onTap;

  const _WindowButton({
    required this.icon,
    required this.color,
    required this.hoverColor,
    this.hoverIconColor,
    required this.onTap,
  });

  @override
  State<_WindowButton> createState() => _WindowButtonState();
}

class _WindowButtonState extends State<_WindowButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          width: 46,
          height: 34,
          alignment: Alignment.center,
          color: _hover ? widget.hoverColor : Colors.transparent,
          child: Icon(
            widget.icon,
            size: 15,
            color:
                _hover ? (widget.hoverIconColor ?? widget.color) : widget.color,
          ),
        ),
      ),
    );
  }
}
