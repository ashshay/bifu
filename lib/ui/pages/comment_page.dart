import 'dart:async';
import 'dart:io';

import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../core/zhihu_emojis.dart';
import '../../data/account_store.dart';
import '../../data/filter_engine.dart';
import '../../data/models.dart';
import '../../data/repo.dart';
import '../../data/settings.dart';
import '../routes.dart';
import '../theme.dart';
import '../widgets/comment_tile.dart';
import '../widgets/common.dart';
import '../widgets/copy_dialog.dart';
import '../widgets/glyphs.dart';
import '../widgets/refresh.dart';

/// 全部评论页（对标 TiebaFrosted 卡片式楼中楼风格：独立圆角卡片 + 嵌套楼中楼预览 + 分段排序 + 底部毛玻璃输入栏）。
class CommentPage extends StatefulWidget {
  const CommentPage({
    super.key,
    required this.contentType,
    required this.contentId,
    this.totalCount = 0,
    this.anchorCommentId,
  });

  final ZhihuItemType contentType;
  final int contentId;
  final int totalCount;

  /// 从通知点击被回复消息进入时携带的锚点评论 ID（自动定位到主评论或直达楼中楼对应楼层）。
  final String? anchorCommentId;

  @override
  State<CommentPage> createState() => _CommentPageState();
}

class _CommentPageState extends State<CommentPage> {
  final _scrollCtrl = ScrollController();
  final _inputCtrl = TextEditingController();
  final _inputFocus = FocusNode();
  final GlobalKey _anchorKey = GlobalKey();
  final List<ZhihuComment> _items = [];
  String _orderBy = 'score'; // score | ts
  String? _nextUrl;
  bool _isEnd = false;
  bool _loading = true;
  bool _loadingMore = false;
  bool _loadMoreScheduled = false;
  bool _sending = false;
  String? _error;
  int _totals = 0;
  bool _barHidden = false;
  bool _showEmojiPicker = false;
  bool _anchorResolved = false;
  String? _highlightedCommentId;
  ZhihuComment? _replyTarget;

  @override
  void initState() {
    super.initState();
    _totals = widget.totalCount;
    _orderBy = context.read<BifuSettings?>()?.commentSortDefault ?? 'score';
    _scrollCtrl.addListener(_onScroll);
    _refresh();
    unawaited(_syncEmojis());
  }

  Future<void> _syncEmojis() async {
    try {
      final added = await context.read<ZhihuRepo>().syncOfficialEmojis();
      if (added > 0 && mounted) setState(() {});
    } on Object {
      // 表情同步失败不阻断评论浏览
    }
  }

  void _insertEmoji(String placeholder) {
    final text = _inputCtrl.text;
    final sel = _inputCtrl.selection;
    final start = sel.isValid && sel.start >= 0 ? sel.start : text.length;
    final end = sel.isValid && sel.end >= 0 ? sel.end : text.length;
    final next = text.replaceRange(start, end, placeholder);
    _inputCtrl.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + placeholder.length),
    );
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    _inputCtrl.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollCtrl.hasClients || _loadMoreScheduled) return;
    if (_scrollCtrl.position.pixels >=
        _scrollCtrl.position.maxScrollExtent - 320) {
      _loadMoreScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _loadMoreScheduled = false;
        if (mounted) unawaited(_loadMore());
      });
    }
  }

  Future<void> _revealAnchor() async {
    if (!mounted) return;
    final targetId = _highlightedCommentId;
    if (targetId == null || !_items.any((c) => c.id == targetId)) return;
    for (var step = 0; step < 24; step++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !_scrollCtrl.hasClients) return;
      final ctx = _anchorKey.currentContext;
      if (ctx != null) {
        if (!ctx.mounted) return;
        await Scrollable.ensureVisible(
          ctx,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
          alignment: 0.14,
        );
        return;
      }
      final pos = _scrollCtrl.position;
      if (_scrollCtrl.offset >= pos.maxScrollExtent - 1) return;
      final next = _scrollCtrl.offset + pos.viewportDimension * 0.8;
      _scrollCtrl.jumpTo(next.clamp(0.0, pos.maxScrollExtent));
    }
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = _items.isEmpty;
      _error = null;
    });
    try {
      final repo = context.read<ZhihuRepo>();
      final anchorId = !_anchorResolved
          ? widget.anchorCommentId?.trim()
          : null;
      final shouldResolveAnchor = anchorId != null && anchorId.isNotEmpty;
      if (shouldResolveAnchor) _anchorResolved = true;

      final rootFuture = repo.fetchRootComments(
        contentType: widget.contentType,
        contentId: widget.contentId,
        orderBy: _orderBy,
      );
      ({ZhihuComment target, ZhihuComment root})? resolvedAnchor;
      var anchorFailed = false;
      if (shouldResolveAnchor) {
        try {
          resolvedAnchor = await repo.resolveCommentAnchor(anchorId);
        } on Object {
          anchorFailed = true;
        }
      }
      final page = await rootFuture;
      if (!mounted) return;

      final merged = <ZhihuComment>[];
      final seen = <String>{};
      if (resolvedAnchor != null) {
        final alreadyInPage = page.items.any(
          (c) => c.id == resolvedAnchor!.root.id,
        );
        if (!alreadyInPage && seen.add(resolvedAnchor.root.id)) {
          merged.add(resolvedAnchor.root);
        }
      }
      for (final c in page.items) {
        if (seen.add(c.id)) merged.add(c);
      }

      setState(() {
        _items
          ..clear()
          ..addAll(merged);
        _nextUrl = page.nextUrl;
        _isEnd = page.isEnd || page.nextUrl == null || page.nextUrl!.isEmpty;
        if (page.totals > 0) _totals = page.totals;
        if (resolvedAnchor != null) {
          _highlightedCommentId = resolvedAnchor.root.id;
        }
        _loading = false;
      });

      if (resolvedAnchor != null) {
        final root = resolvedAnchor.root;
        final target = resolvedAnchor.target;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          unawaited(_revealAnchor());
          if (target.id != root.id) {
            unawaited(
              openChildComments(
                context,
                rootComment: root,
                contentType: widget.contentType,
                contentId: widget.contentId,
                anchorCommentId: target.id,
                initialAnchorComment: target,
              ),
            );
          }
        });
      } else if (anchorFailed) {
        showBifuToast(context, '未能定位到原评论，已为你打开评论区');
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _error = cleanError(e);
          _loading = false;
        });
      }
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || _isEnd || _nextUrl == null) return;
    setState(() => _loadingMore = true);
    try {
      final page = await context.read<ZhihuRepo>().fetchRootComments(
        contentType: widget.contentType,
        contentId: widget.contentId,
        orderBy: _orderBy,
        nextUrl: _nextUrl,
      );
      if (!mounted) return;
      final seen = {for (final c in _items) c.id};
      setState(() {
        for (final c in page.items) {
          if (seen.add(c.id)) _items.add(c);
        }
        _nextUrl = page.nextUrl;
        _isEnd = page.isEnd || page.nextUrl == null || page.nextUrl!.isEmpty;
        _loadingMore = false;
      });
    } on Object {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<void> _toggleLike(int index) async {
    if (!context.read<AccountStore>().isLoggedIn) {
      showBifuToast(context, '请先登录后再点赞评论');
      return;
    }
    final c = _items[index];
    final nextLiked = !c.liked;
    if (nextLiked) HapticFeedback.lightImpact();
    setState(() {
      _items[index] = c.copyWith(
        liked: nextLiked,
        voteCount: (c.voteCount + (nextLiked ? 1 : -1)).clamp(0, 1 << 30),
      );
    });
    try {
      await context.read<ZhihuRepo>().toggleCommentLike(c.id, like: nextLiked);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _items[index] = c);
      showBifuToast(context, cleanError(e), level: BannerLevel.error);
    }
  }

  Future<void> _sendComment() async {
    final text = _inputCtrl.text.trim();
    if (text.isEmpty || _sending) return;
    if (!context.read<AccountStore>().isLoggedIn) {
      showBifuToast(context, '请先登录后发表评论');
      return;
    }
    setState(() => _sending = true);
    try {
      final created = await context.read<ZhihuRepo>().postComment(
        contentType: widget.contentType,
        contentId: widget.contentId,
        content: text,
        replyCommentId: _replyTarget?.id,
      );
      if (!mounted) return;
      _inputCtrl.clear();
      _inputFocus.unfocus();
      setState(() {
        _replyTarget = null;
        _showEmojiPicker = false;
        _items.insert(0, created);
        _totals++;
      });
      showBifuToast(context, '评论已发送');
    } on Object catch (e) {
      if (mounted) {
        showBifuToast(context, cleanError(e), level: BannerLevel.error);
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _openM3ReplySheet({ZhihuComment? replyTarget}) async {
    if (!context.read<AccountStore>().isLoggedIn) {
      showBifuToast(context, '请先登录后发表评论');
      return;
    }
    final accountName = context.read<AccountStore>().session.displayName;
    final submitted = await showM3CommentReplySheet(
      context,
      hintText: replyTarget != null
          ? '回复 ${replyTarget.author.name}…'
          : '以「$accountName」发表评论…',
      replyTargetName: replyTarget?.author.name,
    );
    if (!mounted || submitted == null || submitted.trim().isEmpty) return;
    _inputCtrl.text = submitted.trim();
    _replyTarget = replyTarget;
    await _sendComment();
  }

  Future<void> _showCommentActions(ZhihuComment comment) async {
    final choice = await showBifuChoices<String>(
      context,
      title: comment.author.name,
      choices: [
        const BifuChoice(value: 'reply', label: '回复这条评论'),
        if (comment.childCount > 0 || comment.childComments.isNotEmpty)
          BifuChoice(
            value: 'children',
            label: '查看全部 ${comment.childCount} 条楼中楼',
          ),
        const BifuChoice(value: 'copy', label: '复制评论内容'),
        if (comment.author.id.isNotEmpty)
          BifuChoice(
            value: 'block',
            label: '屏蔽用户「${comment.author.name}」',
            destructive: true,
          ),
      ],
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'reply':
        if (context.isM3) {
          await _openM3ReplySheet(replyTarget: comment);
        } else {
          setState(() => _replyTarget = comment);
          _inputFocus.requestFocus();
        }
      case 'children':
        await openChildComments(
          context,
          rootComment: comment,
          contentType: widget.contentType,
          contentId: widget.contentId,
        );
      case 'copy':
        await showBifuCopyDialog(context, commentPlainText(comment));
      case 'block':
        await blockCommentAuthor(context, comment);
        if (mounted) {
          setState(() {
            _items.removeWhere((c) => c.author.id == comment.author.id);
          });
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final accountName = context.select<AccountStore, String>(
      (a) => a.session.displayName,
    );
    final totalDisplay = _totals > 0 ? _totals : _items.length;
    // 融合样式没有卡片边界，条目之间留大一点才不会糊成一片。
    final merged = context.select<BifuSettings, bool>(
      (s) => s.commentStyle == CommentStyle.merged,
    );

    return BifuPage(
      title: totalDisplay > 0 ? '全部评论 (${formatCount(totalDisplay)})' : '全部评论',
      hidden: _barHidden,
      resizeToAvoidBottomInset: true,
      body: Column(
        children: [
          Expanded(
            child: _loading && _items.isEmpty
                ? const BifuLoading(label: '加载评论中…')
                : _error != null && _items.isEmpty
                ? BifuEmpty(
                    title: '评论加载失败',
                    message: _error,
                    icon: BifuGlyphs.comment,
                    action: FilledButton(
                      onPressed: _refresh,
                      child: const Text('重试'),
                    ),
                  )
                : ChromeScrollListener(
                    onHiddenChanged: (h) {
                      if (_barHidden != h) setState(() => _barHidden = h);
                    },
                    child: BifuRefresh(
                      topInset: pageTopInset(context),
                      onRefresh: () async {
                        if (_barHidden) setState(() => _barHidden = false);
                        await _refresh();
                      },
                      child: CustomScrollView(
                        controller: _scrollCtrl,
                        scrollCacheExtent: const ScrollCacheExtent.pixels(600),
                        slivers: [
                          SliverPadding(
                            padding: EdgeInsets.fromLTRB(
                              14,
                              pageTopInset(context) + 4,
                              14,
                              10,
                            ),
                            sliver: SliverToBoxAdapter(
                              child: Row(
                                children: [
                                  Text(
                                    totalDisplay > 0
                                        ? '共 ${formatCount(totalDisplay)} 条评论'
                                        : '评论列表',
                                    style: AppTextStyle.footnote
                                        .of(context, emphasized: true)
                                        .copyWith(
                                          color: scheme.onSurfaceVariant,
                                        ),
                                  ),
                                  const Spacer(),
                                  SizedBox(
                                    width: 148,
                                    child: BifuSegmentedControl<String>(
                                      value: _orderBy,
                                      onChanged: (v) {
                                        if (v == _orderBy) return;
                                        unawaited(
                                          context
                                              .read<BifuSettings?>()
                                              ?.setCommentSortDefault(v),
                                        );
                                        setState(() {
                                          _orderBy = v;
                                          _items.clear();
                                          _nextUrl = null;
                                          _isEnd = false;
                                        });
                                        if (_scrollCtrl.hasClients) {
                                          _scrollCtrl.jumpTo(0);
                                        }
                                        unawaited(_refresh());
                                      },
                                      segments: const [
                                        ('score', '按热度'),
                                        ('ts', '按时间'),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          if (_items.isEmpty)
                            const SliverFillRemaining(
                              hasScrollBody: false,
                              child: BifuEmpty(
                                title: '暂无评论',
                                message: '来做第一个发表看法的人吧',
                                icon: BifuGlyphs.comment,
                              ),
                            )
                          else ...[
                            SliverPadding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                              ),
                              sliver: SliverList.separated(
                                itemCount: _items.length,
                                separatorBuilder: (_, _) =>
                                    SizedBox(height: merged ? 18 : 10),
                                itemBuilder: (context, i) {
                                  final c = _items[i];
                                  final isHighlighted =
                                      _highlightedCommentId != null &&
                                      c.id == _highlightedCommentId;
                                  final tile = CommentTile(
                                    key: ValueKey('root-comment-${c.id}'),
                                    comment: c,
                                    highlighted: isHighlighted,
                                    mergedStyle: merged,
                                    onLike: () => _toggleLike(i),
                                    onReply: () {
                                      if (context.isM3) {
                                        unawaited(
                                          _openM3ReplySheet(replyTarget: c),
                                        );
                                      } else {
                                        setState(() => _replyTarget = c);
                                        _inputFocus.requestFocus();
                                      }
                                    },
                                    onAuthorTap: () {
                                      if (c.author.tokenOrId.isNotEmpty) {
                                        openPeople(
                                          context,
                                          tokenOrId: c.author.tokenOrId,
                                          initialName: c.author.name,
                                        );
                                      }
                                    },
                                    onOpenChildren: () => openChildComments(
                                      context,
                                      rootComment: c,
                                      contentType: widget.contentType,
                                      contentId: widget.contentId,
                                    ),
                                    onMoreTap: () => _showCommentActions(c),
                                    onImageTap: (urls, idx) =>
                                        openImageViewer(context, urls, idx),
                                  );
                                  if (!isHighlighted) return tile;
                                  return KeyedSubtree(
                                    key: _anchorKey,
                                    child: tile,
                                  );
                                },
                              ),
                            ),
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  14,
                                  10,
                                  14,
                                  20,
                                ),
                                child: _loadingMore
                                    ? const Padding(
                                        padding: EdgeInsets.symmetric(
                                          vertical: 12,
                                        ),
                                        child: Center(
                                          child: ActivityIndicator(size: 18),
                                        ),
                                      )
                                    : _isEnd
                                    ? Center(
                                        child: Text(
                                          '— 到底了 —',
                                          style: AppTextStyle.caption1
                                              .of(context)
                                              .copyWith(
                                                color: scheme.onSurfaceVariant,
                                              ),
                                        ),
                                      )
                                    : const SizedBox.shrink(),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
          ),
          if (context.isM3)
            _M3CommentReplyTriggerBar(
              hintText: '以「$accountName」发表评论…',
              onTap: () => unawaited(_openM3ReplySheet()),
            )
          else
            _CommentComposerBar(
              controller: _inputCtrl,
              focusNode: _inputFocus,
              hintText: _replyTarget != null
                  ? '回复 ${_replyTarget!.author.name}…'
                  : '以「$accountName」发表评论…',
              replyTargetName: _replyTarget?.author.name,
              onClearReply: () => setState(() => _replyTarget = null),
              showEmojiPicker: _showEmojiPicker,
              onToggleEmoji: () =>
                  setState(() => _showEmojiPicker = !_showEmojiPicker),
              onInsertEmoji: _insertEmoji,
              sending: _sending,
              onSend: _sendComment,
            ),
        ],
      ),
    );
  }
}

/// 楼中楼子评论详情页（对标 TiebaFrosted `SubPostsPage`：主评论卡片 + 卡片式子回复列表 + 底部毛玻璃内联回复栏）。
class ChildCommentPage extends StatefulWidget {
  const ChildCommentPage({
    super.key,
    required this.rootComment,
    required this.contentType,
    required this.contentId,
    this.anchorCommentId,
    this.initialAnchorComment,
  });

  final ZhihuComment rootComment;
  final ZhihuItemType contentType;
  final int contentId;

  /// 目标子评论 ID（自动加载并滚动高亮到该楼层）。
  final String? anchorCommentId;

  /// 已提前解析好的目标子评论（若超出自动翻页范围则兜底置顶展示）。
  final ZhihuComment? initialAnchorComment;

  @override
  State<ChildCommentPage> createState() => _ChildCommentPageState();
}

class _ChildCommentPageState extends State<ChildCommentPage> {
  static const _maxAnchorScanPages = 5;

  final _scrollCtrl = ScrollController();
  final _inputCtrl = TextEditingController();
  final _inputFocus = FocusNode();
  final GlobalKey _anchorKey = GlobalKey();

  late ZhihuComment _rootComment = widget.rootComment;
  final List<ZhihuComment> _children = [];
  String? _nextUrl;
  bool _isEnd = false;
  bool _loading = true;
  bool _loadingMore = false;
  bool _loadMoreScheduled = false;
  bool _sending = false;
  String? _error;
  bool _showEmojiPicker = false;
  bool _anchorScrolled = false;
  String? _highlightedCommentId;
  ZhihuComment? _replyTarget;

  @override
  void initState() {
    super.initState();
    _scrollCtrl.addListener(_onScroll);
    unawaited(_load(refresh: true));
    unawaited(_syncEmojis());
  }

  Future<void> _syncEmojis() async {
    try {
      final added = await context.read<ZhihuRepo>().syncOfficialEmojis();
      if (added > 0 && mounted) setState(() {});
    } on Object {
      // ignore
    }
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    _inputCtrl.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollCtrl.hasClients || _loadMoreScheduled) return;
    if (_scrollCtrl.position.pixels >=
            _scrollCtrl.position.maxScrollExtent - 300 &&
        !_loading &&
        !_loadingMore &&
        !_isEnd &&
        _nextUrl != null) {
      _loadMoreScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _loadMoreScheduled = false;
        if (mounted) unawaited(_load(refresh: false));
      });
    }
  }

  void _insertEmoji(String placeholder) {
    final text = _inputCtrl.text;
    final sel = _inputCtrl.selection;
    final start = sel.isValid && sel.start >= 0 ? sel.start : text.length;
    final end = sel.isValid && sel.end >= 0 ? sel.end : text.length;
    final next = text.replaceRange(start, end, placeholder);
    _inputCtrl.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + placeholder.length),
    );
  }

  Future<void> _revealAnchor() async {
    if (!mounted) return;
    final targetId = _highlightedCommentId;
    if (targetId == null || !_children.any((c) => c.id == targetId)) return;
    for (var step = 0; step < 24; step++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !_scrollCtrl.hasClients) return;
      final ctx = _anchorKey.currentContext;
      if (ctx != null) {
        if (!ctx.mounted) return;
        await Scrollable.ensureVisible(
          ctx,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
          alignment: 0.16,
        );
        return;
      }
      final pos = _scrollCtrl.position;
      if (_scrollCtrl.offset >= pos.maxScrollExtent - 1) return;
      final next = _scrollCtrl.offset + pos.viewportDimension * 0.8;
      _scrollCtrl.jumpTo(next.clamp(0.0, pos.maxScrollExtent));
    }
  }

  Future<void> _load({required bool refresh}) async {
    if (!refresh && (_loading || _loadingMore || _isEnd || _nextUrl == null)) {
      return;
    }
    if (refresh) {
      setState(() {
        _loading = _children.isEmpty;
        _error = null;
      });
    } else {
      setState(() => _loadingMore = true);
    }
    try {
      final repo = context.read<ZhihuRepo>();
      var page = await repo.fetchChildComments(
        rootCommentId: _rootComment.id,
        nextUrl: refresh ? null : _nextUrl,
      );
      if (!mounted) return;

      final anchorId = refresh ? widget.anchorCommentId?.trim() : null;
      final hasAnchor = anchorId != null && anchorId.isNotEmpty;

      if (refresh) {
        final collected = <ZhihuComment>[];
        final seen = <String>{};
        void appendAll(List<ZhihuComment> items) {
          for (final item in items) {
            if (seen.add(item.id)) collected.add(item);
          }
        }

        appendAll(page.items);
        var nextUrl = page.nextUrl;
        var isEnd = page.isEnd || nextUrl == null || nextUrl.isEmpty;

        // 跳楼定位：若目标子回复不在第一页，自动连续向后扫描最多 5 页寻找其真实楼层位置。
        if (hasAnchor) {
          var pagesLoaded = 1;
          while (!collected.any((c) => c.id == anchorId) &&
              !isEnd &&
              nextUrl != null &&
              nextUrl.isNotEmpty &&
              pagesLoaded < _maxAnchorScanPages) {
            try {
              page = await repo.fetchChildComments(
                rootCommentId: _rootComment.id,
                nextUrl: nextUrl,
              );
              if (!mounted) return;
              appendAll(page.items);
              nextUrl = page.nextUrl;
              isEnd = page.isEnd || nextUrl == null || nextUrl.isEmpty;
              pagesLoaded++;
            } on Object {
              break;
            }
          }
          // 若楼层过深仍未扫到，兜底将已解析的目标评论置于首位高亮展示。
          if (!collected.any((c) => c.id == anchorId)) {
            var fallback = widget.initialAnchorComment;
            if (fallback == null) {
              try {
                fallback = await repo.fetchCommentDetail(anchorId);
              } on Object {
                // ignore
              }
            }
            if (!mounted) return;
            if (fallback != null && seen.add(fallback.id)) {
              collected.insert(0, fallback);
            }
          }
        }

        setState(() {
          _children
            ..clear()
            ..addAll(collected);
          _nextUrl = nextUrl;
          _isEnd = isEnd;
          if (hasAnchor) _highlightedCommentId = anchorId;
          _loading = false;
          _loadingMore = false;
        });

        if (hasAnchor &&
            !_anchorScrolled &&
            _children.any((c) => c.id == anchorId)) {
          _anchorScrolled = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) unawaited(_revealAnchor());
          });
        }
      } else {
        setState(() {
          final seen = {for (final c in _children) c.id};
          for (final item in page.items) {
            if (seen.add(item.id)) _children.add(item);
          }
          _nextUrl = page.nextUrl;
          _isEnd = page.isEnd || page.nextUrl == null || page.nextUrl!.isEmpty;
          _loading = false;
          _loadingMore = false;
        });
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _error = cleanError(e);
          _loading = false;
          _loadingMore = false;
        });
      }
    }
  }

  Future<void> _toggleRootLike() async {
    if (!context.read<AccountStore>().isLoggedIn) {
      showBifuToast(context, '请先登录后再点赞评论');
      return;
    }
    final prev = _rootComment;
    final nextLiked = !prev.liked;
    if (nextLiked) HapticFeedback.lightImpact();
    setState(() {
      _rootComment = prev.copyWith(
        liked: nextLiked,
        voteCount: (prev.voteCount + (nextLiked ? 1 : -1)).clamp(0, 1 << 30),
      );
    });
    try {
      await context.read<ZhihuRepo>().toggleCommentLike(
        prev.id,
        like: nextLiked,
      );
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _rootComment = prev);
      showBifuToast(context, cleanError(e), level: BannerLevel.error);
    }
  }

  Future<void> _toggleChildLike(int index) async {
    if (!context.read<AccountStore>().isLoggedIn) {
      showBifuToast(context, '请先登录后再点赞评论');
      return;
    }
    final prev = _children[index];
    final nextLiked = !prev.liked;
    if (nextLiked) HapticFeedback.lightImpact();
    setState(() {
      _children[index] = prev.copyWith(
        liked: nextLiked,
        voteCount: (prev.voteCount + (nextLiked ? 1 : -1)).clamp(0, 1 << 30),
      );
    });
    try {
      await context.read<ZhihuRepo>().toggleCommentLike(
        prev.id,
        like: nextLiked,
      );
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _children[index] = prev);
      showBifuToast(context, cleanError(e), level: BannerLevel.error);
    }
  }

  Future<void> _sendReply() async {
    final text = _inputCtrl.text.trim();
    if (text.isEmpty || _sending) return;
    if (!context.read<AccountStore>().isLoggedIn) {
      showBifuToast(context, '请先登录后回复评论');
      return;
    }
    setState(() => _sending = true);
    try {
      final created = await context.read<ZhihuRepo>().postComment(
        contentType: widget.contentType,
        contentId: widget.contentId,
        content: text,
        replyCommentId: (_replyTarget ?? _rootComment).id,
      );
      if (!mounted) return;
      _inputCtrl.clear();
      _inputFocus.unfocus();
      setState(() {
        _replyTarget = null;
        _showEmojiPicker = false;
        _children.add(created);
      });
      showBifuToast(context, '回复已发送');
    } on Object catch (e) {
      if (mounted) {
        showBifuToast(context, cleanError(e), level: BannerLevel.error);
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _openM3ChildReplySheet({ZhihuComment? replyTarget}) async {
    if (!context.read<AccountStore>().isLoggedIn) {
      showBifuToast(context, '请先登录后回复评论');
      return;
    }
    final target = replyTarget ?? _rootComment;
    final submitted = await showM3CommentReplySheet(
      context,
      hintText: '回复 ${target.author.name}…',
      replyTargetName: target.author.name,
    );
    if (!mounted || submitted == null || submitted.trim().isEmpty) return;
    _inputCtrl.text = submitted.trim();
    _replyTarget = replyTarget;
    await _sendReply();
  }

  Future<void> _showSubCommentActions(ZhihuComment comment) async {
    final choice = await showBifuChoices<String>(
      context,
      title: comment.author.name,
      choices: [
        const BifuChoice(value: 'reply', label: '回复这条评论'),
        const BifuChoice(value: 'copy', label: '复制评论内容'),
        if (comment.author.id.isNotEmpty)
          BifuChoice(
            value: 'block',
            label: '屏蔽用户「${comment.author.name}」',
            destructive: true,
          ),
      ],
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'reply':
        if (context.isM3) {
          await _openM3ChildReplySheet(replyTarget: comment);
        } else {
          setState(() => _replyTarget = comment);
          _inputFocus.requestFocus();
        }
      case 'copy':
        await showBifuCopyDialog(context, commentPlainText(comment));
      case 'block':
        await blockCommentAuthor(context, comment);
        if (mounted) {
          setState(() {
            _children.removeWhere((c) => c.author.id == comment.author.id);
          });
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final replyTotal = _rootComment.childCount > _children.length
        ? _rootComment.childCount
        : _children.length;
    final merged = context.select<BifuSettings, bool>(
      (s) => s.commentStyle == CommentStyle.merged,
    );

    return BifuPage(
      title: replyTotal > 0 ? '全部回复 (${formatCount(replyTotal)})' : '评论详情',
      resizeToAvoidBottomInset: true,
      body: Column(
        children: [
          Expanded(
            child: BifuRefresh(
              topInset: pageTopInset(context),
              onRefresh: () => _load(refresh: true),
              child: CustomScrollView(
                controller: _scrollCtrl,
                scrollCacheExtent: const ScrollCacheExtent.pixels(600),
                slivers: [
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      14,
                      pageTopInset(context) + 4,
                      14,
                      0,
                    ),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          CommentTile(
                            comment: _rootComment,
                            isFloorOwner: true,
                            showChildrenPreview: false,
                            mergedStyle: merged,
                            onLike: _toggleRootLike,
                            onReply: () {
                              if (context.isM3) {
                                unawaited(_openM3ChildReplySheet());
                              } else {
                                setState(() => _replyTarget = null);
                                _inputFocus.requestFocus();
                              }
                            },
                            onAuthorTap: () {
                              if (_rootComment.author.tokenOrId.isNotEmpty) {
                                openPeople(
                                  context,
                                  tokenOrId: _rootComment.author.tokenOrId,
                                  initialName: _rootComment.author.name,
                                );
                              }
                            },
                            onImageTap: (urls, idx) =>
                                openImageViewer(context, urls, idx),
                          ),
                          const SizedBox(height: 12),
                          Padding(
                            padding: const EdgeInsets.only(left: 4, bottom: 8),
                            child: Text(
                              '共 ${formatCount(replyTotal)} 条楼中楼回复',
                              style: AppTextStyle.footnote
                                  .of(context, emphasized: true)
                                  .copyWith(color: scheme.onSurfaceVariant),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_loading && _children.isEmpty)
                    const SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: 32),
                        child: BifuLoading(label: '加载楼中楼…'),
                      ),
                    )
                  else if (_error != null && _children.isEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 28,
                        ),
                        child: BifuEmpty(
                          title: '加载失败',
                          message: _error,
                          icon: BifuGlyphs.comment,
                          action: FilledButton(
                            onPressed: () => _load(refresh: true),
                            child: const Text('重试'),
                          ),
                        ),
                      ),
                    )
                  else if (_children.isEmpty)
                    const SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 36,
                        ),
                        child: BifuEmpty(
                          title: '暂无楼中楼回复',
                          icon: BifuGlyphs.comment,
                        ),
                      ),
                    )
                  else ...[
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      sliver: SliverList.separated(
                        itemCount: _children.length,
                        separatorBuilder: (_, _) =>
                            SizedBox(height: merged ? 16 : 8),
                        itemBuilder: (context, i) {
                          final c = _children[i];
                          final isFloorOwner = c.author.isSameUser(
                            _rootComment.author,
                          );
                          final replyToIsFloorOwner =
                              c.replyToAuthor != null &&
                              c.replyToAuthor!.isSameUser(_rootComment.author);
                          final isHighlighted =
                              _highlightedCommentId != null &&
                              c.id == _highlightedCommentId;
                          final tile = SubCommentTile(
                            key: ValueKey('sub-comment-${c.id}'),
                            comment: c,
                            isFloorOwner: isFloorOwner,
                            replyToIsFloorOwner: replyToIsFloorOwner,
                            highlighted: isHighlighted,
                            mergedStyle: merged,
                            onLike: () => _toggleChildLike(i),
                            onReply: () {
                              if (context.isM3) {
                                unawaited(
                                  _openM3ChildReplySheet(replyTarget: c),
                                );
                              } else {
                                setState(() => _replyTarget = c);
                                _inputFocus.requestFocus();
                              }
                            },
                            onAuthorTap: () {
                              if (c.author.tokenOrId.isNotEmpty) {
                                openPeople(
                                  context,
                                  tokenOrId: c.author.tokenOrId,
                                  initialName: c.author.name,
                                );
                              }
                            },
                            onMoreTap: () => _showSubCommentActions(c),
                            onImageTap: (urls, idx) =>
                                openImageViewer(context, urls, idx),
                          );
                          if (!isHighlighted) return tile;
                          return KeyedSubtree(key: _anchorKey, child: tile);
                        },
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 10, 14, 20),
                        child: _loadingMore
                            ? const Padding(
                                padding: EdgeInsets.symmetric(vertical: 12),
                                child: Center(
                                  child: ActivityIndicator(size: 18),
                                ),
                              )
                            : _isEnd
                            ? Center(
                                child: Text(
                                  '— 到底了 —',
                                  style: AppTextStyle.caption1
                                      .of(context)
                                      .copyWith(color: scheme.onSurfaceVariant),
                                ),
                              )
                            : const SizedBox.shrink(),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (context.isM3)
            _M3CommentReplyTriggerBar(
              hintText: '回复 ${_rootComment.author.name}…',
              onTap: () => unawaited(_openM3ChildReplySheet()),
            )
          else
            _CommentComposerBar(
              controller: _inputCtrl,
              focusNode: _inputFocus,
              hintText: _replyTarget != null
                  ? '回复 ${_replyTarget!.author.name}…'
                  : '回复 ${_rootComment.author.name}…',
              replyTargetName: _replyTarget?.author.name,
              onClearReply: () => setState(() => _replyTarget = null),
              showEmojiPicker: _showEmojiPicker,
              onToggleEmoji: () =>
                  setState(() => _showEmojiPicker = !_showEmojiPicker),
              onInsertEmoji: _insertEmoji,
              sending: _sending,
              onSend: _sendReply,
            ),
        ],
      ),
    );
  }
}

/// 评论页 / 楼中楼页共用底部毛玻璃回复输入栏（含知乎官方表情键盘）。
class _CommentComposerBar extends StatelessWidget {
  const _CommentComposerBar({
    required this.controller,
    required this.focusNode,
    required this.hintText,
    required this.replyTargetName,
    required this.onClearReply,
    required this.showEmojiPicker,
    required this.onToggleEmoji,
    required this.onInsertEmoji,
    required this.sending,
    required this.onSend,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String hintText;
  final String? replyTargetName;
  final VoidCallback onClearReply;
  final bool showEmojiPicker;
  final VoidCallback onToggleEmoji;
  final ValueChanged<String> onInsertEmoji;
  final bool sending;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return BifuBlurBar(
      child: Container(
        padding: EdgeInsets.fromLTRB(12, 8, 10, bottomInset + 8),
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(
              color: scheme.outlineVariant.withValues(alpha: 0.4),
              width: 0.5,
            ),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (replyTargetName != null && replyTargetName!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 6, left: 2, right: 2),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '回复 $replyTargetName',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.caption1
                            .of(context, emphasized: true)
                            .copyWith(color: scheme.primary),
                      ),
                    ),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: onClearReply,
                      child: Padding(
                        padding: const EdgeInsets.all(2),
                        child: GlyphIcon(
                          Glyphs.close,
                          size: 15,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            Row(
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onToggleEmoji,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Image.asset(
                      kBundledZhihuEmojis['[微笑]']!,
                      width: 24,
                      height: 24,
                    ),
                  ),
                ),
                Expanded(
                  child: TextField(
                    controller: controller,
                    focusNode: focusNode,
                    textInputAction: TextInputAction.send,
                    decoration: InputDecoration(hintText: hintText),
                    onSubmitted: (_) => onSend(),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  onPressed: sending ? null : onSend,
                  tooltip: '发送',
                  icon: sending
                      ? const ActivityIndicator(size: 16)
                      : GlyphIcon(
                          BifuGlyphs.paperPlane,
                          size: 20,
                          color: scheme.primary,
                        ),
                ),
              ],
            ),
            if (showEmojiPicker) ...[
              const SizedBox(height: 8),
              SizedBox(
                height: 164,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    // 手机恒 7 列（逐像素不变）；平板右栏或内容列变宽后按每格 44dp
                    // 重算，别把表情拉成一个个大方块。
                    final columns = constraints.maxWidth < 600
                        ? 7
                        : gridColumnsFor(
                            constraints.maxWidth,
                            minTile: 44,
                            min: 7,
                            max: 14,
                          );
                    return GridView.builder(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns,
                        mainAxisSpacing: 6,
                        crossAxisSpacing: 6,
                      ),
                      itemCount: ZhihuEmojiCache.instance.allPlaceholders.length,
                      itemBuilder: (context, idx) {
                        final placeholder =
                            ZhihuEmojiCache.instance.allPlaceholders[idx];
                        final resolved = ZhihuEmojiCache.instance.resolve(
                          placeholder,
                        );
                        return GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => onInsertEmoji(placeholder),
                          child: Center(
                            child: resolved.assetPath != null
                                ? Image.asset(
                                    resolved.assetPath!,
                                    width: 28,
                                    height: 28,
                                    fit: BoxFit.contain,
                                  )
                                : Image.file(
                                    File(resolved.filePath!),
                                    width: 28,
                                    height: 28,
                                    fit: BoxFit.contain,
                                  ),
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// M3 模式下评论页底部的胶囊触发栏：点按拉起带 Drag Handle 的 `showM3ModalBottomSheet`。
class _M3CommentReplyTriggerBar extends StatelessWidget {
  const _M3CommentReplyTriggerBar({
    required this.hintText,
    required this.onTap,
  });

  final String hintText;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return Container(
      color: scheme.surfaceContainer,
      padding: EdgeInsets.fromLTRB(14, 10, 14, bottomInset + 10),
      child: PressSurface(
        key: const ValueKey('m3-comment-reply-trigger'),
        fill: scheme.surfaceContainerHigh,
        shape: styleShape(context, AppCorner.full, isFull: true),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        onPressed: onTap,
        child: Row(
          children: [
            GlyphIcon(
              BifuGlyphs.edit,
              size: 17,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                hintText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.subheadline
                    .of(context)
                    .copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// M3 ModalBottomSheet 回复面板（28dp 顶角 + Drag Handle + 官方表情键盘）。
Future<String?> showM3CommentReplySheet(
  BuildContext context, {
  required String hintText,
  String? replyTargetName,
}) {
  return showM3ModalBottomSheet<String>(
    context: context,
    builder: (sheetContext) => _M3CommentReplySheetBody(
      hintText: hintText,
      replyTargetName: replyTargetName,
    ),
  );
}

class _M3CommentReplySheetBody extends StatefulWidget {
  const _M3CommentReplySheetBody({
    required this.hintText,
    this.replyTargetName,
  });

  final String hintText;
  final String? replyTargetName;

  @override
  State<_M3CommentReplySheetBody> createState() =>
      _M3CommentReplySheetBodyState();
}

class _M3CommentReplySheetBodyState extends State<_M3CommentReplySheetBody> {
  final _ctrl = TextEditingController();
  bool _showEmoji = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _insertEmoji(String placeholder) {
    final text = _ctrl.text;
    final sel = _ctrl.selection;
    final start = sel.isValid && sel.start >= 0 ? sel.start : text.length;
    final end = sel.isValid && sel.end >= 0 ? sel.end : text.length;
    final next = text.replaceRange(start, end, placeholder);
    _ctrl.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + placeholder.length),
    );
  }

  void _submit() {
    final text = _ctrl.text.trim();
    if (text.isEmpty) return;
    Navigator.of(context).pop(text);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final bottomInset =
        MediaQuery.viewInsetsOf(context).bottom +
        MediaQuery.paddingOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 4, 16, bottomInset + 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.replyTargetName != null &&
              widget.replyTargetName!.isNotEmpty) ...[
            Text(
              '回复 ${widget.replyTargetName}',
              style: AppTextStyle.footnote
                  .of(context, emphasized: true)
                  .copyWith(color: scheme.primary),
            ),
            const SizedBox(height: 8),
          ],
          TextField(
            controller: _ctrl,
            autofocus: true,
            minLines: 2,
            maxLines: 5,
            textInputAction: TextInputAction.newline,
            decoration: InputDecoration(hintText: widget.hintText),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _showEmoji = !_showEmoji),
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Image.asset(
                    kBundledZhihuEmojis['[微笑]']!,
                    width: 24,
                    height: 24,
                  ),
                ),
              ),
              const Spacer(),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('取消'),
              ),
              const SizedBox(width: 8),
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _ctrl,
                builder: (context, value, _) => FilledButton(
                  onPressed: value.text.trim().isEmpty ? null : _submit,
                  child: const Text('发送'),
                ),
              ),
            ],
          ),
          if (_showEmoji) ...[
            const SizedBox(height: 8),
            SizedBox(
              height: 156,
              child: GridView.builder(
                padding: const EdgeInsets.symmetric(vertical: 4),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 7,
                  mainAxisSpacing: 6,
                  crossAxisSpacing: 6,
                ),
                itemCount: ZhihuEmojiCache.instance.allPlaceholders.length,
                itemBuilder: (context, idx) {
                  final placeholder =
                      ZhihuEmojiCache.instance.allPlaceholders[idx];
                  final resolved = ZhihuEmojiCache.instance.resolve(
                    placeholder,
                  );
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _insertEmoji(placeholder),
                    child: Center(
                      child: resolved.assetPath != null
                          ? Image.asset(
                              resolved.assetPath!,
                              width: 28,
                              height: 28,
                              fit: BoxFit.contain,
                            )
                          : Image.file(
                              File(resolved.filePath!),
                              width: 28,
                              height: 28,
                              fit: BoxFit.contain,
                            ),
                    ),
                  );
                },
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 快捷屏蔽评论作者扩展入口。
Future<void> blockCommentAuthor(
  BuildContext context,
  ZhihuComment comment,
) async {
  await context.read<FilterEngine>().blockUser(
    comment.author.id,
    comment.author.name,
  );
  if (context.mounted) showBifuToast(context, '已屏蔽用户「${comment.author.name}」');
}
