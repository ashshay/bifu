import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../data/font_scale.dart';
import '../font_tuning.dart';
import 'common.dart';
import 'glyphs.dart';

/// 测量结果：展开态完整标题高度、首行高度与是否多行。
@immutable
class AnswerTitleMetrics {
  const AnswerTitleMetrics({
    required this.expandedHeight,
    required this.singleLineHeight,
    required this.isMultiLine,
  });

  final double expandedHeight;
  final double singleLineHeight;
  final bool isMultiLine;

  @override
  bool operator ==(Object other) =>
      other is AnswerTitleMetrics &&
      other.expandedHeight == expandedHeight &&
      other.singleLineHeight == singleLineHeight &&
      other.isMultiLine == isMultiLine;

  @override
  int get hashCode =>
      Object.hash(expandedHeight, singleLineHeight, isMultiLine);
}

/// 回答页折叠头在任意滚动进度 `progress ∈ [0, 1]` 下的纯函数几何布局。
///
/// 参考 TiebaFrosted 贴吧主页 `ProfileHeaderLayout` 方案：
/// - 展开态（`progress = 0`）顶栏仅保留返回与更多按钮，问题完整展示在顶栏下方；
/// - 向上滑动阅读长回答（`progress: 0 → 1`）时，问题标题逐帧跟手缩放并平移至顶栏中央，
///   元信息行（查看全部回答 / 左滑下一篇）提前淡出，避免任何标题重复或遮挡。
@immutable
class AnswerHeaderLayout {
  const AnswerHeaderLayout({
    required this.extent,
    required this.titleTop,
    required this.titleLeft,
    required this.titleRight,
    required this.titleScale,
    required this.singleLineHeight,
    required this.expandedOpacity,
    required this.collapsedOpacity,
    required this.metaTop,
    required this.metaOpacity,
    required this.barFill,
  });

  final double extent;
  final double titleTop;
  final double titleLeft;
  final double titleRight;
  final double titleScale;
  final double singleLineHeight;
  final double expandedOpacity;
  final double collapsedOpacity;
  final double metaTop;
  final double metaOpacity;
  final double barFill;

  static AnswerHeaderLayout at({
    required double progress,
    required double topInset,
    required double expandedTitleHeight,
    required double singleLineHeight,
    required bool hasMetaRow,
    required double metaHeight,
    required bool isMultiLine,
    bool hasTitle = true,
  }) {
    final p = progress.clamp(0.0, 1.0);
    final maxExtent = AnswerHeaderDelegate.expandedExtent(
      topInset: topInset,
      expandedTitleHeight: expandedTitleHeight,
      hasMetaRow: hasMetaRow,
      metaHeight: metaHeight,
      hasTitle: hasTitle,
    );
    final minExtent = AnswerHeaderDelegate.collapsedExtent(topInset);
    final extent = maxExtent - (maxExtent - minExtent) * p;

    const bar = AnswerHeaderDelegate.barHeight;
    const titleTopGap = AnswerHeaderDelegate.titleTopGap;
    const metaGap = AnswerHeaderDelegate.metaGap;
    const expandedInset = AnswerHeaderDelegate.horizontalPadding;
    const collapsedLeft = AnswerHeaderDelegate.collapsedTitleLeft;
    const collapsedRight = AnswerHeaderDelegate.collapsedTitleRight;

    final ease = Curves.easeInOutCubic.transform(p);
    final barCenter = topInset + bar / 2;

    // 缩放与横向让位共享同一条提前完成的缓动曲线：
    // 1. 标题进入顶栏高度区间前已完成左右让位，永不与返回 / 更多图标重叠；
    // 2. availableWidth / titleScale 全程近似恒定，单行标题在过渡中段不会出现多余的临时省略号。
    final morphT = Curves.easeOutCubic.transform((p / 0.60).clamp(0.0, 1.0));
    final titleScale = lerpDouble(
      1.0,
      AnswerHeaderDelegate.titleCollapsedSize /
          AnswerHeaderDelegate.titleExpandedSize,
      morphT,
    )!;
    final titleLeft = lerpDouble(expandedInset, collapsedLeft, morphT)!;
    final titleRight = lerpDouble(expandedInset, collapsedRight, morphT)!;

    final expandedTitleTop = topInset + bar + titleTopGap;
    final collapsedTitleTop = barCenter - singleLineHeight / 2;
    final rawTitleTop = lerpDouble(expandedTitleTop, collapsedTitleTop, ease)!;
    final titleTop = math.min(rawTitleTop, extent - singleLineHeight - 4);

    // 单行标题全程由同一段文字平滑缩放位移动画完成，零切换闪烁；
    // 多行标题首行保持同像素轨迹，并在进入顶栏前收干净其余行，无残影过渡到单行省略形态。
    final double expandedOpacity;
    final double collapsedOpacity;
    if (!hasTitle) {
      expandedOpacity = 0.0;
      collapsedOpacity = 0.0;
    } else if (!isMultiLine) {
      expandedOpacity = 0.0;
      collapsedOpacity = 1.0;
    } else {
      expandedOpacity = (1.0 - (p - 0.06) / 0.26).clamp(0.0, 1.0);
      collapsedOpacity = ((p - 0.20) / 0.28).clamp(0.0, 1.0);
    }

    final metaOpacity = hasMetaRow
        ? (1.0 - p / 0.32).clamp(0.0, 1.0)
        : 0.0;
    final metaBaseTop = expandedTitleTop + expandedTitleHeight + metaGap;
    final metaTop = metaBaseTop - (maxExtent - extent) * 0.65;

    final barFill = ((p - 0.48) / 0.42).clamp(0.0, 1.0);

    return AnswerHeaderLayout(
      extent: extent,
      titleTop: titleTop,
      titleLeft: titleLeft,
      titleRight: titleRight,
      titleScale: titleScale,
      singleLineHeight: singleLineHeight,
      expandedOpacity: expandedOpacity,
      collapsedOpacity: collapsedOpacity,
      metaTop: metaTop,
      metaOpacity: metaOpacity,
      barFill: barFill,
    );
  }
}

/// 回答页 Sliver 折叠头（逐帧跟手计算，不挂 AnimationController）。
class AnswerHeaderDelegate extends SliverPersistentHeaderDelegate {
  AnswerHeaderDelegate({
    required this.topInset,
    required this.viewportWidth,
    required this.title,
    required this.titleMetrics,
    required this.metaHeight,
    required this.onBack,
    required this.onMore,
    this.onTitleTap,
    this.allAnswersLabel = '',
    this.onAllAnswersTap,
    this.showSwipeNextHint = false,
  });

  final double topInset;
  final double viewportWidth;
  final String title;
  final AnswerTitleMetrics titleMetrics;
  final double metaHeight;
  final VoidCallback onBack;
  final VoidCallback onMore;
  final VoidCallback? onTitleTap;
  final String allAnswersLabel;
  final VoidCallback? onAllAnswersTap;
  final bool showSwipeNextHint;

  static const barHeight = 56.0;
  static const actionWidth = 44.0;
  static const horizontalPadding = 16.0;
  static const collapsedTitleLeft = 52.0;
  static const collapsedTitleRight = 56.0;
  static const titleTopGap = 4.0;
  static const metaGap = 8.0;
  static const bottomGap = 12.0;
  static const titleExpandedSize = 22.0;
  static const titleCollapsedSize = 17.5;
  static const titleLineHeightFactor = 1.32;

  bool get _hasTitle => title.trim().isNotEmpty;
  bool get _hasMetaRow =>
      allAnswersLabel.isNotEmpty || showSwipeNextHint;

  static TextStyle titleTextStyleOf(BuildContext context) => context.tuneText(
    AppTextStyle.title2,
    FontCategory.title,
    emphasized: true,
    fontSize: titleExpandedSize,
    height: titleLineHeightFactor,
    color: context.colorScheme.onSurface,
  );

  static double metaHeightOf(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(20.0);

  static const _measureCacheLimit = 64;
  static final LinkedHashMap<String, AnswerTitleMetrics> _measureCache =
      LinkedHashMap<String, AnswerTitleMetrics>();

  /// 精确测量问题标题在当前视口宽度和字号缩放下的高度与行数（带记忆化缓存，避免重复排版）。
  static AnswerTitleMetrics measureTitle({
    required BuildContext context,
    required String title,
    required double viewportWidth,
  }) {
    final textScaler = MediaQuery.textScalerOf(context);
    final style = titleTextStyleOf(context);
    final fallbackLine = textScaler.scale(
      titleExpandedSize * titleLineHeightFactor,
    );
    final trimmed = title.trim();
    if (trimmed.isEmpty) {
      return AnswerTitleMetrics(
        expandedHeight: 0,
        singleLineHeight: fallbackLine,
        isMultiLine: false,
      );
    }
    final maxWidth = math.max(120.0, viewportWidth - horizontalPadding * 2);
    final direction = Directionality.of(context);
    final key =
        '$trimmed|${maxWidth.round()}|${style.fontSize?.toStringAsFixed(2)}|'
        '${style.fontWeight?.value}|${style.height?.toStringAsFixed(2)}|'
        '${textScaler.scale(1.0).toStringAsFixed(3)}|${direction.index}';
    final hit = _measureCache.remove(key);
    if (hit != null) {
      _measureCache[key] = hit;
      return hit;
    }
    final tp = TextPainter(
      text: TextSpan(text: trimmed, style: style),
      textDirection: direction,
      textScaler: textScaler,
    )..layout(maxWidth: maxWidth);
    final lines = tp.computeLineMetrics();
    final lineHeight = lines.isNotEmpty ? lines.first.height : fallbackLine;
    final metrics = AnswerTitleMetrics(
      expandedHeight: tp.height,
      singleLineHeight: lineHeight,
      isMultiLine: lines.length > 1,
    );
    tp.dispose();
    if (_measureCache.length >= _measureCacheLimit) {
      _measureCache.remove(_measureCache.keys.first);
    }
    _measureCache[key] = metrics;
    return metrics;
  }

  static double collapsedExtent(double topInset) => topInset + barHeight;

  static double expandedExtent({
    required double topInset,
    required double expandedTitleHeight,
    required bool hasMetaRow,
    required double metaHeight,
    bool hasTitle = true,
  }) {
    if (!hasTitle) return collapsedExtent(topInset);
    return topInset +
        barHeight +
        titleTopGap +
        expandedTitleHeight +
        (hasMetaRow ? metaGap + metaHeight : 0.0) +
        bottomGap;
  }

  @override
  double get minExtent => collapsedExtent(topInset);

  @override
  double get maxExtent => expandedExtent(
    topInset: topInset,
    expandedTitleHeight: titleMetrics.expandedHeight,
    hasMetaRow: _hasMetaRow,
    metaHeight: metaHeight,
    hasTitle: _hasTitle,
  );

  double get _range => maxExtent - minExtent;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final progress = _range <= 0
        ? 1.0
        : (shrinkOffset / _range).clamp(0.0, 1.0);
    return _AnswerHeaderView(
      progress: progress,
      overlapsContent: overlapsContent,
      topInset: topInset,
      viewportWidth: viewportWidth,
      title: title,
      titleMetrics: titleMetrics,
      metaHeight: metaHeight,
      hasMetaRow: _hasMetaRow,
      onBack: onBack,
      onMore: onMore,
      onTitleTap: onTitleTap,
      allAnswersLabel: allAnswersLabel,
      onAllAnswersTap: onAllAnswersTap,
      showSwipeNextHint: showSwipeNextHint,
    );
  }

  @override
  bool shouldRebuild(covariant AnswerHeaderDelegate old) =>
      old.topInset != topInset ||
      old.viewportWidth != viewportWidth ||
      old.title != title ||
      old.titleMetrics != titleMetrics ||
      old.metaHeight != metaHeight ||
      old.allAnswersLabel != allAnswersLabel ||
      old.showSwipeNextHint != showSwipeNextHint ||
      old.onTitleTap != onTitleTap ||
      old.onAllAnswersTap != onAllAnswersTap;
}

class _AnswerHeaderView extends StatelessWidget {
  const _AnswerHeaderView({
    required this.progress,
    required this.overlapsContent,
    required this.topInset,
    required this.viewportWidth,
    required this.title,
    required this.titleMetrics,
    required this.metaHeight,
    required this.hasMetaRow,
    required this.onBack,
    required this.onMore,
    required this.onTitleTap,
    required this.allAnswersLabel,
    required this.onAllAnswersTap,
    required this.showSwipeNextHint,
  });

  final double progress;
  final bool overlapsContent;
  final double topInset;
  final double viewportWidth;
  final String title;
  final AnswerTitleMetrics titleMetrics;
  final double metaHeight;
  final bool hasMetaRow;
  final VoidCallback onBack;
  final VoidCallback onMore;
  final VoidCallback? onTitleTap;
  final String allAnswersLabel;
  final VoidCallback? onAllAnswersTap;
  final bool showSwipeNextHint;

  static SystemUiOverlayStyle _overlayStyleFor(Color bg) {
    final lum = bg.computeLuminance();
    final darkIcons = (lum + 0.05) * (lum + 0.05) > 0.15;
    final base = darkIcons
        ? SystemUiOverlayStyle.dark
        : SystemUiOverlayStyle.light;
    return SystemUiOverlayStyle(
      statusBarColor: const Color(0x00000000),
      statusBarBrightness: base.statusBarBrightness,
      statusBarIconBrightness: base.statusBarIconBrightness,
      systemStatusBarContrastEnforced: base.systemStatusBarContrastEnforced,
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final isM3 = context.isM3;
    final pageBg = SurfaceLevel.page.colorOf(scheme, m3: isM3);
    const bar = AnswerHeaderDelegate.barHeight;
    const action = AnswerHeaderDelegate.actionWidth;
    final hasTitle = title.trim().isNotEmpty;

    final m = AnswerHeaderLayout.at(
      progress: progress,
      topInset: topInset,
      expandedTitleHeight: titleMetrics.expandedHeight,
      singleLineHeight: titleMetrics.singleLineHeight,
      hasMetaRow: hasMetaRow,
      metaHeight: metaHeight,
      isMultiLine: titleMetrics.isMultiLine,
      hasTitle: hasTitle,
    );

    final barBottom = topInset + bar;
    final buttonTop = topInset + (bar - action) / 2;
    final effectiveBarFill = overlapsContent ? 1.0 : m.barFill;
    // 折叠期间保持字重恒定，仅在 GPU 侧通过 Transform.scale 缩放，避免中段切档触发字形重光栅化。
    final titleStyle = AnswerHeaderDelegate.titleTextStyleOf(context);

    final availableCollapsedWidth = math.max(
      40.0,
      viewportWidth - m.titleLeft - m.titleRight,
    );
    // 补偿 Transform.scale 的视觉缩小，让单行省略一直铺满至右侧更多按钮边缘。
    final singleLineLayoutWidth = availableCollapsedWidth / m.titleScale;
    final expandedLayoutWidth = math.max(
      120.0,
      viewportWidth - AnswerHeaderDelegate.horizontalPadding * 2,
    );
    // 单行缩放以 centerLeft 为锚点，多行首行顶边与单行缩放后顶边精确对齐。
    final multiLineTop =
        m.titleTop + m.singleLineHeight * (1.0 - m.titleScale) / 2;

    final stack = Stack(
      children: [
        Positioned.fill(
          child: isM3
              ? BifuBlurBar(
                  scrolledUnder: overlapsContent || effectiveBarFill > 0.05,
                  child: const SizedBox.expand(),
                )
              : (overlapsContent || effectiveBarFill > 0.05)
              ? const BifuBlurBar(child: SizedBox.expand())
              : ColoredBox(color: pageBg),
        ),
        if (effectiveBarFill > 0)
          Positioned(
            left: 0,
            right: 0,
            top: barBottom - 0.5,
            height: 0.5,
            child: ColoredBox(
              color: scheme.outlineVariant.withValues(
                alpha: 0.45 * effectiveBarFill,
              ),
            ),
          ),
        // 多行问题展开态完整标题（折叠前半段平滑淡出，不发生中途重排断行）
        if (hasTitle && titleMetrics.isMultiLine && m.expandedOpacity > 0.005)
          Positioned(
            left: m.titleLeft,
            right: m.titleRight,
            top: multiLineTop,
            height: math.max(1.0, titleMetrics.expandedHeight * m.titleScale),
            child: IgnorePointer(
              ignoring: m.expandedOpacity < 0.25 || onTitleTap == null,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onTitleTap,
                child: Opacity(
                  opacity: m.expandedOpacity,
                  child: ClipRect(
                    child: OverflowBox(
                      alignment: Alignment.topLeft,
                      minWidth: expandedLayoutWidth,
                      maxWidth: expandedLayoutWidth,
                      minHeight: titleMetrics.expandedHeight,
                      maxHeight: titleMetrics.expandedHeight,
                      child: Transform.scale(
                        scale: m.titleScale,
                        alignment: Alignment.topLeft,
                        child: Text(
                          title,
                          style: titleStyle,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        // 单行标题（单行问题全程复用；多行问题在折叠时平滑承接并居中停靠顶栏）
        if (hasTitle && m.collapsedOpacity > 0.005)
          Positioned(
            left: m.titleLeft,
            right: m.titleRight,
            top: m.titleTop,
            height: m.singleLineHeight,
            child: IgnorePointer(
              ignoring: m.collapsedOpacity < 0.25 || onTitleTap == null,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onTitleTap,
                child: Opacity(
                  opacity: m.collapsedOpacity,
                  child: ClipRect(
                    child: OverflowBox(
                      alignment: Alignment.centerLeft,
                      minWidth: singleLineLayoutWidth,
                      maxWidth: singleLineLayoutWidth,
                      minHeight: m.singleLineHeight,
                      maxHeight: m.singleLineHeight,
                      child: Transform.scale(
                        scale: m.titleScale,
                        alignment: Alignment.centerLeft,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: titleStyle,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        // 副信息行：查看全部回答 ›  /  左滑下一篇
        if (hasMetaRow && m.metaOpacity > 0.005)
          Positioned(
            left: AnswerHeaderDelegate.horizontalPadding,
            right: AnswerHeaderDelegate.horizontalPadding,
            top: m.metaTop,
            child: IgnorePointer(
              ignoring: m.metaOpacity < 0.25,
              child: Opacity(
                opacity: m.metaOpacity,
                child: Row(
                  children: [
                    if (allAnswersLabel.isNotEmpty)
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: onAllAnswersTap,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(
                                  text: allAnswersLabel,
                                  style: AppTextStyle.footnote
                                      .of(context, emphasized: true)
                                      .copyWith(
                                        color: scheme.primary,
                                        decoration: TextDecoration.underline,
                                        decorationColor: scheme.primary
                                            .withValues(alpha: 0.45),
                                      ),
                                ),
                                TextSpan(
                                  text: ' ›',
                                  style: AppTextStyle.footnote
                                      .of(context, emphasized: true)
                                      .copyWith(color: scheme.primary),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    if (showSwipeNextHint) ...[
                      const Spacer(),
                      Text(
                        '左滑下一篇',
                        style: AppTextStyle.caption1
                            .of(context)
                            .copyWith(
                              color: scheme.onSurfaceVariant.withValues(
                                alpha: 0.85,
                              ),
                            ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        // 顶部返回按钮
        Positioned(
          left: 4,
          top: buttonTop,
          width: action,
          height: action,
          child: IconButton(
            onPressed: onBack,
            tooltip: '返回',
            icon: GlyphIcon(
              Glyphs.chevronBack,
              size: 24,
              color: scheme.onSurface,
            ),
          ),
        ),
        // 顶部更多按钮
        Positioned(
          right: 8,
          top: buttonTop,
          width: action,
          height: action,
          child: IconButton(
            onPressed: onMore,
            tooltip: '更多',
            icon: GlyphIcon(
              BifuGlyphs.more,
              size: 20,
              color: scheme.onSurface,
            ),
          ),
        ),
      ],
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: _overlayStyleFor(pageBg),
      child: ClipRect(child: stack),
    );
  }
}

/// 零高度顶栏占位（供折叠头页面挂给 PrismScaffold）。
class ZeroAppBar extends StatelessWidget implements PreferredSizeWidget {
  const ZeroAppBar({super.key});

  @override
  Size get preferredSize => Size.zero;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
