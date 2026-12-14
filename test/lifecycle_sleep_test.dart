import 'package:deer/ui/adaptive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('生命周期休眠判定', () {
    test('桌面端窗口失焦不休眠，避免连接还在却显示灰色离线', () {
      for (final state in [
        AppLifecycleState.resumed,
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
      ]) {
        expect(
          shouldSleepForLifecycle(state, desktop: true),
          isFalse,
          reason: '$state 时桌面端 TCP 连接依然可用，不应标记为休眠',
        );
      }
      expect(
        shouldSleepForLifecycle(AppLifecycleState.paused, desktop: true),
        isTrue,
      );
      expect(
        shouldSleepForLifecycle(AppLifecycleState.detached, desktop: true),
        isTrue,
      );
    });

    test('移动端保持熄屏休眠策略', () {
      expect(
        shouldSleepForLifecycle(AppLifecycleState.resumed, desktop: false),
        isFalse,
      );
      expect(
        shouldSleepForLifecycle(AppLifecycleState.inactive, desktop: false),
        isFalse,
      );
      expect(
        shouldSleepForLifecycle(AppLifecycleState.hidden, desktop: false),
        isTrue,
      );
      expect(
        shouldSleepForLifecycle(AppLifecycleState.paused, desktop: false),
        isTrue,
      );
      expect(
        shouldSleepForLifecycle(AppLifecycleState.detached, desktop: false),
        isTrue,
      );
    });
  });
}
