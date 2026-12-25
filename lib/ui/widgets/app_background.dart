import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/custom_images.dart';
import '../../data/settings.dart';

/// 铺在整棵应用树底下的自定义背景图。
///
/// 根 `builder` 里必须放在 Navigator 前面：各页面的半透明表面（见
/// `bifuTheme(backdrop: true)`）从它上面透出来，顶栏与底栏的毛玻璃也采样到它。
/// 只订阅路径与模糊度，滚动列表不会让它跟着重建。
class BifuAppBackground extends StatelessWidget {
  const BifuAppBackground({super.key});

  @override
  Widget build(BuildContext context) {
    final (
      :path,
      :blur,
    ) = context.select<BifuSettings, ({String path, int blur})>(
      (settings) =>
          (path: settings.backgroundImagePath, blur: settings.backgroundBlur),
    );
    if (!storedImageExists(path)) return const SizedBox.expand();
    final scheme = context.colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    // 图片解码失败或还没画出来时垫一层主题不透明底色，不会露出黑屏。
    final fallback = SurfaceLevel.page
        .colorOf(scheme, m3: context.isM3)
        .withValues(alpha: 1.0);
    return IgnorePointer(
      child: RepaintBoundary(
        child: Stack(
          fit: StackFit.expand,
          alignment: Alignment.topLeft,
          children: [
            ColoredBox(color: fallback),
            BifuImageBackdrop(
              path: path,
              blur: blur,
              scrim: dark ? const Color(0x4D000000) : const Color(0x1FFFFFFF),
            ),
          ],
        ),
      ),
    );
  }
}

/// 一张铺满（或填进父级）的本地背景图，可选实时模糊与压暗蒙层。
///
/// 同时给应用根背景与设置页预览复用：预览里调模糊滑杆时，这里就是实际生效
/// 的那套算法，不会出现「预览和真背景不一样」。
class BifuImageBackdrop extends StatelessWidget {
  const BifuImageBackdrop({
    super.key,
    required this.path,
    this.blur = 0,
    this.fit = BoxFit.cover,
    this.scrim,
    this.decodeWidth = 1440,
  });

  final String path;

  /// 高斯模糊 sigma（0–30）。
  final int blur;
  final BoxFit fit;
  final Color? scrim;

  /// 解码宽度上限（物理像素）；背景不需要原图分辨率，默认 1440 足够。
  final int? decodeWidth;

  @override
  Widget build(BuildContext context) {
    if (!storedImageExists(path)) return const SizedBox.expand();
    final file = File(path);
    final width = decodeWidth;
    // 用 final 持有真正的图片 widget：下面重建 LayoutBuilder 时闭包里必须
    // 引用这张图，不能引用被反复赋值的变量（否则会指向 LayoutBuilder 自己）。
    final image = SizedBox.expand(
      child: Image.file(
        file,
        fit: fit,
        filterQuality: FilterQuality.low,
        gaplessPlayback: true,
        cacheWidth: width,
        errorBuilder: (context, error, stack) => const SizedBox.expand(),
      ),
    );
    Widget result;
    if (blur > 0) {
      final sigma = blur.toDouble();
      result = LayoutBuilder(
        builder: (context, constraints) {
          // 模糊会把边缘向外摊开；把图先放大一圈，边缘被抹掉的像素就落在画框外。
          final w = constraints.hasBoundedWidth ? constraints.maxWidth : 0.0;
          final h = constraints.hasBoundedHeight ? constraints.maxHeight : 0.0;
          final margin = sigma * 3;
          final sx = w > 0 ? (w + margin * 2) / w : 1.0;
          final sy = h > 0 ? (h + margin * 2) / h : 1.0;
          return ClipRect(
            child: ImageFiltered(
              imageFilter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
              child: Transform(
                alignment: Alignment.center,
                transform: Matrix4.diagonal3Values(sx, sy, 1),
                child: image,
              ),
            ),
          );
        },
      );
    } else {
      result = image;
    }
    final tint = scrim;
    if (tint == null) return result;
    return Stack(
      fit: StackFit.expand,
      alignment: Alignment.topLeft,
      children: [
        result,
        ColoredBox(color: tint),
      ],
    );
  }
}
