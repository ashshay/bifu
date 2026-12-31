import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/account_store.dart';
import '../../data/filter_engine.dart';
import '../../data/models.dart';
import '../../data/repo.dart';
import '../chrome.dart';
import '../routes.dart';
import '../widgets/answer_header.dart' show ZeroAppBar;
import '../widgets/common.dart';
import '../widgets/feed_card.dart';
import '../widgets/glyphs.dart';
import '../widgets/refresh.dart';
import '../widgets/remote_image.dart';

/// 关注页：动态 / 想法 / 问题 / 话题四个胶囊。
///
/// 内容区是 [PageView]：左右滑动切换分类时胶囊跟手移动，点胶囊则平滑翻页。
class FollowPage extends StatefulWidget {
  const FollowPage({super.key});

  @override
  State<FollowPage> createState() => _FollowPageState();
}

class _FollowPageState extends State<FollowPage> {
  final _pageCtrl = PageController();
  int _tab = 0;

  @override
  void dispose() {
    _pageCtrl.dispose();
    super.dispose();
  }

  void _onTabChanged(int next) {
    setState(() => _tab = next);
    _pageCtrl.animateToPage(
      next,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
    context.read<ChromeController>().setHidden(false);
  }

  @override
  Widget build(BuildContext context) {
    final loggedIn = context.select<AccountStore, bool>((a) => a.isLoggedIn);

    return PrismScaffold(
      // 关注页不要标题栏：胶囊直接贴到状态栏下面，把纵向空间留给内容。
      bar: const ZeroAppBar(),
      body: !loggedIn
          ? SafeArea(
              bottom: false,
              child: BifuEmpty(
                title: '登录后查看关注内容',
                message: '支持手机验证码、扫码、网页和 Cookie 多种方式登录',
                icon: BifuGlyphs.follow,
                action: FilledButton(
                  onPressed: () => openLogin(context),
                  child: const Text('登录知乎'),
                ),
              ),
            )
          : Stack(
              children: [
                Positioned.fill(
                  child: PageView.builder(
                    controller: _pageCtrl,
                    itemCount: 4,
                    onPageChanged: (i) {
                      if (_tab != i) setState(() => _tab = i);
                      context.read<ChromeController>().setHidden(false);
                    },
                    itemBuilder: (context, i) => _FollowTab(tab: i),
                  ),
                ),
                Positioned(
                  left: 14,
                  right: 14,
                  top: MediaQuery.paddingOf(context).top + 8,
                  child: BifuSegmentedControl<int>(
                    value: _tab,
                    onChanged: _onTabChanged,
                    pageController: _pageCtrl,
                    glass: true,
                    segments: const [
                      (0, '动态'),
                      (1, '想法'),
                      (2, '问题'),
                      (3, '话题'),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}

typedef _FollowSlice = ({
  List<ZhihuFeedItem> feeds,
  List<ZhihuTopicDetail> topics,
  String? nextUrl,
  bool isEnd,
});

/// 单个分类的内容流：各自的分页、下拉刷新与空 / 错误状态，切页后保留已加载内容。
class _FollowTab extends StatefulWidget {
  const _FollowTab({required this.tab});

  final int tab;

  @override
  State<_FollowTab> createState() => _FollowTabState();
}

class _FollowTabState extends State<_FollowTab>
    with AutomaticKeepAliveClientMixin {
  final _scrollCtrl = ScrollController();
  final List<ZhihuFeedItem> _feeds = [];
  final List<ZhihuTopicDetail> _topics = [];
  String? _nextUrl;
  bool _isEnd = false;
  bool _loading = true;
  bool _loadingMore = false;
  bool _loadMoreScheduled = false;
  String? _error;

  @override
  bool get wantKeepAlive => true;

  String get _tokenOrId =>
      context.read<AccountStore>().session.profile?.urlToken ?? '';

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
    if (!_scrollCtrl.hasClients || _loadMoreScheduled) return;
    if (_scrollCtrl.offset >= _scrollCtrl.position.maxScrollExtent - 320) {
      _loadMoreScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _loadMoreScheduled = false;
        if (mounted) _loadMore();
      });
    }
  }

  Future<_FollowSlice> _fetchSlice({String? nextUrl}) async {
    final repo = context.read<ZhihuRepo>();
    final tokenOrId = _tokenOrId;
    switch (widget.tab) {
      case 1:
        final page = await repo.fetchFollowPins(nextUrl: nextUrl);
        return (
          feeds: page.items,
          topics: const <ZhihuTopicDetail>[],
          nextUrl: page.nextUrl,
          isEnd: page.isEnd,
        );
      case 2:
        final page = await repo.fetchFollowingQuestions(
          tokenOrId: tokenOrId,
          nextUrl: nextUrl,
        );
        return (
          feeds: page.items,
          topics: const <ZhihuTopicDetail>[],
          nextUrl: page.nextUrl,
          isEnd: page.isEnd,
        );
      case 3:
        final page = await repo.fetchFollowingTopics(
          tokenOrId: tokenOrId,
          nextUrl: nextUrl,
        );
        return (
          feeds: const <ZhihuFeedItem>[],
          topics: page.items,
          nextUrl: page.nextUrl,
          isEnd: page.isEnd,
        );
      default:
        final page = await repo.fetchFollow(nextUrl: nextUrl);
        return (
          feeds: page.items,
          topics: const <ZhihuTopicDetail>[],
          nextUrl: page.nextUrl,
          isEnd: page.isEnd,
        );
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadingMore = false;
      _error = null;
    });
    try {
      final slice = await _fetchSlice();
      if (!mounted) return;
      setState(() {
        _feeds
          ..clear()
          ..addAll(slice.feeds);
        _topics
          ..clear()
          ..addAll(slice.topics);
        _nextUrl = slice.nextUrl;
        _isEnd = slice.isEnd;
        _loading = false;
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || _isEnd || _nextUrl == null) return;
    setState(() => _loadingMore = true);
    try {
      final slice = await _fetchSlice(nextUrl: _nextUrl);
      if (!mounted) return;
      setState(() {
        _feeds.addAll(slice.feeds);
        _topics.addAll(slice.topics);
        _nextUrl = slice.nextUrl;
        _isEnd = slice.isEnd;
        _loadingMore = false;
      });
    } on Object {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  String get _emptyTitle => switch (widget.tab) {
    1 => '关注的人还没有发想法',
    2 => '还没有关注的问题',
    3 => '还没有关注的话题',
    _ => '关注的人还没有新动态',
  };

  String get _emptyMessage => switch (widget.tab) {
    1 => '关注博主后，这里按时间显示他们最新的想法',
    2 => '在问题页点关注，这里会列出你关注的问题',
    3 => '在话题页点关注，这里会列出你关注的话题',
    _ => '关注博主后，这里按时间显示他们最新的回答、文章和想法',
  };

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final filter = context.watch<FilterEngine>();
    final count = widget.tab == 3 ? _topics.length : _feeds.length;

    if (_loading && count == 0) {
      return const BifuLoading(label: '加载中…');
    }
    if (_error != null && count == 0) {
      return BifuEmpty(
        title: '加载失败',
        message: _error,
        icon: BifuGlyphs.follow,
        action: FilledButton(onPressed: _load, child: const Text('重试')),
      );
    }
    if (count == 0) {
      return BifuEmpty(
        title: _emptyTitle,
        message: _emptyMessage,
        icon: BifuGlyphs.follow,
      );
    }
    final topInset =
        MediaQuery.paddingOf(context).top + 8 + BifuSegmentedControl.height + 8;
    return ChromeScrollListener(
      onHiddenChanged: (hidden) =>
          context.read<ChromeController>().setHidden(hidden),
      child: BifuRefresh(
        topInset: topInset,
        onRefresh: () async {
          context.read<ChromeController>().setHidden(false);
          await _load();
        },
        child: ListView.builder(
          controller: _scrollCtrl,
          scrollCacheExtent: const ScrollCacheExtent.pixels(600),
          padding: EdgeInsets.only(
            top: topInset,
            bottom: pageBottomInset(context),
          ),
          itemCount: count + (_loadingMore ? 1 : 0),
          itemBuilder: (context, i) {
            if (i >= count) {
              return const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: ActivityIndicator(size: 18)),
              );
            }
            if (widget.tab == 3) return _buildTopicRow(context, _topics[i]);
            return _buildFeedCard(context, filter, i);
          },
        ),
      ),
    );
  }

  Widget _buildTopicRow(BuildContext context, ZhihuTopicDetail topic) {
    final scheme = context.colorScheme;
    return BifuListRow(
      leading: Avatar(url: topic.avatarUrl, size: 38),
      title: Text(
        topic.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppTextStyle.body.of(context, emphasized: true),
      ),
      subtitle: topic.introduction.isEmpty
          ? null
          : Text(
              topic.introduction,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.footnote
                  .of(context)
                  .copyWith(color: scheme.onSurfaceVariant),
            ),
      onPressed: () => openTopic(context, topic.id, name: topic.name),
    );
  }

  Widget _buildFeedCard(BuildContext context, FilterEngine filter, int i) {
    final item = _feeds[i];
    return ZhihuFeedCard(
      key: ValueKey(item.stableKey),
      item: item,
      isRead: filter.isRead('${item.type.name}:${item.id}'),
      // 想法没有标题：正文直接铺开，不再出现「正文前 42 字当标题 + 全文当摘要」。
      showTitle: item.type != ZhihuItemType.pin,
      onTap: () => openFeedItem(context, item, queue: _feeds, index: i),
      onVote: (desired) =>
          voteFeedItem(context, item, desired, (updated) {
            if (mounted && i < _feeds.length) {
              setState(() => _feeds[i] = updated);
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
      onMoreTap: () => showFeedCardMenu(
        context,
        item,
        onRemoved: () {
          setState(() => _feeds.removeAt(i));
        },
      ),
    );
  }
}
