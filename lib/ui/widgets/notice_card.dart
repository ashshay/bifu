import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../data/models.dart';
import '../../data/notice_center.dart';
import 'common.dart';
import 'glyphs.dart';
import 'remote_image.dart';

/// 通知中心的一条：谁 + 做了什么 + 说了什么 + 指向哪条内容。
///
/// 与消息页的分类卡片同一套视觉（头像、标题、正文、引用块、时间），
/// 额外带上类型的动作与未读圆点。
class NoticeCard extends StatelessWidget {
  const NoticeCard({
    super.key,
    required this.item,
    this.unread = false,
    this.onTap,
  });

  final NoticeItem item;

  /// 通知中心里没看过的那几条，名字后面点一颗小圆点。
  final bool unread;

  final VoidCallback? onTap;

  static Glyph _glyphOf(NoticeKind kind) => switch (kind) {
    NoticeKind.comment => BifuGlyphs.comment,
    NoticeKind.like => BifuGlyphs.thumbUp,
    NoticeKind.follow => BifuGlyphs.follow,
    NoticeKind.message => BifuGlyphs.bell,
    NoticeKind.favorite => BifuGlyphs.bookmark,
  };

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final metaStyle = AppTextStyle.caption1
        .of(context)
        .copyWith(color: scheme.onSurfaceVariant);
    final parsedTime = int.tryParse(item.item.createdStr.trim());
    final timeLabel = parsedTime != null
        ? formatZhihuTime(parsedTime)
        : item.item.createdStr.isNotEmpty
        ? item.item.createdStr
        : (item.time > 0 ? formatZhihuTime(item.time) : '');
    final showSource =
        item.item.sourceText.isNotEmpty &&
        item.item.sourceText != item.item.body &&
        item.item.sourceText != item.item.title;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: BifuCard(
        onPressed: onTap,
        child: SizedBox(
          width: double.infinity,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Avatar(url: item.item.actorAvatar, size: 38),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            item.userName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyle.subheadline.of(
                              context,
                              emphasized: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 5),
                        GlyphIcon(
                          _glyphOf(item.kind),
                          size: 12,
                          color: scheme.primary,
                        ),
                        if (unread) ...[
                          const SizedBox(width: 6),
                          Container(
                            width: 6,
                            height: 6,
                            decoration: ShapeDecoration(
                              color: scheme.primary,
                              shape: AppShape.full,
                            ),
                          ),
                        ],
                        const Spacer(),
                        if (timeLabel.isNotEmpty)
                          Text(timeLabel, style: metaStyle),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      item.action,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: metaStyle,
                    ),
                    if (item.item.title.isNotEmpty) ...[
                      const SizedBox(height: 5),
                      Text(
                        item.item.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.footnote
                            .of(context, emphasized: true)
                            .copyWith(color: scheme.onSurface),
                      ),
                    ],
                    if (item.item.body.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        item.item.body,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.footnote
                            .of(context)
                            .copyWith(color: scheme.onSurfaceVariant, height: 1.4),
                      ),
                    ],
                    if (showSource) ...[
                      const SizedBox(height: 6),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 6,
                        ),
                        decoration: ShapeDecoration(
                          color: scheme.surfaceContainerHighest.withValues(
                            alpha: 0.55,
                          ),
                          shape: RoundedSuperellipseBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        child: Text(
                          item.item.sourceText,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.caption1
                              .of(context)
                              .copyWith(color: scheme.onSurfaceVariant),
                        ),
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

/// 通知列表底部那一行：最近一次检查时间 + 下拉刷新的提示。
String noticeFooter(NoticeCenter center) {
  final checkedAt = center.lastCheckedAt;
  if (checkedAt == null) return '下拉刷新';
  return '更新于 ${formatZhihuTime(checkedAt ~/ 1000)} · 下拉刷新';
}
