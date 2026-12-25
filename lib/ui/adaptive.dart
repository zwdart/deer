import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/i18n.dart';
import 'theme.dart';

/// 生命周期变化后是否应让网络进入休眠。
/// 桌面端窗口失焦（hidden/inactive）不算休眠：PC 不会熄屏断网，
/// 若强行休眠会出现「TCP 连接还在、消息能发，但状态显示灰色离线」的假象。
bool shouldSleepForLifecycle(AppLifecycleState state, {required bool desktop}) {
  if (desktop) {
    return state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached;
  }
  return state != AppLifecycleState.resumed &&
      state != AppLifecycleState.inactive;
}

class AppPlatform {
  static bool get isIOS => !kIsWeb && Platform.isIOS;
  static bool get isAndroid => !kIsWeb && Platform.isAndroid;
  static bool get isMacOS => !kIsWeb && Platform.isMacOS;
  static bool get isWindows => !kIsWeb && Platform.isWindows;
  static bool get isLinux => !kIsWeb && Platform.isLinux;
  static bool get isDesktop => isMacOS || isWindows || isLinux;
  static bool get isMobile => isIOS || isAndroid;
  static bool get usesCupertino => isIOS || isMacOS;

  static TargetPlatform get targetPlatform {
    if (isIOS) return TargetPlatform.iOS;
    if (isAndroid) return TargetPlatform.android;
    if (isMacOS) return TargetPlatform.macOS;
    if (isWindows) return TargetPlatform.windows;
    return TargetPlatform.linux;
  }
}

PageRoute<T> adaptivePageRoute<T>(Widget page) {
  if (AppPlatform.usesCupertino) {
    return CupertinoPageRoute<T>(builder: (_) => page);
  }
  return MaterialPageRoute<T>(builder: (_) => page);
}

IconData get adaptiveBackIcon =>
    AppPlatform.usesCupertino ? CupertinoIcons.back : Icons.arrow_back;

class DeerAppBar extends StatelessWidget implements PreferredSizeWidget {
  final Widget? title;
  final Widget? titleWidget;
  final List<Widget>? actions;
  final Widget? leading;
  final bool automaticallyImplyLeading;
  final PreferredSizeWidget? bottom;
  final Color? backgroundColor;
  final double? toolbarHeight;
  final double? titleSpacing;

  const DeerAppBar({
    super.key,
    this.title,
    this.titleWidget,
    this.actions,
    this.leading,
    this.automaticallyImplyLeading = true,
    this.bottom,
    this.backgroundColor,
    this.toolbarHeight,
    this.titleSpacing,
  });

  @override
  Size get preferredSize {
    final height =
        toolbarHeight ?? (AppPlatform.usesCupertino ? 48 : kToolbarHeight);
    return Size.fromHeight(height + (bottom?.preferredSize.height ?? 0));
  }

  @override
  Widget build(BuildContext context) {
    final cupertino = AppPlatform.usesCupertino;
    return AppBar(
      title: titleWidget ?? title,
      actions: actions,
      leading: leading,
      automaticallyImplyLeading: automaticallyImplyLeading,
      centerTitle: cupertino,
      toolbarHeight: toolbarHeight ?? (cupertino ? 48 : null),
      elevation: 0,
      scrolledUnderElevation: 0,
      backgroundColor: backgroundColor,
      bottom: bottom,
      titleSpacing: titleSpacing,
      leadingWidth: cupertino ? 44 : null,
      iconTheme: IconThemeData(
        size: 20,
        color: Theme.of(context).appBarTheme.foregroundColor,
      ),
    );
  }
}

class AdaptiveSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool>? onChanged;

  const AdaptiveSwitch({super.key, required this.value, this.onChanged});

  @override
  Widget build(BuildContext context) {
    if (AppPlatform.usesCupertino) {
      return Transform.scale(
        scale: 0.86,
        child: CupertinoSwitch(
          value: value,
          onChanged: onChanged,
          activeTrackColor: appColors(context).accent,
        ),
      );
    }
    return _CompactSwitch(value: value, onChanged: onChanged);
  }
}

/// 36×21 轨道 + 16 圆点的紧凑开关；外圈留出 44×30 的点击区域。
class _CompactSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool>? onChanged;

  const _CompactSwitch({required this.value, this.onChanged});

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    final enabled = onChanged != null;
    return Semantics(
      toggled: value,
      enabled: enabled,
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: enabled ? () => onChanged!(!value) : null,
          child: SizedBox(
            width: 44,
            height: 30,
            child: Center(
              child: Opacity(
                opacity: enabled ? 1 : 0.45,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOutCubic,
                  width: 36,
                  height: 21,
                  padding: const EdgeInsets.all(2.5),
                  decoration: BoxDecoration(
                    color: value ? c.accent : c.faint.withValues(alpha: 0.32),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: AnimatedAlign(
                    duration: const Duration(milliseconds: 160),
                    curve: Curves.easeOutCubic,
                    alignment: value
                        ? Alignment.centerRight
                        : Alignment.centerLeft,
                    child: Container(
                      width: 16,
                      height: 16,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.18),
                            blurRadius: 3,
                            offset: const Offset(0, 1),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class AdaptiveSegment {
  final String value;
  final String label;

  const AdaptiveSegment(this.value, this.label);
}

class AdaptiveSegmentedControl extends StatelessWidget {
  final List<AdaptiveSegment> segments;
  final String selected;
  final ValueChanged<String> onChanged;

  const AdaptiveSegmentedControl({
    super.key,
    required this.segments,
    required this.selected,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    if (AppPlatform.usesCupertino) {
      return CupertinoSlidingSegmentedControl<String>(
        groupValue: selected,
        onValueChanged: (value) {
          if (value != null) onChanged(value);
        },
        children: {
          for (final segment in segments)
            segment.value: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Text(
                segment.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12.5),
              ),
            ),
        },
      );
    }
    final c = appColors(context);
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: c.background,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: c.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final segment in segments)
            _SegmentChip(
              label: segment.label,
              selected: segment.value == selected,
              onTap: () => onChanged(segment.value),
            ),
        ],
      ),
    );
  }
}

/// 胶囊分段：选中填充强调色，未选中透明，悬停给极淡的强调色底。
class _SegmentChip extends StatefulWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _SegmentChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  State<_SegmentChip> createState() => _SegmentChipState();
}

class _SegmentChipState extends State<_SegmentChip> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final c = appColors(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOut,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: widget.selected
                ? c.accent
                : _hovered
                ? c.accent.withValues(alpha: 0.08)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          child: AnimatedDefaultTextStyle(
            duration: const Duration(milliseconds: 140),
            style: TextStyle(
              fontSize: 12,
              fontWeight: widget.selected ? FontWeight.w600 : FontWeight.w500,
              color: widget.selected ? c.onAccent : c.muted,
            ),
            child: Text(widget.label, maxLines: 1),
          ),
        ),
      ),
    );
  }
}

class AdaptiveSheetAction<T> {
  final T value;
  final String label;
  final IconData? icon;
  final bool destructive;

  /// 可选分组标题。连续相同 [section] 的选项归为一组，只在首项前显示标题。
  final String? section;

  const AdaptiveSheetAction({
    required this.value,
    required this.label,
    this.icon,
    this.destructive = false,
    this.section,
  });
}

bool _startsSection<T>(List<AdaptiveSheetAction<T>> actions, int index) {
  final section = actions[index].section;
  if (section == null) return false;
  return index == 0 || actions[index - 1].section != section;
}

Widget _sectionHeader(
  BuildContext context,
  String label, {
  bool cupertino = false,
}) {
  if (cupertino) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: CupertinoColors.systemGrey,
        ),
      ),
    );
  }
  final c = appColors(context);
  return Padding(
    padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
    child: Text(
      label,
      style: TextStyle(
        fontSize: 11.5,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.4,
        color: c.muted,
      ),
    ),
  );
}

Future<T?> showAdaptiveActionSheet<T>(
  BuildContext context, {
  String? title,
  String? message,
  required List<AdaptiveSheetAction<T>> actions,
  String? cancel,
}) {
  final cancelLabel = cancel ?? L10n.instance.tr('ui.cancel');
  if (AppPlatform.usesCupertino) {
    return showCupertinoModalPopup<T>(
      context: context,
      builder: (context) {
        return CupertinoActionSheet(
          title: title == null ? null : Text(title),
          message: message == null ? null : Text(message),
          actions: [
            for (var i = 0; i < actions.length; i++) ...[
              if (_startsSection(actions, i))
                _sectionHeader(context, actions[i].section!, cupertino: true),
              CupertinoActionSheetAction(
                isDestructiveAction: actions[i].destructive,
                onPressed: () => Navigator.pop(context, actions[i].value),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (actions[i].icon != null) ...[
                      Icon(actions[i].icon, size: 18),
                      const SizedBox(width: 8),
                    ],
                    Text(actions[i].label),
                  ],
                ),
              ),
            ],
          ],
          cancelButton: CupertinoActionSheetAction(
            onPressed: () => Navigator.pop(context),
            child: Text(cancelLabel),
          ),
        );
      },
    );
  }
  if (AppPlatform.isDesktop) {
    return showDialog<T>(
      context: context,
      builder: (dialogContext) {
        final c = appColors(dialogContext);
        final rows = <Widget>[
          for (var i = 0; i < actions.length; i++) ...[
            if (_startsSection(actions, i))
              _sectionHeader(dialogContext, actions[i].section!),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialogContext, actions[i].value),
              child: Row(
                children: [
                  if (actions[i].icon != null) ...[
                    Icon(
                      actions[i].icon,
                      size: 19,
                      color: actions[i].destructive ? c.danger : c.muted,
                    ),
                    const SizedBox(width: 12),
                  ],
                  Text(
                    actions[i].label,
                    style: TextStyle(
                      color: actions[i].destructive ? c.danger : null,
                    ),
                  ),
                ],
              ),
            ),
          ],
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(cancelLabel, style: TextStyle(color: c.faint)),
          ),
        ];
        return SimpleDialog(
          title: title == null
              ? null
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(title),
                    if (message != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        message,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w400,
                          color: c.muted,
                        ),
                      ),
                    ],
                  ],
                ),
          // 选项或分组较多时限制高度并内部滚动，避免小窗口溢出。
          children: actions.length > 6 || actions.any((a) => a.section != null)
              ? [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 520),
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: rows,
                      ),
                    ),
                  ),
                ]
              : rows,
        );
      },
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) {
      final c = appColors(context);
      final rows = <Widget>[
        if (title != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        for (var i = 0; i < actions.length; i++) ...[
          if (_startsSection(actions, i))
            _sectionHeader(context, actions[i].section!),
          ListTile(
            leading: actions[i].icon == null ? null : Icon(actions[i].icon),
            title: Text(
              actions[i].label,
              style: actions[i].destructive ? TextStyle(color: c.danger) : null,
            ),
            onTap: () => Navigator.pop(context, actions[i].value),
          ),
        ],
      ];
      return ConstrainedBox(
        // 最大到屏幕 85% 高度，超过则内部滚动，不会被键盘或状态栏裁掉
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.85,
        ),
        child: ListView.separated(
          shrinkWrap: true,
          padding: EdgeInsets.zero,
          itemCount: rows.length,
          separatorBuilder: (_, _) => const Divider(height: 1, thickness: 1),
          itemBuilder: (context, index) => rows[index],
        ),
      );
    },
  );
}
