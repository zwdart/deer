import 'package:flutter/foundation.dart';

/// 主 tab 面向普通读者：资讯 / 发现 / 收藏 / 我的。
/// 订阅管理、消息、文件共享、设置等收在「我的」页按需入栈，不占主 tab。
class HomeViewModel extends ChangeNotifier {
  int _index = 0;

  /// 设置页需要 BuildContext，托盘、菜单栏和快捷键只有这个 ViewModel，用计数信号让外壳负责入栈。
  final ValueNotifier<int> settingsRequests = ValueNotifier<int>(0);

  /// 近聊快传页请求（原消息页与发现设备合并后的入口）。
  final ValueNotifier<int> nearbyRequests = ValueNotifier<int>(0);
  final ValueNotifier<int> shareRequests = ValueNotifier<int>(0);

  /// 旧「消息/设备」页面仍保留代码但不再从界面进入，保留字段仅为了编译兼容。
  final ValueNotifier<int> commRequests = ValueNotifier<int>(0);
  final ValueNotifier<int> commSegment = ValueNotifier<int>(0);

  /// 进入收藏（tab 2）时通知页面刷新星标列表。
  final ValueNotifier<int> savedRequests = ValueNotifier<int>(0);

  int get index => _index;

  void select(int value) {
    if (value < 0 || value > 3) return;
    if (value == 2) savedRequests.value++;
    if (value == _index) return;
    _index = value;
    notifyListeners();
  }

  void openSettings() => settingsRequests.value++;

  void openNearby() => nearbyRequests.value++;

  void openChats() {
    commSegment.value = 0;
    commRequests.value++;
  }

  void openDevices() {
    commSegment.value = 1;
    commRequests.value++;
  }

  void openShare() => shareRequests.value++;

  void openNews() => select(0);

  @override
  void dispose() {
    settingsRequests.dispose();
    nearbyRequests.dispose();
    shareRequests.dispose();
    commRequests.dispose();
    commSegment.dispose();
    savedRequests.dispose();
    super.dispose();
  }
}
