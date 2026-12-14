// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:hotkey_manager/hotkey_manager.dart';
import 'package:tray_manager/legacy.dart' as tray;
import 'package:window_manager/window_manager.dart';

import '../core/i18n.dart';
import '../core/models.dart';
import '../state/chat_controller.dart';
import '../state/home_view_model.dart';
import '../ui/adaptive.dart';
import '../ui/navigation.dart';

class DesktopService with WindowListener, tray.TrayListener {
  final ChatController controller;
  final HomeViewModel home;

  bool _started = false;
  bool _quitting = false;
  HotKey? _showHotKey;
  int _lastUnread = -1;
  Presence? _lastStatus;

  /// 窗口第一次真正显示后置为 true，启动动效以此为准开始时间轴。
  /// 窗口隐藏时 Flutter 仍在出帧但间隔不稳定，动效在看不见的窗口里
  /// 会被一次性跳到结尾，等窗口出现时只剩主界面。
  final ValueNotifier<bool> windowShown = ValueNotifier<bool>(false);

  DesktopService({required this.controller, required this.home});

  static bool get supported => AppPlatform.isDesktop;

  Future<void> init() async {
    if (!supported || _started) return;
    _started = true;
    await windowManager.ensureInitialized();
    final options = WindowOptions(
      // 侧栏 210 + 分隔线 1 + 信息流最大宽度 780 ≈ 991，取 1010 留一点余量，
      // 保证窗口打开时信息流刚好铺满内容区，两侧不会空出大片背景。
      size: const Size(1010, 780),
      minimumSize: const Size(900, 620),
      center: true,
      title: 'deer',
      // macOS 保留原生标题栏和红绿灯；Windows/Linux 用 Flutter 自绘菜单栏，
      // 最小化/最大化/关闭按钮在菜单栏右侧。
      titleBarStyle: AppPlatform.isMacOS
          ? TitleBarStyle.normal
          : TitleBarStyle.hidden,
    );
    // 先不显示窗口：等 Flutter 渲染完首帧再显示，启动动效才能从第一帧开始。
    await windowManager.waitUntilReadyToShow(options);
    await windowManager.setPreventClose(true);
    windowManager.addListener(this);
    controller.addListener(_onControllerChanged);
    await _setupTray();
    await _setupHotKey();
    _showAfterFirstFrame();
  }

  /// Windows 冷启动时如果先显示窗口，界面会先白屏一秒左右，
  /// 启动动效在不可见期间就播完了。这里等首帧渲染后再显示窗口；
  /// 极端情况下（隐藏窗口不产帧）用超时兜底，避免窗口一直不出来。
  void _showAfterFirstFrame() {
    var shown = false;
    void showOnce() {
      if (shown || _quitting) return;
      shown = true;
      showWindow();
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => showOnce());
    Timer(const Duration(milliseconds: 800), showOnce);
  }

  Future<void> _setupTray() async {
    try {
      if (!tray.trayManager.isSupported) return;
      await tray.trayManager.setIcon('assets/icon.png', iconSize: 18);
      await tray.trayManager.setToolTip('deer');
      tray.trayManager.addListener(this);
      _lastStatus = controller.profile.status;
      await refreshMenu();
    } catch (_) {}
  }

  Future<void> _setupHotKey() async {
    try {
      final modifier = Platform.isMacOS
          ? HotKeyModifier.meta
          : HotKeyModifier.control;
      _showHotKey = HotKey(
        key: PhysicalKeyboardKey.keyD,
        modifiers: [modifier, HotKeyModifier.shift],
        scope: HotKeyScope.system,
      );
      await hotKeyManager.register(
        _showHotKey!,
        keyDownHandler: (_) => showWindow(),
      );
    } catch (_) {
      _showHotKey = null;
    }
  }

  void _onControllerChanged() {
    final unread = controller.totalUnread;
    if (unread != _lastUnread) {
      _lastUnread = unread;
      final label = unread > 0 ? 'deer · $unread' : 'deer';
      tray.trayManager.setToolTip(label);
      tray.trayManager.setTitle(
        Platform.isMacOS && unread > 0 ? '$unread' : '',
      );
    }
    // 状态是原生菜单的勾选项，必须重建菜单才会跟着应用内切换。
    final status = controller.profile.status;
    if (status != _lastStatus) {
      _lastStatus = status;
      // 重建原生菜单不能发生在菜单项自己的回调栈里，否则会阻塞面板。
      Timer.run(refreshMenu);
    }
  }

  /// 托盘入口和顶部菜单一致：先退回到主框架，再切页或发信号。
  void _jumpToHome(VoidCallback action) {
    deerNavigatorKey.currentState?.popUntil((route) => route.isFirst);
    action();
    // 菜单项回调还停在原生菜单的调用栈里，窗口操作延后一拍更安全。
    Timer.run(showWindow);
  }

  Future<void> refreshMenu() async {
    if (!supported) return;
    final menu = tray.Menu(
      items: [
        tray.MenuItem(
          key: 'open',
          label: L10n.instance.tr('ui.open_deer'),
          onClick: (_) => showWindow(),
        ),
        tray.MenuItem(
          key: 'news',
          label: L10n.instance.tr('rss.news'),
          onClick: (_) => _jumpToHome(() => home.select(0)),
        ),
        tray.MenuItem(
          key: 'discover',
          label: L10n.instance.tr('rss.discover'),
          onClick: (_) => _jumpToHome(() => home.select(1)),
        ),
        tray.MenuItem(
          key: 'chats',
          label: L10n.instance.tr('chat.messages_2'),
          onClick: (_) => _jumpToHome(home.openChats),
        ),
        tray.MenuItem(
          key: 'devices',
          label: L10n.instance.tr('device.discover'),
          onClick: (_) => _jumpToHome(home.openDevices),
        ),
        tray.MenuItem(
          key: 'share',
          label: L10n.instance.tr('share.file_sharing'),
          onClick: (_) => _jumpToHome(home.openShare),
        ),
        tray.MenuItem(
          key: 'settings',
          label: L10n.instance.tr('settings.settings'),
          onClick: (_) => _jumpToHome(home.openSettings),
        ),
        tray.MenuItem.separator(),
        tray.MenuItem.submenu(
          key: 'status',
          label: L10n.instance.tr('ui.status'),
          submenu: tray.Menu(
            items: [
              for (final presence in presenceOptions)
                tray.MenuItem(
                  key: 'status_${presence.name}',
                  label: L10n.instance.tr(presenceLabelKey(presence)),
                  checked: controller.profile.status == presence,
                  onClick: (_) => controller.setStatus(presence),
                ),
            ],
          ),
        ),
        tray.MenuItem.separator(),
        tray.MenuItem(
          key: 'quit',
          label: L10n.instance.tr('system.quit'),
          onClick: (_) => quit(),
        ),
      ],
    );
    try {
      await tray.trayManager.setContextMenu(menu);
    } catch (_) {}
  }

  Future<void> showWindow() async {
    if (!supported) return;
    await windowManager.show();
    await windowManager.focus();
    windowShown.value = true;
    controller.setAppVisible(true);
  }

  Future<void> hideWindow() async {
    if (!supported) return;
    await windowManager.hide();
    controller.setAppVisible(false);
  }

  Future<void> toggleWindow() async {
    if (await windowManager.isVisible()) {
      await hideWindow();
    } else {
      await showWindow();
    }
  }

  Future<void> quit() async {
    if (_quitting) return;
    _quitting = true;
    try {
      await controller.shutdown();
    } catch (_) {}
    try {
      await HotKeyManager.instance.unregisterAll();
    } catch (_) {}
    try {
      tray.trayManager.removeListener(this);
      await tray.trayManager.destroy();
    } catch (_) {}
    windowManager.removeListener(this);
    try {
      await windowManager.setPreventClose(false);
      await windowManager.destroy();
    } catch (_) {
      exit(0);
    }
  }

  Future<void> dispose() async {
    controller.removeListener(_onControllerChanged);
    windowManager.removeListener(this);
    tray.trayManager.removeListener(this);
    await HotKeyManager.instance.unregisterAll();
    windowShown.dispose();
  }

  @override
  void onWindowClose() {
    if (controller.settings.closeToTray) {
      hideWindow();
    } else {
      quit();
    }
  }

  @override
  void onWindowFocus() => controller.setAppVisible(true);

  @override
  void onWindowBlur() {
    // 窗口失焦不等于熄屏：PC 不会断网，TCP 连接依然可用。
    // 若在这里标休眠，会出现「消息能发、状态却灰色离线」的假象。
    // 真正需要休眠的是 hideWindow()（最小化到托盘）。
  }

  @override
  void onTrayIconMouseDown() {
    // 单击托盘在显示/隐藏之间切换，和桌面应用的常见行为保持一致。
    // 托盘事件回调里直接调用窗口插件容易和原生事件循环互相等待，延后一拍。
    Timer.run(toggleWindow);
  }

  @override
  void onTrayIconRightMouseDown() {
    // Linux 上面板自己会弹出导出的菜单，再手动弹一次会出现双菜单并卡住。
    if (Platform.isLinux) return;
    tray.trayManager.popUpContextMenu();
  }
}
