import 'package:flutter/foundation.dart';

/// 顶栏/底栏滚动隐藏、双击首页刷新与发现页重击展开搜索框的联动控制器。
class ChromeController extends ChangeNotifier {
  bool _hidden = false;
  int _homeTopRequests = 0;
  int _homeRefreshCount = 0;
  int _discoverSearchRequests = 0;

  bool get hidden => _hidden;

  /// 单击已选中「首页」格的累加计数：列表不在顶部时平滑回顶，已在顶部时刷新。
  int get homeTopRequests => _homeTopRequests;

  int get homeRefreshCount => _homeRefreshCount;

  /// 在发现页再次点击「发现」格的累加计数：展开并聚焦搜索框。
  int get discoverSearchRequests => _discoverSearchRequests;

  void setHidden(bool value) {
    if (_hidden == value) return;
    _hidden = value;
    notifyListeners();
  }

  void requestHomeTop() {
    _homeTopRequests++;
    notifyListeners();
  }

  void requestHomeRefresh() {
    _homeRefreshCount++;
    notifyListeners();
  }

  void requestDiscoverSearch() {
    _discoverSearchRequests++;
    notifyListeners();
  }
}
