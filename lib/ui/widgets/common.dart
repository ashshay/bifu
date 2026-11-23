import 'dart:ui' show ImageFilter;

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/settings.dart';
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
    final shape = pill
        ? AppShape.full
        : RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(radius),
          );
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
                BifuTapSurface(
                  onPressed: () => Navigator.of(context).pop(c.value),
                  radius: AppCorner.md,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 11,
                    ),
                    child: Row(
                      children: [
                        if (c.leading != null) ...[
                          c.leading!,
                          const SizedBox(width: 10),
                        ],
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                c.label,
                                style: AppTextStyle.body
                                    .of(context)
                                    .copyWith(
                                      color: c.destructive
                                          ? context.colorScheme.error
                                          : context.colorScheme.onSurface,
                                      fontWeight: c.selected
                                          ? FontWeight.w600
                                          : FontWeight.w400,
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
  const BifuBlurBar({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final tint = SurfaceLevel.page.colorOf(scheme);
    final blur = context.select<BifuSettings, bool>((s) => s.blurEffects);
    if (!blur) return ColoredBox(color: tint, child: child);
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
        child: ColoredBox(
          color: tint.withValues(
            alpha: scheme.brightness == Brightness.dark ? 0.65 : 0.68,
          ),
          child: child,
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
    this.titleTextStyle,
    this.toolbarHeight,
    this.hidden = false,
  });

  final Widget? title;
  final Widget? leading;
  final List<Widget> actions;
  final TextStyle? titleTextStyle;
  final double? toolbarHeight;
  final bool hidden;

  @override
  Size get preferredSize => Size.fromHeight(toolbarHeight ?? pageToolbarHeight);

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: hidden,
      child: AnimatedSlide(
        offset: hidden ? const Offset(0, -1) : Offset.zero,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        child: AnimatedOpacity(
          opacity: hidden ? 0 : 1,
          duration: const Duration(milliseconds: 160),
          child: BifuBlurBar(
            child: AppBar(
              leading: leading,
              title: title,
              actions: actions,
              titleTextStyle: titleTextStyle,
              toolbarHeight: toolbarHeight,
              clipBehavior: Clip.none,
            ),
          ),
        ),
      ),
    );
  }
}

/// 完全复刻 Hobo 的上下栏滑动隐藏触发逻辑：
/// - 距顶部 `<= 8px` 或向上轻滑（`delta < -0.5`）立刻露出顶栏/底栏；
/// - 向下滑过 `240px` 且持续下滑（`delta > 0.5`）即刻隐藏顶栏/底栏。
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
  double _lastPixels = 0;

  bool _onNotification(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    if (notification is ScrollUpdateNotification) {
      final pixels = notification.metrics.pixels;
      final delta = pixels - _lastPixels;
      _lastPixels = pixels;
      if (pixels <= 8) {
        widget.onHiddenChanged(false);
      } else if (delta > 0.5 && pixels > widget.hideAfterPixels) {
        widget.onHiddenChanged(true);
      } else if (delta < -0.5) {
        widget.onHiddenChanged(false);
      }
    } else if (notification is ScrollEndNotification) {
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
    this.hidden = false,
    this.resizeToAvoidBottomInset,
  });

  final String title;
  final Widget body;
  final List<Widget> actions;
  final Widget? leading;
  final Widget? foot;
  final Widget? footActions;
  final bool hidden;
  final bool? resizeToAvoidBottomInset;

  @override
  Widget build(BuildContext context) {
    return PrismScaffold(
      resizeToAvoidBottomInset: resizeToAvoidBottomInset,
      bar: BifuAppBar(
        leading: leading ?? const BifuBackButton(),
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        titleTextStyle: AppTextStyle.title3
            .of(context)
            .copyWith(
              color: context.colorScheme.onSurface,
              fontWeight: FontWeight.w600,
            ),
        actions: actions,
        hidden: hidden,
      ),
      body: body,
      foot: foot,
      footActions: footActions,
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

double pageBottomInset(BuildContext context) =>
    NavigationDock.insetOf(context) + 24;

class BifuCard extends StatelessWidget {
  const BifuCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.onPressed,
    this.onLongPress,
    this.fill,
    this.radius = AppCorner.lg,
    this.pressScale = 0.985,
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
    final nextLevel = context.surfaceLevel.next;
    final bg = fill ?? nextLevel.colorOf(context.colorScheme);
    final padded = SurfaceScope(
      level: nextLevel,
      child: Padding(padding: padding, child: child),
    );
    final inner = RepaintBoundary(
      child: onPressed != null || onLongPress != null
          ? BifuTapSurface(
              fill: bg,
              radius: radius,
              onPressed: onPressed,
              onLongPress: onLongPress,
              child: padded,
            )
          : Container(
              decoration: ShapeDecoration(
                color: bg,
                shape: RoundedSuperellipseBorder(
                  borderRadius: BorderRadius.circular(radius),
                ),
              ),
              child: padded,
            ),
    );
    if (onPressed == null && onLongPress == null) return inner;
    return PressScale(scale: pressScale, child: inner);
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
      decoration: ShapeDecoration(color: bg, shape: AppShape.xs),
      child: Text(
        label,
        style: AppTextStyle.caption2
            .of(context)
            .copyWith(color: fg, fontWeight: FontWeight.w600),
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
              color: context.colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
            ),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: AppTextStyle.headline
                  .of(context)
                  .copyWith(
                    color: context.colorScheme.onSurface,
                    fontWeight: FontWeight.w600,
                  ),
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
            if (action != null) ...[
              const SizedBox(height: 16),
              action!,
            ],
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
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const ActivityIndicator(size: 24),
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
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 6),
      child: Text(
        text,
        style: AppTextStyle.footnote
            .of(context)
            .copyWith(
              color: context.colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
      ),
    );
  }
}

class BifuSettingsGroup extends StatelessWidget {
  const BifuSettingsGroup({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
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
                    color: context.colorScheme.outlineVariant.withValues(
                      alpha: 0.5,
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
