import 'dart:async';

import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

/// 按压缩小的触感容器（复用 Hobo L1 懒分配优化：进 90ms / 出 140ms，只动 transform）。
///
/// - 静止态不分配 [AnimationController] 与 [Ticker]，零空闲控制器开销；
/// - 始终保留同一层 [AnimatedBuilder]（静止态传入 [kAlwaysDismissedAnimation]），
///   首次按压不改变 Widget 树结构；
/// - 在可滚动区域内按下后等待 [inScrollHold] 并在按下期间短生命周期挂载 [ScrollPosition] 监听，
///   松手、移动超 slop 或滚动超 0.5dp 时立刻解绑监听并回弹；
/// - [longPressOnly] 为真时（卡片、正文图片等大块目标）缩放改为**长按才触发**：
///   手指按住 [longPressHold] 不动才缩小，轻触、拖动阅读都不会闪一下缩放。
class PressScale extends StatefulWidget {
  const PressScale({
    super.key,
    this.scale = 0.985,
    this.enabled = true,
    this.holdDelay,
    this.longPressOnly = false,
    required this.child,
  });

  final double scale;
  final bool enabled;

  /// 按下后延迟多久才开始缩放；null 表示自动（见 [longPressOnly] 与本类文档）。
  final Duration? holdDelay;

  /// 只有长按（按住不动）才缩放；卡片与正文图片用这一档，避免拖动阅读时误触缩放。
  final bool longPressOnly;

  static const inScrollHold = Duration(milliseconds: 60);

  /// 长按缩放的触发时长：与系统长按阈值对齐（略大于 500ms 的 kLongPressTimeout）。
  static const longPressHold = Duration(milliseconds: 520);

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

  /// 长按档用系统滑动阈值：按住时手指自然抖动不至于取消，真的拖起来才算滑动。
  double get _slop => widget.longPressOnly ? kTouchSlop : _cancelSlop;

  Duration _delayFor(ScrollPosition? scroll) {
    final explicit = widget.holdDelay;
    if (explicit != null) return explicit;
    if (widget.longPressOnly) return PressScale.longPressHold;
    return scroll == null ? Duration.zero : PressScale.inScrollHold;
  }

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
    if ((event.position - origin).distance > _slop) _release();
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
