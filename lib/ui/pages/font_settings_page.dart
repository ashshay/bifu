import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/font_scale.dart';
import '../../data/settings.dart';
import '../font_tuning.dart';
import '../widgets/common.dart';
import '../widgets/remote_image.dart';

/// 字体与字号：整体缩放 + 标题 / 答主名 / 正文 / 评论 / 楼中楼 分类微调，附实时预览。
///
/// 与 TiebaFrosted / Hobo 保持同一套调节方案：顶部示例知乎问答与评论对话实时反映五类文字变化，
/// 下方先调全局缩放，再按分类微调字号（85%–135%，5% 一档）与字重（默认/常规/中等/加粗/特粗）。
class FontSettingsPage extends StatelessWidget {
  const FontSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<BifuSettings>();
    final scheme = context.colorScheme;
    final scalePercent = (settings.fontScale * 100).round();
    final untouched =
        isDefaultFontTuning(settings.fontTuning) &&
        (settings.fontScale - 1.0).abs() < 0.001;

    return BifuPage(
      title: '字体与字号',
      actions: [
        if (!untouched)
          TextButton(
            onPressed: () {
              HapticFeedback.selectionClick();
              settings.resetTypography();
            },
            child: const Text('全部重置'),
          ),
      ],
      body: ListView(
        padding: EdgeInsets.only(
          top: pageTopInset(context) + 4,
          bottom: MediaQuery.paddingOf(context).bottom + 24,
        ),
        children: [
          const BifuSectionTitle('预览'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: _FontPreview(lineHeight: settings.lineHeight),
          ),
          const BifuSectionTitle('整体字号'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: BifuCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        '全局缩放',
                        style: AppTextStyle.subheadline.of(context).copyWith(
                          color: scheme.onSurface,
                        ),
                      ),
                      const Spacer(),
                      if (scalePercent != 100) ...[
                        BifuTapSurface(
                          onPressed: () {
                            HapticFeedback.selectionClick();
                            settings.applyFontScale(1.0);
                          },
                          pill: true,
                          fill: scheme.primary.withValues(alpha: 0.12),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            child: Text(
                              '重置 100%',
                              style: AppTextStyle.caption2.of(context).copyWith(
                                color: scheme.primary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                      Text(
                        '$scalePercent%',
                        style: AppTextStyle.footnote
                            .of(context, emphasized: true)
                            .toTabular
                            .copyWith(color: scheme.primary),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Slider(
                    key: const ValueKey('font-scale-slider'),
                    value: settings.fontScale.clamp(fontScaleMin, fontScaleMax),
                    min: fontScaleMin,
                    max: fontScaleMax,
                    divisions: fontScaleDivisions,
                    label: '$scalePercent%',
                    onChanged: (value) {
                      final next = normalizeFontScale(value);
                      if ((next - settings.fontScale).abs() >= 0.001) {
                        HapticFeedback.selectionClick();
                      }
                      settings.applyFontScale(next);
                    },
                  ),
                ],
              ),
            ),
          ),
          const BifuSectionTitle('分类微调'),
          for (final category in FontCategory.values)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
              child: _CategoryCard(category: category),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 2, 18, 0),
            child: Text(
              '分类字号与全局缩放相乘生效；字重选「默认」时沿用各处原有设计。',
              style: AppTextStyle.caption1.of(context).copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CategoryCard extends StatelessWidget {
  const _CategoryCard({required this.category});

  final FontCategory category;

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<BifuSettings>();
    final scheme = context.colorScheme;
    final tuning = settings.tuningOf(category);
    return BifuCard(
      child: SurfaceScope(
        level: SurfaceLevel.card,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        category.label,
                        style: AppTextStyle.body
                            .of(context, emphasized: true)
                            .copyWith(color: scheme.onSurface),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        category.hint,
                        style: AppTextStyle.caption1.of(context).copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                _ScaleStepper(
                  label: category.label,
                  value: tuning.scale,
                  onStep: (steps) => settings.adjustFontTuning(
                    category,
                    scaleSteps: steps,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            BifuSegmentedControl<FontWeightChoice>(
              value: tuning.weight,
              onChanged: (choice) =>
                  settings.adjustFontTuning(category, weight: choice),
              segments: const [
                (FontWeightChoice.inherit, '默认'),
                (FontWeightChoice.regular, '常规'),
                (FontWeightChoice.medium, '中等'),
                (FontWeightChoice.semibold, '加粗'),
                (FontWeightChoice.bold, '特粗'),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ScaleStepper extends StatelessWidget {
  const _ScaleStepper({
    required this.label,
    required this.value,
    required this.onStep,
  });

  final String label;
  final double value;
  final ValueChanged<int> onStep;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final isDefault = (value - 1.0).abs() < 0.001;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _StepButton(
          label: '−',
          semanticsLabel: '减小$label字号',
          onPressed: value > minFontTuning + 0.001 ? () => onStep(-1) : null,
        ),
        SizedBox(
          width: 52,
          child: Text(
            '${(value * 100).round()}%',
            textAlign: TextAlign.center,
            style: AppTextStyle.footnote
                .of(context, emphasized: true)
                .toTabular
                .copyWith(
                  color: isDefault ? scheme.onSurfaceVariant : scheme.primary,
                ),
          ),
        ),
        _StepButton(
          label: '+',
          semanticsLabel: '增大$label字号',
          onPressed: value < maxFontTuning - 0.001 ? () => onStep(1) : null,
        ),
      ],
    );
  }
}

class _StepButton extends StatelessWidget {
  const _StepButton({
    required this.label,
    required this.semanticsLabel,
    required this.onPressed,
  });

  final String label;
  final String semanticsLabel;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final enabled = onPressed != null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: semanticsLabel,
      child: BifuTapSurface(
        onPressed: onPressed == null
            ? null
            : () {
                HapticFeedback.selectionClick();
                onPressed!();
              },
        pill: true,
        fill: context.raisedSurfaceLevel.colorOf(scheme),
        child: SizedBox.square(
          dimension: 30,
          child: Center(
            child: Text(
              label,
              style: AppTextStyle.headline.of(context).copyWith(
                color: enabled ? scheme.onSurface : scheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 排版预览：用示例知乎问答与评论对话把五类文字同时摆出来，改哪一类立刻能看到。
class _FontPreview extends StatelessWidget {
  const _FontPreview({required this.lineHeight});

  final double lineHeight;

  static const _title = '生命、宇宙以及一切的终极答案到底是什么？';
  static const _author = 'Longquawl';
  static const _body = '深思，快告诉我们答案！快告诉我们，生命、宇宙以及一切的伟大问题答案！';
  static const _commentAuthor = '深思';
  static const _commentBody = '你们不会喜欢这个答案的。';

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final titleStyle = context.tuneText(
      AppTextStyle.headline,
      FontCategory.title,
      height: 1.35,
      color: scheme.onSurface,
    );
    final authorStyle = context.tuneText(
      AppTextStyle.subheadline,
      FontCategory.author,
      emphasized: true,
      color: scheme.onSurface,
    );
    final bodyStyle = context.tuneText(
      AppTextStyle.body,
      FontCategory.body,
      height: lineHeight,
      color: scheme.onSurface,
    );
    final commentStyle = context.tuneText(
      AppTextStyle.subheadline,
      FontCategory.comment,
      height: 1.48,
      color: scheme.onSurface,
    );
    final metaStyle = AppTextStyle.caption1.of(context).copyWith(
      color: scheme.onSurfaceVariant,
    );

    return BifuCard(
      child: SurfaceScope(
        level: SurfaceLevel.card,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_title, style: titleStyle),
            const SizedBox(height: 10),
            Row(
              children: [
                const Avatar(url: '', size: 26),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    _author,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: authorStyle,
                  ),
                ),
                const SizedBox(width: 6),
                Text('1.2万赞同', style: metaStyle),
              ],
            ),
            const SizedBox(height: 8),
            Text(_body, style: bodyStyle),
            const SizedBox(height: 12),
            Container(
              height: 0.5,
              color: scheme.outlineVariant.withValues(alpha: 0.5),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Text(_commentAuthor, style: authorStyle),
                const SizedBox(width: 6),
                const BifuTag(label: '作者'),
                const SizedBox(width: 6),
                Text('刚刚', style: metaStyle),
              ],
            ),
            const SizedBox(height: 6),
            Text(_commentBody, style: commentStyle),
            const SizedBox(height: 10),
            Builder(
              builder: (innerContext) {
                final blockLevel = innerContext.surfaceLevel.next;
                return SurfaceScope(
                  level: blockLevel,
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: ShapeDecoration(
                      color: blockLevel.colorOf(scheme),
                      shape: RoundedSuperellipseBorder(
                        borderRadius: BorderRadius.circular(AppCorner.md),
                      ),
                    ),
                    child: const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _PreviewSubLine(
                          name: 'Longquawl',
                          text: '我们必须知道！现在！',
                        ),
                        SizedBox(height: 6),
                        _PreviewSubLine(
                          name: '深思',
                          text: '好吧，那个伟大问题的答案...42。',
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _PreviewSubLine extends StatelessWidget {
  const _PreviewSubLine({required this.name, required this.text});

  final String name;
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final subStyle = context.tuneText(
      AppTextStyle.subheadline,
      FontCategory.subcomment,
      height: 1.42,
      color: scheme.onSurface,
    );
    final nameStyle = context.tuneText(
      AppTextStyle.subheadline,
      FontCategory.author,
      emphasized: true,
      height: 1.42,
      color: scheme.primary,
    );
    return Text.rich(
      TextSpan(
        style: subStyle,
        children: [
          TextSpan(text: name, style: nameStyle),
          const TextSpan(text: '：'),
          TextSpan(text: text),
        ],
      ),
    );
  }
}
