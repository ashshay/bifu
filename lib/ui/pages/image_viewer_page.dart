import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../data/image_disk_cache.dart';
import '../../data/native_channels.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';
import '../widgets/remote_image.dart';

String _formatBytes(int bytes) {
  if (bytes <= 0) return '';
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(1)} KB';
  return '${(kb / 1024).toStringAsFixed(2)} MB';
}

/// 多图画廊：双指缩放、滑动翻页、原图进度与体积、下拉关闭、批量保存与系统分享。
class ImageViewerPage extends StatefulWidget {
  const ImageViewerPage({
    super.key,
    required this.urls,
    this.initialIndex = 0,
  });

  final List<String> urls;
  final int initialIndex;

  @override
  State<ImageViewerPage> createState() => _ImageViewerPageState();
}

class _ImageViewerPageState extends State<ImageViewerPage> {
  late final PageController _pageController = PageController(
    initialPage: widget.initialIndex.clamp(0, widget.urls.length - 1),
  );
  late int _index = widget.initialIndex.clamp(0, widget.urls.length - 1);
  bool _saving = false;
  bool _batchSaving = false;
  int _batchDone = 0;
  int _batchTotal = 0;
  bool _sharing = false;

  // 下拉关闭（仅在未放大时响应）
  double _dragDy = 0;
  bool _isZoomed = false;
  final TransformationController _transform = TransformationController();
  Offset _doubleTapPosition = Offset.zero;

  void _handleDoubleTap() {
    if (_isZoomed) {
      _transform.value = Matrix4.identity();
      setState(() => _isZoomed = false);
      return;
    }
    const targetScale = 2.5;
    final pos = _doubleTapPosition;
    final dx = -pos.dx * (targetScale - 1);
    final dy = -pos.dy * (targetScale - 1);
    final next = Matrix4.identity()
      ..setEntry(0, 3, dx)
      ..setEntry(1, 3, dy)
      ..setEntry(0, 0, targetScale)
      ..setEntry(1, 1, targetScale);
    _transform.value = next;
    setState(() {
      _isZoomed = true;
      _dragDy = 0;
    });
  }

  // 当前图的体积缓存（加载完成后显示）
  final Map<int, int> _sizes = {};

  @override
  void initState() {
    super.initState();
    _transform.addListener(_onTransformChanged);
  }

  @override
  void dispose() {
    _transform.removeListener(_onTransformChanged);
    _transform.dispose();
    _pageController.dispose();
    super.dispose();
  }

  void _onTransformChanged() {
    final scale = _transform.value.getMaxScaleOnAxis();
    final zoomed = scale > 1.05;
    if (zoomed != _isZoomed && mounted) {
      setState(() => _isZoomed = zoomed);
    }
  }

  String _extForUrl(String url) {
    final lower = url.toLowerCase();
    if (lower.contains('.png')) return 'png';
    if (lower.contains('.gif')) return 'gif';
    if (lower.contains('.webp')) return 'webp';
    return 'jpg';
  }

  Future<Uint8List> _loadBytes(int index) async {
    final url = widget.urls[index];
    final bytes = await ImageDiskCache.load(url, headers: zhihuImageHeaders);
    if (bytes.isEmpty) throw StateError('下载图片失败');
    if (mounted) {
      setState(() => _sizes[index] = bytes.length);
    }
    return Uint8List.fromList(bytes);
  }

  Future<void> _saveCurrent() async {
    if (_saving || _batchSaving) return;
    setState(() => _saving = true);
    try {
      final bytes = await _loadBytes(_index);
      final ext = _extForUrl(widget.urls[_index]);
      await NativeChannels.saveImageToGallery(
        bytes,
        name: 'bifu_${DateTime.now().millisecondsSinceEpoch}.$ext',
      );
      if (mounted) showBifuToast(context, '无水印原图已保存到相册');
    } on Object catch (e) {
      if (mounted) showBifuToast(context, '保存失败：$e', level: BannerLevel.error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _saveAll() async {
    if (_saving || _batchSaving || widget.urls.isEmpty) return;
    setState(() {
      _batchSaving = true;
      _batchDone = 0;
      _batchTotal = widget.urls.length;
    });
    var ok = 0;
    var fail = 0;
    for (var i = 0; i < widget.urls.length; i++) {
      try {
        final bytes = await _loadBytes(i);
        final ext = _extForUrl(widget.urls[i]);
        await NativeChannels.saveImageToGallery(
          bytes,
          name: 'bifu_${DateTime.now().millisecondsSinceEpoch}_$i.$ext',
        );
        ok++;
      } on Object {
        fail++;
      }
      if (mounted) setState(() => _batchDone = i + 1);
    }
    if (mounted) {
      setState(() => _batchSaving = false);
      showBifuToast(
        context,
        fail == 0 ? '已保存全部 $ok 张图片到相册' : '保存完成：成功 $ok 张，失败 $fail 张',
        level: fail == 0 ? BannerLevel.info : BannerLevel.warning,
      );
    }
  }

  Future<void> _shareCurrent() async {
    if (_sharing) return;
    setState(() => _sharing = true);
    try {
      final bytes = await _loadBytes(_index);
      final ext = _extForUrl(widget.urls[_index]);
      final ok = await NativeChannels.shareImage(
        bytes,
        name: 'bifu_share_${DateTime.now().millisecondsSinceEpoch}.$ext',
      );
      if (!ok && mounted) {
        showBifuToast(context, '当前环境不支持分享图片', level: BannerLevel.warning);
      }
    } on Object catch (e) {
      if (mounted) showBifuToast(context, '分享失败：$e', level: BannerLevel.error);
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  Future<void> _showActions() async {
    final choice = await showBifuChoices<String>(
      context,
      title: '图片操作',
      choices: [
        const BifuChoice(value: 'save', label: '保存无水印原图到相册'),
        if (widget.urls.length > 1)
          BifuChoice(
            value: 'save_all',
            label: '保存全部（${widget.urls.length} 张）',
          ),
        const BifuChoice(value: 'share', label: '系统分享图片'),
        const BifuChoice(value: 'copy', label: '复制图片链接'),
      ],
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'save':
        await _saveCurrent();
      case 'save_all':
        await _saveAll();
      case 'share':
        await _shareCurrent();
      case 'copy':
        await Clipboard.setData(ClipboardData(text: widget.urls[_index]));
        if (mounted) showBifuToast(context, '已复制图片链接');
    }
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final bottom = MediaQuery.paddingOf(context).bottom;
    final dismissProgress = (_dragDy.abs() / 220.0).clamp(0.0, 1.0);
    final bgAlpha = (1.0 - dismissProgress * 0.75).clamp(0.25, 1.0);
    final scale = (1.0 - dismissProgress * 0.16).clamp(0.84, 1.0);
    final sizeText = _sizes[_index] != null ? _formatBytes(_sizes[_index]!) : '';

    return ColoredBox(
      color: Color.fromRGBO(0, 0, 0, bgAlpha),
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              onVerticalDragUpdate: _isZoomed
                  ? null
                  : (details) {
                      setState(() {
                        _dragDy = math.max(-60, _dragDy + details.delta.dy);
                      });
                    },
              onVerticalDragEnd: _isZoomed
                  ? null
                  : (details) {
                      final velocity = details.velocity.pixelsPerSecond.dy;
                      if (_dragDy > 110 || velocity > 700) {
                        Navigator.of(context).maybePop();
                      } else {
                        setState(() => _dragDy = 0);
                      }
                    },
              onVerticalDragCancel: () => setState(() => _dragDy = 0),
              child: Transform.translate(
                offset: Offset(0, _dragDy),
                child: Transform.scale(
                  scale: scale,
                  child: PageView.builder(
                    controller: _pageController,
                    physics: _isZoomed
                        ? const NeverScrollableScrollPhysics()
                        : null,
                    itemCount: widget.urls.length,
                    onPageChanged: (i) {
                      _transform.value = Matrix4.identity();
                      setState(() {
                        _index = i;
                        _isZoomed = false;
                        _dragDy = 0;
                      });
                    },
                    itemBuilder: (context, i) {
                      final url = widget.urls[i];
                      return GestureDetector(
                        onLongPress: _showActions,
                        onDoubleTapDown: (d) =>
                            _doubleTapPosition = d.localPosition,
                        onDoubleTap: _handleDoubleTap,
                        child: InteractiveViewer(
                          transformationController:
                              i == _index ? _transform : null,
                          minScale: 1.0,
                          maxScale: 4.0,
                          child: Center(
                            child: Hero(
                              tag: 'img:$url',
                              child: Image(
                                image: BifuNetworkImage(
                                  url,
                                  headers: zhihuImageHeaders,
                                ),
                                fit: BoxFit.contain,
                                loadingBuilder: (context, child, progress) {
                                  if (progress == null) return child;
                                  final expected =
                                      progress.expectedTotalBytes;
                                  final loaded = progress.cumulativeBytesLoaded;
                                  final ratio = expected != null && expected > 0
                                      ? (loaded / expected).clamp(0.0, 1.0)
                                      : null;
                                  if (expected != null &&
                                      expected > 0 &&
                                      _sizes[i] != expected) {
                                    WidgetsBinding.instance
                                        .addPostFrameCallback((_) {
                                          if (mounted) {
                                            setState(
                                              () => _sizes[i] = expected,
                                            );
                                          }
                                        });
                                  }
                                  return Center(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const ActivityIndicator(
                                          size: 26,
                                          color: Color(0xFFFFFFFF),
                                        ),
                                        if (ratio != null) ...[
                                          const SizedBox(height: 10),
                                          Text(
                                            '${(ratio * 100).round()}%  ${_formatBytes(loaded)} / ${_formatBytes(expected!)}',
                                            style: const TextStyle(
                                              color: Color(0xCCFFFFFF),
                                              fontSize: 12.5,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  );
                                },
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 8,
            right: 8,
            top: top + 6,
            child: Opacity(
              opacity: (1.0 - dismissProgress * 1.4).clamp(0.0, 1.0),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    tooltip: '返回',
                    icon: const GlyphIcon(
                      Glyphs.chevronBack,
                      size: 24,
                      color: Color(0xFFFFFFFF),
                    ),
                  ),
                  const Spacer(),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${_index + 1} / ${widget.urls.length}',
                        style: const TextStyle(
                          color: Color(0xFFFFFFFF),
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (sizeText.isNotEmpty)
                        Text(
                          sizeText,
                          style: const TextStyle(
                            color: Color(0xB3FFFFFF),
                            fontSize: 11,
                          ),
                        ),
                    ],
                  ),
                  const Spacer(),
                  IconButton(
                    onPressed: _sharing ? null : _shareCurrent,
                    tooltip: '分享图片',
                    icon: _sharing
                        ? const ActivityIndicator(
                            size: 18,
                            color: Color(0xFFFFFFFF),
                          )
                        : const GlyphIcon(
                            BifuGlyphs.share,
                            size: 20,
                            color: Color(0xFFFFFFFF),
                          ),
                  ),
                  IconButton(
                    onPressed: (_saving || _batchSaving) ? null : _saveCurrent,
                    tooltip: '保存图片',
                    icon: _saving
                        ? const ActivityIndicator(
                            size: 18,
                            color: Color(0xFFFFFFFF),
                          )
                        : const GlyphIcon(
                            BifuGlyphs.download,
                            size: 21,
                            color: Color(0xFFFFFFFF),
                          ),
                  ),
                ],
              ),
            ),
          ),
          if (widget.urls.length > 1)
            Positioned(
              right: 16,
              bottom: bottom + 18,
              child: Opacity(
                opacity: (1.0 - dismissProgress * 1.4).clamp(0.0, 1.0),
                child: BifuTapSurface(
                  pill: true,
                  fill: const Color(0x99000000),
                  onPressed: _batchSaving ? null : _saveAll,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_batchSaving) ...[
                          const ActivityIndicator(
                            size: 14,
                            color: Color(0xFFFFFFFF),
                          ),
                          const SizedBox(width: 6),
                        ],
                        Text(
                          _batchSaving
                              ? '保存中 $_batchDone/$_batchTotal'
                              : '保存全部',
                          style: const TextStyle(
                            color: Color(0xFFFFFFFF),
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
