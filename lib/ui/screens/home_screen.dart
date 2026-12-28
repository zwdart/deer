import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/i18n.dart';
import '../../state/chat_controller.dart';
import '../../state/home_view_model.dart';
import '../adaptive.dart';
import '../dialogs/dialogs.dart';
import '../navigation.dart';
import '../theme.dart';
import '../widgets/avatar.dart';
import '../widgets/common.dart';
import 'profile_screen.dart';
import 'recommended_feeds_screen.dart';
import 'rss_screen.dart';
import 'starred_screen.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  /// 主 tab 只放阅读相关页面；订阅管理、消息与设置都收在「我的」。
  static const _pages = [
    RssScreen(),
    RecommendedFeedsScreen(),
    StarredScreen(),
    ProfileScreen(),
  ];

  static List<_NavItem> _items() => [
    _NavItem(
      Icons.newspaper_outlined,
      Icons.newspaper,
      L10n.instance.tr('rss.news'),
    ),
    _NavItem(
      Icons.explore_outlined,
      Icons.explore,
      L10n.instance.tr('rss.discover'),
    ),
    _NavItem(
      Icons.star_border,
      Icons.star,
      L10n.instance.tr('rss.saved'),
    ),
    _NavItem(
      Icons.person_outline,
      Icons.person,
      L10n.instance.tr('ui.mine'),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final home = context.watch<HomeViewModel>();
    // 语言切换后标签需要立即重算，HomeScreen 本身不会随 MaterialApp 重建。
    return ListenableBuilder(
      listenable: L10n.instance,
      builder: (context, _) {
        final items = _items();
        final body = _ShortcutHost(
          home: home,
          child: AppPlatform.isDesktop
              ? _DesktopShell(home: home, items: items)
              : _MobileShell(home: home, items: items, pages: _pages),
        );
        return _ToastHost(
          child: _ToolsRouteHost(home: home, child: body),
        );
      },
    );
  }
}

class _NavItem {
  final IconData icon;
  final IconData selectedIcon;
  final String label;

  const _NavItem(this.icon, this.selectedIcon, this.label);
}

class _MobileShell extends StatelessWidget {
  final HomeViewModel home;
  final List<_NavItem> items;
  final List<Widget> pages;

  const _MobileShell({
    required this.home,
    required this.items,
    required this.pages,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(index: home.index, children: pages),
      bottomNavigationBar: AppPlatform.isIOS
          ? CupertinoTabBar(
              currentIndex: home.index,
              onTap: home.select,
              activeColor: appColors(context).accent,
              items: [
                for (final item in items)
                  BottomNavigationBarItem(
                    icon: Icon(item.icon),
                    activeIcon: Icon(item.selectedIcon),
                    label: item.label,
                  ),
              ],
            )
          : NavigationBar(
              selectedIndex: home.index,
              onDestinationSelected: home.select,
              destinations: [
                for (final item in items)
                  NavigationDestination(
                    icon: Icon(item.icon),
                    selectedIcon: Icon(item.selectedIcon),
                    label: item.label,
                  ),
              ],
            ),
    );
  }
}

class _DesktopShell extends StatelessWidget {
  final HomeViewModel home;
  final List<_NavItem> items;

  const _DesktopShell({required this.home, required this.items});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Row(
        children: [
          _SideRail(home: home, items: items),
          Container(width: 1, color: appColors(context).border),
          Expanded(
            child: IndexedStack(index: home.index, children: HomeScreen._pages),
          ),
        ],
      ),
    );
  }
}

class _SideRail extends StatelessWidget {
  final HomeViewModel home;
  final List<_NavItem> items;

  const _SideRail({required this.home, required this.items});

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    final chat = context.watch<ChatController>();
    return Container(
      width: 210,
      color: c.sidebar,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 14, 12, 10),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
              child: Row(
                children: [
                  PeerAvatar(
                    name: chat.profile.name,
                    avatar: chat.profile.avatar,
                    size: 38,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          chat.profile.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        // 只让副标题这一行作为近聊快传入口，头像与昵称保持个人身份语义。
                        InkWell(
                          borderRadius: BorderRadius.circular(4),
                          onTap: home.openNearby,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 2,
                              vertical: 1,
                            ),
                            child: Text(
                              L10n.instance.tr('nearby.title'),
                              style: TextStyle(fontSize: 11, color: c.muted),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const Divider(),
          for (var i = 0; i < items.length; i++)
            _RailButton(
              item: items[i],
              selected: home.index == i,
              badge: 0,
              onTap: () => home.select(i),
            ),
          const Spacer(),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 6, 18, 12),
            child: Text(
              chat.localIps.isEmpty ? 'deer' : 'deer · ${chat.localIps.first}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 10.5, color: c.faint),
            ),
          ),
        ],
      ),
    );
  }
}

class _RailButton extends StatelessWidget {
  final _NavItem item;
  final bool selected;
  final int badge;
  final VoidCallback onTap;

  const _RailButton({
    required this.item,
    required this.selected,
    required this.badge,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          decoration: BoxDecoration(
            color: selected ? c.accent.withValues(alpha: 0.12) : null,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              Icon(
                selected ? item.selectedIcon : item.icon,
                size: 19,
                color: selected ? c.accent : c.muted,
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Text(
                  item.label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected ? c.accent : c.text,
                  ),
                ),
              ),
              if (badge > 0) UnreadBadge(count: badge, muted: false),
            ],
          ),
        ),
      ),
    );
  }
}

class _ShortcutHost extends StatelessWidget {
  final HomeViewModel home;
  final Widget child;

  const _ShortcutHost({required this.home, required this.child});

  @override
  Widget build(BuildContext context) {
    return Focus(
      autofocus: true,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyF, control: true):
              home.openNearby,
          const SingleActivator(LogicalKeyboardKey.keyF, meta: true):
              home.openNearby,
          const SingleActivator(LogicalKeyboardKey.comma, control: true):
              home.openSettings,
          const SingleActivator(LogicalKeyboardKey.comma, meta: true):
              home.openSettings,
          const SingleActivator(LogicalKeyboardKey.digit1, control: true): () =>
              home.select(0),
          const SingleActivator(LogicalKeyboardKey.digit1, meta: true): () =>
              home.select(0),
          const SingleActivator(LogicalKeyboardKey.digit2, control: true): () =>
              home.select(1),
          const SingleActivator(LogicalKeyboardKey.digit2, meta: true): () =>
              home.select(1),
          const SingleActivator(LogicalKeyboardKey.digit3, control: true): () =>
              home.select(2),
          const SingleActivator(LogicalKeyboardKey.digit3, meta: true): () =>
              home.select(2),
          const SingleActivator(LogicalKeyboardKey.digit4, control: true): () =>
              home.select(3),
          const SingleActivator(LogicalKeyboardKey.digit4, meta: true): () =>
              home.select(3),
        },
        child: child,
      ),
    );
  }
}

/// 托盘、菜单栏、快捷键这些拿不到 BuildContext 的入口统一发信号，
/// 由这里入栈工具页，避免它们占用主导航。
class _ToolsRouteHost extends StatefulWidget {
  final HomeViewModel home;
  final Widget child;

  const _ToolsRouteHost({required this.home, required this.child});

  @override
  State<_ToolsRouteHost> createState() => _ToolsRouteHostState();
}

class _ToolsRouteHostState extends State<_ToolsRouteHost> {
  bool _settingsOpen = false;
  bool _nearbyOpen = false;
  bool _shareOpen = false;

  @override
  void initState() {
    super.initState();
    widget.home.settingsRequests.addListener(_pushSettings);
    widget.home.nearbyRequests.addListener(_pushNearby);
    widget.home.shareRequests.addListener(_pushShare);
  }

  @override
  void dispose() {
    widget.home.settingsRequests.removeListener(_pushSettings);
    widget.home.nearbyRequests.removeListener(_pushNearby);
    widget.home.shareRequests.removeListener(_pushShare);
    super.dispose();
  }

  Future<void> _pushSettings() async {
    if (_settingsOpen || !mounted) return;
    _settingsOpen = true;
    await openSettingsScreen(context);
    if (!mounted) return;
    _settingsOpen = false;
  }

  Future<void> _pushNearby() async {
    if (_nearbyOpen || !mounted) return;
    _nearbyOpen = true;
    await openNearbyScreen(context);
    if (!mounted) return;
    _nearbyOpen = false;
  }

  Future<void> _pushShare() async {
    if (_shareOpen || !mounted) return;
    _shareOpen = true;
    await openShareScreen(context);
    if (!mounted) return;
    _shareOpen = false;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _ToastHost extends StatefulWidget {
  final Widget child;

  const _ToastHost({required this.child});

  @override
  State<_ToastHost> createState() => _ToastHostState();
}

class _ToastHostState extends State<_ToastHost> {
  ChatController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = context.read<ChatController>();
    if (!identical(controller, _controller)) {
      _controller?.toastNotifier.removeListener(_onToast);
      _controller = controller;
      controller.toastNotifier.addListener(_onToast);
    }
  }

  void _onToast() {
    final message = _controller?.toastNotifier.value;
    if (message == null || message.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      showAppSnack(context, message);
    });
  }

  @override
  void dispose() {
    _controller?.toastNotifier.removeListener(_onToast);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
