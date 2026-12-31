/// 「我的评论」与「我的赞同」两页。
///
/// 都是「个人主页 → 我的内容」里的入口：前者按评论时间倒序铺我自己发过的评论，
/// 卡片上半是评论正文、下半是它所在的内容（回答 / 文章 / 想法 / 问题），点哪里都能
/// 进对应页面；后者是「我赞同过的内容」，回答与文章分两栏。
///
/// 两个页面都要求登录：知乎这几个接口只认登录态，匿名请求直接 404。
library;

import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/account_store.dart';
import '../../data/models.dart';
import '../../data/repo.dart';
import '../../data/settings.dart';
import '../routes.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/copy_dialog.dart';
import '../widgets/feed_card.dart';
import '../widgets/glyphs.dart';
import '../widgets/refresh.dart';
import '../widgets/remote_image.dart';

/// 内容类型的短标签。
String contentKindLabel(ZhihuItemType type) => switch (type) {
  ZhihuItemType.answer => '回答',
  ZhihuItemType.article => '文章',
  ZhihuItemType.pin => '想法',
  ZhihuItemType.question => '问题',
  ZhihuItemType.video => '视频',
  _ => '内容',
};

/// 卡片标题：优先标题，其次正文摘要，都没有就给一句兜底。
String contentHeadlineOf(ZhihuFeedItem item) {
  final title = item.title.trim();
  if (title.isNotEmpty) return title;
  final excerpt = item.excerpt.trim();
  if (excerpt.isNotEmpty) return excerpt;
  return '无标题${contentKindLabel(item.type)}';
}

/// 图文卡片没有标题时，想法类内容仅凭摘要很难认出来，这里补一句前缀。
String contentSubtitleOf(ZhihuFeedItem item) {
  final parts = <String>[
    contentKindLabel(item.type),
    if (item.author.name.isNotEmpty && item.author.name != '匿名用户')
      item.author.name,
    if (item.voteupCount > 0) '${formatCount(item.voteupCount)} 赞同',
    if (item.commentCount > 0) '${formatCount(item.commentCount)} 评论',
  ];
  return joinMeta(parts);
}

/// 我的赞同：回答 / 文章两栏，分页拉 `voted_answers` / `voted_articles`。
class MyVotesPage extends StatefulWidget {
  const MyVotesPage({super.key, this.initialTab = 0});

  /// 0 回答 / 1 文章。
  final int initialTab;

  @override
  State<MyVotesPage> createState() => _MyVotesPageState();
}

class _MyVotesPageState extends State<MyVotesPage> {
  final _scrollCtrl = ScrollController();
  late int _tab = widget.initialTab.clamp(0, 1);
  final List<ZhihuFeedItem> _items = [];
  String? _nextUrl;
  bool _isEnd = false;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
  bool _barHidden = false;

  String get _tabKey => _tab == 1 ? 'articles' : 'answers';

  @override
  void initState() {
    super.initState();
    _scrollCtrl.addListener(_onScroll);
    _load();
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollCtrl.hasClients) return;
    if (_scrollCtrl.position.pixels >=
        _scrollCtrl.position.maxScrollExtent - 320) {
      _loadMore();
    }
  }

  Future<void> _load() async {
    if (!context.read<AccountStore>().isLoggedIn) {
      setState(() {
        _loading = false;
        _error = null;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await context.read<ZhihuRepo>().fetchMyVoted(tab: _tabKey);
      if (!mounted) return;
      setState(() {
        _items
          ..clear()
          ..addAll(page.items);
        _nextUrl = page.isEnd ? null : page.nextUrl;
        _isEnd = page.isEnd;
        _loading = false;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _error = cleanError(error);
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || _isEnd || _nextUrl == null) return;
    setState(() => _loadingMore = true);
    try {
      final page = await context.read<ZhihuRepo>().fetchMyVoted(
        tab: _tabKey,
        nextUrl: _nextUrl,
      );
      if (!mounted) return;
      setState(() {
        _items.addAll(page.items);
        _nextUrl = page.isEnd ? null : page.nextUrl;
        _isEnd = page.isEnd;
        _loadingMore = false;
      });
    } on Object {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  void _switchTab(int next) {
    if (_tab == next) return;
    setState(() {
      _tab = next;
      _items.clear();
      _nextUrl = null;
      _isEnd = false;
      _barHidden = false;
    });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final loggedIn = context.select<AccountStore, bool>((a) => a.isLoggedIn);
    final topBarHides = context.select<BifuSettings, bool>(
      (s) => s.topBarHidesOnScroll,
    );
    final tabTop = (_barHidden && topBarHides)
        ? MediaQuery.paddingOf(context).top + 8
        : pageTopInset(context);
    final listTop = pageTopInset(context) + BifuSegmentedControl.height + 8;
    return BifuPage(
      title: '我的赞同',
      hidden: _barHidden,
      body: !loggedIn
          ? BifuEmpty(
              title: '登录后查看自己赞同过的内容',
              icon: BifuGlyphs.upvote,
              action: FilledButton(
                onPressed: () => openLogin(context),
                child: const Text('前往登录'),
              ),
            )
          : ChromeScrollListener(
              onHiddenChanged: (hidden) {
                if (_barHidden != hidden) setState(() => _barHidden = hidden);
              },
              child: Stack(
                children: [
                  Positioned.fill(
                    child: _buildBody(context, topPadding: listTop),
                  ),
                  AnimatedPositioned(
                    duration: context.motionDuration(
                      const Duration(milliseconds: 220),
                    ),
                    curve: Curves.easeOutCubic,
                    left: 14,
                    right: 14,
                    top: tabTop,
                    child: BifuSegmentedControl<int>(
                      value: _tab,
                      onChanged: _switchTab,
                      glass: true,
                      segments: const [(0, '回答'), (1, '文章')],
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _buildBody(BuildContext context, {required double topPadding}) {
    if (_loading && _items.isEmpty) return const BifuLoading();
    if (_error != null && _items.isEmpty) {
      return BifuEmpty(
        title: '点赞内容加载失败',
        message: _error,
        icon: BifuGlyphs.upvote,
        action: FilledButton(onPressed: _load, child: const Text('重试')),
      );
    }
    if (_items.isEmpty) {
      return BifuEmpty(
        title: _tabKey == 'articles' ? '还没有赞同过文章' : '还没有赞同过回答',
        message: '在内容底部点「赞同」，这里就会攒下你点过的内容。',
        icon: BifuGlyphs.upvote,
      );
    }
    return BifuRefresh(
      topInset: topPadding,
      onRefresh: _load,
      child: ListView.builder(
        controller: _scrollCtrl,
        scrollCacheExtent: const ScrollCacheExtent.pixels(600),
        padding: EdgeInsets.only(
          top: topPadding,
          bottom: pageBottomInset(context),
        ),
        itemCount: _items.length + (_loadingMore ? 1 : 0),
        itemBuilder: (context, i) {
          if (i >= _items.length) {
            return const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: ActivityIndicator(size: 18)),
            );
          }
          final item = _items[i];
          return ZhihuFeedCard(
            key: ValueKey(item.stableKey),
            item: item,
            onTap: () => openFeedItem(context, item, queue: _items, index: i),
            onVote: (desired) => voteFeedItem(context, item, desired, (next) {
              if (!mounted || i >= _items.length) return;
              setState(() {
                // 取消赞同后这条就不该再留在「我的赞同」里。
                if (next.voteState == VoteState.up) {
                  _items[i] = next;
                } else {
                  _items.removeAt(i);
                }
              });
            }),
            onCommentTap: () => openComments(
              context,
              contentType: item.type,
              contentId: item.id,
              totalCount: item.commentCount,
            ),
            onMoreTap: () => showFeedCardMenu(context, item),
          );
        },
      ),
    );
  }
}

/// 我的评论：评论正文 + 所在内容，两段都可点。
class MyCommentsPage extends StatefulWidget {
  const MyCommentsPage({super.key});

  @override
  State<MyCommentsPage> createState() => _MyCommentsPageState();
}

class _MyCommentsPageState extends State<MyCommentsPage> {
  final _scrollCtrl = ScrollController();
  final List<MyCommentEntry> _items = [];
  String? _nextUrl;
  bool _isEnd = false;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
  bool _barHidden = false;

  @override
  void initState() {
    super.initState();
    _scrollCtrl.addListener(_onScroll);
    _load();
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollCtrl.hasClients) return;
    if (_scrollCtrl.position.pixels >=
        _scrollCtrl.position.maxScrollExtent - 320) {
      _loadMore();
    }
  }

  Future<void> _load() async {
    if (!context.read<AccountStore>().isLoggedIn) {
      setState(() {
        _loading = false;
        _error = null;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await context.read<ZhihuRepo>().fetchMyComments();
      if (!mounted) return;
      setState(() {
        _items
          ..clear()
          ..addAll(page.items);
        _nextUrl = page.isEnd ? null : page.nextUrl;
        _isEnd = page.isEnd;
        _loading = false;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _error = cleanError(error);
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || _isEnd || _nextUrl == null) return;
    setState(() => _loadingMore = true);
    try {
      final page = await context.read<ZhihuRepo>().fetchMyComments(
        nextUrl: _nextUrl,
      );
      if (!mounted) return;
      setState(() {
        _items.addAll(page.items);
        _nextUrl = page.isEnd ? null : page.nextUrl;
        _isEnd = page.isEnd;
        _loadingMore = false;
      });
    } on Object {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final loggedIn = context.select<AccountStore, bool>((a) => a.isLoggedIn);
    return BifuPage(
      title: '我的评论',
      hidden: _barHidden,
      body: !loggedIn
          ? BifuEmpty(
              title: '登录后查看自己发过的评论',
              icon: BifuGlyphs.comment,
              action: FilledButton(
                onPressed: () => openLogin(context),
                child: const Text('前往登录'),
              ),
            )
          : ChromeScrollListener(
              onHiddenChanged: (hidden) {
                if (_barHidden != hidden) setState(() => _barHidden = hidden);
              },
              child: _buildBody(context),
            ),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loading && _items.isEmpty) {
      return Padding(
        padding: EdgeInsets.only(top: pageTopInset(context)),
        child: const BifuLoading(),
      );
    }
    if (_error != null && _items.isEmpty) {
      return Padding(
        padding: EdgeInsets.only(top: pageTopInset(context)),
        child: BifuEmpty(
          title: '评论列表加载失败',
          message: _error,
          icon: BifuGlyphs.comment,
          action: FilledButton(onPressed: _load, child: const Text('重试')),
        ),
      );
    }
    if (_items.isEmpty) {
      return Padding(
        padding: EdgeInsets.only(top: pageTopInset(context)),
        child: const BifuEmpty(
          title: '还没有发过评论',
          message: '在内容底下说两句，这里会按时间倒序列出你发过的评论。',
          icon: BifuGlyphs.comment,
        ),
      );
    }
    return BifuRefresh(
      onRefresh: _load,
      child: ListView.builder(
        controller: _scrollCtrl,
        scrollCacheExtent: const ScrollCacheExtent.pixels(600),
        padding: EdgeInsets.only(
          top: pageTopInset(context),
          bottom: pageBottomInset(context),
        ),
        itemCount: _items.length + (_loadingMore ? 1 : 0),
        itemBuilder: (context, i) {
          if (i >= _items.length) {
            return const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: ActivityIndicator(size: 18)),
            );
          }
          final entry = _items[i];
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            child: BifuCard(
              onPressed: () => _openEntry(context, entry),
              onLongPress: () => _showEntryMenu(context, entry, i),
              child: _MyCommentBody(entry: entry),
            ),
          );
        },
      ),
    );
  }

  /// 点卡片：能定位到评论文本就去那条评论，否则退到内容本身。
  Future<void> _openEntry(BuildContext context, MyCommentEntry entry) async {
    final target = entry.target;
    final commentId = entry.comment?.id ?? '';
    if (target != null && commentId.isNotEmpty) {
      final contentType = target.type;
      if (contentType == ZhihuItemType.answer ||
          contentType == ZhihuItemType.article ||
          contentType == ZhihuItemType.pin ||
          contentType == ZhihuItemType.question) {
        await openComments(
          context,
          contentType: contentType,
          contentId: target.id,
          anchorCommentId: commentId,
        );
        return;
      }
    }
    if (target != null) {
      await openFeedItem(context, target);
      return;
    }
    showBifuToast(context, '这条评论的原内容已不可用');
  }

  Future<void> _showEntryMenu(
    BuildContext context,
    MyCommentEntry entry,
    int index,
  ) async {
    final choice = await showBifuChoices<String>(
      context,
      title: '我的评论',
      actionIcons: true,
      choices: [
        const BifuChoice(value: 'copy', label: '复制评论内容'),
        const BifuChoice(value: 'open', label: '打开所在内容'),
        if (entry.target != null && entry.comment?.id.isNotEmpty == true)
          const BifuChoice(value: 'anchor', label: '在评论区定位这条评论'),
      ],
    );
    if (!context.mounted || choice == null) return;
    switch (choice) {
      case 'copy':
        final text = entry.plainText;
        if (text.isEmpty) {
          showBifuToast(context, '这条评论没有可复制的正文');
          return;
        }
        await showBifuCopyDialog(context, text);
      case 'open':
        final target = entry.target;
        if (target == null) {
          showBifuToast(context, '这条评论的原内容已不可用');
          return;
        }
        await openFeedItem(context, target);
      case 'anchor':
        final target = entry.target!;
        await openComments(
          context,
          contentType: target.type,
          contentId: target.id,
          anchorCommentId: entry.comment!.id,
        );
    }
  }
}

/// 一张「我的评论」卡片：上半评论正文，下半所在内容。
class _MyCommentBody extends StatelessWidget {
  const _MyCommentBody({required this.entry});

  final MyCommentEntry entry;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final comment = entry.comment;
    final target = entry.target;
    final text = entry.plainText;
    final meta = joinMeta([
      if (entry.actionText.isNotEmpty) entry.actionText,
      if (entry.createdTime > 0) formatZhihuTime(entry.createdTime),
    ]);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Avatar(url: comment?.author.avatarUrl ?? '', size: 22),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                meta.isNotEmpty
                    ? meta
                    : (comment?.author.name.isNotEmpty == true
                          ? comment!.author.name
                          : '我的评论'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.caption1
                    .of(context)
                    .copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
            if (comment != null && comment.voteCount > 0)
              Text(
                '${formatCount(comment.voteCount)} 赞',
                style: AppTextStyle.caption1
                    .of(context)
                    .copyWith(color: scheme.onSurfaceVariant),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          text.isNotEmpty ? text : '（这条评论没有正文）',
          maxLines: 5,
          overflow: TextOverflow.ellipsis,
          style: AppTextStyle.subheadline
              .of(context)
              .copyWith(color: scheme.onSurface, height: 1.45),
        ),
        if (target != null) ...[
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            decoration: ShapeDecoration(
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
              shape: AppShape.md,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        contentHeadlineOf(target),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.footnote
                            .of(context)
                            .copyWith(color: scheme.onSurface, height: 1.35),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        contentSubtitleOf(target),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.caption1
                            .of(context)
                            .copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                if (target.thumbnailUrl.isNotEmpty) ...[
                  const SizedBox(width: 10),
                  RemoteImage(
                    url: target.thumbnailUrl,
                    width: 48,
                    height: 48,
                    radius: BorderRadius.circular(8),
                    maxCacheWidth: 160,
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}
