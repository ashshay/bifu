import 'dart:async';
import 'dart:io';

import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../core/comment_tree.dart';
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
import '../widgets/emoji_panel.dart';
import '../widgets/glyphs.dart';
import '../widgets/refresh.dart';
import '../widgets/threaded_comment.dart';

/// 全部评论页（对标 TiebaFrosted 卡片式楼中楼风格：独立圆角卡片 + 嵌套楼中楼预览 + 分段排序 + 底部毛玻璃输入栏）。
class CommentPage extends StatefulWidget {
  const CommentPage({
    super.key,
    required this.contentType,
    required this.contentId,
    this.totalCount = 0,
    this.anchorCommentId,
    this.segment,
  });

  final ZhihuItemType contentType;
  final int contentId;
  final int totalCount;

  /// 从通知点击被回复消息进入时携带的锚点评论 ID（自动定位到主评论或直达楼中楼对应楼层）。
  final String? anchorCommentId;

  /// 非空时本页是「划线评论」：拉取并发表该正文片段下的段评。
  final ZhihuSegmentTarget? segment;

  @override
  State<CommentPage> createState() => _CommentPageState();
}

class _CommentPageState extends State<CommentPage>
    with KeyboardHeightCapture<CommentPage> {
  final _scrollCtrl = ScrollController();
  final _inputCtrl = TextEditingController();
  final _inputFocus = FocusNode();
  static const _maxConcurrentPreviews = 2;

  final GlobalKey _anchorKey = GlobalKey();
  final List<ZhihuComment> _items = [];
  final Map<String, List<ZhihuComment>> _expandedPreviews = {};
  final Set<String> _loadingPreviews = {};
  final Set<String> _failedPreviews = {};
  final List<ZhihuComment> _autoPreviewQueue = [];
  final Set<String> _queuedPreviewIds = {};
  bool _previewDrainScheduled = false;
  int _activePreviewFetches = 0;
  int _previewSeq = 0;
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
  late ZhihuSegmentTarget? _segment;

  @override
  void initState() {
    super.initState();
    _totals = widget.totalCount;
    _segment = widget.segment;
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

  /// 表情面板与键盘互相接替：展开表情先收起键盘，收起表情再唤起键盘，
  /// 面板高度按最近一次键盘高度撑开，切换时上方输入区不跳动。
  void _toggleEmojiPicker() {
    final show = !_showEmojiPicker;
    setState(() => _showEmojiPicker = show);
    if (show) {
      _inputFocus.unfocus();
    } else {
      _inputFocus.requestFocus();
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
      // 新划的片段还没有 segmentId，服务端尚未创建它：此时没有段评可拉，
      // 绝不能退化成拉取整篇内容的全部评论。用户输入的内容发送时才会创建划线。
      if (_segment != null && !_segment!.hasSegmentId) {
        if (mounted) {
          setState(() {
            _items.clear();
            _nextUrl = null;
            _isEnd = true;
            _totals = 0;
            _loading = false;
          });
        }
        return;
      }
      final anchorId = !_anchorResolved
          ? widget.anchorCommentId?.trim()
          : null;
      final shouldResolveAnchor = anchorId != null && anchorId.isNotEmpty;
      if (shouldResolveAnchor) _anchorResolved = true;

      final rootFuture = repo.fetchRootComments(
        contentType: widget.contentType,
        contentId: widget.contentId,
        orderBy: _orderBy,
        segmentId: _segment?.hasSegmentId == true ? _segment!.segmentId : null,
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
        _previewSeq++;
        _expandedPreviews.clear();
        _loadingPreviews.clear();
        _failedPreviews.clear();
        _autoPreviewQueue.clear();
        _queuedPreviewIds.clear();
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
    if (_segment != null && !_segment!.hasSegmentId) return;
    setState(() => _loadingMore = true);
    try {
      final page = await context.read<ZhihuRepo>().fetchRootComments(
        contentType: widget.contentType,
        contentId: widget.contentId,
        orderBy: _orderBy,
        nextUrl: _nextUrl,
        segmentId: _segment?.hasSegmentId == true ? _segment!.segmentId : null,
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

  void _enqueueAutoPreview(ZhihuComment root) {
    if (root.id.isEmpty || root.childCount <= root.childComments.length) {
      return;
    }
    if (_expandedPreviews.containsKey(root.id) ||
        _loadingPreviews.contains(root.id) ||
        _failedPreviews.contains(root.id) ||
        _queuedPreviewIds.contains(root.id)) {
      return;
    }
    _queuedPreviewIds.add(root.id);
    _autoPreviewQueue.add(root);
    if (_previewDrainScheduled) return;
    _previewDrainScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _previewDrainScheduled = false;
      if (mounted) _drainAutoPreviewQueue();
    });
  }

  void _drainAutoPreviewQueue() {
    while (mounted &&
        _activePreviewFetches < _maxConcurrentPreviews &&
        _autoPreviewQueue.isNotEmpty) {
      final root = _autoPreviewQueue.removeAt(0);
      _queuedPreviewIds.remove(root.id);
      if (_expandedPreviews.containsKey(root.id) ||
          _loadingPreviews.contains(root.id) ||
          _failedPreviews.contains(root.id)) {
        continue;
      }
      unawaited(_expandSubPreview(root, fromAuto: true));
    }
  }

  Future<void> _expandSubPreview(
    ZhihuComment root, {
    bool fromAuto = false,
  }) async {
    if (root.id.isEmpty ||
        _expandedPreviews.containsKey(root.id) ||
        _loadingPreviews.contains(root.id)) {
      return;
    }
    final seq = _previewSeq;
    _failedPreviews.remove(root.id);
    _activePreviewFetches++;
    setState(() => _loadingPreviews.add(root.id));
    try {
      final page = await context.read<ZhihuRepo>().fetchChildComments(
        rootCommentId: root.id,
        orderBy: 'score',
        applyBlockFilter: false,
      );
      if (!mounted || seq != _previewSeq) return;
      final merged = <ZhihuComment>[];
      final seen = <String>{};
      for (final c in [...root.childComments, ...page.items]) {
        if (c.id.isEmpty || seen.add(c.id)) merged.add(c);
      }
      setState(() {
        _expandedPreviews[root.id] = merged;
        _loadingPreviews.remove(root.id);
      });
    } on Object catch (e) {
      if (!mounted || seq != _previewSeq) return;
      setState(() {
        _loadingPreviews.remove(root.id);
        _failedPreviews.add(root.id);
      });
      if (!fromAuto) {
        showBifuToast(context, cleanError(e), level: BannerLevel.error);
      }
    } finally {
      _activePreviewFetches = (_activePreviewFetches - 1).clamp(0, 999);
      if (mounted) _drainAutoPreviewQueue();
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

  /// 给当前正文划线点赞 / 取消点赞（官方 `segment_reaction`）。
  Future<void> _toggleSegmentLike() async {
    final current = _segment;
    if (current == null) return;
    if (!current.hasSegmentId) {
      showBifuToast(context, '发表评论后即可为这条划线点赞');
      return;
    }
    if (!context.read<AccountStore>().isLoggedIn) {
      showBifuToast(context, '请先登录后再点赞划线');
      return;
    }
    final nextLike = !current.isLike;
    setState(() {
      _segment = current.copyWith(
        isLike: nextLike,
        likeCount: (current.likeCount + (nextLike ? 1 : -1)).clamp(0, 1 << 30),
      );
    });
    try {
      final updated = await context.read<ZhihuRepo>().toggleSegmentReaction(
        contentType: widget.contentType,
        contentId: widget.contentId,
        target: current,
        like: nextLike,
      );
      if (!mounted) return;
      setState(() {
        _segment = current.copyWith(
          segmentId: updated.segmentId.isEmpty
              ? current.segmentId
              : updated.segmentId,
          isLike: updated.isLike,
          likeCount: updated.likeCount,
        );
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _segment = current);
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
        segment: _segment,
      );
      if (!mounted) return;
      _inputCtrl.clear();
      _inputFocus.unfocus();
      setState(() {
        _replyTarget = null;
        _showEmojiPicker = false;
        _items.insert(0, created);
        _totals++;
        final current = _segment;
        if (current != null) {
          _segment = current.copyWith(commentCount: current.commentCount + 1);
        }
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
      actionIcons: true,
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
    final segment = _segment;
    final isSegment = segment != null;
    // 融合样式没有卡片边界，条目之间留大一点才不会糊成一片。
    final merged = context.select<BifuSettings, bool>(
      (s) => s.commentStyle == CommentStyle.merged,
    );
    final threaded = context.select<BifuSettings, bool>(
      (s) => s.commentThreaded,
    );

    final emojiHeight = emojiPanelHeight(
      164,
      MediaQuery.paddingOf(context).bottom,
    );
    final composerReserve =
        MediaQuery.paddingOf(context).bottom +
        (context.isM3 ? 72.0 : 76.0) +
        (_replyTarget != null && !context.isM3 ? 24.0 : 0.0) +
        (_showEmojiPicker && !context.isM3 ? emojiHeight + 8.0 : 0.0);

    return BifuPage(
      title: isSegment
          ? (totalDisplay > 0
                ? '划线评论 (${formatCount(totalDisplay)})'
                : '划线评论')
          : (totalDisplay > 0
                ? '全部评论 (${formatCount(totalDisplay)})'
                : '全部评论'),
      hidden: _barHidden,
      resizeToAvoidBottomInset: true,
      body: Stack(
        children: [
          Positioned.fill(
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
                          if (segment != null)
                            SliverPadding(
                              padding: EdgeInsets.fromLTRB(
                                14,
                                pageTopInset(context) + 4,
                                14,
                                0,
                              ),
                              sliver: SliverToBoxAdapter(
                                child: _SegmentQuoteCard(
                                  segment: segment,
                                  onLike: _toggleSegmentLike,
                                ),
                              ),
                            ),
                          SliverPadding(
                            padding: EdgeInsets.fromLTRB(
                              14,
                              segment != null ? 10 : pageTopInset(context) + 4,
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
                            SliverFillRemaining(
                              hasScrollBody: false,
                              child: BifuEmpty(
                                title: '暂无评论',
                                message: isSegment
                                    ? '来发表第一条划线评论吧'
                                    : '来做第一个发表看法的人吧',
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
                                  if (c.childCount > c.childComments.length) {
                                    _enqueueAutoPreview(c);
                                  }
                                  final isHighlighted =
                                      _highlightedCommentId != null &&
                                      c.id == _highlightedCommentId;
                                  final tile = CommentTile(
                                    key: ValueKey('root-comment-${c.id}'),
                                    comment: c,
                                    highlighted: isHighlighted,
                                    mergedStyle: merged,
                                    threadedStyle: threaded,
                                    previewChildren: _expandedPreviews[c.id],
                                    loadingPreview: _loadingPreviews.contains(
                                      c.id,
                                    ),
                                    onExpandPreview:
                                        (c.childCount > c.childComments.length)
                                        ? () => unawaited(
                                            _expandSubPreview(c, fromAuto: false),
                                          )
                                        : null,
                                    isCommentBlocked: context
                                        .read<FilterEngine>()
                                        .isCommentBlocked,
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
                                padding: EdgeInsets.fromLTRB(
                                  14,
                                  10,
                                  14,
                                  composerReserve + 16,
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
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: context.isM3
                ? _M3CommentReplyTriggerBar(
                    hintText: '以「$accountName」发表评论…',
                    onTap: () => unawaited(_openM3ReplySheet()),
                  )
                : _CommentComposerBar(
                    controller: _inputCtrl,
                    focusNode: _inputFocus,
                    hintText: _replyTarget != null
                        ? '回复 ${_replyTarget!.author.name}…'
                        : isSegment
                        ? '以「$accountName」发表划线评论…'
                        : '以「$accountName」发表评论…',
                    replyTargetName: _replyTarget?.author.name,
                    onClearReply: () => setState(() => _replyTarget = null),
                    showEmojiPicker: _showEmojiPicker,
                    emojiPanelHeight: emojiHeight,
                    onToggleEmoji: () => _toggleEmojiPicker(),
                    onInsertEmoji: _insertEmoji,
                    sending: _sending,
                    onSend: _sendComment,
                  ),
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

class _ChildCommentPageState extends State<ChildCommentPage>
    with KeyboardHeightCapture<ChildCommentPage> {
  static const _maxAnchorScanPages = 5;
  static const int _autoFetchCap = 100;
  static const Duration _autoFetchDelay = Duration(milliseconds: 150);

  final _scrollCtrl = ScrollController();
  final _inputCtrl = TextEditingController();
  final _inputFocus = FocusNode();
  final GlobalKey _anchorKey = GlobalKey();

  late ZhihuComment _rootComment = widget.rootComment;
  final List<ZhihuComment> _rawChildren = [];
  final Set<String> _collapsedIds = {};
  final List<String> _focusStack = [];
  String _orderBy = 'score';
  String? _nextUrl;
  bool _isEnd = false;
  bool _loading = true;
  bool _loadingMore = false;
  bool _loadMoreScheduled = false;
  bool _autoFetching = false;
  double _autoFetchProgress = 0;
  int _loadGeneration = 0;
  bool _sending = false;
  String? _error;
  bool _showEmojiPicker = false;
  bool _anchorScrolled = false;
  bool _anchorFocusApplied = false;
  String? _highlightedCommentId;
  ZhihuComment? _replyTarget;
  int _lastMaxDepth = CommentTreeBuilder.phoneMaxDepth;

  @override
  void initState() {
    super.initState();
    _orderBy = context.read<BifuSettings?>()?.commentSortDefault ?? 'score';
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
    _loadGeneration++;
    _scrollCtrl.dispose();
    _inputCtrl.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  bool _isCommentBlocked(ZhihuComment comment) {
    final filter = context.read<FilterEngine?>();
    return filter?.isCommentBlocked(comment) ?? false;
  }

  List<ZhihuComment> _flatVisibleChildren() =>
      _rawChildren.where((c) => !_isCommentBlocked(c)).toList();

  void _onScroll() {
    if (!_scrollCtrl.hasClients || _loadMoreScheduled) return;
    if (_scrollCtrl.position.pixels >=
            _scrollCtrl.position.maxScrollExtent - 300 &&
        !_loading &&
        !_loadingMore &&
        !_autoFetching &&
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

  void _toggleEmojiPicker() {
    final show = !_showEmojiPicker;
    setState(() => _showEmojiPicker = show);
    if (show) {
      _inputFocus.unfocus();
    } else {
      _inputFocus.requestFocus();
    }
  }

  Future<void> _revealAnchor() async {
    if (!mounted) return;
    final targetId = _highlightedCommentId;
    if (targetId == null || !_rawChildren.any((c) => c.id == targetId)) return;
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

  double _computeAutoProgress(int loadedCount) {
    final total = _rootComment.childCount > 0
        ? _rootComment.childCount.clamp(1, _autoFetchCap)
        : _autoFetchCap;
    return (loadedCount / total).clamp(0.0, 1.0);
  }

  Future<void> _autoFillThreadPages(int generation) async {
    if (!mounted || generation != _loadGeneration) return;
    final repo = context.read<ZhihuRepo>();
    setState(() {
      _autoFetching = true;
      _autoFetchProgress = _computeAutoProgress(_rawChildren.length);
    });
    try {
      while (mounted &&
          generation == _loadGeneration &&
          !_isEnd &&
          _nextUrl != null &&
          _nextUrl!.isNotEmpty &&
          _rawChildren.length < _autoFetchCap) {
        await Future<void>.delayed(_autoFetchDelay);
        if (!mounted || generation != _loadGeneration) break;
        final page = await repo.fetchChildComments(
          rootCommentId: _rootComment.id,
          orderBy: _orderBy,
          nextUrl: _nextUrl,
          applyBlockFilter: false,
        );
        if (!mounted || generation != _loadGeneration) break;
        final seen = {for (final c in _rawChildren) c.id};
        var added = 0;
        for (final item in page.items) {
          if (seen.add(item.id)) {
            _rawChildren.add(item);
            added++;
          }
        }
        final nextUrl = page.nextUrl;
        final isEnd =
            page.isEnd || nextUrl == null || nextUrl.isEmpty || added == 0;
        setState(() {
          _nextUrl = nextUrl;
          _isEnd = isEnd;
          _autoFetchProgress = isEnd ? 1.0 : _computeAutoProgress(_rawChildren.length);
        });
      }
    } on Object {
      // 后台自动拉齐失败时静默停下，保留已加载回复供继续浏览与手动上拉翻页。
    } finally {
      if (mounted && generation == _loadGeneration) {
        setState(() {
          _autoFetching = false;
          _autoFetchProgress = _isEnd ? 1.0 : _computeAutoProgress(_rawChildren.length);
        });
      }
    }
  }

  void _applyAnchorExpandAndFocus(String anchorId) {
    final tree = CommentTreeBuilder.build(
      rawComments: _rawChildren,
      rootCommentId: _rootComment.id,
      rootAuthor: _rootComment.author,
      orderBy: _orderBy,
      maxVisualDepth: _lastMaxDepth,
      isBlocked: _isCommentBlocked,
    );
    final ancestors = tree.ancestorsById[anchorId];
    if (ancestors != null) {
      for (final aid in ancestors) {
        _collapsedIds.remove(aid);
      }
    }
    _collapsedIds.remove(anchorId);
    if (!_anchorFocusApplied) {
      _anchorFocusApplied = true;
      final neededFocus = tree.focusStackForAnchor(
        anchorId,
        maxVisualDepth: _lastMaxDepth,
      );
      if (neededFocus.isNotEmpty) {
        _focusStack
          ..clear()
          ..addAll(neededFocus);
      }
    }
  }

  Future<void> _load({required bool refresh}) async {
    if (!refresh &&
        (_loading || _loadingMore || _autoFetching || _isEnd || _nextUrl == null)) {
      return;
    }
    final generation = refresh ? ++_loadGeneration : _loadGeneration;
    final threaded = context.read<BifuSettings?>()?.commentThreaded ?? true;
    if (refresh) {
      setState(() {
        _loading = _rawChildren.isEmpty;
        _error = null;
        _autoFetching = false;
        _autoFetchProgress = 0;
        _focusStack.clear();
        _anchorFocusApplied = false;
      });
    } else {
      setState(() => _loadingMore = true);
    }
    try {
      final repo = context.read<ZhihuRepo>();
      var page = await repo.fetchChildComments(
        rootCommentId: _rootComment.id,
        orderBy: _orderBy,
        nextUrl: refresh ? null : _nextUrl,
        applyBlockFilter: false,
      );
      if (!mounted || generation != _loadGeneration) return;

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
                orderBy: _orderBy,
                nextUrl: nextUrl,
                applyBlockFilter: false,
              );
              if (!mounted || generation != _loadGeneration) return;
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
            if (!mounted || generation != _loadGeneration) return;
            if (fallback != null && seen.add(fallback.id)) {
              collected.insert(0, fallback);
            }
          }
        }

        setState(() {
          _rawChildren
            ..clear()
            ..addAll(collected);
          _nextUrl = nextUrl;
          _isEnd = isEnd;
          if (hasAnchor) {
            _highlightedCommentId = anchorId;
            if (threaded) _applyAnchorExpandAndFocus(anchorId);
          }
          _loading = false;
          _loadingMore = false;
          _autoFetchProgress = isEnd ? 1.0 : _computeAutoProgress(collected.length);
        });

        if (hasAnchor &&
            !_anchorScrolled &&
            _rawChildren.any((c) => c.id == anchorId)) {
          _anchorScrolled = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) unawaited(_revealAnchor());
          });
        }

        // 分级自动拉齐：线程模式下 ≤ 100 条后台节流拉齐并在顶部展示细进度条。
        if (threaded &&
            !_isEnd &&
            _nextUrl != null &&
            _nextUrl!.isNotEmpty &&
            _rawChildren.length < _autoFetchCap) {
          unawaited(_autoFillThreadPages(generation));
        }
      } else {
        setState(() {
          final seen = {for (final c in _rawChildren) c.id};
          for (final item in page.items) {
            if (seen.add(item.id)) _rawChildren.add(item);
          }
          _nextUrl = page.nextUrl;
          _isEnd = page.isEnd || page.nextUrl == null || page.nextUrl!.isEmpty;
          _loading = false;
          _loadingMore = false;
        });
      }
    } on Object catch (e) {
      if (mounted && generation == _loadGeneration) {
        setState(() {
          _error = cleanError(e);
          _loading = false;
          _loadingMore = false;
        });
      }
    }
  }

  void _toggleThreadedMode(bool currentThreaded) {
    final next = !currentThreaded;
    unawaited(context.read<BifuSettings?>()?.setCommentThreaded(next));
    if (!next) {
      _loadGeneration++;
      setState(() {
        _autoFetching = false;
        _focusStack.clear();
      });
    } else {
      if (!_isEnd &&
          _nextUrl != null &&
          _nextUrl!.isNotEmpty &&
          _rawChildren.length < _autoFetchCap &&
          !_autoFetching) {
        unawaited(_autoFillThreadPages(_loadGeneration));
      }
    }
  }

  void _switchOrderBy(String next) {
    if (next == _orderBy) return;
    unawaited(context.read<BifuSettings?>()?.setCommentSortDefault(next));
    _loadGeneration++;
    setState(() {
      _orderBy = next;
      _rawChildren.clear();
      _nextUrl = null;
      _isEnd = false;
      _autoFetching = false;
      _autoFetchProgress = 0;
      _collapsedIds.clear();
      _focusStack.clear();
    });
    if (_scrollCtrl.hasClients) _scrollCtrl.jumpTo(0);
    unawaited(_load(refresh: true));
  }

  void _toggleCollapse(String commentId) {
    setState(() {
      if (!_collapsedIds.add(commentId)) {
        _collapsedIds.remove(commentId);
      }
    });
  }

  void _collapseAncestor(String ancestorId) {
    setState(() {
      _collapsedIds.add(ancestorId);
    });
  }

  void _enterFocus(String commentId) {
    setState(() {
      _focusStack.add(commentId);
      _collapsedIds.remove(commentId);
    });
    if (_scrollCtrl.hasClients) _scrollCtrl.jumpTo(0);
  }

  void _popFocus() {
    if (_focusStack.isEmpty) return;
    setState(() => _focusStack.removeLast());
    if (_scrollCtrl.hasClients) _scrollCtrl.jumpTo(0);
  }

  void _clearFocus() {
    if (_focusStack.isEmpty) return;
    setState(() => _focusStack.clear());
    if (_scrollCtrl.hasClients) _scrollCtrl.jumpTo(0);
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

  Future<void> _toggleChildLikeById(String commentId) async {
    if (!context.read<AccountStore>().isLoggedIn) {
      showBifuToast(context, '请先登录后再点赞评论');
      return;
    }
    final idx = _rawChildren.indexWhere((c) => c.id == commentId);
    if (idx < 0) return;
    final prev = _rawChildren[idx];
    final nextLiked = !prev.liked;
    if (nextLiked) HapticFeedback.lightImpact();
    setState(() {
      _rawChildren[idx] = prev.copyWith(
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
      final rollbackIdx = _rawChildren.indexWhere((c) => c.id == commentId);
      if (rollbackIdx >= 0) {
        setState(() => _rawChildren[rollbackIdx] = prev);
      }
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
    final target = _replyTarget;
    final effectiveParent =
        target ??
        (_focusStack.isNotEmpty
            ? _rawChildren.cast<ZhihuComment?>().firstWhere(
                (c) => c?.id == _focusStack.last,
                orElse: () => null,
              )
            : null) ??
        _rootComment;
    setState(() => _sending = true);
    try {
      final rawCreated = await context.read<ZhihuRepo>().postComment(
        contentType: widget.contentType,
        contentId: widget.contentId,
        content: text,
        replyCommentId: effectiveParent.id,
      );
      if (!mounted) return;
      // 服务端偶发未回填 reply_comment_id 时本地补齐，确保新回复原地插在父节点下方。
      final created =
          rawCreated.replyCommentId.isEmpty &&
              effectiveParent.id != _rootComment.id
          ? rawCreated.copyWith(
              replyCommentId: effectiveParent.id,
              replyRootCommentId: rawCreated.replyRootCommentId.isEmpty
                  ? _rootComment.id
                  : rawCreated.replyRootCommentId,
              replyToAuthor:
                  rawCreated.replyToAuthor ?? effectiveParent.author,
            )
          : rawCreated;
      _inputCtrl.clear();
      _inputFocus.unfocus();
      setState(() {
        _replyTarget = null;
        _showEmojiPicker = false;
        _rawChildren.add(created);
        // 自动展开父节点及其全部祖先，确保新回复立即可见。
        _collapsedIds.remove(effectiveParent.id);
        final tree = CommentTreeBuilder.build(
          rawComments: _rawChildren,
          rootCommentId: _rootComment.id,
          rootAuthor: _rootComment.author,
          orderBy: _orderBy,
          maxVisualDepth: _lastMaxDepth,
          isBlocked: _isCommentBlocked,
        );
        final ancestors = tree.ancestorsById[created.id];
        if (ancestors != null) {
          for (final aid in ancestors) {
            _collapsedIds.remove(aid);
          }
        }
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
      actionIcons: true,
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
          // 线程模式下保留在原始池由 FilterEngine 实时静默上提；若屏蔽的是当前钻取焦点则退回上一层。
          setState(() {
            if (_focusStack.contains(comment.id)) {
              _focusStack.removeWhere((id) => id == comment.id);
            }
          });
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final merged = context.select<BifuSettings, bool>(
      (s) => s.commentStyle == CommentStyle.merged,
    );
    final threaded = context.select<BifuSettings, bool>(
      (s) => s.commentThreaded,
    );
    final focusId = _focusStack.isNotEmpty ? _focusStack.last : null;

    return PopScope(
      canPop: _focusStack.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _focusStack.isNotEmpty) {
          _popFocus();
        }
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final maxDepth = CommentTreeBuilder.maxDepthForWidth(
            constraints.maxWidth,
          );
          _lastMaxDepth = maxDepth;
          final tree = threaded
              ? CommentTreeBuilder.build(
                  rawComments: _rawChildren,
                  rootCommentId: _rootComment.id,
                  rootAuthor: _rootComment.author,
                  orderBy: _orderBy,
                  maxVisualDepth: maxDepth,
                  collapsedIds: _collapsedIds,
                  focusCommentId: focusId,
                  isBlocked: _isCommentBlocked,
                )
              : null;
          final flatVisible = threaded
              ? const <ZhihuComment>[]
              : _flatVisibleChildren();
          final replyTotal = threaded
              ? (_rootComment.childCount > tree!.visibleCount
                    ? _rootComment.childCount
                    : tree.visibleCount)
              : (_rootComment.childCount > flatVisible.length
                    ? _rootComment.childCount
                    : flatVisible.length);
          final focusComment = tree?.focusComment;
          final showBackToRoot = (tree?.focusChain.length ?? 0) >= 2;

          final emojiHeight = emojiPanelHeight(
            164,
            MediaQuery.paddingOf(context).bottom,
          );
          final composerReserve =
              MediaQuery.paddingOf(context).bottom +
              (context.isM3 ? 72.0 : 76.0) +
              (_replyTarget != null && !context.isM3 ? 24.0 : 0.0) +
              (_showEmojiPicker && !context.isM3 ? emojiHeight + 8.0 : 0.0);

          return BifuPage(
            title: focusComment != null
                ? '对话分支'
                : (replyTotal > 0 ? '全部回复 (${formatCount(replyTotal)})' : '评论详情'),
            resizeToAvoidBottomInset: true,
            body: Stack(
              children: [
                Positioned.fill(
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
                                if (focusComment != null) ...[
                                  _ThreadBreadcrumbBar(
                                    showBackToRoot: showBackToRoot,
                                    onBack: _popFocus,
                                    onBackToRoot: _clearFocus,
                                  ),
                                  const SizedBox(height: 8),
                                  CommentTile(
                                    comment: focusComment,
                                    isFloorOwner: focusComment.author.isSameUser(
                                      _rootComment.author,
                                    ),
                                    showChildrenPreview: false,
                                    mergedStyle: merged,
                                    threadedStyle: false,
                                    onLike: () =>
                                        _toggleChildLikeById(focusComment.id),
                                    onReply: () {
                                      if (context.isM3) {
                                        unawaited(
                                          _openM3ChildReplySheet(
                                            replyTarget: focusComment,
                                          ),
                                        );
                                      } else {
                                        setState(
                                          () => _replyTarget = focusComment,
                                        );
                                        _inputFocus.requestFocus();
                                      }
                                    },
                                    onAuthorTap: () {
                                      if (focusComment
                                          .author
                                          .tokenOrId
                                          .isNotEmpty) {
                                        openPeople(
                                          context,
                                          tokenOrId:
                                              focusComment.author.tokenOrId,
                                          initialName: focusComment.author.name,
                                        );
                                      }
                                    },
                                    onImageTap: (urls, idx) =>
                                        openImageViewer(context, urls, idx),
                                  ),
                                ] else
                                  CommentTile(
                                    comment: _rootComment,
                                    isFloorOwner: true,
                                    showChildrenPreview: false,
                                    mergedStyle: merged,
                                    threadedStyle: false,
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
                                      if (_rootComment
                                          .author
                                          .tokenOrId
                                          .isNotEmpty) {
                                        openPeople(
                                          context,
                                          tokenOrId:
                                              _rootComment.author.tokenOrId,
                                          initialName: _rootComment.author.name,
                                        );
                                      }
                                    },
                                    onImageTap: (urls, idx) =>
                                        openImageViewer(context, urls, idx),
                                  ),
                                const SizedBox(height: 10),
                                _ChildCommentToolbar(
                                  label: focusComment != null
                                      ? '当前分支回复'
                                      : '共 ${formatCount(replyTotal)} 条楼中楼回复',
                                  threaded: threaded,
                                  orderBy: _orderBy,
                                  showProgress: threaded && _autoFetching,
                                  progress: _autoFetchProgress,
                                  onToggleThreaded: () =>
                                      _toggleThreadedMode(threaded),
                                  onOrderChanged: _switchOrderBy,
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (_loading && _rawChildren.isEmpty)
                          const SliverToBoxAdapter(
                            child: Padding(
                              padding: EdgeInsets.symmetric(vertical: 32),
                              child: BifuLoading(label: '加载楼中楼…'),
                            ),
                          )
                        else if (_error != null && _rawChildren.isEmpty)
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
                        else if (threaded && tree!.entries.isEmpty ||
                            !threaded && flatVisible.isEmpty)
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
                        else if (threaded) ...[
                          SliverPadding(
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            sliver: SliverList.builder(
                              itemCount: tree!.entries.length,
                              itemBuilder: (context, i) {
                                final entry = tree.entries[i];
                                if (entry is ContinueThreadEntry) {
                                  return ContinueThreadTile(
                                    key: ValueKey(
                                      'continue-thread-${entry.parentComment.id}',
                                    ),
                                    entry: entry,
                                    merged: merged,
                                    onCollapseAncestor: _collapseAncestor,
                                    onContinue: () =>
                                        _enterFocus(entry.parentComment.id),
                                  );
                                }
                                final item = entry as ThreadedCommentItem;
                                final c = item.comment;
                                final isHighlighted =
                                    _highlightedCommentId != null &&
                                    c.id == _highlightedCommentId;
                                final tile = ThreadedCommentTile(
                                  key: ValueKey('threaded-comment-${c.id}'),
                                  item: item,
                                  merged: merged,
                                  highlighted: isHighlighted,
                                  onToggleCollapse: () => _toggleCollapse(c.id),
                                  onCollapseAncestor: _collapseAncestor,
                                  onLike: () => _toggleChildLikeById(c.id),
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
                                return KeyedSubtree(
                                  key: _anchorKey,
                                  child: tile,
                                );
                              },
                            ),
                          ),
                          // 线程式列表同样被底部固定回复框覆盖：必须与平铺分支
                          // 一样预留回复框（含回复目标条与表情面板）的高度，
                          // 否则滚到底部时最后几条回复会被输入框挡住。
                          _buildFooterSliver(
                            context,
                            scheme,
                            bottomPadding: composerReserve + 16,
                          ),
                        ] else ...[
                          SliverPadding(
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            sliver: SliverList.separated(
                              itemCount: flatVisible.length,
                              separatorBuilder: (_, _) =>
                                  SizedBox(height: merged ? 16 : 8),
                              itemBuilder: (context, i) {
                                final c = flatVisible[i];
                                final isFloorOwner = c.author.isSameUser(
                                  _rootComment.author,
                                );
                                final replyToIsFloorOwner =
                                    c.replyToAuthor != null &&
                                    c.replyToAuthor!.isSameUser(
                                      _rootComment.author,
                                    );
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
                                  onLike: () => _toggleChildLikeById(c.id),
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
                                return KeyedSubtree(
                                  key: _anchorKey,
                                  child: tile,
                                );
                              },
                            ),
                          ),
                          _buildFooterSliver(
                            context,
                            scheme,
                            bottomPadding: composerReserve + 16,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                Positioned(
                  key: const ValueKey('child-comment-composer'),
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: context.isM3
                      ? _M3CommentReplyTriggerBar(
                          hintText: focusComment != null
                              ? '回复 ${focusComment.author.name}…'
                              : '回复 ${_rootComment.author.name}…',
                          onTap: () => unawaited(
                            _openM3ChildReplySheet(replyTarget: focusComment),
                          ),
                        )
                      : _CommentComposerBar(
                          controller: _inputCtrl,
                          focusNode: _inputFocus,
                          hintText: _replyTarget != null
                              ? '回复 ${_replyTarget!.author.name}…'
                              : (focusComment != null
                                    ? '回复 ${focusComment.author.name}…'
                                    : '回复 ${_rootComment.author.name}…'),
                          replyTargetName: _replyTarget?.author.name,
                          onClearReply: () =>
                              setState(() => _replyTarget = null),
                          showEmojiPicker: _showEmojiPicker,
                          emojiPanelHeight: emojiHeight,
                          onToggleEmoji: () => _toggleEmojiPicker(),
                          onInsertEmoji: _insertEmoji,
                          sending: _sending,
                          onSend: _sendReply,
                        ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildFooterSliver(
    BuildContext context,
    ColorScheme scheme, {
    double bottomPadding = 20,
  }) {
    return SliverToBoxAdapter(
      child: Padding(
        padding: EdgeInsets.fromLTRB(14, 10, 14, bottomPadding),
        child: _loadingMore
            ? const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Center(child: ActivityIndicator(size: 18)),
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
            : (!_autoFetching && _nextUrl != null && _nextUrl!.isNotEmpty)
            ? Center(
                child: TextButton(
                  onPressed: () => unawaited(_load(refresh: false)),
                  child: const Text('加载更多回复'),
                ),
              )
            : const SizedBox.shrink(),
      ),
    );
  }
}

/// 楼中楼顶栏工具条：总数 + 后台自动拉齐细进度条 + 一键切换线程/平铺 + 按热度/按时间排序。
class _ChildCommentToolbar extends StatelessWidget {
  const _ChildCommentToolbar({
    required this.label,
    required this.threaded,
    required this.orderBy,
    required this.showProgress,
    required this.progress,
    required this.onToggleThreaded,
    required this.onOrderChanged,
  });

  final String label;
  final bool threaded;
  final String orderBy;
  final bool showProgress;
  final double progress;
  final VoidCallback onToggleThreaded;
  final ValueChanged<String> onOrderChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: 2, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.footnote
                      .of(context, emphasized: true)
                      .copyWith(color: scheme.onSurfaceVariant),
                ),
              ),
              const Spacer(),
              IconButton(
                key: const ValueKey('toggle-threaded-comments'),
                tooltip: threaded ? '切换为平铺楼中楼' : '切换为线程楼中楼',
                onPressed: onToggleThreaded,
                padding: const EdgeInsets.all(6),
                icon: GlyphIcon(
                  threaded ? BifuGlyphs.threadTree : BifuGlyphs.list,
                  size: 18,
                  color: threaded ? scheme.primary : scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 4),
              SizedBox(
                width: 118,
                child: BifuSegmentedControl<String>(
                  value: orderBy,
                  onChanged: onOrderChanged,
                  segments: const [
                    ('score', '热度'),
                    ('ts', '时间'),
                  ],
                ),
              ),
            ],
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            child: showProgress
                ? Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: SizedBox(
                        height: 2.5,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            ColoredBox(
                              color: scheme.surfaceContainerHighest.withValues(
                                alpha: 0.7,
                              ),
                            ),
                            FractionallySizedBox(
                              alignment: Alignment.centerLeft,
                              widthFactor: progress.clamp(0.08, 1.0),
                              child: ColoredBox(color: scheme.primary),
                            ),
                          ],
                        ),
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}

/// 深层钻取态顶部的面包屑导航条：返回上一层 / 返回主评论。
class _ThreadBreadcrumbBar extends StatelessWidget {
  const _ThreadBreadcrumbBar({
    required this.showBackToRoot,
    required this.onBack,
    required this.onBackToRoot,
  });

  final bool showBackToRoot;
  final VoidCallback onBack;
  final VoidCallback onBackToRoot;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return Row(
      children: [
        BifuTapSurface(
          pill: true,
          fill: scheme.surfaceContainerHigh,
          onPressed: onBack,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            child: Text(
              '← 返回上一层',
              style: AppTextStyle.caption1
                  .of(context, emphasized: true)
                  .copyWith(color: scheme.primary),
            ),
          ),
        ),
        if (showBackToRoot) ...[
          const SizedBox(width: 8),
          BifuTapSurface(
            pill: true,
            onPressed: onBackToRoot,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              child: Text(
                '返回主评论',
                style: AppTextStyle.caption1
                    .of(context)
                    .copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          ),
        ],
      ],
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
    required this.emojiPanelHeight,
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
  final double emojiPanelHeight;
  final VoidCallback onToggleEmoji;
  final ValueChanged<String> onInsertEmoji;
  final bool sending;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return BifuBlurBar(
      isBottomBar: true,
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
                    child: showEmojiPicker
                        ? GlyphIcon(
                            BifuGlyphs.keyboard,
                            size: 22,
                            color: scheme.primary,
                          )
                        : Image.asset(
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
                height: emojiPanelHeight,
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

class _M3CommentReplySheetBodyState extends State<_M3CommentReplySheetBody>
    with KeyboardHeightCapture<_M3CommentReplySheetBody> {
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
              // 与最近一次真实键盘等高，展开表情时输入区不跳动；没捕获到
              // 键盘高度时退回 156dp。
              height: emojiPanelHeight(
                156,
                MediaQuery.paddingOf(context).bottom,
              ),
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

/// 划线评论页顶部引用的正文片段与划线点赞入口。
class _SegmentQuoteCard extends StatelessWidget {
  const _SegmentQuoteCard({required this.segment, required this.onLike});

  final ZhihuSegmentTarget segment;
  final VoidCallback onLike;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final caption = AppTextStyle.caption1
        .of(context)
        .copyWith(color: scheme.onSurfaceVariant);
    return BifuCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              GlyphIcon(SettingsGlyphs.commentStyle, size: 16, color: scheme.primary),
              const SizedBox(width: 6),
              Text(
                '划线片段',
                style: AppTextStyle.caption1
                    .of(context, emphasized: true)
                    .copyWith(color: scheme.primary),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: 0.08),
              border: Border(
                left: BorderSide(color: scheme.primary, width: 3),
              ),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              segment.content,
              maxLines: 6,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.body
                  .of(context)
                  .copyWith(color: scheme.onSurface, height: 1.5),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              BifuTapSurface(
                pill: true,
                fill: segment.isLike
                    ? scheme.primary.withValues(alpha: 0.14)
                    : scheme.surfaceContainerHighest.withValues(alpha: 0.5),
                onPressed: onLike,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      GlyphIcon(
                        BifuGlyphs.thumbUp,
                        size: 16,
                        color: segment.isLike
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        segment.likeCount > 0
                            ? '${segment.likeCount}'
                            : '赞划线',
                        style: AppTextStyle.caption1
                            .of(context, emphasized: segment.isLike)
                            .copyWith(
                              color: segment.isLike
                                  ? scheme.primary
                                  : scheme.onSurfaceVariant,
                            ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 10),
              GlyphIcon(
                BifuGlyphs.comment,
                size: 15,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 4),
              Text(
                segment.commentCount > 0
                    ? '${segment.commentCount} 条评论'
                    : '暂无评论',
                style: caption,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
