import 'package:deer/nearby/nearby_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('传输速率统计：采样间隔足够才更新，并平滑抖动', () {
    final meter = NearbyTransferMeter(at: DateTime(2026, 1, 1, 10));
    expect(meter.bytesPerSecond, isNull);

    // 间隔不足 200ms 的更新被忽略。
    meter.update(1000, DateTime(2026, 1, 1, 10, 0, 0, 100));
    expect(meter.bytesPerSecond, isNull);

    // 200ms 传输 20KB -> 约 100KB/s。
    meter.update(20480, DateTime(2026, 1, 1, 10, 0, 0, 250));
    final first = meter.bytesPerSecond!;
    expect(first, closeTo(20480 * 1000 / 250, 0.001));

    // 下一个采样按 0.7/0.3 平滑。
    meter.update(40960, DateTime(2026, 1, 1, 10, 0, 0, 500));
    final instant = 20480 * 1000 / 250;
    expect(meter.bytesPerSecond!, closeTo(first * 0.7 + instant * 0.3, 0.001));
  });

  test('传输速率统计：字节回退时重置，时长与速度格式化', () {
    final meter = NearbyTransferMeter(at: DateTime(2026, 1, 1, 10));
    meter.update(20480, DateTime(2026, 1, 1, 10, 0, 0, 250));
    expect(meter.bytesPerSecond, isNotNull);

    // 重试导致字节回退时清空速度，等待重新采样。
    meter.update(0, DateTime(2026, 1, 1, 10, 0, 0, 500));
    expect(meter.bytesPerSecond, isNull);

    expect(formatTransferSpeed(1536), '1.5 KB/s');
    expect(formatTransferDuration(const Duration(seconds: 75)), '01:15');
    expect(formatTransferDuration(const Duration(seconds: 3661)), '01:01:01');
  });
}
