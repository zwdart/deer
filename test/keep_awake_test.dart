import 'package:deer/core/settings.dart';
import 'package:deer/services/keep_awake_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('keepAwakeWanted', () {
    const limit = Duration(minutes: 10);

    bool wanted({
      KeepAwakeMode mode = KeepAwakeMode.smart,
      bool foreground = true,
      bool busy = false,
      bool leased = false,
      Duration idle = Duration.zero,
    }) {
      return keepAwakeWanted(
        mode: mode,
        foreground: foreground,
        busy: busy,
        leased: leased,
        idle: idle,
        limit: limit,
      );
    }

    test('关闭模式下始终不常亮', () {
      expect(wanted(mode: KeepAwakeMode.off), isFalse);
      expect(wanted(mode: KeepAwakeMode.off, busy: true, leased: true), isFalse);
    });

    test('后台时始终不常亮', () {
      expect(wanted(foreground: false), isFalse);
      expect(
        wanted(mode: KeepAwakeMode.always, foreground: false),
        isFalse,
      );
    });

    test('常亮模式在前台一直持有', () {
      expect(wanted(mode: KeepAwakeMode.always, idle: limit * 2), isTrue);
    });

    test('智能模式按空闲时长释放', () {
      expect(wanted(idle: const Duration(minutes: 5)), isTrue);
      expect(wanted(idle: limit), isFalse);
      expect(wanted(idle: limit * 2), isFalse);
    });

    test('传输或页面租约期间即使空闲也保持', () {
      expect(wanted(idle: limit * 2, busy: true), isTrue);
      expect(wanted(idle: limit * 2, leased: true), isTrue);
    });
  });

  group('Settings keepAwake 迁移', () {
    test('旧布尔值 true/false 迁移为智能/关闭', () {
      final on = Settings.fromJson({'keepAwake': true}, Settings());
      expect(on.keepAwakeMode, KeepAwakeMode.smart);
      expect(on.keepAwakeMinutes, 10);

      final off = Settings.fromJson({'keepAwake': false}, Settings());
      expect(off.keepAwakeMode, KeepAwakeMode.off);
    });

    test('新模式与空闲时长可以持久化', () {
      final s = Settings.fromJson(
        {'keepAwakeMode': 'always', 'keepAwakeMinutes': 30},
        Settings(),
      );
      expect(s.keepAwakeMode, KeepAwakeMode.always);
      expect(s.keepAwakeMinutes, 30);

      final round = Settings.fromJson(s.toJson(), Settings());
      expect(round.keepAwakeMode, KeepAwakeMode.always);
      expect(round.keepAwakeMinutes, 30);
    });

    test('非法值回落到默认智能 10 分钟', () {
      final s = Settings.fromJson(
        {'keepAwakeMode': 'sometimes', 'keepAwakeMinutes': 7},
        Settings(),
      );
      expect(s.keepAwakeMode, KeepAwakeMode.smart);
      expect(s.keepAwakeMinutes, 10);
    });

    test('默认值不再是整夜常亮', () {
      final s = Settings();
      expect(s.keepAwakeMode, KeepAwakeMode.smart);
      expect(s.keepAwakeMinutes, 10);
    });
  });
}
