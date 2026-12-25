import 'dart:async';

import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../core/html_ast.dart';
import '../../data/account_store.dart';
import '../../data/filter_engine.dart';
import '../../data/font_scale.dart';
import '../../data/models.dart';
import '../../data/native_channels.dart';
import '../../data/repo.dart';
import '../font_tuning.dart';
import '../routes.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/feed_card.dart';
import '../widgets/glyphs.dart';
import '../widgets/press_scale.dart';
import '../widgets/refresh.dart';
import '../widgets/rich_content.dart';

class QuestionPage extends StatefulWidget {
  const QuestionPage({
    super.key,
    required this.questionId,
    this.initialTitle = '',
  });

  final int questionId;
  final String initialTitle;

  @override
  State<QuestionPage> createState() => _QuestionPageState();
}

class _QuestionPageState extends State<QuestionPage> {
  final _scrollCtrl = ScrollController();
  ZhihuContentDetail? _question;
  final List<ZhihuFeedItem> _answers = [];
  String _sortBy = 'default';
  String? _nextUrl;
  bool _isEnd = false;
  bool _loading = true;
  bool _loadingMore = false;
  bool _loadMoreScheduled = false;
  bool _expandDetail = false;
  bool _barHidden = false;
  bool _fabExtended = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _scrollCtrl.addListener(_onScroll);
    _refresh();
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollCtrl.hasClients) return;
    final shouldExtend = _scrollCtrl.offset <= 48;
    if (_fabExtended != shouldExtend) {
      setState(() => _fabExtended = shouldExtend);
    }
    if (_loadMoreScheduled) return;
    if (_scrollCtrl.position.pixels >=
        _scrollCtrl.position.maxScrollExtent - 320) {
      _loadMoreScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _loadMoreScheduled = false;
        if (mounted) _loadMore();
      });
    }
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final repo = context.read<ZhihuRepo>();
      final qFuture = repo.fetchQuestionDetail(widget.questionId);
      final aFuture = repo.fetchQuestionAnswers(
        widget.questionId,
        sortBy: _sortBy,
      );
      final q = await qFuture;
      final a = await aFuture;
      if (!mounted) return;
      setState(() {
        _question = q;
        _answers
          ..clear()
          ..addAll(a.items);
        _nextUrl = a.nextUrl;
        _isEnd = a.isEnd;
        _loading = false;
      });
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _error = '$e';
          _loading = false;
        });
      }
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || _isEnd || _nextUrl == null) return;
    setState(() => _loadingMore = true);
    try {
      final page = await context.read<ZhihuRepo>().fetchQuestionAnswers(
        widget.questionId,
        sortBy: _sortBy,
        nextUrl: _nextUrl,
      );
      if (!mounted) return;
      setState(() {
        _answers.addAll(page.items);
        _nextUrl = page.nextUrl;
        _isEnd = page.isEnd;
        _loadingMore = false;
      });
    } on Object {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<void> _toggleFollow() async {
    final q = _question;
    if (q == null) return;
    if (!context.read<AccountStore>().isLoggedIn) {
      showBifuToast(context, '请先登录后关注问题');
      return;
    }
    final next = !q.isFollowingQuestion;
    setState(() => _question = q.copyWith(isFollowingQuestion: next));
    try {
      await context.read<ZhihuRepo>().toggleFollowQuestion(
        q.questionId,
        follow: next,
      );
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _question = q);
      showBifuToast(context, '$e', level: BannerLevel.error);
    }
  }

  Future<void> _openWriteAnswer() async {
    if (!context.read<AccountStore>().isLoggedIn) {
      showBifuToast(context, '请先登录后再回答问题');
      return;
    }
    final q = _question;
    final title = q?.title.isNotEmpty == true ? q!.title : widget.initialTitle;
    final existingId = (q?.myAnswerId ?? 0) > 0 ? q!.myAnswerId : null;
    final publishedId = await openWriteAnswer(
      context,
      questionId: widget.questionId,
      questionTitle: title,
      existingAnswerId: existingId,
    );
    if (!mounted || publishedId == null || publishedId <= 0) return;
    unawaited(_refresh());
    await openArticle(
      context,
      type: ZhihuItemType.answer,
      id: publishedId,
      initialTitle: title,
      initialQuestionId: widget.questionId,
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final isM3 = context.isM3;
    final filter = context.watch<FilterEngine>();
    final q = _question;
    final hasMyAnswer = (q?.myAnswerId ?? 0) > 0;
    final writeLabel = hasMyAnswer ? '编辑回答' : '写回答';

    return BifuPage(
      title: q?.title ?? (widget.initialTitle.isEmpty ? '问题' : widget.initialTitle),
      hidden: _barHidden,
      floatingActionButton: isM3 && q != null
          ? FloatingActionButton.extended(
              key: const ValueKey('question-write-answer-fab'),
              onPressed: _openWriteAnswer,
              tooltip: writeLabel,
              extended: _fabExtended,
              icon: const GlyphIcon(BifuGlyphs.edit, size: 22),
              label: Text(writeLabel),
            )
          : null,
      actions: [
        IconButton(
          onPressed: _openWriteAnswer,
          tooltip: writeLabel,
          icon: const GlyphIcon(BifuGlyphs.edit, size: 19),
        ),
        IconButton(
          onPressed: () {
            final url = 'https://www.zhihu.com/question/${widget.questionId}';
            NativeChannels.shareText('${q?.title ?? ''}\n$url', subject: q?.title);
          },
          tooltip: '分享',
          icon: const GlyphIcon(BifuGlyphs.share, size: 19),
        ),
      ],
      body: _loading && q == null
          ? const BifuLoading(label: '加载问题与回答…')
          : _error != null && q == null
          ? BifuEmpty(
              title: '加载失败',
              message: _error,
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
                child: ListView.builder(
                controller: _scrollCtrl,
                scrollCacheExtent: const ScrollCacheExtent.pixels(600),
                padding: EdgeInsets.only(
                  top: pageTopInset(context),
                  bottom:
                      MediaQuery.paddingOf(context).bottom + (isM3 ? 88 : 24),
                ),
                itemCount: _answers.length + 2,
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return Builder(builder: (ctx) => _buildHeader(ctx, q!));
                  }
                  if (index == _answers.length + 1) {
                    if (_loadingMore) {
                      return const Padding(
                        padding: EdgeInsets.all(16),
                        child: Center(child: ActivityIndicator(size: 18)),
                      );
                    }
                    return Padding(
                      padding: const EdgeInsets.all(18),
                      child: Center(
                        child: Text(
                          _isEnd ? '已加载全部回答' : '',
                          style: AppTextStyle.caption1
                              .of(context)
                              .copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ),
                    );
                  }
                  final item = _answers[index - 1];
                  final idx = index - 1;
                  return ZhihuFeedCard(
                    key: ValueKey(item.stableKey),
                    item: item,
                    showTitle: false,
                    isRead: filter.isRead('${item.type.name}:${item.id}'),
                    onTap: () => openFeedItem(
                      context,
                      item,
                      queue: _answers,
                      index: idx,
                      sameQuestionQueue: true,
                      questionNextUrl: _nextUrl,
                      questionSortBy: _sortBy,
                    ),
                    onVote: (desired) =>
                        voteFeedItem(context, item, desired, (updated) {
                          if (mounted && idx < _answers.length) {
                            setState(() => _answers[idx] = updated);
                          }
                        }),
                    onCommentTap: () => openComments(
                      context,
                      contentType: item.type,
                      contentId: item.id,
                      totalCount: item.commentCount,
                    ),
                    onAuthorTap: () {
                      if (item.author.tokenOrId.isNotEmpty) {
                        openPeople(
                          context,
                          tokenOrId: item.author.tokenOrId,
                          initialName: item.author.name,
                        );
                      }
                    },
                    onMoreTap: () => showFeedCardMenu(context, item),
                  );
                },
              ),
            ),
            ),
    );
  }

  Widget _buildHeader(BuildContext context, ZhihuContentDetail q) {
    final scheme = context.colorScheme;
    final hasDetail = q.questionDetailHtml.trim().isNotEmpty;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: BifuCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (q.topics.isNotEmpty) ...[
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final t in q.topics.take(5))
                    if (context.isM3)
                      AssistChip(
                        label: t.name,
                        onPressed: () =>
                            openTopic(context, t.id, name: t.name),
                      )
                    else
                      BifuTapSurface(
                        pill: true,
                        fill: scheme.primary.withValues(alpha: 0.12),
                        onPressed: () =>
                            openTopic(context, t.id, name: t.name),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 4,
                          ),
                          child: Text(
                            t.name,
                            style: AppTextStyle.caption1
                                .of(context)
                                .copyWith(color: scheme.primary),
                          ),
                        ),
                      ),
                ],
              ),
              const SizedBox(height: 10),
            ],
            Text(
              q.title,
              style: context.tuneText(
                AppTextStyle.title3,
                FontCategory.title,
                emphasized: true,
                height: 1.35,
                color: scheme.onSurface,
              ),
            ),
            if (hasDetail) ...[
              const SizedBox(height: 8),
              if (_expandDetail)
                RichContentView(
                  content: parseZhihuHtml(q.questionDetailHtml),
                  onLinkTap: (u) => openZhihuUrl(context, u),
                  onImageTap: (urls, idx) => openImageViewer(context, urls, idx),
                )
              else
                Text(
                  stripHtmlText(q.questionDetailHtml),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: context.tuneText(
                    AppTextStyle.subheadline,
                    FontCategory.body,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              const SizedBox(height: 4),
              GestureDetector(
                onTap: () => setState(() => _expandDetail = !_expandDetail),
                child: Text(
                  _expandDetail ? '收起问题描述' : '展开问题描述',
                  style: AppTextStyle.caption1
                      .of(context, emphasized: true)
                      .copyWith(color: scheme.primary),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                Text(
                  '${formatCount(q.answerCount)} 回答 · ${formatCount(q.followerCount)} 关注',
                  style: AppTextStyle.caption1
                      .of(context)
                      .copyWith(color: scheme.onSurfaceVariant),
                ),
                const Spacer(),
                TextButton(
                  onPressed: () => openComments(
                    context,
                    contentType: ZhihuItemType.question,
                    contentId: q.questionId,
                    totalCount: q.commentCount,
                  ),
                  child: Text('评论 ${formatCount(q.commentCount)}'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (context.isM3)
              SizedBox(
                width: double.infinity,
                child: q.isFollowingQuestion
                    ? FilledTonalButton(
                        onPressed: _toggleFollow,
                        child: const Text('已关注'),
                      )
                    : FilledButton(
                        onPressed: _toggleFollow,
                        child: const Text('关注问题'),
                      ),
              )
            else
              Row(
                children: [
                  Expanded(
                    child: PressScale(
                      scale: 0.97,
                      child: BifuTapSurface(
                        pill: true,
                        fill: scheme.primary.withValues(alpha: 0.14),
                        onPressed: _openWriteAnswer,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              GlyphIcon(
                                BifuGlyphs.edit,
                                size: 16,
                                color: scheme.primary,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                q.myAnswerId > 0 ? '编辑回答' : '写回答',
                                style: AppTextStyle.subheadline
                                    .of(context, emphasized: true)
                                    .copyWith(color: scheme.primary),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      onPressed: _toggleFollow,
                      child: Text(q.isFollowingQuestion ? '已关注' : '关注问题'),
                    ),
                  ),
                ],
              ),
            const SizedBox(height: 10),
            BifuSegmentedControl<String>(
              value: _sortBy,
              onChanged: (v) {
                setState(() => _sortBy = v);
                _refresh();
              },
              segments: const [
                ('default', '默认排序'),
                ('created', '按时间排序'),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
