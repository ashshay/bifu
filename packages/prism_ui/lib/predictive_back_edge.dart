import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart' show SwipeEdge;
import 'package:flutter/widgets.dart';

import 'predictive_back.dart';

/// Where the host has excused an edge from the system, this drives the same
/// predictive back preview from the raw touches that arrive instead.
///
/// Put it around the navigator. It only listens in a narrow strip at each
/// edge, and only while [armed] answers true, so a device whose ROM reports
/// real progress keeps the platform's own gesture and this never sees a
/// pointer. A drag it starts reports progress to [PredictiveBack] exactly as
/// the system would, so every surface previews through one implementation.
///
/// The strip is narrower than the exclusion rect on purpose: the host excuses
/// the edge so touches get here at all, and this takes over the ones that
/// read as a back.
class PredictiveBackEdgeDetector extends StatefulWidget {
  const PredictiveBackEdgeDetector({
    super.key,
    required this.child,
    this.armed = true,
    this.canFallbackPop,
    this.edgeWidth = 24,
    this.armExtent = double.infinity,
    this.commitAt = 0.5,
  });

  final Widget child;

  /// Whether the fallback may start a gesture. Wire this to the host's state:
  /// while it excuses the edge from the system, this must be armed, or the
  /// edge is a dead zone no one handles.
  final bool armed;

  /// Whether the app currently handles back (for example from
  /// `NavigationNotification.canHandlePop`). When no route can interactively
  /// preview the swipe (such as `PopScope(canPop: false)`, `reduceMotion`,
  /// animating transitions, or non-[PredictiveBackMotion] routes), an edge
  /// swipe still triggers a normal back pop while this is true.
  final bool? canFallbackPop;

  /// How deep, in logical pixels, a touch must start from the edge.
  final double edgeWidth;

  /// How tall the strip is. The default covers the whole screen height; a
  /// finite value keeps the legacy centred window (for example the 200dp a
  /// domestic ROM lets an app excuse).
  final double armExtent;

  /// The progress at which letting go goes back rather than springing back.
  final double commitAt;

  @override
  State<PredictiveBackEdgeDetector> createState() =>
      _PredictiveBackEdgeDetectorState();
}

class _PredictiveBackEdgeDetectorState
    extends State<PredictiveBackEdgeDetector> {
  /// How far a thrown gesture must at least have travelled, as a share of
  /// the gesture, before its speed alone may close it.
  static const double _flickMinProgress = 0.18;

  /// Progress a second at which a release reads as a throw rather than a
  /// slow let go.
  static const double _flickProgressPerSecond = 2.4;

  /// Shorter thresholds for non-predictive fallback pops (no live preview).
  static const double _unclaimedCommitAt = 0.25;
  static const double _unclaimedFlickMinProgress = 0.12;
  static const double _unclaimedFlickProgressPerSecond = 1.8;

  /// Cap horizontal drag span so wide tablets do not require huge swipes.
  static const double _maxDragSpan = 240.0;

  int? _pointer;
  Offset _origin = Offset.zero;
  SwipeEdge _edge = SwipeEdge.left;
  double _progress = 0;
  double _lastProgress = 0;
  final Stopwatch _clock = Stopwatch();
  double _velocity = 0;
  double _width = 0;
  bool _started = false;
  bool _unclaimed = false;

  void _syncConfig() {
    PredictiveBack.coordinator.setEdgeFallbackConfig(
      armed: widget.armed,
      edgeWidth: widget.edgeWidth,
      armExtent: widget.armExtent,
    );
  }

  @override
  void initState() {
    super.initState();
    _syncConfig();
  }

  @override
  void didUpdateWidget(PredictiveBackEdgeDetector oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncConfig();
    if (oldWidget.armed && !widget.armed && _started) {
      final wasUnclaimed = _unclaimed;
      _pointer = null;
      _started = false;
      _unclaimed = false;
      if (wasUnclaimed) {
        PredictiveBack.coordinator.endUnclaimedFallback(committed: false);
      } else {
        PredictiveBack.coordinator.endFallback(committed: false);
      }
    }
  }

  @override
  void dispose() {
    PredictiveBack.coordinator.setEdgeFallbackConfig(armed: false);
    if (_started) {
      _pointer = null;
      _started = false;
      _unclaimed = false;
      PredictiveBack.coordinator.abortFallback();
    }
    super.dispose();
  }

  /// The strip a touch has to begin in, in this detector's own coordinates.
  bool _inStrip(Offset local, Size size, TextDirection direction) {
    final fromLeft = local.dx <= widget.edgeWidth;
    final fromRight = local.dx >= size.width - widget.edgeWidth;
    if (!fromLeft && !fromRight) {
      return false;
    }
    // Match MainActivity's clamped [top, top + rectHeight] exclusion strip so
    // landscape / split-screen layouts leave zero uncovered dead pixels.
    final rectHeight = math.min(widget.armExtent, size.height);
    final top = (size.height * 0.62 - rectHeight / 2).clamp(
      0.0,
      math.max(0.0, size.height - rectHeight),
    );
    if (local.dy < top || local.dy > top + rectHeight) {
      return false;
    }
    // A right-to-left layout reads the other way; the back comes from the
    // leading edge, which is the right one there.
    _edge = direction == TextDirection.rtl
        ? (fromRight ? SwipeEdge.left : SwipeEdge.right)
        : (fromLeft ? SwipeEdge.left : SwipeEdge.right);
    if (_edge == SwipeEdge.right &&
        PredictiveBack.coordinator.rightEdgeClaimed) {
      return false;
    }
    return true;
  }

  void _handleDown(PointerDownEvent event, Size size, TextDirection direction) {
    if (!widget.armed || _pointer != null) {
      return;
    }
    if (!_inStrip(event.localPosition, size, direction)) {
      return;
    }
    _pointer = event.pointer;
    _origin = event.localPosition;
    _width = size.width;
    _progress = 0;
    _lastProgress = 0;
    _velocity = 0;
    _clock
      ..reset()
      ..start();
    _started = false;
    _unclaimed = false;
  }

  void _handleMove(PointerMoveEvent event) {
    if (event.pointer != _pointer) {
      return;
    }
    final delta = event.localPosition - _origin;
    // Only the way back counts: away from the edge it started at.
    final toward = _edge == SwipeEdge.left ? delta.dx : -delta.dx;
    if (!_started) {
      final dy = delta.dy.abs();
      if (dy > kTouchSlop && dy > toward * 1.25) {
        // Committed to vertical scrolling near the edge; let the list have it.
        _pointer = null;
        return;
      }
      if (toward < kTouchSlop || dy > toward * 1.25) {
        return;
      }
      if (PredictiveBack.coordinator.startFallback(
        progress: 0,
        edge: _edge,
        touchOffset: event.position,
      )) {
        _started = true;
        _unclaimed = false;
      } else if (PredictiveBack.coordinator.startUnclaimedFallback(
        allow: widget.canFallbackPop ?? false,
      )) {
        _started = true;
        _unclaimed = true;
      } else {
        _pointer = null;
        return;
      }
    }
    final span = math.max(math.min(_width * 0.5, _maxDragSpan), 1.0);
    final next = ((toward - kTouchSlop) / span).clamp(0.0, 1.0);
    _track(next);
    if (!_unclaimed) {
      PredictiveBack.coordinator.updateFallback(
        progress: _progress,
        touchOffset: event.position,
      );
    }
  }

  void _track(double value) {
    final delta = _clock.elapsedMicroseconds / 1e6;
    _clock.reset();
    if (delta > 0.001) {
      _velocity = _velocity * 0.35 + ((value - _lastProgress) / delta) * 0.65;
    }
    _lastProgress = value;
    _progress = value;
  }

  void _handleUp(PointerUpEvent event) {
    if (event.pointer != _pointer) {
      return;
    }
    _pointer = null;
    if (!_started) {
      return;
    }
    final wasUnclaimed = _unclaimed;
    _started = false;
    _unclaimed = false;
    if (wasUnclaimed) {
      final thrown =
          _progress >= _unclaimedFlickMinProgress &&
          _velocity >= _unclaimedFlickProgressPerSecond;
      final commits = _progress >= _unclaimedCommitAt || thrown;
      PredictiveBack.coordinator.endUnclaimedFallback(committed: commits);
      return;
    }
    // Letting go counts as a commit when the drag has gone far enough, or
    // when it was thrown: a flick has to have gone a little way *and* be
    // travelling, so a short slow tug springs back rather than closing.
    final thrown =
        _progress >= _flickMinProgress && _velocity >= _flickProgressPerSecond;
    final commits = _progress >= widget.commitAt || thrown;
    PredictiveBack.coordinator.endFallback(committed: commits);
  }

  void _handleCancel(PointerCancelEvent event) {
    if (event.pointer != _pointer) {
      return;
    }
    _pointer = null;
    if (!_started) {
      return;
    }
    final wasUnclaimed = _unclaimed;
    _started = false;
    _unclaimed = false;
    if (wasUnclaimed) {
      PredictiveBack.coordinator.endUnclaimedFallback(committed: false);
    } else {
      PredictiveBack.coordinator.endFallback(committed: false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final direction = Directionality.of(context);
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (event) =>
          _handleDown(event, context.size ?? Size.zero, direction),
      onPointerMove: _handleMove,
      onPointerUp: _handleUp,
      onPointerCancel: _handleCancel,
      child: widget.child,
    );
  }
}
