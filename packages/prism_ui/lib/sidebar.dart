import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/app_corners.dart';
import 'package:prism_ui/badge.dart';
import 'package:prism_ui/context.dart';
import 'package:prism_ui/divider.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/l10n.dart';
import 'package:prism_ui/m3_glass.dart';
import 'package:prism_ui/motion.dart';
import 'package:prism_ui/press_region.dart';
import 'package:prism_ui/scroll_behavior.dart';
import 'package:prism_ui/shape.dart';
import 'package:prism_ui/surface.dart';
import 'package:prism_ui/theme_data.dart';
import 'package:prism_ui/tooltip.dart';
import 'package:prism_ui/typography.dart';
import 'package:prism_ui/ui_style.dart';

/// 平板侧栏紧凑态宽度（Prism 与 M3 统一采用 76dp 宽、56×56 圆角方块按钮）。
const double railCompactWidth = 76.0;

/// 平板侧栏展开态宽度（Prism）。
const double railExpandedWidth = 220.0;

/// Material 3 平板侧栏紧凑态宽度（与 Prism 对齐 76dp 节奏）。
const double m3RailCompactWidth = 76.0;

/// Material 3 标准展开抽屉宽度。
const double m3RailExpandedWidth = 256.0;

/// Material 3 桌面展开抽屉宽度。
const double m3RailDesktopExpandedWidth = 280.0;

/// 紧凑态主导航按钮的基准边长（大圆角方块）。
const double railItemSize = 56.0;

/// 主导航按钮之间的纵向间距（上下各留一半）。
const double railItemGap = 8.0;

/// 顶部快捷按钮的单格高度。
const double railActionHeight = 42.0;

/// 顶部快捷按钮之间的纵向间距。
const double railActionGap = 4.0;

const _topInset = 10.0;
const _bottomInset = 10.0;
const _sectionGap = 8.0;
const _toggleHeight = 44.0;
const _minSideInset = 10.0;
const _compactIconSize = 22.0;
const _expandedIconSize = 24.0;
const _compactLabelFontSize = 11.0;
const _labelGap = 12.0;
const _expandDuration = Duration(milliseconds: 250);
const _prismIndicatorDuration = Duration(milliseconds: 280);
const _indicatorKey = ValueKey('rail-selection-indicator');

/// 侧栏顶部快捷入口按钮（仿平板侧栏左上角头像 / 通知 / 搜索区）。
class SidebarAction {
  const SidebarAction({
    required this.tooltip,
    required this.onTap,
    this.glyph,
    this.icon,
    this.label,
    this.badge,
    this.onLongPress,
  }) : assert(glyph != null || icon != null);

  final Glyph? glyph;
  final Widget? icon;
  final String tooltip;

  /// 侧栏展开态显示的文字；为空时默认使用 [tooltip]。
  final String? label;

  /// 可选未读角标文案（如 `3`、`99+`）。
  final String? badge;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  String get expandedLabel => (label != null && label!.isNotEmpty) ? label! : tooltip;

  String? get resolvedBadge => (badge != null && badge!.isNotEmpty) ? badge : null;
}

class SidebarDestination {
  const SidebarDestination({
    required this.glyph,
    required this.label,
    this.icon,
    this.badgeCount = 0,
    this.badge,
  });

  final Glyph glyph;
  final String label;

  /// Replaces [glyph] with a widget of its own, such as an avatar.
  final Widget? icon;
  final int badgeCount;

  /// 文本型角标（如 `3`、`99+`），优先于 [badgeCount]。
  final String? badge;

  String? get resolvedBadge {
    final text = badge;
    if (text != null && text.isNotEmpty) return text;
    if (badgeCount > 0) return badgeCount > 99 ? '99+' : '$badgeCount';
    return null;
  }
}

class _RailMetrics {
  const _RailMetrics({
    required this.compactWidth,
    required this.sideInset,
    required this.itemHeight,
    required this.itemStride,
    required this.topBlockHeight,
    required this.bottomBlockHeight,
  });

  final double compactWidth;
  final double sideInset;
  final double itemHeight;
  final double itemStride;
  final double topBlockHeight;
  final double bottomBlockHeight;

  double listTopFor({
    required double paneHeight,
    required int count,
    required EdgeInsets safeArea,
  }) {
    final baseTop = safeArea.top + topBlockHeight;
    if (paneHeight <= 0 || count <= 0) {
      return baseTop;
    }
    final innerHeight = math.max(
      0.0,
      paneHeight - safeArea.top - safeArea.bottom,
    );
    final middleHeight = math.max(
      0.0,
      innerHeight - topBlockHeight - bottomBlockHeight,
    );
    final contentHeight = count * itemStride;
    final centerOffset = middleHeight > contentHeight
        ? (middleHeight - contentHeight) / 2.0
        : 0.0;
    return baseTop + centerOffset;
  }
}

_RailMetrics _railMetricsOf({
  required TextScaler textScaler,
  required Size windowControls,
  required int leadingActionCount,
}) {
  final compactWidth = math.max(railCompactWidth, windowControls.width);
  final sideInset = math.max(
    _minSideInset,
    (compactWidth - railItemSize) / 2.0,
  );
  final scaledFont = textScaler.scale(_compactLabelFontSize);
  final extraFont = math.max(0.0, scaledFont - _compactLabelFontSize);
  final itemHeight = railItemSize + extraFont;
  final itemStride = itemHeight + railItemGap;
  final actionsBlock = leadingActionCount > 0
      ? leadingActionCount * (railActionHeight + railActionGap) + _sectionGap
      : 0.0;
  final topBlockHeight = windowControls.height + _topInset + actionsBlock;
  const bottomBlockHeight = _sectionGap + _toggleHeight + _bottomInset;
  return _RailMetrics(
    compactWidth: compactWidth,
    sideInset: sideInset,
    itemHeight: itemHeight,
    itemStride: itemStride,
    topBlockHeight: topBlockHeight,
    bottomBlockHeight: bottomBlockHeight,
  );
}

/// 第 [index] 个主导航按钮在侧栏局部坐标系中的纵向中心（供命中探针与测试共用）。
double railDestinationCenterY(
  int index, {
  required int count,
  required double paneHeight,
  int leadingActionCount = 0,
  TextScaler textScaler = TextScaler.noScaling,
  Size windowControls = Size.zero,
  EdgeInsets safeArea = EdgeInsets.zero,
}) {
  final metrics = _railMetricsOf(
    textScaler: textScaler,
    windowControls: windowControls,
    leadingActionCount: leadingActionCount,
  );
  final listTop = metrics.listTopFor(
    paneHeight: paneHeight,
    count: count,
    safeArea: safeArea,
  );
  return listTop + (index + 0.5) * metrics.itemStride;
}

/// Which sidebar row a point in the pane's own box lands on, or -1 outside.
///
/// A host adds a double-tap or a long-press on top of the sidebar's own tap
/// handling through this, rather than copying the row metrics. The layout uses
/// the exact same [_railMetricsOf] calculation, including [safeArea],
/// [windowControls], [leadingActionCount], and vertical centring inside
/// [paneHeight].
int railIndexAt(
  Offset local, {
  required int count,
  required double paneWidth,
  double paneHeight = 0.0,
  int leadingActionCount = 0,
  TextScaler textScaler = TextScaler.noScaling,
  Size windowControls = Size.zero,
  EdgeInsets safeArea = EdgeInsets.zero,
  UiStyle uiStyle = UiStyle.prism,
  bool hasFab = false,
}) {
  if (count <= 0 || paneWidth <= 0) {
    return -1;
  }
  final metrics = _railMetricsOf(
    textScaler: textScaler,
    windowControls: windowControls,
    leadingActionCount: leadingActionCount,
  );
  final left = safeArea.left + metrics.sideInset;
  final right = paneWidth - safeArea.right - metrics.sideInset;
  if (local.dx < left || local.dx > right) {
    return -1;
  }
  if (paneHeight > 0) {
    final middleTop = safeArea.top + metrics.topBlockHeight;
    final middleBottom = paneHeight - safeArea.bottom - metrics.bottomBlockHeight;
    if (local.dy < middleTop || local.dy > middleBottom) {
      return -1;
    }
  }
  final listTop = metrics.listTopFor(
    paneHeight: paneHeight,
    count: count,
    safeArea: safeArea,
  );
  final y = local.dy - listTop;
  if (y < 0) {
    return -1;
  }
  final index = (y / metrics.itemStride).floor();
  if (index < 0 || index >= count) {
    return -1;
  }
  return index;
}

/// Where the sidebar cannot widen in place, [onToggle] is null and the toggle
/// opens the expanded pane over the content instead.
///
/// [windowControls] is the area native window buttons cover at the top start
/// corner; the pane keeps it clear and never gets narrower than it.
class NavigationSidebar extends StatefulWidget {
  const NavigationSidebar({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.expanded,
    required this.onSelected,
    this.onToggle,
    this.windowControls = Size.zero,
    this.leadingActions = const [],
    this.fab,
    this.expandedWidth,
  });

  final List<SidebarDestination> destinations;
  final int selectedIndex;
  final bool expanded;
  final ValueChanged<int> onSelected;
  final VoidCallback? onToggle;
  final Size windowControls;

  /// 侧栏顶部快捷入口（如头像、通知、搜索），位于主导航组上方。
  final List<SidebarAction> leadingActions;

  /// 兼容保留字段：FAB 现由 [AdaptiveShellScaffold] 统一浮于右下角，侧栏不再内嵌。
  final Widget? fab;

  /// M3 展开态宽度覆盖（默认平板 256dp / 桌面 280dp）。
  final double? expandedWidth;

  @override
  State<NavigationSidebar> createState() => _NavigationSidebarState();
}

class _NavigationSidebarState extends State<NavigationSidebar>
    with SingleTickerProviderStateMixin {
  final _overlayController = OverlayPortalController();
  late final AnimationController _overlayExpansion = AnimationController(
    vsync: this,
    duration: _expandDuration,
  );
  late final CurvedAnimation _overlayProgress = CurvedAnimation(
    parent: _overlayExpansion,
    curve: Easing.standard,
  );

  @override
  void didUpdateWidget(covariant NavigationSidebar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onToggle != null && _overlayController.isShowing) {
      _overlayExpansion.value = 0;
      WidgetsBinding.instance.addPostFrameCallback((_) => _hideIfDismissed());
    }
  }

  void _handleToggle() {
    final onToggle = widget.onToggle;
    if (onToggle != null) {
      onToggle();
    } else if (_overlayExpansion.isForwardOrCompleted) {
      _closeOverlay();
    } else {
      _overlayController.show();
      _overlayExpansion.forward();
    }
  }

  void _closeOverlay() {
    _overlayExpansion.reverse().whenCompleteOrCancel(_hideIfDismissed);
  }

  void _hideIfDismissed() {
    if (mounted && _overlayExpansion.isDismissed) {
      _overlayController.hide();
    }
  }

  @override
  void dispose() {
    _overlayProgress.dispose();
    _overlayExpansion.dispose();
    super.dispose();
  }

  double _resolvedExpandedWidth(bool isM3) => isM3
      ? (widget.expandedWidth ?? m3RailExpandedWidth)
      : railExpandedWidth;

  @override
  Widget build(BuildContext context) {
    final safePadding = MediaQuery.paddingOf(context);
    final isM3 = context.isM3;
    final expandedWidth = _resolvedExpandedWidth(isM3);
    final expandDuration = context.motionDuration(_expandDuration);
    return OverlayPortal.overlayChildLayoutBuilder(
      controller: _overlayController,
      overlayChildBuilder: (context, info) {
        return _SidebarOverlay(
          anchor: MatrixUtils.transformRect(
            info.childPaintTransform,
            Offset.zero & info.childSize,
          ),
          overlayWidth: info.overlaySize.width,
          progress: _overlayProgress,
          onDismiss: _closeOverlay,
          builder: (progress) => Padding(
            padding: safePadding,
            child: _RailPane(
              isM3: isM3,
              progress: progress,
              windowControls: widget.windowControls,
              expanded: true,
              expandedWidth: expandedWidth,
              leadingActions: [
                for (final action in widget.leadingActions)
                  SidebarAction(
                    tooltip: action.tooltip,
                    label: action.label,
                    glyph: action.glyph,
                    icon: action.icon,
                    badge: action.badge,
                    onTap: () {
                      _closeOverlay();
                      action.onTap();
                    },
                    onLongPress: action.onLongPress,
                  ),
              ],
              destinations: widget.destinations,
              selectedIndex: widget.selectedIndex,
              onSelected: (index) {
                widget.onSelected(index);
                _closeOverlay();
              },
              onToggle: _closeOverlay,
            ),
          ),
        );
      },
      child: _wrapRailSurface(
        context,
        isM3: isM3,
        child: SafeArea(
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: widget.expanded ? 1.0 : 0.0),
            duration: expandDuration,
            curve: Easing.standard,
            builder: (context, progress, _) => _RailPane(
              isM3: isM3,
              progress: progress,
              windowControls: widget.windowControls,
              expanded: widget.expanded,
              expandedWidth: expandedWidth,
              leadingActions: widget.leadingActions,
              destinations: widget.destinations,
              selectedIndex: widget.selectedIndex,
              onSelected: widget.onSelected,
              onToggle: _handleToggle,
            ),
          ),
        ),
      ),
    );
  }

  Widget _wrapRailSurface(
    BuildContext context, {
    required bool isM3,
    required Widget child,
  }) {
    final scheme = context.colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    if (isM3) {
      if (context.hasBackdrop && context.isM3GlassOn) {
        return M3GlassSurface(
          tier: M3GlassTier.chrome,
          baseAlpha: 0.76,
          baseSigma: 16.0,
          borderEdges: M3GlassBorderEdges.end,
          enableSheen: false,
          child: child,
        );
      }
      return DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.surfaceContainer,
          border: BorderDirectional(
            end: BorderSide(
              color: scheme.outlineVariant.withValues(alpha: dark ? 0.24 : 0.22),
              width: 0.5,
            ),
          ),
        ),
        child: child,
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        border: BorderDirectional(
          end: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: dark ? 0.20 : 0.18),
            width: 0.5,
          ),
        ),
      ),
      child: child,
    );
  }
}

class _SidebarOverlay extends StatelessWidget {
  const _SidebarOverlay({
    required this.anchor,
    required this.overlayWidth,
    required this.progress,
    required this.onDismiss,
    required this.builder,
  });

  final Rect anchor;
  final double overlayWidth;
  final Animation<double> progress;
  final VoidCallback onDismiss;
  final Widget Function(double progress) builder;

  @override
  Widget build(BuildContext context) {
    final isLtr = Directionality.of(context) == TextDirection.ltr;
    final colorScheme = context.colorScheme;
    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onDismiss,
          ),
        ),
        Positioned(
          left: isLtr ? anchor.left : null,
          right: isLtr ? null : overlayWidth - anchor.right,
          top: anchor.top,
          height: anchor.height,
          child: Shortcuts(
            shortcuts: const {
              SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
            },
            child: Actions(
              actions: {
                DismissIntent: CallbackAction<DismissIntent>(
                  onInvoke: (_) {
                    onDismiss();
                    return null;
                  },
                ),
              },
              child: FocusScope(
                autofocus: true,
                child: context.isM3 && context.isM3GlassOn
                    ? M3GlassSurface(
                        tier: M3GlassTier.overlay,
                        baseColor: colorScheme.surfaceContainer,
                        baseAlpha:
                            colorScheme.brightness == Brightness.dark
                                ? 0.80
                                : 0.82,
                        baseSigma: 22.0,
                        borderEdges: M3GlassBorderEdges.end,
                        grouped: false,
                        elevation: 8,
                        child: AnimatedBuilder(
                          animation: progress,
                          builder: (_, _) => builder(progress.value),
                        ),
                      )
                    : Surface(
                        color: context.isM3
                            ? colorScheme.surfaceContainer
                            : colorScheme.chromeSurface,
                        shape: BorderDirectional(
                          end: Divider.createBorderSide(context),
                        ),
                        elevation: 8,
                        shadowColor: colorScheme.shadow,
                        child: AnimatedBuilder(
                          animation: progress,
                          builder: (_, _) => builder(progress.value),
                        ),
                      ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _RailPalette {
  _RailPalette(BuildContext context, {required bool isM3})
    : isM3 = isM3,
      scheme = context.colorScheme,
      dark = context.colorScheme.brightness == Brightness.dark,
      glassOn = isM3 && context.isM3GlassOn,
      tileRadius = context.corner(isM3 ? M3Corner.lg : AppCorner.md),
      actionRadius = context.corner(14.0);

  final bool isM3;
  final ColorScheme scheme;
  final bool dark;
  final bool glassOn;
  final double tileRadius;
  final double actionRadius;

  Color get indicatorFill {
    if (isM3) {
      return glassOn
          ? scheme.secondaryContainer.withValues(alpha: dark ? 0.86 : 0.90)
          : scheme.secondaryContainer;
    }
    return scheme.primary.withValues(alpha: dark ? 0.20 : 0.13);
  }

  BorderSide get indicatorSide {
    if (isM3) return BorderSide.none;
    return BorderSide(
      color: scheme.primary.withValues(alpha: dark ? 0.34 : 0.22),
      width: 0.75,
    );
  }

  Color get selectedFg => isM3 ? scheme.onSecondaryContainer : scheme.primary;

  Color get unselectedFg => scheme.onSurfaceVariant;

  Color get expandedUnselectedLabel => scheme.onSurface;

  OutlinedBorder tileShape({bool withIndicatorSide = false}) {
    final radius = BorderRadius.circular(tileRadius);
    final side = withIndicatorSide ? indicatorSide : BorderSide.none;
    return isM3
        ? RoundedRectangleBorder(borderRadius: radius, side: side)
        : RoundedSuperellipseBorder(borderRadius: radius, side: side);
  }

  OutlinedBorder actionShape() {
    final radius = BorderRadius.circular(actionRadius);
    return isM3
        ? RoundedRectangleBorder(borderRadius: radius)
        : RoundedSuperellipseBorder(borderRadius: radius);
  }

  WidgetStateProperty<Color> get overlay => WidgetStateProperty.fromMap({
    WidgetState.pressed: scheme.onSurface.withValues(alpha: dark ? 0.10 : 0.08),
    WidgetState.focused: scheme.onSurface.withValues(alpha: 0.10),
    WidgetState.hovered: scheme.onSurface.withValues(alpha: dark ? 0.07 : 0.05),
    WidgetState.any: Colors.transparent,
  });
}

/// 统一的平板侧栏主体（Prism 液态玻璃 / Material 3 共用一套居中大圆角方块骨架，
/// 各自保留对应材质与动效曲线）：
///
/// - 顶部：快捷入口区（头像 / 通知 / 搜索）
/// - 中部：垂直居中的主导航按钮（紧凑态 56×56 大圆角方块含图标 + 短标签；展开态平滑拉宽为横排抽屉）
/// - 底部：侧栏展开/收起切换按钮
class _RailPane extends StatelessWidget {
  const _RailPane({
    required this.isM3,
    required this.progress,
    required this.windowControls,
    required this.expanded,
    required this.expandedWidth,
    required this.leadingActions,
    required this.destinations,
    required this.selectedIndex,
    required this.onSelected,
    required this.onToggle,
  });

  final bool isM3;
  final double progress;
  final Size windowControls;
  final bool expanded;
  final double expandedWidth;
  final List<SidebarAction> leadingActions;
  final List<SidebarDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final palette = _RailPalette(context, isM3: isM3);
    final metrics = _railMetricsOf(
      textScaler: MediaQuery.textScalerOf(context),
      windowControls: windowControls,
      leadingActionCount: leadingActions.length,
    );
    final width = lerpDouble(metrics.compactWidth, expandedWidth, progress)!;
    final sideInset = lerpDouble(metrics.sideInset, _minSideInset, progress)!;
    final showExpanded = progress >= 0.35;
    final expandedLabelOpacity = ((progress - 0.35) / 0.65).clamp(0.0, 1.0);
    final expandedRowWidth = expandedWidth - _minSideInset * 2;
    final expandedLabelStyle = AppTextStyle.footnote
        .of(context)
        .copyWith(color: palette.expandedUnselectedLabel);
    final expandedLabelMaxWidth =
        expandedRowWidth - 28 - _expandedIconSize - _labelGap;

    String rowTooltip(String label) =>
        expanded &&
            progress == 1 &&
            _fitsOneLine(
              context,
              label,
              expandedLabelStyle,
              expandedLabelMaxWidth,
            )
        ? ''
        : label;

    final toggleTooltip = expanded
        ? UiLocalizations.of(context).showLess
        : UiLocalizations.of(context).showMore;

    return SizedBox(
      width: width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(height: windowControls.height + _topInset),
          if (leadingActions.isNotEmpty) ...[
            for (final action in leadingActions)
              _RailActionButton(
                action: action,
                palette: palette,
                sideInset: sideInset,
                showExpanded: showExpanded,
                expandedRowWidth: expandedRowWidth,
                labelOpacity: expandedLabelOpacity,
              ),
            const SizedBox(height: _sectionGap),
          ],
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) => ScrollConfiguration(
                behavior: const HiddenBarScrollBehavior(),
                child: SingleChildScrollView(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: constraints.maxHeight,
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Stack(
                          children: [
                            if (selectedIndex >= 0 &&
                                selectedIndex < destinations.length)
                              _RailSelectionIndicator(
                                palette: palette,
                                index: selectedIndex,
                                sideInset: sideInset,
                                itemHeight: metrics.itemHeight,
                                stride: metrics.itemStride,
                              ),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                for (final (index, dest) in destinations.indexed)
                                  _RailDestinationTile(
                                    key: ValueKey(
                                      isM3
                                          ? (showExpanded
                                                ? 'm3-drawer-${dest.label}'
                                                : 'm3-rail-${dest.label}')
                                          : dest.label,
                                    ),
                                    destination: dest,
                                    selected: index == selectedIndex,
                                    palette: palette,
                                    sideInset: sideInset,
                                    itemHeight: metrics.itemHeight,
                                    showExpanded: showExpanded,
                                    expandedRowWidth: expandedRowWidth,
                                    labelOpacity: expandedLabelOpacity,
                                    tooltip: rowTooltip(dest.label),
                                    onTap: () => onSelected(index),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: _sectionGap),
          _RailToggleButton(
            palette: palette,
            progress: progress,
            sideInset: sideInset,
            showExpanded: showExpanded,
            expandedRowWidth: expandedRowWidth,
            labelOpacity: expandedLabelOpacity,
            tooltip: toggleTooltip,
            onTap: onToggle,
          ),
          const SizedBox(height: _bottomInset),
        ],
      ),
    );
  }
}

class _RailActionButton extends StatelessWidget {
  const _RailActionButton({
    required this.action,
    required this.palette,
    required this.sideInset,
    required this.showExpanded,
    required this.expandedRowWidth,
    required this.labelOpacity,
  });

  final SidebarAction action;
  final _RailPalette palette;
  final double sideInset;
  final bool showExpanded;
  final double expandedRowWidth;
  final double labelOpacity;

  @override
  Widget build(BuildContext context) {
    final shape = palette.actionShape();
    final badge = action.resolvedBadge;
    final iconCore = action.icon ??
        GlyphIcon(action.glyph!, size: _compactIconSize);
    final badgedIcon = Badge(
      label: badge,
      visible: badge != null && !showExpanded,
      child: IconTheme.merge(
        data: IconThemeData(
          size: _compactIconSize,
          color: palette.unselectedFg,
        ),
        child: iconCore,
      ),
    );

    Widget content;
    if (showExpanded) {
      content = ClipRect(
        child: OverflowBox(
          alignment: AlignmentDirectional.centerStart,
          minWidth: expandedRowWidth,
          maxWidth: expandedRowWidth,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              children: [
                SizedBox(
                  width: 30,
                  height: 30,
                  child: Center(child: badgedIcon),
                ),
                const SizedBox(width: _labelGap),
                Expanded(
                  child: Opacity(
                    opacity: labelOpacity,
                    child: Text(
                      action.expandedLabel,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.footnote
                          .of(context)
                          .copyWith(color: palette.expandedUnselectedLabel),
                    ),
                  ),
                ),
                if (badge != null) ...[
                  const SizedBox(width: 6),
                  Opacity(opacity: labelOpacity, child: Badge(label: badge)),
                ],
              ],
            ),
          ),
        ),
      );
    } else {
      content = Center(child: badgedIcon);
    }

    Widget tile = SizedBox(height: railActionHeight, child: content);
    if (action.onLongPress != null) {
      tile = GestureDetector(
        behavior: HitTestBehavior.translucent,
        onLongPress: action.onLongPress,
        child: tile,
      );
    }

    final button = FocusRing(
      shape: shape,
      child: PressRegion(
        onTap: action.onTap,
        shape: shape,
        overlay: palette.overlay,
        child: Tooltip(
          message: showExpanded ? '' : action.tooltip,
          triggerMode: action.onLongPress != null
              ? TooltipTriggerMode.manual
              : TooltipTriggerMode.longPress,
          excludeFromSemantics: showExpanded,
          child: tile,
        ),
      ),
    );

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: sideInset,
        vertical: railActionGap / 2,
      ),
      child: Semantics(
        container: true,
        button: true,
        label: action.tooltip,
        child: button,
      ),
    );
  }
}

class _RailDestinationTile extends StatelessWidget {
  const _RailDestinationTile({
    super.key,
    required this.destination,
    required this.selected,
    required this.palette,
    required this.sideInset,
    required this.itemHeight,
    required this.showExpanded,
    required this.expandedRowWidth,
    required this.labelOpacity,
    required this.tooltip,
    required this.onTap,
  });

  final SidebarDestination destination;
  final bool selected;
  final _RailPalette palette;
  final double sideInset;
  final double itemHeight;
  final bool showExpanded;
  final double expandedRowWidth;
  final double labelOpacity;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final shape = palette.tileShape();
    final fg = selected ? palette.selectedFg : palette.unselectedFg;
    final badge = destination.resolvedBadge;
    final iconWidget = destination.icon ??
        AnimatedGlyph(glyph: destination.glyph, filled: selected);

    Widget content;
    if (showExpanded) {
      content = ClipRect(
        child: OverflowBox(
          alignment: AlignmentDirectional.centerStart,
          minWidth: expandedRowWidth,
          maxWidth: expandedRowWidth,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              children: [
                SizedBox(
                  width: 30,
                  height: 30,
                  child: Center(
                    child: IconTheme.merge(
                      data: IconThemeData(size: _expandedIconSize, color: fg),
                      child: iconWidget,
                    ),
                  ),
                ),
                const SizedBox(width: _labelGap),
                Expanded(
                  child: Opacity(
                    opacity: labelOpacity,
                    alwaysIncludeSemantics: true,
                    child: Text(
                      destination.label,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.footnote
                          .of(context, emphasized: selected)
                          .copyWith(
                            color: selected
                                ? palette.selectedFg
                                : palette.expandedUnselectedLabel,
                          ),
                    ),
                  ),
                ),
                if (badge != null) ...[
                  const SizedBox(width: 6),
                  Opacity(opacity: labelOpacity, child: Badge(label: badge)),
                ],
              ],
            ),
          ),
        ),
      );
    } else {
      content = Column(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Badge(
            label: badge,
            visible: badge != null,
            child: IconTheme.merge(
              data: IconThemeData(size: _compactIconSize, color: fg),
              child: iconWidget,
            ),
          ),
          SizedBox(height: destination.icon != null ? 2 : 3),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: Text(
              destination.label,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: AppTextStyle.caption2
                  .of(context, emphasized: selected)
                  .copyWith(
                    fontSize: _compactLabelFontSize,
                    height: 1.15,
                    color: fg,
                  ),
            ),
          ),
        ],
      );
    }

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: sideInset,
        vertical: railItemGap / 2,
      ),
      child: Semantics(
        container: true,
        button: true,
        selected: selected,
        child: FocusRing(
          shape: shape,
          child: PressRegion(
            onTap: onTap,
            shape: shape,
            overlay: palette.overlay,
            mouseCursor: SystemMouseCursors.click,
            child: Tooltip(
              message: tooltip,
              excludeFromSemantics: true,
              child: SizedBox(height: itemHeight, child: content),
            ),
          ),
        ),
      ),
    );
  }
}

class _RailToggleButton extends StatelessWidget {
  const _RailToggleButton({
    required this.palette,
    required this.progress,
    required this.sideInset,
    required this.showExpanded,
    required this.expandedRowWidth,
    required this.labelOpacity,
    required this.tooltip,
    required this.onTap,
  });

  final _RailPalette palette;
  final double progress;
  final double sideInset;
  final bool showExpanded;
  final double expandedRowWidth;
  final double labelOpacity;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final shape = palette.actionShape();
    final glyph = GlyphIcon(
      Glyphs.sidebar(progress),
      size: _compactIconSize,
      color: palette.unselectedFg,
    );

    final content = showExpanded
        ? ClipRect(
            child: OverflowBox(
              alignment: AlignmentDirectional.centerStart,
              minWidth: expandedRowWidth,
              maxWidth: expandedRowWidth,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  children: [
                    SizedBox(
                      width: 30,
                      height: 30,
                      child: Center(child: glyph),
                    ),
                    const SizedBox(width: _labelGap),
                    Expanded(
                      child: Opacity(
                        opacity: labelOpacity,
                        child: Text(
                          tooltip,
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.footnote
                              .of(context)
                              .copyWith(color: palette.unselectedFg),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          )
        : Center(child: glyph);

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: sideInset),
      child: Semantics(
        container: true,
        button: true,
        child: FocusRing(
          shape: shape,
          child: PressRegion(
            onTap: onTap,
            shape: shape,
            overlay: palette.overlay,
            child: Tooltip(
              message: tooltip,
              excludeFromSemantics: false,
              child: SizedBox(height: _toggleHeight, child: content),
            ),
          ),
        ),
      ),
    );
  }
}

/// 大圆角方块选中背景指示器：切换主标签时沿纵向平滑滑动至目标格，
/// 侧栏展开时横向同步拉宽为整行圆角矩形。
class _RailSelectionIndicator extends StatelessWidget {
  const _RailSelectionIndicator({
    required this.palette,
    required this.index,
    required this.sideInset,
    required this.itemHeight,
    required this.stride,
  });

  final _RailPalette palette;
  final int index;
  final double sideInset;
  final double itemHeight;
  final double stride;

  @override
  Widget build(BuildContext context) {
    final duration = context.motionDuration(
      palette.isM3 ? M3Motion.defaultSpatialDuration : _prismIndicatorDuration,
    );
    final curve = palette.isM3
        ? M3Motion.springCurve(
            M3Motion.defaultSpatial,
            M3Motion.defaultSpatialDuration,
          )
        : Curves.easeOutCubic;
    final shape = palette.tileShape(withIndicatorSide: true);

    return TweenAnimationBuilder<double>(
      tween: Tween(end: index.toDouble()),
      duration: duration,
      curve: curve,
      builder: (context, pos, child) => PositionedDirectional(
        start: sideInset,
        end: sideInset,
        top: pos * stride + railItemGap / 2,
        height: itemHeight,
        child: child!,
      ),
      child: IgnorePointer(
        child: DecoratedBox(
          key: _indicatorKey,
          decoration: ShapeDecoration(
            color: palette.indicatorFill,
            shape: shape,
          ),
        ),
      ),
    );
  }
}

bool _fitsOneLine(
  BuildContext context,
  String text,
  TextStyle? style,
  double width,
) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    maxLines: 1,
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    locale: Localizations.maybeLocaleOf(context),
  )..layout(maxWidth: width);
  final fits = !painter.didExceedMaxLines;
  painter.dispose();
  return fits;
}
