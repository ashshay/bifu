import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../core/zhihu_emojis.dart';
import '../../data/account_store.dart';
import '../../data/image_disk_cache.dart';
import '../../data/native_channels.dart';
import '../../data/settings.dart';
import 'glyphs.dart';

const Map<String, String> zhihuImageHeaders = {
  'User-Agent': defaultZhihuWebUserAgent,
  'Referer': 'https://www.zhihu.com/',
  'Accept': 'image/webp,image/apng,image/*,*/*;q=0.8',
};

/// 轻量级计量网络状态缓存（每 15 秒最多查一次原生）。
class _MeteredNetworkCache {
  static bool _isMetered = false;
  static DateTime _lastChecked = DateTime.fromMillisecondsSinceEpoch(0);
  static bool _inFlight = false;

  static bool get isMetered {
    final now = DateTime.now();
    if (!_inFlight && now.difference(_lastChecked).inSeconds >= 15) {
      _inFlight = true;
      NativeChannels.isNetworkMetered().then((value) {
        _isMetered = value;
        _lastChecked = DateTime.now();
        _inFlight = false;
      });
    }
    return _isMetered;
  }
}

bool _looksAnimated(String url) {
  final lower = url.toLowerCase();
  return lower.contains('.gif') ||
      lower.contains('format=gif') ||
      lower.contains('sticker');
}

/// 统一远端图片组件：内置异步磁盘缓存（[BifuNetworkImage]）+ 解码宽度封顶（[ResizeImage]）
/// + 省流 / 无图模式按需点击加载。
class RemoteImage extends StatefulWidget {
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
    this.respectDataSaver = true,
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
  final bool respectDataSaver;

  @override
  State<RemoteImage> createState() => _RemoteImageState();
}

class _RemoteImageState extends State<RemoteImage> {
  bool _manualLoaded = false;

  @override
  void didUpdateWidget(covariant RemoteImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _manualLoaded = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final bg = widget.transparentPlaceholder
        ? const Color(0x00000000)
        : context.colorScheme.surfaceContainerHighest;
    final normalized = normalizeZhihuImageUrl(widget.url);
    final mode = widget.respectDataSaver
        ? (context.watch<BifuSettings?>()?.imageLoadMode ??
              ImageLoadMode.always)
        : ImageLoadMode.always;
    final deferLoad =
        normalized.isNotEmpty &&
        !_manualLoaded &&
        (mode == ImageLoadMode.manual ||
            (mode == ImageLoadMode.wifiOnly && _MeteredNetworkCache.isMetered));

    Widget child;
    if (normalized.isEmpty) {
      child = ColoredBox(color: bg);
    } else if (deferLoad) {
      child = GestureDetector(
        onTap: () => setState(() => _manualLoaded = true),
        child: ColoredBox(
          color: context.colorScheme.surfaceContainerHighest,
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                GlyphIcon(
                  BifuGlyphs.image,
                  size: 20,
                  color: context.colorScheme.onSurfaceVariant.withValues(
                    alpha: 0.72,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  mode == ImageLoadMode.wifiOnly ? '省流 · 点击加载' : '点击加载图片',
                  style: TextStyle(
                    fontSize: 11,
                    color: context.colorScheme.onSurfaceVariant.withValues(
                      alpha: 0.78,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    } else {
      final dpr = MediaQuery.devicePixelRatioOf(context);
      final allowResize = widget.resizeCache && !_looksAnimated(normalized);
      final int? targetCacheW;
      if (!allowResize) {
        targetCacheW = null;
      } else if (widget.cacheWidth != null) {
        targetCacheW = widget.cacheWidth;
      } else if (widget.width != null && widget.width!.isFinite) {
        targetCacheW = (widget.width! * dpr).round().clamp(
          1,
          widget.maxCacheWidth,
        );
      } else {
        final screenPx = (MediaQuery.sizeOf(context).width * dpr).round();
        targetCacheW = screenPx > 0
            ? screenPx.clamp(1, widget.maxCacheWidth)
            : widget.maxCacheWidth;
      }

      final provider = ResizeImage.resizeIfNeeded(
        targetCacheW,
        null,
        BifuNetworkImage(normalized, headers: zhihuImageHeaders),
      );

      child = Image(
        image: provider,
        width: widget.width,
        height: widget.height,
        fit: widget.fit,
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
          : RemoteImage(
              url: url,
              width: size,
              height: size,
              maxCacheWidth: 256,
              fit: BoxFit.cover,
              respectDataSaver: false,
            ),
    );
  }
}
