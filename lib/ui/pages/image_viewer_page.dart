import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../data/image_disk_cache.dart';
import '../../data/native_channels.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';
import '../widgets/remote_image.dart';

/// 多图画廊：双指缩放、滑动翻页、长按或顶栏无水印保存到系统相册。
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

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _saveCurrent() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final url = widget.urls[_index];
      final bytes = await ImageDiskCache.load(url, headers: zhihuImageHeaders);
      if (bytes.isEmpty) throw StateError('下载图片失败');
      final ext = url.toLowerCase().contains('.png')
          ? 'png'
          : url.toLowerCase().contains('.gif')
          ? 'gif'
          : url.toLowerCase().contains('.webp')
          ? 'webp'
          : 'jpg';
      await NativeChannels.saveImageToGallery(
        Uint8List.fromList(bytes),
        name: 'bifu_${DateTime.now().millisecondsSinceEpoch}.$ext',
      );
      if (mounted) showBifuToast(context, '无水印原图已保存到相册');
    } on Object catch (e) {
      if (mounted) showBifuToast(context, '保存失败：$e', level: BannerLevel.error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _showActions() async {
    final choice = await showBifuChoices<String>(
      context,
      title: '图片操作',
      choices: const [
        BifuChoice(value: 'save', label: '保存无水印原图到相册'),
        BifuChoice(value: 'copy', label: '复制图片链接'),
      ],
    );
    if (!mounted || choice == null) return;
    if (choice == 'save') {
      await _saveCurrent();
    } else if (choice == 'copy') {
      await Clipboard.setData(ClipboardData(text: widget.urls[_index]));
      if (mounted) showBifuToast(context, '已复制图片链接');
    }
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    return ColoredBox(
      color: const Color(0xFF000000),
      child: Stack(
        children: [
          Positioned.fill(
            child: PageView.builder(
              controller: _pageController,
              itemCount: widget.urls.length,
              onPageChanged: (i) => setState(() => _index = i),
              itemBuilder: (context, i) {
                final url = widget.urls[i];
                return GestureDetector(
                  onLongPress: _showActions,
                  child: InteractiveViewer(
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
                            return const Center(
                              child: ActivityIndicator(size: 26),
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
          Positioned(
            left: 8,
            right: 8,
            top: top + 6,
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
                Text(
                  '${_index + 1} / ${widget.urls.length}',
                  style: const TextStyle(
                    color: Color(0xFFFFFFFF),
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                IconButton(
                  onPressed: _saving ? null : _saveCurrent,
                  tooltip: '保存图片',
                  icon: _saving
                      ? const ActivityIndicator(size: 18)
                      : const GlyphIcon(
                          BifuGlyphs.download,
                          size: 21,
                          color: Color(0xFFFFFFFF),
                        ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
