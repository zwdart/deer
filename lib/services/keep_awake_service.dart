import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../core/settings.dart';

/// 纯判定：给定模式、前台状态、任务占用和空闲时长，是否应保持屏幕常亮。
bool keepAwakeWanted({
  required KeepAwakeMode mode,
  required bool foreground,
  required bool busy,
  required bool leased,
  required Duration idle,
  required Duration limit,
}) {
  if (!foreground || mode == KeepAwakeMode.off) return false;
  if (mode == KeepAwakeMode.always) return true;
  if (busy || leased) return true;
  return idle < limit;
}

/// 按策略持有 wakelock：
/// - 关闭：永不持有；
/// - 智能：最近有操作、或有任务占用（传输/页面租约）时持有，空闲超时自动释放；
/// - 常亮：前台期间一直持有。
///
/// 重复调用不会重复触发平台通道，平台异常会被吞掉，不影响界面。
class KeepAwakeService {
  KeepAwakeService._();

  static final KeepAwakeService instance = KeepAwakeService._();

  bool? _applied;
  KeepAwakeMode _mode = KeepAwakeMode.off;
  Duration _idleLimit = const Duration(minutes: 10);
  bool _foreground = false;
  bool _busy = false;
  DateTime _lastActivity = DateTime.now();
  Timer? _timer;
  final Set<String> _leases = {};

  bool get supported => !kIsWeb;

  /// 当前是否持有 wakelock（测试和调试用）。
  bool get active => _applied == true;

  void configure({
    required KeepAwakeMode mode,
    required int idleMinutes,
    required bool foreground,
    required bool busy,
  }) {
    final wasForeground = _foreground;
    final modeChanged = mode != _mode;
    _mode = mode;
    if (idleMinutes > 0) _idleLimit = Duration(minutes: idleMinutes);
    _foreground = foreground;
    _busy = busy;
    // 回到前台或切换模式视作一次操作，重新开始空闲计时。
    if ((foreground && !wasForeground) || modeChanged) {
      _lastActivity = DateTime.now();
    }
    _apply();
  }

  /// 记录一次真实输入：按键、点击、滚轮或触摸。
  void touch() {
    _lastActivity = DateTime.now();
    if (_mode == KeepAwakeMode.always) return;
    _apply();
  }

  /// 页面级租约：页面打开期间即使没有操作也保持常亮。
  void holdLease(String reason) {
    if (_leases.add(reason)) _apply();
  }

  void releaseLease(String reason) {
    if (_leases.remove(reason)) _apply();
  }

  /// 应用退出时彻底释放。
  void release() {
    _timer?.cancel();
    _timer = null;
    _leases.clear();
    _mode = KeepAwakeMode.off;
    _foreground = false;
    _busy = false;
    _setEnabled(false);
  }

  void _apply() {
    _timer?.cancel();
    _timer = null;

    final idle = DateTime.now().difference(_lastActivity);
    final leased = _leases.isNotEmpty;
    final wanted = keepAwakeWanted(
      mode: _mode,
      foreground: _foreground,
      busy: _busy,
      leased: leased,
      idle: idle,
      limit: _idleLimit,
    );
    _setEnabled(wanted);
    if (wanted &&
        _mode == KeepAwakeMode.smart &&
        !_busy &&
        !leased &&
        _foreground) {
      final remaining = _idleLimit - idle;
      _timer = Timer(remaining.isNegative ? Duration.zero : remaining, _apply);
    }
  }

  Future<void> _setEnabled(bool enable) async {
    if (_applied == enable) return;
    _applied = enable;
    try {
      await WakelockPlus.toggle(enable: enable);
    } catch (_) {
      _applied = null;
    }
  }
}
