import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../core/comment_tree.dart';
import '../../data/font_scale.dart';
import '../../data/models.dart';
import '../font_tuning.dart';
import '../theme.dart';
import 'comment_tile.dart';
import 'common.dart';
import 'glyphs.dart';
import 'press_scale.dart';
import 'remote_image.dart';

/// 每列多轨祖先竖线的点击热区宽度（dp）。
const double threadRailWidth = 14.0;

/// 线程竖线实际绘制粗细（dp）。
const double threadRailThickness = 1.5;

/// 卡片样式下按对话串成组的圆角容器：
/// - `single`：四角圆角 + 底部 `10dp` 间隙
/// - `first`：顶角圆角
/// - `middle`：直角，上下无缝连接
/// - `last`：底角圆角 + 底部 `10dp` 间隙
///
/// 融合样式贴页面底色，不同对话串之间以 `0.5dp` 细分割线与留白区隔。
Widget _wrapThreadRowSurface({
  required BuildContext context,
  required ThreadGroupPosition position,
  required bool merged,
  required bool highlighted,
  required Widget child,
}) {
  final scheme = context.colorScheme;
  final isLastInGroup =
      position == ThreadGroupPosition.last ||
      position == ThreadGroupPosition.single;
  final isFirstInGroup =
      position == ThreadGroupPosition.first ||
      position == ThreadGroupPosition.single;

  if (merged) {
    final content = highlighted
        ? ColoredBox(
            color: Color.alphaBlend(
              scheme.primary.withValues(
                alpha: scheme.brightness == Brightness.dark ? 0.14 : 0.08,
              ),
              context.surfaceLevel.colorOf(scheme),
            ),
            child: child,
          )
        : child;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        content,
        if (isLastInGroup)
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 4),
            child: Container(
              height: 0.5,
              color: scheme.outlineVariant.withValues(alpha: 0.45),
            ),
          ),
      ],
    );
  }

  final radiusValue = context.isM3 ? M3Corner.md : AppCorner.lg;
  final topRadius = isFirstInGroup ? Radius.circular(radiusValue) : Radius.zero;
  final bottomRadius = isLastInGroup
      ? Radius.circular(radiusValue)
      : Radius.zero;
  final cardBg = context.surfaceLevel.next.colorOf(scheme, m3: context.isM3);
  final fill = highlighted
      ? Color.alphaBlend(
          scheme.primary.withValues(
            alpha: scheme.brightness == Brightness.dark ? 0.14 : 0.08,
          ),
          cardBg,
        )
      : cardBg;

  final borderRadius = BorderRadius.only(
    topLeft: topRadius,
    topRight: topRadius,
    bottomLeft: bottomRadius,
    bottomRight: bottomRadius,
  );

  return Padding(
    padding: EdgeInsets.only(bottom: isLastInGroup ? 10 : 0),
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: borderRadius,
      ),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: Stack(
          children: [
            child,
            if (highlighted)
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: 3,
                child: ColoredBox(color: scheme.primary),
              ),
            if (!isLastInGroup)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 0.5,
                child: ColoredBox(
                  color: scheme.outlineVariant.withValues(alpha: 0.35),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

/// Reddit 多轨祖先竖线区：每列对应一个祖先分支，点击任意一列直接折叠该祖先整棵子树。
class ThreadRailGutter extends StatelessWidget {
  const ThreadRailGutter({
    super.key,
    required this.ancestorIds,
    required this.onCollapseAncestor,
    this.leftPadding = 0,
    this.highlightId,
  });

  final List<String> ancestorIds;
  final ValueChanged<String>? onCollapseAncestor;
  final double leftPadding;
  final String? highlightId;

  @override
  Widget build(BuildContext context) {
    if (ancestorIds.isEmpty) {
      return SizedBox(width: leftPadding);
    }
    return Padding(
      padding: EdgeInsets.only(left: leftPadding),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < ancestorIds.length; i++)
            _RailColumn(
              key: ValueKey('thread-rail-${ancestorIds[i]}-col-$i'),
              ancestorId: ancestorIds[i],
              highlighted: highlightId == ancestorIds[i],
              onTap: onCollapseAncestor == null
                  ? null
                  : () {
                      HapticFeedback.selectionClick();
                      onCollapseAncestor!(ancestorIds[i]);
                    },
            ),
        ],
      ),
    );
  }
}

class _RailColumn extends StatelessWidget {
  const _RailColumn({
    super.key,
    required this.ancestorId,
    required this.highlighted,
    this.onTap,
  });

  final String ancestorId;
  final bool highlighted;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final lineColor = threadRailColor(context, highlighted: highlighted);
    return Semantics(
      button: onTap != null,
      label: '折叠上层回复',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: threadRailWidth,
          child: Center(
            child: Container(
              width: threadRailThickness,
              color: lineColor,
            ),
          ),
        ),
      ),
    );
  }
}

/// Reddit 多轨线程式楼中楼回复行（支持展开态、紧凑折叠态、点击竖线折上层、点击本体折自身）。
class ThreadedCommentTile extends StatelessWidget {
  const ThreadedCommentTile({
    super.key,
    required this.item,
    required this.merged,
    required this.onToggleCollapse,
    required this.onCollapseAncestor,
    required this.onLike,
    required this.onReply,
    required this.onAuthorTap,
    this.onMoreTap,
    this.onImageTap,
    this.highlighted = false,
  });

  final ThreadedCommentItem item;
  final bool merged;
  final VoidCallback onToggleCollapse;
  final ValueChanged<String> onCollapseAncestor;
  final VoidCallback onLike;
  final VoidCallback onReply;
  final VoidCallback onAuthorTap;
  final VoidCallback? onMoreTap;
  final void Function(List<String> urls, int index)? onImageTap;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final row = item.isCollapsed
        ? _buildCollapsedBody(context)
        : _buildExpandedBody(context);

    return _wrapThreadRowSurface(
      context: context,
      position: item.groupPosition,
      merged: merged,
      highlighted: highlighted,
      child: row,
    );
  }

  Widget _buildCollapsedBody(BuildContext context) {
    final scheme = context.colorScheme;
    final comment = item.comment;
    final body = resolveCommentBody(comment);
    final summary = body.plain.trim().isNotEmpty
        ? body.plain.trim().replaceAll('\n', ' ')
        : (body.media.isNotEmpty ? '[图片/表情]' : '');
    final gutterLeft = merged ? 4.0 : 8.0;
    final isLast =
        item.groupPosition == ThreadGroupPosition.last ||
        item.groupPosition == ThreadGroupPosition.single;
    final isFirst =
        item.groupPosition == ThreadGroupPosition.first ||
        item.groupPosition == ThreadGroupPosition.single;
    final hiddenTotal = item.hiddenDescendantCount;

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ThreadRailGutter(
            ancestorIds: item.ancestorIds,
            onCollapseAncestor: onCollapseAncestor,
            leftPadding: gutterLeft,
          ),
          Expanded(
            child: Semantics(
              button: true,
              label: '展开回复',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  HapticFeedback.selectionClick();
                  onToggleCollapse();
                },
                onLongPress: onMoreTap == null
                    ? null
                    : () {
                        HapticFeedback.mediumImpact();
                        onMoreTap!();
                      },
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    item.ancestorIds.isEmpty ? (merged ? 2 : 4) : 4,
                    isFirst ? 10 : 8,
                    merged ? 4 : 12,
                    isLast ? 10 : 8,
                  ),
                  child: Row(
                    children: [
                      Avatar(url: comment.author.avatarUrl, size: 20),
                      const SizedBox(width: 6),
                      Flexible(
                        flex: 0,
                        child: Text(
                          comment.author.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.tuneText(
                            AppTextStyle.caption1,
                            FontCategory.author,
                            emphasized: true,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      if (item.isFloorOwner) ...[
                        const SizedBox(width: 4),
                        const BifuTag(label: '楼主'),
                      ],
                      if (summary.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            summary,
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
                      ] else
                        const Spacer(),
                      const SizedBox(width: 6),
                      DecoratedBox(
                        decoration: ShapeDecoration(
                          color: scheme.primary.withValues(alpha: 0.12),
                          shape: styleShape(context, AppCorner.full, isFull: true),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          child: Text(
                            hiddenTotal > 0 ? '+$hiddenTotal' : '已折叠',
                            style: AppTextStyle.caption2
                                .of(context, emphasized: true)
                                .copyWith(color: scheme.primary),
                          ),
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

  Widget _buildExpandedBody(BuildContext context) {
    final scheme = context.colorScheme;
    final comment = item.comment;
    final body = resolveCommentBody(comment);
    final likeColor = comment.liked ? scheme.primary : scheme.onSurfaceVariant;
    final timeMeta = joinMeta([
      formatZhihuTime(comment.createdTime),
      comment.ipInfo,
    ]);
    final avatarSize = item.depth == 0 ? 30.0 : 24.0;
    final gutterLeft = merged ? 4.0 : 8.0;
    final isFirst =
        item.groupPosition == ThreadGroupPosition.first ||
        item.groupPosition == ThreadGroupPosition.single;
    final isLast =
        item.groupPosition == ThreadGroupPosition.last ||
        item.groupPosition == ThreadGroupPosition.single;
    final contentLeft = item.ancestorIds.isEmpty ? (merged ? 2.0 : 4.0) : 6.0;

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ThreadRailGutter(
            ancestorIds: item.ancestorIds,
            onCollapseAncestor: onCollapseAncestor,
            leftPadding: gutterLeft,
          ),
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                HapticFeedback.selectionClick();
                onToggleCollapse();
              },
              onLongPress: onMoreTap == null
                  ? null
                  : () {
                      HapticFeedback.mediumImpact();
                      onMoreTap!();
                    },
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  contentLeft,
                  isFirst ? 11 : 9,
                  merged ? 4 : 12,
                  isLast ? 8 : 6,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        GestureDetector(
                          onTap: onAuthorTap,
                          child: Avatar(
                            url: comment.author.avatarUrl,
                            size: avatarSize,
                          ),
                        ),
                        const SizedBox(width: 8),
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
                                      AppTextStyle.footnote,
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
                              if (item.isFloorOwner) ...[
                                const SizedBox(width: 5),
                                const BifuTag(label: '楼主'),
                              ],
                              if (comment.isTop) ...[
                                const SizedBox(width: 5),
                                BifuTag(label: '置顶', color: scheme.error),
                              ],
                              if (item.showReplyTo &&
                                  comment.replyToAuthor != null) ...[
                                const SizedBox(width: 5),
                                Flexible(
                                  child: Text(
                                    item.replyToIsFloorOwner
                                        ? '▸ ${comment.replyToAuthor!.name} [楼主]'
                                        : '▸ ${comment.replyToAuthor!.name}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTextStyle.caption1
                                        .of(context)
                                        .copyWith(
                                          color: scheme.onSurfaceVariant,
                                        ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (onMoreTap != null) ...[
                          const SizedBox(width: 2),
                          SizedBox(
                            width: 28,
                            height: 22,
                            child: IconButton(
                              onPressed: onMoreTap,
                              tooltip: '更多操作',
                              iconSize: 15,
                              padding: EdgeInsets.zero,
                              icon: GlyphIcon(
                                BifuGlyphs.more,
                                size: 15,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (body.plain.isNotEmpty || body.media.isEmpty) ...[
                      const SizedBox(height: 5),
                      CommentRichText(
                        text: body.plain.isEmpty ? '[图片/表情]' : body.plain,
                        style: context.tuneText(
                          AppTextStyle.subheadline,
                          FontCategory.subcomment,
                          height: 1.46,
                          color: scheme.onSurface,
                        ),
                        emojiSize: 19,
                      ),
                    ],
                    if (body.media.isNotEmpty) ...[
                      const SizedBox(height: 7),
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
                    const SizedBox(height: 4),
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
                        const SizedBox(width: 6),
                        PressScale(
                          scale: 0.94,
                          child: BifuTapSurface(
                            onPressed: onReply,
                            pill: true,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 3,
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
                                    '回复',
                                    style: AppTextStyle.caption1
                                        .of(context)
                                        .copyWith(
                                          color: scheme.onSurfaceVariant,
                                        ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 2),
                        PressScale(
                          scale: 0.94,
                          child: BifuTapSurface(
                            onPressed: onLike,
                            pill: true,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 3,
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
                                          .of(
                                            context,
                                            emphasized: comment.liked,
                                          )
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
            ),
          ),
        ],
      ),
    );
  }
}

/// 深层嵌套超过舒适宽度上限时展示的「继续查看此对话 ›」钻取入口。
class ContinueThreadTile extends StatelessWidget {
  const ContinueThreadTile({
    super.key,
    required this.entry,
    required this.merged,
    required this.onCollapseAncestor,
    required this.onContinue,
  });

  final ContinueThreadEntry entry;
  final bool merged;
  final ValueChanged<String> onCollapseAncestor;
  final VoidCallback onContinue;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final gutterLeft = merged ? 4.0 : 8.0;
    final row = IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ThreadRailGutter(
            ancestorIds: entry.ancestorIds,
            onCollapseAncestor: onCollapseAncestor,
            leftPadding: gutterLeft,
          ),
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onContinue,
              child: Padding(
                padding: EdgeInsets.fromLTRB(6, 8, merged ? 4 : 12, 10),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      entry.hiddenCount > 0
                          ? '继续查看此对话 (${entry.hiddenCount} 条) ›'
                          : '继续查看此对话 ›',
                      style: AppTextStyle.footnote
                          .of(context, emphasized: true)
                          .copyWith(color: scheme.primary),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );

    return _wrapThreadRowSurface(
      context: context,
      position: entry.groupPosition,
      merged: merged,
      highlighted: false,
      child: row,
    );
  }
}
