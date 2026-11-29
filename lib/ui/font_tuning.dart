import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../data/font_scale.dart';
import '../data/settings.dart';

/// 把分类排版设置接到文字上：字号按倍数缩放，行高比例不变；字重按档位覆盖。
extension BifuFontTuning on BuildContext {
  /// 只在该分类的配置变化时重建调用方，拖动别的分类不会牵动整页。
  /// 独立组件单测未注入 [BifuSettings] 时安全退回默认配置。
  FontTuning fontTuningOf(FontCategory category) {
    try {
      return select<BifuSettings, FontTuning>(
        (settings) => settings.tuningOf(category),
      );
    } on ProviderNotFoundException {
      return const FontTuning();
    }
  }

  /// 将分类字号倍数与字重应用到 [base] 上。
  ///
  /// [fontSize] 指定该处的基准字号（分类缩放会乘在它上面）；
  /// [emphasized] 仅在字重选「默认」时决定沿用常规还是强调字重。
  TextStyle tuneText(
    AppTextStyle base,
    FontCategory category, {
    bool emphasized = false,
    double? fontSize,
    double? height,
    Color? color,
  }) {
    final resolved = base.of(this, emphasized: emphasized);
    final baseSize = fontSize ?? resolved.fontSize;
    final tuning = fontTuningOf(category);
    return resolved.copyWith(
      fontSize: baseSize == null ? null : baseSize * tuning.scale,
      fontWeight: tuning.weight.weight ?? resolved.fontWeight,
      height: height ?? resolved.height,
      color: color ?? resolved.color,
    );
  }
}
