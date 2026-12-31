import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import 'common.dart';

/// 非线性分段胶囊滑块在任意瞬时位置 / 形变下的纯函数几何结果。
///
/// 独立抽取便于单元测试验证：
/// - 中间项切换时保留真实欠阻尼弹性过冲；
/// - 两端项触壁过冲自动转为弹性压墙形变，滑块绝不越出外框裁切。
@immutable
class CapsulePillGeometry {
  const CapsulePillGeometry({
    required this.left,
    required this.top,
    required this.width,
    required this.height,
  });

  final double left;
  final double top;
  final double width;
  final double height;

  Rect get rect => Rect.fromLTWH(left, top, width, height);

  static CapsulePillGeometry compute({
    required double position,
    required double stretch,
    required double pressBoost,
    required int count,
    required double trackWidth,
    required double trackHeight,
  }) {
    if (count <= 0 || trackWidth <= 0 || trackHeight <= 0) {
      return const CapsulePillGeometry(left: 0, top: 0, width: 0, height: 0);
    }
    final slotWidth = trackWidth / count;
    final maxPos = math.max(0.0, (count - 1).toDouble());

    // 边界过冲转为柔和的弹性压墙压缩，既保留撞壁回弹手感又绝不越界裁切。
    final double clampedPos;
    final double wallCompression;
    final bool atLeftWall;
    final bool atRightWall;
    if (position < 0) {
      clampedPos = 0;
      wallCompression = _rubberBand(-position, 0.16);
      atLeftWall = true;
      atRightWall = false;
    } else if (position > maxPos) {
      clampedPos = maxPos;
      wallCompression = _rubberBand(position - maxPos, 0.16);
      atLeftWall = false;
      atRightWall = true;
    } else {
      clampedPos = position;
      wallCompression = 0;
      atLeftWall = false;
      atRightWall = false;
    }

    // 速度拉伸（水平拉长 + 垂直微压），触壁压缩时反转方向（水平微缩 + 垂直微膨）。
    final netStretch = (stretch - wallCompression * 0.85).clamp(-0.18, 0.22);
    final swell = 1.0 + pressBoost * 0.025;
    final rawWidth = (slotWidth * (1.0 + netStretch) * swell)
        .clamp(slotWidth * 0.78, math.min(trackWidth, slotWidth * 1.24))
        .toDouble();
    final rawHeight = (trackHeight * (1.0 - netStretch * 0.42) * swell)
        .clamp(trackHeight * 0.84, trackHeight)
        .toDouble();

    double left;
    if (atLeftWall) {
      left = 0;
    } else if (atRightWall) {
      left = trackWidth - rawWidth;
    } else {
      final centerX = (clampedPos + 0.5) * slotWidth;
      left = (centerX - rawWidth / 2).clamp(0.0, trackWidth - rawWidth);
    }
    final top = (trackHeight - rawHeight) / 2;

    return CapsulePillGeometry(
      left: left,
      top: top,
      width: rawWidth,
      height: rawHeight,
    );
  }
}

double _rubberBand(double overshoot, double limit) {
  if (overshoot <= 0 || limit <= 0) return 0;
  final pull = 1.0 - 1.0 / (overshoot * 0.55 / limit + 1.0);
  return limit * pull;
}

double _saturate(double value) => 1.0 - 2.0 / (math.exp(2.0 * value) + 1.0);

/// 独立 Ticker 驱动的连续可打断物理弹簧（借鉴 PrismUI NavigationDock）：
/// 快速连点切换时继承当前位置与瞬时速度，绝不生硬重头播放。
class _ContinuousSpring extends ChangeNotifier {
  _ContinuousSpring(TickerProvider vsync, this._value, {this.rest = 1e-3}) {
    _ticker = vsync.createTicker(_tick);
  }

  final double rest;
  late final Ticker _ticker;
  double _value;
  double _target = 0;
  SpringSimulation? _simulation;
  double _now = 0;
  double _start = 0;

  double get value => _value;
  double get target => _simulation == null ? _value : _target;
  double get velocity => _simulation?.dx(_now - _start) ?? 0;
  bool get isAnimating => _simulation != null;
  bool get hasAdvanced => _now > _start;

  void springTo(
    double target,
    SpringDescription spring, {
    double? initialVelocity,
  }) {
    final v0 = initialVelocity ?? velocity;
    _simulation = SpringSimulation(
      spring,
      _value,
      target,
      v0,
      tolerance: Tolerance(
        distance: rest,
        velocity: rest * math.sqrt(spring.stiffness / spring.mass),
      ),
    );
    _target = target;
    if (_ticker.isActive) {
      _start = _now;
      return;
    }
    _now = _start = 0;
    _ticker.start();
  }

  void jumpTo(double value) {
    _simulation = null;
    _ticker.stop();
    if (_value == value) return;
    _value = value;
    notifyListeners();
  }

  void _tick(Duration elapsed) {
    _now = elapsed.inMicroseconds / Duration.microsecondsPerSecond;
    final sim = _simulation;
    if (sim == null) {
      _ticker.stop();
      return;
    }
    final t = _now - _start;
    if (sim.isDone(t)) {
      _value = _target;
      _simulation = null;
      _ticker.stop();
    } else {
      _value = sim.x(t);
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }
}

/// 非线性物理弹簧分段胶囊切换器（供 Bifu 全站除底栏外的胶囊切换使用）。
///
/// - **欠阻尼弹簧 + 速度继承**：连续点切时保留当前速度平滑转向，到点自然微回弹；
/// - **速度驱动果冻拉伸与压墙回弹**：滑行时水平拉伸/垂直微压，触及两端胶囊壁时柔和压墙回弹；
/// - **文字颜色实时插值**：文字亮暗与字重随胶囊滑过位置实时过渡；
/// - **跟手交互**：支持直接按住胶囊左右拖拽切换，且可选绑定 [pageController] 与 `PageView` 实时联动。
class BifuSegmentedControl<T> extends StatefulWidget {
  const BifuSegmentedControl({
    super.key,
    required this.segments,
    required this.value,
    required this.onChanged,
    this.pageController,
    this.glass = false,
    this.translucentTrack = false,
  });

  static const double height = 44;
  static const double inset = 4;

  /// 点击切换时的欠阻尼物理弹簧（自然弹性微过冲）。
  static final SpringDescription travelSpring =
      SpringDescription.withDurationAndBounce(
        duration: const Duration(milliseconds: 380),
        bounce: 0.24,
      );

  /// 手指直接拖动时的跟手弹簧。
  static final SpringDescription followSpring =
      SpringDescription.withDampingRatio(
        mass: 1,
        stiffness: 1050,
        ratio: 0.88,
      );

  /// 速度驱动果冻拉伸 / 挤压的次级弹性弹簧。
  static final SpringDescription jellySpring =
      SpringDescription.withDampingRatio(
        mass: 1,
        stiffness: 200,
        ratio: 0.48,
      );

  /// 按压微微膨胀反馈弹簧。
  static final SpringDescription pressSpring =
      SpringDescription.withDurationAndBounce(
        duration: const Duration(milliseconds: 220),
        bounce: 0.15,
      );

  final List<(T, String)> segments;
  final T value;
  final ValueChanged<T> onChanged;

  /// 可选绑定的页面控制器（如首页推荐/热榜/日报）：用户手滑 `PageView` 时实时跟手移动。
  final PageController? pageController;

  /// 悬浮在滚动内容上方时开启，轨道随 Prism 液态玻璃预设呈现通透折射或磨砂。
  final bool glass;

  /// 已经位于 [BifuBlurBar] 内部时开启（如首页顶栏），用半透明槽底避免双层玻璃嵌套。
  final bool translucentTrack;

  @override
  State<BifuSegmentedControl<T>> createState() =>
      _BifuSegmentedControlState<T>();
}

class _BifuSegmentedControlState<T> extends State<BifuSegmentedControl<T>>
    with TickerProviderStateMixin {
  late final _ContinuousSpring _pos;
  late final _ContinuousSpring _jelly;
  late final _ContinuousSpring _press;

  bool _dragging = false;
  bool _pageDrivenByTap = false;
  int _dragHighlightIndex = -1;
  double _lastPageValue = 0;
  DateTime? _lastPageTime;

  int get _selectedIndex {
    final idx = widget.segments.indexWhere((s) => s.$1 == widget.value);
    return idx < 0 ? 0 : idx;
  }

  @override
  void initState() {
    super.initState();
    final initial = _selectedIndex.toDouble();
    _pos = _ContinuousSpring(this, initial, rest: 8e-4)
      ..addListener(_onPosTick);
    _jelly = _ContinuousSpring(this, 0.0, rest: 1e-3);
    _press = _ContinuousSpring(this, 0.0, rest: 2e-3);
    _lastPageValue = initial;
    widget.pageController?.addListener(_onPageScroll);
  }

  @override
  void didUpdateWidget(covariant BifuSegmentedControl<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pageController != widget.pageController) {
      oldWidget.pageController?.removeListener(_onPageScroll);
      widget.pageController?.addListener(_onPageScroll);
    }
    final nextIdx = _selectedIndex;
    final oldIdx = oldWidget.segments.indexWhere(
      (s) => s.$1 == oldWidget.value,
    );
    if (nextIdx != oldIdx && !_dragging) {
      _animateToIndex(nextIdx);
    } else if (widget.segments.length != oldWidget.segments.length &&
        !_dragging) {
      _pos.jumpTo(nextIdx.toDouble());
      _jelly.jumpTo(0);
    }
  }

  @override
  void dispose() {
    widget.pageController?.removeListener(_onPageScroll);
    _pos.removeListener(_onPosTick);
    _pos.dispose();
    _jelly.dispose();
    _press.dispose();
    super.dispose();
  }

  void _onPosTick() {
    if (_dragging) return;
    // 首帧 t == 0 瞬时速度为 0，保留起步拉伸脉冲，避免刚启动就被归零。
    if (_pos.isAnimating && !_pos.hasAdvanced) return;
    final speed = _pos.velocity.abs();
    // 滑行期间由瞬时速度驱动果冻拉长，停稳后自然回弹归零。
    final targetStretch = _pos.isAnimating && speed > 0.15
        ? 0.16 * _saturate(speed / 5.0)
        : 0.0;
    if ((_jelly.target - targetStretch).abs() > 0.012 ||
        (targetStretch == 0 && _jelly.target != 0)) {
      _jelly.springTo(targetStretch, BifuSegmentedControl.jellySpring);
    }
  }

  void _onPageScroll() {
    final ctrl = widget.pageController;
    if (ctrl == null || _dragging || !ctrl.hasClients) return;
    final pos = ctrl.position;
    if (!pos.haveDimensions) return;

    // 区分手滑 PageView 与点击胶囊触发的 animateToPage：
    // - 手指拖动（DragScrollActivity）与松手惯性回落（BallisticScrollActivity）期间实时同步，
    //   无论翻页成功还是半途取消回弹都能严丝合缝回位；
    // - 点击胶囊触发的 DrivenScrollActivity 交由自身欠阻尼弹簧自由完成，互不打架。
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    final activity = pos.activity;
    if (activity is DragScrollActivity) {
      _pageDrivenByTap = false;
    } else if (activity is DrivenScrollActivity) {
      return;
    } else if (activity is BallisticScrollActivity) {
      if (_pageDrivenByTap) return;
    } else {
      _pageDrivenByTap = false;
      if (!_pos.isAnimating && (_pos.value - _selectedIndex).abs() > 0.01) {
        _animateToIndex(_selectedIndex);
      } else if (_jelly.value.abs() > 0.005) {
        _jelly.springTo(0.0, BifuSegmentedControl.jellySpring);
      }
      return;
    }

    final page = ctrl.page;
    if (page == null) return;
    final maxIdx = math.max(0.0, (widget.segments.length - 1).toDouble());
    final mapped = page < 0
        ? -_rubberBand(-page, 0.25)
        : page > maxIdx
        ? maxIdx + _rubberBand(page - maxIdx, 0.25)
        : page;

    final now = DateTime.now();
    final dt = _lastPageTime == null
        ? 0.016
        : (now.difference(_lastPageTime!).inMicroseconds / 1e6).clamp(
            0.004,
            0.1,
          );
    final vel = (mapped - _lastPageValue) / dt;
    _lastPageValue = mapped;
    _lastPageTime = now;

    _pos.jumpTo(mapped);
    final stretch = 0.13 * _saturate(vel.abs() / 4.5);
    _jelly.springTo(stretch, BifuSegmentedControl.jellySpring);
  }

  void _animateToIndex(int targetIndex, {double? initialVelocity}) {
    if (context.disableAnimations) {
      _pos.jumpTo(targetIndex.toDouble());
      _jelly.jumpTo(0);
      return;
    }
    final dist = (targetIndex - _pos.value).abs();
    // 给起点注入一记轻巧的果冻拉伸脉冲，启动瞬间更有弹性张力。
    if (dist > 0.25) {
      final kick = (0.09 + 0.03 * math.min(dist, 2.0)).clamp(0.0, 0.16);
      _jelly.springTo(kick, BifuSegmentedControl.jellySpring);
    }
    _pos.springTo(
      targetIndex.toDouble(),
      BifuSegmentedControl.travelSpring,
      initialVelocity: initialVelocity,
    );
  }

  void _selectSegment(int index) {
    if (index < 0 || index >= widget.segments.length) return;
    final option = widget.segments[index].$1;
    if (option == widget.value) {
      _animateToIndex(index);
      return;
    }
    _pageDrivenByTap = true;
    HapticFeedback.selectionClick();
    _animateToIndex(index);
    widget.onChanged(option);
  }

  void _onHorizontalDragStart(DragStartDetails details, double trackWidth) {
    if (widget.segments.length <= 1 || trackWidth <= 0) return;
    _dragging = true;
    _dragHighlightIndex = _selectedIndex;
    if (!context.disableAnimations) {
      _press.springTo(1.0, BifuSegmentedControl.pressSpring);
    }
    _updateDrag(details.localPosition.dx, trackWidth, velocityPx: 0);
  }

  void _onHorizontalDragUpdate(DragUpdateDetails details, double trackWidth) {
    if (!_dragging || trackWidth <= 0) return;
    final vx = details.delta.dx * 60.0;
    _updateDrag(details.localPosition.dx, trackWidth, velocityPx: vx);
  }

  void _updateDrag(
    double localX,
    double trackWidth, {
    required double velocityPx,
  }) {
    final count = widget.segments.length;
    final slotWidth = trackWidth / count;
    final raw = localX / slotWidth - 0.5;
    final maxIdx = (count - 1).toDouble();
    final target = raw < 0
        ? -_rubberBand(-raw, 0.22)
        : raw > maxIdx
        ? maxIdx + _rubberBand(raw - maxIdx, 0.22)
        : raw;

    if (context.disableAnimations) {
      _pos.jumpTo(target.clamp(0.0, maxIdx));
    } else {
      _pos.springTo(target, BifuSegmentedControl.followSpring);
      final segVel = velocityPx / math.max(1.0, slotWidth);
      final stretch = 0.12 * _saturate(segVel.abs() / 5.0);
      _jelly.springTo(stretch, BifuSegmentedControl.jellySpring);
    }

    final hovered = raw.round().clamp(0, count - 1);
    if (hovered != _dragHighlightIndex) {
      _dragHighlightIndex = hovered;
      HapticFeedback.selectionClick();
    }
  }

  void _onHorizontalDragEnd(DragEndDetails details, double trackWidth) {
    if (!_dragging) return;
    _dragging = false;
    if (!context.disableAnimations) {
      _press.springTo(0.0, BifuSegmentedControl.pressSpring);
    } else {
      _press.jumpTo(0.0);
    }

    final count = widget.segments.length;
    final slotWidth = trackWidth > 0 ? trackWidth / count : 60.0;
    final segVelocity = details.velocity.pixelsPerSecond.dx / slotWidth;
    final projected = (_pos.target + segVelocity * 0.06).round().clamp(
      0,
      count - 1,
    );
    _jelly.springTo(0.0, BifuSegmentedControl.jellySpring);
    final option = widget.segments[projected].$1;
    _pageDrivenByTap = true;
    _animateToIndex(projected, initialVelocity: segVelocity.clamp(-14.0, 14.0));
    if (option != widget.value) {
      widget.onChanged(option);
    }
  }

  void _onHorizontalDragCancel() {
    if (!_dragging) return;
    _dragging = false;
    _press.springTo(0.0, BifuSegmentedControl.pressSpring);
    _jelly.springTo(0.0, BifuSegmentedControl.jellySpring);
    _animateToIndex(_selectedIndex);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    final isM3 = context.isM3;
    final count = widget.segments.length;
    final baseStyle = AppTextStyle.subheadline.of(context);
    final animation = Listenable.merge([_pos, _jelly, _press]);

    final trackChild = Padding(
      padding: const EdgeInsets.all(BifuSegmentedControl.inset),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final trackWidth = constraints.maxWidth;
          final trackHeight = constraints.maxHeight;

          return GestureDetector(
            behavior: HitTestBehavior.translucent,
            onHorizontalDragStart: (d) => _onHorizontalDragStart(d, trackWidth),
            onHorizontalDragUpdate: (d) =>
                _onHorizontalDragUpdate(d, trackWidth),
            onHorizontalDragEnd: (d) => _onHorizontalDragEnd(d, trackWidth),
            onHorizontalDragCancel: _onHorizontalDragCancel,
            child: AnimatedBuilder(
              animation: animation,
              builder: (context, _) {
                final geom = CapsulePillGeometry.compute(
                  position: _pos.value,
                  stretch: _jelly.value,
                  pressBoost: _press.value,
                  count: count,
                  trackWidth: trackWidth,
                  trackHeight: trackHeight,
                );
                final visualPos = _pos.value.clamp(
                  0.0,
                  math.max(0.0, (count - 1).toDouble()),
                );

                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    if (count > 0)
                      Positioned(
                        left: geom.left,
                        top: geom.top,
                        width: geom.width,
                        height: geom.height,
                        child: DecoratedBox(
                          decoration: ShapeDecoration(
                            color: isM3
                                ? colorScheme.secondaryContainer
                                : colorScheme.primary,
                            shape: styleShape(
                              context,
                              AppCorner.full,
                              isFull: true,
                            ),
                          ),
                        ),
                      ),
                    Row(
                      children: [
                        for (var i = 0; i < count; i++)
                          Expanded(
                            child: _SegmentItem(
                              label: widget.segments[i].$2,
                              selected: widget.segments[i].$1 == widget.value,
                              focus: Curves.easeInOut.transform(
                                (1.0 - (visualPos - i).abs()).clamp(0.0, 1.0),
                              ),
                              baseStyle: baseStyle,
                              colorScheme: colorScheme,
                              onTap: () => _selectSegment(i),
                            ),
                          ),
                      ],
                    ),
                  ],
                );
              },
            ),
          );
        },
      ),
    );
    if (widget.glass && !isM3) {
      return SizedBox(
        height: BifuSegmentedControl.height,
        child: BifuGlassSurface(
          pill: true,
          fallbackColor: context.raisedSurfaceLevel.colorOf(colorScheme),
          child: trackChild,
        ),
      );
    }
    final dark = colorScheme.brightness == Brightness.dark;
    final trackColor = widget.translucentTrack
        ? colorScheme.onSurface.withValues(alpha: dark ? 0.14 : 0.08)
        : (isM3
              ? colorScheme.surfaceContainerHigh
              : context.raisedSurfaceLevel.colorOf(colorScheme));
    return Container(
      height: BifuSegmentedControl.height,
      decoration: ShapeDecoration(
        color: trackColor,
        shape: styleShape(context, AppCorner.full, isFull: true),
      ),
      child: trackChild,
    );
  }
}

class _SegmentItem extends StatelessWidget {
  const _SegmentItem({
    required this.label,
    required this.selected,
    required this.focus,
    required this.baseStyle,
    required this.colorScheme,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final double focus;
  final TextStyle baseStyle;
  final ColorScheme colorScheme;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isM3 = context.isM3;
    final color = Color.lerp(
      colorScheme.onSurfaceVariant,
      isM3 ? colorScheme.onSecondaryContainer : colorScheme.onPrimary,
      focus,
    )!;
    final weight = FontWeight.lerp(
      FontWeightScope.resolve(context, FontWeight.w400),
      FontWeightScope.resolve(context, FontWeight.w600),
      focus,
    );
    final scale = lerpDouble(1.0, 1.02, focus)!;

    return PressSurface(
      fill: const Color(0x00000000),
      shape: styleShape(context, AppCorner.full, isFull: true),
      look: selected ? PressLook.none : PressLook.ink,
      ringStandsOff: selected,
      selected: selected,
      childFills: true,
      onPressed: onTap,
      child: Center(
        child: Transform.scale(
          scale: scale,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: baseStyle.copyWith(color: color, fontWeight: weight),
          ),
        ),
      ),
    );
  }
}
