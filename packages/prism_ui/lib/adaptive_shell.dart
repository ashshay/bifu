import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import 'adaptive.dart';
import 'haptics.dart';
import 'inherited.dart';
import 'm3_glass.dart';
import 'navigation_bar.dart' as m3_nav;
import 'navigation_dock.dart';
import 'sidebar.dart';
import 'ui_style.dart';
import 'view_scope.dart';

/// A shell that swaps its navigation for the room it has: a dock across the
/// foot on a phone, a sidebar down the start edge on a tablet.
///
/// Both forms report the same three gestures. The dock's own tap handling is
/// left alone and the other two are worked out from the bar's layout, which is
/// why [dockIndexAt] and [railIndexAt] live next to the widgets they measure.
class AdaptiveShellScaffold extends StatefulWidget {
  const AdaptiveShellScaffold({
    super.key,
    required this.body,
    required this.destinations,
    required this.selectedIndex,
    required this.onSelected,
    this.onReselected,
    this.onDoubleTap,
    this.onLongPress,
    this.onRailToggle,
    this.railExpanded,
    this.railLeadingActions = const [],
    this.dockWrapper,
    this.dockStyle = NavigationDockStyle.floating,
    this.floatingActionButton,
    this.reserveFloatingFabSlot = false,
    this.railExpandedWidth,
    this.glassStyle,
    this.tintSelection = false,
    this.capped = true,
  });

  /// The pages, which are centred in a [ContentColumn] over what the
  /// navigation leaves.
  final Widget body;

  /// Whether [body] is centred in a content column. A host already showing two
  /// panes turns this off: each pane is narrow enough on its own, and capping
  /// the pair would waste the room the tablet has.
  final bool capped;

  final List<NavigationDockDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  /// A single tap on the destination that is already selected. Fires immediately
  /// without waiting for [doubleTapWindow] so scroll-to-top responds on frame 0.
  final ValueChanged<int>? onReselected;

  /// A second tap on the same destination inside [doubleTapWindow]. On the
  /// sidebar this is the only way to ask again for the page already showing.
  final ValueChanged<int>? onDoubleTap;

  /// A press held on a destination for [longPressDelay].
  final ValueChanged<int>? onLongPress;

  /// Told after the sidebar's toggle was pressed, for a host that keeps the
  /// choice itself. It is still called when [railExpanded] is null, and then
  /// the scaffold has already flipped its own.
  final VoidCallback? onRailToggle;

  /// Null lets the scaffold keep the sidebar's width itself; give a value to
  /// drive it from outside through [onRailToggle].
  final bool? railExpanded;

  /// 平板侧栏顶部快捷入口（如头像、通知、搜索），仅在侧栏形态显示。
  final List<SidebarAction> railLeadingActions;

  /// Decorates the dock before it is placed, for a host that hides it as its
  /// pages scroll. The sidebar has no counterpart: a rail that slid away would
  /// take the only navigation with it.
  final Widget Function(BuildContext context, Widget dock)? dockWrapper;

  /// Whether the dock floats clear of the screen's edges or is pinned across
  /// its foot. The sidebar ignores it: a rail is always pinned.
  final NavigationDockStyle dockStyle;

  /// 主壳悬浮操作按钮：手机端位于底栏上方，平板端统一浮于右下角。
  final Widget? floatingActionButton;

  /// 为 `true` 时，即便当前 tab 暂时隐藏了 [floatingActionButton]，
  /// 悬浮胶囊底栏仍按并排 FAB 预留相同宽度，避免切换页面时胶囊长度跳变。
  final bool reserveFloatingFabSlot;

  /// M3 展开态侧栏宽度（默认 256dp，桌面可传 280dp）。
  final double? railExpandedWidth;

  final NavigationDockGlassStyle? glassStyle;
  final bool tintSelection;

  static const Duration doubleTapWindow = Duration(milliseconds: 400);
  static const Duration longPressDelay = Duration(milliseconds: 480);

  @override
  State<AdaptiveShellScaffold> createState() => _AdaptiveShellScaffoldState();
}

class _AdaptiveShellScaffoldState extends State<AdaptiveShellScaffold> {
  bool _expanded = false;

  bool get _railExpanded => widget.railExpanded ?? _expanded;

  void _toggleRail() {
    widget.onRailToggle?.call();
    if (widget.railExpanded == null) {
      setState(() => _expanded = !_expanded);
    }
  }

  @override
  Widget build(BuildContext context) {
    return context.usesNavigationRail ? _rail(context) : _dock(context);
  }

  Widget _dock(BuildContext context) {
    final count = widget.destinations.length;
    if (context.isM3) {
      final m3Destinations = [
        for (final d in widget.destinations)
          m3_nav.NavigationDestination(
            icon: d.icon ?? const SizedBox.shrink(),
            glyph: d.icon == null ? d.glyph : null,
            label: d.label,
          ),
      ];
      final hasFab = widget.floatingActionButton != null;
      final m3Layout = context.m3DockLayout;
      if (m3Layout == M3DockLayout.floating) {
        final mq = MediaQuery.of(context);
        final bottomMargin = m3_nav.m3FloatingBottomMargin(context);
        // 胶囊长度严格与 Prism 液态玻璃底栏一致，且全页恒定居中不因 FAB 偏移或缩窄。
        final barWidth = dockBarWidthFor(mq.size.width, count);
        final floatingBar = _NavProbe(
          indexAt: (local, size) =>
              m3_nav.m3FloatingDockIndexAt(local, count, size),
          selectedIndex: widget.selectedIndex,
          onReselected: widget.onReselected,
          onDoubleTap: widget.onDoubleTap,
          onLongPress: widget.onLongPress,
          child: m3_nav.M3FloatingNavigationBar(
            destinations: m3Destinations,
            selectedIndex: widget.selectedIndex,
            onDestinationSelected: widget.onSelected,
            maxWidth: barWidth,
          ),
        );
        final wrappedDock =
            widget.dockWrapper?.call(context, floatingBar) ?? floatingBar;
        final liftedFab = hasFab
            ? (widget.dockWrapper?.call(
                  context,
                  widget.floatingActionButton!,
                ) ??
                widget.floatingActionButton!)
            : null;
        return BackdropGroup(
          child: Stack(
            children: [
              Positioned.fill(
                child: BottomInsetScope(
                  inset: m3_nav.m3NavigationInsetOf(
                    context,
                    hasFab: hasFab,
                    layout: m3Layout,
                  ),
                  child: _maybeCapped(widget.body),
                ),
              ),
              if (liftedFab != null)
                Positioned(
                  right: 16,
                  bottom:
                      bottomMargin + NavigationDock.heightOf(context) + 16,
                  child: liftedFab,
                ),
              Positioned(
                left: 0,
                right: 0,
                bottom: bottomMargin,
                child: Center(heightFactor: 1, child: wrappedDock),
              ),
            ],
          ),
        );
      }
      final bottomPadding = math.max(
        MediaQuery.viewPaddingOf(context).bottom,
        MediaQuery.paddingOf(context).bottom,
      );
      final bar = _NavProbe(
        indexAt: (local, size) =>
            m3_nav.m3FixedDockIndexAt(local, count, size),
        selectedIndex: widget.selectedIndex,
        onReselected: widget.onReselected,
        onDoubleTap: widget.onDoubleTap,
        onLongPress: widget.onLongPress,
        child: m3_nav.NavigationBar(
          destinations: m3Destinations,
          selectedIndex: widget.selectedIndex,
          onDestinationSelected: widget.onSelected,
        ),
      );
      final wrappedBar = widget.dockWrapper?.call(context, bar) ?? bar;
      return BackdropGroup(
        child: Stack(
          children: [
            Positioned.fill(
              child: BottomInsetScope(
                inset: m3_nav.m3NavigationInsetOf(
                  context,
                  hasFab: hasFab,
                  layout: m3Layout,
                ),
                child: _maybeCapped(widget.body),
              ),
            ),
            if (hasFab)
              Positioned(
                right: 16,
                bottom: NavigationDock.heightOf(context) + bottomPadding + 16,
                child: widget.dockWrapper?.call(
                      context,
                      widget.floatingActionButton!,
                    ) ??
                    widget.floatingActionButton!,
              ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: wrappedBar,
            ),
          ],
        ),
      );
    }
    final dock = _NavProbe(
      indexAt: (local, size) =>
          dockIndexAt(local, count, size, style: widget.dockStyle),
      selectedIndex: widget.selectedIndex,
      onReselected: widget.onReselected,
      onDoubleTap: widget.onDoubleTap,
      onLongPress: widget.onLongPress,
      child: NavigationDock(
        destinations: widget.destinations,
        selectedIndex: widget.selectedIndex,
        onSelected: widget.onSelected,
        tintSelection: widget.tintSelection,
        glassStyle: widget.glassStyle,
        style: widget.dockStyle,
      ),
    );
    return Stack(
      children: [
        Positioned.fill(
          child: BottomInsetScope(
            inset: NavigationDock.insetOf(context, style: widget.dockStyle),
            child: _maybeCapped(widget.body),
          ),
        ),
        if (widget.floatingActionButton case final fab?)
          Positioned(
            key: const ValueKey('shell-fab'),
            right: 16,
            bottom:
                NavigationDock.insetOf(context, style: widget.dockStyle) + 16,
            child: widget.dockWrapper?.call(context, fab) ?? fab,
          ),
        Positioned(
          key: const ValueKey('shell-dock'),
          left: 0,
          right: 0,
          bottom: 0,
          child: widget.dockWrapper?.call(context, dock) ?? dock,
        ),
      ],
    );
  }

  Widget _rail(BuildContext context) {
    final count = widget.destinations.length;
    final uiStyle = context.uiStyle;
    final fab = widget.floatingActionButton;
    final row = Row(
      children: [
        _NavProbe(
          indexAt: (local, size) => railIndexAt(
            local,
            count: count,
            paneWidth: size.width,
            paneHeight: size.height,
            leadingActionCount: widget.railLeadingActions.length,
            textScaler: MediaQuery.textScalerOf(context),
            windowControls: ViewScope.windowControlsOf(context),
            // 侧栏自己套了 SafeArea，状态栏那一段也在探针盒子里。
            safeArea: MediaQuery.paddingOf(context),
            uiStyle: uiStyle,
          ),
          selectedIndex: widget.selectedIndex,
          onReselected: widget.onReselected,
          onDoubleTap: widget.onDoubleTap,
          onLongPress: widget.onLongPress,
          child: NavigationSidebar(
            destinations: [
              for (final destination in widget.destinations)
                SidebarDestination(
                  glyph: destination.glyph,
                  label: destination.label,
                  icon: destination.icon,
                  badge: destination.badge,
                ),
            ],
            leadingActions: widget.railLeadingActions,
            selectedIndex: widget.selectedIndex,
            expanded: _railExpanded,
            onSelected: widget.onSelected,
            // 没接 onRailToggle 时默认自己收起/展开，别把开关做成死按钮。
            onToggle: _toggleRail,
            windowControls: ViewScope.windowControlsOf(context),
            expandedWidth: widget.railExpandedWidth,
          ),
        ),
        Expanded(child: _maybeCapped(widget.body)),
      ],
    );
    final Widget shell = fab == null
        ? row
        : Stack(
            children: [
              Positioned.fill(child: row),
              Positioned(
                key: const ValueKey('shell-fab'),
                right: 16 + MediaQuery.paddingOf(context).right,
                bottom: 16 + MediaQuery.paddingOf(context).bottom,
                child: fab,
              ),
            ],
          );
    return context.isM3 ? BackdropGroup(child: shell) : shell;
  }

  Widget _maybeCapped(Widget child) =>
      widget.capped ? ContentColumn(child: child) : child;
}

/// Reports the two gestures [NavigationDock] and [NavigationSidebar] leave to
/// their host: a repeated tap and a held press.
class _NavProbe extends StatefulWidget {
  const _NavProbe({
    required this.indexAt,
    required this.selectedIndex,
    required this.onReselected,
    required this.onDoubleTap,
    required this.onLongPress,
    required this.child,
  });

  final int Function(Offset local, Size size) indexAt;
  final int selectedIndex;
  final ValueChanged<int>? onReselected;
  final ValueChanged<int>? onDoubleTap;
  final ValueChanged<int>? onLongPress;
  final Widget child;

  @override
  State<_NavProbe> createState() => _NavProbeState();
}

class _NavProbeState extends State<_NavProbe> {
  /// A finger that slides further than [kTouchSlop] is dragging the bar, not
  /// tapping it; a real tap wanders a few pixels, so the platform's own slop
  /// is the honest limit.
  static const double _moveCancelDistance = kTouchSlop;

  Timer? _longPress;
  Offset? _start;
  int _pressIndex = -1;
  int _lastIndex = -1;
  DateTime? _lastAt;

  @override
  void dispose() {
    _longPress?.cancel();
    super.dispose();
  }

  int _indexOf(Offset global) {
    final box = context.findRenderObject();
    if (box is! RenderBox) {
      return -1;
    }
    return widget.indexAt(box.globalToLocal(global), box.size);
  }

  void _cancelPress() {
    _longPress?.cancel();
    _longPress = null;
    _start = null;
    _pressIndex = -1;
  }

  void _handleDown(PointerDownEvent event) {
    _cancelPress();
    final index = _indexOf(event.position);
    if (index < 0) {
      return;
    }
    _start = event.position;
    _pressIndex = index;
    if (widget.onLongPress == null) {
      return;
    }
    _longPress = Timer(AdaptiveShellScaffold.longPressDelay, () {
      _longPress = null;
      final pressed = _pressIndex;
      _cancelPress();
      if (pressed >= 0) {
        Haptics.mediumImpact();
        widget.onLongPress!(pressed);
      }
    });
  }

  void _handleMove(PointerMoveEvent event) {
    final start = _start;
    if (start == null) {
      return;
    }
    if ((event.position - start).distance > _moveCancelDistance) {
      _cancelPress();
    }
  }

  void _handleUp(PointerUpEvent event) {
    final index = _pressIndex;
    _cancelPress();
    if (index < 0 ||
        (widget.onDoubleTap == null && widget.onReselected == null)) {
      return;
    }
    final now = DateTime.now();
    final lastAt = _lastAt;
    if (widget.onDoubleTap != null &&
        _lastIndex == index &&
        lastAt != null &&
        now.difference(lastAt) <= AdaptiveShellScaffold.doubleTapWindow) {
      _lastIndex = -1;
      _lastAt = null;
      Haptics.lightImpact();
      widget.onDoubleTap!(index);
      return;
    }
    _lastIndex = index;
    _lastAt = now;
    if (widget.onReselected != null && index == widget.selectedIndex) {
      Haptics.lightImpact();
      widget.onReselected!(index);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: _handleDown,
      onPointerMove: _handleMove,
      onPointerUp: _handleUp,
      onPointerCancel: (_) => _cancelPress(),
      child: widget.child,
    );
  }
}
