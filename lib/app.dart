import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'nearby/nearby_controller.dart';
import 'services/desktop_service.dart';
import 'services/keep_awake_service.dart';
import 'services/nearby_voice.dart';
import 'state/chat_controller.dart';
import 'state/home_view_model.dart';
import 'state/notes_controller.dart';
import 'state/rss_controller.dart';
import 'state/update_view_model.dart';
import 'ui/adaptive.dart';
import 'ui/navigation.dart';
import 'ui/screens/home_screen.dart';
import 'ui/screens/nearby_share_sheet.dart';
import 'ui/theme.dart';
import 'ui/widgets/desktop_chrome.dart';
import 'ui/widgets/launch_intro.dart';

class DeerApp extends StatefulWidget {
  final ChatController controller;
  final NearbyController nearby;
  final RssController rss;
  final HomeViewModel home;
  final DesktopService desktop;

  const DeerApp({
    super.key,
    required this.controller,
    required this.nearby,
    required this.rss,
    required this.home,
    required this.desktop,
  });

  @override
  State<DeerApp> createState() => _DeerAppState();
}

class _DeerAppState extends State<DeerApp> with WidgetsBindingObserver {
  bool _foreground = true;
  bool _shareTargetsOpen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.nearby.onPresentShareTargets = _openShareTargets;
    widget.controller.addListener(_syncKeepAwake);
    widget.nearby.addListener(_syncKeepAwake);
    HardwareKeyboard.instance.addHandler(_onKeyEvent);
    _syncKeepAwake();
  }

  Future<void> _openShareTargets() async {
    if (_shareTargetsOpen) return;
    final context = deerNavigatorKey.currentContext;
    if (context == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_openShareTargets());
      });
      return;
    }
    _shareTargetsOpen = true;
    try {
      await presentNearbyShareTargets(context, widget.nearby);
    } finally {
      _shareTargetsOpen = false;
    }
  }

  void _popToHome() {
    deerNavigatorKey.currentState?.popUntil((route) => route.isFirst);
  }

  bool _onKeyEvent(KeyEvent event) {
    KeepAwakeService.instance.touch();
    return false;
  }

  void _onPointerActivity() {
    KeepAwakeService.instance.touch();
  }

  void _syncKeepAwake() {
    final settings = widget.controller.settings;
    KeepAwakeService.instance.configure(
      mode: settings.keepAwakeMode,
      idleMinutes: settings.keepAwakeMinutes,
      foreground: _foreground,
      // 旧聊天与近聊传输都保持屏幕常亮，避免大文件传一半熄屏断连。
      busy: widget.controller.transferActive || widget.nearby.transferActive,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 只有真正在前台才保持常亮；失焦/切后台都按空闲处理。
    final foreground = state == AppLifecycleState.resumed;
    _foreground = foreground;
    _syncKeepAwake();
    // 桌面端窗口失焦不等于休眠：PC 不会熄屏断网，TCP 连接依然可用。
    // 若沿用移动端的熄屏策略，会出现「消息能发、状态却是灰色离线」的假象。
    final awake = !shouldSleepForLifecycle(
      state,
      desktop: AppPlatform.isDesktop,
    );
    widget.controller.setAppVisible(awake);
    widget.nearby.setAppForeground(awake);
    // 进程随时可能被系统回收：切后台/退出时把防抖窗口内未落库的消息立即写盘。
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      widget.controller.flushSaves();
      unawaited(widget.nearby.flush());
      unawaited(NearbyVoicePlayer.instance.stop());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_syncKeepAwake);
    widget.nearby.removeListener(_syncKeepAwake);
    HardwareKeyboard.instance.removeHandler(_onKeyEvent);
    KeepAwakeService.instance.release();
    widget.nearby.onPresentShareTargets = null;
    widget.desktop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<ChatController>.value(value: widget.controller),
        ChangeNotifierProvider<NearbyController>.value(value: widget.nearby),
        ChangeNotifierProvider<RssController>.value(value: widget.rss),
        ChangeNotifierProvider<HomeViewModel>.value(value: widget.home),
        ChangeNotifierProvider<NotesController>(
          create: (_) => NotesController(widget.controller.paths)..init(),
        ),
        ChangeNotifierProvider<UpdateViewModel>(
          create: (_) => UpdateViewModel(
            readUpdateBaseUrl: () => widget.rss.settings.updateBaseUrl,
            quitForInstall: AppPlatform.isDesktop
                ? widget.desktop.quit
                : null,
          ),
        ),
      ],
      child: Selector<ChatController, (String, String, String)>(
        selector: (_, controller) => (
          controller.settings.appearance,
          controller.settings.language,
          controller.settings.fontFamily,
        ),
        builder: (context, value, _) {
          final (appearance, _, fontFamily) = value;
          return MaterialApp(
            navigatorKey: deerNavigatorKey,
            title: 'deer',
            debugShowCheckedModeBanner: false,
            theme: buildAppTheme(
              brightness: Brightness.light,
              platform: AppPlatform.targetPlatform,
              fontFamily: fontFamily,
            ),
            darkTheme: buildAppTheme(
              brightness: Brightness.dark,
              platform: AppPlatform.targetPlatform,
              fontFamily: fontFamily,
            ),
            themeMode: switch (appearance) {
              'light' => ThemeMode.light,
              'dark' => ThemeMode.dark,
              _ => ThemeMode.system,
            },
            builder: (context, child) {
              final content = child ?? const SizedBox.shrink();
              // 菜单栏放在 Navigator 之外，聊天、设置等路由入栈后窗口按钮仍然可用。
              final shell = AppPlatform.isDesktop
                  ? DesktopChrome(onHome: _popToHome, child: content)
                  : content;
              // 只在真实输入（点击/滚动/按键）时续期，鼠标悬停不算。
              return Listener(
                behavior: HitTestBehavior.translucent,
                onPointerDown: (_) => _onPointerActivity(),
                onPointerSignal: (_) => _onPointerActivity(),
                child: LaunchIntro(
                  windowShown: AppPlatform.isDesktop
                      ? widget.desktop.windowShown
                      : null,
                  child: shell,
                ),
              );
            },
            home: const HomeScreen(),
          );
        },
      ),
    );
  }
}
