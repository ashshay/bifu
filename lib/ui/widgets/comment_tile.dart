import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../core/comment_tree.dart';
import '../../core/html_ast.dart';
import '../../core/zhihu_emojis.dart';
import '../../data/font_scale.dart';
import '../../data/models.dart';
import '../../data/settings.dart';
import '../font_tuning.dart';
import '../theme.dart';
import 'common.dart';
import 'glyphs.dart';
import 'image_origin.dart';
import 'press_scale.dart';
import 'remote_image.dart';

/// 支持内联渲染知乎官方 `[吃瓜]` / `[捂脸]` 等表情的评论富文本组件。
class CommentRichText extends StatelessWidget {
  const CommentRichText({
    super.key,
    required this.text,
    required this.style,
    this.prefix,
    this.prefixStyle,
    this.prefixSpans = const [],
    this.emojiSize = 20,
    this.maxLines,
    this.overflow = TextOverflow.clip,
  });

  final String text;
  final TextStyle style;
  final String? prefix;
  final TextStyle? prefixStyle;
  final List<InlineSpan> prefixSpans;
  final double emojiSize;
  final int? maxLines;
  final TextOverflow overflow;

  @override
  Widget build(BuildContext context) {
    final segments = parseCommentTextSegments(text);
    final emojiCacheWidth = (emojiSize * MediaQuery.devicePixelRatioOf(context))
        .round()
        .clamp(32, 128);
    final spans = <InlineSpan>[
      ...prefixSpans,
      if (prefix != null && prefix!.isNotEmpty)
        TextSpan(text: prefix, style: prefixStyle ?? style),
    ];
    for (final seg in segments) {
      if (!seg.isEmoji) {
        spans.add(TextSpan(text: seg.text, style: style));
        continue;
      }
      final Widget img;
      if (seg.assetPath != null) {
        img = Image.asset(
          seg.assetPath!,
          width: emojiSize,
          height: emojiSize,
          cacheWidth: emojiCacheWidth,
          fit: BoxFit.contain,
          filterQuality: FilterQuality.medium,
          errorBuilder: (_, _, _) => Text(seg.text, style: style),
        );
      } else {
        img = Image.file(
          File(seg.filePath!),
          width: emojiSize,
          height: emojiSize,
          cacheWidth: emojiCacheWidth,
          fit: BoxFit.contain,
          filterQuality: FilterQuality.medium,
          errorBuilder: (_, _, _) => Text(seg.text, style: style),
        );
      }
      spans.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 1),
            child: img,
          ),
        ),
      );
    }

    return Text.rich(
      TextSpan(children: spans, style: style),
      maxLines: maxLines,
      overflow: overflow,
    );
  }
}

/// 多轨线程竖线色：固定中性灰 / 主题单色细线（浅/深/OLED 纯黑均清晰克制）。
Color threadRailColor(BuildContext context, {bool highlighted = false}) {
  final scheme = context.colorScheme;
  if (highlighted) {
    return scheme.primary.withValues(alpha: 0.68);
  }
  final dark = scheme.brightness == Brightness.dark;
  return scheme.outlineVariant.withValues(alpha: dark ? 0.72 : 0.88);
}

({String plain, List<ParsedCommentMedia> media, List<String> urls})
resolveCommentBody(ZhihuComment comment) {
  final parsed = comment.plainText.isNotEmpty || comment.media.isNotEmpty
      ? null
      : parseZhihuCommentHtml(comment.contentHtml);
  final plain = parsed?.text ?? comment.plainText;
  final media = comment.media.isNotEmpty
      ? comment.media
      : (parsed != null && parsed.media.isNotEmpty
            ? parsed.media
            : [
                for (final u in comment.imageUrls) ParsedCommentMedia(url: u),
              ]);
  final urls = [for (final m in media) m.url];
  return (plain: plain, media: media, urls: urls);
}

/// 评论可复制的纯文本：接口给了纯文本就用它，缺了再从 HTML 里解析一遍。
String commentPlainText(ZhihuComment comment) =>
    resolveCommentBody(comment).plain;

/// 融合样式没有卡片边框，锚点定位高亮改成给整行铺一层淡色底。
Widget _mergedHighlight(BuildContext context, bool highlighted, Widget child) {
  if (!highlighted) return child;
  final scheme = context.colorScheme;
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: ShapeDecoration(
      color: Color.alphaBlend(
        scheme.primary.withValues(
          alpha: scheme.brightness == Brightness.dark ? 0.14 : 0.08,
        ),
        context.surfaceLevel.colorOf(scheme),
      ),
      shape: AppShape.md,
    ),
    child: child,
  );
}

/// 懒分配动画控制器的点赞图标：静止滚动期间仅渲染轻量 [GlyphIcon]（零 AnimationController），
/// 仅在用户实际切换点赞态时才创建填充与弹出动画控制器。
class LazyLikeGlyph extends StatefulWidget {
  const LazyLikeGlyph({
    super.key,
    required this.glyph,
    required this.filled,
    required this.size,
    required this.color,
  });

  final Glyph glyph;
  final bool filled;
  final double size;
  final Color color;

  @override
  State<LazyLikeGlyph> createState() => _LazyLikeGlyphState();
}

class _LazyLikeGlyphState extends State<LazyLikeGlyph>
    with TickerProviderStateMixin {
  static const _fillDuration = Duration(milliseconds: 350);
  static const _popScale = 0.1;

  AnimationController? _controller;
  CurvedAnimation? _fill;
  AnimationController? _pop;
  Listenable? _animation;

  void _ensureControllers(bool initialFilled) {
    if (_controller != null) return;
    final ctrl = AnimationController(
      vsync: this,
      duration: _fillDuration,
      value: initialFilled ? 1 : 0,
    );
    final fill = CurvedAnimation(parent: ctrl, curve: Curves.easeInOutCubic);
    final pop = AnimationController(vsync: this, duration: _fillDuration);
    _controller = ctrl;
    _fill = fill;
    _pop = pop;
    _animation = Listenable.merge([fill, pop]);
  }

  @override
  void didUpdateWidget(covariant LazyLikeGlyph oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.filled == widget.filled) return;
    if (context.disableAnimations) {
      _controller?.value = widget.filled ? 1 : 0;
      return;
    }
    _ensureControllers(oldWidget.filled);
    if (widget.filled) {
      _controller!.forward();
      if (!_pop!.isAnimating) {
        _pop!.forward(from: 0);
      }
    } else {
      _controller!.reverse();
    }
  }

  @override
  void dispose() {
    _fill?.dispose();
    _controller?.dispose();
    _pop?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final anim = _animation;
    if (anim == null || context.disableAnimations) {
      return GlyphIcon(
        widget.glyph,
        size: widget.size,
        color: widget.color,
        fill: widget.filled ? 1 : 0,
      );
    }
    return AnimatedBuilder(
      animation: anim,
      builder: (context, _) {
        final pop = _pop!.isAnimating
            ? math.sin(math.pi * _pop!.value) * _popScale
            : 0.0;
        return Transform.scale(
          scale: 1 + pop,
          child: GlyphIcon(
            widget.glyph,
            size: widget.size,
            color: widget.color,
            fill: _fill!.value,
          ),
        );
      },
    );
  }
}

/// 卡片式一级评论组件（对标 TiebaFrosted `PostTile`：独立圆角卡片 + 嵌套楼中楼预览块 + 底部点赞/回复操作栏）。
class CommentTile extends StatelessWidget {
  const CommentTile({
    super.key,
    required this.comment,
    required this.onLike,
    required this.onReply,
    required this.onAuthorTap,
    this.onOpenChildren,
    this.onMoreTap,
    this.onImageTap,
    this.showChildrenPreview = true,
    this.isFloorOwner = false,
    this.highlighted = false,
    this.mergedStyle,
    this.threadedStyle,
    this.previewChildren,
    this.loadingPreview = false,
    this.onExpandPreview,
    this.isCommentBlocked,
  });

  final ZhihuComment comment;
  final VoidCallback onLike;
  final VoidCallback onReply;
  final VoidCallback onAuthorTap;
  final VoidCallback? onOpenChildren;
  final VoidCallback? onMoreTap;
  final void Function(List<String> urls, int index)? onImageTap;
  final bool showChildrenPreview;
  final bool isFloorOwner;
  final bool highlighted;

  /// 外层列表可将 `CommentStyle` 订阅提升到循环外并传入，缺省时窄订阅该字段。
  final bool? mergedStyle;

  /// 外层列表可将 `commentThreaded` 订阅提升到循环外并传入，缺省时窄订阅该字段。
  final bool? threadedStyle;

  /// 按需展开后的更多子回复列表（为空时使用 `comment.childComments` 内联预览）。
  final List<ZhihuComment>? previewChildren;
  final bool loadingPreview;
  final VoidCallback? onExpandPreview;
  final bool Function(ZhihuComment comment)? isCommentBlocked;

  @override
  Widget build(BuildContext context) {
    final merged =
        mergedStyle ??
        context.select<BifuSettings, bool>(
          (s) => s.commentStyle == CommentStyle.merged,
        );
    final threaded =
        threadedStyle ??
        context.select<BifuSettings, bool>((s) => s.commentThreaded);
    if (merged) {
      return _buildMerged(context, threaded: threaded);
    }
    return _buildCard(context, threaded: threaded);
  }

  Widget _buildCard(BuildContext context, {required bool threaded}) {
    final scheme = context.colorScheme;
    final body = resolveCommentBody(comment);
    final meta = joinMeta([
      formatZhihuTime(comment.createdTime),
      comment.ipInfo,
    ]);
    final likeColor = comment.liked ? scheme.primary : scheme.onSurfaceVariant;
    final hasChildren =
        showChildrenPreview &&
        (comment.childComments.isNotEmpty || comment.childCount > 0);
    final highlightFill = highlighted
        ? Color.alphaBlend(
            scheme.primary.withValues(
              alpha: scheme.brightness == Brightness.dark ? 0.14 : 0.08,
            ),
            context.surfaceLevel.next.colorOf(scheme),
          )
        : null;

    Widget card = BifuCard(
      fill: highlightFill,
      onLongPress: onMoreTap == null
          ? null
          : () {
              HapticFeedback.mediumImpact();
              onMoreTap!();
            },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              GestureDetector(
                onTap: onAuthorTap,
                child: Avatar(url: comment.author.avatarUrl, size: 36),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onAuthorTap,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              comment.author.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.tuneText(
                                AppTextStyle.subheadline,
                                FontCategory.author,
                                emphasized: true,
                                color: scheme.onSurface,
                              ),
                            ),
                          ),
                          if (comment.isAuthor) ...[
                            const SizedBox(width: 6),
                            const BifuTag(label: '作者'),
                          ],
                          if (isFloorOwner) ...[
                            const SizedBox(width: 6),
                            const BifuTag(label: '楼主'),
                          ],
                          if (comment.isTop) ...[
                            const SizedBox(width: 6),
                            BifuTag(label: '置顶', color: scheme.error),
                          ],
                          if (comment.replyToAuthor != null) ...[
                            const SizedBox(width: 5),
                            Flexible(
                              child: Text(
                                '▸ ${comment.replyToAuthor!.name}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTextStyle.caption1
                                    .of(context)
                                    .copyWith(color: scheme.onSurfaceVariant),
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (meta.isNotEmpty)
                        Text(
                          meta,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.caption1
                              .of(context)
                              .copyWith(color: scheme.onSurfaceVariant),
                        ),
                    ],
                  ),
                ),
              ),
              if (onMoreTap != null)
                IconButton(
                  onPressed: onMoreTap,
                  tooltip: '更多操作',
                  icon: GlyphIcon(
                    BifuGlyphs.more,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (body.plain.isNotEmpty || body.media.isEmpty)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onReply,
              child: CommentRichText(
                text: body.plain.isEmpty ? '[图片/表情]' : body.plain,
                style: context.tuneText(
                  AppTextStyle.subheadline,
                  FontCategory.comment,
                  height: 1.5,
                  color: scheme.onSurface,
                ),
                emojiSize: 20,
              ),
            ),
          if (body.media.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (var i = 0; i < body.media.length; i++)
                  CommentMediaThumb(
                    media: body.media[i],
                    onTap: onImageTap == null
                        ? null
                        : () => onImageTap!(body.urls, i),
                  ),
              ],
            ),
          ],
          // 楼中楼预览：线程模式去灰底框用迷你多轨细竖线；平铺模式对标 TiebaFrosted 使用柔和主题容器底色显示前 3 层。
          if (hasChildren) ...[
            const SizedBox(height: 10),
            if (threaded)
              ThreadedPreviewList(
                rootComment: comment,
                previewChildren: previewChildren,
                loadingMore: loadingPreview,
                onExpandMore: onExpandPreview,
                isCommentBlocked: isCommentBlocked,
                onTap: onOpenChildren,
              )
            else
              Builder(
                builder: (innerContext) => _buildFlatSubPostsBlock(innerContext),
              ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              PressScale(
                scale: 0.94,
                child: BifuTapSurface(
                  onPressed: onLike,
                  pill: true,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        LazyLikeGlyph(
                          glyph: BifuGlyphs.thumbUp,
                          filled: comment.liked,
                          size: 16,
                          color: likeColor,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          comment.voteCount > 0
                              ? formatCount(comment.voteCount)
                              : '赞',
                          style: AppTextStyle.footnote
                              .of(context, emphasized: comment.liked)
                              .copyWith(color: likeColor),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              PressScale(
                scale: 0.94,
                child: BifuTapSurface(
                  onPressed: onReply,
                  pill: true,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        GlyphIcon(
                          BifuGlyphs.comment,
                          size: 16,
                          color: scheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          comment.childCount > 0
                              ? formatCount(comment.childCount)
                              : '回复',
                          style: AppTextStyle.footnote
                              .of(context)
                              .copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
    if (highlighted) {
      card = DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: ShapeDecoration(
          shape: styleShape(
            context,
            context.isM3 ? M3Corner.md : AppCorner.lg,
            side: BorderSide(
              color: scheme.primary.withValues(alpha: 0.55),
              width: 1.4,
            ),
          ),
        ),
        child: card,
      );
    }
    return card;
  }

  /// 融合样式：没有卡片底，评论像官方客户端一样贴在页面底色上。
  ///
  /// 字号与卡片样式、回答页内联评论对齐（昵称与正文 15pt，时间/赞 12pt，
  /// 楼中楼横条 13pt），保持在长文正文（17pt）之下。
  Widget _buildMerged(BuildContext context, {required bool threaded}) {
    final scheme = context.colorScheme;
    final body = resolveCommentBody(comment);
    final meta = joinMeta([
      formatZhihuTime(comment.createdTime),
      comment.ipInfo,
    ]);
    final showChildren =
        showChildrenPreview &&
        (comment.childComments.isNotEmpty || comment.childCount > 0);

    return _mergedHighlight(
      context,
      highlighted,
      GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPress: onMoreTap == null
            ? null
            : () {
                HapticFeedback.mediumImpact();
                onMoreTap!();
              },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GestureDetector(
                onTap: onAuthorTap,
                child: Avatar(url: comment.author.avatarUrl, size: 36),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              Flexible(
                                child: GestureDetector(
                                  onTap: onAuthorTap,
                                  child: Text(
                                    comment.author.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: context.tuneText(
                                      AppTextStyle.subheadline,
                                      FontCategory.author,
                                      emphasized: true,
                                      color: scheme.onSurface,
                                    ),
                                  ),
                                ),
                              ),
                              if (comment.isAuthor) ...[
                                const SizedBox(width: 6),
                                const BifuTag(label: '作者'),
                              ],
                              if (isFloorOwner) ...[
                                const SizedBox(width: 6),
                                const BifuTag(label: '楼主'),
                              ],
                              if (comment.isTop) ...[
                                const SizedBox(width: 6),
                                BifuTag(label: '置顶', color: scheme.error),
                              ],
                            ],
                          ),
                        ),
                        if (onMoreTap != null) ...[
                          const SizedBox(width: 4),
                          IconButton(
                            onPressed: onMoreTap,
                            tooltip: '更多操作',
                            iconSize: 16,
                            padding: EdgeInsets.zero,
                            icon: GlyphIcon(
                              BifuGlyphs.more,
                              size: 16,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (comment.replyToAuthor != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        '▸ ${comment.replyToAuthor!.name}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.caption1
                            .of(context)
                            .copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                    const SizedBox(height: 5),
                    if (body.plain.isNotEmpty || body.media.isEmpty)
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: onReply,
                        child: CommentRichText(
                          text: body.plain.isEmpty ? '[图片/表情]' : body.plain,
                          style: context.tuneText(
                            AppTextStyle.subheadline,
                            FontCategory.comment,
                            height: 1.48,
                            color: scheme.onSurface,
                          ),
                          emojiSize: 20,
                        ),
                      ),
                    if (body.media.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (var i = 0; i < body.media.length; i++)
                            CommentMediaThumb(
                              media: body.media[i],
                              onTap: onImageTap == null
                                  ? null
                                  : () => onImageTap!(body.urls, i),
                            ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        if (meta.isNotEmpty)
                          Expanded(
                            child: Text(
                              meta,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyle.caption1
                                  .of(context)
                                  .copyWith(color: scheme.onSurfaceVariant),
                            ),
                          )
                        else
                          const Spacer(),
                        const SizedBox(width: 8),
                        _mergedAgree(context, scheme),
                      ],
                    ),
                    if (showChildren) ...[
                      const SizedBox(height: 8),
                      if (threaded)
                        ThreadedPreviewList(
                          rootComment: comment,
                          previewChildren: previewChildren,
                          loadingMore: loadingPreview,
                          onExpandMore: onExpandPreview,
                          isCommentBlocked: isCommentBlocked,
                          onTap: onOpenChildren,
                        )
                      else
                        _buildFlatSubPostsBlock(context),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 融合样式的点赞：文字在前、拇指在后，贴在同一行右端。
  Widget _mergedAgree(BuildContext context, ColorScheme scheme) {
    final color = comment.liked ? scheme.primary : scheme.onSurfaceVariant;
    return PressScale(
      scale: 0.94,
      child: BifuTapSurface(
        onPressed: onLike,
        pill: true,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '赞',
                style: AppTextStyle.caption1.of(context).copyWith(color: color),
              ),
              if (comment.voteCount > 0) ...[
                const SizedBox(width: 4),
                Text(
                  formatCount(comment.voteCount),
                  style: AppTextStyle.caption1
                      .of(context, emphasized: comment.liked)
                      .copyWith(color: color),
                ),
              ],
              const SizedBox(width: 4),
              LazyLikeGlyph(
                glyph: BifuGlyphs.thumbUp,
                filled: comment.liked,
                size: 16,
                color: color,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 原平铺模式的楼中楼预览块（卡片与融合样式共用）：
  /// 默认最多展示前 5 条，按需展开后展示更多；底部附「展开更多回复」/「查看全部 N 条回复」。
  Widget _buildFlatSubPostsBlock(BuildContext context) {
    final scheme = context.colorScheme;
    final isM3 = context.isM3;
    final blockLevel = context.surfaceLevel.next;
    final blockBg = monetSubPostSurface(scheme, blockLevel, isM3: isM3);
    final expanded = previewChildren != null && previewChildren!.isNotEmpty;
    final source = expanded ? previewChildren! : comment.childComments;
    final previewLimit = expanded ? 10 : 5;
    final previewList = source.take(previewLimit).toList();
    final total = comment.childCount > 0
        ? comment.childCount
        : source.length;
    final canExpandInline =
        !expanded && onExpandPreview != null && total > previewList.length;
    return BifuTapSurface(
      onPressed: onOpenChildren,
      radius: isM3 ? M3Corner.md : AppCorner.md,
      fill: blockBg,
      child: SurfaceScope(
        level: blockLevel,
        child: SizedBox(
          width: double.infinity,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < previewList.length; i++) ...[
                  if (i > 0) const SizedBox(height: 6),
                  _ChildPreviewLine(
                    child: previewList[i],
                    rootAuthor: comment.author,
                  ),
                ],
                if (total > previewList.length || previewList.isEmpty) ...[
                  if (previewList.isNotEmpty) const SizedBox(height: 6),
                  Row(
                    children: [
                      Text(
                        total > 0 ? '查看全部 $total 条回复' : '查看全部回复',
                        style: AppTextStyle.footnote
                            .of(context, emphasized: true)
                            .copyWith(color: scheme.primary),
                      ),
                      if (canExpandInline) ...[
                        const SizedBox(width: 12),
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: loadingPreview ? null : onExpandPreview,
                          child: Text(
                            loadingPreview ? '展开中…' : '展开更多回复',
                            style: AppTextStyle.footnote
                                .of(context, emphasized: true)
                                .copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 楼中楼详情页单条卡片式子回复组件（对标 TiebaFrosted `SubPostTile`）。
class SubCommentTile extends StatelessWidget {
  const SubCommentTile({
    super.key,
    required this.comment,
    required this.onLike,
    required this.onReply,
    required this.onAuthorTap,
    this.onMoreTap,
    this.onImageTap,
    this.isFloorOwner = false,
    this.replyToIsFloorOwner = false,
    this.highlighted = false,
    this.mergedStyle,
  });

  final ZhihuComment comment;
  final VoidCallback onLike;
  final VoidCallback onReply;
  final VoidCallback onAuthorTap;
  final VoidCallback? onMoreTap;
  final void Function(List<String> urls, int index)? onImageTap;
  final bool isFloorOwner;
  final bool replyToIsFloorOwner;
  final bool highlighted;
  final bool? mergedStyle;

  @override
  Widget build(BuildContext context) {
    final merged =
        mergedStyle ??
        context.select<BifuSettings, bool>(
          (s) => s.commentStyle == CommentStyle.merged,
        );
    if (merged) {
      return _buildMerged(context);
    }
    return _buildCard(context);
  }

  Widget _buildCard(BuildContext context) {
    final scheme = context.colorScheme;
    final body = resolveCommentBody(comment);
    final likeColor = comment.liked ? scheme.primary : scheme.onSurfaceVariant;
    final timeMeta = joinMeta([
      formatZhihuTime(comment.createdTime),
      comment.ipInfo,
    ]);
    final highlightFill = highlighted
        ? Color.alphaBlend(
            scheme.primary.withValues(
              alpha: scheme.brightness == Brightness.dark ? 0.14 : 0.08,
            ),
            context.surfaceLevel.next.colorOf(scheme),
          )
        : null;

    Widget card = BifuCard(
      fill: highlightFill,
      onPressed: onReply,
      onLongPress: onMoreTap == null
          ? null
          : () {
              HapticFeedback.mediumImpact();
              onMoreTap!();
            },
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            onTap: onAuthorTap,
            child: Avatar(url: comment.author.avatarUrl, size: 32),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: GestureDetector(
                        onTap: onAuthorTap,
                        child: Text(
                          comment.author.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.tuneText(
                            AppTextStyle.subheadline,
                            FontCategory.author,
                            emphasized: true,
                            color: scheme.onSurface,
                          ),
                        ),
                      ),
                    ),
                    if (comment.isAuthor) ...[
                      const SizedBox(width: 6),
                      const BifuTag(label: '作者'),
                    ],
                    if (isFloorOwner) ...[
                      const SizedBox(width: 6),
                      const BifuTag(label: '楼主'),
                    ],
                    if (comment.isTop) ...[
                      const SizedBox(width: 6),
                      BifuTag(label: '置顶', color: scheme.error),
                    ],
                    if (comment.replyToAuthor != null) ...[
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          replyToIsFloorOwner
                              ? '▸ ${comment.replyToAuthor!.name} [楼主]'
                              : '▸ ${comment.replyToAuthor!.name}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.caption1
                              .of(context)
                              .copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ),
                    ],
                  ],
                ),
                if (body.plain.isNotEmpty || body.media.isEmpty) ...[
                  const SizedBox(height: 6),
                  CommentRichText(
                    text: body.plain.isEmpty ? '[图片/表情]' : body.plain,
                    style: context.tuneText(
                      AppTextStyle.subheadline,
                      FontCategory.subcomment,
                      height: 1.48,
                      color: scheme.onSurface,
                    ),
                    emojiSize: 20,
                  ),
                ],
                if (body.media.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (var i = 0; i < body.media.length; i++)
                        CommentMediaThumb(
                          media: body.media[i],
                          onTap: onImageTap == null
                              ? null
                              : () => onImageTap!(body.urls, i),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        timeMeta,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.footnote
                            .of(context)
                            .copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ),
                    const SizedBox(width: 8),
                    PressScale(
                      scale: 0.94,
                      child: BifuTapSurface(
                        onPressed: onLike,
                        pill: true,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              LazyLikeGlyph(
                                glyph: BifuGlyphs.thumbUp,
                                filled: comment.liked,
                                size: 14,
                                color: likeColor,
                              ),
                              if (comment.voteCount > 0) ...[
                                const SizedBox(width: 4),
                                Text(
                                  formatCount(comment.voteCount),
                                  style: AppTextStyle.caption1
                                      .of(context, emphasized: comment.liked)
                                      .copyWith(color: likeColor),
                                ),
                              ],
                            ],
                          ),
                        ),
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
    if (highlighted) {
      card = DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: ShapeDecoration(
          shape: styleShape(
            context,
            context.isM3 ? M3Corner.md : AppCorner.lg,
            side: BorderSide(
              color: scheme.primary.withValues(alpha: 0.55),
              width: 1.4,
            ),
          ),
        ),
        child: card,
      );
    }
    return card;
  }

  /// 融合样式：与一级评论同一套排法，头像与字号小一号。
  Widget _buildMerged(BuildContext context) {
    final scheme = context.colorScheme;
    final body = resolveCommentBody(comment);
    final timeMeta = joinMeta([
      formatZhihuTime(comment.createdTime),
      comment.ipInfo,
    ]);
    final likeColor = comment.liked ? scheme.primary : scheme.onSurfaceVariant;

    return _mergedHighlight(
      context,
      highlighted,
      GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onReply,
        onLongPress: onMoreTap == null
            ? null
            : () {
                HapticFeedback.mediumImpact();
                onMoreTap!();
              },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GestureDetector(
              onTap: onAuthorTap,
              child: Avatar(url: comment.author.avatarUrl, size: 32),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: GestureDetector(
                          onTap: onAuthorTap,
                          child: Text(
                            comment.author.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.tuneText(
                              AppTextStyle.subheadline,
                              FontCategory.author,
                              emphasized: true,
                              color: scheme.onSurface,
                            ),
                          ),
                        ),
                      ),
                      if (comment.isAuthor) ...[
                        const SizedBox(width: 6),
                        const BifuTag(label: '作者'),
                      ],
                      if (isFloorOwner) ...[
                        const SizedBox(width: 6),
                        const BifuTag(label: '楼主'),
                      ],
                      if (comment.replyToAuthor != null) ...[
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            replyToIsFloorOwner
                                ? '▸ ${comment.replyToAuthor!.name} [楼主]'
                                : '▸ ${comment.replyToAuthor!.name}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyle.caption1
                                .of(context)
                                .copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 5),
                  if (body.plain.isNotEmpty || body.media.isEmpty)
                    CommentRichText(
                      text: body.plain.isEmpty ? '[图片/表情]' : body.plain,
                      style: context.tuneText(
                        AppTextStyle.subheadline,
                        FontCategory.subcomment,
                        height: 1.48,
                        color: scheme.onSurface,
                      ),
                      emojiSize: 20,
                    ),
                  if (body.media.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (var i = 0; i < body.media.length; i++)
                          CommentMediaThumb(
                            media: body.media[i],
                            onTap: onImageTap == null
                                ? null
                                : () => onImageTap!(body.urls, i),
                          ),
                      ],
                    ),
                  ],
                  if (timeMeta.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            timeMeta,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyle.caption1
                                .of(context)
                                .copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ),
                        const SizedBox(width: 8),
                        PressScale(
                          scale: 0.94,
                          child: BifuTapSurface(
                            onPressed: onLike,
                            pill: true,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '赞',
                                    style: AppTextStyle.caption1
                                        .of(context)
                                        .copyWith(color: likeColor),
                                  ),
                                  if (comment.voteCount > 0) ...[
                                    const SizedBox(width: 4),
                                    Text(
                                      formatCount(comment.voteCount),
                                      style: AppTextStyle.caption1
                                          .of(context, emphasized: comment.liked)
                                          .copyWith(color: likeColor),
                                    ),
                                  ],
                                  const SizedBox(width: 4),
                                  LazyLikeGlyph(
                                    glyph: BifuGlyphs.thumbUp,
                                    filled: comment.liked,
                                    size: 15,
                                    color: likeColor,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }
}

class _ChildPreviewLine extends StatelessWidget {
  const _ChildPreviewLine({required this.child, this.rootAuthor});

  final ZhihuComment child;
  final ZhihuAuthor? rootAuthor;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final body = child.plainText.isNotEmpty
        ? child.plainText
        : parseZhihuCommentHtml(child.contentHtml).text;
    final hasSticker = child.media.any((m) => m.isSticker);
    final hasMedia = child.media.isNotEmpty || child.imageUrls.isNotEmpty;
    final displayText = body.isNotEmpty
        ? (hasMedia ? '$body ${hasSticker ? '[表情]' : '[图片]'}' : body)
        : (hasSticker ? '[表情]' : '[图片]');
    final baseStyle = context.tuneText(
      AppTextStyle.subheadline,
      FontCategory.subcomment,
      height: 1.42,
      color: scheme.onSurface,
    );
    final emoSize = (baseStyle.fontSize ?? 15.0) * 1.2;
    final isFloorOwner =
        rootAuthor != null && child.author.isSameUser(rootAuthor!);
    final replyToIsFloorOwner =
        rootAuthor != null &&
        child.replyToAuthor != null &&
        child.replyToAuthor!.isSameUser(rootAuthor!);

    return CommentRichText(
      prefixSpans: [
        TextSpan(
          text: child.author.name,
          style: context.tuneText(
            AppTextStyle.subheadline,
            FontCategory.author,
            emphasized: true,
            height: 1.42,
            color: scheme.primary,
          ),
        ),
        if (child.isAuthor)
          TextSpan(
            text: ' [作者]',
            style: AppTextStyle.caption1
                .of(context, emphasized: true)
                .copyWith(color: scheme.primary),
          ),
        if (isFloorOwner)
          TextSpan(
            text: ' [楼主]',
            style: AppTextStyle.caption1
                .of(context, emphasized: true)
                .copyWith(color: scheme.primary),
          ),
        if (child.replyToAuthor != null)
          TextSpan(
            text: replyToIsFloorOwner
                ? ' 回复 ${child.replyToAuthor!.name} [楼主]'
                : ' 回复 ${child.replyToAuthor!.name}',
            style: baseStyle.copyWith(color: scheme.onSurfaceVariant),
          ),
        TextSpan(text: '：', style: baseStyle),
      ],
      text: displayText,
      style: baseStyle,
      emojiSize: emoSize,
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
    );
  }
}

/// 一级评论页线程模式迷你预览：去掉多余内嵌灰底框，以轻量细竖线缩进展示多层子回复父子关系，
/// 并在还有未展示回复时支持原地按需展开更多层。
class ThreadedPreviewList extends StatelessWidget {
  const ThreadedPreviewList({
    super.key,
    required this.rootComment,
    this.previewChildren,
    this.loadingMore = false,
    this.onExpandMore,
    this.isCommentBlocked,
    this.onTap,
  });

  final ZhihuComment rootComment;
  final List<ZhihuComment>? previewChildren;
  final bool loadingMore;
  final VoidCallback? onExpandMore;
  final bool Function(ZhihuComment comment)? isCommentBlocked;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final expanded = previewChildren != null && previewChildren!.isNotEmpty;
    final source = expanded ? previewChildren! : rootComment.childComments;
    final wide = MediaQuery.sizeOf(context).width >= 520;
    final rows = CommentTreeBuilder.buildPreviewThreadRows(
      previewComments: source,
      rootCommentId: rootComment.id,
      rootAuthor: rootComment.author,
      limit: expanded ? 12 : 6,
      maxDepth: wide ? 5 : 4,
      isBlocked: isCommentBlocked,
    );
    final total = rootComment.childCount > 0
        ? rootComment.childCount
        : source.length;
    final railColor = threadRailColor(context);
    final canExpandInline =
        !expanded && onExpandMore != null && total > rows.length;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < rows.length; i++)
            _PreviewThreadLine(
              row: rows[i],
              railColor: railColor,
              isLast: i == rows.length - 1 && total <= rows.length,
            ),
          if (total > rows.length || rows.isEmpty)
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: 10,
                    child: Center(
                      child: Container(width: 1.5, color: railColor),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(
                        top: rows.isNotEmpty ? 4 : 2,
                        bottom: 2,
                      ),
                      child: Wrap(
                        spacing: 12,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            total > 0 ? '查看全部 $total 条回复 ›' : '查看全部回复 ›',
                            style: AppTextStyle.footnote
                                .of(context, emphasized: true)
                                .copyWith(color: scheme.primary),
                          ),
                          if (canExpandInline)
                            GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: loadingMore ? null : onExpandMore,
                              child: Text(
                                loadingMore ? '展开中…' : '展开更多层',
                                style: AppTextStyle.footnote
                                    .of(context, emphasized: true)
                                    .copyWith(color: scheme.onSurfaceVariant),
                              ),
                            ),
                        ],
                      ),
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

class _PreviewThreadLine extends StatelessWidget {
  const _PreviewThreadLine({
    required this.row,
    required this.railColor,
    required this.isLast,
  });

  final PreviewThreadRow row;
  final Color railColor;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final child = row.comment;
    final body = child.plainText.isNotEmpty
        ? child.plainText
        : parseZhihuCommentHtml(child.contentHtml).text;
    final hasSticker = child.media.any((m) => m.isSticker);
    final hasMedia = child.media.isNotEmpty || child.imageUrls.isNotEmpty;
    final displayText = body.isNotEmpty
        ? (hasMedia ? '$body ${hasSticker ? '[表情]' : '[图片]'}' : body)
        : (hasSticker ? '[表情]' : '[图片]');
    final baseStyle = context.tuneText(
      AppTextStyle.footnote,
      FontCategory.subcomment,
      height: 1.4,
      color: scheme.onSurface,
    );
    final emoSize = (baseStyle.fontSize ?? 13.0) * 1.25;

    // 至少保留 1 根根竖线，表达「属于当前主评的子回复」；每深一级增加 1 根细竖线。
    final railCount = row.depth + 1;

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < railCount; i++)
            SizedBox(
              width: 10,
              child: Center(
                child: Container(width: 1.5, color: railColor),
              ),
            ),
          const SizedBox(width: 6),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(top: 2, bottom: isLast ? 2 : 5),
              child: CommentRichText(
                prefixSpans: [
                  TextSpan(
                    text: child.author.name,
                    style: context.tuneText(
                      AppTextStyle.footnote,
                      FontCategory.author,
                      emphasized: true,
                      height: 1.4,
                      color: scheme.primary,
                    ),
                  ),
                  if (child.isAuthor)
                    TextSpan(
                      text: ' [作者]',
                      style: AppTextStyle.caption1
                          .of(context, emphasized: true)
                          .copyWith(color: scheme.primary),
                    ),
                  if (row.isFloorOwner)
                    TextSpan(
                      text: ' [楼主]',
                      style: AppTextStyle.caption1
                          .of(context, emphasized: true)
                          .copyWith(color: scheme.primary),
                    ),
                  if (row.showReplyTo && child.replyToAuthor != null)
                    TextSpan(
                      text: row.replyToIsFloorOwner
                          ? ' ▸ ${child.replyToAuthor!.name} [楼主]'
                          : ' ▸ ${child.replyToAuthor!.name}',
                      style: baseStyle.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  TextSpan(text: '：', style: baseStyle),
                ],
                text: displayText,
                style: baseStyle,
                emojiSize: emoSize,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class CommentMediaThumb extends StatelessWidget {
  const CommentMediaThumb({super.key, required this.media, this.onTap});

  final ParsedCommentMedia media;
  final VoidCallback? onTap;

  Size _computeSize() {
    final maxSide = media.isSticker ? 116.0 : 152.0;
    const minSide = 68.0;
    if (media.width > 0 && media.height > 0) {
      final ratio = media.width / media.height;
      if (ratio >= 1) {
        final w = maxSide;
        final h = (maxSide / ratio).clamp(minSide, maxSide);
        return Size(w, h);
      } else {
        final h = maxSide;
        final w = (maxSide * ratio).clamp(minSide, maxSide);
        return Size(w, h);
      }
    }
    return Size(media.isSticker ? 104 : 112, media.isSticker ? 104 : 112);
  }

  @override
  Widget build(BuildContext context) {
    final size = _computeSize();
    if (media.width > 0 && media.height > 0) {
      ImageDimensionHint.record(media.url, media.width, media.height);
    }
    return GestureDetector(
      onTap: onTap,
      child: ImageOriginAnchor(
        tag: bifuImageHeroTag(media.url),
        cornerRadius: 10,
        fit: media.isSticker ? BoxFit.contain : BoxFit.cover,
        child: ImagePressFeedback(
          cornerRadius: 10,
          child: RemoteImage(
            url: media.url,
            width: size.width,
            height: size.height,
            fit: media.isSticker ? BoxFit.contain : BoxFit.cover,
            radius: BorderRadius.circular(10),
            resizeCache: !media.isSticker,
            transparentPlaceholder: media.isSticker,
          ),
        ),
      ),
    );
  }
}

/// 回答页内联评论项（图一样式：左头像 + 正文 + 左下相对时间 / 右下「赞 N 👍」）。
class InlineCommentTile extends StatelessWidget {
  const InlineCommentTile({
    super.key,
    required this.comment,
    required this.onLike,
    required this.onReply,
    required this.onAuthorTap,
    this.onOpenChildren,
    this.onImageTap,
    this.onLongPress,
  });

  final ZhihuComment comment;
  final VoidCallback onLike;
  final VoidCallback onReply;
  final VoidCallback onAuthorTap;
  final VoidCallback? onOpenChildren;
  final void Function(List<String> urls, int index)? onImageTap;
  final VoidCallback? onLongPress;

  static String formatRelativeTime(int epochSeconds) {
    if (epochSeconds <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(epochSeconds * 1000);
    final now = DateTime.now();
    final diff = now.difference(dt);
    String two(int n) => n < 10 ? '0$n' : '$n';
    if (diff.inMinutes < 1) return '刚刚';
    if (diff.inMinutes < 60) return '${diff.inMinutes}分钟前';
    if (diff.inHours < 24 && dt.day == now.day) return '${diff.inHours}小时前';
    if (dt.year == now.year) return '${two(dt.month)}-${two(dt.day)}';
    return '${dt.year}-${two(dt.month)}-${two(dt.day)}';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final body = resolveCommentBody(comment);
    final likeColor = comment.liked
        ? scheme.primary
        : scheme.onSurfaceVariant.withValues(alpha: 0.85);
    final timeMeta = joinMeta([
      formatRelativeTime(comment.createdTime),
      comment.ipInfo,
    ]);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            onTap: onAuthorTap,
            child: Avatar(url: comment.author.avatarUrl, size: 36),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: GestureDetector(
                        onTap: onAuthorTap,
                        child: Text(
                          comment.author.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.tuneText(
                            AppTextStyle.subheadline,
                            FontCategory.author,
                            emphasized: true,
                            color: scheme.onSurface,
                          ),
                        ),
                      ),
                    ),
                    if (comment.isAuthor) ...[
                      const SizedBox(width: 5),
                      const BifuTag(label: '作者'),
                    ],
                    if (comment.isTop) ...[
                      const SizedBox(width: 5),
                      BifuTag(label: '置顶', color: scheme.error),
                    ],
                    if (comment.replyToAuthor != null) ...[
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          '▸ ${comment.replyToAuthor!.name}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.caption1
                              .of(context)
                              .copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ),
                    ],
                  ],
                ),
                if (body.plain.isNotEmpty || body.media.isEmpty) ...[
                  const SizedBox(height: 4),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onReply,
                    onLongPress: onLongPress,
                    child: CommentRichText(
                      text: body.plain.isEmpty ? '[图片/表情]' : body.plain,
                      style: context.tuneText(
                        AppTextStyle.subheadline,
                        FontCategory.comment,
                        height: 1.48,
                        color: scheme.onSurface,
                      ),
                      emojiSize: 20,
                    ),
                  ),
                ],
                if (body.media.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (var i = 0; i < body.media.length; i++)
                        CommentMediaThumb(
                          media: body.media[i],
                          onTap: onImageTap == null
                              ? null
                              : () => onImageTap!(body.urls, i),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 6),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Text(
                        timeMeta,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.caption1
                            .of(context)
                            .copyWith(
                              color: scheme.onSurfaceVariant.withValues(
                                alpha: 0.78,
                              ),
                            ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: onLike,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 2,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              comment.voteCount > 0
                                  ? '赞 ${formatCount(comment.voteCount)}'
                                  : '赞',
                              style: AppTextStyle.caption1
                                  .of(context, emphasized: comment.liked)
                                  .copyWith(color: likeColor),
                            ),
                            const SizedBox(width: 5),
                            LazyLikeGlyph(
                              glyph: BifuGlyphs.thumbUp,
                              filled: comment.liked,
                              size: 15,
                              color: likeColor,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                if (comment.childComments.isNotEmpty ||
                    comment.childCount > 0) ...[
                  const SizedBox(height: 8),
                  BifuTapSurface(
                    radius: context.isM3 ? M3Corner.md : AppCorner.md,
                    fill: context.isM3
                        ? scheme.surfaceContainerHigh
                        : scheme.surfaceContainerHighest.withValues(
                            alpha: 0.55,
                          ),
                    onPressed: onOpenChildren,
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (var i = 0;
                              i < comment.childComments.take(4).length;
                              i++) ...[
                            if (i > 0) const SizedBox(height: 5),
                            _ChildPreviewLine(
                              child: comment.childComments[i],
                              rootAuthor: comment.author,
                            ),
                          ],
                          if (comment.childCount > 0) ...[
                            if (comment.childComments.isNotEmpty)
                              const SizedBox(height: 5),
                            Text(
                              '查看全部 ${comment.childCount} 条回复',
                              style: AppTextStyle.footnote
                                  .of(context, emphasized: true)
                                  .copyWith(color: scheme.primary),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
