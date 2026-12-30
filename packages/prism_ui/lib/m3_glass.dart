import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/widgets.dart';
import 'package:prism_ui/context.dart';
import 'package:prism_ui/hct/hct.dart';
import 'package:prism_ui/motion.dart';
import 'package:prism_ui/surface.dart';
import 'package:prism_ui/theme_data.dart';
import 'package:prism_ui/ui_style.dart';

/// MD3 色调毛玻璃强度档位（持久化进 `m3_glass_mode`，严禁重排枚举顺序）。
///
/// - `0` = [off]（纯色实底 / 零模糊）
/// - `1` = [subtle]（轻雾通透 · 默认）
/// - `2` = [full]（沉浸毛玻璃）
enum M3GlassMode {
  off(0, '关闭（实底）'),
  subtle(1, '轻雾通透'),
  full(2, '沉浸毛玻璃');

  const M3GlassMode(this.indexValue, this.label);

  final int indexValue;
  final String label;

  static M3GlassMode fromIndex(int? index) => switch (index) {
    0 => M3GlassMode.off,
    2 => M3GlassMode.full,
    _ => M3GlassMode.subtle,
  };
}

/// Material 3 底栏形态（持久化进 `m3_dock_layout`，严禁重排枚举顺序）。
///
/// - `0` = [fixed]（默认 62dp 贴底毛玻璃标准导航栏，随大字号增高 · 默认）
/// - `1` = [floating]（默认 62dp M3 Expressive 悬浮毛玻璃胶囊导航栏，随大字号增高）
enum M3DockLayout {
  fixed(0, '贴底毛玻璃'),
  floating(1, '悬浮胶囊');

  const M3DockLayout(this.indexValue, this.label);

  final int indexValue;
  final String label;

  static M3DockLayout fromIndex(int? index) =>
      index == 1 ? M3DockLayout.floating : M3DockLayout.fixed;
}

/// MD3 毛玻璃光学海拔层级。
enum M3GlassTier { canvas, reading, chrome, overlay, snackbar }

/// MD3 毛玻璃细边绘制边位。
enum M3GlassBorderEdges { all, top, bottom, end, none }

/// 预设快捷方案（设置页一键切换用）。
enum M3GlassPreset {
  clear(
    label: '清透',
    mode: M3GlassMode.full,
    opacity: 0.64,
    blurScale: 0.8,
  ),
  balanced(
    label: '均衡',
    mode: M3GlassMode.subtle,
    opacity: 0.78,
    blurScale: 1.0,
  ),
  frosted(
    label: '浓雾',
    mode: M3GlassMode.full,
    opacity: 0.86,
    blurScale: 1.3,
  );

  const M3GlassPreset({
    required this.label,
    required this.mode,
    required this.opacity,
    required this.blurScale,
  });

  final String label;
  final M3GlassMode mode;
  final double opacity;
  final double blurScale;

  M3GlassConfig get config => M3GlassConfig(
    mode: mode,
    opacity: opacity,
    blurScale: blurScale,
  );

  bool matches(M3GlassConfig other) =>
      mode == other.mode &&
      (opacity - other.opacity).abs() < 0.015 &&
      (blurScale - other.blurScale).abs() < 0.05;
}

/// 规范化 M3 毛玻璃不透明度到 `[0.45, 1.00]`。
double normalizeM3GlassOpacity(double value) {
  if (!value.isFinite) return M3GlassConfig.defaultOpacity;
  final clamped = value.clamp(M3GlassConfig.minOpacity, M3GlassConfig.maxOpacity);
  return (clamped * 100).round() / 100;
}

/// 规范化 M3 毛玻璃模糊系数到 `[0.0, 1.5]`。
double normalizeM3GlassBlur(double value) {
  if (!value.isFinite) return M3GlassConfig.defaultBlurScale;
  final clamped = value.clamp(
    M3GlassConfig.minBlurScale,
    M3GlassConfig.maxBlurScale,
  );
  return (clamped * 10).round() / 10;
}

/// MD3 毛玻璃配置快照（经 [UiStyleScope] 向下传播至整棵子树）。
@immutable
class M3GlassConfig {
  const M3GlassConfig({
    this.mode = M3GlassMode.subtle,
    this.opacity = defaultOpacity,
    this.blurScale = defaultBlurScale,
  });

  static const double minOpacity = 0.45;
  static const double maxOpacity = 1.00;
  static const double defaultOpacity = 0.78;
  static const double minBlurScale = 0.0;
  static const double maxBlurScale = 1.5;
  static const double defaultBlurScale = 1.0;

  static const off = M3GlassConfig(mode: M3GlassMode.off);
  static const subtle = M3GlassConfig(mode: M3GlassMode.subtle);
  static const full = M3GlassConfig(mode: M3GlassMode.full);

  final M3GlassMode mode;
  final double opacity;
  final double blurScale;

  bool get isEnabled => mode != M3GlassMode.off;

  bool get isFull => mode == M3GlassMode.full;

  M3GlassConfig copyWith({
    M3GlassMode? mode,
    double? opacity,
    double? blurScale,
  }) => M3GlassConfig(
    mode: mode ?? this.mode,
    opacity: opacity ?? this.opacity,
    blurScale: blurScale ?? this.blurScale,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is M3GlassConfig &&
          other.mode == mode &&
          (other.opacity - opacity).abs() < 0.001 &&
          (other.blurScale - blurScale).abs() < 0.001;

  @override
  int get hashCode =>
      Object.hash(mode, (opacity * 100).round(), (blurScale * 10).round());
}

/// 解析后的单层光学参数。
@immutable
class M3GlassSpec {
  const M3GlassSpec({
    required this.fillColor,
    required this.alpha,
    required this.sigma,
    required this.useBackdropFilter,
    required this.borderColor,
    required this.borderWidth,
    required this.sheenColor,
  });

  final Color fillColor;
  final double alpha;
  final double sigma;
  final bool useBackdropFilter;
  final Color borderColor;
  final double borderWidth;
  final Color sheenColor;

  /// 根据层级、主题、对比度、纯黑与用户参数解析精确光学参数。
  ///
  /// 红线：[M3GlassTier.canvas] 与 [M3GlassTier.reading] 恒定返回
  /// `useBackdropFilter == false`，确保滚动列表卡片绝不挂载 `BackdropFilter`。
  static M3GlassSpec resolve(
    ColorScheme scheme, {
    required M3GlassTier tier,
    required M3GlassConfig config,
    M3ContrastLevel contrastLevel = M3ContrastLevel.standard,
    bool pureBlack = false,
    Color? baseColor,
    double? baseAlpha,
    double? baseSigma,
    double? minAlpha,
    bool fullOnly = false,
    bool forceOpaque = false,
  }) {
    final dark = scheme.brightness == Brightness.dark;
    final modeActive =
        config.isEnabled && (!fullOnly || config.mode == M3GlassMode.full);

    final (defaultLightAlpha, defaultDarkAlpha, defaultAmoledAlpha, defaultSigma, defaultFloor) =
        switch (tier) {
          M3GlassTier.canvas => (0.56, 0.62, 0.72, 0.0, 0.36),
          M3GlassTier.reading => (0.76, 0.78, 0.80, 0.0, 0.52),
          M3GlassTier.chrome => (0.74, 0.74, 0.74, 16.0, 0.42),
          M3GlassTier.overlay => (0.74, 0.76, 0.78, 22.0, 0.62),
          M3GlassTier.snackbar => (0.88, 0.88, 0.88, 14.0, 0.80),
        };

    final rawBaseColor = baseColor ?? _defaultBaseColor(scheme, tier, pureBlack);
    final tonedBase = _applyTonalMist(
      scheme,
      rawBaseColor,
      tier: tier,
      pureBlack: pureBlack,
    );

    if (forceOpaque || (!modeActive && tier != M3GlassTier.canvas)) {
      return M3GlassSpec(
        fillColor: tonedBase.withValues(alpha: 1.0),
        alpha: 1.0,
        sigma: 0.0,
        useBackdropFilter: false,
        borderColor: const Color(0x00000000),
        borderWidth: 0.0,
        sheenColor: const Color(0x00000000),
      );
    }

    final nominalAlpha = baseAlpha ??
        (dark
            ? (pureBlack ? defaultAmoledAlpha : defaultDarkAlpha)
            : defaultLightAlpha);
    final delta = config.isEnabled
        ? config.opacity - M3GlassConfig.defaultOpacity
        : 0.0;
    var floor = math.max(defaultFloor, minAlpha ?? 0.0);
    var alpha = (nominalAlpha + delta).clamp(floor, 0.98);

    double borderWidth;
    Color borderColor;
    switch (contrastLevel) {
      case M3ContrastLevel.high:
        floor = math.max(floor, 0.92);
        alpha = math.max(alpha, floor).clamp(0.92, 0.98);
        borderWidth = 1.0;
        borderColor = scheme.outline;
      case M3ContrastLevel.medium:
        floor = math.max(floor, 0.82);
        alpha = math.max(alpha + 0.04, floor).clamp(0.82, 0.98);
        borderWidth = tier == M3GlassTier.overlay ? 0.0 : 0.75;
        borderColor = tier == M3GlassTier.overlay
            ? const Color(0x00000000)
            : _hairlineColor(scheme, tier).withValues(
                alpha: (_hairlineColor(scheme, tier).a * 1.3).clamp(0.0, 0.85),
              );
      case M3ContrastLevel.standard:
        borderWidth = switch (tier) {
          M3GlassTier.overlay => 0.0,
          M3GlassTier.chrome => 0.75,
          M3GlassTier.reading => 0.75,
          M3GlassTier.snackbar => 0.5,
          M3GlassTier.canvas => 0.0,
        };
        borderColor = _hairlineColor(scheme, tier);
    }

    final canBlur =
        modeActive &&
        tier != M3GlassTier.canvas &&
        tier != M3GlassTier.reading;
    final sigma = canBlur
        ? ((baseSigma ?? defaultSigma) * config.blurScale).clamp(0.0, 32.0)
        : 0.0;
    final useBlur = canBlur && sigma >= 0.5;

    final sheenColor = switch (tier) {
      M3GlassTier.canvas ||
      M3GlassTier.snackbar ||
      M3GlassTier.overlay => const Color(0x00000000),
      _ => const Color(0xFFFFFFFF).withValues(
        alpha: dark ? (pureBlack ? 0.08 : 0.10) : 0.34,
      ),
    };

    return M3GlassSpec(
      fillColor: tonedBase.withValues(alpha: alpha),
      alpha: alpha,
      sigma: sigma,
      useBackdropFilter: useBlur,
      borderColor: borderColor,
      borderWidth: borderWidth,
      sheenColor: sheenColor,
    );
  }

  static Color _defaultBaseColor(
    ColorScheme scheme,
    M3GlassTier tier,
    bool pureBlack,
  ) {
    final dark = scheme.brightness == Brightness.dark;
    if (dark && pureBlack) {
      final isMono = _isMonochrome(scheme);
      final hue = isMono ? 0.0 : Hct.fromInt(scheme.primary.toARGB32()).hue;
      final chroma = isMono ? 0.0 : 3.5;
      return switch (tier) {
        M3GlassTier.canvas => const Color(0xFF000000),
        M3GlassTier.reading => scheme.surfaceContainerLow,
        // 烟熏曜石黑（Smoked Obsidian）：避免纯黑半透明叠彩图发污。
        M3GlassTier.chrome => Color(Hct.from(hue, chroma, 6.5).toInt()),
        M3GlassTier.overlay => Color(Hct.from(hue, chroma, 9.0).toInt()),
        M3GlassTier.snackbar => scheme.inverseSurface,
      };
    }
    return switch (tier) {
      M3GlassTier.canvas => scheme.surface,
      M3GlassTier.reading => scheme.surfaceContainerLow,
      M3GlassTier.chrome => scheme.surfaceContainer,
      // 浅色弹层选用明亮的 surfaceBright 与 surfaceContainerLowest 混色，
      // 在 0.74 左右通透度下既保留明显毛玻璃彩透，又维持正文高对比度不发灰。
      M3GlassTier.overlay => dark
          ? scheme.surfaceContainerHigh
          : Color.lerp(
              scheme.surfaceBright,
              scheme.surfaceContainerLowest,
              0.5,
            )!,
      M3GlassTier.snackbar => scheme.inverseSurface,
    };
  }

  static bool _isMonochrome(ColorScheme scheme) =>
      Hct.fromInt(scheme.primary.toARGB32()).chroma < 6.0;

  static Color _applyTonalMist(
    ColorScheme scheme,
    Color base, {
    required M3GlassTier tier,
    required bool pureBlack,
  }) {
    final dark = scheme.brightness == Brightness.dark;
    if (tier == M3GlassTier.snackbar ||
        _isMonochrome(scheme) ||
        (dark && pureBlack && tier == M3GlassTier.canvas)) {
      return base;
    }
    final tintAlpha = switch (tier) {
      M3GlassTier.canvas => dark ? 0.02 : 0.015,
      M3GlassTier.reading => dark ? 0.025 : 0.02,
      M3GlassTier.chrome => dark ? (pureBlack ? 0.04 : 0.05) : 0.035,
      M3GlassTier.overlay => dark ? (pureBlack ? 0.04 : 0.06) : 0.04,
      M3GlassTier.snackbar => 0.0,
    };
    return Color.alphaBlend(
      scheme.surfaceTint.withValues(alpha: tintAlpha),
      base.withValues(alpha: 1.0),
    );
  }

  static Color _hairlineColor(ColorScheme scheme, M3GlassTier tier) {
    final dark = scheme.brightness == Brightness.dark;
    return switch (tier) {
      M3GlassTier.canvas => const Color(0x00000000),
      M3GlassTier.snackbar => scheme.onInverseSurface.withValues(alpha: 0.14),
      M3GlassTier.overlay => dark
          ? const Color(0xFFFFFFFF).withValues(alpha: 0.13)
          : Color.alphaBlend(
              const Color(0xFFFFFFFF).withValues(alpha: 0.52),
              scheme.outlineVariant.withValues(alpha: 0.34),
            ),
      M3GlassTier.chrome => dark
          ? const Color(0xFFFFFFFF).withValues(alpha: 0.11)
          : scheme.outlineVariant.withValues(alpha: 0.30),
      M3GlassTier.reading => dark
          ? scheme.outlineVariant.withValues(alpha: 0.34)
          : scheme.outlineVariant.withValues(alpha: 0.28),
    };
  }
}

/// 根据当前 M3 毛玻璃设置生成透明背景模式下的 5 阶动态 `ColorScheme`。
///
/// 卡片与分段行严格遵循 `M3GlassTier.reading`（零模糊、动态可调不透明度）。
ColorScheme m3BackdropColorScheme(
  ColorScheme scheme, {
  required M3GlassConfig glass,
  M3ContrastLevel contrastLevel = M3ContrastLevel.standard,
  bool pureBlack = false,
  double minReadingAlpha = 0.0,
}) {
  final dark = scheme.brightness == Brightness.dark;
  double resolveAlpha({
    required M3GlassTier tier,
    required double lightBase,
    required double darkBase,
    required double amoledBase,
    double floor = 0.52,
  }) {
    final nominal = dark ? (pureBlack ? amoledBase : darkBase) : lightBase;
    final delta = glass.isEnabled
        ? glass.opacity - M3GlassConfig.defaultOpacity
        : 0.0;
    final minA = tier == M3GlassTier.reading
        ? math.max(floor, minReadingAlpha)
        : floor;
    var a = (nominal + delta).clamp(minA, 0.98);
    if (contrastLevel == M3ContrastLevel.high) {
      a = math.max(a, 0.92);
    } else if (contrastLevel == M3ContrastLevel.medium) {
      a = math.max(a + 0.04, 0.82);
    }
    return a.clamp(0.0, 1.0);
  }

  Color apply(Color color, double alpha) =>
      color.withValues(alpha: (color.a * alpha).clamp(0.0, 1.0));

  return scheme.copyWith(
    surface: apply(
      scheme.surface,
      resolveAlpha(
        tier: M3GlassTier.canvas,
        lightBase: 0.56,
        darkBase: 0.62,
        amoledBase: 0.72,
        floor: 0.36,
      ),
    ),
    surfaceDim: apply(
      scheme.surfaceDim,
      resolveAlpha(
        tier: M3GlassTier.canvas,
        lightBase: 0.54,
        darkBase: 0.60,
        amoledBase: 0.70,
        floor: 0.36,
      ),
    ),
    surfaceBright: apply(
      scheme.surfaceBright,
      resolveAlpha(
        tier: M3GlassTier.reading,
        lightBase: 0.84,
        darkBase: 0.84,
        amoledBase: 0.86,
        floor: 0.60,
      ),
    ),
    surfaceContainerLowest: apply(
      scheme.surfaceContainerLowest,
      resolveAlpha(
        tier: M3GlassTier.reading,
        lightBase: 0.68,
        darkBase: 0.70,
        amoledBase: 0.74,
        floor: 0.50,
      ),
    ),
    surfaceContainerLow: apply(
      scheme.surfaceContainerLow,
      resolveAlpha(
        tier: M3GlassTier.reading,
        lightBase: 0.76,
        darkBase: 0.78,
        amoledBase: 0.80,
        floor: 0.52,
      ),
    ),
    surfaceContainer: apply(
      scheme.surfaceContainer,
      resolveAlpha(
        tier: M3GlassTier.reading,
        lightBase: 0.80,
        darkBase: 0.82,
        amoledBase: 0.84,
        floor: 0.56,
      ),
    ),
    surfaceContainerHigh: apply(
      scheme.surfaceContainerHigh,
      resolveAlpha(
        tier: M3GlassTier.reading,
        lightBase: 0.84,
        darkBase: 0.86,
        amoledBase: 0.86,
        floor: 0.60,
      ),
    ),
    surfaceContainerHighest: apply(
      scheme.surfaceContainerHighest,
      resolveAlpha(
        tier: M3GlassTier.reading,
        lightBase: 0.88,
        darkBase: 0.90,
        amoledBase: 0.90,
        floor: 0.66,
      ),
    ),
  );
}

/// 返回 M3 弹窗 / 底部面板在当前毛玻璃开关下的背景遮罩色。
Color m3ModalScrimOf(BuildContext context) {
  final scheme = context.colorScheme;
  final glassOn = context.isM3GlassOn;
  return scheme.scrim.withValues(alpha: glassOn ? 0.24 : 0.32);
}

/// MD3 色调毛玻璃表面容器（基于 Flutter 原生 `BackdropGroup` + `BackdropFilter.grouped`）。
///
/// 安全与性能约束：
/// - 圆角容器一律使用 [ClipRRect]（禁止超椭圆裁剪，避免 iOS Impeller 绘制异常）；
/// - `ImageFilter.blur` 强制使用 `TileMode.clamp` 消除边沿暗边；
/// - 外层包裹 [RepaintBoundary] 阻断模糊层与滚动列表互相触发脏区重绘；
/// - 固定 `sigma` 仅通过 [AnimatedContainer] 平滑过渡填充色与细边，禁止逐帧插值模糊核；
/// - [M3GlassTier.reading] 与 [M3GlassTier.canvas] 永不挂载 [BackdropFilter]。
class M3GlassSurface extends StatelessWidget {
  const M3GlassSurface({
    super.key,
    required this.tier,
    required this.child,
    this.baseColor,
    this.baseAlpha,
    this.baseSigma,
    this.minAlpha,
    this.borderRadius,
    this.active = true,
    this.grouped = true,
    this.fullOnly = false,
    this.borderEdges = M3GlassBorderEdges.all,
    this.elevation = 0,
    this.shadowColor,
    this.enableSheen = true,
    this.animate = true,
    this.clipBehavior = Clip.antiAlias,
  });

  final M3GlassTier tier;
  final Widget child;
  final Color? baseColor;
  final double? baseAlpha;
  final double? baseSigma;
  final double? minAlpha;
  final BorderRadius? borderRadius;

  /// 当为 `false`（如顶栏尚处于列表顶部）时暂停模糊并呈现 [inactiveColor] / 未激活底色；
  /// 若 [M3GlassSpec.useBackdropFilter] 为真仍保持同一树节点以防滚动抖动重挂载。
  final bool active;

  /// 为 `true` 时使用 [BackdropFilter.grouped] 与同级栏位共享采样。
  final bool grouped;

  /// 为 `true` 时仅在 [M3GlassMode.full] 下启用真模糊。
  final bool fullOnly;

  final M3GlassBorderEdges borderEdges;
  final double elevation;
  final Color? shadowColor;
  final bool enableSheen;
  final bool animate;
  final Clip clipBehavior;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final config = context.m3Glass;
    final contrast = context.contrastLevel;
    final pureBlack = context.isPureBlack;
    final hasBackdrop = context.hasBackdrop;
    final spec = M3GlassSpec.resolve(
      scheme,
      tier: tier,
      config: config,
      contrastLevel: contrast,
      pureBlack: pureBlack,
      baseColor: baseColor,
      baseAlpha: baseAlpha,
      baseSigma: baseSigma,
      minAlpha: minAlpha,
      fullOnly: fullOnly,
    );

    final radius = borderRadius;
    final isRounded = radius != null && radius != BorderRadius.zero;
    final effectiveBase = baseColor ??
        M3GlassSpec._defaultBaseColor(scheme, tier, pureBlack);
    final inactiveColor = hasBackdrop
        ? effectiveBase.withValues(
            alpha: M3GlassSpec.resolve(
              scheme,
              tier: M3GlassTier.canvas,
              config: config,
              contrastLevel: contrast,
              pureBlack: pureBlack,
              baseColor: baseColor,
            ).alpha,
          )
        : (tier == M3GlassTier.chrome
              ? scheme.surface
              : effectiveBase.withValues(alpha: 1.0));

    final showGlass = active && spec.useBackdropFilter;
    final fillColor = active
        ? spec.fillColor
        : (tier == M3GlassTier.chrome ? inactiveColor : spec.fillColor);
    final isBorderUniform =
        !isRounded || borderEdges == M3GlassBorderEdges.all;
    final boxBorder = active && isBorderUniform
        ? _buildBorder(spec.borderColor, spec.borderWidth, borderEdges)
        : null;
    final drawCustomTopRim =
        active && isRounded && borderEdges == M3GlassBorderEdges.top && spec.borderWidth > 0 && spec.borderColor.a > 0;
    final gradient = active && enableSheen && config.isEnabled && spec.sheenColor.a > 0
        ? LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              spec.sheenColor.withValues(alpha: spec.sheenColor.a * 0.28),
              const Color(0x00000000),
            ],
            stops: const [0.0, 0.35],
          )
        : null;

    final decoration = BoxDecoration(
      color: fillColor,
      borderRadius: isRounded ? radius : null,
      gradient: gradient,
    );
    final foregroundDecoration = boxBorder == null
        ? null
        : BoxDecoration(
            borderRadius: isRounded ? radius : null,
            border: boxBorder,
          );

    final duration = animate
        ? context.motionDuration(M3Motion.scrolledUnderDuration)
        : Duration.zero;
    Widget surfaceBody = AnimatedContainer(
      duration: duration,
      curve: Curves.easeOutCubic,
      decoration: decoration,
      foregroundDecoration: foregroundDecoration,
      child: child,
    );
    if (drawCustomTopRim) {
      surfaceBody = CustomPaint(
        foregroundPainter: _RoundedTopRimPainter(
          radius: radius,
          color: spec.borderColor,
          width: spec.borderWidth,
        ),
        child: surfaceBody,
      );
    }

    if (spec.useBackdropFilter) {
      final filter = ImageFilter.blur(
        sigmaX: spec.sigma,
        sigmaY: spec.sigma,
        tileMode: TileMode.clamp,
      );
      surfaceBody = grouped
          ? BackdropFilter.grouped(
              filter: filter,
              enabled: showGlass,
              child: surfaceBody,
            )
          : BackdropFilter(
              filter: filter,
              enabled: showGlass,
              child: surfaceBody,
            );
      surfaceBody = isRounded
          ? ClipRRect(
              borderRadius: radius,
              clipBehavior: clipBehavior,
              child: surfaceBody,
            )
          : ClipRect(child: surfaceBody);
      surfaceBody = RepaintBoundary(child: surfaceBody);
    } else if (isRounded && clipBehavior != Clip.none) {
      surfaceBody = ClipRRect(
        borderRadius: radius,
        clipBehavior: clipBehavior,
        child: surfaceBody,
      );
    }

    if (elevation > 0) {
      final resolvedShadow = shadowColor ??
          scheme.shadow.withValues(
            alpha: scheme.brightness == Brightness.dark ? 0.36 : 0.14,
          );
      // 仅在圆角外侧绘制柔和投影，禁止 PhysicalShape 在半透明 BackdropFilter 正下方
      // 铺满实心暗影（否则模糊采样会把整个毛玻璃卡片染成污浊暗灰）。
      return CustomPaint(
        painter: _OuterShadowPainter(
          radius: radius ?? BorderRadius.zero,
          elevation: elevation,
          color: resolvedShadow,
        ),
        child: Surface(
          color: const Color(0x00000000),
          shape: RoundedRectangleBorder(
            borderRadius: radius ?? BorderRadius.zero,
          ),
          elevation: 0,
          clipBehavior: Clip.none,
          child: surfaceBody,
        ),
      );
    }
    return surfaceBody;
  }

  static BoxBorder? _buildBorder(
    Color color,
    double width,
    M3GlassBorderEdges edges,
  ) {
    if (edges == M3GlassBorderEdges.none || width <= 0 || color.a <= 0) {
      return null;
    }
    final side = BorderSide(color: color, width: width);
    return switch (edges) {
      M3GlassBorderEdges.all => Border.fromBorderSide(side),
      M3GlassBorderEdges.top => Border(top: side),
      M3GlassBorderEdges.bottom => Border(bottom: side),
      M3GlassBorderEdges.end => BorderDirectional(end: side),
      M3GlassBorderEdges.none => null,
    };
  }
}

/// 仅提供 M3 毛玻璃非模糊读卡区细边（零 `BackdropFilter`），供信息流卡片与分组行复用。
BorderSide m3ReadingBorderSide(BuildContext context, {Color? fill}) {
  final scheme = context.colorScheme;
  final config = context.m3Glass;
  final effectiveFill = fill ?? scheme.surfaceContainerLow;
  if (!context.isM3 || (!config.isEnabled && effectiveFill.a >= 0.999)) {
    return BorderSide.none;
  }
  final spec = M3GlassSpec.resolve(
    scheme,
    tier: M3GlassTier.reading,
    config: config,
    contrastLevel: context.contrastLevel,
    pureBlack: context.isPureBlack,
  );
  if (effectiveFill.a >= 0.999 &&
      context.contrastLevel != M3ContrastLevel.high) {
    return BorderSide.none;
  }
  return spec.borderWidth > 0 && spec.borderColor.a > 0
      ? BorderSide(color: spec.borderColor, width: spec.borderWidth)
      : BorderSide.none;
}

class _RoundedTopRimPainter extends CustomPainter {
  const _RoundedTopRimPainter({
    required this.radius,
    required this.color,
    required this.width,
  });

  final BorderRadius radius;
  final Color color;
  final double width;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || width <= 0 || color.a <= 0) return;
    final rect = Offset.zero & size;
    final half = width / 2;
    final rrect = radius.toRRect(rect.deflate(half));
    final path = Path()
      ..moveTo(rrect.left, rrect.top + rrect.tlRadiusY)
      ..arcToPoint(
        Offset(rrect.left + rrect.tlRadiusX, rrect.top),
        radius: Radius.elliptical(rrect.tlRadiusX, rrect.tlRadiusY),
      )
      ..lineTo(rrect.right - rrect.trRadiusX, rrect.top)
      ..arcToPoint(
        Offset(rrect.right, rrect.top + rrect.trRadiusY),
        radius: Radius.elliptical(rrect.trRadiusX, rrect.trRadiusY),
      );
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(covariant _RoundedTopRimPainter oldDelegate) =>
      oldDelegate.radius != radius ||
      oldDelegate.color != color ||
      oldDelegate.width != width;
}

/// 严格裁去圆角内部的外侧柔和阴影画笔，避免半透明毛玻璃内部出现暗影污底。
class _OuterShadowPainter extends CustomPainter {
  const _OuterShadowPainter({
    required this.radius,
    required this.elevation,
    required this.color,
  });

  final BorderRadius radius;
  final double elevation;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || elevation <= 0 || color.a <= 0) return;
    final rect = Offset.zero & size;
    final rrect = radius.toRRect(rect);
    final blurSigma = (elevation * 1.8).clamp(2.0, 18.0);
    final dy = (elevation * 0.5).clamp(1.0, 6.0);
    final clipPath = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(rect.inflate(blurSigma * 3 + dy + 8))
      ..addRRect(rrect);
    canvas.save();
    canvas.clipPath(clipPath);
    canvas.drawRRect(
      rrect.shift(Offset(0, dy)),
      Paint()
        ..color = color
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, blurSigma),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _OuterShadowPainter oldDelegate) =>
      oldDelegate.radius != radius ||
      oldDelegate.elevation != elevation ||
      oldDelegate.color != color;
}

/// 供设置页毛玻璃预览沙盒使用的高对比度几何彩底：
/// 锐利色带、色球与细格横穿顶栏与底栏下方，拖动透明度或模糊度滑杆时变化肉眼立见。
class M3GlassPreviewBackdrop extends StatelessWidget {
  const M3GlassPreviewBackdrop({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return CustomPaint(
      painter: _M3GlassPreviewBackdropPainter(
        base: scheme.surfaceContainerLowest,
        primary: scheme.primary,
        secondary: scheme.secondary,
        tertiary: scheme.tertiary,
        primaryContainer: scheme.primaryContainer,
        tertiaryContainer: scheme.tertiaryContainer,
        dark: scheme.brightness == Brightness.dark,
      ),
    );
  }
}

class _M3GlassPreviewBackdropPainter extends CustomPainter {
  const _M3GlassPreviewBackdropPainter({
    required this.base,
    required this.primary,
    required this.secondary,
    required this.tertiary,
    required this.primaryContainer,
    required this.tertiaryContainer,
    required this.dark,
  });

  final Color base;
  final Color primary;
  final Color secondary;
  final Color tertiary;
  final Color primaryContainer;
  final Color tertiaryContainer;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    // 1. 柔和底色渐变
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.lerp(base, primaryContainer, dark ? 0.35 : 0.45)!,
            Color.lerp(base, tertiaryContainer, dark ? 0.32 : 0.42)!,
          ],
        ).createShader(rect),
    );

    // 2. 锐利几何色带（横穿顶栏、卡片与底栏下方，模糊 0% vs 100% 边界差异极明显）
    final stripePaint = Paint()
      ..color = primary.withValues(alpha: dark ? 0.55 : 0.42)
      ..strokeWidth = 10
      ..style = PaintingStyle.stroke;
    for (double x = -size.height; x < size.width + size.height; x += 42) {
      canvas.drawLine(
        Offset(x, 0),
        Offset(x + size.height * 0.72, size.height),
        stripePaint,
      );
    }

    // 3. 高饱和色球与锐利色块：分别压在顶栏、卡片边缘与底栏正后方
    canvas.drawCircle(
      Offset(size.width * 0.18, 22),
      32,
      Paint()..color = primary.withValues(alpha: dark ? 0.85 : 0.78),
    );
    canvas.drawCircle(
      Offset(size.width * 0.78, 26),
      28,
      Paint()..color = tertiary.withValues(alpha: dark ? 0.82 : 0.76),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(size.width * 0.36, size.height * 0.34, 72, 46),
        const Radius.circular(12),
      ),
      Paint()..color = secondary.withValues(alpha: dark ? 0.75 : 0.68),
    );
    canvas.drawCircle(
      Offset(size.width * 0.24, size.height - 24),
      34,
      Paint()..color = tertiary.withValues(alpha: dark ? 0.85 : 0.80),
    );
    canvas.drawCircle(
      Offset(size.width * 0.74, size.height - 22),
      36,
      Paint()..color = primary.withValues(alpha: dark ? 0.88 : 0.82),
    );

    // 4. 锐利高对比细圆点阵列，便于肉眼辨认模糊核细微变化
    final dotPaint = Paint()
      ..color = (dark ? const Color(0xFFFFFFFF) : const Color(0xFF101418))
          .withValues(alpha: dark ? 0.42 : 0.30);
    for (double y = 14; y < size.height; y += 22) {
      for (double x = 16; x < size.width; x += 26) {
        canvas.drawCircle(Offset(x, y), 2.4, dotPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _M3GlassPreviewBackdropPainter oldDelegate) =>
      oldDelegate.base != base ||
      oldDelegate.primary != primary ||
      oldDelegate.secondary != secondary ||
      oldDelegate.tertiary != tertiary ||
      oldDelegate.primaryContainer != primaryContainer ||
      oldDelegate.tertiaryContainer != tertiaryContainer ||
      oldDelegate.dark != dark;
}
