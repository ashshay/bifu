import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:prism_ui/badge.dart';
import 'package:prism_ui/context.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/m3_glass.dart';
import 'package:prism_ui/motion.dart';
import 'package:prism_ui/navigation_dock.dart';
import 'package:prism_ui/press_region.dart';
import 'package:prism_ui/shape.dart';
import 'package:prism_ui/surface.dart';
import 'package:prism_ui/typography.dart';
import 'package:prism_ui/ui_style.dart';

/// M3 底栏在默认字号下的高度。实际布局与避让一律使用
/// [NavigationDock.heightOf]，随字号一起变化。
const double m3FixedBarHeight = 62.0;
const double m3FloatingBarHeight = 62.0;
const double m3FloatingBarGap = 12.0;
const double m3FloatingBarSideMargin = 16.0;
const double m3FloatingBarInnerPadding = 6.0;
const double m3FloatingFabSize = 64.0;

class NavigationDestination {
  const NavigationDestination({
    required this.icon,
    required this.label,
    this.glyph,
    this.badgeCount = 0,
  });

  final Widget icon;
  final String label;
  final Glyph? glyph;
  final int badgeCount;
}

/// 悬浮底栏不再与 FAB 水平并排挤占宽度，FAB 统一抬升至底栏右上方，
/// 以确保各页面胶囊位置完全居中对齐且与液态玻璃底栏等宽。
bool m3FloatingCanSideBySide(
  BuildContext context, {
  required bool hasFab,
}) => false;

/// 计算 M3 悬浮毛玻璃底栏的底部外边距（与 Prism 液态玻璃底栏保持完全一致）。
double m3FloatingBottomMargin(BuildContext context) =>
    NavigationDock.bottomMarginOf(context);

/// 计算 M3 导航栏实际占据的底部空间（供列表底部避让）。
double m3NavigationInsetOf(
  BuildContext context, {
  bool hasFab = false,
  M3DockLayout? layout,
}) {
  final mq = MediaQuery.of(context);
  final resolved = layout ?? context.m3DockLayout;
  final barHeight = NavigationDock.heightOf(context);
  if (resolved == M3DockLayout.floating) {
    final liftedFab = hasFab ? 56.0 + 24.0 : 0.0;
    return barHeight + m3FloatingBottomMargin(context) + liftedFab;
  }
  final safeBottom = math.max(mq.viewPadding.bottom, mq.padding.bottom);
  return barHeight + safeBottom + (hasFab ? 56.0 + 24.0 : 0.0);
}

/// M3 贴底标准导航栏的命中下标。
int m3FixedDockIndexAt(Offset local, int count, Size size) {
  if (count <= 0 || size.width <= 0 || local.dx < 0 || local.dx >= size.width) {
    return -1;
  }
  return (local.dx / (size.width / count)).floor().clamp(0, count - 1);
}

/// M3 悬浮毛玻璃胶囊底栏的命中下标。
int m3FloatingDockIndexAt(Offset local, int count, Size size) {
  final innerWidth = size.width - m3FloatingBarInnerPadding * 2;
  if (count <= 0 || innerWidth <= 0) return -1;
  final x = local.dx - m3FloatingBarInnerPadding;
  if (x < 0 || x >= innerWidth) return -1;
  return (x / (innerWidth / count)).floor().clamp(0, count - 1);
}

/// The bar a window's tabs stand on where the floating dock is turned off.
class NavigationBar extends StatelessWidget {
  const NavigationBar({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.onDestinationSelected,
  });

  final List<NavigationDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;

  static const _height = 80.0;

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    final isM3 = context.isM3;
    final row = SafeArea(
      top: false,
      child: SizedBox(
        height: isM3 ? NavigationDock.heightOf(context) : _height,
        child: Row(
          children: [
            for (final (index, destination) in destinations.indexed)
              Expanded(
                child: _Destination(
                  destination: destination,
                  selected: index == selectedIndex,
                  onTap: () => onDestinationSelected(index),
                ),
              ),
          ],
        ),
      ),
    );
    if (isM3 && context.isM3GlassOn) {
      final dark = colorScheme.brightness == Brightness.dark;
      final pureBlack = context.isPureBlack;
      return M3GlassSurface(
        tier: M3GlassTier.chrome,
        baseAlpha: dark ? (pureBlack ? 0.74 : 0.76) : 0.76,
        baseSigma: 18.0,
        borderEdges: M3GlassBorderEdges.top,
        enableSheen: false,
        child: row,
      );
    }
    final bg = isM3
        ? colorScheme.surfaceContainer
        : SurfaceLevel.floatingOf(colorScheme).colorOf(colorScheme);
    final side = isM3 && bg.a < 0.999
        ? Border(
            top: BorderSide(
              color: colorScheme.outlineVariant.withValues(alpha: 0.25),
            ),
          )
        : null;
    return Surface(color: bg, shape: side, child: row);
  }
}

/// Material 3 Expressive 悬浮毛玻璃胶囊导航栏（可选开启 `m3_dock_layout = floating`）。
/// 高度与液态玻璃底栏共用 [NavigationDock.heightOf]，默认 62dp 并随大字号增高。
class M3FloatingNavigationBar extends StatelessWidget {
  const M3FloatingNavigationBar({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.onDestinationSelected,
    this.maxWidth,
  });

  final List<NavigationDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final double? maxWidth;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final pureBlack = context.isPureBlack;
    final glassOn = context.isM3GlassOn;
    final barHeight = NavigationDock.heightOf(context);
    final count = destinations.length;
    final radius = BorderRadius.circular(M3Corner.full);
    final safeSelected = count == 0 ? 0 : selectedIndex.clamp(0, count - 1);
    final targetBarWidth =
        maxWidth ?? dockBarWidthFor(MediaQuery.sizeOf(context).width, count);
    final indicatorColor = glassOn
        ? scheme.secondaryContainer.withValues(alpha: dark ? 0.86 : 0.90)
        : scheme.secondaryContainer;

    final inner = SizedBox(
      width: math.max(0.0, targetBarWidth),
      height: barHeight,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: m3FloatingBarInnerPadding,
          vertical: 6,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final itemWidth = count > 0 ? constraints.maxWidth / count : 0.0;
            return Stack(
              fit: StackFit.expand,
              children: [
                if (count > 0)
                  TweenAnimationBuilder<double>(
                    tween: Tween(end: safeSelected.toDouble()),
                    duration: context.motionDuration(
                      M3Motion.defaultSpatialDuration,
                    ),
                    curve: M3Motion.springCurve(
                      M3Motion.defaultSpatial,
                      M3Motion.defaultSpatialDuration,
                    ),
                    builder: (context, pos, _) => Positioned(
                      left: pos * itemWidth,
                      top: 0,
                      bottom: 0,
                      width: itemWidth,
                      child: DecoratedBox(
                        decoration: ShapeDecoration(
                          color: indicatorColor,
                          shape: RoundedRectangleBorder(borderRadius: radius),
                        ),
                      ),
                    ),
                  ),
                Row(
                  children: [
                    for (final (index, dest) in destinations.indexed)
                      Expanded(
                        child: _FloatingDestination(
                          destination: dest,
                          selected: index == safeSelected,
                          onTap: () => onDestinationSelected(index),
                        ),
                      ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );

    if (glassOn) {
      return M3GlassSurface(
        tier: M3GlassTier.chrome,
        baseColor: dark && pureBlack ? null : scheme.surfaceContainerHigh,
        baseAlpha: dark ? 0.74 : 0.72,
        baseSigma: 20.0,
        borderRadius: radius,
        borderEdges: M3GlassBorderEdges.all,
        elevation: 3,
        child: inner,
      );
    }

    return Surface(
      color: scheme.surfaceContainerHigh,
      elevation: 3,
      shadowColor: scheme.shadow.withValues(alpha: dark ? 0.45 : 0.18),
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: scheme.surfaceContainerHigh.a < 0.999
            ? BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.25))
            : BorderSide.none,
      ),
      child: inner,
    );
  }
}

class _FloatingDestination extends StatelessWidget {
  const _FloatingDestination({
    required this.destination,
    required this.selected,
    required this.onTap,
  });

  final NavigationDestination destination;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final iconColor = selected
        ? scheme.onSecondaryContainer
        : scheme.onSurfaceVariant;
    final iconWidget = destination.glyph != null
        ? IconTheme.merge(
            data: IconThemeData(size: 22, color: iconColor),
            child: AnimatedGlyph(glyph: destination.glyph!, filled: selected),
          )
        : IconTheme.merge(
            data: IconThemeData(size: 22, color: iconColor),
            child: destination.icon,
          );
    return Semantics(
      button: true,
      selected: selected,
      container: true,
      child: PressRegion(
        onTap: onTap,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(M3Corner.full),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Badge(
              count: destination.badgeCount > 0
                  ? destination.badgeCount
                  : null,
              visible: destination.badgeCount > 0,
              child: iconWidget,
            ),
            const SizedBox(height: 2),
            Text(
              destination.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.caption2
                  .of(context, emphasized: selected)
                  .copyWith(
                    color: selected
                        ? scheme.onSecondaryContainer
                        : scheme.onSurfaceVariant,
                  ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Destination extends StatelessWidget {
  const _Destination({
    required this.destination,
    required this.selected,
    required this.onTap,
  });

  final NavigationDestination destination;
  final bool selected;
  final VoidCallback onTap;

  static const _indicator = Size(64, 32);
  static const _motion = Duration(milliseconds: 500);

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    final isM3 = context.isM3;
    final glassOn = context.isM3GlassOn;
    final floating = SurfaceLevel.floatingOf(colorScheme);
    final indicatorColor = isM3
        ? (glassOn
              ? colorScheme.secondaryContainer.withValues(alpha: 0.90)
              : colorScheme.secondaryContainer)
        : floating.next.colorOf(colorScheme);
    final iconColor = selected
        ? (isM3 ? colorScheme.onSecondaryContainer : colorScheme.primary)
        : colorScheme.onSurfaceVariant;
    final iconWidget = destination.glyph != null
        ? IconTheme.merge(
            data: IconThemeData(size: 24, color: iconColor),
            child: AnimatedGlyph(
              glyph: destination.glyph!,
              filled: selected,
            ),
          )
        : IconTheme.merge(
            data: IconThemeData(size: 24, color: iconColor),
            child: destination.icon,
          );
    return Semantics(
      button: true,
      selected: selected,
      container: true,
      child: PressRegion(
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: 4,
          children: [
            SizedBox.fromSize(
              size: _indicator,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  TweenAnimationBuilder<double>(
                    tween: Tween(end: selected ? 1 : 0),
                    duration: context.motionDuration(
                      isM3 ? M3Motion.defaultSpatialDuration : _motion,
                    ),
                    curve: isM3
                        ? M3Motion.springCurve(
                            M3Motion.defaultSpatial,
                            M3Motion.defaultSpatialDuration,
                          )
                        : Curves.easeInOutCubicEmphasized,
                    builder: (context, t, _) => Opacity(
                      opacity: t.clamp(0.0, 1.0),
                      child: Transform.scale(
                        scaleX: t,
                        child: DecoratedBox(
                          decoration: ShapeDecoration(
                            color: indicatorColor,
                            shape: isM3
                                ? RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(
                                      M3Corner.full,
                                    ),
                                  )
                                : AppShape.full,
                          ),
                          child: const SizedBox.expand(),
                        ),
                      ),
                    ),
                  ),
                  Badge(
                    count: destination.badgeCount > 0
                        ? destination.badgeCount
                        : null,
                    visible: destination.badgeCount > 0,
                    child: iconWidget,
                  ),
                ],
              ),
            ),
            Text(
              destination.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.caption1
                  .of(context, emphasized: selected || !isM3)
                  .copyWith(
                    color: selected
                        ? colorScheme.onSurface
                        : colorScheme.onSurfaceVariant,
                  ),
            ),
          ],
        ),
      ),
    );
  }
}
