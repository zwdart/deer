import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'services/desktop_service.dart';
import 'services/keep_awake_service.dart';
import 'state/chat_controller.dart';
import 'state/chats_view_model.dart';
import 'state/home_view_model.dart';
import 'state/notes_controller.dart';
import 'state/rss_controller.dart';
import 'state/update_view_model.dart';
import 'ui/adaptive.dart';
import 'ui/navigation.dart';
import 'ui/screens/home_screen.dart';
import 'ui/theme.dart';
import 'ui/widgets/desktop_chrome.dart';
import 'ui/widgets/launch_intro.dart';

class DeerApp extends StatefulWidget {
  final ChatController controller;
  final RssController rss;
  final HomeViewModel home;
  final ChatsViewModel chats;
  final DesktopService desktop;

  const DeerApp({
    super.key,
    required this.controller,
    required this.rss,
    required this.home,
    required this.chats,
    required this.desktop,
  });

  @override
  State<DeerApp> createState() => _DeerAppState();
}

class _DeerAppState extends State<DeerApp> with WidgetsBindingObserver {
  bool _foreground = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.controller.onOpenConversation = _openConversation;
    widget.controller.addListener(_syncKeepAwake);
    HardwareKeyboard.instance.addHandler(_onKeyEvent);
    _syncKeepAwake();
  }

  void _openConversation(String convId) {
    final context = deerNavigatorKey.currentContext;
    if (context == null) return;
    openChatScreen(context, convId);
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
      busy: widget.controller.transferActive,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 只有真正在前台才保持常亮；失焦/切后台都按空闲处理。
    final foreground = state == AppLifecycleState.resumed;
    final visible = foreground || state == AppLifecycleState.inactive;
    _foreground = foreground;
    _syncKeepAwake();
    widget.controller.setAppVisible(visible);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_syncKeepAwake);
    HardwareKeyboard.instance.removeHandler(_onKeyEvent);
    KeepAwakeService.instance.release();
    widget.controller.onOpenConversation = null;
    widget.desktop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<ChatController>.value(value: widget.controller),
        ChangeNotifierProvider<RssController>.value(value: widget.rss),
        ChangeNotifierProvider<HomeViewModel>.value(value: widget.home),
        ChangeNotifierProvider<ChatsViewModel>.value(value: widget.chats),
        ChangeNotifierProvider<NotesController>(
          create: (_) => NotesController(widget.controller.paths)..init(),
        ),
        ChangeNotifierProvider<UpdateViewModel>(
          create: (_) => UpdateViewModel(),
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
