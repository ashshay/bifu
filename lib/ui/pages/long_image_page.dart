import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../core/html_ast.dart';
import '../../core/latex_text.dart';
import '../../core/zhihu_emojis.dart';
import '../../data/image_disk_cache.dart';
import '../../data/models.dart';
import '../../data/native_channels.dart';
import '../../data/png_stream_encoder.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';
import '../widgets/qr_code_view.dart';
import '../widgets/remote_image.dart';

enum _PosterTheme {
  paper('纸白'),
  theme('跟随'),
  dark('深色');

  const _PosterTheme(this.label);

  final String label;
}

enum _PosterMediaLayout {
  stacked('竖排'),
  grid('九宫格');

  const _PosterMediaLayout(this.label);

  final String label;
}

/// 知乎回答 / 文章 / 想法 / 日报「生成长图」海报预览与保存页（参照 Hobo 架构）：
/// - 问题标题 + 作者头部（头像 / 昵称 / 认证 / 简介）+ 完整富文本 AST 正文（无截断滚动）
///   + 原比例配图（附图支持竖排 / 九宫格切换）+ 元信息 + 互动统计 + 原文矢量二维码；
/// - 导出按固定 1080px 宽分条带流式编码 PNG（峰值内存仅与单条带有关），超长回答依然字迹锐利；
/// - 支持纸白 / 跟随 / 深色三套配色，一键保存至相册或调起系统分享。
class LongImagePage extends StatefulWidget {
  const LongImagePage({
    super.key,
    required this.detail,
    this.parsed,
  });

  final ZhihuContentDetail detail;
  final ParsedRichContent? parsed;

  /// 导出目标宽度（像素）：固定 1080，与主流手机长图一致。
  static const int exportTargetWidth = 1080;

  /// 每条导出条带的像素高度。一次只栅格化这么高的一块，超长回答也不爆显存/内存。
  static const int exportBandPixelHeight = 2048;

  /// 导出倍率只按宽度计算，不再因为海报过长而整体降采样。
  static double exportPixelRatioFor(Size logicalSize) {
    if (logicalSize.isEmpty) return 1.0;
    return (exportTargetWidth / logicalSize.width).clamp(1.0, 4.0);
  }

  /// 将逻辑尺寸为 [logicalSize] 的海报切成 [bandPixelHeight] 高的条带。
  static List<({double top, double bottom, int pixelRows})> exportBandsFor(
    Size logicalSize,
    double pixelRatio, {
    int bandPixelHeight = exportBandPixelHeight,
  }) {
    if (logicalSize.isEmpty ||
        pixelRatio <= 0 ||
        bandPixelHeight <= 0 ||
        !logicalSize.width.isFinite ||
        !logicalSize.height.isFinite) {
      return const [];
    }
    final totalRows = (logicalSize.height * pixelRatio).ceil();
    final bands = <({double top, double bottom, int pixelRows})>[];
    for (var top = 0; top < totalRows; top += bandPixelHeight) {
      final bottom = math.min(totalRows, top + bandPixelHeight);
      final isLast = bottom >= totalRows;
      bands.add((
        top: top / pixelRatio,
        bottom: isLast ? logicalSize.height : bottom / pixelRatio,
        pixelRows: bottom - top,
      ));
    }
    return bands;
  }

  @override
  State<LongImagePage> createState() => _LongImagePageState();
}

class _LongImagePageState extends State<LongImagePage> {
  final GlobalKey _captureKey = GlobalKey();
  late final ParsedRichContent _parsed =
      widget.parsed ?? parseZhihuHtml(widget.detail.contentHtml);

  _PosterTheme _theme = _PosterTheme.paper;
  _PosterMediaLayout _mediaLayout = _PosterMediaLayout.stacked;
  bool _showQr = true;
  bool _showStats = true;
  bool _showHeadline = true;
  bool _saving = false;
  bool _sharing = false;
  bool _preparingImages = false;
  double _renderProgress = 0;

  String get _shareUrl {
    final raw = widget.detail.shareUrl.trim();
    if (raw.isNotEmpty) return raw;
    return switch (widget.detail.type) {
      ZhihuItemType.answer when widget.detail.questionId > 0 =>
        'https://www.zhihu.com/question/${widget.detail.questionId}/answer/${widget.detail.id}',
      ZhihuItemType.article => 'https://zhuanlan.zhihu.com/p/${widget.detail.id}',
      ZhihuItemType.pin => 'https://www.zhihu.com/pin/${widget.detail.id}',
      ZhihuItemType.question =>
        'https://www.zhihu.com/question/${widget.detail.id}',
      _ => '',
    };
  }

  Set<String> _collectImageUrls() {
    final urls = <String>{};
    void addUrl(String raw) {
      final normalized = normalizeZhihuImageUrl(raw.trim());
      if (normalized.isNotEmpty &&
          (normalized.startsWith('http://') ||
              normalized.startsWith('https://'))) {
        urls.add(normalized);
      }
    }

    if (widget.detail.author.avatarUrl.isNotEmpty) {
      addUrl(widget.detail.author.avatarUrl);
    }
    for (final block in _parsed.blocks) {
      if (block is ImageBlock) {
        addUrl(block.originalUrl.isNotEmpty ? block.originalUrl : block.url);
      } else if (block is VideoBlock && block.coverUrl.isNotEmpty) {
        addUrl(block.coverUrl);
      }
    }
    for (final img in widget.detail.images) {
      addUrl(img);
    }
    return urls;
  }

  Future<void> _precachePosterImages() async {
    final urls = _collectImageUrls();
    if (urls.isEmpty || !mounted) return;
    setState(() => _preparingImages = true);
    try {
      await Future.wait([
        for (final url in urls)
          precacheImage(
            BifuNetworkImage(url, headers: zhihuImageHeaders),
            context,
          ).timeout(const Duration(seconds: 12)).catchError((_) {}),
      ]);
    } finally {
      if (mounted) setState(() => _preparingImages = false);
    }
  }

  Future<Uint8List> _renderPosterBytes({
    void Function(double progress)? onProgress,
  }) async {
    await _precachePosterImages();
    await WidgetsBinding.instance.endOfFrame;
    final boundary =
        _captureKey.currentContext?.findRenderObject()
            as _RenderPosterCaptureBoundary?;
    if (boundary == null) {
      throw Exception('长图渲染节点未就绪，请稍后再试');
    }
    final size = boundary.size;
    final ratio = LongImagePage.exportPixelRatioFor(size);
    final widthPx = (size.width * ratio).ceil();
    final bands = LongImagePage.exportBandsFor(size, ratio);
    if (bands.isEmpty) throw Exception('海报尺寸异常，无法生成长图');
    final totalRows = bands.fold<int>(0, (sum, band) => sum + band.pixelRows);
    final encoder = PngStreamEncoder(width: widthPx, height: totalRows);
    for (var i = 0; i < bands.length; i++) {
      if (!mounted) throw StateError('页面已关闭，已取消生成长图');
      final band = bands[i];
      final image = await boundary.capture(
        Rect.fromLTRB(0, band.top, size.width, band.bottom),
        pixelRatio: ratio,
      );
      try {
        if (image.width != widthPx) {
          throw Exception('长图分块宽度异常：${image.width} ≠ $widthPx');
        }
        final data = await image.toByteData(
          format: ui.ImageByteFormat.rawStraightRgba,
        );
        if (data == null) throw Exception('读取长图像素失败');
        encoder.addRgbaRows(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          rowCount: band.pixelRows,
        );
      } finally {
        image.dispose();
      }
      onProgress?.call((i + 1) / bands.length);
      await Future<void>.delayed(Duration.zero);
    }
    return encoder.finish();
  }

  Future<void> _save() async {
    if (_saving || _sharing) return;
    setState(() {
      _saving = true;
      _renderProgress = 0;
    });
    try {
      final bytes = await _renderPosterBytes(onProgress: _setRenderProgress);
      await NativeChannels.saveImageToGallery(
        bytes,
        name:
            'bifu_${widget.detail.type.name}_${widget.detail.id}_${DateTime.now().millisecondsSinceEpoch}.png',
      );
      if (!mounted) return;
      showBifuToast(context, '长图已保存到相册');
    } on Object catch (e) {
      if (!mounted) return;
      showBifuToast(
        context,
        '生成长图失败：${cleanError(e)}',
        level: BannerLevel.error,
      );
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          _preparingImages = false;
          _renderProgress = 0;
        });
      }
    }
  }

  Future<void> _share() async {
    if (_saving || _sharing) return;
    setState(() {
      _sharing = true;
      _renderProgress = 0;
    });
    try {
      final bytes = await _renderPosterBytes(onProgress: _setRenderProgress);
      final ok = await NativeChannels.shareImage(
        bytes,
        name: 'bifu_${widget.detail.type.name}_${widget.detail.id}.png',
      );
      if (!mounted) return;
      if (!ok) {
        showBifuToast(context, '当前环境无法调起系统分享', level: BannerLevel.warning);
      }
    } on Object catch (e) {
      if (!mounted) return;
      showBifuToast(
        context,
        '分享长图失败：${cleanError(e)}',
        level: BannerLevel.error,
      );
    } finally {
      if (mounted) {
        setState(() {
          _sharing = false;
          _preparingImages = false;
          _renderProgress = 0;
        });
      }
    }
  }

  void _setRenderProgress(double value) {
    if (!mounted) return;
    final next = value.clamp(0.0, 1.0);
    if ((next - _renderProgress).abs() < 0.001) return;
    setState(() => _renderProgress = next);
  }

  Future<void> _copyLink() async {
    final url = _shareUrl;
    if (url.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: url));
    if (mounted) showBifuToast(context, '原文链接已复制');
  }

  _PosterPalette _palette(BuildContext context) {
    final scheme = context.colorScheme;
    final isM3 = context.isM3;
    return switch (_theme) {
      _PosterTheme.paper => const _PosterPalette(
        bg: Color(0xFFFFFFFF),
        card: Color(0xFFF4F6F9),
        text: Color(0xFF1A1C1E),
        muted: Color(0xFF667085),
        accent: Color(0xFF0066FF),
        divider: Color(0xFFE6E8EC),
        qrFg: Color(0xFF111111),
        qrBg: Color(0xFFFFFFFF),
      ),
      _PosterTheme.dark => _PosterPalette(
        bg: const Color(0xFF121417),
        card: const Color(0xFF1D2025),
        text: const Color(0xFFF2F4F7),
        muted: const Color(0xFF98A2B3),
        accent: scheme.primary,
        divider: const Color(0xFF2B3038),
        qrFg: const Color(0xFF111111),
        qrBg: const Color(0xFFFFFFFF),
      ),
      _PosterTheme.theme => _PosterPalette(
        bg: SurfaceLevel.page.colorOf(scheme, m3: isM3).withValues(alpha: 1.0),
        card: SurfaceLevel.card.colorOf(scheme, m3: isM3).withValues(alpha: 1.0),
        text: scheme.onSurface,
        muted: scheme.onSurfaceVariant,
        accent: scheme.primary,
        divider: scheme.outlineVariant.withValues(alpha: 0.45),
        qrFg: const Color(0xFF111111),
        qrBg: const Color(0xFFFFFFFF),
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final palette = _palette(context);
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final busy = _saving || _sharing;
    final busyLabel = _preparingImages
        ? '准备图片…'
        : (_renderProgress > 0
              ? '正在生成 ${(_renderProgress * 100).round()}%'
              : '正在保存…');
    final hasMultipleExtraImages = widget.detail.images.length >= 2;
    final hasStats = widget.detail.type != ZhihuItemType.daily;
    final hasHeadline = widget.detail.author.headline.trim().isNotEmpty;
    final shareUrl = _shareUrl;

    return BifuPage(
      title: '生成长图',
      leading: const BifuBackButton(),
      actions: [
        if (shareUrl.isNotEmpty)
          IconButton(
            tooltip: '复制链接',
            onPressed: _copyLink,
            icon: const GlyphIcon(BifuGlyphs.link, size: 19),
          ),
        IconButton(
          tooltip: '分享长图',
          onPressed: () => unawaited(_share()),
          icon: _sharing
              ? const ActivityIndicator(size: 16)
              : const GlyphIcon(BifuGlyphs.share, size: 19),
        ),
        IconButton(
          tooltip: '保存长图',
          onPressed: () => unawaited(_save()),
          icon: _saving
              ? const ActivityIndicator(size: 16)
              : const GlyphIcon(BifuGlyphs.download, size: 20),
        ),
      ],
      body: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                16,
                pageTopInset(context),
                16,
                18,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x22000000),
                          blurRadius: 18,
                          offset: Offset(0, 6),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: _PosterCaptureBoundary(
                        key: _captureKey,
                        child: _PosterCanvas(
                          detail: widget.detail,
                          parsed: _parsed,
                          url: shareUrl,
                          mediaLayout: _mediaLayout,
                          showQr: _showQr,
                          showStats: _showStats && hasStats,
                          showHeadline: _showHeadline,
                          palette: palette,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          // 底部定制条：位于截图边界之外，不会画进保存的长图里。
          Container(
            color: SurfaceLevel.card
                .colorOf(scheme, m3: context.isM3)
                .withValues(alpha: 1.0),
            padding: EdgeInsets.fromLTRB(16, 10, 16, bottomPad + 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      flex: hasMultipleExtraImages ? 10 : 1,
                      child: BifuSegmentedControl<_PosterTheme>(
                        value: _theme,
                        onChanged: (v) => setState(() => _theme = v),
                        segments: [
                          for (final t in _PosterTheme.values) (t, t.label),
                        ],
                      ),
                    ),
                    if (hasMultipleExtraImages) ...[
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 11,
                        child: BifuSegmentedControl<_PosterMediaLayout>(
                          value: _mediaLayout,
                          onChanged: (v) => setState(() => _mediaLayout = v),
                          segments: [
                            for (final m in _PosterMediaLayout.values)
                              (m, m.label),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          if (shareUrl.isNotEmpty)
                            _OptionChip(
                              label: '二维码',
                              selected: _showQr,
                              onTap: () => setState(() => _showQr = !_showQr),
                            ),
                          if (hasStats)
                            _OptionChip(
                              label: '互动数据',
                              selected: _showStats,
                              onTap: () =>
                                  setState(() => _showStats = !_showStats),
                            ),
                          if (hasHeadline)
                            _OptionChip(
                              label: '简介',
                              selected: _showHeadline,
                              onTap: () => setState(
                                () => _showHeadline = !_showHeadline,
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    PressSurface(
                      fill: scheme.primary,
                      shape: AppShape.full,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 10,
                      ),
                      onPressed: () => unawaited(_save()),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_saving || _sharing) ...[
                            ActivityIndicator(
                              size: 14,
                              color: scheme.onPrimary,
                            ),
                            const SizedBox(width: 6),
                          ] else ...[
                            GlyphIcon(
                              BifuGlyphs.download,
                              size: 15,
                              color: scheme.onPrimary,
                            ),
                            const SizedBox(width: 6),
                          ],
                          Text(
                            busy ? busyLabel : '保存长图',
                            style: AppTextStyle.footnote
                                .of(context, emphasized: true)
                                .copyWith(color: scheme.onPrimary),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

@immutable
class _PosterPalette {
  const _PosterPalette({
    required this.bg,
    required this.card,
    required this.text,
    required this.muted,
    required this.accent,
    required this.divider,
    required this.qrFg,
    required this.qrBg,
  });

  final Color bg;
  final Color card;
  final Color text;
  final Color muted;
  final Color accent;
  final Color divider;
  final Color qrFg;
  final Color qrBg;
}

class _PosterCanvas extends StatelessWidget {
  const _PosterCanvas({
    required this.detail,
    required this.parsed,
    required this.url,
    required this.mediaLayout,
    required this.showQr,
    required this.showStats,
    required this.showHeadline,
    required this.palette,
  });

  final ZhihuContentDetail detail;
  final ParsedRichContent parsed;
  final String url;
  final _PosterMediaLayout mediaLayout;
  final bool showQr;
  final bool showStats;
  final bool showHeadline;
  final _PosterPalette palette;

  String get _typeBadge => switch (detail.type) {
    ZhihuItemType.answer => '知乎回答',
    ZhihuItemType.article => '知乎专栏',
    ZhihuItemType.pin => '知乎想法',
    ZhihuItemType.daily => '知乎日报',
    ZhihuItemType.question => '知乎问题',
    _ => '知乎内容',
  };

  @override
  Widget build(BuildContext context) {
    final author = detail.author;
    final showTitle =
        detail.type != ZhihuItemType.pin && detail.title.trim().isNotEmpty;
    // 长图里统一用准确时间，不出现「刚刚 / N分钟前」这类相对表述。
    final timeText = formatZhihuTimeFull(
      detail.updatedTime > 0 ? detail.updatedTime : detail.createdTime,
    );
    final meta = joinMeta([
      if (timeText.isNotEmpty)
        detail.updatedTime > 0 ? '编辑于 $timeText' : '发布于 $timeText',
      detail.ipInfo,
    ]);
    final avatarUrl = normalizeZhihuImageUrl(author.avatarUrl);

    return ColoredBox(
      color: palette.bg,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 22, 22, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // 顶部品牌眉标。
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: palette.accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    _typeBadge,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: palette.accent,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ),
                const Spacer(),
                Text(
                  'Bifu',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                    color: palette.muted.withValues(alpha: 0.72),
                    decoration: TextDecoration.none,
                  ),
                ),
              ],
            ),
            // 问题 / 文章标题（想法不显示标题）。
            if (showTitle) ...[
              const SizedBox(height: 14),
              Text(
                detail.title.trim(),
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  height: 1.38,
                  color: palette.text,
                  decoration: TextDecoration.none,
                ),
              ),
              const SizedBox(height: 14),
              Container(height: 0.8, color: palette.divider),
            ],
            const SizedBox(height: 14),
            // 作者信息头部。
            Row(
              children: [
                if (avatarUrl.isNotEmpty)
                  ClipOval(
                    child: Image(
                      image: BifuNetworkImage(
                        avatarUrl,
                        headers: zhihuImageHeaders,
                      ),
                      width: 40,
                      height: 40,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => Container(
                        width: 40,
                        height: 40,
                        color: palette.card,
                      ),
                    ),
                  )
                else
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: palette.card,
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: GlyphIcon(
                      BifuGlyphs.person,
                      size: 20,
                      color: palette.muted,
                    ),
                  ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              author.name.isNotEmpty ? author.name : '知乎用户',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: palette.text,
                                decoration: TextDecoration.none,
                              ),
                            ),
                          ),
                          if (author.badgeText.trim().isNotEmpty) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1.5,
                              ),
                              decoration: BoxDecoration(
                                color: palette.accent.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                author.badgeText.trim(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                  color: palette.accent,
                                  decoration: TextDecoration.none,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (showHeadline && author.headline.trim().isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          author.headline.trim(),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.35,
                            color: palette.muted,
                            decoration: TextDecoration.none,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            // 完整展开 AST 正文（静态海报专用渲染，代码块与表格不发生横向滚动截断）。
            if (parsed.blocks.isNotEmpty)
              _PosterRichContent(blocks: parsed.blocks, palette: palette),
            // 额外附图（如知乎想法多图）。
            if (detail.images.isNotEmpty) ...[
              const SizedBox(height: 14),
              _PosterExtraImages(
                urls: detail.images,
                layout: mediaLayout,
                palette: palette,
              ),
            ],
            // 编辑/发布时间与 IP 属地。
            if (meta.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(
                meta,
                style: TextStyle(
                  fontSize: 12,
                  color: palette.muted,
                  decoration: TextDecoration.none,
                ),
              ),
            ],
            // 分割线 + 互动数据 + 二维码页脚。
            const SizedBox(height: 18),
            Container(height: 0.8, color: palette.divider),
            const SizedBox(height: 14),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (showStats) ...[
                        Text(
                          '赞同 ${formatCount(detail.voteupCount)} · '
                          '评论 ${formatCount(detail.commentCount)}'
                          '${detail.thanksCount > 0 ? ' · 喜欢 ${formatCount(detail.thanksCount)}' : ''}',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: palette.text.withValues(alpha: 0.85),
                            decoration: TextDecoration.none,
                          ),
                        ),
                        const SizedBox(height: 6),
                      ],
                      Text(
                        showQr && url.isNotEmpty
                            ? '扫描右侧二维码查看原文'
                            : '由 Bifu 生成分享长图',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: palette.muted,
                          decoration: TextDecoration.none,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Bifu · 清爽知乎客户端',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: palette.accent.withValues(alpha: 0.92),
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ],
                  ),
                ),
                if (showQr && url.isNotEmpty) ...[
                  const SizedBox(width: 12),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: QrCodeView(
                      data: url,
                      size: 68,
                      foreground: palette.qrFg,
                      background: palette.qrBg,
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 静态海报专用的知乎富文本 AST 渲染器：
/// - 所有内容完整展开、不截断、不套横向滚动容器（避免截图丢掉右侧代码/表格）；
/// - 图片按原始比例宽幅呈现（无水印原图，与预加载地址一致）。
class _PosterRichContent extends StatelessWidget {
  const _PosterRichContent({required this.blocks, required this.palette});

  final List<ContentBlock> blocks;
  final _PosterPalette palette;

  @override
  Widget build(BuildContext context) {
    final baseStyle = TextStyle(
      fontSize: 15,
      height: 1.66,
      color: palette.text,
      decoration: TextDecoration.none,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < blocks.length; i++)
          Padding(
            padding: EdgeInsets.only(bottom: i == blocks.length - 1 ? 0 : 12),
            child: _buildBlock(blocks[i], baseStyle),
          ),
      ],
    );
  }

  Widget _buildBlock(ContentBlock block, TextStyle baseStyle) {
    return switch (block) {
      ParagraphBlock(:final inlines) => _buildInlineText(inlines, baseStyle),
      HeadingBlock(:final level, :final text) => Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(
          text,
          style: baseStyle.copyWith(
            fontSize: switch (level) {
              1 => 20,
              2 => 18,
              3 => 16.5,
              _ => 15.5,
            },
            fontWeight: FontWeight.w700,
            height: 1.38,
          ),
        ),
      ),
      QuoteBlock(:final inlines) => Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
        decoration: BoxDecoration(
          color: palette.card,
          borderRadius: BorderRadius.circular(8),
          border: Border(left: BorderSide(color: palette.accent, width: 3)),
        ),
        child: _buildInlineText(
          inlines,
          baseStyle.copyWith(color: palette.muted, fontSize: 14, height: 1.56),
        ),
      ),
      CodeBlock(:final code, :final language) => Container(
        width: double.infinity,
        decoration: BoxDecoration(
          color: palette.card,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: palette.divider, width: 0.6),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 7, 12, 4),
              child: Text(
                language.isEmpty ? 'CODE' : language.toUpperCase(),
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: palette.muted,
                  decoration: TextDecoration.none,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: Text(
                code,
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 12,
                  height: 1.48,
                  color: palette.text,
                  decoration: TextDecoration.none,
                ),
              ),
            ),
          ],
        ),
      ),
      ListBlock(:final ordered, :final items) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < items.length; i++)
            Padding(
              padding: EdgeInsets.only(bottom: i == items.length - 1 ? 0 : 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 22,
                    child: Text(
                      ordered ? '${i + 1}.' : '•',
                      style: baseStyle.copyWith(
                        color: palette.accent,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Expanded(child: _buildInlineText(items[i], baseStyle)),
                ],
              ),
            ),
        ],
      ),
      ImageBlock() => _buildImage(block),
      VideoBlock() => _buildVideoCover(block),
      LinkCardBlock(:final title, :final href) => Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: palette.card,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: palette.divider, width: 0.6),
        ),
        child: Row(
          children: [
            GlyphIcon(BifuGlyphs.link, size: 16, color: palette.accent),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: palette.text,
                      decoration: TextDecoration.none,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    href,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: palette.muted,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      MathBlock(:final tex) => Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: palette.card,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          latexToReadableText(tex),
          style: TextStyle(
            fontFamily: 'serif',
            fontSize: 14.5,
            fontStyle: FontStyle.italic,
            height: 1.45,
            color: palette.text,
            decoration: TextDecoration.none,
          ),
        ),
      ),
      DividerBlock() => Container(
        height: 0.8,
        margin: const EdgeInsets.symmetric(vertical: 4),
        color: palette.divider,
      ),
      TableBlock(:final rows) => _buildTable(rows),
    };
  }

  Widget _buildInlineText(List<InlineNode> inlines, TextStyle baseStyle) {
    final spans = <InlineSpan>[];
    for (final node in inlines) {
      switch (node) {
        case TextInline():
          final text = node.sup ? '[${node.text}]' : node.text;
          spans.add(
            TextSpan(
              text: text,
              style: baseStyle.copyWith(
                fontWeight: node.bold ? FontWeight.w700 : null,
                fontStyle: node.italic ? FontStyle.italic : null,
                fontFamily: node.code ? 'monospace' : null,
                fontSize: node.sup ? (baseStyle.fontSize ?? 15) * 0.78 : null,
                decoration: node.strike
                    ? TextDecoration.lineThrough
                    : TextDecoration.none,
                backgroundColor: node.code
                    ? palette.card
                    : (node.highlight
                          ? palette.accent.withValues(alpha: 0.14)
                          : null),
              ),
            ),
          );
        case LinkInline():
          spans.add(
            TextSpan(
              text: node.text,
              style: baseStyle.copyWith(
                color: palette.accent,
                fontWeight: node.bold ? FontWeight.w600 : null,
                fontStyle: node.italic ? FontStyle.italic : null,
                decoration: TextDecoration.underline,
                decorationColor: palette.accent.withValues(alpha: 0.45),
              ),
            ),
          );
        case MathInline(:final tex):
          spans.add(
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                margin: const EdgeInsets.symmetric(horizontal: 2),
                decoration: BoxDecoration(
                  color: palette.card,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  latexToReadableText(tex),
                  style: TextStyle(
                    fontFamily: 'serif',
                    fontStyle: FontStyle.italic,
                    fontSize: (baseStyle.fontSize ?? 15) * 0.92,
                    color: palette.text,
                    decoration: TextDecoration.none,
                  ),
                ),
              ),
            ),
          );
      }
    }
    return Text.rich(TextSpan(children: spans));
  }

  Widget _buildImage(ImageBlock img) {
    final targetUrl = normalizeZhihuImageUrl(
      img.originalUrl.isNotEmpty ? img.originalUrl : img.url,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image(
            image: BifuNetworkImage(targetUrl, headers: zhihuImageHeaders),
            fit: BoxFit.fitWidth,
            width: double.infinity,
            errorBuilder: (_, _, _) => Container(
              height: 110,
              color: palette.card,
              alignment: Alignment.center,
              child: Text(
                '图片加载失败',
                style: TextStyle(
                  fontSize: 12,
                  color: palette.muted,
                  decoration: TextDecoration.none,
                ),
              ),
            ),
          ),
        ),
        if (img.caption.trim().isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            img.caption.trim(),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              color: palette.muted,
              decoration: TextDecoration.none,
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildVideoCover(VideoBlock video) {
    final cover = normalizeZhihuImageUrl(video.coverUrl);
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: AspectRatio(
        aspectRatio: 16 / 9,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (cover.isNotEmpty)
              Image(
                image: BifuNetworkImage(cover, headers: zhihuImageHeaders),
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => ColoredBox(color: palette.card),
              )
            else
              ColoredBox(color: palette.card),
            const ColoredBox(color: Color(0x38000000)),
            Center(
              child: Container(
                width: 46,
                height: 46,
                decoration: const BoxDecoration(
                  color: Color(0x99000000),
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: const GlyphIcon(
                  BifuGlyphs.play,
                  size: 22,
                  color: Color(0xFFFFFFFF),
                ),
              ),
            ),
            if (video.title.trim().isNotEmpty)
              Positioned(
                left: 10,
                right: 10,
                bottom: 8,
                child: Text(
                  video.title.trim(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: Color(0xFFFFFFFF),
                    decoration: TextDecoration.none,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildTable(List<List<String>> rows) {
    if (rows.isEmpty) return const SizedBox.shrink();
    final cols = rows.fold<int>(0, (max, r) => math.max(max, r.length));
    if (cols == 0) return const SizedBox.shrink();
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: palette.divider, width: 0.7),
        borderRadius: BorderRadius.circular(8),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(7.3),
        child: Table(
          border: TableBorder(
            horizontalInside: BorderSide(color: palette.divider, width: 0.6),
            verticalInside: BorderSide(color: palette.divider, width: 0.6),
          ),
          children: [
            for (var r = 0; r < rows.length; r++)
              TableRow(
                decoration: r == 0 ? BoxDecoration(color: palette.card) : null,
                children: [
                  for (var c = 0; c < cols; c++)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 7,
                      ),
                      child: Text(
                        c < rows[r].length ? rows[r][c] : '',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: r == 0
                              ? FontWeight.w600
                              : FontWeight.w400,
                          height: 1.4,
                          color: palette.text,
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _PosterExtraImages extends StatelessWidget {
  const _PosterExtraImages({
    required this.urls,
    required this.layout,
    required this.palette,
  });

  final List<String> urls;
  final _PosterMediaLayout layout;
  final _PosterPalette palette;

  @override
  Widget build(BuildContext context) {
    final normalized = [
      for (final u in urls) normalizeZhihuImageUrl(u.trim()),
    ].where((u) => u.isNotEmpty).toList();
    if (normalized.isEmpty) return const SizedBox.shrink();
    if (layout == _PosterMediaLayout.stacked || normalized.length == 1) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < normalized.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image(
                image: BifuNetworkImage(
                  normalized[i],
                  headers: zhihuImageHeaders,
                ),
                fit: BoxFit.fitWidth,
                width: double.infinity,
                errorBuilder: (_, _, _) => Container(
                  height: 110,
                  color: palette.card,
                  alignment: Alignment.center,
                  child: Text(
                    '图片加载失败',
                    style: TextStyle(
                      fontSize: 12,
                      color: palette.muted,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      );
    }
    // 九宫格按行显式排版：Row + Expanded + AspectRatio(1)。
    //
    // 不用 GridView（哪怕 shrinkWrap）：滚动视口会参与海报高度测量，末行缺格
    // 用 SizedBox.expand() 时又会在无界高度 Column 里布局失败。这里每格都是
    // 严格正方形，末行空位用零尺寸占位保持列对齐，海报高度只由内容决定。
    final columns = normalized.length == 4 ? 2 : 3;
    final rows = <Widget>[];
    for (var start = 0; start < normalized.length; start += columns) {
      if (rows.isNotEmpty) rows.add(const SizedBox(height: 4));
      rows.add(
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var col = 0; col < columns; col++) ...[
              if (col > 0) const SizedBox(width: 4),
              Expanded(
                child: start + col < normalized.length
                    ? AspectRatio(
                        aspectRatio: 1,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: Image(
                            image: BifuNetworkImage(
                              normalized[start + col],
                              headers: zhihuImageHeaders,
                            ),
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) =>
                                ColoredBox(color: palette.card),
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: rows,
    );
  }
}

class _OptionChip extends StatelessWidget {
  const _OptionChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: ShapeDecoration(
          color: selected
              ? scheme.primary.withValues(alpha: 0.14)
              : scheme.surfaceContainerHighest.withValues(alpha: 0.55),
          shape: AppShape.full,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (selected) ...[
              GlyphIcon(Glyphs.check, size: 12, color: scheme.primary),
              const SizedBox(width: 3),
            ],
            Text(
              label,
              style: AppTextStyle.caption1.of(context).copyWith(
                fontSize: 12,
                color: selected ? scheme.primary : scheme.onSurfaceVariant,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 海报的 RepaintBoundary，额外暴露「只栅格化其中一条」的能力。
class _PosterCaptureBoundary extends SingleChildRenderObjectWidget {
  const _PosterCaptureBoundary({super.key, super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderPosterCaptureBoundary();
}

class _RenderPosterCaptureBoundary extends RenderRepaintBoundary {
  Future<ui.Image> capture(Rect bounds, {required double pixelRatio}) {
    final offsetLayer = layer! as OffsetLayer;
    return offsetLayer.toImage(bounds, pixelRatio: pixelRatio);
  }
}
