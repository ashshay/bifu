import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../data/custom_images.dart';
import '../../data/models.dart';
import 'common.dart';
import 'remote_image.dart';

typedef ProfileHeaderAction = ({
  Glyph glyph,
  String tooltip,
  VoidCallback onPressed,
});

/// 折叠头几何纯函数（与 Hobo 同步，可做 0→1 进度越界单测）。
@immutable
class ProfileHeaderLayout {
  const ProfileHeaderLayout({
    required this.extent,
    required this.coverBottom,
    required this.avatarTop,
    required this.avatarLeft,
    required this.avatarSize,
    required this.nameTop,
    required this.nameLeft,
    required this.nameSize,
    required this.nameHeight,
    required this.barFill,
    required this.buttonTint,
  });

  final double extent;
  final double coverBottom;
  final double avatarTop;
  final double avatarLeft;
  final double avatarSize;
  final double nameTop;
  final double nameLeft;
  final double nameSize;
  final double nameHeight;
  final double barFill;
  final Color buttonTint;

  static ProfileHeaderLayout at({
    required double progress,
    required double topInset,
    required double nameLine,
    required double textScale,
    required bool showBack,
    required Color onSurface,
  }) {
    final p = progress.clamp(0.0, 1.0);
    final maxExtent = ProfileHeaderDelegate.expandedExtent(topInset, nameLine);
    final minExtent = ProfileHeaderDelegate.collapsedExtent(topInset);
    final extent = maxExtent - (maxExtent - minExtent) * p;

    const cover = ProfileHeaderDelegate.coverHeight;
    const bar = ProfileHeaderDelegate.barHeight;
    const outer = ProfileHeaderDelegate.avatarOuter;
    const small = ProfileHeaderDelegate.avatarSmall;
    const overlap = ProfileHeaderDelegate.overlap;

    final ease = Curves.easeInOutCubic.transform(p);
    final barCenter = topInset + bar / 2;

    final coverT = (p / ProfileHeaderDelegate.coverRange).clamp(0.0, 1.0);
    final coverBottom = (topInset + cover) * (1 - coverT);

    final avatarSize = lerpDouble(outer, small, ease)!;
    final avatarLeft = lerpDouble(16, showBack ? 50 : 14, ease)!;
    final avatarTop = math.max(
      coverBottom - overlap * (1 - ease),
      barCenter - avatarSize / 2,
    );

    final nameSize = lerpDouble(
      ProfileHeaderDelegate.nameExpandedSize,
      ProfileHeaderDelegate.nameCollapsedSize,
      ease,
    )!;
    final nameHeight = textScale * nameSize * 1.3;
    final nameShift = Curves.easeOutCubic.transform(
      ((p - 0.40) / 0.45).clamp(0.0, 1.0),
    );
    final nameRise = Curves.easeInOutCubic.transform(
      ((p - 0.45) / 0.50).clamp(0.0, 1.0),
    );
    final nameTop = math.min(
      lerpDouble(
        avatarTop + avatarSize + 6,
        barCenter - nameHeight / 2,
        nameRise,
      )!,
      extent - nameHeight - 4,
    );
    final nameLeft = lerpDouble(16, avatarLeft + avatarSize + 8, nameShift)!;

    return ProfileHeaderLayout(
      extent: extent,
      coverBottom: coverBottom,
      avatarTop: avatarTop,
      avatarLeft: avatarLeft,
      avatarSize: avatarSize,
      nameTop: nameTop,
      nameLeft: nameLeft,
      nameSize: nameSize,
      nameHeight: nameHeight,
      barFill: ((p - 0.55) / 0.45).clamp(0.0, 1.0),
      buttonTint: Color.lerp(const Color(0xFFFFFFFF), onSurface, ease)!,
    );
  }
}

class ProfileHeaderDelegate extends SliverPersistentHeaderDelegate {
  ProfileHeaderDelegate({
    required this.topInset,
    required this.nameLine,
    required this.author,
    required this.showBack,
    required this.onBack,
    required this.actions,
    this.customCoverPath = '',
    this.onCoverTap,
  });

  final double topInset;
  final double nameLine;
  final ZhihuAuthor author;
  final bool showBack;
  final VoidCallback onBack;
  final List<ProfileHeaderAction> actions;

  /// 本机自定义的个人页头图路径；空串表示用知乎资料里的默认封面。
  final String customCoverPath;

  /// 点封面（只有自己的主页传）：打开换头图 / 恢复默认的菜单。
  final VoidCallback? onCoverTap;

  static const coverHeight = 148.0;
  static const barHeight = 56.0;
  static const avatarOuter = 68.0;
  static const avatarSmall = 30.0;
  static const overlap = 28.0;
  static const _nameGap = 6.0;
  static const nameExpandedSize = 21.0;
  static const nameCollapsedSize = 17.0;
  static const coverRange = 0.62;

  static double nameLineOf(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(nameExpandedSize) * 1.3;

  static double expandedExtent(double topInset, double nameLine) =>
      topInset + coverHeight + avatarOuter - overlap + _nameGap + nameLine + 10;

  static double collapsedExtent(double topInset) => topInset + barHeight;

  @override
  double get minExtent => collapsedExtent(topInset);

  @override
  double get maxExtent => expandedExtent(topInset, nameLine);

  double get _range => maxExtent - minExtent;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final t = _range <= 0 ? 1.0 : (shrinkOffset / _range).clamp(0.0, 1.0);
    final scheme = context.colorScheme;
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    final layout = ProfileHeaderLayout.at(
      progress: t,
      topInset: topInset,
      nameLine: nameLine,
      textScale: textScale,
      showBack: showBack,
      onSurface: scheme.onSurface,
    );
    final pageBg = SurfaceLevel.page.colorOf(scheme, m3: context.isM3);
    final showGlassBar = layout.barFill > 0.05 || overlapsContent;
    final outerBg = showGlassBar && layout.extent <= minExtent + 0.5
        ? const Color(0x00000000)
        : pageBg;
    return ClipRect(
      child: ColoredBox(
        color: outerBg,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (layout.coverBottom > 0)
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                height: layout.coverBottom,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onCoverTap,
                  child: ClipRect(
                    // 封面按**自己这一栏**的宽度解码：双栏右栏或居中的内容列都比整屏窄，
                    // 拿整屏宽去算既过解压又会在高 DPR 屏上白占显存。
                    child: LayoutBuilder(
                      builder: (context, coverConstraints) => OverflowBox(
                        alignment: Alignment.topCenter,
                        minHeight: topInset + coverHeight,
                        maxHeight: topInset + coverHeight,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            _ProfileCover(
                              author: author,
                              customCoverPath: customCoverPath,
                              width: coverConstraints.maxWidth,
                              height: topInset + coverHeight,
                            ),
                            const DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    Color(0x55000000),
                                    Color(0x10000000),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (showGlassBar)
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                height: minExtent,
                child: BifuBlurBar(
                  scrolledUnder: true,
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: Container(
                      height: 0.5,
                      color: scheme.outlineVariant.withValues(
                        alpha: 0.45 * math.max(layout.barFill, overlapsContent ? 1.0 : 0.0),
                      ),
                    ),
                  ),
                ),
              ),
            Positioned(
              left: layout.avatarLeft,
              top: layout.avatarTop,
              width: layout.avatarSize,
              height: layout.avatarSize,
              // 固定展开态尺寸并用 FittedBox 在 GPU 侧缩放，避免折叠期间逐帧按不同像素宽度重复解码头像。
              child: FittedBox(
                fit: BoxFit.contain,
                child: SizedBox(
                  width: avatarOuter,
                  height: avatarOuter,
                  child: Container(
                    padding: const EdgeInsets.all(2.5),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: pageBg,
                    ),
                    child: Avatar(url: author.avatarUrl, size: avatarOuter - 5),
                  ),
                ),
              ),
            ),
            Positioned(
              left: layout.nameLeft,
              top: layout.nameTop,
              right: 16 + actions.length * 42.0,
              height: layout.nameHeight,
              // 用固定展开字号叠加 Transform.scale 替代每帧插值 fontSize，避免逐帧重光栅化字形图集。
              child: IgnorePointer(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Transform.scale(
                    scale: layout.nameSize / nameExpandedSize,
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(
                      author.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: nameExpandedSize,
                        fontWeight: FontWeightScope.resolve(
                          context,
                          FontWeight.w700,
                        ),
                        color: scheme.onSurface,
                        height: 1.25,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 4,
              right: 6,
              top: topInset,
              height: barHeight,
              child: Row(
                children: [
                  if (showBack)
                    IconButton(
                      onPressed: onBack,
                      tooltip: '返回',
                      icon: GlyphIcon(
                        Glyphs.chevronBack,
                        size: 24,
                        color: layout.buttonTint,
                      ),
                    ),
                  const Spacer(),
                  for (final act in actions)
                    IconButton(
                      onPressed: act.onPressed,
                      tooltip: act.tooltip,
                      icon: GlyphIcon(
                        act.glyph,
                        size: 21,
                        color: layout.buttonTint,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(covariant ProfileHeaderDelegate old) =>
      old.topInset != topInset ||
      old.nameLine != nameLine ||
      old.author != author ||
      old.showBack != showBack ||
      old.customCoverPath != customCoverPath ||
      old.onCoverTap != onCoverTap ||
      !_sameActions(old.actions, actions);

  static bool _sameActions(
    List<ProfileHeaderAction> a,
    List<ProfileHeaderAction> b,
  ) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].glyph != b[i].glyph || a[i].tooltip != b[i].tooltip) {
        return false;
      }
    }
    return true;
  }
}

/// 封面图：本机自定义头图优先，解码失败或未设置时回退到知乎封面 / 主题渐变。
class _ProfileCover extends StatelessWidget {
  const _ProfileCover({
    required this.author,
    required this.customCoverPath,
    required this.width,
    required this.height,
  });

  final ZhihuAuthor author;
  final String customCoverPath;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final placeholder = scheme.primaryContainer;
    if (storedImageExists(customCoverPath)) {
      final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
      final cacheWidth = (width * dpr).round().clamp(64, 2160);
      return Image.file(
        File(customCoverPath),
        width: width,
        height: height,
        fit: BoxFit.cover,
        cacheWidth: cacheWidth,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
          if (wasSynchronouslyLoaded || frame != null) return child;
          return SizedBox(
            width: width,
            height: height,
            child: ColoredBox(color: placeholder),
          );
        },
        errorBuilder: (context, error, stack) => _RemoteOrGradientCover(
          author: author,
          width: width,
          height: height,
        ),
      );
    }
    return _RemoteOrGradientCover(author: author, width: width, height: height);
  }
}

class _RemoteOrGradientCover extends StatelessWidget {
  const _RemoteOrGradientCover({
    required this.author,
    required this.width,
    required this.height,
  });

  final ZhihuAuthor author;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    if (author.coverUrl.isNotEmpty) {
      return RemoteImage(
        url: author.coverUrl,
        fit: BoxFit.cover,
        width: width,
        height: height,
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            scheme.primary.withValues(alpha: 0.78),
            scheme.primaryContainer,
          ],
        ),
      ),
    );
  }
}
