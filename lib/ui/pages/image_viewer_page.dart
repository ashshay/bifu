import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui show Image, lerpDouble;

import 'package:flutter/gestures.dart' show VelocityTracker, kTouchSlop;
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart' hide PredictiveBackHost;

import '../../core/zhihu_emojis.dart';
import '../../data/image_disk_cache.dart';
import '../../data/native_channels.dart';
import '../predictive_back.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';
import '../widgets/image_origin.dart';
import '../widgets/remote_image.dart';
import '../widgets/spring.dart';
import '../widgets/tiled_long_image.dart';

/// 统一的沉稳动效参数（零过冲临界阻尼，快起稳落，参照 Hobo）。
abstract final class _ViewerMotionTokens {
  static const openDuration = Duration(milliseconds: 280);
  static const calmOpenDuration = Duration(milliseconds: 240);
  static const closeDuration = Duration(milliseconds: 260);
  static const dragExitDuration = Duration(milliseconds: 340);
  static const zoomDuration = Duration(milliseconds: 250);
  static const chromeDuration = Duration(milliseconds: 160);

  static const Curve openCurve = Cubic(0.22, 1.0, 0.36, 1.0);
  static const Curve exitCurve = Curves.easeOutCubic;

  /// 临界阻尼弹簧（`bounce = 0.0`）：无回弹、无晃动，到位即止。
  static final SpringDescription closeSpring =
      SpringDescription.withDurationAndBounce(
        duration: closeDuration,
        bounce: 0.0,
      );

  static final SpringDescription snapSpring =
      SpringDescription.withDurationAndBounce(
        duration: const Duration(milliseconds: 220),
        bounce: 0.0,
      );

  static final SpringDescription pageSpring =
      SpringDescription.withDurationAndBounce(
        duration: const Duration(milliseconds: 280),
        bounce: 0.0,
      );

  static final SpringDescription pageCancelSpring =
      SpringDescription.withDurationAndBounce(
        duration: const Duration(milliseconds: 140),
        bounce: 0.0,
      );

  static const pageGap = 16.0;
  static const edgeRubberFraction = 0.12;
  static const pageCommitFraction = 0.15;
  static const pageCommitVelocity = 360.0;

  static const dismissDistance = 104.0;
  static const dismissVelocity = 580.0;
  static const minDragScale = 0.84;
  static const dragScaleTau = 220.0;
  static const dragHorizontalFactor = 0.35;
  static const backdropFadeDistance = 280.0;

  static const doubleTapScale = 2.4;
  static const pinchMinScale = 0.85;
  static const pinchSnapThreshold = 1.06;
  static const flingDrag = 0.035;
}

/// 看图页里由原始指针事件接管的单指手势。
///
/// 不进手势竞技场，检测到第二根手指时立刻让位给双指捏合缩放。
enum _ViewerDragMode { none, dismiss, paging }

enum _TransitionPhase { idle, opening, closingAnchor, closingSoft }

/// 跟手拖拽状态快照，通过 [ValueNotifier] 局部驱动，避免拖拽期间整页 `setState`。
@immutable
class _ViewerDragState {
  const _ViewerDragState({
    this.offset = Offset.zero,
    this.scale = 1.0,
    this.backdropFactor = 1.0,
    this.dragging = false,
  });

  static const idle = _ViewerDragState();

  final Offset offset;
  final double scale;
  final double backdropFactor;
  final bool dragging;

  static _ViewerDragState fromOffset(Offset offset, {required bool dragging}) {
    final absDy = offset.dy.abs();
    final scaleProgress =
        1.0 - math.exp(-absDy / _ViewerMotionTokens.dragScaleTau);
    final scale =
        (1.0 - (1.0 - _ViewerMotionTokens.minDragScale) * scaleProgress).clamp(
          _ViewerMotionTokens.minDragScale,
          1.0,
        );
    final backdropFactor =
        (1.0 - absDy / _ViewerMotionTokens.backdropFadeDistance).clamp(
          0.0,
          1.0,
        );
    return _ViewerDragState(
      offset: offset,
      scale: scale,
      backdropFactor: backdropFactor,
      dragging: dragging,
    );
  }
}

/// 退场计划：从当前屏幕精确位置、缩放、圆角与松手速度无缝收合。
class _ViewerExitPlan {
  const _ViewerExitPlan({
    required this.toAnchor,
    required this.startRect,
    required this.startRadius,
    required this.startBackdrop,
    required this.releaseVelocity,
    required this.fromDrag,
    required this.fromPredictive,
    required this.predictiveStartValue,
    required this.aspectRatio,
    required this.isLong,
    required this.targetOrigin,
    required this.capturedImage,
    required this.driftOffset,
    required this.endScaleRatio,
  });

  final bool toAnchor;
  final Rect startRect;
  final double startRadius;
  final double startBackdrop;
  final Offset releaseVelocity;
  final bool fromDrag;
  final bool fromPredictive;
  final double predictiveStartValue;
  final double? aspectRatio;
  final bool isLong;
  final ImageOriginSnapshot? targetOrigin;
  final CapturedImageHandle? capturedImage;
  final Offset driftOffset;
  final double endScaleRatio;

  void dispose() => capturedImage?.dispose();
}

/// [ImageViewerRoute] 与 [ImageViewerPage] 之间的轻量协调桥。
class _ViewerTransitionBridge {
  Route<dynamic>? previousRoute;
  Route<dynamic>? selfRoute;

  bool _hasOpenOrigin = false;
  ImageOriginSnapshot? openOrigin;
  CapturedImageHandle? openThumb;
  Object? _hiddenToken;

  _ViewerExitPlan? exitPlan;
  bool predictiveActive = false;
  bool predictiveCommitted = false;
  double predictiveProgress = 0.0;

  void Function({
    required bool fromPredictive,
    required double predictiveProgress,
  })?
  onPrepareExit;

  bool get hasOpenOrigin => _hasOpenOrigin && openOrigin != null;

  void captureOpenOrigin(String tag) {
    if (tag.isEmpty) return;
    final snap = ImageOriginRegistry.measure(
      tag,
      preferredRoute: previousRoute,
      excludeRoute: selfRoute,
      requireVisible: true,
    );
    if (snap == null) return;
    openOrigin = snap;
    _hasOpenOrigin = true;
    openThumb?.dispose();
    openThumb = ImageOriginRegistry.captureImage(
      tag,
      preferredRoute: previousRoute,
      excludeRoute: selfRoute,
    );
    releaseHidden();
    _hiddenToken = ImageOriginRegistry.setHidden(
      tag,
      preferredRoute: previousRoute,
      excludeRoute: selfRoute,
    );
  }

  void hideExitAnchor(String tag) {
    releaseHidden();
    if (tag.isEmpty) return;
    _hiddenToken = ImageOriginRegistry.setHidden(
      tag,
      preferredRoute: previousRoute,
      excludeRoute: selfRoute,
    );
  }

  void releaseHidden() {
    final token = _hiddenToken;
    _hiddenToken = null;
    ImageOriginRegistry.clearHiddenIfMatches(token);
  }

  void dispose() {
    releaseHidden();
    exitPlan?.dispose();
    exitPlan = null;
    openThumb?.dispose();
    openThumb = null;
    onPrepareExit = null;
  }
}

/// 专用于看图页的自托管单阶段过渡路由（参照 Hobo）：
///
/// - 脱离 Flutter 黑盒 `Hero`，由 [ImageOriginRegistry] 测量源缩略图真实矩形与圆角；
/// - 展开与收合均使用零过冲临界阻尼（或 `Cubic(0.22, 1.0, 0.36, 1.0)`），不出现二段放大或折返；
/// - 源图不可见、已滑出视口或长图深滚时自动降级为居中静稳浮现 / 柔和滑出淡隐；
/// - 预测性返回提交时直接从当前预览帧无缝收尾，绝不先回弹至 `1.0`。
class ImageViewerRoute extends PageRoute<void> with PredictiveBackMotion<void> {
  ImageViewerRoute({
    required this.urls,
    this.initialIndex = 0,
    this.thumbUrls = const [],
    this.tags = const [],
    this.dimensions = const [],
    this.sourceCornerRadius = 12.0,
  });

  final List<String> urls;
  final int initialIndex;
  final List<String> thumbUrls;
  final List<String> tags;
  final List<Size?> dimensions;
  final double sourceCornerRadius;

  final _ViewerTransitionBridge _bridge = _ViewerTransitionBridge();
  bool _openCaptured = false;

  String _tagAt(int index) {
    if (urls.isEmpty) return '';
    final safeIdx = index.clamp(0, urls.length - 1);
    if (safeIdx < tags.length && tags[safeIdx].isNotEmpty) {
      return tags[safeIdx];
    }
    return bifuImageHeroTag(urls[safeIdx]);
  }

  @override
  bool get opaque => false;

  @override
  bool get barrierDismissible => false;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => predictiveReduceMotion
      ? Duration.zero
      : (_bridge.hasOpenOrigin
            ? _ViewerMotionTokens.openDuration
            : _ViewerMotionTokens.calmOpenDuration);

  @override
  Duration get reverseTransitionDuration => predictiveReduceMotion
      ? Duration.zero
      : ((_bridge.exitPlan?.fromDrag ?? false)
            ? _ViewerMotionTokens.dragExitDuration
            : _ViewerMotionTokens.closeDuration);

  @override
  SpringDescription get predictiveSpring => _ViewerMotionTokens.snapSpring;

  @override
  bool get predictiveReduceMotion {
    final nav = navigator;
    if (nav == null) return false;
    return MediaQuery.maybeDisableAnimationsOf(nav.context) ?? false;
  }

  void _ensureOpenCaptured() {
    if (_openCaptured) return;
    _openCaptured = true;
    _bridge.selfRoute = this;
    if (urls.isEmpty) return;
    _bridge.captureOpenOrigin(_tagAt(initialIndex));
  }

  @override
  void didChangePrevious(Route<dynamic>? previousRoute) {
    _bridge.previousRoute = previousRoute;
    super.didChangePrevious(previousRoute);
  }

  @override
  TickerFuture didPush() {
    _ensureOpenCaptured();
    final future = super.didPush();
    if (!predictiveReduceMotion && controller != null) {
      return controller!.animateTo(
        1.0,
        duration: transitionDuration,
        curve: Curves.linear,
      );
    }
    return future;
  }

  @override
  void predictiveStart(PredictiveBackSample sample) {
    _bridge.predictiveActive = true;
    _bridge.predictiveCommitted = false;
    _bridge.predictiveProgress = sample.progress.clamp(0.0, 1.0);
    super.predictiveStart(sample);
  }

  @override
  void predictiveUpdate(PredictiveBackSample sample) {
    _bridge.predictiveProgress = sample.progress.clamp(0.0, 1.0);
    super.predictiveUpdate(sample);
  }

  @override
  void predictiveCancel(PredictiveBackSample sample) {
    _bridge.predictiveActive = false;
    _bridge.predictiveCommitted = false;
    _bridge.predictiveProgress = 0.0;
    super.predictiveCancel(sample);
  }

  @override
  void predictiveCommit(PredictiveBackSample sample) {
    _bridge.predictiveActive = false;
    _bridge.predictiveCommitted = true;
    _bridge.predictiveProgress = sample.progress.clamp(0.0, 1.0);
    super.predictiveCommit(sample);
  }

  @override
  bool didPop(void result) {
    final ctrl = controller;
    final fromPredictive = _bridge.predictiveCommitted;
    final predProgress = fromPredictive
        ? _bridge.predictiveProgress
        : (ctrl == null ? 0.0 : (1.0 - ctrl.value).clamp(0.0, 1.0));
    final hasDragPlan = _bridge.exitPlan?.fromDrag ?? false;
    if (!hasDragPlan) {
      _bridge.onPrepareExit?.call(
        fromPredictive: fromPredictive,
        predictiveProgress: predProgress,
      );
    }
    final startValue = ctrl?.value ?? 1.0;
    final releaseV = predictiveReleaseVelocity;
    final popped = super.didPop(result);
    if (!popped || ctrl == null) return popped;
    if (predictiveReduceMotion || startValue <= 0.001) {
      ctrl.value = 0.0;
      return popped;
    }
    if (hasDragPlan) {
      ctrl.animateBack(
        0.0,
        duration: _ViewerMotionTokens.dragExitDuration,
        curve: Curves.linear,
      );
      return popped;
    }
    final initialVelocity = fromPredictive
        ? math.min(releaseV, -0.8).clamp(-10.0, -0.8)
        : 0.0;
    final sim = ArrivingSimulation(
      SpringSimulation(
        _ViewerMotionTokens.closeSpring,
        startValue,
        0.0,
        initialVelocity,
        tolerance: const Tolerance(distance: 1e-3, velocity: 1e-2),
      ),
      end: 0.0,
    );
    ctrl.animateBackWith(sim);
    return popped;
  }

  @override
  void dispose() {
    _bridge.dispose();
    super.dispose();
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    _ensureOpenCaptured();
    return PredictiveBackHost(
      child: ImageViewerPage(
        urls: urls,
        initialIndex: initialIndex,
        thumbUrls: thumbUrls,
        tags: tags,
        dimensions: dimensions,
        routeAnimation: controller?.view ?? animation,
        sourceCornerRadius: sourceCornerRadius,
      ),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return child;
  }
}

/// 长图判定与「按宽度铺满」的纯几何，看图页与单测共用。
class LongImageFit {
  const LongImageFit._();

  /// 高宽比到多少算长图。长截图、聊天记录长图一般在 2 以上；普通竖图（3:4、9:16）
  /// 落在 1.3–1.8，不会被误判。
  static const ratio = 2.0;

  /// 普通图放到 4 倍就够看了；长图的可读比例更高时按它抬高上限。
  static const defaultMaxScale = 4.0;

  static bool isLong(double aspect) =>
      aspect > 0 && aspect.isFinite && 1 / aspect >= ratio;

  /// 图片按 contain 放进 [viewport] 后的尺寸。
  static Size fittedSize(double aspect, Size viewport) {
    if (aspect <= 0 || !aspect.isFinite || viewport.isEmpty) return viewport;
    final width = viewport.height * aspect;
    if (width <= viewport.width) return Size(width, viewport.height);
    return Size(viewport.width, viewport.width / aspect);
  }

  /// 图片在当前视口中的静止屏幕矩形（普通图居中 contain；长图铺满宽度顶部对齐）。
  static Rect restingRect(double aspect, Size viewport) {
    if (isLong(aspect)) {
      return Offset.zero & viewport;
    }
    final size = fittedSize(aspect, viewport);
    return Alignment.center.inscribe(size, Offset.zero & viewport);
  }

  /// 长图按宽度铺满视口的缩放；已经够宽（或不是长图）时返回 1。
  static double readableScale(double aspect, Size viewport) {
    final fitted = fittedSize(aspect, viewport);
    if (fitted.width <= 0) return 1;
    final scale = viewport.width / fitted.width;
    return scale <= 1.01 ? 1 : scale;
  }

  /// 这一页最多能放大到多少倍：可读比例够不着 4 倍时跟着抬高。
  static double maxScale(double aspect, Size viewport) =>
      math.max(defaultMaxScale, readableScale(aspect, viewport));

  /// 按 [scale] 放大后「从图片顶部看起、横向居中」的矩阵。
  static Matrix4 topAligned({
    required double aspect,
    required Size viewport,
    required double scale,
  }) {
    final fitted = fittedSize(aspect, viewport);
    final dx = viewport.width * (1 - scale) / 2;
    final dy = fitted.height >= viewport.height - 0.5
        ? 0.0
        : viewport.height * (1 - scale) / 2;
    return Matrix4.identity()
      ..translateByDouble(dx, dy, 0, 1)
      ..scaleByDouble(scale, scale, 1, 1);
  }

  /// 放大后单轴上允许的平移量：图片不能从视口边上拖出空白。
  static double clampAxis({
    required double value,
    required double viewport,
    required double content,
    required double scale,
  }) {
    final extent = content * scale;
    if (extent <= viewport) return viewport * (1 - scale) / 2;
    final origin = (viewport - content) / 2;
    return value.clamp(viewport - scale * (origin + content), -scale * origin);
  }
}

/// 多图画廊（参照 Hobo 看图引擎升级）：
///
/// - 单阶段锚点裁切盒变形（无黑盒 Hero，长图一步到位铺宽顶对齐）；
/// - 原始指针事件手势分发：左右弹簧翻页 + 上下双向拖拽关闭 + 双指随时捏合缩放；
/// - 放大态 1:1 严格跟手 + 物理摩擦惯性滑行 + 贴边无缝衔接翻页 + 双击夹边放大/复原；
/// - 超长图原生分块解码（`bifu/image_tiler`），底层保留完整 fallback 绝不出现深灰空洞；
/// - 清晰底垫 + 零模糊/零黑闪/零进度圈/零文件大小闪烁 + 邻页静默预热；
/// - 单击显隐顶底栏、底部胶囊页码指示器与「保存全部」药丸；
/// - 保留 Bifu 全部既有功能：保存无水印原图、批量保存、系统分享、分享到 Obsidian（单张/全部）、复制链接。
class ImageViewerPage extends StatefulWidget {
  const ImageViewerPage({
    super.key,
    required this.urls,
    this.initialIndex = 0,
    this.thumbUrls = const [],
    this.tags = const [],
    this.dimensions = const [],
    this.routeAnimation,
    this.sourceCornerRadius = 12.0,
  });

  final List<String> urls;
  final int initialIndex;
  final List<String> thumbUrls;
  final List<String> tags;
  final List<Size?> dimensions;
  final Animation<double>? routeAnimation;
  final double sourceCornerRadius;

  @override
  State<ImageViewerPage> createState() => _ImageViewerPageState();
}

class _ImageViewerPageState extends State<ImageViewerPage>
    with TickerProviderStateMixin {
  int get _safeInitialIndex =>
      widget.urls.isEmpty ? 0 : widget.initialIndex.clamp(0, widget.urls.length - 1);

  late final PageController _pageController = PageController(
    initialPage: _safeInitialIndex,
  );
  final Map<int, TransformationController> _controllers = {};
  final Map<int, double> _resolvedAspects = {};
  final Map<int, GlobalKey> _pageImageKeys = {};

  /// 局部驱动状态（拖拽关闭、边缘橡皮筋、顶底栏显隐），避免高频手势引发整页 rebuild。
  final ValueNotifier<_ViewerDragState> _dragState =
      ValueNotifier<_ViewerDragState>(_ViewerDragState.idle);
  final ValueNotifier<double> _pageEdgeOffset = ValueNotifier<double>(0.0);
  final ValueNotifier<double> _pagePosition = ValueNotifier<double>(0.0);
  final ValueNotifier<bool> _chromeVisible = ValueNotifier<bool>(true);

  /// 连续可打断的拖拽归位弹簧与横向翻页弹簧。
  late final ContinuousSpring _dragSpringX = ContinuousSpring(
    this,
    0.0,
    rest: 0.5,
  );
  late final ContinuousSpring _dragSpringY = ContinuousSpring(
    this,
    0.0,
    rest: 0.5,
  );
  late final ContinuousSpring _pageSpring = ContinuousSpring(
    this,
    _safeInitialIndex.toDouble(),
    rest: 5e-4,
  );
  bool _syncingPageFromSpring = false;

  /// 双击 / 自动归位缩放动画（零过冲曲线）。
  late final AnimationController _zoomController = AnimationController(
    vsync: this,
    duration: _ViewerMotionTokens.zoomDuration,
  );
  late final Animation<double> _zoomCurve = CurvedAnimation(
    parent: _zoomController,
    curve: _ViewerMotionTokens.openCurve,
  );
  Matrix4 _zoomFrom = Matrix4.identity();
  Matrix4 _zoomTo = Matrix4.identity();
  int? _zoomingIndex;

  /// 放大态 / 长图松手后的真实物理摩擦滑行（双轴独立）。
  late final AnimationController _panFlingX = AnimationController.unbounded(
    vsync: this,
  );
  late final AnimationController _panFlingY = AnimationController.unbounded(
    vsync: this,
  );
  int _flingIndex = 0;

  // 单指手势状态（原始指针事件，不进手势竞技场）。
  final Set<int> _activePointers = <int>{};
  _ViewerDragMode _dragMode = _ViewerDragMode.none;
  int? _dragPointer;
  Offset _dragStart = Offset.zero;
  VelocityTracker? _dragVelocity;
  int _pageDragFromIndex = 0;
  double _pageDragStartPixels = 0;
  double _pageDragDx = 0;
  bool _dismissing = false;

  // 放大态统一平移状态（1:1 严格跟手 + 贴边无缝衔接翻页）。
  final Set<int> _panPointers = <int>{};
  int? _panPointer;
  Offset _panStart = Offset.zero;
  Offset _panLast = Offset.zero;
  Offset _edgeOverscroll = Offset.zero;
  VelocityTracker? _panVelocity;
  bool _panActive = false;
  bool _panDelegated = false;

  late int _index = _safeInitialIndex;
  bool _saving = false;
  bool _batchSaving = false;
  int _batchDone = 0;
  int _batchTotal = 0;
  bool _sharing = false;
  bool _currentZoomed = false;
  bool _pageLocked = false;

  /// 当前页视口尺寸。
  Size _viewport = Size.zero;

  /// 已自动铺宽过的长图页 / 用户已主动交互过的页。
  final Set<int> _autoScaled = {};
  final Set<int> _userInteracted = {};

  /// 邻页静默预热记录，避免重复触发磁盘加载。
  final Set<String> _prefetchedUrls = {};

  /// 过渡阶段追踪。
  _TransitionPhase _phase = _TransitionPhase.idle;
  bool _openCompleted = false;
  _ViewerTransitionBridge? _bridge;

  String _urlAt(int index) {
    if (widget.urls.isEmpty) return '';
    final raw = widget.urls[index.clamp(0, widget.urls.length - 1)];
    final normalized = normalizeZhihuImageUrl(raw);
    return normalized.isNotEmpty ? normalized : raw;
  }

  String _rawUrlAt(int index) {
    if (widget.urls.isEmpty) return '';
    return widget.urls[index.clamp(0, widget.urls.length - 1)];
  }

  String _thumbUrlAt(int index) {
    if (index >= 0 && index < widget.thumbUrls.length) {
      final raw = widget.thumbUrls[index];
      final normalized = normalizeZhihuImageUrl(raw);
      return normalized.isNotEmpty ? normalized : raw;
    }
    return '';
  }

  String _tagAt(int index) {
    if (widget.urls.isEmpty) return '';
    final safeIdx = index.clamp(0, widget.urls.length - 1);
    if (safeIdx < widget.tags.length && widget.tags[safeIdx].isNotEmpty) {
      return widget.tags[safeIdx];
    }
    return bifuImageHeroTag(widget.urls[safeIdx]);
  }

  void _attachBridge(_ViewerTransitionBridge? next) {
    if (identical(_bridge, next)) return;
    if (_bridge != null && identical(_bridge!.onPrepareExit, _prepareExitPlan)) {
      _bridge!.onPrepareExit = null;
    }
    _bridge = next;
    if (next != null) {
      next.onPrepareExit = _prepareExitPlan;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    _attachBridge(route is ImageViewerRoute ? route._bridge : null);
  }

  @override
  void initState() {
    super.initState();
    _pagePosition.value = _index.toDouble();
    _zoomController.addListener(_applyZoom);
    _panFlingX.addListener(_applyPanFling);
    _panFlingY.addListener(_applyPanFling);
    _dragSpringX.addListener(_onDragSpringTick);
    _dragSpringY.addListener(_onDragSpringTick);
    _pageSpring.addListener(_onPageSpringTick);

    final route = widget.routeAnimation;
    if (route == null || route.status == AnimationStatus.completed) {
      _openCompleted = true;
    } else {
      route.addStatusListener(_onRouteStatus);
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _prefetchNeighbors(_index);
      if (_openCompleted) {
        _bridge?.releaseHidden();
      }
    });
  }

  void _onRouteStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted) {
      _openCompleted = true;
      _phase = _TransitionPhase.idle;
      _bridge?.releaseHidden();
      _maybeAutoReadableLater(_index);
      setState(() {});
    } else if (status == AnimationStatus.dismissed) {
      _bridge?.releaseHidden();
    }
  }

  void _prefetchNeighbors(int center) {
    if (!mounted || widget.urls.length <= 1) return;
    for (final delta in const [-1, 1]) {
      final target = center + delta;
      if (target < 0 || target >= widget.urls.length) continue;
      final url = _urlAt(target);
      if (url.isEmpty ||
          !(url.startsWith('http://') || url.startsWith('https://')) ||
          !_prefetchedUrls.add(url)) {
        continue;
      }
      unawaited(
        ImageDiskCache.load(url, headers: zhihuImageHeaders).then(
          (_) {},
          onError: (_) {},
        ),
      );
    }
  }

  @override
  void dispose() {
    widget.routeAnimation?.removeStatusListener(_onRouteStatus);
    final bridge = _bridge;
    if (bridge != null && identical(bridge.onPrepareExit, _prepareExitPlan)) {
      bridge.onPrepareExit = null;
    }
    _zoomController.dispose();
    _panFlingX.dispose();
    _panFlingY.dispose();
    _dragSpringX.dispose();
    _dragSpringY.dispose();
    _pageSpring.dispose();
    _dragState.dispose();
    _pageEdgeOffset.dispose();
    _pagePosition.dispose();
    _chromeVisible.dispose();
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    _pageController.dispose();
    super.dispose();
  }

  /// 这一页的宽高比：显式尺寸 > 首帧锚点已解码尺寸 > 已解析大图尺寸 > 缓存提示。
  double? _aspectOf(int index) {
    if (index < 0 || index >= widget.urls.length) return null;
    if (index < widget.dimensions.length) {
      final dim = widget.dimensions[index];
      if (dim != null && dim.width > 0 && dim.height > 0) {
        final ratio = dim.width / dim.height;
        if (ratio.isFinite && ratio > 0) return ratio;
      }
    }
    final bridge = _bridge;
    if (index == _safeInitialIndex && bridge?.openOrigin?.aspectRatio != null) {
      return bridge!.openOrigin!.aspectRatio;
    }
    final resolved = _resolvedAspects[index];
    if (resolved != null) return resolved;
    final hinted =
        ImageDimensionHint.lookup(_urlAt(index)) ??
        ImageDimensionHint.lookup(_rawUrlAt(index)) ??
        (_thumbUrlAt(index).isNotEmpty
            ? ImageDimensionHint.lookup(_thumbUrlAt(index))
            : null);
    if (hinted != null && hinted.width > 0 && hinted.height > 0) {
      final ratio = hinted.width / hinted.height;
      if (ratio.isFinite && ratio > 0) return ratio;
    }
    return null;
  }

  bool _isLongImage(int index) {
    final aspect = _aspectOf(index);
    return aspect != null && LongImageFit.isLong(aspect);
  }

  TransformationController _controllerFor(int index) {
    final existing = _controllers[index];
    if (existing != null) return existing;

    // 长图在首帧构造控制器时直接置入宽幅顶对齐矩阵，杜绝打开/翻页时的二段放大跳变。
    Matrix4 initialMatrix = Matrix4.identity();
    if (!_autoScaled.contains(index) && !_viewport.isEmpty) {
      final aspect = _aspectOf(index);
      if (aspect != null && LongImageFit.isLong(aspect)) {
        final scale = LongImageFit.readableScale(aspect, _viewport);
        if (scale > 1.01) {
          initialMatrix = LongImageFit.topAligned(
            aspect: aspect,
            viewport: _viewport,
            scale: scale,
          );
          _autoScaled.add(index);
          if (index == _index) {
            _currentZoomed = true;
            _pageLocked = false;
          }
        }
      }
    }

    final ctrl = TransformationController(initialMatrix);
    ctrl.addListener(() {
      if (!mounted || index != _index) return;
      final scale = ctrl.value.getMaxScaleOnAxis();
      final zoomed = scale > 1.03;
      final locked = _locksPaging(index, scale);
      if (zoomed != _currentZoomed || locked != _pageLocked) {
        _currentZoomed = zoomed;
        _pageLocked = locked;
      }
    });
    _controllers[index] = ctrl;
    return ctrl;
  }

  bool _locksPaging(int index, double scale) {
    if (scale <= 1.03) return false;
    final aspect = _aspectOf(index);
    if (aspect == null || !LongImageFit.isLong(aspect) || _viewport.isEmpty) {
      return true;
    }
    final readable = LongImageFit.readableScale(aspect, _viewport);
    return (scale - readable).abs() > 0.02;
  }

  bool _canPanHorizontally(int index, double dx) {
    final ctrl = _controllers[index];
    final aspect = _aspectOf(index);
    if (ctrl == null || aspect == null || _viewport.isEmpty) return false;
    final scale = ctrl.value.getMaxScaleOnAxis();
    if (scale <= 1.03) return false;
    final fitted = LongImageFit.fittedSize(aspect, _viewport);
    final extent = fitted.width * scale;
    if (extent <= _viewport.width + 0.5) return false;
    final origin = (_viewport.width - fitted.width) / 2;
    final minX = _viewport.width - scale * (origin + fitted.width);
    final maxX = -scale * origin;
    final tx = ctrl.value.getTranslation().x;
    if (dx > 0) return tx < maxX - 0.5;
    if (dx < 0) return tx > minX + 0.5;
    return false;
  }

  void _maybeAutoReadableLater(int index) {
    if (!mounted ||
        index != _index ||
        _autoScaled.contains(index) ||
        _userInteracted.contains(index)) {
      return;
    }
    final aspect = _aspectOf(index);
    final viewport = _viewport;
    if (aspect == null || viewport.isEmpty) return;
    _autoScaled.add(index);
    if (!LongImageFit.isLong(aspect)) return;
    final scale = LongImageFit.readableScale(aspect, viewport);
    if (scale <= 1.01) return;
    final ctrl = _controllerFor(index);
    ctrl.value = LongImageFit.topAligned(
      aspect: aspect,
      viewport: viewport,
      scale: scale,
    );
    _currentZoomed = true;
    _pageLocked = false;
  }

  static double _scaleOf(Matrix4 matrix) {
    final s = matrix.storage;
    return math.sqrt(s[0] * s[0] + s[1] * s[1]);
  }

  Matrix4 _clampMatrix(int index, Matrix4 matrix) {
    final aspect = _aspectOf(index);
    final viewport = _viewport;
    if (aspect == null || viewport.isEmpty) return matrix;
    final scale = _scaleOf(matrix);
    if (!scale.isFinite || scale <= 1.001) return Matrix4.identity();
    final fitted = LongImageFit.fittedSize(aspect, viewport);
    final t = matrix.getTranslation();
    final dx = LongImageFit.clampAxis(
      value: t.x,
      viewport: viewport.width,
      content: fitted.width,
      scale: scale,
    );
    final dy = LongImageFit.clampAxis(
      value: t.y,
      viewport: viewport.height,
      content: fitted.height,
      scale: scale,
    );
    return Matrix4.identity()
      ..translateByDouble(dx, dy, 0, 1)
      ..scaleByDouble(scale, scale, 1, 1);
  }

  // ---------------------------------------------------------------------------
  // 放大态统一平移引擎（1:1 严格跟手 + 物理摩擦惯性 + 贴边无缝衔接翻页）
  // ---------------------------------------------------------------------------

  void _onZoomPanDown(PointerDownEvent event) {
    _panPointers.add(event.pointer);
    if (_panPointers.length > 1) {
      _panPointer = null;
      _panActive = false;
      _panDelegated = false;
      _panVelocity = null;
      return;
    }
    _panFlingX.stop();
    _panFlingY.stop();
    final ctrl = _controllers[_index];
    final scale = ctrl?.value.getMaxScaleOnAxis() ?? 1.0;
    if (scale <= 1.03) return;
    _panPointer = event.pointer;
    _panStart = event.position;
    _panLast = event.position;
    _edgeOverscroll = Offset.zero;
    _panActive = false;
    _panDelegated = false;
    _panVelocity = VelocityTracker.withKind(event.kind)
      ..addPosition(event.timeStamp, event.position);
  }

  void _onZoomPanMove(PointerMoveEvent event) {
    if (event.pointer != _panPointer || _panPointers.length > 1) return;
    if (_dragState.value.dragging || _dismissing) return;
    if (_panDelegated) return;
    final ctrl = _controllers[_index];
    final scale = ctrl?.value.getMaxScaleOnAxis() ?? 1.0;
    if (scale <= 1.03) return;
    _panVelocity?.addPosition(event.timeStamp, event.position);

    if (!_panActive) {
      final total = event.position - _panStart;
      if (total.distance < kTouchSlop * 0.65) return;
      _zoomController.stop();
      if (total.dx.abs() > total.dy.abs() * 1.15 &&
          !_canPanHorizontally(_index, total.dx)) {
        _panDelegated = true;
        return;
      }
      _userInteracted.add(_index);
      _panActive = true;
      _panLast = event.position;
      _panBy(_index, total);
      return;
    }

    final delta = event.position - _panLast;
    _panLast = event.position;
    if (delta.dx.abs() > delta.dy.abs() * 1.15 &&
        !_canPanHorizontally(_index, delta.dx)) {
      _edgeOverscroll += delta;
      if (_edgeOverscroll.distance >= 12 &&
          _edgeOverscroll.dx.abs() > _edgeOverscroll.dy.abs() * 1.15) {
        _panDelegated = true;
        return;
      }
    } else {
      _edgeOverscroll = Offset.zero;
    }
    _panBy(_index, delta);
  }

  void _onZoomPanEnd(PointerEvent event) {
    _panPointers.remove(event.pointer);
    if (event.pointer != _panPointer) return;
    final wasActive = _panActive && !_panDelegated;
    final velocity = _panVelocity?.getVelocity() ?? Velocity.zero;
    _panPointer = null;
    _panActive = false;
    _panDelegated = false;
    _panVelocity = null;
    if (!wasActive || event is PointerCancelEvent) return;
    _startPanFling(velocity.pixelsPerSecond);
  }

  void _panBy(int index, Offset delta) {
    final controller = _controllers[index];
    final aspect = _aspectOf(index);
    final viewport = _viewport;
    if (controller == null || aspect == null || viewport.isEmpty) return;
    final matrix = controller.value;
    final scale = matrix.getMaxScaleOnAxis();
    if (scale <= 1.01) return;
    final fitted = LongImageFit.fittedSize(aspect, viewport);
    final origin = matrix.getTranslation();
    final dx = LongImageFit.clampAxis(
      value: origin.x + delta.dx,
      viewport: viewport.width,
      content: fitted.width,
      scale: scale,
    );
    final dy = LongImageFit.clampAxis(
      value: origin.y + delta.dy,
      viewport: viewport.height,
      content: fitted.height,
      scale: scale,
    );
    if ((dx - origin.x).abs() < 0.01 && (dy - origin.y).abs() < 0.01) return;
    controller.value = matrix.clone()..setTranslationRaw(dx, dy, 0);
  }

  void _startPanFling(Offset velocity) {
    final controller = _controllers[_index];
    final aspect = _aspectOf(_index);
    final viewport = _viewport;
    if (controller == null || aspect == null || viewport.isEmpty) return;
    final matrix = controller.value;
    final scale = matrix.getMaxScaleOnAxis();
    if (scale <= 1.01) return;
    final origin = matrix.getTranslation();
    _flingIndex = _index;
    _panFlingX.stop();
    _panFlingY.stop();
    if (velocity.dx.abs() >= 120 && _canPanHorizontally(_index, velocity.dx)) {
      _panFlingX.value = origin.x;
      _panFlingX.animateWith(
        FrictionSimulation(
          _ViewerMotionTokens.flingDrag,
          origin.x,
          velocity.dx.clamp(-4200.0, 4200.0),
          constantDeceleration: 0.0,
        ),
      );
    }
    if (velocity.dy.abs() >= 120) {
      _panFlingY.value = origin.y;
      _panFlingY.animateWith(
        FrictionSimulation(
          _ViewerMotionTokens.flingDrag,
          origin.y,
          velocity.dy.clamp(-4200.0, 4200.0),
          constantDeceleration: 0.0,
        ),
      );
    }
  }

  void _applyPanFling() {
    final controller = _controllers[_flingIndex];
    final aspect = _aspectOf(_flingIndex);
    final viewport = _viewport;
    if (controller == null || aspect == null || viewport.isEmpty) {
      _panFlingX.stop();
      _panFlingY.stop();
      return;
    }
    final matrix = controller.value;
    final scale = matrix.getMaxScaleOnAxis();
    final fitted = LongImageFit.fittedSize(aspect, viewport);
    final origin = matrix.getTranslation();

    final rawX = _panFlingX.isAnimating ? _panFlingX.value : origin.x;
    final rawY = _panFlingY.isAnimating ? _panFlingY.value : origin.y;
    final clampedX = LongImageFit.clampAxis(
      value: rawX,
      viewport: viewport.width,
      content: fitted.width,
      scale: scale,
    );
    final clampedY = LongImageFit.clampAxis(
      value: rawY,
      viewport: viewport.height,
      content: fitted.height,
      scale: scale,
    );
    if (_panFlingX.isAnimating && (clampedX - rawX).abs() > 0.5) {
      _panFlingX.stop();
    }
    if (_panFlingY.isAnimating && (clampedY - rawY).abs() > 0.5) {
      _panFlingY.stop();
    }
    controller.value = matrix.clone()..setTranslationRaw(clampedX, clampedY, 0);
  }

  void _applyZoom() {
    final index = _zoomingIndex;
    if (index == null) return;
    final controller = _controllers[index];
    if (controller == null) return;
    controller.value = Matrix4Tween(
      begin: _zoomFrom,
      end: _zoomTo,
    ).transform(_zoomCurve.value);
  }

  void _animateZoom(int index, Matrix4 target, {Duration? duration}) {
    _panFlingX.stop();
    _panFlingY.stop();
    final clamped = _clampMatrix(index, target);
    _zoomingIndex = index;
    _zoomFrom = _controllerFor(index).value.clone();
    _zoomTo = clamped;
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _controllerFor(index).value = clamped;
      return;
    }
    _zoomController.duration = duration ?? _ViewerMotionTokens.zoomDuration;
    _zoomController
      ..stop()
      ..value = 0
      ..forward();
  }

  void _onDoubleTap(int index, TapDownDetails details) {
    _userInteracted.add(index);
    final controller = _controllerFor(index);
    final scale = controller.value.getMaxScaleOnAxis();
    final aspect = _aspectOf(index);
    final viewport = _viewport;

    if (aspect != null && LongImageFit.isLong(aspect) && !viewport.isEmpty) {
      final readable = LongImageFit.readableScale(aspect, viewport);
      if ((scale - readable).abs() <= 0.15) {
        final targetScale = math.min(
          readable * 2.0,
          LongImageFit.maxScale(aspect, viewport),
        );
        final point = details.localPosition;
        final curT = controller.value.getTranslation();
        final ratio = targetScale / scale;
        final target = Matrix4.identity()
          ..translateByDouble(
            point.dx - (point.dx - curT.x) * ratio,
            point.dy - (point.dy - curT.y) * ratio,
            0,
            1,
          )
          ..scaleByDouble(targetScale, targetScale, 1, 1);
        _animateZoom(index, target);
      } else {
        _animateZoom(
          index,
          LongImageFit.topAligned(
            aspect: aspect,
            viewport: viewport,
            scale: readable,
          ),
        );
      }
      return;
    }

    if (scale > 1.06) {
      _animateZoom(index, Matrix4.identity());
      return;
    }
    const targetScale = _ViewerMotionTokens.doubleTapScale;
    final point = details.localPosition;
    final matrix = Matrix4.identity()
      ..translateByDouble(
        -point.dx * (targetScale - 1),
        -point.dy * (targetScale - 1),
        0,
        1,
      )
      ..scaleByDouble(targetScale, targetScale, 1, 1);
    _animateZoom(index, matrix);
  }

  void _onInteractionEnd(int index) {
    final ctrl = _controllers[index];
    if (ctrl == null) return;
    final scale = _scaleOf(ctrl.value);
    if (scale < _ViewerMotionTokens.pinchSnapThreshold) {
      if ((scale - 1.0).abs() > 0.002) {
        _animateZoom(
          index,
          Matrix4.identity(),
          duration: const Duration(milliseconds: 220),
        );
      }
      return;
    }
    final clamped = _clampMatrix(index, ctrl.value);
    final a = ctrl.value.getTranslation();
    final b = clamped.getTranslation();
    if ((a.x - b.x).abs() > 0.5 || (a.y - b.y).abs() > 0.5) {
      _animateZoom(
        index,
        clamped,
        duration: const Duration(milliseconds: 220),
      );
    }
  }

  // ---------------------------------------------------------------------------
  // 拖拽回弹与横向翻页弹簧同步
  // ---------------------------------------------------------------------------

  void _onDragSpringTick() {
    if (!mounted || _dismissing) return;
    final offset = Offset(_dragSpringX.value, _dragSpringY.value);
    if (!_dragSpringX.isAnimating && !_dragSpringY.isAnimating) {
      if (offset.distance < 1.0) {
        _dragState.value = _ViewerDragState.idle;
        return;
      }
    }
    _dragState.value = _ViewerDragState.fromOffset(offset, dragging: false);
  }

  void _onPageSpringTick() {
    if (!mounted || !_pageController.hasClients) return;
    final position = _pageController.position;
    final width = position.viewportDimension;
    if (width <= 0) return;
    final pageValue = _pageSpring.value;
    final maxPage = math.max(0, widget.urls.length - 1).toDouble();
    final clampedPage = pageValue.clamp(0.0, maxPage);
    final edgeOffset = (clampedPage - pageValue) * width;
    _pageEdgeOffset.value = edgeOffset;
    _pagePosition.value = clampedPage;
    _syncingPageFromSpring = true;
    try {
      position.jumpTo(
        (clampedPage * width).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ),
      );
    } finally {
      _syncingPageFromSpring = false;
    }
  }

  // ---------------------------------------------------------------------------
  // 看图页单指手势分发（原始指针事件，不进手势竞技场）
  // ---------------------------------------------------------------------------

  void _onViewerPointerDown(PointerDownEvent event) {
    _activePointers.add(event.pointer);
    if (_activePointers.length > 1) {
      _zoomController.stop();
      _cancelSinglePointerDrag();
      return;
    }
    if (PredictiveBack.coordinator.fallbackInProgress ||
        PredictiveBack.coordinator.isPointInArmedEdgeStrip(
          event.position,
          MediaQuery.sizeOf(context),
          Directionality.of(context),
        )) {
      return;
    }
    _panFlingX.stop();
    _panFlingY.stop();
    _dragSpringX.freeze();
    _dragSpringY.freeze();
    _dragPointer = event.pointer;
    _dragStart = event.position;
    _dragMode = _ViewerDragMode.none;
    _dragVelocity = VelocityTracker.withKind(event.kind)
      ..addPosition(event.timeStamp, event.position);
  }

  void _onViewerPointerMove(PointerMoveEvent event) {
    if (event.pointer != _dragPointer) return;
    if (PredictiveBack.coordinator.fallbackInProgress) {
      _cancelSinglePointerDrag();
      return;
    }
    _dragVelocity?.addPosition(event.timeStamp, event.position);
    if (_dragMode == _ViewerDragMode.none) {
      if (_dismissing) return;
      final delta = event.position - _dragStart;
      if (delta.distance < kTouchSlop) return;
      _zoomController.stop();
      if (delta.dx.abs() > delta.dy.abs()) {
        if (_canPanHorizontally(_index, delta.dx)) {
          _dragPointer = null;
          return;
        }
        _beginPageDrag(delta.dx);
      } else {
        _beginDismissDrag();
      }
      if (_dragMode == _ViewerDragMode.none) _dragPointer = null;
      return;
    }
    if (_dragMode == _ViewerDragMode.paging) {
      if (_activePointers.length > 1 || !_pageController.hasClients) return;
      _pageDragDx += event.delta.dx;
      final position = _pageController.position;
      final width = position.viewportDimension;
      if (width <= 0) return;
      final rawPage = (_pageDragStartPixels - _pageDragDx) / width;
      final maxPage = math.max(0, widget.urls.length - 1).toDouble();
      final rubberPage = _rubberBandPage(rawPage, maxPage);
      _pageSpring.jumpTo(rubberPage);
    } else if (_dragMode == _ViewerDragMode.dismiss) {
      if (!_dragState.value.dragging ||
          _currentZoomed ||
          _activePointers.length > 1) {
        return;
      }
      final current = _dragState.value.offset;
      final next = Offset(
        current.dx + event.delta.dx * _ViewerMotionTokens.dragHorizontalFactor,
        current.dy + event.delta.dy,
      );
      _dragState.value = _ViewerDragState.fromOffset(next, dragging: true);
    }
  }

  double _rubberBandPage(double value, double maxPage) {
    const limit = _ViewerMotionTokens.edgeRubberFraction;
    double elastic(double overshoot) {
      if (overshoot <= 0) return 0;
      return limit * (1.0 - 1.0 / (overshoot * 0.55 / limit + 1.0));
    }

    if (value < 0) return -elastic(-value);
    if (value > maxPage) return maxPage + elastic(value - maxPage);
    return value;
  }

  void _onViewerPointerUp(PointerUpEvent event) {
    _activePointers.remove(event.pointer);
    if (event.pointer != _dragPointer) return;
    final mode = _dragMode;
    final velocity = _dragVelocity?.getVelocity() ?? Velocity.zero;
    _dragPointer = null;
    _dragMode = _ViewerDragMode.none;
    _dragVelocity = null;
    if (mode == _ViewerDragMode.dismiss) {
      _finishDismiss(velocity.pixelsPerSecond);
    } else if (mode == _ViewerDragMode.paging) {
      _finishPageDrag(velocity.pixelsPerSecond.dx);
    }
  }

  void _onViewerPointerCancel(PointerCancelEvent event) {
    _activePointers.remove(event.pointer);
    if (event.pointer != _dragPointer) return;
    final mode = _dragMode;
    _dragPointer = null;
    _dragMode = _ViewerDragMode.none;
    _dragVelocity = null;
    if (mode == _ViewerDragMode.dismiss) {
      _springDragBack(Offset.zero);
    } else if (mode == _ViewerDragMode.paging) {
      _cancelPageDrag();
    }
  }

  void _cancelSinglePointerDrag() {
    final mode = _dragMode;
    _dragPointer = null;
    _dragMode = _ViewerDragMode.none;
    _dragVelocity = null;
    if (mode == _ViewerDragMode.dismiss) {
      _springDragBack(Offset.zero);
    } else if (mode == _ViewerDragMode.paging) {
      _cancelPageDrag();
    }
  }

  void _beginPageDrag(double dx) {
    if (_canPanHorizontally(_index, dx) ||
        _dismissing ||
        !_pageController.hasClients) {
      return;
    }
    _pageSpring.freeze();
    _dragMode = _ViewerDragMode.paging;
    _pageDragFromIndex = _index;
    _pageDragStartPixels = _pageController.position.pixels;
    _pageDragDx = 0;
  }

  void _beginDismissDrag() {
    if (_currentZoomed || _dismissing) return;
    _dragSpringX.freeze();
    _dragSpringY.freeze();
    _dragMode = _ViewerDragMode.dismiss;
    _dragState.value = _ViewerDragState.fromOffset(
      _dragState.value.offset,
      dragging: true,
    );
  }

  void _cancelPageDrag() {
    if (!_pageController.hasClients) return;
    final target = _index.toDouble();
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _pageSpring.jumpTo(target);
      return;
    }
    _pageSpring.springTo(target, _ViewerMotionTokens.pageCancelSpring);
  }

  void _finishPageDrag(double velocityX) {
    if (!_pageController.hasClients) return;
    final width = _pageController.position.viewportDimension;
    var target = _pageDragFromIndex;
    final threshold = width * _ViewerMotionTokens.pageCommitFraction;
    if (_pageDragDx < -threshold ||
        velocityX < -_ViewerMotionTokens.pageCommitVelocity) {
      target = _pageDragFromIndex + 1;
    } else if (_pageDragDx > threshold ||
        velocityX > _ViewerMotionTokens.pageCommitVelocity) {
      target = _pageDragFromIndex - 1;
    }
    target = target.clamp(0, widget.urls.length - 1);
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _pageSpring.jumpTo(target.toDouble());
      return;
    }
    final pageVelocity = width > 0
        ? (-velocityX / width).clamp(-10.0, 10.0)
        : 0.0;
    _pageSpring.springTo(
      target.toDouble(),
      _ViewerMotionTokens.pageSpring,
      initialVelocity: pageVelocity,
    );
  }

  void _finishDismiss(Offset velocity) {
    final drag = _dragState.value;
    if (!drag.dragging) return;
    final dy = drag.offset.dy;
    final vy = velocity.dy;
    final shouldDismiss =
        dy.abs() >= _ViewerMotionTokens.dismissDistance ||
        (dy.abs() >= 12 &&
            vy.abs() >= _ViewerMotionTokens.dismissVelocity &&
            vy.sign == dy.sign);
    if (shouldDismiss) {
      _dismissing = true;
      _prepareExitPlan(
        fromDrag: true,
        releaseVelocity: Offset(
          velocity.dx * _ViewerMotionTokens.dragHorizontalFactor,
          velocity.dy,
        ),
      );
      Navigator.of(context).maybePop();
      return;
    }
    _springDragBack(
      Offset(
        velocity.dx * _ViewerMotionTokens.dragHorizontalFactor,
        velocity.dy,
      ),
    );
  }

  void _springDragBack(Offset velocity) {
    final current = _dragState.value.offset;
    if (!_dragState.value.dragging && current == Offset.zero) return;
    _dragState.value = _ViewerDragState.fromOffset(current, dragging: false);
    if (current == Offset.zero) return;
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _dragState.value = _ViewerDragState.idle;
      return;
    }
    _dragSpringX.jumpTo(current.dx);
    _dragSpringY.jumpTo(current.dy);
    _dragSpringX.springTo(
      0.0,
      _ViewerMotionTokens.snapSpring,
      initialVelocity: velocity.dx.clamp(-1800.0, 1800.0),
    );
    _dragSpringY.springTo(
      0.0,
      _ViewerMotionTokens.snapSpring,
      initialVelocity: velocity.dy.clamp(-1800.0, 1800.0),
    );
  }

  // ---------------------------------------------------------------------------
  // 退出计划计算（精确接管锚点收合 / 无锚点柔和滑出 / 预测性返回无缝衔接）
  // ---------------------------------------------------------------------------

  bool _canReturnToAnchor(int index) {
    final ctrl = _controllers[index];
    final aspect = _aspectOf(index);
    if (ctrl == null) return true;
    final scale = ctrl.value.getMaxScaleOnAxis();
    if (aspect != null && LongImageFit.isLong(aspect) && !_viewport.isEmpty) {
      final readable = LongImageFit.readableScale(aspect, _viewport);
      final ty = ctrl.value.getTranslation().y;
      return (scale - readable).abs() <= 0.25 &&
          ty.abs() <= _viewport.height * 0.25;
    }
    return scale <= 1.25;
  }

  Rect _currentVisualRect({
    required double aspect,
    required Offset offset,
    required double scale,
  }) {
    final base = LongImageFit.restingRect(aspect, _viewport);
    final center = _viewport.center(Offset.zero) + offset;
    final baseCenter = base.center - _viewport.center(Offset.zero);
    return Rect.fromCenter(
      center: center + baseCenter * scale,
      width: base.width * scale,
      height: base.height * scale,
    );
  }

  void _prepareExitPlan({
    bool fromDrag = false,
    Offset releaseVelocity = Offset.zero,
    bool fromPredictive = false,
    double predictiveProgress = 0.0,
  }) {
    final bridge = _bridge;
    if (bridge == null) return;
    bridge.exitPlan?.dispose();
    bridge.exitPlan = null;

    if (_viewport.isEmpty || widget.urls.isEmpty) return;
    final tag = _tagAt(_index);
    final aspect = _aspectOf(_index);
    final isLong = aspect != null && LongImageFit.isLong(aspect);
    final drag = _dragState.value;

    final predP = fromPredictive ? predictiveProgress.clamp(0.0, 1.0) : 0.0;
    final startScale = fromPredictive
        ? (ui.lerpDouble(1.0, 0.90, predP) ?? 0.90)
        : drag.scale;
    final startRadius = fromPredictive ? (20.0 * predP) : 0.0;
    final startBackdrop = fromPredictive
        ? (1.0 - predP * 0.9).clamp(0.0, 1.0)
        : drag.backdropFactor;
    final startOffset = fromPredictive ? Offset.zero : drag.offset;

    final targetOrigin = (aspect != null && _canReturnToAnchor(_index))
        ? ImageOriginRegistry.measure(
            tag,
            preferredRoute: bridge.previousRoute,
            excludeRoute: bridge.selfRoute,
            requireVisible: true,
          )
        : null;

    final captured =
        ImageOriginRegistry.cloneImageFromContext(
          _pageImageKeys[_index]?.currentContext,
        ) ??
        ImageOriginRegistry.captureImage(
          tag,
          preferredRoute: bridge.previousRoute,
          excludeRoute: bridge.selfRoute,
        );

    final startRect = aspect != null
        ? _currentVisualRect(
            aspect: aspect,
            offset: startOffset,
            scale: startScale,
          )
        : (Offset.zero & _viewport);

    if (targetOrigin != null) {
      bridge.hideExitAnchor(tag);
      _phase = _TransitionPhase.closingAnchor;
      bridge.exitPlan = _ViewerExitPlan(
        toAnchor: true,
        startRect: startRect,
        startRadius: startRadius,
        startBackdrop: startBackdrop,
        releaseVelocity: releaseVelocity,
        fromDrag: fromDrag,
        fromPredictive: fromPredictive,
        predictiveStartValue: (1.0 - predP).clamp(0.001, 1.0),
        aspectRatio: aspect,
        isLong: isLong,
        targetOrigin: targetOrigin,
        capturedImage: captured,
        driftOffset: Offset.zero,
        endScaleRatio: 1.0,
      );
      return;
    }

    _phase = _TransitionPhase.closingSoft;
    final dirY = fromDrag ? (drag.offset.dy >= 0 ? 1.0 : -1.0) : 1.0;
    bridge.exitPlan = _ViewerExitPlan(
      toAnchor: false,
      startRect: startRect,
      startRadius: startRadius,
      startBackdrop: startBackdrop,
      releaseVelocity: releaseVelocity,
      fromDrag: fromDrag,
      fromPredictive: fromPredictive,
      predictiveStartValue: (1.0 - predP).clamp(0.001, 1.0),
      aspectRatio: aspect,
      isLong: isLong,
      targetOrigin: null,
      capturedImage: captured,
      driftOffset: Offset(
        0,
        fromDrag ? dirY * 88.0 : (fromPredictive ? 0.0 : 32.0),
      ),
      endScaleRatio: fromPredictive ? 0.82 / math.max(startScale, 0.01) : 0.88,
    );
  }

  void _recordResolvedAspect(int index, double aspect) {
    if (aspect <= 0 || !aspect.isFinite) return;
    final prev = _resolvedAspects[index];
    if (prev != null && (prev - aspect).abs() < 0.005) return;
    _resolvedAspects[index] = aspect;
    if (mounted && index == _index) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _maybeAutoReadableLater(index);
        final scale = _controllers[index]?.value.getMaxScaleOnAxis() ?? 1.0;
        _currentZoomed = scale > 1.03;
        _pageLocked = _locksPaging(index, scale);
      });
    }
  }

  // ---------------------------------------------------------------------------
  // 保存 / 分享 / 分享到 Obsidian / 更多菜单
  // ---------------------------------------------------------------------------

  String _extForUrl(String url, {Uint8List? bytes}) {
    if (bytes != null) {
      if (bytes.length >= 8 &&
          bytes[0] == 0x89 &&
          bytes[1] == 0x50 &&
          bytes[2] == 0x4E &&
          bytes[3] == 0x47) {
        return 'png';
      }
      if (bytes.length >= 6 &&
          bytes[0] == 0x47 &&
          bytes[1] == 0x49 &&
          bytes[2] == 0x46) {
        return 'gif';
      }
      if (bytes.length >= 12 &&
          bytes[0] == 0x52 &&
          bytes[1] == 0x49 &&
          bytes[2] == 0x46 &&
          bytes[3] == 0x46 &&
          bytes[8] == 0x57 &&
          bytes[9] == 0x45 &&
          bytes[10] == 0x42 &&
          bytes[11] == 0x50) {
        return 'webp';
      }
    }
    final lower = url.toLowerCase().split('?').first;
    if (lower.endsWith('.png')) return 'png';
    if (lower.endsWith('.gif')) return 'gif';
    if (lower.endsWith('.webp')) return 'webp';
    return 'jpg';
  }

  Future<Uint8List> _loadBytes(int index) async {
    final url = _urlAt(index);
    final bytes = await ImageDiskCache.load(url, headers: zhihuImageHeaders);
    if (bytes.isEmpty) throw StateError('下载图片失败');
    return bytes;
  }

  Future<void> _saveCurrent() async {
    if (_saving || _batchSaving || widget.urls.isEmpty) return;
    setState(() => _saving = true);
    try {
      final bytes = await _loadBytes(_index);
      final ext = _extForUrl(_urlAt(_index), bytes: bytes);
      await NativeChannels.saveImageToGallery(
        bytes,
        name: 'bifu_${DateTime.now().millisecondsSinceEpoch}.$ext',
      );
      if (mounted) showBifuToast(context, '无水印原图已保存到相册');
    } on Object catch (e) {
      if (mounted) showBifuToast(context, '保存失败：$e', level: BannerLevel.error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _saveAll() async {
    if (_saving || _batchSaving || widget.urls.isEmpty) return;
    setState(() {
      _batchSaving = true;
      _batchDone = 0;
      _batchTotal = widget.urls.length;
    });
    var ok = 0;
    var fail = 0;
    for (var i = 0; i < widget.urls.length; i++) {
      try {
        final bytes = await _loadBytes(i);
        final ext = _extForUrl(_urlAt(i), bytes: bytes);
        await NativeChannels.saveImageToGallery(
          bytes,
          name: 'bifu_${DateTime.now().millisecondsSinceEpoch}_$i.$ext',
        );
        ok++;
      } on Object {
        fail++;
      }
      if (mounted) setState(() => _batchDone = i + 1);
    }
    if (mounted) {
      setState(() => _batchSaving = false);
      showBifuToast(
        context,
        fail == 0 ? '已保存全部 $ok 张图片到相册' : '保存完成：成功 $ok 张，失败 $fail 张',
        level: fail == 0 ? BannerLevel.info : BannerLevel.warning,
      );
    }
  }

  Future<void> _shareCurrent() async {
    if (_sharing || widget.urls.isEmpty) return;
    setState(() => _sharing = true);
    try {
      final bytes = await _loadBytes(_index);
      final ext = _extForUrl(_urlAt(_index), bytes: bytes);
      final ok = await NativeChannels.shareImage(
        bytes,
        name: 'bifu_share_${DateTime.now().millisecondsSinceEpoch}.$ext',
      );
      if (!ok && mounted) {
        showBifuToast(context, '当前环境不支持分享图片', level: BannerLevel.warning);
      }
    } on Object catch (e) {
      if (mounted) showBifuToast(context, '分享失败：$e', level: BannerLevel.error);
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  /// Issue #2：把当前图片 / 全部图片以附件形式交给系统分享面板，
  /// 接收方选择 Obsidian 后会导入 vault 的附件目录。
  Future<void> _shareToObsidian({required bool all}) async {
    if (_sharing || widget.urls.isEmpty) return;
    setState(() => _sharing = true);
    try {
      final indexes = all
          ? [for (var i = 0; i < widget.urls.length; i++) i]
          : [_index];
      final images = <Uint8List>[];
      final names = <String>[];
      for (final i in indexes) {
        try {
          final bytes = await _loadBytes(i);
          images.add(Uint8List.fromList(bytes));
          names.add(
            'bifu_${DateTime.now().millisecondsSinceEpoch}_$i.${_extForUrl(_urlAt(i), bytes: bytes)}',
          );
        } on Object {
          // 单张失败不影响其他图片分享
        }
      }
      if (images.isEmpty) {
        if (mounted) {
          showBifuToast(context, '图片加载失败，无法分享', level: BannerLevel.error);
        }
        return;
      }
      final ok = await NativeChannels.shareImages(
        images,
        names: names,
        subject: 'Bifu 图片',
      );
      if (!mounted) return;
      if (!ok) {
        showBifuToast(context, '当前环境不支持分享图片', level: BannerLevel.warning);
      } else if (images.length > 1) {
        showBifuToast(
          context,
          '已附上 ${images.length} 张图片 · 在分享面板中选择 Obsidian 即可导入',
        );
      }
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  Future<void> _showActions() async {
    if (widget.urls.isEmpty) return;
    final choice = await showBifuChoices<String>(
      context,
      title: widget.urls.length > 1
          ? '图片 ${_index + 1}/${widget.urls.length}'
          : '图片操作',
      actionIcons: true,
      mediaSurface: true,
      choices: [
        const BifuChoice(value: 'save', label: '保存无水印原图到相册'),
        if (widget.urls.length > 1)
          BifuChoice(
            value: 'save_all',
            label: '保存全部（${widget.urls.length} 张）',
          ),
        const BifuChoice(value: 'share', label: '系统分享图片'),
        const BifuChoice(value: 'obsidian', label: '分享到 Obsidian（当前图片）'),
        if (widget.urls.length > 1)
          BifuChoice(
            value: 'obsidian_all',
            label: '分享到 Obsidian（全部 ${widget.urls.length} 张）',
          ),
        const BifuChoice(value: 'copy', label: '复制图片链接'),
      ],
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'save':
        await _saveCurrent();
      case 'save_all':
        await _saveAll();
      case 'share':
        await _shareCurrent();
      case 'obsidian':
        await _shareToObsidian(all: false);
      case 'obsidian_all':
        await _shareToObsidian(all: true);
      case 'copy':
        await Clipboard.setData(ClipboardData(text: _rawUrlAt(_index)));
        if (mounted) showBifuToast(context, '已复制图片链接');
    }
  }

  // ---------------------------------------------------------------------------
  // 构建与过渡层
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final routeAnim = widget.routeAnimation ?? kAlwaysCompleteAnimation;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final bridge = _bridge;

    // 独立全屏路由没有 Scaffold/PrismScaffold 的 DefaultTextStyle，
    // 显式指定白色无下划线正文样式，避免继承黄色双下划线 48px 回退样式。
    final viewerTextStyle = AppTextStyle.body
        .of(context)
        .copyWith(
          color: const Color(0xFFFFFFFF),
          decoration: TextDecoration.none,
        );

    final pagerCanvas = LayoutBuilder(
      builder: (context, constraints) {
        _viewport = constraints.biggest;
        return ValueListenableBuilder<double>(
          valueListenable: _pageEdgeOffset,
          builder: (context, edgeDx, child) =>
              Transform.translate(offset: Offset(edgeDx, 0), child: child),
          child: NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (!_syncingPageFromSpring && _pageController.hasClients) {
                _pagePosition.value =
                    _pageController.page ?? _index.toDouble();
              }
              return false;
            },
            child: PageView.builder(
              controller: _pageController,
              physics: const NeverScrollableScrollPhysics(),
              clipBehavior: Clip.hardEdge,
              itemCount: widget.urls.length,
              onPageChanged: (index) {
                if (index == _index) return;
                final prevIndex = _index;
                _panFlingX.stop();
                _panFlingY.stop();
                // 切走后静默复位普通放大图，避免滑回来仍停留在局部角落；长图保留可读状态。
                if (!_isLongImage(prevIndex)) {
                  _controllers[prevIndex]?.value = Matrix4.identity();
                }
                final nextCtrl = _controllers[index];
                final scale = nextCtrl?.value.getMaxScaleOnAxis() ?? 1.0;
                setState(() {
                  _index = index;
                  _currentZoomed = scale > 1.03;
                  _pageLocked = _locksPaging(index, scale);
                });
                _prefetchNeighbors(index);
                _maybeAutoReadableLater(index);
              },
              itemBuilder: (context, index) =>
                  _buildPageWithGap(context, index),
            ),
          ),
        );
      },
    );

    final interactiveLayer = ValueListenableBuilder<_ViewerDragState>(
      valueListenable: _dragState,
      child: pagerCanvas,
      builder: (context, drag, child) => Transform.translate(
        offset: drag.offset,
        child: Transform.scale(scale: drag.scale, child: child),
      ),
    );

    return DefaultTextStyle(
      style: viewerTextStyle,
      child: AnimatedBuilder(
        animation: routeAnim,
        builder: (context, _) {
          final rawT = disableAnimations ? 1.0 : routeAnim.value.clamp(0.0, 1.0);
          final predictivePreview = bridge?.predictiveActive ?? false;
          final exitPlan = bridge?.exitPlan;
          final isClosing = exitPlan != null && rawT < 1.0 && !predictivePreview;
          final isOpening =
              !_openCompleted &&
              !isClosing &&
              !predictivePreview &&
              rawT < 1.0 &&
              widget.routeAnimation != null;

          final effectiveViewport = _viewport.isEmpty
              ? MediaQuery.sizeOf(context)
              : _viewport;
          final openAspect = isOpening ? _aspectOf(_safeInitialIndex) : null;
          final openHasAnchor =
              isOpening &&
              (bridge?.hasOpenOrigin ?? false) &&
              openAspect != null &&
              !effectiveViewport.isEmpty;

          if (isOpening) {
            _phase = openHasAnchor
                ? _TransitionPhase.opening
                : _TransitionPhase.idle;
          } else if (!isClosing && !predictivePreview) {
            _phase = _TransitionPhase.idle;
          }

          final inShuttle =
              (openHasAnchor && isOpening) ||
              (isClosing &&
                  exitPlan.toAnchor &&
                  exitPlan.capturedImage?.image != null);

          final double routeBackdrop;
          if (predictivePreview) {
            routeBackdrop = (1.0 - (1.0 - rawT) * 0.9).clamp(0.0, 1.0);
          } else if (isClosing) {
            final startVal = exitPlan.fromPredictive
                ? exitPlan.predictiveStartValue
                : 1.0;
            final u = (1.0 - (rawT / startVal)).clamp(0.0, 1.0);
            routeBackdrop = (exitPlan.startBackdrop * (1.0 - u)).clamp(0.0, 1.0);
          } else if (isOpening) {
            routeBackdrop = _ViewerMotionTokens.openCurve.transform(rawT);
          } else {
            routeBackdrop = 1.0;
          }

          final double chromeRouteAlpha;
          if (disableAnimations) {
            chromeRouteAlpha = 1.0;
          } else if (isClosing || predictivePreview) {
            chromeRouteAlpha = ((rawT - 0.55) / 0.45).clamp(0.0, 1.0);
          } else if (isOpening) {
            final t = _ViewerMotionTokens.openCurve.transform(rawT);
            chromeRouteAlpha = ((t - 0.45) / 0.55).clamp(0.0, 1.0);
          } else {
            chromeRouteAlpha = 1.0;
          }

          Widget body = Visibility(
            visible: !inShuttle,
            maintainState: true,
            maintainSize: true,
            maintainAnimation: true,
            child: interactiveLayer,
          );

          if (!inShuttle && predictivePreview) {
            final p = (1.0 - rawT).clamp(0.0, 1.0);
            final previewScale = ui.lerpDouble(1.0, 0.90, p) ?? 0.90;
            final previewRadius = 20.0 * p;
            body = Transform.scale(
              scale: previewScale,
              child: previewRadius > 0.1
                  ? ClipRSuperellipse(
                      borderRadius: BorderRadius.circular(previewRadius),
                      child: body,
                    )
                  : body,
            );
          } else if (!inShuttle && isClosing && !exitPlan.toAnchor) {
            final startVal = exitPlan.fromPredictive
                ? exitPlan.predictiveStartValue
                : 1.0;
            final rawU = (1.0 - (rawT / startVal)).clamp(0.0, 1.0);
            final u = _ViewerMotionTokens.exitCurve.transform(rawU);
            final drift = Offset.lerp(Offset.zero, exitPlan.driftOffset, u)!;
            final scaleRatio =
                ui.lerpDouble(1.0, exitPlan.endScaleRatio, u) ?? 1.0;
            final opacity = (1.0 - u).clamp(0.0, 1.0);
            final radius = exitPlan.fromPredictive
                ? (ui.lerpDouble(exitPlan.startRadius, 24.0, u) ?? 24.0)
                : 0.0;
            body = Opacity(
              opacity: opacity,
              child: Transform.translate(
                offset: drift,
                child: Transform.scale(
                  scale: scaleRatio,
                  child: radius > 0.1
                      ? ClipRSuperellipse(
                          borderRadius: BorderRadius.circular(radius),
                          child: body,
                        )
                      : body,
                ),
              ),
            );
          } else if (!inShuttle && isOpening && !openHasAnchor) {
            final t = _ViewerMotionTokens.openCurve.transform(rawT);
            body = Opacity(
              opacity: t.clamp(0.0, 1.0),
              child: Transform.scale(
                scale: ui.lerpDouble(0.94, 1.0, t) ?? 1.0,
                child: body,
              ),
            );
          }

          Widget? shuttleOverlay;
          if (openHasAnchor && isOpening) {
            final origin = bridge!.openOrigin!;
            final t = _ViewerMotionTokens.openCurve.transform(rawT);
            final dstRect = LongImageFit.restingRect(
              openAspect,
              effectiveViewport,
            );
            final isLong = LongImageFit.isLong(openAspect);
            final rect = Rect.lerp(origin.rect, dstRect, t)!;
            final radius = ui.lerpDouble(origin.cornerRadius, 0.0, t) ?? 0.0;
            final align = isLong
                ? Alignment.lerp(Alignment.center, Alignment.topCenter, t)!
                : Alignment.center;
            shuttleOverlay = _CropBoxShuttle(
              rect: rect,
              cornerRadius: radius,
              alignment: align,
              capturedImage: bridge.openThumb?.image,
              fallbackUrl: _thumbUrlAt(_safeInitialIndex).isNotEmpty
                  ? _thumbUrlAt(_safeInitialIndex)
                  : _urlAt(_safeInitialIndex),
            );
          } else if (isClosing &&
              exitPlan.toAnchor &&
              exitPlan.targetOrigin != null) {
            final target = exitPlan.targetOrigin!;
            final startVal = exitPlan.fromPredictive
                ? exitPlan.predictiveStartValue
                : 1.0;
            final rawU = (1.0 - (rawT / startVal)).clamp(0.0, 1.0);
            final rect = _computeExitRect(exitPlan, target.rect, rawU);
            final curveU = _ViewerMotionTokens.exitCurve.transform(rawU);
            final radius =
                ui.lerpDouble(
                  exitPlan.startRadius,
                  target.cornerRadius,
                  curveU,
                ) ??
                target.cornerRadius;
            final align = exitPlan.isLong
                ? Alignment.lerp(Alignment.topCenter, Alignment.center, curveU)!
                : Alignment.center;
            shuttleOverlay = _CropBoxShuttle(
              rect: rect,
              cornerRadius: radius,
              alignment: align,
              capturedImage: exitPlan.capturedImage?.image,
              fallbackUrl: _thumbUrlAt(_index).isNotEmpty
                  ? _thumbUrlAt(_index)
                  : _urlAt(_index),
            );
          }

          return Stack(
            children: [
              Positioned.fill(
                child: ValueListenableBuilder<_ViewerDragState>(
                  valueListenable: _dragState,
                  builder: (context, drag, _) {
                    final alpha = (routeBackdrop * drag.backdropFactor).clamp(
                      0.0,
                      1.0,
                    );
                    return ColoredBox(color: Color.fromRGBO(0, 0, 0, alpha));
                  },
                ),
              ),
              Positioned.fill(child: body),
              ?shuttleOverlay,
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                child: _ChromeOverlay(
                  visibleListenable: _chromeVisible,
                  dragListenable: _dragState,
                  dismissing: _dismissing || isClosing,
                  routeAlpha: chromeRouteAlpha,
                  child: _TopBar(
                    index: _index,
                    total: widget.urls.length,
                    saving: _saving,
                    sharing: _sharing,
                    onSave: _saveCurrent,
                    onShare: _shareCurrent,
                    onMore: _showActions,
                  ),
                ),
              ),
              if (widget.urls.length > 1)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: MediaQuery.paddingOf(context).bottom + 14,
                  child: _ChromeOverlay(
                    visibleListenable: _chromeVisible,
                    dragListenable: _dragState,
                    dismissing: _dismissing || isClosing,
                    routeAlpha: chromeRouteAlpha,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: _SaveAllPill(
                              total: widget.urls.length,
                              saving: _batchSaving,
                              current: _batchDone,
                              savingTotal: _batchTotal,
                              onTap: _saveAll,
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        IgnorePointer(
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              for (
                                var i = 0;
                                i < math.min(widget.urls.length, 12);
                                i++
                              )
                                AnimatedContainer(
                                  duration: const Duration(milliseconds: 200),
                                  curve: Curves.easeOutCubic,
                                  width: i == _index ? 16 : 6,
                                  height: 6,
                                  margin: const EdgeInsets.symmetric(
                                    horizontal: 3,
                                  ),
                                  decoration: ShapeDecoration(
                                    color: i == _index
                                        ? const Color(0xFFFFFFFF)
                                        : const Color(0x66FFFFFF),
                                    shape: AppShape.full,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Rect _computeExitRect(_ViewerExitPlan plan, Rect target, double rawU) {
    if (!plan.fromDrag) {
      return Rect.lerp(plan.startRect, target, rawU)!;
    }
    final elapsedSec =
        rawU * (_ViewerMotionTokens.dragExitDuration.inMilliseconds / 1000.0);
    if (rawU >= 0.995) return target;
    final spring = _ViewerMotionTokens.closeSpring;
    final startC = plan.startRect.center;
    final targetC = target.center;
    final vx = plan.releaseVelocity.dx.clamp(-1600.0, 1600.0);
    final vy = plan.releaseVelocity.dy.clamp(-1600.0, 1600.0);
    final cx = SpringSimulation(
      spring,
      startC.dx,
      targetC.dx,
      vx,
    ).x(elapsedSec);
    final cy = SpringSimulation(
      spring,
      startC.dy,
      targetC.dy,
      vy,
    ).x(elapsedSec);
    final sizeT = SpringSimulation(
      spring,
      0.0,
      1.0,
      0.0,
    ).x(elapsedSec).clamp(0.0, 1.0);
    final w = ui.lerpDouble(plan.startRect.width, target.width, sizeT)!;
    final h = ui.lerpDouble(plan.startRect.height, target.height, sizeT)!;
    return Rect.fromCenter(center: Offset(cx, cy), width: w, height: h);
  }

  Widget _buildPageWithGap(BuildContext context, int index) {
    final page = _buildPage(context, index);
    if (widget.urls.length <= 1) return page;
    return ValueListenableBuilder<double>(
      valueListenable: _pagePosition,
      child: page,
      builder: (context, pos, child) {
        final shift = (index - pos) * _ViewerMotionTokens.pageGap;
        if (shift.abs() < 0.01) return child!;
        return Transform.translate(offset: Offset(shift, 0), child: child);
      },
    );
  }

  Widget _buildPage(BuildContext context, int index) {
    final url = _urlAt(index);
    final rawUrl = _rawUrlAt(index);
    final thumbUrl = _thumbUrlAt(index);
    final knownAspect = _aspectOf(index);
    final imageKey = _pageImageKeys.putIfAbsent(index, () => GlobalKey());
    final initialThumb =
        index == _safeInitialIndex && _phase != _TransitionPhase.closingAnchor
        ? _bridge?.openThumb?.image
        : null;

    Widget imageLayer = KeyedSubtree(
      key: imageKey,
      child: _ProgressiveViewerImage(
        thumbUrl: thumbUrl,
        largeUrl: url,
        fit: knownAspect != null ? BoxFit.cover : BoxFit.contain,
        initialThumbImage: initialThumb,
        transformController: _controllerFor(index),
        viewportSize: _viewport,
        onResolvedSize: (width, height) {
          if (width > 0 && height > 0) {
            ImageDimensionHint.record(url, width, height);
            ImageDimensionHint.record(rawUrl, width, height);
            _recordResolvedAspect(index, width / height);
          }
        },
      ),
    );

    final content = (knownAspect != null && knownAspect > 0)
        ? AspectRatio(aspectRatio: knownAspect, child: imageLayer)
        : imageLayer;

    final viewer = InteractiveViewer(
      transformationController: _controllerFor(index),
      // 放大态单指平移统一交给外层 Listener（1:1 跟手、真实内容边界、物理摩擦滑行、贴边翻页）。
      panEnabled: false,
      minScale: _ViewerMotionTokens.pinchMinScale,
      maxScale: knownAspect == null
          ? LongImageFit.defaultMaxScale
          : LongImageFit.maxScale(knownAspect, _viewport),
      onInteractionStart: (details) {
        _userInteracted.add(index);
        _panFlingX.stop();
        _panFlingY.stop();
        if (details.pointerCount >= 2) {
          _zoomController.stop();
        }
      },
      onInteractionEnd: (_) => _onInteractionEnd(index),
      child: Center(child: content),
    );

    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (e) {
        _onViewerPointerDown(e);
        _onZoomPanDown(e);
      },
      onPointerMove: (e) {
        _onViewerPointerMove(e);
        _onZoomPanMove(e);
      },
      onPointerUp: (e) {
        _onViewerPointerUp(e);
        _onZoomPanEnd(e);
      },
      onPointerCancel: (e) {
        _onViewerPointerCancel(e);
        _onZoomPanEnd(e);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _chromeVisible.value = !_chromeVisible.value,
        onLongPress: _showActions,
        onDoubleTapDown: (details) => _onDoubleTap(index, details),
        onDoubleTap: () {},
        child: viewer,
      ),
    );
  }
}

/// 单阶段裁切盒过渡层：矩形、圆角与裁切对齐同步插值，首帧零闪烁、落位零跳变。
class _CropBoxShuttle extends StatelessWidget {
  const _CropBoxShuttle({
    required this.rect,
    required this.cornerRadius,
    required this.alignment,
    this.capturedImage,
    this.fallbackUrl = '',
  });

  final Rect rect;
  final double cornerRadius;
  final Alignment alignment;
  final ui.Image? capturedImage;
  final String fallbackUrl;

  @override
  Widget build(BuildContext context) {
    final image = capturedImage;
    Widget content;
    if (image != null) {
      content = RawImage(
        image: image,
        fit: BoxFit.cover,
        alignment: alignment,
        filterQuality: FilterQuality.medium,
      );
    } else if (fallbackUrl.isNotEmpty) {
      content = Image(
        image: BifuNetworkImage(fallbackUrl, headers: zhihuImageHeaders),
        fit: BoxFit.cover,
        alignment: alignment,
        filterQuality: FilterQuality.medium,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => const ColoredBox(color: Color(0xFF111111)),
      );
    } else {
      content = const ColoredBox(color: Color(0xFF111111));
    }
    if (cornerRadius > 0.1) {
      content = ClipRSuperellipse(
        borderRadius: BorderRadius.circular(cornerRadius),
        child: content,
      );
    } else {
      content = ClipRect(child: content);
    }
    return Positioned.fromRect(
      rect: rect,
      child: IgnorePointer(child: content),
    );
  }
}

/// 合并路由淡入、拖拽隐藏与点击显隐的单层顶底栏透明容器。
class _ChromeOverlay extends StatelessWidget {
  const _ChromeOverlay({
    required this.visibleListenable,
    required this.dragListenable,
    required this.dismissing,
    required this.routeAlpha,
    required this.child,
  });

  final ValueNotifier<bool> visibleListenable;
  final ValueNotifier<_ViewerDragState> dragListenable;
  final bool dismissing;
  final double routeAlpha;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([visibleListenable, dragListenable]),
      child: child,
      builder: (context, inner) {
        final show =
            visibleListenable.value &&
            !dragListenable.value.dragging &&
            !dismissing;
        final alpha = show ? routeAlpha : 0.0;
        return IgnorePointer(
          ignoring: alpha < 0.2,
          child: AnimatedOpacity(
            opacity: alpha,
            duration: _ViewerMotionTokens.chromeDuration,
            curve: Curves.easeOut,
            child: inner,
          ),
        );
      },
    );
  }
}

/// 渐进式看图组件（对齐 Hobo v2.1.0 设计）：
/// - 不加模糊遮罩、不加菊花/进度条/文件大小；
/// - 原图尚未出首帧时静置清晰未模糊的已缓存缩略图（或首帧锚点位图），杜绝黑闪；
/// - 高清帧就绪后当帧直接覆盖，并按需接入 [TiledLongImageView] 超长图分块解码。
class _ProgressiveViewerImage extends StatefulWidget {
  const _ProgressiveViewerImage({
    required this.thumbUrl,
    required this.largeUrl,
    required this.fit,
    this.initialThumbImage,
    this.transformController,
    this.viewportSize = Size.zero,
    this.onResolvedSize,
  });

  final String thumbUrl;
  final String largeUrl;
  final BoxFit fit;
  final ui.Image? initialThumbImage;
  final TransformationController? transformController;
  final Size viewportSize;
  final void Function(int width, int height)? onResolvedSize;

  @override
  State<_ProgressiveViewerImage> createState() =>
      _ProgressiveViewerImageState();
}

class _ProgressiveViewerImageState extends State<_ProgressiveViewerImage> {
  bool _largeLoaded = false;
  int _naturalWidth = 0;
  int _naturalHeight = 0;
  File? _tiledFile;
  ImageStream? _stream;
  ImageStreamListener? _listener;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolveNaturalSize();
  }

  @override
  void didUpdateWidget(covariant _ProgressiveViewerImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.largeUrl != widget.largeUrl ||
        oldWidget.thumbUrl != widget.thumbUrl) {
      _largeLoaded = false;
      _naturalWidth = 0;
      _naturalHeight = 0;
      _tiledFile = null;
      _resolveNaturalSize();
    }
  }

  @override
  void dispose() {
    _detachStream();
    super.dispose();
  }

  void _detachStream() {
    if (_stream != null && _listener != null) {
      _stream!.removeListener(_listener!);
    }
    _stream = null;
    _listener = null;
  }

  void _resolveNaturalSize() {
    _detachStream();
    if (widget.onResolvedSize == null || widget.largeUrl.isEmpty) return;
    final provider = BifuNetworkImage(
      widget.largeUrl,
      headers: zhihuImageHeaders,
    );
    final stream = provider.resolve(createLocalImageConfiguration(context));
    final listener = ImageStreamListener((info, _) {
      final w = info.image.width;
      final h = info.image.height;
      widget.onResolvedSize?.call(w, h);
      final lower = widget.largeUrl.toLowerCase().split('?').first;
      if (shouldUseTiledLongImage(w, h) && !lower.endsWith('.gif')) {
        final targetUrl = widget.largeUrl;
        unawaited(
          ImageDiskCache.cachedFileOf(targetUrl).then((file) {
            if (!mounted || widget.largeUrl != targetUrl || file == null) {
              return;
            }
            setState(() {
              _naturalWidth = w;
              _naturalHeight = h;
              _tiledFile = file;
            });
          }),
        );
      }
    }, onError: (_, _) {});
    stream.addListener(listener);
    _stream = stream;
    _listener = listener;
  }

  @override
  Widget build(BuildContext context) {
    final hasSeparateThumb =
        widget.thumbUrl.isNotEmpty && widget.thumbUrl != widget.largeUrl;
    final largeUrl = widget.largeUrl;
    if (largeUrl.isEmpty) {
      return const ColoredBox(color: Color(0xFF111111));
    }
    final thumbBase = widget.initialThumbImage;
    final baseStack = Stack(
      fit: StackFit.expand,
      children: [
        if (!_largeLoaded && thumbBase != null)
          RawImage(
            image: thumbBase,
            fit: widget.fit,
            filterQuality: FilterQuality.medium,
          )
        else if (!_largeLoaded && hasSeparateThumb)
          Image(
            image: BifuNetworkImage(
              widget.thumbUrl,
              headers: zhihuImageHeaders,
            ),
            fit: widget.fit,
            filterQuality: FilterQuality.medium,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) =>
                const ColoredBox(color: Color(0xFF111111)),
          ),
        Image(
          image: BifuNetworkImage(largeUrl, headers: zhihuImageHeaders),
          fit: widget.fit,
          filterQuality: FilterQuality.medium,
          gaplessPlayback: true,
          frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
            final ready = wasSynchronouslyLoaded || frame != null;
            if (!ready) {
              return (thumbBase != null || hasSeparateThumb)
                  ? const SizedBox.shrink()
                  : const ColoredBox(color: Color(0xFF111111));
            }
            if (!_largeLoaded) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && !_largeLoaded) {
                  setState(() => _largeLoaded = true);
                }
              });
            }
            return child;
          },
          errorBuilder: (context, error, stack) {
            if (thumbBase != null) {
              return RawImage(
                image: thumbBase,
                fit: widget.fit,
                filterQuality: FilterQuality.medium,
              );
            }
            if (hasSeparateThumb) {
              return RemoteImage(
                url: widget.thumbUrl,
                fit: widget.fit,
                respectDataSaver: false,
              );
            }
            return const ColoredBox(
              color: Color(0xFF111111),
              child: Center(
                child: GlyphIcon(
                  Glyphs.eyeOff,
                  size: 24,
                  color: Color(0x99FFFFFF),
                ),
              ),
            );
          },
        ),
      ],
    );
    if (_largeLoaded &&
        _tiledFile != null &&
        shouldUseTiledLongImage(_naturalWidth, _naturalHeight)) {
      return TiledLongImageView(
        filePath: _tiledFile!.path,
        width: _naturalWidth,
        height: _naturalHeight,
        transformController: widget.transformController,
        viewportSize: widget.viewportSize,
        fallback: baseStack,
      );
    }
    return baseStack;
  }
}

class _SaveAllPill extends StatelessWidget {
  const _SaveAllPill({
    required this.total,
    required this.saving,
    required this.current,
    required this.savingTotal,
    required this.onTap,
  });

  final int total;
  final bool saving;
  final int current;
  final int savingTotal;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final activeColor = context.colorScheme.primary;
    final label = saving
        ? '保存中 $current/${savingTotal > 0 ? savingTotal : total}'
        : '保存全部 ($total)';
    return Semantics(
      button: true,
      label: saving ? label : '一键保存所有图片（$total 张）',
      child: BifuGlassSurface(
        pill: true,
        mediaDark: true,
        tint: saving ? activeColor : null,
        tintAlpha: saving ? 0.72 : 0.44,
        child: BifuTapSurface(
          pill: true,
          onPressed: onTap,
          child: SizedBox(
            height: 36,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (saving)
                    const ActivityIndicator(size: 14, color: Color(0xFFFFFFFF))
                  else
                    const GlyphIcon(
                      BifuGlyphs.download,
                      size: 16,
                      color: Color(0xFFFFFFFF),
                    ),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: AppTextStyle.caption1
                        .of(context)
                        .copyWith(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: const Color(0xFFFFFFFF),
                        ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.index,
    required this.total,
    required this.saving,
    required this.sharing,
    required this.onSave,
    required this.onShare,
    required this.onMore,
  });

  final int index;
  final int total;
  final bool saving;
  final bool sharing;
  final VoidCallback onSave;
  final VoidCallback onShare;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    return Container(
      padding: EdgeInsets.fromLTRB(8, top + 4, 8, 12),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xB3000000), Color(0x00000000)],
        ),
      ),
      child: Row(
        children: [
          BifuGlassSurface(
            pill: true,
            mediaDark: true,
            tintAlpha: 0.36,
            child: IconButton(
              onPressed: () => Navigator.of(context).maybePop(),
              tooltip: '关闭',
              icon: const GlyphIcon(
                Glyphs.close,
                size: 24,
                color: Color(0xFFFFFFFF),
              ),
            ),
          ),
          const Spacer(),
          BifuGlassSurface(
            pill: true,
            mediaDark: true,
            tintAlpha: 0.36,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Text(
                '${index + 1} / $total',
                style: const TextStyle(
                  color: Color(0xFFFFFFFF),
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          const Spacer(),
          BifuGlassSurface(
            pill: true,
            mediaDark: true,
            tintAlpha: 0.36,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  // 保持可点，重复点击由 _shareCurrent / _saveCurrent 内部守卫挡住。
                  onPressed: onShare,
                  tooltip: '分享图片',
                  icon: sharing
                      ? const ActivityIndicator(
                          size: 18,
                          color: Color(0xFFFFFFFF),
                        )
                      : const GlyphIcon(
                          BifuGlyphs.share,
                          size: 20,
                          color: Color(0xFFFFFFFF),
                        ),
                ),
                IconButton(
                  onPressed: onSave,
                  tooltip: '保存图片',
                  icon: saving
                      ? const ActivityIndicator(
                          size: 18,
                          color: Color(0xFFFFFFFF),
                        )
                      : const GlyphIcon(
                          BifuGlyphs.download,
                          size: 21,
                          color: Color(0xFFFFFFFF),
                        ),
                ),
                IconButton(
                  onPressed: onMore,
                  tooltip: '更多选项',
                  icon: const GlyphIcon(
                    BifuGlyphs.more,
                    size: 21,
                    color: Color(0xFFFFFFFF),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
