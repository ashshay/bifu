import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../core/zhihu_emojis.dart';
import '../../data/account_store.dart';
import 'glyphs.dart';

const Map<String, String> zhihuImageHeaders = {
  'User-Agent': defaultZhihuWebUserAgent,
  'Referer': 'https://www.zhihu.com/',
  'Accept': 'image/webp,image/apng,image/*,*/*;q=0.8',
};

const Map<String, String> _zhihuNoRefererHeaders = {
  'User-Agent': defaultZhihuWebUserAgent,
  'Accept': 'image/webp,image/apng,image/*,*/*;q=0.8',
};

bool _looksAnimated(String url) {
  final lower = url.toLowerCase();
  return lower.contains('.gif') ||
      lower.contains('format=gif') ||
      lower.contains('sticker');
}

class RemoteImage extends StatefulWidget {
  const RemoteImage({
    super.key,
    required this.url,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.radius,
    this.cacheWidth,
    this.resizeCache = true,
    this.transparentPlaceholder = false,
  });

  final String url;
  final double? width;
  final double? height;
  final BoxFit fit;
  final BorderRadius? radius;
  final int? cacheWidth;
  final bool resizeCache;
  final bool transparentPlaceholder;

  @override
  State<RemoteImage> createState() => _RemoteImageState();
}

class _RemoteImageState extends State<RemoteImage> {
  bool _fallbackWithoutReferer = false;

  @override
  void didUpdateWidget(covariant RemoteImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _fallbackWithoutReferer = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final bg = widget.transparentPlaceholder
        ? const Color(0x00000000)
        : context.colorScheme.surfaceContainerHighest;
    final normalized = normalizeZhihuImageUrl(widget.url);

    Widget child;
    if (normalized.isEmpty) {
      child = ColoredBox(color: bg);
    } else {
      final dpr = MediaQuery.devicePixelRatioOf(context);
      final allowResize = widget.resizeCache && !_looksAnimated(normalized);
      final targetCacheW = allowResize
          ? (widget.cacheWidth ??
                (widget.width != null && widget.width!.isFinite
                    ? (widget.width! * dpr).round()
                    : null))
          : null;
      final headers = _fallbackWithoutReferer
          ? _zhihuNoRefererHeaders
          : zhihuImageHeaders;

      child = Image.network(
        normalized,
        key: ValueKey('$normalized|${_fallbackWithoutReferer ? 1 : 0}'),
        width: widget.width,
        height: widget.height,
        fit: widget.fit,
        headers: headers,
        cacheWidth: targetCacheW,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) {
          if (!_fallbackWithoutReferer) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && !_fallbackWithoutReferer) {
                setState(() => _fallbackWithoutReferer = true);
              }
            });
            return ColoredBox(color: bg);
          }
          return ColoredBox(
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
          );
        },
        frameBuilder: (context, img, frame, wasSync) {
          if (wasSync || frame != null) return img;
          return ColoredBox(color: bg);
        },
      );
    }
    if (widget.radius != null) {
      child = ClipRRect(borderRadius: widget.radius!, child: child);
    }
    if (widget.width != null || widget.height != null) {
      return SizedBox(width: widget.width, height: widget.height, child: child);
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
          : RemoteImage(url: url, width: size, height: size, fit: BoxFit.cover),
    );
  }
}
