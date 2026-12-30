import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../core/comment_tree.dart';
import '../../data/models.dart';
import '../../data/settings.dart';
import '../widgets/comment_tile.dart';
import '../widgets/common.dart';
import '../widgets/threaded_comment.dart';

/// 评论区样式：卡片 / 融合、楼中楼排布（线程式 / 平铺），附与评论区同款渲染的实时预览。
class SettingsCommentPage extends StatelessWidget {
  const SettingsCommentPage({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<BifuSettings>();
    final scheme = context.colorScheme;
    return BifuPage(
      title: '评论区样式',
      body: ListView(
        padding: EdgeInsets.only(
          top: pageTopInset(context) + 4,
          bottom: MediaQuery.paddingOf(context).bottom + 24,
        ),
        children: [
          const BifuSectionTitle('样式'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: BifuCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  BifuSegmentedControl<CommentStyle>(
                    value: settings.commentStyle,
                    onChanged: settings.setCommentStyle,
                    segments: const [
                      (CommentStyle.card, '卡片'),
                      (CommentStyle.merged, '融合'),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    settings.commentStyle == CommentStyle.merged
                        ? '评论铺在页面底色上；平铺楼中楼同步展示前几层回复。'
                        : settings.commentStyle.summary,
                    style: AppTextStyle.caption1
                        .of(context)
                        .copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
          const BifuSectionTitle('楼中楼排布'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: BifuCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  BifuSegmentedControl<bool>(
                    value: settings.commentThreaded,
                    onChanged: settings.setCommentThreaded,
                    segments: const [
                      (true, '线程式'),
                      (false, '平铺'),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    settings.commentThreaded
                        ? '多轨细竖线串联对话分支，点任意竖线折上层、点正文折自身；一级评论预览同步用迷你竖线缩进。'
                        : '按顺序平铺展开，卡片与融合样式的楼中楼预览块均展示前几层回复。',
                    style: AppTextStyle.caption1
                        .of(context)
                        .copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
          _CommentStylePreview(
            style: settings.commentStyle,
            threaded: settings.commentThreaded,
          ),
        ],
      ),
    );
  }
}

/// 评论区样式实时预览：渲染真实的 [CommentTile] 与楼中楼（线程多轨 / 平铺）组件，
/// 切换卡片/融合与线程式/平铺后差异立刻可见。
class _CommentStylePreview extends StatelessWidget {
  const _CommentStylePreview({
    required this.style,
    required this.threaded,
  });

  final CommentStyle style;
  final bool threaded;

  static const _author = ZhihuAuthor(id: 'preview-author', name: '知乎用户');
  static const _guestA = ZhihuAuthor(id: 'preview-a', name: '路人甲');
  static const _guestB = ZhihuAuthor(id: 'preview-b', name: '路人乙');

  static const _subComments = <ZhihuComment>[
    ZhihuComment(
      id: 'preview-sub-1',
      contentHtml: '原来再入阶段的天线布局还有这个讲究。',
      plainText: '原来再入阶段的天线布局还有这个讲究。',
      author: _guestA,
      voteCount: 12,
      createdTime: 1735600100,
    ),
    ZhihuComment(
      id: 'preview-sub-2',
      contentHtml: '补充一点，低轨卫星覆盖率也决定了上行带宽上限。',
      plainText: '补充一点，低轨卫星覆盖率也决定了上行带宽上限。',
      author: _author,
      replyCommentId: 'preview-sub-1',
      replyToAuthor: _guestA,
      voteCount: 8,
      createdTime: 1735600200,
    ),
    ZhihuComment(
      id: 'preview-sub-3',
      contentHtml: '明白啦，谢谢解答！',
      plainText: '明白啦，谢谢解答！',
      author: _guestB,
      replyCommentId: 'preview-sub-2',
      replyToAuthor: _author,
      voteCount: 3,
      createdTime: 1735600300,
    ),
  ];

  static const _comment = ZhihuComment(
    id: 'preview-comment',
    contentHtml: '生命、宇宙以及一切问题的答案。',
    plainText: '生命、宇宙以及一切问题的答案。',
    author: _author,
    voteCount: 42,
    childCount: 5,
    childComments: _subComments,
  );

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final merged = style == CommentStyle.merged;
    final tree = threaded
        ? CommentTreeBuilder.build(
            rawComments: _subComments,
            rootCommentId: _comment.id,
            rootAuthor: _author,
            orderBy: 'ts',
          )
        : null;

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Row(
              children: [
                Text(
                  '预览',
                  style: AppTextStyle.footnote
                      .of(context, emphasized: true)
                      .copyWith(color: scheme.onSurfaceVariant),
                ),
                const SizedBox(width: 8),
                Text(
                  '${style.label} · ${threaded ? '线程楼中楼' : '平铺楼中楼'}',
                  style: AppTextStyle.caption1
                      .of(context)
                      .copyWith(color: scheme.primary),
                ),
              ],
            ),
          ),
          CommentTile(
            comment: _comment,
            mergedStyle: merged,
            threadedStyle: threaded,
            onLike: () {},
            onReply: () {},
            onAuthorTap: () {},
          ),
          const SizedBox(height: 14),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Text(
              threaded ? '楼中楼多轨预览' : '楼中楼平铺预览',
              style: AppTextStyle.caption1
                  .of(context, emphasized: true)
                  .copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
          if (threaded)
            for (final entry in tree!.entries)
              if (entry is ThreadedCommentItem)
                ThreadedCommentTile(
                  item: entry,
                  merged: merged,
                  onToggleCollapse: () {},
                  onCollapseAncestor: (_) {},
                  onLike: () {},
                  onReply: () {},
                  onAuthorTap: () {},
                )
              else
                const SizedBox.shrink()
          else
            Column(
              children: [
                for (var i = 0; i < _subComments.length; i++) ...[
                  if (i > 0) SizedBox(height: merged ? 12 : 8),
                  SubCommentTile(
                    comment: _subComments[i],
                    isFloorOwner: _subComments[i].author.isSameUser(_author),
                    replyToIsFloorOwner:
                        _subComments[i].replyToAuthor?.isSameUser(_author) ??
                        false,
                    mergedStyle: merged,
                    onLike: () {},
                    onReply: () {},
                    onAuthorTap: () {},
                  ),
                ],
              ],
            ),
        ],
      ),
    );
  }
}
