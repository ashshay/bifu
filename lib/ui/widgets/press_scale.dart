import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

/// 按下即缩小的触感容器（复用 Hobo L1 懒分配优化：进 90ms / 出 140ms，只动 transform）。
///
/// - 静止态不分配 [AnimationController] 与 [Ticker]，零空闲控制器开销；
/// - 始终保留同一层 [AnimatedBuilder]（静止态传入 [kAlwaysDismissedAnimation]），
///   首次按压不改变 Widget 树结构；
/// - 在可滚动区域内按下后等待 [inScrollHold] 并在按下期间短生命周期挂载 [ScrollPosition] 监听，
///   松手、移动超 [_cancelSlop] 或滚动超 0.5dp 时立刻解绑监听并回弹。
class PressScale extends StatefulWidget {
  const PressScale({
    super.key,
    this.scale = 0.985,
    this.enabled = true,
    this.holdDelay,
    required this.child,
  });

  final double scale;
  final bool enabled;

  /// 按下后延迟多久才开始缩放；null 表示自动（在可滚动区域内使用 [inScrollHold]，其余场景立即缩放）。
  final Duration? holdDelay;

  static const inScrollHold = Duration(milliseconds: 60);

  final Widget child;

  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale>
    with SingleTickerProviderStateMixin {
  static const _down = Duration(milliseconds: 90);
  static const _up = Duration(milliseconds: 140);
  static const _cancelSlop = 10.0;

  /// 懒创建：列表内数十张静止卡片与按钮无需提前分配 Ticker 与 AnimationController。
  AnimationController? _press;
  CurvedAnimation? _curve;

  int? _pointer;
  Offset? _origin;
  Timer? _hold;
  ScrollPosition? _scroll;
  double _pixels = 0;
  double _downPixels = 0;

  AnimationController _ensureController() {
    final existing = _press;
    if (existing != null) return existing;
    final controller = AnimationController(
      vsync: this,
      duration: _down,
      reverseDuration: _up,
    );
    _press = controller;
    _curve = CurvedAnimation(parent: controller, curve: Curves.easeOutCubic);
    if (mounted) setState(() {});
    return controller;
  }

  void _attachScroll(ScrollPosition? scroll) {
    if (identical(_scroll, scroll)) return;
    _scroll?.removeListener(_onScroll);
    _scroll = scroll;
    _pixels = scroll?.pixels ?? 0;
    scroll?.addListener(_onScroll);
  }

  void _detachScroll() {
    _scroll?.removeListener(_onScroll);
    _scroll = null;
  }

  @override
  void dispose() {
    _hold?.cancel();
    _detachScroll();
    _curve?.dispose();
    _press?.dispose();
    super.dispose();
  }

  bool get _active => widget.enabled && !context.disableAnimations;

  Duration _delayFor(ScrollPosition? scroll) =>
      widget.holdDelay ??
      (scroll == null ? Duration.zero : PressScale.inScrollHold);

  void _onScroll() {
    final pixels = _scroll?.pixels ?? 0;
    if ((pixels - _pixels).abs() <= 0.5) return;
    _pixels = pixels;
    _release();
  }

  bool get _scrolledSinceDown {
    final scroll = _scroll;
    return scroll != null && (scroll.pixels - _downPixels).abs() > 0.5;
  }

  void _onDown(PointerDownEvent event) {
    if (!_active || _pointer != null) return;
    final scroll = Scrollable.maybeOf(context)?.position;
    _pointer = event.pointer;
    _origin = event.position;
    _downPixels = scroll?.pixels ?? 0;
    _attachScroll(scroll);
    final delay = _delayFor(scroll);
    if (delay <= Duration.zero) {
      _ensureController().forward();
      return;
    }
    _hold = Timer(delay, () {
      _hold = null;
      if (!mounted || _pointer == null || _scrolledSinceDown) return;
      _ensureController().forward();
    });
  }

  void _onMove(PointerMoveEvent event) {
    if (event.pointer != _pointer) return;
    final origin = _origin;
    if (origin == null) return;
    if ((event.position - origin).distance > _cancelSlop) _release();
  }

  void _release() {
    _hold?.cancel();
    _hold = null;
    _detachScroll();
    final pressed = _pointer != null;
    _pointer = null;
    _origin = null;
    if (pressed) _press?.reverse();
  }

  @override
  Widget build(BuildContext context) {
    final curve = _curve;
    return Listener(
      onPointerDown: _onDown,
      onPointerMove: _onMove,
      onPointerUp: (_) => _release(),
      onPointerCancel: (_) => _release(),
      child: AnimatedBuilder(
        animation: curve ?? kAlwaysDismissedAnimation,
        builder: (context, child) {
          final value = curve?.value ?? 0.0;
          return Transform.scale(
            scale: 1 - (1 - widget.scale) * value,
            child: child,
          );
        },
        child: widget.child,
      ),
    );
  }
}
