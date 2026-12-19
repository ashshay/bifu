import 'package:flutter/widgets.dart';

/// 根级「现在有没有人在滚动」。
///
/// 色相循环每走一格都要换一份 ThemeData，那是一整棵树重建 + 全屏重绘；落在
/// 用户拖动或惯性里就是掉帧，而叠在上面的主题过渡快照更会拖出残影。所以循环
/// 每一拍先问一下 [isScrolling]，在滚动期间按兵不动，滚完再接着走。
///
/// 计数而不是布尔：一次滑动可能同时有内外两层滚动（例如页内横滑嵌在列表里），
/// 谁先结束都不该把另一层当成「已经停了」。
class ScrollActivityGate {
  int _active = 0;

  bool get isScrolling => _active > 0;

  int get activeScrolls => _active;

  void begin() => _active++;

  void end() {
    if (_active > 0) _active--;
  }

  /// 事件丢了时的兜底（例如惯性途中直接退页，滚动结束的通知不会再送到）：
  /// 直接归零，免得色相永远停住。
  void reset() => _active = 0;
}

/// 把子树里的滚动开始/结束汇总进 [gate]。
///
/// 挂在 Navigator 之上，所有页面的 Scrollable 都会把通知冒泡到这里；返回
/// false，通知照旧继续往上走，不影响别的监听者。
class ScrollActivityListener extends StatelessWidget {
  const ScrollActivityListener({
    super.key,
    required this.gate,
    required this.child,
  });

  final ScrollActivityGate gate;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification is ScrollStartNotification) {
          gate.begin();
        } else if (notification is ScrollEndNotification) {
          gate.end();
        }
        return false;
      },
      child: child,
    );
  }
}
