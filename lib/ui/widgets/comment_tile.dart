import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../core/html_ast.dart';
import '../../data/models.dart';
import '../theme.dart';
import 'common.dart';
import 'glyphs.dart';
import 'remote_image.dart';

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
    final plain = stripHtmlText(comment.contentHtml);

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
                const SizedBox(height: 4),
                GestureDetector(
                  onTap: onReply,
                  child: Text(
                    plain.isEmpty ? '[图片/表情]' : plain,
                    style: AppTextStyle.subheadline
                        .of(context)
                        .copyWith(color: scheme.onSurface, height: 1.5),
                  ),
                ),
                if (comment.imageUrls.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (var i = 0; i < comment.imageUrls.length; i++)
                        GestureDetector(
                          onTap: onImageTap == null
                              ? null
                              : () => onImageTap!(comment.imageUrls, i),
                          child: RemoteImage(
                            url: comment.imageUrls[i],
                            width: 84,
                            height: 84,
                            radius: BorderRadius.circular(8),
                          ),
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
                              child: Text(
                                '${child.author.name}：${stripHtmlText(child.contentHtml)}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: AppTextStyle.footnote
                                    .of(context)
                                    .copyWith(color: scheme.onSurface),
                              ),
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
