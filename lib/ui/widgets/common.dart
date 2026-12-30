import 'dart:ui' show ImageFilter;

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/settings.dart';
import '../chrome.dart';
import 'glyphs.dart';
import 'press_scale.dart';

export 'segmented_capsule.dart';

/// 去掉 Dart 异常的 `Bad state:` / `Exception:` 等英文前缀，给用户展示干净中文。
String cleanError(Object error) {
  var s = error.toString().trim();
  for (final prefix in const [
    'Bad state: ',
    'Invalid argument(s): ',
    'FormatException: ',
    'Exception: ',
  ]) {
    if (s.startsWith(prefix)) {
      s = s.substring(prefix.length).trim();
    }
  }
  return s;
}

/// 液态玻璃主题下的悬浮操作按钮。
///
/// Prism 开启液态玻璃时以主色半透明 [LiquidGlass] 为底，按下由玻璃自身
/// 发光高亮；关闭液态玻璃或切到 M3 / MD Glass 时原样退回
/// [FloatingActionButton]，保留长按、随滚动收起等既有交互。
class BifuGlassFab extends StatelessWidget {
  const BifuGlassFab({
    super.key,
    required this.onPressed,
    required this.icon,
    this.label,
    this.extended = true,
    this.onLongPress,
    this.tooltip,
  });

  static const double height = 56;
  static const double radius = 28;

  final VoidCallback? onPressed;
  final Widget icon;

  /// 有文案时是 extended FAB；滚动时可借 [extended] 收起成圆钮。
  final Widget? label;
  final bool extended;
  final VoidCallback? onLongPress;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final glassOn = !context.isM3 &&
        LiquidGlassScope.of(context) &&
        context.select<BifuSettings, bool>((s) => s.glassEnabled);
    if (!glassOn) {
      final label = this.label;
      if (label != null) {
        return FloatingActionButton.extended(
          onPressed: onPressed,
          onLongPress: onLongPress,
          tooltip: tooltip,
          extended: extended,
          icon: icon,
          label: label,
        );
      }
      return FloatingActionButton(
        onPressed: onPressed,
        onLongPress: onLongPress,
        tooltip: tooltip,
        icon: icon,
      );
    }
    return _BifuGlassFabSurface(
      onPressed: onPressed,
      icon: icon,
      label: label,
      extended: extended,
      onLongPress: onLongPress,
      tooltip: tooltip,
    );
  }
}

class _BifuGlassFabSurface extends StatefulWidget {
  const _BifuGlassFabSurface({
    required this.onPressed,
    required this.icon,
    this.label,
    this.extended = true,
    this.onLongPress,
    this.tooltip,
  });

  final VoidCallback? onPressed;
  final Widget icon;
  final Widget? label;
  final bool extended;
  final VoidCallback? onLongPress;
  final String? tooltip;

  @override
  State<_BifuGlassFabSurface> createState() => _BifuGlassFabSurfaceState();
}

class _BifuGlassFabSurfaceState extends State<_BifuGlassFabSurface> {
  final WidgetStatesController _states = WidgetStatesController();

  @override
  void dispose() {
    _states.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final radius = BorderRadius.circular(BifuGlassFab.radius);
    final hasLabel = widget.label != null;
    final isExtended = hasLabel && widget.extended;
    final style = LiquidGlassStyle(
      // 主色半透明玻璃底，内容用 onPrimary 保持与实体 FAB 相同的对比关系。
      tint: scheme.primary.withValues(alpha: 0.46),
      saturation: 1.2,
      rim: dark ? 0.14 : 0.2,
      rimWidth: 1.2,
      rimTail: 0.17,
      rimFocus: 1,
      rimAdded: 0.38,
      hairline: dark ? 0 : 0.34,
      hairlineSide: dark ? 0.73 : 0.5,
    );
    final duration = context.motionDuration(M3Motion.defaultSpatialDuration);
    final curve = M3Motion.springCurve(
      M3Motion.defaultSpatial,
      M3Motion.defaultSpatialDuration,
    );
    final Widget content = hasLabel
        ? AnimatedSize(
            duration: duration,
            curve: curve,
            alignment: AlignmentDirectional.centerStart,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconTheme.merge(
                    data: IconThemeData(size: 24, color: scheme.onPrimary),
                    child: widget.icon,
                  ),
                  if (isExtended) ...[
                    const SizedBox(width: 8),
                    DefaultTextStyle(
                      style: AppTextStyle.footnote
                          .of(context, emphasized: true)
                          .copyWith(color: scheme.onPrimary),
                      child: widget.label!,
                    ),
                  ],
                ],
              ),
            ),
          )
        : Center(
            child: IconTheme.merge(
              data: IconThemeData(size: 24, color: scheme.onPrimary),
              child: widget.icon,
            ),
          );
    Widget button = ValueListenableBuilder<Set<WidgetState>>(
      valueListenable: _states,
      builder: (context, states, child) => LiquidGlass(
        style: style,
        borderRadius: radius,
        pressed: states.contains(WidgetState.pressed),
        shadows: [
          BoxShadow(
            color: scheme.shadow.withValues(alpha: dark ? 0.35 : 0.2),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
        child: child,
      ),
      child: PressSurface(
        fill: const Color(0x00000000),
        shape: RoundedRectangleBorder(borderRadius: radius),
        look: PressLook.none,
        foreground: scheme.onPrimary,
        minimum: hasLabel
            ? const BoxConstraints(
                minWidth: BifuGlassFab.height,
                minHeight: BifuGlassFab.height,
              )
            : const BoxConstraints.tightFor(
                width: BifuGlassFab.height,
                height: BifuGlassFab.height,
              ),
        onPressed: widget.onPressed,
        statesController: _states,
        clipsChild: true,
        child: SizedBox(
          height: BifuGlassFab.height,
          width: hasLabel ? null : BifuGlassFab.height,
          child: content,
        ),
      ),
    );
    if (widget.onLongPress != null) {
      button = GestureDetector(
        onLongPress: widget.onLongPress,
        child: button,
      );
    }
    final tooltip = widget.tooltip;
    if (tooltip != null && tooltip.isNotEmpty) {
      button = Semantics(
        container: true,
        button: true,
        excludeSemantics: true,
        label: tooltip,
        onTap: widget.onPressed,
        child: button,
      );
    }
    return button;
  }
}

void showBifuToast(
  BuildContext context,
  String message, {
  BannerLevel level = BannerLevel.info,
}) {
  if (message.trim().isEmpty) return;
  BannerHost.maybeOf(context)?.show(message, level: level);
}

Future<bool?> showBifuConfirm(
  BuildContext context, {
  required String title,
  String? message,
  String confirmText = '确定',
  String cancelText = '取消',
  bool destructive = false,
}) {
  return showFloatingDialog<bool>(
    context: context,
    child: AlertDialog(
      title: title,
      destructive: destructive,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(cancelText),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(confirmText),
        ),
      ],
      child: message == null
          ? null
          : Text(
              message,
              style: AppTextStyle.subheadline
                  .of(context)
                  .copyWith(color: context.colorScheme.onSurfaceVariant),
            ),
    ),
  );
}

Future<String?> showBifuInputDialog(
  BuildContext context, {
  required String title,
  String initial = '',
  String hint = '',
  bool multiline = false,
  String confirmText = '确定',
}) {
  return showFloatingDialog<String>(
    context: context,
    child: _BifuInputDialog(
      title: title,
      initial: initial,
      hint: hint,
      multiline: multiline,
      confirmText: confirmText,
    ),
  );
}

class _BifuInputDialog extends StatefulWidget {
  const _BifuInputDialog({
    required this.title,
    required this.initial,
    required this.hint,
    required this.multiline,
    required this.confirmText,
  });

  final String title;
  final String initial;
  final String hint;
  final bool multiline;
  final String confirmText;

  @override
  State<_BifuInputDialog> createState() => _BifuInputDialogState();
}

class _BifuInputDialogState extends State<_BifuInputDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() => Navigator.of(context).pop(_controller.text.trim());

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: widget.title,
      hasFields: true,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        TextButton(onPressed: _submit, child: Text(widget.confirmText)),
      ],
      child: TextField(
        controller: _controller,
        autofocus: true,
        minLines: widget.multiline ? 3 : 1,
        maxLines: widget.multiline ? 6 : 1,
        decoration: InputDecoration(hintText: widget.hint),
        onSubmitted: (_) => _submit(),
      ),
    );
  }
}

class BifuChoice<T> {
  const BifuChoice({
    required this.value,
    required this.label,
    this.subtitle,
    this.leading,
    this.selected = false,
    this.destructive = false,
  });

  final T value;
  final String label;
  final String? subtitle;
  final Widget? leading;
  final bool selected;
  final bool destructive;
}

/// 动作菜单图标：每个动作左侧统一带单线图标，文案语义由 [actionGlyphForLabel]
/// 决定。具体规则（复制链接 / 私信 / 转发链 / 归档）必须排在
/// 「复制 / 发送 / 分享」这类通用词之前，避免被抢走。
Glyph actionGlyphForLabel(String label) {
  final text = label.trim().toLowerCase();
  bool has(String word) => text.contains(word);

  // 归档要排在复制 / 导出之前；复制链接要排在复制之前。
  if (has('归档') || has('archive')) return BifuGlyphs.archive;
  if (has('复制链接') || has('copy link')) return BifuGlyphs.copyLink;
  if (has('私信') ||
      has('发给') ||
      has('send dm') ||
      has('send message')) {
    return BifuGlyphs.sendDm;
  }
  if (has('转发链') || has('repost chain')) return BifuGlyphs.repostChain;
  if (has('图片分享') || has('分享图片')) return BifuGlyphs.image;
  if (has('长图') || has('long image')) return ActionGlyphs.longImage;
  if (has('取消收藏')) return ActionGlyphs.bookmarkOutline;
  if (has('收藏') || has('favorite') || has('bookmark')) {
    return BifuGlyphs.bookmark;
  }
  if (has('复制') || has('copy')) return Glyphs.copy;
  if (has('分享') || has('share')) return BifuGlyphs.share;
  // 「删除评论」要先于「评论」命中，否则会被当成评论动作。
  if (has('删除') || has('delete') || has('remove')) return BifuGlyphs.delete;
  if (has('回复') || has('评论') || has('reply') || has('comment')) {
    return BifuGlyphs.comment;
  }
  if (has('屏蔽') || has('拉黑') || has('block')) return ActionGlyphs.block;
  if (has('举报') || has('report')) return BifuGlyphs.shield;
  if (has('翻译') || has('translate')) return ActionGlyphs.info;
  if (has('下载') ||
      has('保存') ||
      has('download') ||
      has('save')) {
    return BifuGlyphs.download;
  }
  if (has('编辑') || has('修改') || has('edit')) return BifuGlyphs.edit;
  if (has('链接') || has('link')) return BifuGlyphs.link;
  if (has('浏览器') ||
      has('外部打开') ||
      has('open in browser') ||
      has('open external')) {
    return BifuGlyphs.openExternal;
  }
  if (has('刷新') || has('重试') || has('refresh') || has('retry')) {
    return BifuGlyphs.refresh;
  }
  if (has('图片') || has('image') || has('photo')) return BifuGlyphs.image;
  if (has('视频') || has('video')) return BifuGlyphs.play;
  if (has('关注') || has('follow')) return BifuGlyphs.person;
  return ActionGlyphs.moreHorizontal;
}

/// 统一圆角按压面：封装 prism_ui 的 PressSurface（支持长按与默认透明底）。
class BifuTapSurface extends StatelessWidget {
  const BifuTapSurface({
    super.key,
    required this.child,
    this.onPressed,
    this.onLongPress,
    this.radius = AppCorner.md,
    this.fill = const Color(0x00000000),
    this.pill = false,
  });

  final Widget child;
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final double radius;
  final Color fill;
  final bool pill;

  @override
  Widget build(BuildContext context) {
    final shape = styleShape(context, radius, isFull: pill);
    Widget inner = PressSurface(
      fill: fill,
      shape: shape,
      onPressed: onPressed,
      child: child,
    );
    if (onLongPress != null) {
      inner = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPress: onLongPress,
        child: inner,
      );
    }
    return inner;
  }
}

/// 可点击的列表行：在 prism_ui 的 ListRow 外套 PressSurface。
class BifuListRow extends StatelessWidget {
  const BifuListRow({
    super.key,
    this.leading,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onPressed,
  });

  final Widget? leading;
  final Widget title;
  final Widget? subtitle;
  final Widget? trailing;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final row = ListRow(
      leading: leading,
      title: title,
      subtitle: subtitle,
      trailing: trailing,
    );
    if (onPressed == null) return row;
    return PressSurface(
      fill: const Color(0x00000000),
      shape: const RoundedRectangleBorder(),
      onPressed: onPressed,
      child: row,
    );
  }
}

/// 选项列表弹窗（绕过 prism_ui showSheet 高内容 hold 缺陷，与 Hobo 一致走 showFloatingDialog）。
Future<T?> showBifuChoices<T>(
  BuildContext context, {
  required String title,
  required List<BifuChoice<T>> choices,
  bool actionIcons = false,
}) {
  return showFloatingDialog<T>(
    context: context,
    child: AlertDialog(
      title: title,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
      ],
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 380),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final c in choices)
                if (context.isM3 && c.selected)
                  BifuTapSurface(
                    onPressed: () => Navigator.of(context).pop(c.value),
                    radius: M3Corner.md,
                    fill: context.colorScheme.secondaryContainer,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 11,
                      ),
                      child: Row(
                        children: [
                          if (c.leading != null || actionIcons) ...[
                            c.leading ??
                                GlyphIcon(
                                  actionGlyphForLabel(c.label),
                                  size: 18,
                                  color: context.colorScheme.onSecondaryContainer,
                                ),
                            const SizedBox(width: 10),
                          ],
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  c.label,
                                  style: AppTextStyle.body
                                      .of(context, emphasized: true)
                                      .copyWith(
                                        color: c.destructive
                                            ? context.colorScheme.error
                                            : context
                                                  .colorScheme
                                                  .onSecondaryContainer,
                                      ),
                                ),
                                if (c.subtitle != null &&
                                    c.subtitle!.isNotEmpty) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    c.subtitle!,
                                    style: AppTextStyle.caption1
                                        .of(context)
                                        .copyWith(
                                          color: context
                                              .colorScheme
                                              .onSecondaryContainer
                                              .withValues(alpha: 0.8),
                                        ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          GlyphIcon(
                            Glyphs.check,
                            size: 18,
                            color: context.colorScheme.onSecondaryContainer,
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  BifuTapSurface(
                    onPressed: () => Navigator.of(context).pop(c.value),
                    radius: context.isM3 ? M3Corner.md : AppCorner.md,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 11,
                      ),
                      child: Row(
                        children: [
                          if (c.leading != null || actionIcons) ...[
                            c.leading ??
                                GlyphIcon(
                                  actionGlyphForLabel(c.label),
                                  size: 18,
                                  color: context.colorScheme.onSurfaceVariant,
                                ),
                            const SizedBox(width: 10),
                          ],
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  c.label,
                                  style: AppTextStyle.body
                                      .of(context, emphasized: c.selected)
                                      .copyWith(
                                        color: c.destructive
                                            ? context.colorScheme.error
                                            : context.colorScheme.onSurface,
                                      ),
                                ),
                                if (c.subtitle != null &&
                                    c.subtitle!.isNotEmpty) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    c.subtitle!,
                                    style: AppTextStyle.caption1
                                        .of(context)
                                        .copyWith(
                                          color: context
                                              .colorScheme
                                              .onSurfaceVariant,
                                        ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          if (c.selected)
                            GlyphIcon(
                              Glyphs.check,
                              size: 18,
                              color: context.colorScheme.primary,
                            ),
                        ],
                      ),
                    ),
                  ),
            ],
          ),
        ),
      ),
    ),
  );
}

class BifuBlurBar extends StatelessWidget {
  const BifuBlurBar({
    super.key,
    required this.child,
    this.scrolledUnder,
    this.isBottomBar = false,
  });

  final Widget child;

  /// 为空时自动读取 [ScrolledUnderScope.of]；自定义折叠头页面可显式传入。
  final bool? scrolledUnder;

  /// 底部栏（输入栏 / 工具栏）走顶边描边与更高不透明度，不随 scrolledUnder 退化为全透明。
  final bool isBottomBar;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    if (context.isM3) {
      final hasBackdrop = context.hasBackdrop;
      final under =
          isBottomBar || (scrolledUnder ?? ScrolledUnderScope.of(context));
      if (context.isM3GlassOn) {
        return M3GlassSurface(
          tier: M3GlassTier.chrome,
          baseColor: under ? scheme.surfaceContainer : scheme.surface,
          baseAlpha: isBottomBar
              ? 0.76
              : (under ? 0.74 : (hasBackdrop ? 0.60 : null)),
          baseSigma: isBottomBar
              ? 18.0
              : (under ? 16.0 : (hasBackdrop ? 10.0 : 0.0)),
          active: isBottomBar || under || hasBackdrop,
          borderEdges: isBottomBar
              ? M3GlassBorderEdges.top
              : M3GlassBorderEdges.bottom,
          enableSheen: false,
          child: child,
        );
      }
      final target = under ? scheme.surfaceContainer : scheme.surface;
      final side = under && target.a < 0.999
          ? Border(
              top: isBottomBar
                  ? BorderSide(
                      color: scheme.outlineVariant.withValues(alpha: 0.25),
                    )
                  : BorderSide.none,
              bottom: !isBottomBar
                  ? BorderSide(
                      color: scheme.outlineVariant.withValues(alpha: 0.25),
                    )
                  : BorderSide.none,
            )
          : null;
      return AnimatedContainer(
        duration: context.motionDuration(M3Motion.scrolledUnderDuration),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(color: target, border: side),
        child: child,
      );
    }
    final (
      :liquidGlass,
      :blurEffects,
      :dockGlassStyle,
      :dockFrostAmount,
      :dockRefractionAmount,
      :topBarGlassEdge,
    ) = context
        .select<
          BifuSettings,
          ({
            LiquidGlassLevel liquidGlass,
            bool blurEffects,
            DockGlassPreset dockGlassStyle,
            double dockFrostAmount,
            double dockRefractionAmount,
            bool topBarGlassEdge,
          })
        >(
          (s) => (
            liquidGlass: s.liquidGlass,
            blurEffects: s.blurEffects,
            dockGlassStyle: s.dockGlassStyle,
            dockFrostAmount: s.dockFrostAmount,
            dockRefractionAmount: s.dockRefractionAmount,
            topBarGlassEdge: s.topBarGlassEdge,
          ),
        );
    final glassHost = LiquidGlassScope.of(context);
    if (!glassHost || !blurEffects || liquidGlass == LiquidGlassLevel.off) {
      return _BifuFrostedFallbackBar(child: child);
    }
    final base = dockGlassStyle == DockGlassPreset.crystal
        ? LiquidGlassStyle.crystalBar(
            scheme,
            frost: dockFrostAmount,
            refraction: dockRefractionAmount,
            haze: 0.45,
            hazeBlur: 12,
          )
        : LiquidGlassStyle.pill(scheme);
    final style = topBarGlassEdge ? base : base.withoutEdge();
    return RepaintBoundary(
      child: LiquidGlass(
        style: style,
        borderRadius: BorderRadius.zero,
        shadows: [
          BoxShadow(
            color: scheme.shadow.withValues(
              alpha: scheme.brightness == Brightness.dark ? 0.22 : 0.08,
            ),
            blurRadius: 18,
            offset: const Offset(0, 4),
          ),
        ],
        child: child,
      ),
    );
  }
}

/// 没有液态玻璃时的顶栏底：毛玻璃模糊（或实色）。
class _BifuFrostedFallbackBar extends StatelessWidget {
  const _BifuFrostedFallbackBar({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final tint = SurfaceLevel.page.colorOf(scheme);
    if (!context.select<BifuSettings, bool>((s) => s.blurEffects)) {
      return ColoredBox(color: tint, child: child);
    }
    // sigma 12 在高刷高分屏上保持柔和毛玻璃感并显著压低回读开销；
    // 外层隔离 RepaintBoundary，避免顶栏与滚动列表之间互相触发重绘扩散。
    return RepaintBoundary(
      child: ClipRect(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
          child: ColoredBox(
            color: tint.withValues(
              alpha: scheme.brightness == Brightness.dark ? 0.72 : 0.76,
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// 可滑出隐藏的顶栏/悬浮栏壳：完全移出视口后自动切换为 [Offstage]，
/// 彻底把内部 [BackdropFilter] 从合成树撤除，避免隐藏阅读期仍占用 GPU 合成。
class BifuSlideHidden extends StatefulWidget {
  const BifuSlideHidden({
    super.key,
    required this.hidden,
    required this.child,
    this.offset = const Offset(0, -1),
    this.duration = const Duration(milliseconds: 220),
    this.curve = Curves.easeOutCubic,
  });

  final bool hidden;
  final Widget child;
  final Offset offset;
  final Duration duration;
  final Curve curve;

  @override
  State<BifuSlideHidden> createState() => _BifuSlideHiddenState();
}

class _BifuSlideHiddenState extends State<BifuSlideHidden> {
  late bool _offstage = widget.hidden;

  @override
  void didUpdateWidget(covariant BifuSlideHidden oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.hidden && _offstage) {
      _offstage = false;
    } else if (widget.hidden &&
        widget.duration == Duration.zero &&
        !_offstage) {
      _offstage = true;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Offstage(
      offstage: _offstage,
      child: IgnorePointer(
        ignoring: widget.hidden,
        child: AnimatedSlide(
          offset: widget.hidden ? widget.offset : Offset.zero,
          duration: widget.duration,
          curve: widget.curve,
          onEnd: () {
            if (widget.hidden && !_offstage && mounted) {
              setState(() => _offstage = true);
            }
          },
          child: widget.child,
        ),
      ),
    );
  }
}

class BifuAppBar extends StatelessWidget implements PreferredSizeWidget {
  const BifuAppBar({
    super.key,
    required this.title,
    this.leading,
    this.actions = const [],
    this.centerTitle = false,
    this.titleTextStyle,
    this.titleSpacing,
    this.toolbarHeight,
    this.hidden = false,
  });

  final Widget? title;
  final Widget? leading;
  final List<Widget> actions;
  final bool centerTitle;
  final TextStyle? titleTextStyle;
  /// 标题与 leading 之间的间距：放搜索框时用它把输入框贴到返回键边上。
  final double? titleSpacing;
  final double? toolbarHeight;
  final bool hidden;

  @override
  Size get preferredSize => Size.fromHeight(toolbarHeight ?? pageToolbarHeight);

  double _resolvedHeight(BuildContext context) =>
      toolbarHeight ?? (context.isM3 ? m3ToolbarHeight : pageToolbarHeight);

  @override
  Widget build(BuildContext context) {
    final disabled = context.disableAnimations;
    final hiddenByScroll =
        hidden &&
        context.select<BifuSettings, bool>((s) => s.topBarHidesOnScroll);
    return BifuSlideHidden(
      hidden: hiddenByScroll,
      duration: disabled ? Duration.zero : const Duration(milliseconds: 220),
      child: BifuBlurBar(
        child: AppBar(
          leading: leading,
          // 有返回键时，44dp 的 leading 槽位紧挨标题；默认 76dp 槽位会把
          // 返回按钮和标题/搜索框拉开一大截。
          leadingWidth: leading == null ? null : 44,
          title: title,
          actions: actions,
          centerTitle: centerTitle,
          titleTextStyle: titleTextStyle,
          toolbarHeight: _resolvedHeight(context),
          titleSpacing: titleSpacing ?? (leading == null ? null : 4),
          clipBehavior: Clip.none,
        ),
      ),
    );
  }
}

/// 仅订阅 [ChromeController.hidden] 的顶栏包装器，避免隐藏/露出顶栏时重建整页列表。
class BifuChromeAppBar extends StatelessWidget implements PreferredSizeWidget {
  const BifuChromeAppBar({
    super.key,
    required this.title,
    this.leading,
    this.actions = const [],
    this.centerTitle = false,
    this.titleTextStyle,
    this.titleSpacing,
    this.toolbarHeight,
    this.hiddenOverride,
  });

  final Widget? title;
  final Widget? leading;
  final List<Widget> actions;
  final bool centerTitle;
  final TextStyle? titleTextStyle;
  final double? titleSpacing;
  final double? toolbarHeight;

  /// 非空时直接使用外部传入的隐藏态（例如独立推入页），不再订阅全局 [ChromeController]。
  final bool? hiddenOverride;

  @override
  Size get preferredSize => Size.fromHeight(toolbarHeight ?? pageToolbarHeight);

  double _resolvedHeight(BuildContext context) =>
      toolbarHeight ?? (context.isM3 ? m3ToolbarHeight : pageToolbarHeight);

  @override
  Widget build(BuildContext context) {
    final disabled = context.disableAnimations;
    final slideDuration = disabled
        ? Duration.zero
        : const Duration(milliseconds: 220);
    final topHides = context.select<BifuSettings, bool>(
      (s) => s.topBarHidesOnScroll,
    );
    final barContent = BifuBlurBar(
      child: AppBar(
        leading: leading,
        leadingWidth: leading == null ? null : 44,
        title: title,
        actions: actions,
        centerTitle: centerTitle,
        titleTextStyle: titleTextStyle,
        toolbarHeight: _resolvedHeight(context),
        titleSpacing: titleSpacing ?? (leading == null ? null : 4),
        clipBehavior: Clip.none,
      ),
    );
    final override = hiddenOverride;
    if (override != null) {
      return BifuSlideHidden(
        hidden: override && topHides,
        duration: slideDuration,
        child: barContent,
      );
    }
    return Selector<ChromeController, bool>(
      selector: (_, chrome) => chrome.hidden,
      child: barContent,
      builder: (_, hidden, child) => BifuSlideHidden(
        hidden: hidden && topHides,
        duration: slideDuration,
        child: child!,
      ),
    );
  }
}

/// 上下栏滑动隐藏监听器（带方向累积迟滞防抖，复用 Hobo 调优阈值）：
/// - 距顶部 `<= 8dp` 立刻恢复；
/// - 滚动超过 [hideAfterPixels] 后连续向下累计 `> 24dp` 隐藏；
/// - 向上累计 `< -16dp` 立刻恢复；反向滚动清零累计值，杜绝手指微抖抽搐。
class ChromeScrollListener extends StatefulWidget {
  const ChromeScrollListener({
    super.key,
    required this.onHiddenChanged,
    required this.child,
    this.hideAfterPixels = 240.0,
  });

  final ValueChanged<bool> onHiddenChanged;
  final Widget child;
  final double hideAfterPixels;

  @override
  State<ChromeScrollListener> createState() => _ChromeScrollListenerState();
}

class _ChromeScrollListenerState extends State<ChromeScrollListener> {
  static const _hideAccumThreshold = 24.0;
  static const _showAccumThreshold = 16.0;

  double? _lastPixels;
  double _scrollAccum = 0;

  bool _onNotification(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    if (notification is ScrollUpdateNotification) {
      final pixels = notification.metrics.pixels;
      final prev = _lastPixels;
      _lastPixels = pixels;
      if (pixels <= 8) {
        _scrollAccum = 0;
        widget.onHiddenChanged(false);
        return false;
      }
      final delta =
          notification.scrollDelta ?? (prev == null ? 0.0 : pixels - prev);
      if (delta == 0) return false;
      if ((delta > 0 && _scrollAccum < 0) || (delta < 0 && _scrollAccum > 0)) {
        _scrollAccum = 0;
      }
      _scrollAccum += delta;
      if (_scrollAccum > _hideAccumThreshold &&
          pixels > widget.hideAfterPixels) {
        _scrollAccum = 0;
        widget.onHiddenChanged(true);
      } else if (_scrollAccum < -_showAccumThreshold) {
        _scrollAccum = 0;
        widget.onHiddenChanged(false);
      }
    } else if (notification is ScrollEndNotification) {
      _scrollAccum = 0;
      if (notification.metrics.pixels <= 8) {
        widget.onHiddenChanged(false);
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollNotification>(
      onNotification: _onNotification,
      child: widget.child,
    );
  }
}

class BifuPage extends StatelessWidget {
  const BifuPage({
    super.key,
    required this.title,
    required this.body,
    this.actions = const [],
    this.leading,
    this.foot,
    this.footActions,
    this.floatingActionButton,
    this.backgroundColor,
    this.hidden = false,
    this.resizeToAvoidBottomInset,
  });

  final String title;
  final Widget body;
  final List<Widget> actions;
  final Widget? leading;
  final Widget? foot;
  final Widget? footActions;
  final Widget? floatingActionButton;
  final Color? backgroundColor;
  final bool hidden;
  final bool? resizeToAvoidBottomInset;

  @override
  Widget build(BuildContext context) {
    return PrismScaffold(
      backgroundColor: backgroundColor,
      resizeToAvoidBottomInset: resizeToAvoidBottomInset,
      bar: BifuAppBar(
        leading: leading ?? const BifuBackButton(),
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        titleTextStyle: AppTextStyle.title3
            .of(context, emphasized: true)
            .copyWith(color: context.colorScheme.onSurface),
        actions: actions,
        hidden: hidden,
      ),
      body: body,
      foot: foot,
      footActions: footActions,
      floatingActionButton: floatingActionButton,
    );
  }
}

class BifuBackButton extends StatelessWidget {
  const BifuBackButton({super.key, this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onPressed ?? () => Navigator.of(context).maybePop(),
      tooltip: '返回',
      icon: const GlyphIcon(Glyphs.chevronBack, size: 24),
    );
  }
}

double pageTopInset(BuildContext context) => context.appBarInset + 8;

/// 底部导航占掉的高度：手机是悬浮底栏，平板是左侧侧栏（底部只剩手势条）。
///
/// 平板上还沿用底栏那 100dp 留白就会在正文底下空出一条白边。
double shellBottomInset(BuildContext context) {
  if (context.usesNavigationRail) return MediaQuery.paddingOf(context).bottom;
  if (context.isM3) return m3NavigationInsetOf(context, hasFab: false);
  var style = NavigationDockStyle.floating;
  try {
    style = context.select<BifuSettings, NavigationDockStyle>(
      (settings) => settings.navigationDockStyle,
    );
  } on ProviderNotFoundException {
    // 组件单测可能没挂 BifuSettings：按默认悬浮底栏算即可。
  }
  return NavigationDock.insetOf(context, style: style);
}

/// 滚动内容底部留白：避开悬浮底栏与系统手势条。
double pageBottomInset(BuildContext context) => shellBottomInset(context) + 24;

class BifuCard extends StatelessWidget {
  const BifuCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.onPressed,
    this.onLongPress,
    this.fill,
    this.radius = AppCorner.lg,
    this.pressScale = 0.97,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final Color? fill;
  final double radius;
  final double pressScale;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final isM3 = context.isM3;
    final nextLevel = context.surfaceLevel.next;
    final bg =
        fill ??
        (isM3 ? scheme.surfaceContainerLow : nextLevel.colorOf(scheme));
    final effectiveRadius = isM3 && radius == AppCorner.lg
        ? M3Corner.md
        : radius;
    final side = isM3
        ? m3ReadingBorderSide(context, fill: bg)
        : BorderSide.none;
    final shape = styleShape(context, effectiveRadius, side: side);
    final padded = SurfaceScope(
      level: nextLevel,
      child: Padding(padding: padding, child: child),
    );
    final inner = RepaintBoundary(
      child: onPressed != null || onLongPress != null
          ? (side == BorderSide.none
                ? BifuTapSurface(
                    fill: bg,
                    radius: effectiveRadius,
                    onPressed: onPressed,
                    onLongPress: onLongPress,
                    child: padded,
                  )
                : _BifuCardSurface(
                    fill: bg,
                    shape: shape,
                    onPressed: onPressed,
                    onLongPress: onLongPress,
                    child: padded,
                  ))
          : Container(
              decoration: ShapeDecoration(color: bg, shape: shape),
              child: padded,
            ),
    );
    if (isM3 || (onPressed == null && onLongPress == null)) return inner;
    // Prism 下卡片只在长按时才缩小：拖动阅读时手指压到卡片不该闪缩放；
    // M3 下信息流卡片保持克制稳重，不叠加整体缩放。
    return PressScale(scale: pressScale, longPressOnly: true, child: inner);
  }
}

class _BifuCardSurface extends StatelessWidget {
  const _BifuCardSurface({
    required this.fill,
    required this.shape,
    required this.child,
    this.onPressed,
    this.onLongPress,
  });

  final Color fill;
  final OutlinedBorder shape;
  final Widget child;
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    Widget inner = PressSurface(
      fill: fill,
      shape: shape,
      onPressed: onPressed,
      child: child,
    );
    if (onLongPress != null) {
      inner = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPress: onLongPress,
        child: inner,
      );
    }
    return inner;
  }
}

/// 轻质圆角小标签（对标 TiebaFrosted `FrostedTag`，用于「作者」「置顶」等标记）。
class BifuTag extends StatelessWidget {
  const BifuTag({
    super.key,
    required this.label,
    this.color,
    this.backgroundColor,
  });

  final String label;
  final Color? color;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final fg = color ?? scheme.primary;
    final bg = backgroundColor ?? fg.withValues(alpha: 0.12);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: ShapeDecoration(
        color: bg,
        shape: styleShape(context, context.isM3 ? M3Corner.xs : AppCorner.xs),
      ),
      child: Text(
        label,
        style: AppTextStyle.caption2
            .of(context, emphasized: true)
            .copyWith(color: fg),
      ),
    );
  }
}

class BifuEmpty extends StatelessWidget {
  const BifuEmpty({
    super.key,
    required this.title,
    this.message,
    this.icon = BifuGlyphs.home,
    this.action,
  });

  final String title;
  final String? message;
  final Glyph icon;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GlyphIcon(
              icon,
              size: 40,
              color: context.colorScheme.onSurfaceVariant.withValues(
                alpha: 0.5,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: AppTextStyle.headline
                  .of(context)
                  .copyWith(color: context.colorScheme.onSurface),
            ),
            if (message != null && message!.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                message!,
                textAlign: TextAlign.center,
                style: AppTextStyle.subheadline
                    .of(context)
                    .copyWith(color: context.colorScheme.onSurfaceVariant),
              ),
            ],
            if (action != null) ...[const SizedBox(height: 16), action!],
          ],
        ),
      ),
    );
  }
}

class BifuLoading extends StatelessWidget {
  const BifuLoading({super.key, this.label});

  final String? label;

  @override
  Widget build(BuildContext context) {
    final isM3 = context.isM3;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          isM3
              ? const ExpressiveLoadingIndicator(size: 36)
              : const ActivityIndicator(size: 24),
          if (label != null) ...[
            const SizedBox(height: 10),
            Text(
              label!,
              style: AppTextStyle.footnote
                  .of(context)
                  .copyWith(color: context.colorScheme.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );
  }
}

class BifuSectionTitle extends StatelessWidget {
  const BifuSectionTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 6),
      child: Text(
        text,
        style: AppTextStyle.footnote
            .of(context, emphasized: true)
            .copyWith(
              color: context.isM3 ? scheme.primary : scheme.onSurfaceVariant,
            ),
      ),
    );
  }
}

/// 一组设置项：Prism 为整块卡片 + 0.5dp 分隔线；M3 Expressive 为独立分段圆角卡片
/// （每行独立 `surfaceContainer` + 2dp 缝隙 + 外 16dp / 内 4dp，按压内角形变至 12dp）。
class BifuSettingsGroup extends StatelessWidget {
  const BifuSettingsGroup({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    if (context.isM3) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) const SizedBox(height: 2),
              _M3SegmentedRowFrame(
                index: i,
                count: children.length,
                color: scheme.surfaceContainer,
                child: children[i],
              ),
            ],
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: BifuCard(
        padding: EdgeInsets.zero,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              children[i],
              if (i < children.length - 1)
                Padding(
                  padding: const EdgeInsets.only(left: 16),
                  child: Container(
                    height: 0.5,
                    color: scheme.outlineVariant.withValues(alpha: 0.5),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _M3SegmentedRowFrame extends StatefulWidget {
  const _M3SegmentedRowFrame({
    required this.index,
    required this.count,
    required this.color,
    required this.child,
  });

  final int index;
  final int count;
  final Color color;
  final Widget child;

  @override
  State<_M3SegmentedRowFrame> createState() => _M3SegmentedRowFrameState();
}

class _M3SegmentedRowFrameState extends State<_M3SegmentedRowFrame> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final side = m3ReadingBorderSide(context, fill: widget.color);
    final shape = m3SegmentedRowShape(
      context,
      index: widget.index,
      count: widget.count,
      pressed: _pressed,
    ).copyWith(side: side);
    return Listener(
      onPointerDown: (_) => _setPressed(true),
      onPointerUp: (_) => _setPressed(false),
      onPointerCancel: (_) => _setPressed(false),
      child: AnimatedContainer(
        duration: context.motionDuration(M3Motion.fastSpatialDuration),
        curve: M3Motion.springCurve(
          M3Motion.fastSpatial,
          M3Motion.fastSpatialDuration,
        ),
        decoration: ShapeDecoration(color: widget.color, shape: shape),
        clipBehavior: Clip.antiAlias,
        child: widget.child,
      ),
    );
  }
}

/// Bifu 应用标识徽章（供 2.0 欢迎页与关于页展示，零额外位图依赖）。
class BifuAppIcon extends StatelessWidget {
  const BifuAppIcon({super.key, this.size = 64});

  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: ShapeDecoration(
        color: scheme.primary,
        shape: styleShape(context, context.isM3 ? M3Corner.lg : AppCorner.xl),
      ),
      child: GlyphIcon(
        BifuGlyphs.upvote,
        size: size * 0.48,
        color: scheme.onPrimary,
      ),
    );
  }
}
