import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../core/html_ast.dart';
import '../../data/account_store.dart';
import '../../data/filter_engine.dart';
import '../../data/models.dart';
import '../../data/native_channels.dart';
import '../../data/repo.dart';
import '../../data/settings.dart';
import '../routes.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';
import '../widgets/remote_image.dart';
import '../widgets/rich_content.dart';

/// 回答 / 专栏文章 / 想法 / 日报 统一阅读页。
///
/// 阅读知乎回答时支持左右滑动切换同一问题的下一篇 / 上一篇回答：
/// - 从右往左滑（←）切换到下一篇回答；
/// - 从左往右滑（→）切回上一篇回答；
/// - 处于第 1 篇回答时从左往右滑自动交还给 PrismUI 路由执行跟手返回。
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
  final _scrollCtrl = ScrollController();
  ZhihuContentDetail? _detail;
  ParsedRichContent _parsed = const ParsedRichContent(blocks: [], imageUrls: []);
  bool _loading = true;
  String? _error;
  String? _riskUrl;
  bool _barsHidden = false;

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
  final Set<int> _prefetchingIds = {};
  int _loadSeq = 0;
  int _switchDirection = 0;
  int _switchEpoch = 0;

  @override
  void initState() {
    super.initState();
    _initQueue();
    _load();
    if (_sameQuestionMode && _boundQuestionId > 0 && _queue.length <= 1) {
      unawaited(_loadMoreQuestionAnswers());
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
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final seq = ++_loadSeq;
    final targetType = _currentType;
    final targetId = _currentId;

    setState(() {
      _loading = true;
      _error = null;
      _riskUrl = null;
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
        _loading = false;
      });
      await repo.recordVisit(
        type: detail.type,
        id: detail.id,
        questionId: detail.questionId,
        title: detail.title,
        authorName: detail.author.name,
        authorAvatar: detail.author.avatarUrl,
        excerpt: detail.excerpt,
      );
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
      _barsHidden = false;
      _error = null;
      _riskUrl = null;
      _switchDirection = direction;
      _switchEpoch++;
      if (cachedDetail != null && cachedParsed != null) {
        _detail = cachedDetail;
        _parsed = cachedParsed;
        _loading = false;
      } else {
        _detail = null;
        _loading = true;
      }
    });

    if (_scrollCtrl.hasClients) {
      _scrollCtrl.jumpTo(0);
    }

    if (cachedDetail != null && cachedParsed != null) {
      ++_loadSeq;
      final repo = context.read<ZhihuRepo>();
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
      showBifuToast(context, '$e', level: BannerLevel.error);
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
      if (mounted) showBifuToast(context, '$e', level: BannerLevel.error);
    }
  }

  Future<void> _showMoreMenu() async {
    final detail = _detail;
    if (detail == null) return;
    final choice = await showBifuChoices<String>(
      context,
      title: '更多操作',
      choices: [
        if (detail.questionId > 0)
          const BifuChoice(value: 'question', label: '查看完整问题与全部回答'),
        const BifuChoice(value: 'share', label: '分享链接'),
        const BifuChoice(value: 'copy_md', label: '复制正文（Markdown/纯文本）'),
        const BifuChoice(value: 'browser', label: '在系统浏览器打开'),
        const BifuChoice(value: 'immersive', label: '切换沉浸阅读模式'),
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
      case 'share':
        await NativeChannels.shareText(
          '${detail.title}\n${detail.shareUrl}',
          subject: detail.title,
        );
      case 'copy_md':
        final md =
            '# ${detail.title}\n\n作者：${detail.author.name}\n\n${stripHtmlText(detail.contentHtml)}\n\n原文：${detail.shareUrl}';
        await Clipboard.setData(ClipboardData(text: md));
        if (mounted) showBifuToast(context, '正文已复制到剪贴板');
      case 'browser':
        await NativeChannels.openInSystemBrowser(detail.shareUrl);
      case 'immersive':
        final s = context.read<BifuSettings>();
        await s.setImmersiveReading(!s.immersiveReading);
      case 'block_author':
        await context.read<FilterEngine>().blockUser(
          detail.author.id,
          detail.author.name,
        );
        if (mounted) showBifuToast(context, '已屏蔽「${detail.author.name}」');
    }
  }

  void _onDoubleTapContent() {
    final action = context.read<BifuSettings>().doubleTapAction;
    if (action == DoubleTapAction.voteUp) {
      _vote(VoteState.up);
    } else if (action == DoubleTapAction.openComments && _detail != null) {
      openComments(
        context,
        contentType: _detail!.type,
        contentId: _detail!.id,
        totalCount: _detail!.commentCount,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final immersive = context.watch<BifuSettings>().immersiveReading;
    final detail = _detail;
    final nextIdx = _peekNextIndex();
    final prevIdx = _peekPrevIndex();
    final canGoNext =
        nextIdx != null ||
        (_sameQuestionMode && _boundQuestionId > 0 && !_questionEnd);
    final canGoPrev = prevIdx != null;
    final nextHintName =
        nextIdx != null && nextIdx < _queue.length
            ? _queue[nextIdx].author.name
            : '';
    final prevHintName =
        prevIdx != null && prevIdx < _queue.length
            ? _queue[prevIdx].author.name
            : '';

    Widget bodyContent;
    if (_loading && detail == null) {
      bodyContent = const BifuLoading(label: '正在加载正文…');
    } else if (_error != null && detail == null) {
      bodyContent = BifuEmpty(
        title: '加载失败',
        message: _error,
        icon: BifuGlyphs.newspaper,
        action: Column(
          children: [
            if (_riskUrl != null) ...[
              FilledButton(
                onPressed: () async {
                  final ok = await openRiskControlVerify(context, _riskUrl!);
                  if (ok == true && mounted) _load();
                },
                child: const Text('前往安全验证'),
              ),
              const SizedBox(height: 8),
            ],
            FilledButton(onPressed: _load, child: const Text('重试')),
          ],
        ),
      );
    } else {
      bodyContent = ChromeScrollListener(
        onHiddenChanged: (hidden) {
          if (_barsHidden != hidden) {
            setState(() => _barsHidden = hidden);
          }
        },
        child: GestureDetector(
          onDoubleTap: _onDoubleTapContent,
          child: ListView(
            controller: _scrollCtrl,
            padding: EdgeInsets.fromLTRB(
              16,
              immersive
                  ? MediaQuery.paddingOf(context).top + 12
                  : pageTopInset(context) + 4,
              16,
              MediaQuery.paddingOf(context).bottom + 92,
            ),
            children: [
              // 完整问题标题（不截断）
              GestureDetector(
                onTap: detail!.questionId > 0
                    ? () => openQuestion(
                        context,
                        detail.questionId,
                        initialTitle: detail.title,
                      )
                    : null,
                child: Text(
                  detail.title,
                  style: AppTextStyle.title2
                      .of(context)
                      .copyWith(
                        color: scheme.onSurface,
                        fontWeight: FontWeight.w700,
                        height: 1.35,
                      ),
                ),
              ),
              if (detail.questionId > 0) ...[
                const SizedBox(height: 6),
                Row(
                  children: [
                    GestureDetector(
                      onTap: () => openQuestion(
                        context,
                        detail.questionId,
                        initialTitle: detail.title,
                      ),
                      child: Text(
                        (detail.answerCount > 0 || _questionAnswerTotal > 0)
                            ? '查看全部 ${formatCount(detail.answerCount > 0 ? detail.answerCount : _questionAnswerTotal)} 个回答 ›'
                            : '查看全部回答 ›',
                        style: AppTextStyle.footnote
                            .of(context)
                            .copyWith(
                              color: scheme.primary,
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                    ),
                    if (canGoNext) ...[
                      const Spacer(),
                      Text(
                        '左滑下一篇',
                        style: AppTextStyle.caption2
                            .of(context)
                            .copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ],
                ),
              ],
              const SizedBox(height: 14),
              // 作者行
              BifuCard(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                onPressed: detail.author.tokenOrId.isNotEmpty
                    ? () => openPeople(
                        context,
                        tokenOrId: detail.author.tokenOrId,
                        initialName: detail.author.name,
                      )
                    : null,
                child: Row(
                  children: [
                    Avatar(url: detail.author.avatarUrl, size: 36),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            detail.author.name,
                            style: AppTextStyle.subheadline
                                .of(context)
                                .copyWith(fontWeight: FontWeight.w600),
                          ),
                          if (detail.author.headline.isNotEmpty)
                            Text(
                              detail.author.headline,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyle.caption1
                                  .of(context)
                                  .copyWith(color: scheme.onSurfaceVariant),
                            ),
                        ],
                      ),
                    ),
                    if (detail.author.tokenOrId.isNotEmpty)
                      TextButton(
                        onPressed: () async {
                          if (!context.read<AccountStore>().isLoggedIn) {
                            showBifuToast(context, '请先登录');
                            return;
                          }
                          final nextFollow = !detail.author.isFollowing;
                          try {
                            await context.read<ZhihuRepo>().toggleFollowUser(
                              detail.author.tokenOrId,
                              follow: nextFollow,
                            );
                            if (mounted) {
                              final updated = detail.copyWith(
                                author: detail.author.copyWith(
                                  isFollowing: nextFollow,
                                ),
                              );
                              _detailCache[updated.id] = updated;
                              setState(() => _detail = updated);
                            }
                          } on Object catch (e) {
                            if (mounted) {
                              showBifuToast(
                                context,
                                '$e',
                                level: BannerLevel.error,
                              );
                            }
                          }
                        },
                        child: Text(detail.author.isFollowing ? '已关注' : '关注'),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              // 正文 AST 渲染
              RichContentView(
                content: _parsed,
                onLinkTap: (url) => openZhihuUrl(context, url),
                onImageTap: (urls, idx) => openImageViewer(context, urls, idx),
                onImageLongPress: (url) => openImageViewer(context, [url], 0),
              ),
              if (detail.images.isNotEmpty) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (var i = 0; i < detail.images.length; i++)
                      GestureDetector(
                        onTap: () => openImageViewer(context, detail.images, i),
                        child: RemoteImage(
                          url: detail.images[i],
                          width: 108,
                          height: 108,
                          radius: BorderRadius.circular(10),
                        ),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 20),
              Text(
                joinMeta([
                  if (detail.updatedTime > 0)
                    '编辑于 ${formatZhihuTime(detail.updatedTime)}'
                  else if (detail.createdTime > 0)
                    '发布于 ${formatZhihuTime(detail.createdTime)}',
                  detail.ipInfo,
                ]),
                style: AppTextStyle.caption1
                    .of(context)
                    .copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      );
    }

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
      child: bodyContent,
    );

    return BifuPage(
      title: _currentTitle.isEmpty ? '阅读' : _currentTitle,
      hidden: _barsHidden || immersive,
      actions: [
        IconButton(
          onPressed: _showMoreMenu,
          tooltip: '更多',
          icon: const GlyphIcon(BifuGlyphs.more, size: 20),
        ),
      ],
      body: Stack(
        children: [
          Positioned.fill(
            child: _AnswerSwipeContainer(
              canGoNext: canGoNext,
              canGoPrev: canGoPrev,
              nextHintName: nextHintName,
              prevHintName: prevHintName,
              onSwipeNext: _openNextInQueue,
              onSwipePrev: _openPrevInQueue,
              child: animatedBody,
            ),
          ),
          // 悬浮底部互动操作栏
          if (detail != null && detail.type != ZhihuItemType.daily)
            Positioned(
              left: 14,
              right: 14,
              bottom: MediaQuery.paddingOf(context).bottom + 12,
              child: IgnorePointer(
                ignoring: _barsHidden || immersive,
                child: AnimatedSlide(
                  offset: (_barsHidden || immersive)
                      ? const Offset(0, 1.5)
                      : Offset.zero,
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  child: AnimatedOpacity(
                    opacity: (_barsHidden || immersive) ? 0 : 1,
                    duration: const Duration(milliseconds: 160),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: ShapeDecoration(
                        color: SurfaceLevel.floatingOf(scheme).colorOf(scheme),
                        shadows: dockShadows(scheme),
                        shape: AppShape.full,
                      ),
                      child: Row(
                        children: [
                          _VotePill(
                            upvoted: detail.voteState == VoteState.up,
                            downvoted: detail.voteState == VoteState.down,
                            count: detail.voteupCount,
                            onUp: () => _vote(VoteState.up),
                            onDown: () => _vote(VoteState.down),
                          ),
                          const Spacer(),
                          _BarIconBtn(
                            glyph: BifuGlyphs.comment,
                            label: formatCount(detail.commentCount),
                            onTap: () => openComments(
                              context,
                              contentType: detail.type,
                              contentId: detail.id,
                              totalCount: detail.commentCount,
                            ),
                          ),
                          const SizedBox(width: 4),
                          _BarIconBtn(
                            glyph: BifuGlyphs.bookmark,
                            active: detail.isFavorited,
                            label: detail.isFavorited ? '已藏' : '收藏',
                            onTap: _openCollectDialog,
                          ),
                          if (canGoNext) ...[
                            const SizedBox(width: 4),
                            _BarIconBtn(
                              glyph: BifuGlyphs.nextArrow,
                              label: '下一篇',
                              onTap: _openNextInQueue,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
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

class _AnswerSwipeContainerState extends State<_AnswerSwipeContainer>
    with SingleTickerProviderStateMixin {
  static const _maxOffset = 108.0;
  static const _triggerOffset = 52.0;
  static const _flingVelocity = 480.0;

  late final AnimationController _snapCtrl;
  double _snapStart = 0;
  double _rawDrag = 0;
  double _offset = 0;
  bool _hapticFired = false;

  @override
  void initState() {
    super.initState();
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

  void _onDragStart(DragStartDetails details) {
    _snapCtrl.stop();
    _rawDrag = 0;
    _hapticFired = false;
  }

  void _onDragUpdate(DragUpdateDetails details) {
    final dx = details.delta.dx;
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
    final vx = details.velocity.pixelsPerSecond.dx;
    final triggerNext =
        widget.canGoNext &&
        (_offset <= -_triggerOffset ||
            (_rawDrag < -22 && vx <= -_flingVelocity));
    final triggerPrev =
        widget.canGoPrev &&
        (_offset >= _triggerOffset ||
            (_rawDrag > 22 && vx >= _flingVelocity));

    _rawDrag = 0;
    _hapticFired = false;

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
    _rawDrag = 0;
    _hapticFired = false;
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

    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: {
        _DirectionalAnswerDragRecognizer:
            GestureRecognizerFactoryWithHandlers<
              _DirectionalAnswerDragRecognizer
            >(
              () => _DirectionalAnswerDragRecognizer(debugOwner: this),
              (instance) {
                instance
                  ..allowLeftDrag = widget.canGoNext
                  ..allowRightDrag = widget.canGoPrev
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
                child: Opacity(
                  opacity: progress,
                  child: _SwipeEdgeHint(
                    armed: armed,
                    glyph: BifuGlyphs.nextArrow,
                    title: armed ? '松手切下一篇' : '左滑下一篇',
                    subtitle: widget.nextHintName,
                    scheme: scheme,
                  ),
                ),
              ),
            ),
          if (showingPrev)
            Positioned(
              left: 12,
              top: 0,
              bottom: 0,
              child: Center(
                child: Opacity(
                  opacity: progress,
                  child: _SwipeEdgeHint(
                    armed: armed,
                    glyph: Glyphs.chevronBack,
                    title: armed ? '松手回上一篇' : '右滑上一篇',
                    subtitle: widget.prevHintName,
                    scheme: scheme,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _DirectionalAnswerDragRecognizer extends HorizontalDragGestureRecognizer {
  _DirectionalAnswerDragRecognizer({super.debugOwner}) {
    onlyAcceptDragOnThreshold = true;
  }

  bool allowLeftDrag = false;
  bool allowRightDrag = false;

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) {
    const slop = 16.0;
    if (globalDistanceMoved < -slop && allowLeftDrag) return true;
    if (globalDistanceMoved > slop && allowRightDrag) return true;
    return false;
  }

  @override
  void handleEvent(PointerEvent event) {
    super.handleEvent(event);
    if (event is PointerMoveEvent) {
      // 未启用右滑（第 1 篇回答）时一旦检测到向右拖即主动退让，
      // 确保 PrismUI CardPageRoute 的右滑跟手返回始终顺滑可用。
      if (!allowRightDrag && globalDistanceMoved > 10.0) {
        resolve(GestureDisposition.rejected);
      } else if (!allowLeftDrag && globalDistanceMoved < -10.0) {
        resolve(GestureDisposition.rejected);
      }
    }
  }
}

class _SwipeEdgeHint extends StatelessWidget {
  const _SwipeEdgeHint({
    required this.armed,
    required this.glyph,
    required this.title,
    required this.subtitle,
    required this.scheme,
  });

  final bool armed;
  final Glyph glyph;
  final String title;
  final String subtitle;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    final bg = armed
        ? scheme.primary
        : SurfaceLevel.floatingOf(scheme).colorOf(scheme);
    final fg = armed ? scheme.onPrimary : scheme.onSurface;
    final subFg = armed
        ? scheme.onPrimary.withValues(alpha: 0.85)
        : scheme.onSurfaceVariant;

    return Container(
      constraints: const BoxConstraints(maxWidth: 112),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
      decoration: ShapeDecoration(
        color: bg,
        shadows: dockShadows(scheme),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          GlyphIcon(glyph, size: 17, color: fg),
          const SizedBox(height: 4),
          Text(
            title,
            textAlign: TextAlign.center,
            style: AppTextStyle.caption2
                .of(context)
                .copyWith(color: fg, fontWeight: FontWeight.w600),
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
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                GlyphIcon(
                  BifuGlyphs.upvote,
                  size: 13,
                  color: upvoted ? scheme.onPrimary : scheme.primary,
                ),
                const SizedBox(width: 5),
                Text(
                  '赞同 ${formatCount(count)}',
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
        const SizedBox(width: 4),
        BifuTapSurface(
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
      ],
    );
  }
}

class _BarIconBtn extends StatelessWidget {
  const _BarIconBtn({
    required this.glyph,
    required this.label,
    required this.onTap,
    this.active = false,
  });

  final Glyph glyph;
  final String label;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final color = active ? scheme.primary : scheme.onSurfaceVariant;
    return BifuTapSurface(
      pill: true,
      onPressed: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            GlyphIcon(glyph, size: 17, color: color),
            const SizedBox(width: 4),
            Text(
              label,
              style: AppTextStyle.caption1
                  .of(context)
                  .copyWith(color: color, fontWeight: FontWeight.w500),
            ),
          ],
        ),
      ),
    );
  }
}
