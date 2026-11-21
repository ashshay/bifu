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
class ArticlePage extends StatefulWidget {
  const ArticlePage({
    super.key,
    required this.type,
    required this.id,
    this.initialTitle = '',
    this.initialQuestionId = 0,
    this.readingQueue = const [],
    this.queueIndex = -1,
  });

  final ZhihuItemType type;
  final int id;
  final String initialTitle;
  final int initialQuestionId;
  final List<ZhihuFeedItem> readingQueue;
  final int queueIndex;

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
  late int _currentQueueIdx = widget.queueIndex;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _riskUrl = null;
    });
    try {
      final repo = context.read<ZhihuRepo>();
      ZhihuContentDetail detail;
      if (_currentType == ZhihuItemType.article) {
        detail = await repo.fetchArticleDetail(_currentId);
      } else if (_currentType == ZhihuItemType.pin) {
        detail = await repo.fetchPinDetail(_currentId);
      } else if (_currentType == ZhihuItemType.daily) {
        final story = await repo.fetchDailyStoryDetail(_currentId);
        detail = ZhihuContentDetail(
          type: ZhihuItemType.daily,
          id: story.id,
          title: story.title,
          contentHtml: story.bodyHtml,
          author: ZhihuAuthor(name: story.hint.isEmpty ? '知乎日报' : story.hint),
          shareUrl: story.url,
        );
      } else {
        detail = await repo.fetchAnswerDetail(_currentId);
      }
      if (!mounted) return;
      final parsed = parseZhihuHtml(detail.contentHtml);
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
    } on ZhihuRiskControlException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _riskUrl = e.redirectUrl;
          _loading = false;
        });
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

  Future<void> _vote(VoteState desired) async {
    final detail = _detail;
    if (detail == null) return;
    if (!context.read<AccountStore>().isLoggedIn) {
      showBifuToast(context, '请先登录后再投票');
      return;
    }
    final nextState = detail.voteState == desired ? VoteState.neutral : desired;
    final delta = (nextState == VoteState.up ? 1 : 0) -
        (detail.voteState == VoteState.up ? 1 : 0);
    if (nextState == VoteState.up) HapticFeedback.lightImpact();
    setState(() {
      _detail = detail.copyWith(
        voteState: nextState,
        voteupCount: (detail.voteupCount + delta).clamp(0, 1 << 30),
      );
    });
    try {
      await context.read<ZhihuRepo>().voteContent(
        type: detail.type,
        id: detail.id,
        targetState: nextState,
      );
    } on Object catch (e) {
      if (!mounted) return;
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
        setState(() => _detail = detail.copyWith(isFavorited: true));
        showBifuToast(context, '已收藏');
      }
    } on Object catch (e) {
      if (mounted) showBifuToast(context, '$e', level: BannerLevel.error);
    }
  }

  void _openNextInQueue() {
    if (widget.readingQueue.isEmpty || _currentQueueIdx < 0) return;
    final filter = context.read<FilterEngine>();
    final skipRead = context.read<BifuSettings>().skipReadAnswers;
    var nextIdx = _currentQueueIdx + 1;
    while (nextIdx < widget.readingQueue.length) {
      final cand = widget.readingQueue[nextIdx];
      final key = '${cand.type.name}:${cand.id}';
      if (!skipRead || !filter.isRead(key)) break;
      nextIdx++;
    }
    if (nextIdx >= widget.readingQueue.length) {
      showBifuToast(context, '已经是列表中的最后一条内容了');
      return;
    }
    final nextItem = widget.readingQueue[nextIdx];
    setState(() {
      _currentQueueIdx = nextIdx;
      _currentType = nextItem.type;
      _currentId = nextItem.id;
      _currentTitle = nextItem.title;
      _detail = null;
    });
    _scrollCtrl.jumpTo(0);
    _load();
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
        final md = '# ${detail.title}\n\n作者：${detail.author.name}\n\n${stripHtmlText(detail.contentHtml)}\n\n原文：${detail.shareUrl}';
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
    final hasNext =
        widget.readingQueue.isNotEmpty &&
        _currentQueueIdx >= 0 &&
        _currentQueueIdx + 1 < widget.readingQueue.length;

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
            child: _loading && detail == null
                ? const BifuLoading(label: '正在加载正文…')
                : _error != null && detail == null
                ? BifuEmpty(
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
                  )
                : ChromeScrollListener(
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
                        (immersive ? MediaQuery.paddingOf(context).top + 12 : pageTopInset(context) + 4),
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
                          GestureDetector(
                            onTap: () => openQuestion(
                              context,
                              detail.questionId,
                              initialTitle: detail.title,
                            ),
                            child: Text(
                              '查看全部 ${formatCount(detail.answerCount)} 个回答 ›',
                              style: AppTextStyle.footnote
                                  .of(context)
                                  .copyWith(
                                    color: scheme.primary,
                                    fontWeight: FontWeight.w600,
                                  ),
                            ),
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
                                          .copyWith(
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                    if (detail.author.headline.isNotEmpty)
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
                                      await context
                                          .read<ZhihuRepo>()
                                          .toggleFollowUser(
                                            detail.author.tokenOrId,
                                            follow: nextFollow,
                                          );
                                      if (mounted) {
                                        setState(() {
                                          _detail = detail.copyWith(
                                            author: detail.author.copyWith(
                                              isFollowing: nextFollow,
                                            ),
                                          );
                                        });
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
                                  child: Text(
                                    detail.author.isFollowing ? '已关注' : '关注',
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 18),
                        // 正文 AST 渲染
                        RichContentView(
                          content: _parsed,
                          onLinkTap: (url) => openZhihuUrl(context, url),
                          onImageTap: (urls, idx) =>
                              openImageViewer(context, urls, idx),
                          onImageLongPress: (url) =>
                              openImageViewer(context, [url], 0),
                        ),
                        if (detail.images.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (var i = 0; i < detail.images.length; i++)
                                GestureDetector(
                                  onTap: () => openImageViewer(
                                    context,
                                    detail.images,
                                    i,
                                  ),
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
                      if (hasNext) ...[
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
