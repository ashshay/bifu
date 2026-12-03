import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../core/zhihu_emojis.dart';
import '../../data/account_store.dart';
import '../../data/image_disk_cache.dart';
import 'glyphs.dart';

const Map<String, String> zhihuImageHeaders = {
  'User-Agent': defaultZhihuWebUserAgent,
  'Referer': 'https://www.zhihu.com/',
  'Accept': 'image/webp,image/apng,image/*,*/*;q=0.8',
};

bool _looksAnimated(String url) {
  final lower = url.toLowerCase();
  return lower.contains('.gif') ||
      lower.contains('format=gif') ||
      lower.contains('sticker');
}

/// 统一远端图片组件：内置异步磁盘缓存（[BifuNetworkImage]）+ 解码宽度封顶（[ResizeImage]）。
class RemoteImage extends StatelessWidget {
  const RemoteImage({
    super.key,
    required this.url,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.radius,
    this.cacheWidth,
    this.maxCacheWidth = 1080,
    this.resizeCache = true,
    this.transparentPlaceholder = false,
  });

  final String url;
  final double? width;
  final double? height;
  final BoxFit fit;
  final BorderRadius? radius;
  final int? cacheWidth;

  /// 自动下采样解码的像素宽度上限（默认 1080，超长图/缩略图可按需收窄防显存暴涨）。
  final int maxCacheWidth;
  final bool resizeCache;
  final bool transparentPlaceholder;

  @override
  Widget build(BuildContext context) {
    final bg = transparentPlaceholder
        ? const Color(0x00000000)
        : context.colorScheme.surfaceContainerHighest;
    final normalized = normalizeZhihuImageUrl(url);

    Widget child;
    if (normalized.isEmpty) {
      child = ColoredBox(color: bg);
    } else {
      final dpr = MediaQuery.devicePixelRatioOf(context);
      final allowResize = resizeCache && !_looksAnimated(normalized);
      final int? targetCacheW;
      if (!allowResize) {
        targetCacheW = null;
      } else if (cacheWidth != null) {
        targetCacheW = cacheWidth;
      } else if (width != null && width!.isFinite) {
        targetCacheW = (width! * dpr).round().clamp(1, maxCacheWidth);
      } else {
        final screenPx = (MediaQuery.sizeOf(context).width * dpr).round();
        targetCacheW = screenPx > 0
            ? screenPx.clamp(1, maxCacheWidth)
            : maxCacheWidth;
      }

      final provider = ResizeImage.resizeIfNeeded(
        targetCacheW,
        null,
        BifuNetworkImage(normalized, headers: zhihuImageHeaders),
      );

      child = Image(
        image: provider,
        width: width,
        height: height,
        fit: fit,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => ColoredBox(
          color: context.colorScheme.surfaceContainerHighest,
          child: Center(
            child: GlyphIcon(
              BifuGlyphs.link,
              size: 18,
              color: context.colorScheme.onSurfaceVariant.withValues(
                alpha: 0.4,
              ),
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
    if (width != null || height != null) {
      return SizedBox(width: width, height: height, child: child);
    }
    return child;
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
          : RemoteImage(
              url: url,
              width: size,
              height: size,
              maxCacheWidth: 256,
              fit: BoxFit.cover,
            ),
    );
  }
}
