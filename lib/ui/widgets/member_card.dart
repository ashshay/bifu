import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../data/font_scale.dart';
import '../../data/models.dart';
import '../font_tuning.dart';
import '../theme.dart';
import 'common.dart';
import 'remote_image.dart';

/// 搜索结果中的用户条目（头像 + 昵称/认证 + 一句签名 + 关注/回答/赞同数 + 关注按钮）。
///
/// 与 [ZhihuFeedCard] 并列使用：`ZhihuItemType.member` 的条目走这里，其余内容仍走信息流卡片。
class ZhihuMemberCard extends StatelessWidget {
  const ZhihuMemberCard({
    super.key,
    required this.item,
    required this.onTap,
    this.onFollow,
  });

  final ZhihuFeedItem item;
  final VoidCallback onTap;
  final VoidCallback? onFollow;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final person = item.author;
    final meta = joinMeta([
      if (person.followerCount > 0) '${formatCount(person.followerCount)} 关注者',
      if (person.answerCount > 0) '${formatCount(person.answerCount)} 回答',
      if (person.voteupCount > 0) '${formatCount(person.voteupCount)} 赞同',
    ]);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      child: BifuCard(
        onPressed: onTap,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Avatar(url: person.avatarUrl, size: 44),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          person.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.tuneText(
                            AppTextStyle.headline,
                            FontCategory.author,
                            emphasized: true,
                            color: scheme.onSurface,
                          ),
                        ),
                      ),
                      if (person.badgeText.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            person.badgeText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyle.caption2
                                .of(context)
                                .copyWith(color: scheme.primary),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (person.headline.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      person.headline,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.subheadline
                          .of(context)
                          .copyWith(
                            color: scheme.onSurfaceVariant,
                            height: 1.4,
                          ),
                    ),
                  ],
                  if (meta.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      meta,
                      style: AppTextStyle.caption1
                          .of(context)
                          .copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ],
                ],
              ),
            ),
            if (onFollow != null) ...[
              const SizedBox(width: 10),
              _FollowPill(following: person.isFollowing, onPressed: onFollow),
            ],
          ],
        ),
      ),
    );
  }
}

class _FollowPill extends StatelessWidget {
  const _FollowPill({required this.following, this.onPressed});

  final bool following;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return BifuTapSurface(
      pill: true,
      fill: following ? scheme.surfaceContainerHighest : scheme.primary,
      onPressed: onPressed,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        child: Text(
          following ? '已关注' : '关注',
          style: AppTextStyle.caption1
              .of(context, emphasized: true)
              .copyWith(
                color: following ? scheme.onSurfaceVariant : scheme.onPrimary,
              ),
        ),
      ),
    );
  }
}
