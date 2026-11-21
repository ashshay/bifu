import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../core/html_ast.dart';
import '../../core/zhihu_emojis.dart';
import '../../data/models.dart';
import '../theme.dart';
import 'common.dart';
import 'glyphs.dart';
import 'remote_image.dart';

/// 支持内联渲染知乎官方 `[吃瓜]` / `[捂脸]` 等表情的评论富文本组件。
class CommentRichText extends StatelessWidget {
  const CommentRichText({
    super.key,
    required this.text,
    required this.style,
    this.prefix,
    this.prefixStyle,
    this.emojiSize = 20,
    this.maxLines,
    this.overflow = TextOverflow.clip,
  });

  final String text;
  final TextStyle style;
  final String? prefix;
  final TextStyle? prefixStyle;
  final double emojiSize;
  final int? maxLines;
  final TextOverflow overflow;

  @override
  Widget build(BuildContext context) {
    final segments = parseCommentTextSegments(text);
    final spans = <InlineSpan>[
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
          fit: BoxFit.contain,
          filterQuality: FilterQuality.medium,
          errorBuilder: (_, _, _) => Text(seg.text, style: style),
        );
      } else {
        img = Image.file(
          File(seg.filePath!),
          width: emojiSize,
          height: emojiSize,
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

class CommentTile extends StatelessWidget {
  const CommentTile({
    super.key,
    required this.comment,
    required this.onLike,
    required this.onReply,
    required this.onAuthorTap,
    this.onOpenChildren,
    this.onImageTap,
  });

  final ZhihuComment comment;
  final VoidCallback onLike;
  final VoidCallback onReply;
  final VoidCallback onAuthorTap;
  final VoidCallback? onOpenChildren;
  final void Function(List<String> urls, int index)? onImageTap;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final parsed = comment.plainText.isNotEmpty || comment.media.isNotEmpty
        ? null
        : parseZhihuCommentHtml(comment.contentHtml);
    final plain = parsed?.text ?? comment.plainText;
    final media = comment.media.isNotEmpty
        ? comment.media
        : (parsed != null && parsed.media.isNotEmpty
              ? parsed.media
              : [
                  for (final u in comment.imageUrls)
                    ParsedCommentMedia(url: u),
                ]);
    final allUrls = [for (final m in media) m.url];

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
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
                          style: AppTextStyle.footnote
                              .of(context)
                              .copyWith(
                                color: scheme.onSurface,
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                      ),
                    ),
                    if (comment.isAuthor) ...[
                      const SizedBox(width: 5),
                      _TagPill(text: '作者', color: scheme.primary),
                    ],
                    if (comment.isTop) ...[
                      const SizedBox(width: 5),
                      _TagPill(text: '置顶', color: scheme.error),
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
                if (plain.isNotEmpty || media.isEmpty) ...[
                  const SizedBox(height: 4),
                  GestureDetector(
                    onTap: onReply,
                    child: CommentRichText(
                      text: plain.isEmpty ? '[图片/表情]' : plain,
                      style: AppTextStyle.subheadline
                          .of(context)
                          .copyWith(color: scheme.onSurface, height: 1.5),
                      emojiSize: 20,
                    ),
                  ),
                ],
                if (media.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (var i = 0; i < media.length; i++)
                        _CommentMediaThumb(
                          media: media[i],
                          onTap: onImageTap == null
                              ? null
                              : () => onImageTap!(allUrls, i),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 4),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Text(
                      joinMeta([
                        formatZhihuTime(comment.createdTime),
                        comment.ipInfo,
                      ]),
                      style: AppTextStyle.caption2
                          .of(context)
                          .copyWith(color: scheme.onSurfaceVariant),
                    ),
                    const SizedBox(width: 14),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: onReply,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Text(
                          '回复',
                          style: AppTextStyle.caption1
                              .of(context)
                              .copyWith(
                                color: scheme.onSurfaceVariant,
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: onLike,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 4,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconTheme(
                              data: IconThemeData(
                                size: 15,
                                color: comment.liked
                                    ? scheme.error
                                    : scheme.onSurfaceVariant,
                              ),
                              child: AnimatedGlyph(
                                glyph: BifuGlyphs.like,
                                filled: comment.liked,
                              ),
                            ),
                            if (comment.voteCount > 0) ...[
                              const SizedBox(width: 4),
                              Text(
                                formatCount(comment.voteCount),
                                style: AppTextStyle.caption1
                                    .of(context)
                                    .copyWith(
                                      color: comment.liked
                                          ? scheme.error
                                          : scheme.onSurfaceVariant,
                                    ),
                              ),
                            ],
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
                    radius: 10,
                    fill: scheme.surfaceContainerHighest.withValues(
                      alpha: 0.55,
                    ),
                    onPressed: onOpenChildren,
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final child in comment.childComments.take(2))
                            Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: _ChildPreviewLine(child: child),
                            ),
                          if (comment.childCount > 0)
                            Text(
                              '查看全部 ${comment.childCount} 条回复 ›',
                              style: AppTextStyle.caption1
                                  .of(context)
                                  .copyWith(
                                    color: scheme.primary,
                                    fontWeight: FontWeight.w600,
                                  ),
                            ),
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

class _ChildPreviewLine extends StatelessWidget {
  const _ChildPreviewLine({required this.child});

  final ZhihuComment child;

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
    final baseStyle = AppTextStyle.footnote
        .of(context)
        .copyWith(color: scheme.onSurface, height: 1.42);
    return CommentRichText(
      prefix: '${child.author.name}：',
      prefixStyle: baseStyle.copyWith(fontWeight: FontWeight.w600),
      text: displayText,
      style: baseStyle,
      emojiSize: 16,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
  }
}

class _CommentMediaThumb extends StatelessWidget {
  const _CommentMediaThumb({required this.media, this.onTap});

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
    return GestureDetector(
      onTap: onTap,
      child: RemoteImage(
        url: media.url,
        width: size.width,
        height: size.height,
        fit: media.isSticker ? BoxFit.contain : BoxFit.cover,
        radius: BorderRadius.circular(10),
        resizeCache: !media.isSticker,
        transparentPlaceholder: media.isSticker,
      ),
    );
  }
}

class _TagPill extends StatelessWidget {
  const _TagPill({required this.text, required this.color});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: ShapeDecoration(
        color: color.withValues(alpha: 0.14),
        shape: AppShape.full,
      ),
      child: Text(
        text,
        style: AppTextStyle.caption2
            .of(context)
            .copyWith(color: color, fontWeight: FontWeight.w600),
      ),
    );
  }
}
