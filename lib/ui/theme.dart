import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../data/settings.dart';

/// 知乎蓝作为默认强调色种子（支持 Android 12+ Monet 覆盖）。
const defaultAccent = Color(0xFF0066FF);

/// 应用启动时采到的系统 Monet 壁纸种子色，供外观设置页与欢迎页展示真实预览色点。
Color? systemMonetLightSeed;
Color? systemMonetDarkSeed;

Color? systemMonetSeed({required bool dark}) =>
    dark ? systemMonetDarkSeed : systemMonetLightSeed;

/// 色相循环的周期与步长：36 秒走完一整圈，每 600ms 走 6°。
/// 周期是步长的整数倍，一格正好是一圈里的等分点——量化到格之后，同一拍里
/// 无论 build 多少次拿到的都是同一档颜色，不会「重新算一次时间」就换掉主题
/// 身份（[ThemeData] 没有 ==，身份一变就等于全树重建 + 一次主题过渡）。
const hueCyclePeriodMs = 36000;
const hueCycleStepMs = 600;
const hueCycleSteps = hueCyclePeriodMs ~/ hueCycleStepMs;

/// 色相循环现在走到第几格（`0 .. hueCycleSteps - 1`）。
int hueCycleStepAt(DateTime now) =>
    (now.millisecondsSinceEpoch % hueCyclePeriodMs) ~/ hueCycleStepMs;

/// 色相循环第 [step] 格的强调色。
int hueCycleArgb(int step, {required bool dark}) {
  final hue = (step % hueCycleSteps) / hueCycleSteps * 360;
  return argbFromHsv(hue, dark ? 0.78 : 0.82, dark ? 0.94 : 0.88);
}

int accentArgbAt(int configured, {required bool dark, DateTime? now}) {
  if (configured == accentHueCycle) {
    return hueCycleArgb(hueCycleStepAt(now ?? DateTime.now()), dark: dark);
  }
  if (configured == 0) {
    return (systemMonetSeed(dark: dark) ?? defaultAccent).toARGB32();
  }
  return configured | 0xFF000000;
}

Color accentColorAt(int configured, {required bool dark, DateTime? now}) =>
    Color(accentArgbAt(configured, dark: dark, now: now));

/// HSV → 0xAARRGGBB；[hue] 接受任意实数，会规整到一圈之内。
///
/// 调色盘滑杆与色相循环共用这一份实现：两条路径取出来的颜色必须是同一个算法，
/// 否则「色相循环停在某个角度」和「手动调到同一个角度」会跳出两个色。
int argbFromHsv(double hue, double saturation, double value) {
  final s = saturation.clamp(0.0, 1.0);
  final v = value.clamp(0.0, 1.0);
  final h = ((hue % 360) + 360) % 360;
  final c = v * s;
  final x = c * (1 - ((h / 60) % 2 - 1).abs());
  final m = v - c;
  final (double r, double g, double b) = switch (h ~/ 60) {
    0 => (c, x, 0),
    1 => (x, c, 0),
    2 => (0, c, x),
    3 => (0, x, c),
    4 => (x, 0, c),
    _ => (c, 0, x),
  };
  int channel(double v) => ((v + m) * 255).round().clamp(0, 255);
  return (0xFF << 24) | (channel(r) << 16) | (channel(g) << 8) | channel(b);
}

/// 0xAARRGGBB → HSV。调色盘拿它把当前强调色回填到三根滑杆上。
({double hue, double saturation, double value}) hsvFromArgb(int argb) {
  final r = ((argb >> 16) & 0xFF) / 255;
  final g = ((argb >> 8) & 0xFF) / 255;
  final b = (argb & 0xFF) / 255;
  final max = [r, g, b].reduce((a, b) => a > b ? a : b);
  final min = [r, g, b].reduce((a, b) => a < b ? a : b);
  final delta = max - min;
  final hue = switch (delta) {
    0 => 0.0,
    _ when max == r => (60 * ((g - b) / delta)) % 360,
    _ when max == g => 60 * ((b - r) / delta) + 120,
    _ => 60 * ((r - g) / delta) + 240,
  };
  return (
    hue: (hue % 360 + 360) % 360,
    saturation: max == 0 ? 0.0 : delta / max,
    value: max,
  );
}

/// `#RRGGBB` 文本；强调色永远不透明，alpha 不进这一份展示（也进不了输入）。
String argbToHex(int argb) =>
    '#${(argb & 0xFFFFFF).toRadixString(16).toUpperCase().padLeft(6, '0')}';

/// 解析用户输入的十六进制颜色：`RRGGBB` / `#RRGGBB` / `#RGB` / `0xRRGGBB`，
/// 也容忍把 alpha 一起粘进来（`#AARRGGBB`，只取后六位）。
///
/// 非法输入返回 null，由调用方决定提示方式。
int? parseArgbHex(String text) {
  var raw = text.trim().toUpperCase();
  if (raw.startsWith('#')) raw = raw.substring(1);
  if (raw.startsWith('0X')) raw = raw.substring(2);
  if (!RegExp(r'^[0-9A-F]+$').hasMatch(raw)) return null;
  raw = switch (raw.length) {
    3 => '${raw[0]}${raw[0]}${raw[1]}${raw[1]}${raw[2]}${raw[2]}',
    6 => raw,
    8 => raw.substring(2),
    _ => '',
  };
  if (raw.isEmpty) return null;
  return int.parse(raw, radix: 16) | 0xFF000000;
}

ThemeData bifuTheme({
  required Brightness brightness,
  required int accentArgb,
  ColorStyle style = ColorStyle.soft,
  UiStyle uiStyle = UiStyle.prism,
  double contrastLevel = 0.0,
  bool pureBlack = false,
  Color? exactAccent,
  bool backdrop = false,
  M3GlassConfig m3Glass = M3GlassConfig.subtle,
}) {
  final isM3 = uiStyle == UiStyle.material3;
  var scheme = seededColorScheme(
    seedColor: Color(accentArgb),
    brightness: brightness,
    style: style,
    uiStyle: uiStyle,
    contrastLevel: contrastLevel,
    pureBlack: pureBlack,
  );
  if (!isM3 && exactAccent != null && style != ColorStyle.monochrome) {
    // Prism 下直接拿取到的 Monet 强调色当 primary；M3 下交由 HCT DynamicScheme 推导，
    // 避免破坏 primaryContainer / onPrimary 对比度。
    scheme = scheme.copyWith(
      primary: exactAccent,
      onPrimary: _onAccent(exactAccent),
      surfaceTint: exactAccent,
    );
  }
  if (backdrop) {
    scheme = _withBackdropSurfaces(
      scheme,
      isM3: isM3,
      m3Glass: m3Glass,
      pureBlack: pureBlack,
    );
  }
  return ThemeData(
    colorScheme: scheme,
    uiStyle: uiStyle,
    scaffoldBackgroundColor: SurfaceLevel.page.colorOf(scheme, m3: isM3),
    fontFamilyFallback: const [
      'PingFang SC',
      'Noto Sans CJK SC',
      'Source Han Sans SC',
      'Microsoft YaHei',
      'sans-serif',
    ],
  );
}

/// 背景图模式下的半透明表面：
/// - Prism：页 < 卡片 < 浮层依次更实，文字对比度不靠纯色硬撑；
/// - M3 Expressive：委托 [m3BackdropColorScheme] 按轻雾/沉浸/关闭与对比度联动计算。
ColorScheme _withBackdropSurfaces(
  ColorScheme scheme, {
  bool isM3 = false,
  M3GlassConfig m3Glass = M3GlassConfig.subtle,
  bool pureBlack = false,
}) {
  if (isM3) {
    return m3BackdropColorScheme(scheme, glass: m3Glass, pureBlack: pureBlack);
  }
  Color a(Color color, double alpha) =>
      color.withValues(alpha: (color.a * alpha).clamp(0.0, 1.0));
  return scheme.copyWith(
    surface: a(scheme.surface, 0.70),
    surfaceDim: a(scheme.surfaceDim, 0.68),
    surfaceBright: a(scheme.surfaceBright, 0.86),
    surfaceContainerLowest: a(scheme.surfaceContainerLowest, 0.62),
    surfaceContainerLow: a(scheme.surfaceContainerLow, 0.66),
    surfaceContainer: a(scheme.surfaceContainer, 0.72),
    surfaceContainerHigh: a(scheme.surfaceContainerHigh, 0.82),
    surfaceContainerHighest: a(scheme.surfaceContainerHighest, 0.88),
  );
}

/// 楼中楼预览块与子回复卡片底色（对标 TiebaFrosted `monetSubPostSurface`）：
/// 在当前 [SurfaceLevel] 抬升一级后叠一层柔和的 `secondaryContainer`，跟随壁纸取色。
Color monetSubPostSurface(
  ColorScheme scheme,
  SurfaceLevel level, {
  bool isM3 = false,
}) {
  final base = isM3 ? scheme.surfaceContainerHigh : level.colorOf(scheme);
  final dark = scheme.brightness == Brightness.dark;
  return Color.alphaBlend(
    scheme.secondaryContainer.withValues(
      alpha: isM3 ? (dark ? 0.24 : 0.28) : (dark ? 0.36 : 0.42),
    ),
    base,
  );
}

/// 强调色上的文字：亮底用近黑，暗底用白。
Color _onAccent(Color color) => color.computeLuminance() > 0.55
    ? const Color(0xE6000000)
    : const Color(0xFFFFFFFF);

extension BifuColors on BuildContext {
  ColorScheme get scheme => Theme.of(this).colorScheme;
  Color get ink => scheme.onSurface;
  Color get inkSecondary => scheme.onSurfaceVariant;
  Color get inkTertiary => scheme.onSurfaceVariant.withValues(alpha: 0.7);
  Color get accent => scheme.primary;
  Color get danger => scheme.error;
  Color get success => const Color(0xFF30D158);
  Color get cardFill =>
      isM3 ? scheme.surfaceContainerLow : surfaceLevel.next.colorOf(scheme);
  Color get pageFill => SurfaceLevel.page.colorOf(scheme, m3: isM3);
  bool get isDark => scheme.brightness == Brightness.dark;
}

String formatCount(int value) {
  if (value < 10000) return '$value';
  if (value < 100000000) {
    final wan = value / 10000;
    return '${_trim(wan)}万';
  }
  final yi = value / 100000000;
  return '${_trim(yi)}亿';
}

String _trim(double value) {
  final text = value >= 100
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(1);
  return text.endsWith('.0') ? text.substring(0, text.length - 2) : text;
}

String joinMeta(List<String> parts) =>
    parts.where((part) => part.trim().isNotEmpty).join(' · ');
