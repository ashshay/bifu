import 'dart:async';

import 'package:flutter/foundation.dart';

/// 色相循环的节拍器。
///
/// 每一拍都想换一份新主题——也就是整棵树重建一次。这件事在用户滑动、惯性或者
/// 应用不在前台时发生，轻则掉帧，重则和主题过渡的上一帧快照叠成拖影，所以每拍
/// 先问 [paused]：暂停就跳过这一格，等那一刻过去再接着走，色相本身是连续循环，
/// 少走几格不改变观感，只让「换色」不再撞在滑动上。
///
/// 连续跳过 [maxStalledSteps] 格还没恢复，就认为暂停信号本身卡住了（例如惯性
/// 途中直接退页，滚动结束的通知没送到），先调 [recover] 清掉它，这一拍照常走。
/// 色相宁可偶尔在滑动中换一次，也不能永远停住。
class HueCycleDriver extends ChangeNotifier {
  HueCycleDriver({
    required bool Function() paused,
    VoidCallback? recover,
    this.step = const Duration(milliseconds: 600),
    this.maxStalledSteps = 40,
  }) : _paused = paused,
       _recover = recover;

  final bool Function() _paused;
  final VoidCallback? _recover;

  /// 一拍多久。要明显大于 `ThemeCrossFade` 的 200ms 过渡，否则两次换色会连在
  /// 一起抢同一块画面。
  final Duration step;
  final int maxStalledSteps;

  Timer? _timer;
  int _ticks = 0;
  int _stalled = 0;

  bool get running => _timer != null;

  /// 已经走了多少拍。
  ///
  /// 由持有者换算成色相角度：拍子只在「画面安静」时前进，所以用户一滑动，色相
  /// 就停在原地，滚完再从同一个角度接着走——不会因为滑了几秒而突然跳掉一大段。
  int get ticks => _ticks;

  /// 当前连续跳过了几格。
  @visibleForTesting
  int get stalledSteps => _stalled;

  void start() {
    if (_timer != null) return;
    _stalled = 0;
    _timer = Timer.periodic(step, (_) => _tick());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _stalled = 0;
  }

  void _tick() {
    if (_paused()) {
      _stalled++;
      if (_stalled < maxStalledSteps) return;
      _recover?.call();
    }
    _stalled = 0;
    _ticks++;
    notifyListeners();
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}
