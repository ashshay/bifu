import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../data/models.dart';
import '../theme.dart';
import 'common.dart';
import 'glyphs.dart';
import 'remote_image.dart';

/// 知乎信息流卡片（适配回答 / 文章 / 问题 / 想法 / 热榜条目，支持底部直接赞/踩/进评论）。
class ZhihuFeedCard extends StatelessWidget {
  const ZhihuFeedCard({
    super.key,
    required this.item,
    required this.onTap,
    this.onLongPress,
    this.onAuthorTap,
    this.onMoreTap,
    this.onVote,
    this.onCommentTap,
    this.isRead = false,
    this.showTitle = true,
  });

  final ZhihuFeedItem item;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onAuthorTap;
  final VoidCallback? onMoreTap;
  final void Function(VoteState desired)? onVote;
  final VoidCallback? onCommentTap;
  final bool isRead;
  final bool showTitle;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final titleColor = isRead
        ? scheme.onSurface.withValues(alpha: 0.58)
        : scheme.onSurface;
    final isHot = item.rank > 0;
    final canVote =
        !isHot &&
        item.id > 0 &&
        (item.type == ZhihuItemType.answer ||
            item.type == ZhihuItemType.article);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      child: BifuCard(
        onPressed: onTap,
        onLongPress: onLongPress ?? onMoreTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (isHot)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: ShapeDecoration(
                        color: item.rank <= 3
                            ? scheme.error.withValues(alpha: 0.14)
                            : scheme.surfaceContainerHighest,
                        shape: AppShape.full,
                      ),
                      child: Text(
                        '#${item.rank}',
                        style: AppTextStyle.caption1
                            .of(context)
                            .copyWith(
                              fontWeight: FontWeight.w700,
                              color: item.rank <= 3
                                  ? scheme.error
                                  : scheme.onSurfaceVariant,
                            ),
                      ),
                    ),
                    if (item.hotMetrics.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Text(
                        item.hotMetrics,
                        style: AppTextStyle.caption1
                            .of(context)
                            .copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ],
                ),
              )
            else if (item.actionText.isNotEmpty || item.isPaid)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    if (item.actionText.isNotEmpty)
                      Flexible(
                        child: Text(
                          item.actionText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.caption1
                              .of(context)
                              .copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ),
                    if (item.isPaid) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1.5,
                        ),
                        decoration: const ShapeDecoration(
                          color: Color(0x33FF9F0A),
                          shape: AppShape.full,
                        ),
                        child: Text(
                          '盐选',
                          style: AppTextStyle.caption2
                              .of(context)
                              .copyWith(
                                color: const Color(0xFFFF9F0A),
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            if (showTitle && item.title.isNotEmpty)
              Text(
                item.title,
                style: AppTextStyle.headline
                    .of(context)
                    .copyWith(
                      color: titleColor,
                      fontWeight: FontWeight.w600,
                      height: 1.35,
                    ),
              ),
            if (!isHot && item.author.name.isNotEmpty) ...[
              if (showTitle && item.title.isNotEmpty)
                const SizedBox(height: 8),
              GestureDetector(
                onTap: onAuthorTap,
                child: Row(
                  children: [
                    Avatar(
                      url: item.author.avatarUrl,
                      size: showTitle ? 20 : 22,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        item.author.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.footnote
                            .of(context)
                            .copyWith(
                              color: showTitle ? scheme.onSurface : titleColor,
                              fontWeight: showTitle
                                  ? FontWeight.w500
                                  : FontWeight.w600,
                            ),
                      ),
                    ),
                    if (item.author.badgeText.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          item.author.badgeText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.caption2
                              .of(context)
                              .copyWith(color: scheme.primary),
                        ),
                      ),
                    ] else if (!showTitle &&
                        item.author.headline.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          item.author.headline,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.caption2
                              .of(context)
                              .copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
            if (item.excerpt.isNotEmpty || item.thumbnailUrl.isNotEmpty) ...[
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (item.excerpt.isNotEmpty)
                    Expanded(
                      child: Text(
                        item.excerpt,
                        maxLines: showTitle ? 3 : 4,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.subheadline
                            .of(context)
                            .copyWith(
                              color: showTitle
                                  ? scheme.onSurfaceVariant
                                  : titleColor,
                              height: 1.5,
                            ),
                      ),
                    ),
                  if (item.thumbnailUrl.isNotEmpty) ...[
                    if (item.excerpt.isNotEmpty) const SizedBox(width: 10),
                    RemoteImage(
                      url: item.thumbnailUrl,
                      width: 96,
                      height: 68,
                      radius: BorderRadius.circular(10),
                    ),
                  ],
                ],
              ),
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                if (canVote) ...[
                  _CardVotePill(
                    upvoted: item.voteState == VoteState.up,
                    downvoted: item.voteState == VoteState.down,
                    count: item.voteupCount,
                    onUp: onVote == null ? null : () => onVote!(VoteState.up),
                    onDown: onVote == null
                        ? null
                        : () => onVote!(VoteState.down),
                  ),
                  const SizedBox(width: 8),
                  BifuTapSurface(
                    pill: true,
                    onPressed: onCommentTap,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 5,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          GlyphIcon(
                            BifuGlyphs.comment,
                            size: 14,
                            color: scheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            item.commentCount > 0
                                ? formatCount(item.commentCount)
                                : '评论',
                            style: AppTextStyle.caption1
                                .of(context)
                                .copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                  ),
                ] else if (item.type == ZhihuItemType.question && !isHot)
                  Text(
                    joinMeta([
                      if (item.voteupCount > 0)
                        '${formatCount(item.voteupCount)} 回答',
                      if (item.commentCount > 0)
                        '${formatCount(item.commentCount)} 关注',
                    ]),
                    style: AppTextStyle.caption1
                        .of(context)
                        .copyWith(color: scheme.onSurfaceVariant),
                  )
                else if (!isHot)
                  Text(
                    joinMeta([
                      if (item.voteupCount > 0)
                        '${formatCount(item.voteupCount)} 赞',
                      if (item.commentCount > 0)
                        '${formatCount(item.commentCount)} 评论',
                      if (item.updatedTime > 0)
                        formatZhihuTime(item.updatedTime)
                      else if (item.createdTime > 0)
                        formatZhihuTime(item.createdTime),
                    ]),
                    style: AppTextStyle.caption1
                        .of(context)
                        .copyWith(color: scheme.onSurfaceVariant),
                  )
                else
                  Text(
                    '热榜问题',
                    style: AppTextStyle.caption1
                        .of(context)
                        .copyWith(color: scheme.onSurfaceVariant),
                  ),
                const Spacer(),
                if (onMoreTap != null)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onMoreTap,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 4,
                      ),
                      child: GlyphIcon(
                        BifuGlyphs.more,
                        size: 16,
                        color: scheme.onSurfaceVariant,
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

class _CardVotePill extends StatelessWidget {
  const _CardVotePill({
    required this.upvoted,
    required this.downvoted,
    required this.count,
    this.onUp,
    this.onDown,
  });

  final bool upvoted;
  final bool downvoted;
  final int count;
  final VoidCallback? onUp;
  final VoidCallback? onDown;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        BifuTapSurface(
          pill: true,
          fill: upvoted
              ? scheme.primary
              : scheme.primary.withValues(alpha: 0.12),
          onPressed: onUp,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                GlyphIcon(
                  BifuGlyphs.upvote,
                  size: 11,
                  color: upvoted ? scheme.onPrimary : scheme.primary,
                ),
                const SizedBox(width: 4),
                Text(
                  count > 0 ? '赞同 ${formatCount(count)}' : '赞同',
                  style: AppTextStyle.caption1
                      .of(context)
                      .copyWith(
                        color: upvoted ? scheme.onPrimary : scheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 5),
        BifuTapSurface(
          pill: true,
          fill: downvoted
              ? scheme.error.withValues(alpha: 0.18)
              : scheme.surfaceContainerHighest.withValues(alpha: 0.65),
          onPressed: onDown,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: GlyphIcon(
              BifuGlyphs.downvote,
              size: 11,
              color: downvoted ? scheme.error : scheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}
