import 'package:flutter/foundation.dart';

class HomeViewModel extends ChangeNotifier {
  /// 主导航顺序：资讯（主功能）→ 推荐订阅 → 消息 → 文件共享。
  /// 侧栏和菜单「查看」共用这套索引；页面切换不绑数字快捷键，避免冲突。
  static const int tabNews = 0;
  static const int tabRecommended = 1;
  static const int tabChats = 2;
  static const int tabShare = 3;

  int _index = tabNews;

  /// 设置页需要 BuildContext，托盘和快捷键只有这个 ViewModel，用计数信号让外壳负责入栈。
  final ValueNotifier<int> settingsRequests = ValueNotifier<int>(0);

  /// 关于弹框同理：菜单在 Navigator 之外，用计数信号让主页弹出。
  final ValueNotifier<int> aboutRequests = ValueNotifier<int>(0);

  /// 「消息」页面内部的子页：0 = 会话，1 = 设备。
  final ValueNotifier<int> commSegment = ValueNotifier<int>(0);

  int get index => _index;

  void select(int value) {
    if (value == _index) return;
    _index = value;
    notifyListeners();
  }

  void openSettings() => settingsRequests.value++;

  void openAbout() => aboutRequests.value++;

  void openChats() {
    commSegment.value = 0;
    select(tabChats);
  }

  void openDevices() {
    commSegment.value = 1;
    select(tabChats);
  }

  void openShare() => select(tabShare);

  void openNews() => select(tabNews);

  @override
  void dispose() {
    settingsRequests.dispose();
    aboutRequests.dispose();
    commSegment.dispose();
    super.dispose();
  }
}
