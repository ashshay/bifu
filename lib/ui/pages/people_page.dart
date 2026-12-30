import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/account_store.dart';
import '../../data/custom_images.dart';
import '../../data/filter_engine.dart';
import '../../data/models.dart';
import '../../data/repo.dart';
import '../../data/settings.dart';
import '../chrome.dart';
import '../routes.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/custom_cover_actions.dart';
import '../widgets/feed_card.dart';
import '../widgets/glyphs.dart';
import '../widgets/profile_header.dart';
import '../widgets/refresh.dart';

/// 个人主页（复刻 Hobo 折叠封面 + 头像动效，支持回答/文章/想法/收藏夹与站内搜 TA 的创作）。
class PeoplePage extends StatefulWidget {
  const PeoplePage({
    super.key,
    required this.tokenOrId,
    this.initialName = '',
    this.showBack = true,
  });

  final String tokenOrId;
  final String initialName;
  final bool showBack;

  @override
  State<PeoplePage> createState() => _PeoplePageState();
}

class _PeoplePageState extends State<PeoplePage> {
  final _scrollCtrl = ScrollController();
  ZhihuAuthor? _author;
  int _tab = 0; // 0 回答 / 1 文章 / 2 想法 / 3 动态
  final List<ZhihuFeedItem> _items = [];
  String? _nextUrl;
  bool _isEnd = false;
  bool _loading = true;
  bool _loadingMore = false;
  bool _loadMoreScheduled = false;

  String get _tabKey => switch (_tab) {
    1 => 'articles',
    2 => 'pins',
    3 => 'activities',
    _ => 'answers',
  };

  String get _tokenOrId => _author?.tokenOrId.isNotEmpty == true
      ? _author!.tokenOrId
      : widget.tokenOrId;

  /// 「动态」走博主活动时间线（回答 / 文章 / 想法 / 赞同混排），其余分类走创作列表。
  Future<ZhihuPageResult<ZhihuFeedItem>> _fetchPage({String? nextUrl}) {
    final repo = context.read<ZhihuRepo>();
    if (_tabKey == 'activities') {
      return repo.fetchMemberActivities(
        tokenOrId: _tokenOrId,
        nextUrl: nextUrl,
      );
    }
    return repo.fetchUserCreations(
      tokenOrId: _tokenOrId,
      tab: _tabKey,
      nextUrl: nextUrl,
    );
  }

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
    if (!_scrollCtrl.hasClients || _loadMoreScheduled) return;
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
    setState(() => _loading = true);
    try {
      final repo = context.read<ZhihuRepo>();
      final user = await repo.fetchUserProfile(widget.tokenOrId);
      if (!mounted) return;
      setState(() => _author = user);
      final page = await _fetchPage();
      if (!mounted) return;
      setState(() {
        _items
          ..clear()
          ..addAll(page.items);
        _nextUrl = page.nextUrl;
        _isEnd = page.isEnd;
        _loading = false;
      });
    } on Object catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        showBifuToast(context, '$e', level: BannerLevel.error);
      }
    }
  }

  Future<void> _switchTab(int next) async {
    if (_tab == next) return;
    setState(() {
      _tab = next;
      _items.clear();
      _nextUrl = null;
      _isEnd = false;
      _loading = true;
    });
    try {
      final page = await _fetchPage();
      if (!mounted) return;
      setState(() {
        _items.addAll(page.items);
        _nextUrl = page.nextUrl;
        _isEnd = page.isEnd;
        _loading = false;
      });
    } on Object catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        showBifuToast(context, '$e', level: BannerLevel.error);
      }
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || _isEnd || _nextUrl == null) return;
    setState(() => _loadingMore = true);
    try {
      final page = await _fetchPage(nextUrl: _nextUrl);
      if (!mounted) return;
      setState(() {
        _items.addAll(page.items);
        _nextUrl = page.nextUrl;
        _isEnd = page.isEnd;
        _loadingMore = false;
      });
    } on Object {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  /// 我的赞同 / 我的评论：先判登录，未登录直接引导登录，别让用户进去看到空态。
  Future<void> _openMyActivity(
    Future<void> Function() open, {
    required String label,
  }) async {
    if (!context.read<AccountStore>().isLoggedIn) {
      showBifuToast(context, '登录后查看我的$label');
      await openLogin(context);
      return;
    }
    await open();
  }

  Future<void> _toggleFollow() async {
    final user = _author;
    if (user == null) return;
    if (!context.read<AccountStore>().isLoggedIn) {
      showBifuToast(context, '请先登录');
      return;
    }
    final next = !user.isFollowing;
    setState(() => _author = user.copyWith(isFollowing: next));
    try {
      await context.read<ZhihuRepo>().toggleFollowUser(
        user.tokenOrId,
        follow: next,
      );
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _author = user);
      showBifuToast(context, '$e', level: BannerLevel.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final topInset = MediaQuery.paddingOf(context).top;
    final author = _author ?? ZhihuAuthor(name: widget.initialName.isEmpty ? '用户主页' : widget.initialName);
    final selfProfileId = context.select<AccountStore, String>(
      (a) => a.session.profile?.id ?? '',
    );
    final isSelf = selfProfileId == author.id && author.id.isNotEmpty;
    final coverOwner = author.id.isNotEmpty && author.id != '0'
        ? author.id
        : author.tokenOrId;
    final customCover = context.select<BifuSettings, String>(
      (s) => coverOwner.isEmpty ? '' : s.profileCoverFor(coverOwner),
    );
    final hasCustomCover = storedImageExists(customCover);

    final actions = <ProfileHeaderAction>[
      if (author.id.isNotEmpty)
        (
          glyph: BifuGlyphs.search,
          tooltip: '搜索 TA 的创作',
          onPressed: () => openSearch(
            context,
            restrictedMemberHashId: author.id,
            restrictedMemberName: author.name,
          ),
        ),
      if (!widget.showBack)
        (
          glyph: BifuGlyphs.wrench,
          tooltip: '设置',
          onPressed: () => openSettings(context),
        )
      else
        (
          glyph: BifuGlyphs.more,
          tooltip: '更多',
          onPressed: () async {
            final act = await showBifuChoices<String>(
              context,
              title: author.name,
              actionIcons: true,
              choices: [
                const BifuChoice(value: 'collections', label: '查看 TA 的收藏夹'),
                if (isSelf && coverOwner.isNotEmpty)
                  BifuChoice(
                    value: 'cover_set',
                    label: hasCustomCover ? '更换个人页头图' : '设置个人页头图',
                  ),
                if (isSelf && hasCustomCover)
                  const BifuChoice(value: 'cover_reset', label: '恢复默认头图'),
                if (!isSelf)
                  const BifuChoice(
                    value: 'block',
                    label: '在 Bifu 中屏蔽此用户',
                    destructive: true,
                  ),
              ],
            );
            if (!context.mounted || act == null) return;
            if (act == 'collections') {
              openCollections(context, tokenOrId: author.tokenOrId);
            } else if (act == 'cover_set') {
              await chooseProfileCover(context, coverOwner);
            } else if (act == 'cover_reset') {
              await resetProfileCover(context, coverOwner);
            } else if (act == 'block') {
              await context.read<FilterEngine>().blockUser(
                author.id,
                author.name,
              );
              if (context.mounted) showBifuToast(context, '已屏蔽「${author.name}」');
            }
          },
        ),
    ];

    return PrismScaffold(
      bar: const PreferredSize(
        preferredSize: Size.zero,
        child: SizedBox.shrink(),
      ),
      body: ChromeScrollListener(
        onHiddenChanged: (hidden) {
          if (!widget.showBack) {
            context.read<ChromeController>().setHidden(hidden);
          }
        },
        child: BifuRefresh(
          topInset: topInset + 52,
          onRefresh: () async {
            if (!widget.showBack) {
              context.read<ChromeController>().setHidden(false);
            }
            await _refresh();
          },
          child: CustomScrollView(
          controller: _scrollCtrl,
          scrollCacheExtent: const ScrollCacheExtent.pixels(600),
          slivers: [
            SliverPersistentHeader(
              pinned: true,
              delegate: ProfileHeaderDelegate(
                topInset: topInset,
                nameLine: ProfileHeaderDelegate.nameLineOf(context),
                author: author,
                showBack: widget.showBack,
                onBack: () => Navigator.of(context).maybePop(),
                actions: actions,
                customCoverPath: customCover,
                onCoverTap: isSelf && coverOwner.isNotEmpty
                    ? () => chooseProfileCover(context, coverOwner)
                    : null,
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (author.badgeText.isNotEmpty) ...[
                      Text(
                        author.badgeText,
                        style: AppTextStyle.caption1
                            .of(context, emphasized: true)
                            .copyWith(color: scheme.primary),
                      ),
                      const SizedBox(height: 4),
                    ],
                    if (author.headline.isNotEmpty)
                      Text(
                        author.headline,
                        style: AppTextStyle.subheadline
                            .of(context)
                            .copyWith(color: scheme.onSurfaceVariant),
                      ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Text(
                          '${formatCount(author.followerCount)} 关注者 · ${formatCount(author.followingCount)} 关注 · ${formatCount(author.voteupCount)} 赞同',
                          style: AppTextStyle.footnote
                              .of(context)
                              .copyWith(color: scheme.onSurfaceVariant),
                        ),
                        const Spacer(),
                        if (!isSelf && author.tokenOrId.isNotEmpty)
                          FilledButton(
                            onPressed: _toggleFollow,
                            child: Text(author.isFollowing ? '已关注' : '关注'),
                          ),
                      ],
                    ),
                    if (!widget.showBack) ...[
                      const SizedBox(height: 12),
                      if (context.isM3)
                        BifuSettingsGroup(
                          children: [
                            BifuListRow(
                              leading: const GlyphIcon(
                                BifuGlyphs.bookmark,
                                size: 19,
                              ),
                              title: const Text('收藏夹'),
                              trailing: const GlyphIcon(
                                Glyphs.chevronForward,
                                size: 16,
                              ),
                              onPressed: () => openCollections(
                                context,
                                tokenOrId: author.tokenOrId,
                              ),
                            ),
                            BifuListRow(
                              leading: const GlyphIcon(
                                BifuGlyphs.clock,
                                size: 19,
                              ),
                              title: const Text('浏览历史'),
                              trailing: const GlyphIcon(
                                Glyphs.chevronForward,
                                size: 16,
                              ),
                              onPressed: () => openHistory(context),
                            ),
                            BifuListRow(
                              leading: const GlyphIcon(
                                BifuGlyphs.bell,
                                size: 19,
                              ),
                              title: const Text('消息通知'),
                              trailing: const GlyphIcon(
                                Glyphs.chevronForward,
                                size: 16,
                              ),
                              onPressed: () => openNotifications(context),
                            ),
                            BifuListRow(
                              leading: const GlyphIcon(
                                BifuGlyphs.shield,
                                size: 19,
                              ),
                              title: const Text('屏蔽管理'),
                              trailing: const GlyphIcon(
                                Glyphs.chevronForward,
                                size: 16,
                              ),
                              onPressed: () => openBlocklist(context),
                            ),
                            BifuListRow(
                              leading: const GlyphIcon(
                                BifuGlyphs.thumbUp,
                                size: 19,
                              ),
                              title: const Text('我的赞同'),
                              trailing: const GlyphIcon(
                                Glyphs.chevronForward,
                                size: 16,
                              ),
                              onPressed: () => _openMyActivity(
                                () => openMyVotes(context),
                                label: '赞同',
                              ),
                            ),
                            BifuListRow(
                              leading: const GlyphIcon(
                                BifuGlyphs.comment,
                                size: 19,
                              ),
                              title: const Text('我的评论'),
                              trailing: const GlyphIcon(
                                Glyphs.chevronForward,
                                size: 16,
                              ),
                              onPressed: () => _openMyActivity(
                                () => openMyComments(context),
                                label: '评论',
                              ),
                            ),
                          ],
                        )
                      else ...[
                        Row(
                          children: [
                            Expanded(
                              child: BifuCard(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 10,
                                ),
                                onPressed: () => openCollections(
                                  context,
                                  tokenOrId: author.tokenOrId,
                                ),
                                child: const Center(child: Text('收藏夹')),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: BifuCard(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 10,
                                ),
                                onPressed: () => openHistory(context),
                                child: const Center(child: Text('浏览历史')),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: BifuCard(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 10,
                                ),
                                onPressed: () => openNotifications(context),
                                child: const Center(child: Text('消息通知')),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: BifuCard(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 10,
                                ),
                                onPressed: () => openBlocklist(context),
                                child: const Center(child: Text('屏蔽管理')),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        // 我赞同过的 / 我发过的评论：知乎这两个读接口只认登录态，
                        // 游客点进去会被引导登录。
                        Row(
                          children: [
                            Expanded(
                              child: BifuCard(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 10,
                                ),
                                onPressed: () => _openMyActivity(
                                  () => openMyVotes(context),
                                  label: '赞同',
                                ),
                                child: const Center(child: Text('我的赞同')),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: BifuCard(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 10,
                                ),
                                onPressed: () => _openMyActivity(
                                  () => openMyComments(context),
                                  label: '评论',
                                ),
                                child: const Center(child: Text('我的评论')),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                    const SizedBox(height: 12),
                    BifuSegmentedControl<int>(
                      value: _tab,
                      onChanged: _switchTab,
                      segments: [
                        (0, '回答 ${formatCount(author.answerCount)}'),
                        (1, '文章 ${formatCount(author.articlesCount)}'),
                        (2, '想法 ${formatCount(author.pinsCount)}'),
                        (3, '动态'),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (_loading && _items.isEmpty)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: BifuLoading(),
              )
            else if (_items.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: BifuEmpty(
                  title: _tabKey == 'activities' ? '没有公开的动态' : '暂无内容',
                  icon: BifuGlyphs.newspaper,
                ),
              )
            else
              SliverList.builder(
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
                    onTap: () =>
                        openFeedItem(context, item, queue: _items, index: i),
                    onVote: (desired) =>
                        voteFeedItem(context, item, desired, (updated) {
                          if (mounted && i < _items.length) {
                            setState(() => _items[i] = updated);
                          }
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
            SliverToBoxAdapter(
              child: SizedBox(
                height: widget.showBack
                    ? MediaQuery.paddingOf(context).bottom + 24
                    : pageBottomInset(context),
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }
}
