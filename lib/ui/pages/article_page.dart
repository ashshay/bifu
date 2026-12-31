import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../core/html_ast.dart';
import '../../core/html_to_markdown.dart';
import '../../core/segment_selection.dart';
import '../../data/account_store.dart';
import '../../data/filter_engine.dart';
import '../../data/font_scale.dart';
import '../../data/image_disk_cache.dart';
import '../../data/models.dart';
import '../../data/native_channels.dart';
import '../../data/repo.dart';
import '../../data/settings.dart';
import '../font_tuning.dart';
import '../routes.dart';
import '../theme.dart';
import '../widgets/answer_header.dart';
import '../widgets/comment_tile.dart';
import '../widgets/common.dart';
import '../widgets/copy_dialog.dart';
import '../widgets/glyphs.dart';
import '../widgets/image_origin.dart';
import '../widgets/press_scale.dart';
import '../widgets/remote_image.dart';
import '../widgets/rich_content.dart';

class _CommentSnapshot {
  const _CommentSnapshot({
    required this.items,
    required this.totals,
  });

  final List<ZhihuComment> items;
  final int totals;
}

/// 回答 / 专栏文章 / 想法 / 日报 统一阅读页。
///
/// - 展开态顶栏清爽无重复标题，完整问题与「查看全部回答 / 左滑下一篇」位于正文卡片上方；
/// - 向上滑动阅读长回答时，问题文本逐帧跟手缩放并折叠进顶栏（参考 TiebaFrosted 折叠头）；
/// - 回答正文支持卡片 / 平铺两种样式（可在「设置 → 浏览与显示」切换），下方内联展示评论区与快捷输入框；
/// - 阅读知乎回答时支持左右滑动切换同一问题的下一篇 / 上一篇回答：
///   - 从右往左滑（←）切换到下一篇回答；
///   - 从左往右滑（→）切回上一篇回答；
///   - 处于第 1 篇回答时从左往右滑自动交还给 PrismUI 路由执行跟手返回。
class ArticlePage extends StatefulWidget {
  const ArticlePage({
    super.key,
    required this.type,
    required this.id,
    this.initialTitle = '',
    this.initialQuestionId = 0,
    this.readingQueue = const [],
    this.queueIndex = -1,
    this.sameQuestionQueue = false,
    this.questionNextUrl,
    this.questionSortBy = 'default',
  });

  final ZhihuItemType type;
  final int id;
  final String initialTitle;
  final int initialQuestionId;
  final List<ZhihuFeedItem> readingQueue;
  final int queueIndex;
  final bool sameQuestionQueue;
  final String? questionNextUrl;
  final String questionSortBy;

  @override
  State<ArticlePage> createState() => _ArticlePageState();
}

class _ArticlePageState extends State<ArticlePage> {
  static const _inlinePreviewLimit = 3;

  final _scrollCtrl = ScrollController();
  final _commentInputCtrl = TextEditingController();
  final _commentFocusNode = FocusNode();

  /// 正文卡片内嵌操作行 / 悬浮栏的定位锚点，用于判定「融入卡片」的交接时机。
  final _cardFooterKey = GlobalKey();
  final _dockKey = GlobalKey();
  bool _dockMerged = false;

  ZhihuContentDetail? _detail;
  String _selectedText = '';
  ParsedRichContent _parsed = const ParsedRichContent(blocks: [], imageUrls: []);
  bool _loading = true;
  String? _error;
  String? _riskUrl;
  bool _bottomBarHidden = false;

  late ZhihuItemType _currentType = widget.type;
  late int _currentId = widget.id;
  late String _currentTitle = widget.initialTitle;

  final List<ZhihuFeedItem> _queue = [];
  int _currentQueueIdx = -1;
  bool _sameQuestionMode = false;
  int _boundQuestionId = 0;
  int _questionAnswerTotal = 0;
  String? _questionNextUrl;
  bool _questionEnd = false;
  bool _loadingMoreAnswers = false;

  final Map<int, ZhihuContentDetail> _detailCache = {};
  final Map<int, ParsedRichContent> _parsedCache = {};
  final Map<String, _CommentSnapshot> _commentCache = {};
  final Set<int> _prefetchingIds = {};
  int _loadSeq = 0;
  int _commentSeq = 0;
  int _switchDirection = 0;
  int _switchEpoch = 0;

  // 内联评论预览状态（默认仅展示前 3 条，完整列表见 CommentPage）
  final List<ZhihuComment> _comments = [];
  bool _commentsLoading = false;
  bool _sendingComment = false;
  String? _commentsError;
  int _commentTotal = 0;
  ZhihuComment? _replyTarget;

  String _commentCacheKey(ZhihuItemType type, int id) => '${type.name}:$id';

  @override
  void initState() {
    super.initState();
    _scrollCtrl.addListener(_handleDockOverlap);
    _initQueue();
    _load();
    unawaited(_syncEmojis());
    if (_sameQuestionMode && _boundQuestionId > 0 && _queue.length <= 1) {
      unawaited(_loadMoreQuestionAnswers());
    }
  }

  void _scheduleDockOverlapCheck() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _handleDockOverlap();
    });
  }

  /// 悬浮栏与正文卡片内嵌操作行的「融入」判定：
  /// 只要卡片内嵌操作行出现在视口内（滚动到回答正文卡片底部附近），悬浮栏就淡出
  /// 下滑，由卡片内嵌行接管——操作控件此时就长在回答正文卡片内部；
  /// 内嵌行滚出视口（继续读评论区）后悬浮栏平滑浮回。
  void _handleDockOverlap() {
    if (!mounted) return;
    final footer = _cardFooterKey.currentContext?.findRenderObject();
    var merged = false;
    if (footer is RenderBox && footer.hasSize && footer.attached) {
      final viewportHeight = MediaQuery.sizeOf(context).height;
      final footerTop = footer.localToGlobal(Offset.zero).dy;
      final footerBottom = footerTop + footer.size.height;
      merged = footerTop < viewportHeight - 8 && footerBottom > 8;
    }
    if (merged == _dockMerged) return;
    _dockMerged = merged;
    setState(() {});
  }

  Future<void> _syncEmojis() async {
    try {
      final added = await context.read<ZhihuRepo>().syncOfficialEmojis();
      if (added > 0 && mounted) setState(() {});
    } on Object {
      // 表情缓存同步失败不影响阅读
    }
  }

  void _initQueue() {
    if (widget.type == ZhihuItemType.answer) {
      _sameQuestionMode = true;
      if (widget.sameQuestionQueue && widget.readingQueue.isNotEmpty) {
        _queue.addAll(widget.readingQueue);
        _currentQueueIdx = widget.queueIndex.clamp(0, _queue.length - 1);
        _questionNextUrl = widget.questionNextUrl;
        _questionEnd =
            widget.questionNextUrl == null || widget.questionNextUrl!.isEmpty;
        _boundQuestionId = widget.initialQuestionId > 0
            ? widget.initialQuestionId
            : _queue[_currentQueueIdx].questionId;
      } else {
        _queue.add(
          ZhihuFeedItem(
            stableKey: 'answer:${widget.id}',
            type: ZhihuItemType.answer,
            id: widget.id,
            questionId: widget.initialQuestionId,
            title: widget.initialTitle,
          ),
        );
        _currentQueueIdx = 0;
        _boundQuestionId = widget.initialQuestionId;
        _questionNextUrl = null;
        _questionEnd = false;
      }
    } else {
      _sameQuestionMode = false;
      _queue.addAll(widget.readingQueue);
      _currentQueueIdx = widget.queueIndex;
    }
  }

  @override
  void dispose() {
    _scrollCtrl.removeListener(_handleDockOverlap);
    _scrollCtrl.dispose();
    _commentInputCtrl.dispose();
    _commentFocusNode.dispose();
    super.dispose();
  }

  void _saveCommentSnapshot() {
    final detail = _detail;
    if (detail == null || detail.type == ZhihuItemType.daily) return;
    _commentCache[_commentCacheKey(detail.type, detail.id)] = _CommentSnapshot(
      items: List<ZhihuComment>.from(_comments),
      totals: _commentTotal,
    );
  }

  void _resetCommentsFor(ZhihuItemType type, int id, {int initialCount = 0}) {
    _commentSeq++;
    _replyTarget = null;
    _commentInputCtrl.clear();
    _commentsError = null;
    final cached = _commentCache[_commentCacheKey(type, id)];
    if (cached != null) {
      _comments
        ..clear()
        ..addAll(cached.items);
      _commentTotal = math.max(cached.totals, initialCount);
      _commentsLoading = false;
    } else {
      _comments.clear();
      _commentTotal = initialCount;
      _commentsLoading = type != ZhihuItemType.daily;
    }
  }

  Future<void> _loadComments({bool force = false}) async {
    final detail = _detail;
    if (detail == null || detail.type == ZhihuItemType.daily) return;
    final cacheKey = _commentCacheKey(detail.type, detail.id);
    if (!force && _commentCache.containsKey(cacheKey)) {
      return;
    }
    final seq = ++_commentSeq;
    final targetType = detail.type;
    final targetId = detail.id;

    setState(() {
      _commentsLoading = _comments.isEmpty;
      _commentsError = null;
    });

    try {
      final page = await context.read<ZhihuRepo>().fetchRootComments(
        contentType: targetType,
        contentId: targetId,
        orderBy: 'score',
      );
      if (!mounted || seq != _commentSeq) return;
      setState(() {
        _comments
          ..clear()
          ..addAll(page.items);
        if (page.totals > 0) {
          _commentTotal = page.totals;
        } else if (_commentTotal == 0) {
          _commentTotal = page.items.length;
        }
        _commentsLoading = false;
      });
      _saveCommentSnapshot();
    } on Object catch (e) {
      if (!mounted || seq != _commentSeq) return;
      setState(() {
        _commentsError = cleanError(e);
        _commentsLoading = false;
      });
    }
  }

  Future<void> _toggleCommentLike(int index) async {
    if (index < 0 || index >= _comments.length) return;
    if (!context.read<AccountStore>().isLoggedIn) {
      showBifuToast(context, '请先登录后再点赞评论');
      return;
    }
    final c = _comments[index];
    final nextLiked = !c.liked;
    if (nextLiked) HapticFeedback.lightImpact();
    setState(() {
      _comments[index] = c.copyWith(
        liked: nextLiked,
        voteCount: (c.voteCount + (nextLiked ? 1 : -1)).clamp(0, 1 << 30),
      );
    });
    _saveCommentSnapshot();
    try {
      await context.read<ZhihuRepo>().toggleCommentLike(c.id, like: nextLiked);
    } on Object catch (e) {
      if (!mounted) return;
      if (index < _comments.length && _comments[index].id == c.id) {
        setState(() => _comments[index] = c);
        _saveCommentSnapshot();
      }
      showBifuToast(context, cleanError(e), level: BannerLevel.error);
    }
  }

  Future<void> _sendInlineComment() async {
    final detail = _detail;
    if (detail == null || detail.type == ZhihuItemType.daily) return;
    final text = _commentInputCtrl.text.trim();
    if (text.isEmpty || _sendingComment) return;
    if (!context.read<AccountStore>().isLoggedIn) {
      showBifuToast(context, '请先登录后发表评论');
      return;
    }
    setState(() => _sendingComment = true);
    try {
      final created = await context.read<ZhihuRepo>().postComment(
        contentType: detail.type,
        contentId: detail.id,
        content: text,
        replyCommentId: _replyTarget?.id,
      );
      if (!mounted) return;
      _commentInputCtrl.clear();
      _commentFocusNode.unfocus();
      final nextCount = math.max(_commentTotal, detail.commentCount) + 1;
      final updatedDetail = detail.copyWith(commentCount: nextCount);
      _detailCache[updatedDetail.id] = updatedDetail;
      setState(() {
        _detail = updatedDetail;
        _replyTarget = null;
        _comments.insert(0, created);
        _commentTotal = nextCount;
      });
      _saveCommentSnapshot();
      showBifuToast(context, '评论已发送');
    } on Object catch (e) {
      if (mounted) {
        showBifuToast(context, cleanError(e), level: BannerLevel.error);
      }
    } finally {
      if (mounted) setState(() => _sendingComment = false);
    }
  }

  void _startReplyTo(ZhihuComment comment) {
    setState(() => _replyTarget = comment);
    _commentFocusNode.requestFocus();
  }

  Future<void> _openAllComments() async {
    final detail = _detail;
    if (detail == null || detail.type == ZhihuItemType.daily) return;
    await openComments(
      context,
      contentType: detail.type,
      contentId: detail.id,
      totalCount: math.max(_commentTotal, detail.commentCount),
    );
    if (mounted) {
      unawaited(_loadComments(force: true));
    }
  }

  Future<void> _load() async {
    final seq = ++_loadSeq;
    final targetType = _currentType;
    final targetId = _currentId;

    setState(() {
      _loading = true;
      _error = null;
      _riskUrl = null;
      _resetCommentsFor(targetType, targetId);
    });

    try {
      final repo = context.read<ZhihuRepo>();
      final ZhihuContentDetail detail;
      if (targetType == ZhihuItemType.article) {
        detail = await repo.fetchArticleDetail(targetId);
      } else if (targetType == ZhihuItemType.pin) {
        detail = await repo.fetchPinDetail(targetId);
      } else if (targetType == ZhihuItemType.daily) {
        final story = await repo.fetchDailyStoryDetail(targetId);
        detail = ZhihuContentDetail(
          type: ZhihuItemType.daily,
          id: story.id,
          title: story.title,
          contentHtml: story.bodyHtml,
          author: ZhihuAuthor(name: story.hint.isEmpty ? '知乎日报' : story.hint),
          shareUrl: story.url,
        );
      } else {
        detail = await repo.fetchAnswerDetail(targetId);
      }
      if (!mounted || seq != _loadSeq) return;
      final parsed = parseZhihuHtml(detail.contentHtml);
      _detailCache[detail.id] = detail;
      _parsedCache[detail.id] = parsed;
      _syncCurrentQueueItemMeta(detail);
      setState(() {
        _detail = detail;
        _parsed = parsed;
        _currentTitle = detail.title;
        _commentTotal = math.max(_commentTotal, detail.commentCount);
        _loading = false;
      });
      // 短回答首帧加载完卡片内嵌操作行就已经在视口里，立即判定融入状态避免双底栏同时出现。
      _scheduleDockOverlapCheck();
      unawaited(_loadComments());
      final incognito =
          context.read<BifuSettings?>()?.incognitoReading ?? false;
      if (!incognito) {
        await repo.recordVisit(
          type: detail.type,
          id: detail.id,
          questionId: detail.questionId,
          title: detail.title,
          authorName: detail.author.name,
          authorAvatar: detail.author.avatarUrl,
          excerpt: detail.excerpt,
        );
      }
      if (!mounted || seq != _loadSeq) return;
      _ensureAdjacentAnswersReady(detail);
    } on ZhihuRiskControlException catch (e) {
      if (mounted && seq == _loadSeq) {
        setState(() {
          _error = e.message;
          _riskUrl = e.redirectUrl;
          _loading = false;
        });
      }
    } on Object catch (e) {
      if (mounted && seq == _loadSeq) {
        setState(() {
          _error = cleanError(e);
          _loading = false;
        });
      }
    }
  }

  void _syncCurrentQueueItemMeta(ZhihuContentDetail detail) {
    if (_currentQueueIdx < 0 || _currentQueueIdx >= _queue.length) return;
    final cur = _queue[_currentQueueIdx];
    if (cur.id != detail.id) return;
    if (cur.author.name.isEmpty || cur.title.isEmpty || cur.questionId == 0) {
      _queue[_currentQueueIdx] = ZhihuFeedItem(
        stableKey: cur.stableKey,
        type: detail.type,
        id: detail.id,
        questionId: detail.questionId > 0 ? detail.questionId : cur.questionId,
        title: detail.title.isNotEmpty ? detail.title : cur.title,
        excerpt: detail.excerpt.isNotEmpty ? detail.excerpt : cur.excerpt,
        author: detail.author.name.isNotEmpty ? detail.author : cur.author,
        voteupCount: detail.voteupCount,
        commentCount: detail.commentCount,
        voteState: detail.voteState,
        createdTime: detail.createdTime,
        updatedTime: detail.updatedTime,
        url: detail.shareUrl,
      );
    }
  }

  void _ensureAdjacentAnswersReady(ZhihuContentDetail detail) {
    if (!_sameQuestionMode || detail.type != ZhihuItemType.answer) return;
    if (_boundQuestionId <= 0 && detail.questionId > 0) {
      _boundQuestionId = detail.questionId;
    }
    if (_boundQuestionId > 0 &&
        !_questionEnd &&
        (_queue.length - 1 - _currentQueueIdx) <= 2) {
      unawaited(_loadMoreQuestionAnswers());
    } else {
      _prefetchNextAnswer();
    }
  }

  Future<void> _loadMoreQuestionAnswers() async {
    if (!_sameQuestionMode ||
        _boundQuestionId <= 0 ||
        _loadingMoreAnswers ||
        _questionEnd) {
      return;
    }
    _loadingMoreAnswers = true;
    try {
      final page = await context.read<ZhihuRepo>().fetchQuestionAnswers(
        _boundQuestionId,
        sortBy: widget.questionSortBy,
        nextUrl: _questionNextUrl,
      );
      if (!mounted) return;
      final existingIds = {for (final it in _queue) it.id};
      var added = 0;
      for (final item in page.items) {
        if (item.type != ZhihuItemType.answer || item.id <= 0) continue;
        if (existingIds.add(item.id)) {
          _queue.add(item);
          added++;
        }
      }
      setState(() {
        if (page.totals > _questionAnswerTotal) {
          _questionAnswerTotal = page.totals;
        }
        _questionNextUrl = page.nextUrl;
        _questionEnd =
            page.isEnd ||
            page.nextUrl == null ||
            page.nextUrl!.isEmpty ||
            (added == 0 && page.items.isEmpty);
      });
      _prefetchNextAnswer();
    } on Object {
      // 后台预加载失败不打断当前阅读；用户主动滑到末尾时可重试。
    } finally {
      _loadingMoreAnswers = false;
    }
  }

  void _prefetchNextAnswer() {
    if (!_sameQuestionMode) return;
    final nextIdx = _peekNextIndex();
    if (nextIdx == null || nextIdx < 0 || nextIdx >= _queue.length) return;
    final nextItem = _queue[nextIdx];
    if (nextItem.type != ZhihuItemType.answer || nextItem.id <= 0) return;
    if (_detailCache.containsKey(nextItem.id) ||
        !_prefetchingIds.add(nextItem.id)) {
      return;
    }
    final repo = context.read<ZhihuRepo>();
    unawaited(
      repo
          .fetchAnswerDetail(nextItem.id)
          .then((detail) {
            if (!mounted) return;
            _detailCache[detail.id] = detail;
            _parsedCache[detail.id] = parseZhihuHtml(detail.contentHtml);
          })
          .catchError((Object _) {})
          .whenComplete(() => _prefetchingIds.remove(nextItem.id)),
    );
  }

  int? _peekNextIndex() {
    if (_queue.isEmpty || _currentQueueIdx < 0) return null;
    final filter = context.read<FilterEngine>();
    final skipRead = context.read<BifuSettings>().skipReadAnswers;
    var nextIdx = _currentQueueIdx + 1;
    while (nextIdx < _queue.length) {
      final cand = _queue[nextIdx];
      final key = '${cand.type.name}:${cand.id}';
      if (!skipRead || !filter.isRead(key) || _detailCache.containsKey(cand.id)) {
        return nextIdx;
      }
      nextIdx++;
    }
    return null;
  }

  int? _peekPrevIndex() {
    if (_queue.isEmpty || _currentQueueIdx <= 0) return null;
    return _currentQueueIdx - 1;
  }

  Future<void> _switchToIndex(int targetIdx, {required int direction}) async {
    if (targetIdx < 0 || targetIdx >= _queue.length) return;
    _saveCommentSnapshot();
    _commentFocusNode.unfocus();

    final nextItem = _queue[targetIdx];
    final cachedDetail = _detailCache[nextItem.id];
    final cachedParsed = _parsedCache[nextItem.id];

    setState(() {
      _currentQueueIdx = targetIdx;
      _currentType = nextItem.type;
      _currentId = nextItem.id;
      _currentTitle = nextItem.title.isNotEmpty
          ? nextItem.title
          : _currentTitle;
      _error = null;
      _riskUrl = null;
      _bottomBarHidden = false;
      _switchDirection = direction;
      _switchEpoch++;
      _resetCommentsFor(
        nextItem.type,
        nextItem.id,
        initialCount: cachedDetail?.commentCount ?? nextItem.commentCount,
      );
      if (cachedDetail != null && cachedParsed != null) {
        _detail = cachedDetail;
        _parsed = cachedParsed;
        _loading = false;
      } else {
        _detail = null;
        _dockMerged = false;
        _loading = true;
      }
    });

    if (_scrollCtrl.positions.length == 1) {
      _scrollCtrl.jumpTo(0);
    }

    if (cachedDetail != null && cachedParsed != null) {
      ++_loadSeq;
      _scheduleDockOverlapCheck();
      unawaited(_loadComments());
      final repo = context.read<ZhihuRepo>();
      final incognito =
          context.read<BifuSettings?>()?.incognitoReading ?? false;
      if (!incognito) {
        unawaited(
          repo.recordVisit(
            type: cachedDetail.type,
            id: cachedDetail.id,
            questionId: cachedDetail.questionId,
            title: cachedDetail.title,
            authorName: cachedDetail.author.name,
            authorAvatar: cachedDetail.author.avatarUrl,
            excerpt: cachedDetail.excerpt,
          ),
        );
      }
      _ensureAdjacentAnswersReady(cachedDetail);
    } else {
      await _load();
    }
  }

  Future<void> _openNextInQueue() async {
    var nextIdx = _peekNextIndex();
    if (nextIdx == null &&
        _sameQuestionMode &&
        _boundQuestionId > 0 &&
        !_questionEnd) {
      await _loadMoreQuestionAnswers();
      if (!mounted) return;
      nextIdx = _peekNextIndex();
    }
    if (nextIdx == null) {
      showBifuToast(
        context,
        _sameQuestionMode ? '已经是该问题的最后一篇回答了' : '已经是列表中的最后一条内容了',
      );
      return;
    }
    await _switchToIndex(nextIdx, direction: 1);
  }

  Future<void> _openPrevInQueue() async {
    final prevIdx = _peekPrevIndex();
    if (prevIdx == null) return;
    await _switchToIndex(prevIdx, direction: -1);
  }

  Future<void> _toggleFollowAuthor() async {
    final detail = _detail;
    if (detail == null || detail.author.tokenOrId.isEmpty) return;
    if (!context.read<AccountStore>().isLoggedIn) {
      showBifuToast(context, '请先登录');
      return;
    }
    final nextFollow = !detail.author.isFollowing;
    HapticFeedback.selectionClick();
    final optimistic = detail.copyWith(
      author: detail.author.copyWith(isFollowing: nextFollow),
    );
    _detailCache[optimistic.id] = optimistic;
    setState(() => _detail = optimistic);
    try {
      await context.read<ZhihuRepo>().toggleFollowUser(
        detail.author.tokenOrId,
        follow: nextFollow,
      );
    } on Object catch (e) {
      if (!mounted) return;
      _detailCache[detail.id] = detail;
      setState(() => _detail = detail);
      showBifuToast(context, cleanError(e), level: BannerLevel.error);
    }
  }

  Future<void> _vote(VoteState desired) async {
    final detail = _detail;
    if (detail == null) return;
    if (!context.read<AccountStore>().isLoggedIn) {
      showBifuToast(context, '请先登录后再投票');
      return;
    }
    final nextState = detail.voteState == desired ? VoteState.neutral : desired;
    final delta =
        (nextState == VoteState.up ? 1 : 0) -
        (detail.voteState == VoteState.up ? 1 : 0);
    if (nextState == VoteState.up) HapticFeedback.lightImpact();
    final updated = detail.copyWith(
      voteState: nextState,
      voteupCount: (detail.voteupCount + delta).clamp(0, 1 << 30),
    );
    _detailCache[updated.id] = updated;
    setState(() => _detail = updated);
    try {
      await context.read<ZhihuRepo>().voteContent(
        type: detail.type,
        id: detail.id,
        targetState: nextState,
      );
    } on Object catch (e) {
      if (!mounted) return;
      _detailCache[detail.id] = detail;
      setState(() => _detail = detail);
      showBifuToast(context, cleanError(e), level: BannerLevel.error);
    }
  }

  Future<void> _openCollectDialog() async {
    final detail = _detail;
    if (detail == null) return;
    final accounts = context.read<AccountStore>();
    if (!accounts.isLoggedIn) {
      showBifuToast(context, '请先登录后收藏');
      return;
    }
    final token = accounts.session.profile?.urlToken ?? '';
    if (token.isEmpty) {
      showBifuToast(context, '未能获取当前账号信息，请刷新个人资料');
      return;
    }
    try {
      final repo = context.read<ZhihuRepo>();
      final page = await repo.fetchUserCollections(token);
      if (!mounted) return;
      final picked = await showBifuChoices<String>(
        context,
        title: '收藏到',
        choices: [
          for (final c in page.items)
            BifuChoice(
              value: c.id,
              label: c.title,
              subtitle: '${c.itemCount} 条内容',
            ),
        ],
      );
      if (picked == null || !mounted) return;
      await repo.addToCollection(
        collectionId: picked,
        contentType: detail.type,
        contentId: detail.id,
      );
      if (mounted) {
        final updated = detail.copyWith(isFavorited: true);
        _detailCache[updated.id] = updated;
        setState(() => _detail = updated);
        showBifuToast(context, '已收藏');
      }
    } on Object catch (e) {
      if (mounted) {
        showBifuToast(context, cleanError(e), level: BannerLevel.error);
      }
    }
  }

  /// 正文复制的文本：标题、作者、正文、原文链接，「更多」菜单与正文长按共用。
  ///
  /// 想法没有标题，复制时也不带那行 `# 标题`。
  String _copyTextOf(ZhihuContentDetail detail) {
    final heading = detail.type == ZhihuItemType.pin
        ? ''
        : '# ${detail.title}\n\n';
    return '$heading作者：${detail.author.name}\n\n'
        '${stripHtmlText(detail.contentHtml)}\n\n原文：${detail.shareUrl}';
  }

  /// 正文选区菜单：在系统「复制 / 全选」之外追加「评论」（划线评论）。
  Widget _buildSelectionMenu(
    BuildContext context,
    SelectableRegionState state,
  ) {
    final items = <ContextMenuButtonItem>[
      ...state.contextMenuButtonItems,
    ];
    final detail = _detail;
    final selected = _selectedText.trim();
    if (detail != null &&
        detail.type != ZhihuItemType.daily &&
        detail.type != ZhihuItemType.question &&
        selected.isNotEmpty) {
      items.add(
        ContextMenuButtonItem(
          type: ContextMenuButtonType.custom,
          label: '评论',
          onPressed: () {
            final text = _selectedText;
            ContextMenuController.removeAny();
            state.hideToolbar();
            _selectedText = '';
            unawaited(_openSegmentForSelection(text));
          },
        ),
      );
    }
    return TextSelectionMenu(
      owner: state.context,
      anchors: state.contextMenuAnchors,
      buttonItems: items,
    );
  }

  /// 用当前选区发起一条新的划线评论：选中文字 → 评论 → 发布后由服务端创建划线。
  Future<void> _openSegmentForSelection(String raw) async {
    final detail = _detail;
    if (detail == null) return;
    if (!context.read<AccountStore>().isLoggedIn) {
      showBifuToast(context, '请先登录后发表划线评论');
      return;
    }
    if (!detail.allowSegmentInteraction) {
      showBifuToast(context, '该内容暂不支持划线评论');
      return;
    }
    final target = resolveSegmentTarget(
      raw,
      serverSegments: detail.segmentInfos,
      parsed: _parsed,
    );
    if (target == null) {
      showBifuToast(context, '请在同一段落内选择文字后再划线评论');
      return;
    }
    await openSegmentComments(
      context,
      contentType: detail.type,
      contentId: detail.id,
      segment: target,
    );
    if (!mounted) return;
    await _refreshDetailQuietly();
  }

  /// 点击正文里已存在的划线：打开该片段的划线评论。
  Future<void> _openSegmentMark(
    ZhihuSegmentInfo info,
    ZhihuSegmentMark mark,
  ) async {
    final detail = _detail;
    if (detail == null) return;
    if (mark.segmentId.isEmpty) {
      showBifuToast(context, '这条划线暂不支持查看评论');
      return;
    }
    final start = mark.startIndex.clamp(0, info.text.length);
    final end = mark.endIndex.clamp(start, info.text.length);
    await openSegmentComments(
      context,
      contentType: detail.type,
      contentId: detail.id,
      segment: ZhihuSegmentTarget(
        segmentId: mark.segmentId,
        content: start < end
            ? info.text.substring(start, end)
            : info.text,
        paragraphId: info.pid,
        startOffset: mark.startIndex,
        endOffset: mark.endIndex,
        isLike: mark.isLike,
        likeCount: mark.likeCount,
        commentCount: mark.commentCount,
      ),
      totalCount: mark.commentCount,
    );
    if (!mounted) return;
    await _refreshDetailQuietly();
  }

  /// 不打断阅读的静默刷新：划线点赞 / 发表段评后更新高亮与计数。
  Future<void> _refreshDetailQuietly() async {
    final detail = _detail;
    if (detail == null) return;
    try {
      final repo = context.read<ZhihuRepo>();
      final ZhihuContentDetail fresh;
      if (detail.type == ZhihuItemType.article) {
        fresh = await repo.fetchArticleDetail(detail.id);
      } else if (detail.type == ZhihuItemType.pin) {
        fresh = await repo.fetchPinDetail(detail.id);
      } else if (detail.type == ZhihuItemType.answer) {
        fresh = await repo.fetchAnswerDetail(detail.id);
      } else {
        return;
      }
      if (!mounted || _detail?.id != detail.id) return;
      final parsed = parseZhihuHtml(fresh.contentHtml);
      _detailCache[fresh.id] = fresh;
      _parsedCache[fresh.id] = parsed;
      setState(() {
        _detail = fresh;
        _parsed = parsed;
      });
    } on Object {
      // 静默刷新失败不打断当前阅读，下次进入或下拉时自然更新。
    }
  }

  /// Issue #2：把正文（Markdown）与文中图片一起交给系统分享面板，选择 Obsidian 即可导入。
  Future<void> _shareToObsidian(ZhihuContentDetail detail) async {
    final md = htmlToMarkdown(
      detail.contentHtml,
      title: detail.title,
      author: detail.author.name,
      sourceUrl: detail.shareUrl,
    );
    final text = md.isNotEmpty ? md : _copyTextOf(detail);
    final urls = _parsed.imageUrls.take(20).toList();
    final images = <Uint8List>[];
    final names = <String>[];
    if (urls.isNotEmpty && mounted) {
      showBifuToast(context, '正在准备 ${urls.length} 张图片…');
    }
    for (var i = 0; i < urls.length; i++) {
      try {
        final bytes = await ImageDiskCache.load(
          urls[i],
          headers: zhihuImageHeaders,
        );
        if (bytes.isEmpty) continue;
        images.add(Uint8List.fromList(bytes));
        names.add('bifu_${detail.id}_${i + 1}.${_imageExtOf(urls[i])}');
      } on Object {
        // 单张图片下载失败不影响其余内容分享
      }
    }
    if (!mounted) return;
    final ok = await NativeChannels.shareContent(
      text,
      images: images,
      names: names,
      subject: detail.title,
    );
    if (!mounted) return;
    if (!ok) {
      showBifuToast(context, '当前环境不支持分享', level: BannerLevel.warning);
    } else if (images.isNotEmpty) {
      showBifuToast(
        context,
        '已附上 ${images.length} 张图片 · 在分享面板中选择 Obsidian 即可导入',
      );
    }
  }

  static String _imageExtOf(String url) {
    final lower = url.toLowerCase();
    if (lower.contains('.png')) return 'png';
    if (lower.contains('.gif')) return 'gif';
    if (lower.contains('.webp')) return 'webp';
    return 'jpg';
  }

  Future<void> _showTocSheet(ZhihuContentDetail detail) async {
    final parsed = _parsed;
    final entries = extractTocEntries(parsed);
    if (entries.isEmpty) {
      showBifuToast(context, '当前内容暂无章节标题');
      return;
    }
    final picked = await showBifuChoices<int>(
      context,
      title: '文章目录（${entries.length} 节）',
      choices: [
        for (var i = 0; i < entries.length; i++)
          BifuChoice(
            value: i,
            label: '${'  ' * (entries[i].level - 1)}${entries[i].text}',
          ),
      ],
    );
    if (picked == null || !mounted || !_scrollCtrl.hasClients) return;
    final totalBlocks = math.max(parsed.blocks.length, 1);
    final fraction = (entries[picked].blockIndex / totalBlocks).clamp(0.0, 1.0);
    final maxExtent = _scrollCtrl.position.maxScrollExtent;
    await _scrollCtrl.animateTo(
      maxExtent * fraction,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _showMoreMenu() async {
    final detail = _detail;
    if (detail == null) return;
    final incognito = context.read<BifuSettings?>()?.incognitoReading ?? false;
    final tocEntries = extractTocEntries(_parsed);
    final choice = await showBifuChoices<String>(
      context,
      title: '更多操作',
      actionIcons: true,
      choices: [
        if (detail.questionId > 0)
          const BifuChoice(value: 'question', label: '查看完整问题与全部回答'),
        if (detail.type != ZhihuItemType.daily)
          const BifuChoice(value: 'comments', label: '查看全部评论'),
        if (tocEntries.isNotEmpty)
          BifuChoice(value: 'toc', label: '文章目录（${tocEntries.length} 节）'),
        const BifuChoice(value: 'long_image', label: '生成长图'),
        const BifuChoice(value: 'share', label: '分享链接'),
        const BifuChoice(
          value: 'share_obsidian',
          label: '分享到 Obsidian（文字 + 图片）',
        ),
        const BifuChoice(value: 'copy_md', label: '导出 / 复制 Markdown'),
        const BifuChoice(value: 'share_md', label: '系统分享 Markdown 正文'),
        const BifuChoice(value: 'browser', label: '在系统浏览器打开'),
        const BifuChoice(value: 'immersive', label: '切换沉浸阅读模式'),
        BifuChoice(
          value: 'incognito',
          label: incognito ? '关闭无痕阅读（当前不记历史）' : '开启无痕阅读（不记历史）',
        ),
        if (detail.author.id.isNotEmpty)
          BifuChoice(
            value: 'block_author',
            label: '屏蔽作者「${detail.author.name}」',
            destructive: true,
          ),
      ],
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'question':
        openQuestion(context, detail.questionId, initialTitle: detail.title);
      case 'comments':
        unawaited(_openAllComments());
      case 'toc':
        await _showTocSheet(detail);
      case 'long_image':
        await openLongImage(context, detail, parsed: _parsed);
      case 'share':
        await NativeChannels.shareText(
          '${detail.title}\n${detail.shareUrl}',
          subject: detail.title,
        );
      case 'share_obsidian':
        await _shareToObsidian(detail);
      case 'copy_md':
        final md = htmlToMarkdown(
          detail.contentHtml,
          title: detail.title,
          author: detail.author.name,
          sourceUrl: detail.shareUrl,
        );
        await showBifuCopyDialog(context, md.isNotEmpty ? md : _copyTextOf(detail));
      case 'share_md':
        final md = htmlToMarkdown(
          detail.contentHtml,
          title: detail.title,
          author: detail.author.name,
          sourceUrl: detail.shareUrl,
        );
        await NativeChannels.shareText(md, subject: detail.title);
      case 'browser':
        await NativeChannels.openInSystemBrowser(detail.shareUrl);
      case 'immersive':
        final s = context.read<BifuSettings>();
        await s.setImmersiveReading(!s.immersiveReading);
      case 'incognito':
        final s = context.read<BifuSettings>();
        await s.setIncognitoReading(!s.incognitoReading);
        if (mounted) {
          showBifuToast(
            context,
            s.incognitoReading ? '已开启无痕阅读，后续浏览不写入历史' : '已关闭无痕阅读',
          );
        }
      case 'block_author':
        await context.read<FilterEngine>().blockUser(
          detail.author.id,
          detail.author.name,
        );
        if (mounted) showBifuToast(context, '已屏蔽「${detail.author.name}」');
    }
  }

  /// 正文内嵌「知乎视频」卡片 → 原生播放页。
  void _openVideo(ZhihuContentDetail detail, VideoBlock block) {
    final videoId = block.videoId.isNotEmpty
        ? block.videoId
        : (RegExp(r'/video/(\d+)').firstMatch(block.url)?.group(1) ?? '');
    if (videoId.isEmpty) {
      if (block.url.isNotEmpty) openZhihuUrl(context, block.url);
      return;
    }
    openZhihuVideo(
      context,
      videoId: videoId,
      title: block.title,
      coverUrl: block.coverUrl,
      contentId: detail.id,
      contentType: detail.type,
      shareUrl: block.url.isNotEmpty
          ? block.url
          : 'https://www.zhihu.com/video/$videoId',
    );
  }

  void _onDoubleTapContent() {    final action = context.read<BifuSettings>().doubleTapAction;
    if (action == DoubleTapAction.voteUp) {
      _vote(VoteState.up);
    } else if (action == DoubleTapAction.openComments && _detail != null) {
      unawaited(_openAllComments());
    }
  }

  /// 卡片内 / 悬浮栏共用的互动操作行：图标优先（赞同计数、反对、评论计数、收藏、下一篇）。
  ///
  /// 不再用 `FittedBox(fit: BoxFit.scaleDown)` 整行缩小字号，保证 360dp 小屏与长数字下
  /// 文字与图标始终保持正常可读尺寸。
  Widget _buildActionRow(
    BuildContext context,
    ZhihuContentDetail detail, {
    required int effectiveCommentCount,
    required bool canGoNext,
    required String scopeKey,
    bool compact = false,
  }) {
    final commentLabel = effectiveCommentCount > 0
        ? formatCount(effectiveCommentCount)
        : (compact ? '评论' : '');
    final commentTooltip = effectiveCommentCount > 0
        ? '评论 ${formatCount(effectiveCommentCount)}'
        : '评论';
    final gap = compact ? 4.0 : 2.0;
    return Row(
      mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
      children: [
        _VotePill(
          upvoted: detail.voteState == VoteState.up,
          downvoted: detail.voteState == VoteState.down,
          count: detail.voteupCount,
          onUp: () => _vote(VoteState.up),
          onDown: () => _vote(VoteState.down),
        ),
        if (compact) const SizedBox(width: 6) else const Spacer(),
        _BarIconBtn(
          key: ValueKey('$scopeKey-comment'),
          glyph: BifuGlyphs.comment,
          label: commentLabel,
          tooltip: commentTooltip,
          prominent: compact,
          onTap: _openAllComments,
        ),
        SizedBox(width: gap),
        _BarIconBtn(
          key: ValueKey('$scopeKey-favorite'),
          glyph: BifuGlyphs.bookmark,
          active: detail.isFavorited,
          fill: detail.isFavorited ? 1 : 0,
          tooltip: detail.isFavorited ? '已收藏' : '收藏',
          onTap: _openCollectDialog,
        ),
        if (canGoNext) ...[
          SizedBox(width: gap),
          _BarIconBtn(
            key: ValueKey('$scopeKey-next'),
            glyph: BifuGlyphs.nextArrow,
            tooltip: '下一篇',
            onTap: _openNextInQueue,
          ),
        ],
      ],
    );
  }

  /// 悬浮互动操作栏：支持「紧凑型」（收窄居中、评论胶囊放大方便单手点击）
  /// 与「宽幅型」（恢复原版整宽铺开样式），均走统一的液态玻璃表面。
  /// 滚动到正文卡片内嵌操作行附近时淡出下滑，由卡片内嵌操作行接管。
  Widget _buildDockBar(
    BuildContext context,
    ZhihuContentDetail detail, {
    required double bottomPadding,
    required bool hideBottomBar,
    required int effectiveCommentCount,
    required bool canGoNext,
  }) {
    final scheme = context.colorScheme;
    final isM3 = context.isM3;
    final compact =
        context.select<BifuSettings, AnswerDockLayout>(
          (s) => s.answerDockLayout,
        ) ==
        AnswerDockLayout.compact;
    final dockPadding = compact
        ? const EdgeInsets.symmetric(horizontal: 8, vertical: 5)
        : const EdgeInsets.symmetric(horizontal: 10, vertical: 6);
    final dockBg = isM3
        ? scheme.surfaceContainerHigh
        : SurfaceLevel.floatingOf(scheme).colorOf(scheme);
    return Positioned(
      left: 14,
      right: 14,
      bottom: bottomPadding + (compact ? 16 : 12),
      child: IgnorePointer(
        key: _dockKey,
        ignoring: hideBottomBar,
        // 滑出隐藏后自动 Offstage，把内部 BackdropFilter 从合成树撤除，零隐藏期 GPU 开销。
        child: BifuSlideHidden(
          hidden: hideBottomBar,
          offset: const Offset(0, 1.4),
          duration: context.motionDuration(const Duration(milliseconds: 260)),
          curve: Curves.easeOutCubic,
          child: AnimatedOpacity(
            opacity: hideBottomBar ? 0 : 1,
            duration: context.motionDuration(const Duration(milliseconds: 180)),
            curve: Curves.easeOutCubic,
            child: Center(
              heightFactor: 1,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: isM3 && context.isM3GlassOn
                    ? M3GlassSurface(
                        key: const ValueKey('answer-dock-bar'),
                        tier: M3GlassTier.chrome,
                        baseColor: scheme.surfaceContainerHigh,
                        baseAlpha: 0.76,
                        baseSigma: 18.0,
                        borderRadius: BorderRadius.circular(M3Corner.full),
                        borderEdges: M3GlassBorderEdges.all,
                        grouped: true,
                        elevation: 6,
                        child: Padding(
                          padding: dockPadding,
                          child: _buildActionRow(
                            context,
                            detail,
                            effectiveCommentCount: effectiveCommentCount,
                            canGoNext: canGoNext,
                            scopeKey: 'answer-dock-action',
                            compact: compact,
                          ),
                        ),
                      )
                    : BifuGlassSurface(
                        key: const ValueKey('answer-dock-bar'),
                        pill: true,
                        fallbackColor: dockBg,
                        shadows: dockShadows(scheme),
                        child: Padding(
                          padding: dockPadding,
                          child: _buildActionRow(
                            context,
                            detail,
                            effectiveCommentCount: effectiveCommentCount,
                            canGoNext: canGoNext,
                            scopeKey: 'answer-dock-action',
                            compact: compact,
                          ),
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAnswerCard(
    BuildContext context,
    ZhihuContentDetail detail, {
    required int effectiveCommentCount,
    required bool canGoNext,
  }) {
    final scheme = context.colorScheme;
    final following = detail.author.isFollowing;
    final metaText = joinMeta([
      if (detail.updatedTime > 0)
        '编辑于 ${formatZhihuTime(detail.updatedTime)}'
      else if (detail.createdTime > 0)
        '发布于 ${formatZhihuTime(detail.createdTime)}',
      detail.ipInfo,
    ]);

    final isM3 = context.isM3;
    final (:immersive, :flat) = context.select<
      BifuSettings,
      ({bool immersive, bool flat})
    >(
      (s) => (immersive: s.immersiveReading, flat: s.flatAnswerBody),
    );
    final rawCardBg = isM3
        ? scheme.surfaceContainerLow
        : SurfaceLevel.card.colorOf(scheme);
    // 长文阅读卡片守住最小可读不透明度（0.80），沉浸阅读下保持实底。
    final cardBg = isM3 && rawCardBg.a < 0.999
        ? rawCardBg.withValues(
            alpha: immersive
                ? 1.0
                : (rawCardBg.a < 0.80 ? 0.80 : rawCardBg.a),
          )
        : rawCardBg;
    final cardSide = isM3
        ? m3ReadingBorderSide(context, fill: cardBg)
        : BorderSide.none;

    final Decoration containerDecoration = flat
        ? BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: scheme.outlineVariant.withValues(alpha: 0.45),
                width: 0.6,
              ),
            ),
          )
        : ShapeDecoration(
            color: cardBg,
            shape: styleShape(
              context,
              isM3 ? M3Corner.lg : AppCorner.xl,
              side: cardSide,
            ),
          );

    return Padding(
      padding: flat ? EdgeInsets.zero : const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: RepaintBoundary(
        child: Container(
            key: const ValueKey('answer-body-container'),
            padding: flat
                ? const EdgeInsets.fromLTRB(16, 8, 16, 12)
                : const EdgeInsets.fromLTRB(18, 16, 18, 16),
            decoration: containerDecoration,
            child: SurfaceScope(
              level: flat ? SurfaceLevel.page : SurfaceLevel.card,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 作者信息行
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: detail.author.tokenOrId.isNotEmpty
                              ? () => openPeople(
                                  context,
                                  tokenOrId: detail.author.tokenOrId,
                                  initialName: detail.author.name,
                                )
                              : null,
                          child: Row(
                            children: [
                              Avatar(url: detail.author.avatarUrl, size: 38),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      detail.author.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: context.tuneText(
                                        AppTextStyle.headline,
                                        FontCategory.author,
                                        color: scheme.onSurface,
                                      ),
                                    ),
                                    if (detail.author.headline.isNotEmpty) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        detail.author.headline,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: AppTextStyle.caption1
                                            .of(context)
                                            .copyWith(
                                              color: scheme.onSurfaceVariant,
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
                      if (detail.author.tokenOrId.isNotEmpty) ...[
                        const SizedBox(width: 10),
                        PressScale(
                          scale: 0.94,
                          child: BifuTapSurface(
                            pill: true,
                            fill: following
                                ? scheme.surfaceContainerHighest
                                : scheme.primary,
                            onPressed: _toggleFollowAuthor,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 7,
                              ),
                              child: Text(
                                following ? '已关注' : '关注',
                                style: AppTextStyle.footnote
                                    .of(context, emphasized: true)
                                    .copyWith(
                                      color: following
                                          ? scheme.onSurfaceVariant
                                          : scheme.onPrimary,
                                    ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (metaText.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      metaText,
                      key: const ValueKey('answer-date-header'),
                      style: AppTextStyle.caption1
                          .of(context)
                          .copyWith(
                            color: scheme.onSurfaceVariant.withValues(
                              alpha: 0.85,
                            ),
                          ),
                    ),
                    const SizedBox(height: 12),
                  ] else
                    const SizedBox(height: 16),
                  // 正文 AST 渲染
                  SelectionArea(
                    onSelectionChanged: (selected) {
                      _selectedText = selected?.plainText ?? '';
                    },
                    contextMenuBuilder: _buildSelectionMenu,
                    // 放在 SelectionArea 内部（位于 RichContentView 之上），避免 Android 上
                    // SelectableRegion 的 TapAndHorizontalDragGestureRecognizer
                    // （eagerVictoryOnDrag=true）抢先吞掉单指横向滑动；代码块/公式/表格的
                    // 横向 ScrollView 仍在更深层，保持内部横滑优先。
                    child: _AnswerSwipePassthrough(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        // 双击正文：赞 / 开评论（只限正文区域，不干扰卡片底部操作行）。
                        onDoubleTap: _onDoubleTapContent,
                        child: RichContentView(
                          content: _parsed,
                          onLinkTap: (url) => openZhihuUrl(context, url),
                          onImageTap: (urls, idx) =>
                              openImageViewer(context, urls, idx),
                          onImageLongPress: (url) =>
                              openImageViewer(context, [url], 0),
                          onVideoTap: (block) => _openVideo(detail, block),
                          segmentInfos: detail.segmentInfos,
                          // 已有划线的点赞 / 评论属于阅读能力，不因
                          // allow_segment_interaction=0（禁止新建划线）而从界面消失。
                          onSegmentTap: _openSegmentMark,
                          preferParagraphTap: true,
                        ),
                      ),
                    ),
                  ),
                  if (detail.images.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (var i = 0; i < detail.images.length; i++)
                          GestureDetector(
                            onTap: () =>
                                openImageViewer(context, detail.images, i),
                            child: ImageOriginAnchor(
                              tag: bifuImageHeroTag(detail.images[i]),
                              cornerRadius: 10,
                              fit: BoxFit.cover,
                              child: ImagePressFeedback(
                                cornerRadius: 10,
                                child: RemoteImage(
                                  url: detail.images[i],
                                  width: 108,
                                  height: 108,
                                  maxCacheWidth: 360,
                                  radius: BorderRadius.circular(10),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                  // 正文卡片内嵌操作行：悬浮栏滚到这里时淡出，由它接管并继续
                  // 固定在卡片底部——操作控件看起来就长在回答正文卡片内部。
                  KeyedSubtree(
                    key: _cardFooterKey,
                    child: Container(
                      key: const ValueKey('answer-card-actions'),
                      margin: const EdgeInsets.only(top: 14),
                      padding: const EdgeInsets.only(top: 12),
                      decoration: BoxDecoration(
                        border: Border(
                          top: BorderSide(
                            color: scheme.outlineVariant.withValues(alpha: 0.5),
                            width: 0.5,
                          ),
                        ),
                      ),
                      child: _buildActionRow(
                        context,
                        detail,
                        effectiveCommentCount: effectiveCommentCount,
                        canGoNext: canGoNext,
                        scopeKey: 'answer-card-action',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
    );
  }

  Widget _buildCommentsHeaderAndInput(
    BuildContext context,
    ZhihuContentDetail detail,
  ) {
    final scheme = context.colorScheme;
    final effectiveCount = math.max(_commentTotal, detail.commentCount);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 22, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                effectiveCount > 0
                    ? '全部评论 (${formatCount(effectiveCount)})'
                    : '全部评论',
                style: AppTextStyle.headline.of(context).copyWith(
                  fontSize: 18,
                  fontWeight: FontWeightScope.resolve(context, FontWeight.w700),
                  color: scheme.onSurface,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_replyTarget != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8, left: 4, right: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '回复 ${_replyTarget!.author.name}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.caption1
                          .of(context, emphasized: true)
                          .copyWith(color: scheme.primary),
                    ),
                  ),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() => _replyTarget = null),
                    child: Padding(
                      padding: const EdgeInsets.all(2),
                      child: GlyphIcon(
                        Glyphs.close,
                        size: 14,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.fromLTRB(16, 4, 6, 4),
            decoration: ShapeDecoration(
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.72),
              shape: AppShape.full,
            ),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _commentInputCtrl,
                    focusNode: _commentFocusNode,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _sendInlineComment(),
                    style: AppTextStyle.subheadline
                        .of(context)
                        .copyWith(color: scheme.onSurface),
                    decoration: InputDecoration.collapsed(
                      hintText: _replyTarget != null
                          ? '回复 ${_replyTarget!.author.name}…'
                          : '说点什么...',
                      hintStyle: AppTextStyle.subheadline
                          .of(context)
                          .copyWith(
                            color: scheme.onSurfaceVariant.withValues(
                              alpha: 0.72,
                            ),
                          ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _commentInputCtrl,
                  builder: (context, value, _) {
                    final hasText = value.text.trim().isNotEmpty;
                    return BifuTapSurface(
                      pill: true,
                      onPressed: _sendingComment ? null : _sendInlineComment,
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: _sendingComment
                            ? const ActivityIndicator(size: 16)
                            : GlyphIcon(
                                BifuGlyphs.paperPlane,
                                size: 19,
                                color: hasText
                                    ? scheme.primary
                                    : scheme.onSurfaceVariant.withValues(
                                        alpha: 0.65,
                                      ),
                              ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildImmersiveHeader(
    BuildContext context, {
    required String title,
    required double topInset,
    required String allAnswersLabel,
    required VoidCallback? onOpenQuestion,
    required bool showSwipeNextHint,
  }) {
    final scheme = context.colorScheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, topInset + 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title.isNotEmpty)
            GestureDetector(
              onTap: onOpenQuestion,
              child: Text(
                title,
                style: AnswerHeaderDelegate.titleTextStyleOf(context),
              ),
            ),
          if (allAnswersLabel.isNotEmpty || showSwipeNextHint) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                if (allAnswersLabel.isNotEmpty)
                  GestureDetector(
                    onTap: onOpenQuestion,
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: allAnswersLabel,
                            style: AppTextStyle.footnote
                                .of(context, emphasized: true)
                                .copyWith(
                                  color: scheme.primary,
                                  decoration: TextDecoration.underline,
                                  decorationColor: scheme.primary.withValues(
                                    alpha: 0.45,
                                  ),
                                ),
                          ),
                          TextSpan(
                            text: ' ›',
                            style: AppTextStyle.footnote
                                .of(context, emphasized: true)
                                .copyWith(color: scheme.primary),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (showSwipeNextHint) ...[
                  const Spacer(),
                  Text(
                    '左滑下一篇',
                    style: AppTextStyle.caption1
                        .of(context)
                        .copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final immersive = context.select<BifuSettings, bool>(
      (s) => s.immersiveReading,
    );
    final detail = _detail;
    final nextIdx = _peekNextIndex();
    final prevIdx = _peekPrevIndex();
    final canGoNext =
        nextIdx != null ||
        (_sameQuestionMode && _boundQuestionId > 0 && !_questionEnd);
    final canGoPrev = prevIdx != null;
    final nextHintName = nextIdx != null && nextIdx < _queue.length
        ? _queue[nextIdx].author.name
        : '';
    final prevHintName = prevIdx != null && prevIdx < _queue.length
        ? _queue[prevIdx].author.name
        : '';

    final topInset = MediaQuery.paddingOf(context).top;
    final bottomPadding = MediaQuery.paddingOf(context).bottom;
    final keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 80;

    // 想法没有标题：顶栏收成 56dp 的返回栏，页面里只留那张想法卡片。
    final isPin = (detail?.type ?? widget.type) == ZhihuItemType.pin;
    final displayTitle = isPin
        ? ''
        : (detail?.title.isNotEmpty == true)
        ? detail!.title
        : _currentTitle;
    final effectiveQuestionId = (detail?.questionId ?? 0) > 0
        ? detail!.questionId
        : _boundQuestionId;
    final totalAnswers = (detail?.answerCount ?? 0) > 0
        ? detail!.answerCount
        : _questionAnswerTotal;
    final allAnswersLabel = effectiveQuestionId > 0 && !isPin
        ? (totalAnswers > 0
              ? '查看全部 ${formatCount(totalAnswers)} 个回答'
              : '查看全部回答')
        : '';
    final VoidCallback? onOpenQuestion = effectiveQuestionId > 0 && !isPin
        ? () => openQuestion(
            context,
            effectiveQuestionId,
            initialTitle: displayTitle,
          )
        : null;
    // 双栏右栏里左右滑切回答会和「跟手返回」抢同一个横向手势，也会把左边列表
    // 刚点中的那条悄悄换掉：宽屏直接关掉队列滑动，下钻交给右栏自己的导航。
    final twoPane = context.canShowTwoPane;
    final showSwipeHint = canGoNext && effectiveQuestionId > 0 && !twoPane;
    final effectiveCommentCount = math.max(
      _commentTotal,
      detail?.commentCount ?? 0,
    );

    final scrollBody = LayoutBuilder(
      builder: (context, constraints) {
        final viewportWidth = constraints.maxWidth > 0
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        final titleMetrics = AnswerHeaderDelegate.measureTitle(
          context: context,
          title: displayTitle,
          viewportWidth: viewportWidth,
        );
        final metaHeight = AnswerHeaderDelegate.metaHeightOf(context);
        final headerDelegate = AnswerHeaderDelegate(
          topInset: topInset,
          viewportWidth: viewportWidth,
          title: displayTitle,
          titleMetrics: titleMetrics,
          metaHeight: metaHeight,
          onBack: () => Navigator.of(context).maybePop(),
          onMore: _showMoreMenu,
          onTitleTap: onOpenQuestion,
          allAnswersLabel: allAnswersLabel,
          onAllAnswersTap: onOpenQuestion,
          showSwipeNextHint: showSwipeHint,
        );

        final slivers = <Widget>[
          if (!immersive)
            SliverPersistentHeader(pinned: true, delegate: headerDelegate)
          else
            SliverToBoxAdapter(
              child: _buildImmersiveHeader(
                context,
                title: displayTitle,
                topInset: topInset,
                allAnswersLabel: allAnswersLabel,
                onOpenQuestion: onOpenQuestion,
                showSwipeNextHint: showSwipeHint,
              ),
            ),
        ];

        if (_loading && detail == null) {
          slivers.add(
            const SliverFillRemaining(
              hasScrollBody: false,
              child: BifuLoading(label: '正在加载正文…'),
            ),
          );
        } else if (_error != null && detail == null) {
          slivers.add(
            SliverFillRemaining(
              hasScrollBody: false,
              child: BifuEmpty(
                title: '加载失败',
                message: _error,
                icon: BifuGlyphs.newspaper,
                action: Column(
                  children: [
                    if (_riskUrl != null) ...[
                      FilledButton(
                        onPressed: () async {
                          final ok = await openRiskControlVerify(
                            context,
                            _riskUrl!,
                          );
                          if (ok == true && mounted) _load();
                        },
                        child: const Text('前往安全验证'),
                      ),
                      const SizedBox(height: 8),
                    ],
                    FilledButton(onPressed: _load, child: const Text('重试')),
                  ],
                ),
              ),
            ),
          );
        } else if (detail != null) {
          slivers.add(
            SliverToBoxAdapter(
              child: _buildAnswerCard(
                context,
                detail,
                effectiveCommentCount: effectiveCommentCount,
                canGoNext: canGoNext,
              ),
            ),
          );

          if (detail.type != ZhihuItemType.daily) {
            slivers.add(
              SliverToBoxAdapter(
                child: _buildCommentsHeaderAndInput(context, detail),
              ),
            );
            if (_commentsLoading && _comments.isEmpty) {
              slivers.add(
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 28),
                    child: Center(child: ActivityIndicator(size: 20)),
                  ),
                ),
              );
            } else if (_commentsError != null && _comments.isEmpty) {
              slivers.add(
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 16,
                    ),
                    child: Column(
                      children: [
                        Text(
                          _commentsError!,
                          textAlign: TextAlign.center,
                          style: AppTextStyle.footnote
                              .of(context)
                              .copyWith(color: scheme.onSurfaceVariant),
                        ),
                        const SizedBox(height: 6),
                        TextButton(
                          onPressed: () => _loadComments(force: true),
                          child: const Text('重新加载评论'),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            } else if (_comments.isEmpty) {
              slivers.add(
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 22),
                    child: Center(
                      child: Text(
                        '暂无评论，来说点什么吧',
                        style: AppTextStyle.footnote
                            .of(context)
                            .copyWith(
                              color: scheme.onSurfaceVariant.withValues(
                                alpha: 0.78,
                              ),
                            ),
                      ),
                    ),
                  ),
                ),
              );
            } else {
              final previewCount = math.min(
                _comments.length,
                _inlinePreviewLimit,
              );
              final hasMoreComments =
                  effectiveCommentCount > previewCount ||
                  _comments.length > previewCount;
              slivers.add(
                SliverList.builder(
                  itemCount: previewCount + (hasMoreComments ? 1 : 0),
                  itemBuilder: (context, i) {
                    if (i >= previewCount) {
                      return Padding(
                        padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
                        child: Center(
                          child: BifuTapSurface(
                            pill: true,
                            fill: scheme.surfaceContainerHighest.withValues(
                              alpha: 0.65,
                            ),
                            onPressed: _openAllComments,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 9,
                              ),
                              child: Text(
                                effectiveCommentCount > 0
                                    ? '查看全部 ${formatCount(effectiveCommentCount)} 条评论 ›'
                                    : '查看全部评论 ›',
                                style: AppTextStyle.footnote
                                    .of(context, emphasized: true)
                                    .copyWith(color: scheme.primary),
                              ),
                            ),
                          ),
                        ),
                      );
                    }
                    final c = _comments[i];
                    return InlineCommentTile(
                      comment: c,
                      onLike: () => _toggleCommentLike(i),
                      onReply: () => _startReplyTo(c),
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
                        contentType: detail.type,
                        contentId: detail.id,
                      ),
                      onImageTap: (urls, idx) =>
                          openImageViewer(context, urls, idx),
                      // 长按内联评论取文字，点按仍是回复：和楼中楼的复制手势一致。
                      onLongPress: () =>
                          showBifuCopyDialog(context, commentPlainText(c)),
                    );
                  },
                ),
              );
            }
          }

          slivers.add(
            SliverToBoxAdapter(
              child: SizedBox(
                height: keyboardVisible ? 28 : bottomPadding + 96,
              ),
            ),
          );
        }

        return ChromeScrollListener(
          hideAfterPixels: 96,
          onHiddenChanged: (hidden) {
            if (_bottomBarHidden != hidden) {
              setState(() => _bottomBarHidden = hidden);
            }
          },
          child: CustomScrollView(
            controller: _scrollCtrl,
            scrollCacheExtent: const ScrollCacheExtent.pixels(600),
            slivers: slivers,
          ),
        );
      },
    );

    final animatedBody = TweenAnimationBuilder<double>(
      key: ValueKey('article-switch-$_switchEpoch'),
      tween: Tween(begin: _switchEpoch == 0 ? 1.0 : 0.0, end: 1.0),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) {
        if (t >= 0.999 || _switchDirection == 0) return child!;
        return Opacity(
          opacity: t.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset((1 - t) * 28 * _switchDirection, 0),
            child: child,
          ),
        );
      },
      child: scrollBody,
    );

    // 正文卡片内嵌操作行已进入悬浮栏位置时，悬浮栏淡出让位（融入卡片）。
    final hideBottomBar =
        immersive || keyboardVisible || _bottomBarHidden || _dockMerged;

    return PrismScaffold(
      bar: const ZeroAppBar(),
      body: Stack(
        children: [
          Positioned.fill(
            child: _AnswerSwipeContainer(
              canGoNext: canGoNext && !twoPane,
              canGoPrev: canGoPrev && !twoPane,
              nextHintName: nextHintName,
              prevHintName: prevHintName,
              onSwipeNext: _openNextInQueue,
              onSwipePrev: _openPrevInQueue,
              child: animatedBody,
            ),
          ),
          // 悬浮底部互动操作栏
          if (detail != null && detail.type != ZhihuItemType.daily)
            _buildDockBar(
              context,
              detail,
              bottomPadding: bottomPadding,
              hideBottomBar: hideBottomBar,
              effectiveCommentCount: effectiveCommentCount,
              canGoNext: canGoNext,
            ),
        ],
      ),
    );
  }
}

/// 定向水平滑动切换回答容器：
/// - 从右往左滑（dx < 0）在 `canGoNext` 为真时触发下一篇；
/// - 从左往右滑（dx > 0）在 `canGoPrev` 为真时触发上一篇；
/// - 处于第 1 篇（`!canGoPrev`）时向右滑动立即放弃手势竞技场，让 PrismUI `CardPageRoute` 接管跟手返回。
class _AnswerSwipeContainer extends StatefulWidget {
  const _AnswerSwipeContainer({
    required this.canGoNext,
    required this.canGoPrev,
    required this.nextHintName,
    required this.prevHintName,
    required this.onSwipeNext,
    required this.onSwipePrev,
    required this.child,
  });

  final bool canGoNext;
  final bool canGoPrev;
  final String nextHintName;
  final String prevHintName;
  final VoidCallback onSwipeNext;
  final VoidCallback onSwipePrev;
  final Widget child;

  @override
  State<_AnswerSwipeContainer> createState() => _AnswerSwipeContainerState();
}

class _AnswerSwipeController {
  bool canGoNext = false;
  bool canGoPrev = false;
  double leadingEdgeGuard = 28.0;
  double trailingEdgeGuard = 28.0;
  double viewportWidth = 0;
  final Set<int> yieldedPointers = <int>{};
  GestureDragStartCallback? onStart;
  GestureDragUpdateCallback? onUpdate;
  GestureDragEndCallback? onEnd;
  GestureDragCancelCallback? onCancel;
}

class _AnswerSwipeScope extends InheritedWidget {
  const _AnswerSwipeScope({
    required this.controller,
    required super.child,
  });

  final _AnswerSwipeController controller;

  static _AnswerSwipeController? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_AnswerSwipeScope>()
      ?.controller;

  @override
  bool updateShouldNotify(covariant _AnswerSwipeScope oldWidget) =>
      oldWidget.controller != controller;
}

/// 挂在 `SelectionArea` 内部，确保单指横向切回答识别器早于 `SelectableRegion`
/// 的 `TapAndHorizontalDragGestureRecognizer` 收到触控事件：
/// - 鼠标点击拖动仍交还给 `SelectionArea` 框选文本；
/// - 触控双击紧接着拖动（按词选区）仍让位给 `SelectionArea`；
/// - 代码块/公式/表格的横向 `SingleChildScrollView` 位于更深层，保持内部横滑优先。
class _AnswerSwipePassthrough extends StatefulWidget {
  const _AnswerSwipePassthrough({required this.child});

  final Widget child;

  @override
  State<_AnswerSwipePassthrough> createState() =>
      _AnswerSwipePassthroughState();
}

class _AnswerSwipePassthroughState extends State<_AnswerSwipePassthrough> {
  static const _touchDevices = <PointerDeviceKind>{
    PointerDeviceKind.touch,
    PointerDeviceKind.stylus,
    PointerDeviceKind.invertedStylus,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.unknown,
  };

  _AnswerSwipeController? _controller;
  int? _observedPointer;
  Offset? _downPos;
  Duration? _downTime;
  int? _downButtons;
  bool _movedPastSlop = false;
  Duration? _lastTapUpTime;
  Offset? _lastTapUpPos;
  int? _lastTapButtons;
  int _consecutiveTapCount = 0;

  @override
  void dispose() {
    final pointer = _observedPointer;
    if (pointer != null) {
      _controller?.yieldedPointers.remove(pointer);
    }
    super.dispose();
  }

  void _resetTapSeries() {
    _consecutiveTapCount = 0;
    _lastTapUpTime = null;
    _lastTapUpPos = null;
    _lastTapButtons = null;
  }

  void _handlePointerDown(PointerDownEvent event) {
    if (event.kind == PointerDeviceKind.mouse || _observedPointer != null) {
      return;
    }
    _observedPointer = event.pointer;
    _downPos = event.position;
    _downTime = event.timeStamp;
    _downButtons = event.buttons;
    _movedPastSlop = false;

    final lastUp = _lastTapUpTime;
    final lastPos = _lastTapUpPos;
    final sameSeries =
        lastUp != null &&
        lastPos != null &&
        _lastTapButtons == event.buttons &&
        (event.timeStamp - lastUp) <= kDoubleTapTimeout &&
        (event.position - lastPos).distance <= kDoubleTapSlop;
    if (sameSeries) {
      _consecutiveTapCount += 1;
    } else {
      _consecutiveTapCount = 1;
    }
    // Android / mobile 原生第 2 次轻触紧接着拖动用于按词选区，
    // 同步标记内外两层识别器让位给 SelectionArea。
    if (_consecutiveTapCount == 2) {
      _controller?.yieldedPointers.add(event.pointer);
    } else {
      _controller?.yieldedPointers.remove(event.pointer);
    }
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (event.pointer != _observedPointer || _movedPastSlop) return;
    final downPos = _downPos;
    if (downPos == null) return;
    final slop = computeHitSlop(
      event.kind,
      MediaQuery.maybeGestureSettingsOf(context),
    );
    if ((event.position - downPos).distance > slop) {
      _movedPastSlop = true;
      _resetTapSeries();
    }
  }

  void _handlePointerUp(PointerUpEvent event) {
    if (event.pointer != _observedPointer) return;
    _controller?.yieldedPointers.remove(event.pointer);
    final downTime = _downTime;
    _observedPointer = null;
    _downPos = null;
    _downTime = null;
    final isCleanTap =
        !_movedPastSlop &&
        downTime != null &&
        (event.timeStamp - downTime) < kLongPressTimeout;
    if (!isCleanTap) {
      _resetTapSeries();
      return;
    }
    if (_consecutiveTapCount >= 2) {
      _resetTapSeries();
    } else {
      _lastTapUpTime = event.timeStamp;
      _lastTapUpPos = event.position;
      _lastTapButtons = _downButtons;
    }
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    if (event.pointer != _observedPointer) return;
    _controller?.yieldedPointers.remove(event.pointer);
    _observedPointer = null;
    _downPos = null;
    _downTime = null;
    _resetTapSeries();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _AnswerSwipeScope.maybeOf(context);
    if (!identical(_controller, controller)) {
      final pointer = _observedPointer;
      if (pointer != null) {
        _controller?.yieldedPointers.remove(pointer);
      }
      _controller = controller;
    }
    if (controller == null) return widget.child;
    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: {
        _DirectionalAnswerDragRecognizer:
            GestureRecognizerFactoryWithHandlers<
              _DirectionalAnswerDragRecognizer
            >(
              () => _DirectionalAnswerDragRecognizer(
                debugOwner: this,
                supportedDevices: _touchDevices,
              ),
              (instance) {
                instance
                  ..controller = controller
                  ..onStart = controller.onStart
                  ..onUpdate = controller.onUpdate
                  ..onEnd = controller.onEnd
                  ..onCancel = controller.onCancel;
              },
            ),
      },
      // 被动 Listener 放在 RawGestureDetector 内侧：按下时先更新 yieldedPointers，
      // 抬起时即使子段落 TapGestureRecognizer 先赢下竞技场也能准确记下第 1 次轻触。
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _handlePointerDown,
        onPointerMove: _handlePointerMove,
        onPointerUp: _handlePointerUp,
        onPointerCancel: _handlePointerCancel,
        child: widget.child,
      ),
    );
  }
}

class _AnswerSwipeContainerState extends State<_AnswerSwipeContainer>
    with SingleTickerProviderStateMixin {
  static const _maxOffset = 108.0;
  static const _triggerOffset = 52.0;
  static const _flingVelocity = 480.0;

  late final AnimationController _snapCtrl;
  late final _AnswerSwipeController _controller;
  double _snapStart = 0;
  double _rawDrag = 0;
  double _offset = 0;
  double? _lastGlobalX;
  VelocityTracker? _velocityTracker;
  bool _hapticFired = false;

  @override
  void initState() {
    super.initState();
    _controller = _AnswerSwipeController()
      ..onStart = _onDragStart
      ..onUpdate = _onDragUpdate
      ..onEnd = _onDragEnd
      ..onCancel = _onDragCancel;
    _snapCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    )..addListener(() {
        final t = Curves.easeOutCubic.transform(_snapCtrl.value);
        setState(() => _offset = _snapStart * (1 - t));
      });
  }

  @override
  void dispose() {
    _snapCtrl.dispose();
    super.dispose();
  }

  double _damp(double raw) {
    if (raw == 0) return 0;
    final sign = raw < 0 ? -1.0 : 1.0;
    final mag = raw.abs();
    return sign * _maxOffset * (1 - math.exp(-mag / 135.0));
  }

  void _resetDragTracking() {
    _rawDrag = 0;
    _lastGlobalX = null;
    _velocityTracker = null;
    _hapticFired = false;
  }

  void _onDragStart(DragStartDetails details) {
    _snapCtrl.stop();
    _resetDragTracking();
    _lastGlobalX = details.globalPosition.dx;
    final tracker = VelocityTracker.withKind(
      details.kind ?? PointerDeviceKind.touch,
    );
    if (details.sourceTimeStamp != null) {
      tracker.addPosition(details.sourceTimeStamp!, details.globalPosition);
    }
    _velocityTracker = tracker;
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (PredictiveBack.coordinator.fallbackInProgress) {
      _resetDragTracking();
      if (_offset != 0) setState(() => _offset = 0);
      return;
    }
    // 统一按全局坐标计算水平增量，避免内层识别器位于 Transform.translate
    // 下方时出现本地坐标反馈抖动。
    final globalX = details.globalPosition.dx;
    final dx = _lastGlobalX != null ? globalX - _lastGlobalX! : details.delta.dx;
    _lastGlobalX = globalX;
    if (details.sourceTimeStamp != null) {
      _velocityTracker?.addPosition(
        details.sourceTimeStamp!,
        details.globalPosition,
      );
    }
    if (dx == 0) return;
    _rawDrag += dx;
    if (_rawDrag < 0 && !widget.canGoNext) _rawDrag = 0;
    if (_rawDrag > 0 && !widget.canGoPrev) _rawDrag = 0;
    final nextOffset = _damp(_rawDrag);
    if (!_hapticFired && nextOffset.abs() >= _triggerOffset) {
      _hapticFired = true;
      HapticFeedback.selectionClick();
    } else if (_hapticFired && nextOffset.abs() < _triggerOffset) {
      _hapticFired = false;
    }
    setState(() => _offset = nextOffset);
  }

  void _onDragEnd(DragEndDetails details) {
    if (PredictiveBack.coordinator.fallbackInProgress) {
      _resetDragTracking();
      _snapBack();
      return;
    }
    final vx =
        _velocityTracker?.getVelocityEstimate()?.pixelsPerSecond.dx ??
        details.velocity.pixelsPerSecond.dx;
    final triggerNext =
        widget.canGoNext &&
        (_offset <= -_triggerOffset ||
            (_rawDrag < -22 && vx <= -_flingVelocity));
    final triggerPrev =
        widget.canGoPrev &&
        (_offset >= _triggerOffset ||
            (_rawDrag > 22 && vx >= _flingVelocity));

    _resetDragTracking();

    if (triggerNext) {
      setState(() => _offset = 0);
      widget.onSwipeNext();
      return;
    }
    if (triggerPrev) {
      setState(() => _offset = 0);
      widget.onSwipePrev();
      return;
    }
    _snapBack();
  }

  void _onDragCancel() {
    _resetDragTracking();
    _snapBack();
  }

  void _snapBack() {
    if (_offset.abs() < 0.5) {
      if (_offset != 0) setState(() => _offset = 0);
      return;
    }
    _snapStart = _offset;
    _snapCtrl
      ..value = 0
      ..forward();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final showingNext = _offset < -6;
    final showingPrev = _offset > 6;
    final armed = _offset.abs() >= _triggerOffset;
    final progress = (_offset.abs() / _triggerOffset).clamp(0.0, 1.0);
    _controller
      ..canGoNext = widget.canGoNext
      ..canGoPrev = widget.canGoPrev
      ..leadingEdgeGuard = 28.0
      ..trailingEdgeGuard = 28.0
      ..viewportWidth = MediaQuery.sizeOf(context).width;

    return _AnswerSwipeScope(
      controller: _controller,
      child: RawGestureDetector(
        behavior: HitTestBehavior.translucent,
        gestures: {
          _DirectionalAnswerDragRecognizer:
              GestureRecognizerFactoryWithHandlers<
                _DirectionalAnswerDragRecognizer
              >(
                () => _DirectionalAnswerDragRecognizer(debugOwner: this),
                (instance) {
                  instance
                    ..controller = _controller
                    ..onStart = _onDragStart
                    ..onUpdate = _onDragUpdate
                    ..onEnd = _onDragEnd
                    ..onCancel = _onDragCancel;
                },
              ),
        },
        child: Stack(
          clipBehavior: Clip.hardEdge,
          children: [
            Transform.translate(
              offset: Offset(_offset, 0),
              child: widget.child,
            ),
            if (showingNext)
              Positioned(
                right: 12,
                top: 0,
                bottom: 0,
                child: Center(
                  child: _SwipeEdgeHint(
                    armed: armed,
                    progress: progress,
                    glyph: BifuGlyphs.nextArrow,
                    title: armed ? '松手切下一篇' : '左滑下一篇',
                    subtitle: widget.nextHintName,
                    scheme: scheme,
                  ),
                ),
              ),
            if (showingPrev)
              Positioned(
                left: 12,
                top: 0,
                bottom: 0,
                child: Center(
                  child: _SwipeEdgeHint(
                    armed: armed,
                    progress: progress,
                    glyph: Glyphs.chevronBack,
                    title: armed ? '松手回上一篇' : '右滑上一篇',
                    subtitle: widget.prevHintName,
                    scheme: scheme,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _DirectionalAnswerDragRecognizer extends HorizontalDragGestureRecognizer {
  _DirectionalAnswerDragRecognizer({
    super.debugOwner,
    super.supportedDevices,
  }) {
    onlyAcceptDragOnThreshold = true;
  }

  _AnswerSwipeController? controller;
  bool _yieldThisPointer = false;
  double? _downX;
  double? _downY;
  double _absDyMoved = 0;

  bool get _allowLeftDrag => controller?.canGoNext ?? false;
  bool get _allowRightDrag => controller?.canGoPrev ?? false;
  double get _leadingEdgeGuard => controller?.leadingEdgeGuard ?? 0;
  double get _trailingEdgeGuard => controller?.trailingEdgeGuard ?? 0;
  double get _viewportWidth => controller?.viewportWidth ?? 0;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    _downX = event.position.dx;
    _downY = event.position.dy;
    _absDyMoved = 0;
    _yieldThisPointer =
        controller?.yieldedPointers.contains(event.pointer) ?? false;
    super.addAllowedPointer(event);
  }

  bool get _startedInLeadingEdge =>
      _leadingEdgeGuard > 0 && _downX != null && _downX! <= _leadingEdgeGuard;

  bool get _startedInTrailingEdge =>
      _trailingEdgeGuard > 0 &&
      _viewportWidth > 0 &&
      _downX != null &&
      _downX! >= _viewportWidth - _trailingEdgeGuard;

  double _effectiveSlop(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) {
    // 鼠标不走 kPrecisePointerHitSlop（1dp），避免微抖误切回答；
    // 触控严格对齐系统/Flutter 阈值，避免被 SelectableRegion 或 ScrollView 抢跑。
    if (pointerDeviceKind == PointerDeviceKind.mouse) {
      return deviceTouchSlop ?? kTouchSlop;
    }
    return deviceTouchSlop ?? computeHitSlop(pointerDeviceKind, gestureSettings);
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) {
    if (_yieldThisPointer || PredictiveBack.coordinator.fallbackInProgress) {
      return false;
    }
    final slop = _effectiveSlop(pointerDeviceKind, deviceTouchSlop);
    final dx = globalDistanceMoved;
    if (dx.abs() <= slop) return false;
    // 竖向位移大于横向位移时交给外层 CustomScrollView，避免下滑阅读误切回答。
    if (_absDyMoved > dx.abs()) return false;
    if (dx < -slop && _allowLeftDrag && !_startedInTrailingEdge) {
      return true;
    }
    if (dx > slop && _allowRightDrag && !_startedInLeadingEdge) {
      return true;
    }
    return false;
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent && _downY != null) {
      _absDyMoved = math.max(_absDyMoved, (event.position.dy - _downY!).abs());
    }
    super.handleEvent(event);
    if (event is PointerMoveEvent) {
      if (_yieldThisPointer || PredictiveBack.coordinator.fallbackInProgress) {
        resolve(GestureDisposition.rejected);
        return;
      }
      final rejectSlop = math.min(
        10.0,
        _effectiveSlop(event.kind, gestureSettings?.touchSlop),
      );
      // 左右两侧 28dp 边缘起手时优先让给系统/预测性返回手势（兼容左右手单手返回），
      // 屏幕中部区域起手才切上一篇/下一篇，互不冲突也不双触发。
      if (_startedInLeadingEdge && globalDistanceMoved > 6.0) {
        resolve(GestureDisposition.rejected);
      } else if (_startedInTrailingEdge && globalDistanceMoved < -6.0) {
        resolve(GestureDisposition.rejected);
      } else if (!_allowRightDrag && globalDistanceMoved > rejectSlop) {
        resolve(GestureDisposition.rejected);
      } else if (!_allowLeftDrag && globalDistanceMoved < -rejectSlop) {
        resolve(GestureDisposition.rejected);
      }
    }
  }
}

class _SwipeEdgeHint extends StatelessWidget {
  const _SwipeEdgeHint({
    required this.armed,
    required this.progress,
    required this.glyph,
    required this.title,
    required this.subtitle,
    required this.scheme,
  });

  final bool armed;
  final double progress;
  final Glyph glyph;
  final String title;
  final String subtitle;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    final p = progress.clamp(0.0, 1.0);
    final isM3 = context.isM3;
    final hasGlass = !isM3 && bifuResolveGlassStyle(context) != null;
    final fg = armed ? scheme.onPrimary : scheme.onSurface;
    final subFg = armed
        ? scheme.onPrimary.withValues(alpha: 0.85)
        : scheme.onSurfaceVariant;
    final content = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 112),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GlyphIcon(glyph, size: 17, color: fg),
            const SizedBox(height: 4),
            Text(
              title,
              textAlign: TextAlign.center,
              style: AppTextStyle.caption2
                  .of(context, emphasized: true)
                  .copyWith(color: fg),
            ),
            if (subtitle.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: AppTextStyle.caption2.of(context).copyWith(color: subFg),
              ),
            ],
          ],
        ),
      ),
    );
    if (isM3 && context.isM3GlassOn) {
      return M3GlassSurface(
        tier: M3GlassTier.chrome,
        baseColor: armed ? scheme.primary : scheme.surfaceContainerHigh,
        baseAlpha: (armed ? 0.78 : 0.74) * p,
        baseSigma: 18.0,
        borderRadius: BorderRadius.circular(14),
        borderEdges: M3GlassBorderEdges.all,
        elevation: 6,
        child: Opacity(opacity: p, child: content),
      );
    }
    if (hasGlass) {
      // LiquidGlass 通过 style.scale(p) 渐现材质与折射，避免外层 Opacity 破坏采样。
      return BifuGlassSurface(
        borderRadius: BorderRadius.circular(14),
        tint: armed ? scheme.primary : null,
        tintAlpha: armed ? 0.72 : null,
        materialization: p,
        shadows: dockShadows(scheme),
        child: Opacity(opacity: p, child: content),
      );
    }
    final bg = armed
        ? scheme.primary
        : SurfaceLevel.floatingOf(scheme).colorOf(scheme);
    return Opacity(
      opacity: p,
      child: BifuGlassSurface(
        borderRadius: BorderRadius.circular(14),
        tint: armed ? scheme.primary : null,
        fallbackColor: bg,
        shadows: dockShadows(scheme),
        child: content,
      ),
    );
  }
}

class _VotePill extends StatelessWidget {
  const _VotePill({
    required this.upvoted,
    required this.downvoted,
    required this.count,
    required this.onUp,
    required this.onDown,
  });

  final bool upvoted;
  final bool downvoted;
  final int count;
  final VoidCallback onUp;
  final VoidCallback onDown;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final upLabel = count > 0 ? formatCount(count) : '赞同';
    final upTooltip = upvoted ? '取消赞同' : '赞同';
    final downTooltip = downvoted ? '取消反对' : '反对';
    if (context.isM3) {
      final duration = context.motionDuration(M3Motion.fastSpatialDuration);
      final curve = M3Motion.springCurve(
        M3Motion.fastSpatial,
        M3Motion.fastSpatialDuration,
      );
      final innerCorner = Radius.circular(context.corner(M3Corner.xs));
      const fullCorner = Radius.circular(M3Corner.full);
      final upRadius = upvoted
          ? const BorderRadius.all(fullCorner)
          : BorderRadius.horizontal(left: fullCorner, right: innerCorner);
      final downRadius = downvoted
          ? const BorderRadius.all(fullCorner)
          : BorderRadius.horizontal(left: innerCorner, right: fullCorner);
      final upBg = upvoted
          ? scheme.primaryContainer
          : scheme.surfaceContainerHigh;
      final upFg = upvoted
          ? scheme.onPrimaryContainer
          : scheme.onSurfaceVariant;
      final downBg = downvoted
          ? scheme.errorContainer
          : scheme.surfaceContainerHigh;
      final downFg = downvoted
          ? scheme.onErrorContainer
          : scheme.onSurfaceVariant;
      return Row(
        key: const ValueKey('m3-connected-vote-group'),
        mainAxisSize: MainAxisSize.min,
        children: [
          Tooltip(
            message: upTooltip,
            child: Semantics(
              button: true,
              label: count > 0 ? '$upTooltip $upLabel' : upTooltip,
              child: AnimatedContainer(
                duration: duration,
                curve: curve,
                decoration: ShapeDecoration(
                  color: upBg,
                  shape: RoundedRectangleBorder(borderRadius: upRadius),
                ),
                child: PressSurface(
                  fill: const Color(0x00000000),
                  shape: RoundedRectangleBorder(borderRadius: upRadius),
                  look: PressLook.ink,
                  inkColor: upFg,
                  onPressed: onUp,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        GlyphIcon(
                          BifuGlyphs.upvote,
                          size: 13,
                          color: upFg,
                          fill: upvoted ? 1 : 0,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          upLabel,
                          maxLines: 1,
                          softWrap: false,
                          style: AppTextStyle.caption1
                              .of(context, emphasized: true)
                              .copyWith(color: upFg),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 2),
          Tooltip(
            message: downTooltip,
            child: Semantics(
              button: true,
              label: downTooltip,
              child: AnimatedContainer(
                duration: duration,
                curve: curve,
                decoration: ShapeDecoration(
                  color: downBg,
                  shape: RoundedRectangleBorder(borderRadius: downRadius),
                ),
                child: PressSurface(
                  fill: const Color(0x00000000),
                  shape: RoundedRectangleBorder(borderRadius: downRadius),
                  look: PressLook.ink,
                  inkColor: downFg,
                  onPressed: onDown,
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: GlyphIcon(
                      BifuGlyphs.downvote,
                      size: 12,
                      color: downFg,
                      fill: downvoted ? 1 : 0,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Tooltip(
          message: upTooltip,
          child: Semantics(
            button: true,
            label: count > 0 ? '$upTooltip $upLabel' : upTooltip,
            child: BifuTapSurface(
              pill: true,
              fill: upvoted
                  ? scheme.primary
                  : scheme.primary.withValues(alpha: 0.12),
              onPressed: onUp,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    GlyphIcon(
                      BifuGlyphs.upvote,
                      size: 13,
                      color: upvoted ? scheme.onPrimary : scheme.primary,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      upLabel,
                      maxLines: 1,
                      softWrap: false,
                      style: AppTextStyle.caption1
                          .of(context, emphasized: true)
                          .copyWith(
                            color: upvoted ? scheme.onPrimary : scheme.primary,
                          ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 4),
        Tooltip(
          message: downTooltip,
          child: Semantics(
            button: true,
            label: downTooltip,
            child: BifuTapSurface(
              pill: true,
              fill: downvoted
                  ? scheme.error.withValues(alpha: 0.18)
                  : scheme.surfaceContainerHighest.withValues(alpha: 0.7),
              onPressed: onDown,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: GlyphIcon(
                  BifuGlyphs.downvote,
                  size: 12,
                  color: downvoted ? scheme.error : scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _BarIconBtn extends StatelessWidget {
  const _BarIconBtn({
    super.key,
    required this.glyph,
    required this.tooltip,
    required this.onTap,
    this.label = '',
    this.active = false,
    this.fill = 0,
    this.prominent = false,
  });

  final Glyph glyph;
  final String label;
  final String tooltip;
  final VoidCallback onTap;
  final bool active;
  final double fill;
  final bool prominent;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final color = active ? scheme.primary : scheme.onSurfaceVariant;
    final hasLabel = label.isNotEmpty;
    final pillFill = prominent
        ? (context.isM3
              ? scheme.secondaryContainer.withValues(alpha: 0.72)
              : scheme.onSurface.withValues(alpha: dark ? 0.12 : 0.06))
        : const Color(0x00000000);
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: tooltip,
        child: BifuTapSurface(
          pill: true,
          fill: pillFill,
          onPressed: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: prominent ? 44 : 32,
              minHeight: prominent ? 36 : 34,
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: prominent ? 10 : (hasLabel ? 7 : 6),
                vertical: 7,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  GlyphIcon(glyph, size: 18, color: color, fill: fill),
                  if (hasLabel) ...[
                    const SizedBox(width: 4),
                    Text(
                      label,
                      maxLines: 1,
                      softWrap: false,
                      style: AppTextStyle.caption1.of(context).copyWith(
                        color: color,
                        fontWeight: FontWeightScope.resolve(
                          context,
                          prominent ? FontWeight.w600 : FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
