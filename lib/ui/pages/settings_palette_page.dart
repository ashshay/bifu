import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/settings.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';

/// 自定义调色盘：任意强调色（色相 / 饱和度 / 明度 / 十六进制）+ 收藏的一排颜色。
///
/// 拖动滑杆只改这一页的草稿色，页顶预览实时跟着变；点「应用为强调色」才写进设置、
/// 把整套主题换过去。收藏与当前用色分开存：盘子里的是候选，删一个不会改动正在
/// 使用的主题，换色也不会把收藏洗掉。
class SettingsPalettePage extends StatefulWidget {
  const SettingsPalettePage({super.key});

  @override
  State<SettingsPalettePage> createState() => _SettingsPalettePageState();
}

class _SettingsPalettePageState extends State<SettingsPalettePage> {
  final TextEditingController _hex = TextEditingController(
    text: argbToHex(defaultAccent.toARGB32()),
  );

  double _hue = 0;
  double _saturation = 0;
  double _value = 0;
  String? _hexError;
  bool _seeded = false;

  int get _draftArgb => argbFromHsv(_hue, _saturation, _value);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_seeded) return;
    _seeded = true;
    // 草稿从当前强调色起步：色相循环取它此刻那一格，Monet 取壁纸种子。
    final settings = context.read<BifuSettings>();
    final seed = accentArgbAt(
      settings.accentColor,
      dark: Theme.of(context).brightness == Brightness.dark,
    );
    final hsv = hsvFromArgb(seed);
    _hue = hsv.hue;
    _saturation = hsv.saturation;
    _value = hsv.value;
    _hex.text = argbToHex(seed);
  }

  @override
  void dispose() {
    _hex.dispose();
    super.dispose();
  }

  /// 三根滑杆的消息统一走这里：改草稿色，同时把十六进制框回填成同一个颜色。
  void _updateDraft({double? hue, double? saturation, double? value}) {
    setState(() {
      _hue = hue ?? _hue;
      _saturation = saturation ?? _saturation;
      _value = value ?? _value;
      _hexError = null;
    });
    _syncHexField();
  }

  void _syncHexField() {
    final text = argbToHex(_draftArgb);
    if (_hex.text.toUpperCase() == text) return;
    _hex.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  /// 把手输的十六进制套成草稿色（不直接改主题：用户还要看一眼预览）。
  void _commitHex() {
    final parsed = parseArgbHex(_hex.text);
    if (parsed == null) {
      setState(() => _hexError = '请输入 #RRGGBB 或 #RGB 形式的颜色');
      return;
    }
    Haptics.selectionClick();
    final hsv = hsvFromArgb(parsed);
    _updateDraft(hue: hsv.hue, saturation: hsv.saturation, value: hsv.value);
  }

  /// 选中一个现成的颜色（收藏 / 预设）：既套用，也把它回填到滑杆上。
  ///
  /// Monet 与色相循环不是某一个具体颜色，只套用、不回填——回填会把草稿变成黑色，
  /// 用户接着一动滑杆就悄悄换成了纯黑。
  Future<void> _pick(int argb) async {
    if (argb > 0 && argb != accentHueCycle) {
      final hsv = hsvFromArgb(argb);
      _updateDraft(hue: hsv.hue, saturation: hsv.saturation, value: hsv.value);
    }
    await _apply(argb);
  }

  Future<void> _apply(int argb) async {
    Haptics.selectionClick();
    await context.read<BifuSettings>().setAccentColor(argb);
  }

  Future<void> _saveDraft() async {
    Haptics.selectionClick();
    context.read<BifuSettings>().addAccentPaletteColor(_draftArgb);
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<BifuSettings>();
    final scheme = context.colorScheme;
    final draft = _draftArgb;
    final saved = settings.accentPalette.contains(draft);
    final applied = settings.accentColor == draft;

    return BifuPage(
      title: '自定义调色盘',
      leading: const BifuBackButton(),
      actions: [
        if (settings.accentPalette.isNotEmpty)
          TextButton(
            onPressed: () {
              Haptics.selectionClick();
              settings.clearAccentPalette();
            },
            child: const Text('清空收藏'),
          ),
      ],
      body: ListView(
        padding: EdgeInsets.only(
          top: pageTopInset(context) + 4,
          bottom: pageBottomInset(context),
        ),
        children: [
          const _SectionTitle('预览'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: _AccentPreview(
              argb: draft,
              style: settings.activeColorStyle,
              uiStyle: settings.uiStyle,
              pureBlack: settings.pureBlack,
              contrastLevel: settings.contrastLevel.value,
            ),
          ),
          const _SectionTitle('调色'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: BifuCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _PaletteSlider(
                    sliderKey: const ValueKey('palette-hue-slider'),
                    title: '色相',
                    valueText: '${_hue.round()}°',
                    value: _hue,
                    min: 0,
                    max: 360,
                    onChanged: (value) => _updateDraft(hue: value),
                    trackGradient: const [
                      Color(0xFFFF3B30),
                      Color(0xFFFFCC00),
                      Color(0xFF34C759),
                      Color(0xFF32ADE6),
                      Color(0xFF5856D6),
                      Color(0xFFFF2D55),
                    ],
                  ),
                  _PaletteSlider(
                    sliderKey: const ValueKey('palette-saturation-slider'),
                    title: '饱和度',
                    valueText: '${(_saturation * 100).round()}%',
                    value: _saturation,
                    min: 0,
                    max: 1,
                    onChanged: (value) => _updateDraft(saturation: value),
                    trackGradient: [
                      _toColor(argbFromHsv(_hue, 0, _value)),
                      _toColor(argbFromHsv(_hue, 1, _value)),
                    ],
                  ),
                  _PaletteSlider(
                    sliderKey: const ValueKey('palette-value-slider'),
                    title: '明度',
                    valueText: '${(_value * 100).round()}%',
                    value: _value,
                    min: 0,
                    max: 1,
                    onChanged: (value) => _updateDraft(value: value),
                    trackGradient: [
                      const Color(0xFF000000),
                      _toColor(argbFromHsv(_hue, _saturation, 1)),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Container(
                    height: 0.5,
                    color: scheme.outlineVariant.withValues(alpha: 0.45),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          key: const ValueKey('palette-hex-field'),
                          controller: _hex,
                          decoration: const InputDecoration(
                            hintText: '#RRGGBB',
                          ),
                          onSubmitted: (_) => _commitHex(),
                        ),
                      ),
                      const SizedBox(width: 10),
                      TextButton(
                        onPressed: _commitHex,
                        child: const Text('套用'),
                      ),
                    ],
                  ),
                  if (_hexError != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      _hexError!,
                      style: AppTextStyle.caption1
                          .of(context)
                          .copyWith(color: scheme.error),
                    ),
                  ],
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
            child: Row(
              children: [
                Expanded(
                  child: FilledButton(
                    key: const ValueKey('palette-apply-button'),
                    onPressed: applied ? null : () => _apply(draft),
                    child: Text(applied ? '已应用' : '应用为强调色'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton(
                    key: const ValueKey('palette-save-button'),
                    onPressed: saved ? null : _saveDraft,
                    child: Text(saved ? '已收藏' : '收藏到调色盘'),
                  ),
                ),
              ],
            ),
          ),
          const _SectionTitle('我的调色盘'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: BifuCard(
              child: settings.accentPalette.isEmpty
                  ? Text(
                      '还没有收藏的颜色。调好一个色之后点上面的「收藏到调色盘」，'
                      '以后一点就能换回来。',
                      style: AppTextStyle.footnote
                          .of(context)
                          .copyWith(color: scheme.onSurfaceVariant),
                    )
                  : Wrap(
                      spacing: 12,
                      runSpacing: 10,
                      children: [
                        for (final argb in settings.accentPalette)
                          _ColorSwatch(
                            key: ValueKey('palette-saved-$argb'),
                            argb: argb,
                            selected: argb == settings.accentColor,
                            onPressed: () => _pick(argb),
                            onLongPress: () {
                              Haptics.selectionClick();
                              settings.removeAccentPaletteColor(argb);
                            },
                          ),
                      ],
                    ),
            ),
          ),
          if (settings.accentPalette.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 6, 18, 0),
              child: Text(
                '点按套用 · 长按从收藏里移除',
                style: AppTextStyle.caption1
                    .of(context)
                    .copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          const _SectionTitle('预设'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final preset in accentPresets)
                  _PresetChip(
                    key: ValueKey('palette-preset-${preset.argb}'),
                    label: preset.label,
                    argb: preset.argb,
                    active: settings.accentColor == preset.argb,
                    // 预设也走 [_pick]：既套用，也把三根滑杆摆到它那一档，
                    // 用户可以直接接着微调。
                    onPressed: () => _pick(preset.argb),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 10, 18, 0),
            child: Text(
              '强调色只影响界面里的一层主色与微染；知乎的图片、头像与内容配色不受影响。',
              style: AppTextStyle.caption1
                  .of(context)
                  .copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 18, 16, 8),
      child: Text(
        title,
        style: AppTextStyle.footnote
            .of(context, emphasized: true)
            .copyWith(color: context.colorScheme.onSurfaceVariant),
      ),
    );
  }
}

Color _toColor(int argb) => Color(argb);

/// 预览主题按「色 + 明暗 + 配色风格」缓存：拖滑杆时每一帧都要走一遍 HCT 取色，
/// 缓存之后只有真正换了颜色的那几帧才付这份开销。
final Map<String, ThemeData> _previewThemes = {};

ThemeData _previewTheme(
  int argb,
  Brightness brightness,
  ColorStyle style, {
  required UiStyle uiStyle,
  required bool pureBlack,
  required double contrastLevel,
}) {
  final key =
      '${brightness.name}-${uiStyle.index}-$argb-${style.index}-${pureBlack ? 1 : 0}-${contrastLevel.toStringAsFixed(1)}';
  if (_previewThemes.length > 32) _previewThemes.clear();
  return _previewThemes.putIfAbsent(
    key,
    () => bifuTheme(
      brightness: brightness,
      accentArgb: argb,
      style: style,
      uiStyle: uiStyle,
      pureBlack: pureBlack,
      contrastLevel: contrastLevel,
    ),
  );
}

/// 草稿色的实时预览：用真正会生效的那套主题算法渲染一小块界面。
class _AccentPreview extends StatelessWidget {
  const _AccentPreview({
    required this.argb,
    required this.style,
    required this.uiStyle,
    required this.pureBlack,
    required this.contrastLevel,
  });

  final int argb;
  final ColorStyle style;
  final UiStyle uiStyle;
  final bool pureBlack;
  final double contrastLevel;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final preview = _previewTheme(
      argb,
      brightness,
      style,
      uiStyle: uiStyle,
      pureBlack: pureBlack,
      contrastLevel: contrastLevel,
    );
    return Theme(
      data: preview,
      child: Builder(
        builder: (context) {
          final scheme = context.colorScheme;
          final onAccent = scheme.onPrimary;
          return BifuCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: ShapeDecoration(
                        color: scheme.primary,
                        shape: AppShape.full,
                      ),
                      child: Center(
                        child: GlyphIcon(
                          BifuGlyphs.palette,
                          size: 20,
                          color: onAccent,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            argbToHex(argb),
                            style: AppTextStyle.headline
                                .of(context, emphasized: true)
                                .toTabular
                                .copyWith(color: scheme.onSurface),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '主色 ${argbToHex(scheme.primary.toARGB32())} · '
                            '${style.name}',
                            style: AppTextStyle.caption1
                                .of(context)
                                .copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 7,
                      ),
                      decoration: ShapeDecoration(
                        color: scheme.primary,
                        shape: AppShape.full,
                      ),
                      child: Text(
                        '主要按钮',
                        style: AppTextStyle.footnote
                            .of(context, emphasized: true)
                            .copyWith(color: onAccent),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: ShapeDecoration(
                        color: scheme.primary.withValues(alpha: 0.14),
                        shape: AppShape.full,
                      ),
                      child: Text(
                        '标签',
                        style: AppTextStyle.caption1
                            .of(context, emphasized: true)
                            .copyWith(color: scheme.primary),
                      ),
                    ),
                    const Spacer(),
                    Text(
                      'Bifu · 首页',
                      style: AppTextStyle.footnote
                          .of(context)
                          .copyWith(color: scheme.primary),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// 一根带标题、数值与可选渐变的滑杆。
class _PaletteSlider extends StatelessWidget {
  const _PaletteSlider({
    required this.sliderKey,
    required this.title,
    required this.valueText,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.trackGradient,
  });

  final Key sliderKey;
  final String title;
  final String valueText;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;
  final List<Color>? trackGradient;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final gradient = trackGradient;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Text(
              title,
              style: AppTextStyle.subheadline
                  .of(context, emphasized: true)
                  .copyWith(color: scheme.onSurface),
            ),
            const Spacer(),
            Text(
              valueText,
              style: AppTextStyle.footnote
                  .of(context, emphasized: true)
                  .toTabular
                  .copyWith(color: scheme.primary),
            ),
          ],
        ),
        if (gradient != null)
          Container(
            height: 6,
            margin: const EdgeInsets.only(top: 2),
            decoration: ShapeDecoration(
              gradient: LinearGradient(colors: gradient),
              shape: AppShape.full,
            ),
          ),
        Slider(
          key: sliderKey,
          value: value.clamp(min, max),
          min: min,
          max: max,
          label: valueText,
          onChanged: onChanged,
        ),
      ],
    );
  }
}

/// 收藏/预设里的一颗色点。
class _ColorSwatch extends StatelessWidget {
  const _ColorSwatch({
    super.key,
    required this.argb,
    required this.onPressed,
    this.onLongPress,
    this.selected = false,
  });

  final int argb;
  final VoidCallback onPressed;
  final VoidCallback? onLongPress;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final color = Color(argb);
    final mark = color.computeLuminance() > 0.55
        ? const Color(0xE6000000)
        : const Color(0xFFFFFFFF);
    return Semantics(
      button: true,
      selected: selected,
      label: '强调色 ${argbToHex(argb)}',
      child: GestureDetector(
        onTap: onPressed,
        onLongPress: onLongPress,
        child: Container(
          width: 44,
          height: 44,
          decoration: ShapeDecoration(
            color: color,
            shape: CircleBorder(
              side: BorderSide(
                color: selected
                    ? scheme.onSurface
                    : scheme.outlineVariant.withValues(alpha: 0.55),
                width: selected ? 2.5 : 1,
              ),
            ),
          ),
          child: selected
              ? Center(child: GlyphIcon(Glyphs.check, size: 18, color: mark))
              : null,
        ),
      ),
    );
  }
}

/// 预设胶囊：真颜色带一颗色点，Monet / 色相循环这类「不是某个固定颜色」的
/// 取值带一个图标，免得摆两颗假色点。
class _PresetChip extends StatelessWidget {
  const _PresetChip({
    super.key,
    required this.label,
    required this.argb,
    required this.active,
    required this.onPressed,
  });

  final String label;
  final int argb;
  final bool active;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final isColor = argb > 0 && argb != accentHueCycle;
    return GestureDetector(
      onTap: onPressed,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: ShapeDecoration(
          color: active
              ? scheme.primary.withValues(alpha: 0.16)
              : scheme.onSurface.withValues(alpha: 0.06),
          shape: AppShape.full,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isColor)
              Container(
                width: 14,
                height: 14,
                decoration: ShapeDecoration(
                  color: Color(argb),
                  shape: AppShape.full,
                ),
              )
            else
              GlyphIcon(
                argb == accentHueCycle
                    ? BifuGlyphs.refresh
                    : BifuGlyphs.palette,
                size: 14,
                color: active ? scheme.primary : scheme.onSurfaceVariant,
              ),
            const SizedBox(width: 6),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.caption1
                  .of(context, emphasized: active)
                  .copyWith(
                    color: active ? scheme.primary : scheme.onSurfaceVariant,
                  ),
            ),
          ],
        ),
      ),
    );
  }
}
