import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../data/account_store.dart';
import 'glyphs.dart';

const Map<String, String> zhihuImageHeaders = {
  'User-Agent': defaultZhihuWebUserAgent,
  'Referer': 'https://www.zhihu.com/',
};

class RemoteImage extends StatelessWidget {
  const RemoteImage({
    super.key,
    required this.url,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.radius,
    this.cacheWidth,
  });

  final String url;
  final double? width;
  final double? height;
  final BoxFit fit;
  final BorderRadius? radius;
  final int? cacheWidth;

  @override
  Widget build(BuildContext context) {
    final bg = context.colorScheme.surfaceContainerHighest;
    Widget child;
    if (url.trim().isEmpty) {
      child = ColoredBox(color: bg);
    } else {
      final dpr = MediaQuery.devicePixelRatioOf(context);
      final targetCacheW =
          cacheWidth ??
          (width != null && width!.isFinite ? (width! * dpr).round() : null);
      child = Image.network(
        url,
        width: width,
        height: height,
        fit: fit,
        headers: zhihuImageHeaders,
        cacheWidth: targetCacheW,
        errorBuilder: (_, _, _) => ColoredBox(
          color: bg,
          child: Center(
            child: GlyphIcon(
              BifuGlyphs.link,
              size: 18,
              color: context.colorScheme.onSurfaceVariant.withValues(alpha: 0.4),
            ),
          ),
        ),
        frameBuilder: (context, img, frame, wasSync) {
          if (wasSync || frame != null) return img;
          return ColoredBox(color: bg);
        },
      );
    }
    if (radius != null) {
      child = ClipRRect(borderRadius: radius!, child: child);
    }
    return SizedBox(width: width, height: height, child: child);
  }
}

class Avatar extends StatelessWidget {
  const Avatar({super.key, required this.url, this.size = 36});

  final String url;
  final double size;

  @override
  Widget build(BuildContext context) {
    return ClipOval(
      child: url.trim().isEmpty
          ? Container(
              width: size,
              height: size,
              color: context.colorScheme.surfaceContainerHighest,
              alignment: Alignment.center,
              child: GlyphIcon(
                BifuGlyphs.person,
                size: size * 0.56,
                color: context.colorScheme.onSurfaceVariant,
              ),
            )
          : RemoteImage(url: url, width: size, height: size, fit: BoxFit.cover),
    );
  }
}
