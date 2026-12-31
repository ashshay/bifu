import 'dart:async';

import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../core/zhihu_links.dart';
import '../../data/account_store.dart';
import '../../data/filter_engine.dart';
import '../../data/local_db.dart';
import '../../data/models.dart';
import '../../data/repo.dart';
import '../../data/settings.dart';
import '../chrome.dart';
import '../routes.dart';
import '../widgets/common.dart';
import '../widgets/feed_card.dart';
import '../widgets/glyphs.dart';
import '../widgets/member_card.dart';

/// 发现与全局搜索页：热搜、搜索历史、联想词、排序/时间筛选、综合/回答/文章/用户四类结果、剪贴板知乎链接直达、指定用户创作搜索。
class DiscoverPage extends StatefulWidget {
  const DiscoverPage({
    super.key,
    this.showBack = false,
    this.initialQuery = '',
    this.restrictedMemberHashId = '',
    this.restrictedMemberName = '',
  });

  final bool showBack;
  final String initialQuery;
  final String restrictedMemberHashId;
  final String restrictedMemberName;

  @override
  State<DiscoverPage> createState() => _DiscoverPageState();
}

class _DiscoverPageState extends State<DiscoverPage> {
  final _queryCtrl = TextEditingController();
  final _searchFocusNode = FocusNode();
  final _scrollCtrl = ScrollController();

  ChromeController? _chrome;
  int _handledDiscoverSearchRequests = 0;
  bool _searchExpanded = false;

  List<ZhihuHotSearchWord> _hotWords = [];
  List<String> _history = [];
  List<String> _suggests = [];
  Timer? _suggestTimer;

  final List<ZhihuFeedItem> _results = [];
  String _activeQuery = '';
  String _type = 'general'; // general | answer | article | people
  String _sort = ''; // '' | upvoted_count | created_time
  String _timeZone = ''; // '' | a_day | a_week | three_months | a_year
  String? _nextUrl;
  bool _isEnd = false;
  bool _searching = false;
  bool _loadingMore = false;
  bool _loadMoreScheduled = false;
  String? _error;
  bool _localHidden = false;

  /// 搜索代次：切换分类 / 重新搜索时自增，用于丢弃过期的分页与首页响应。
  int _searchToken = 0;

  void _setBarHidden(bool value) {
    if (!widget.showBack) {
      context.read<ChromeController>().setHidden(value);
    } else if (_localHidden != value) {
      setState(() => _localHidden = value);
    }
  }

  @override
  void initState() {
    super.initState();
    _scrollCtrl.addListener(_onScroll);
    _loadInitial();
    if (widget.initialQuery.isNotEmpty) {
      _queryCtrl.text = widget.initialQuery;
      _runSearch(widget.initialQuery);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.showBack) return;
    final chrome = context.read<ChromeController?>();
    if (!identical(_chrome, chrome)) {
      _chrome?.removeListener(_onChromeChanged);
      _chrome = chrome;
      if (chrome != null) {
        _handledDiscoverSearchRequests = chrome.discoverSearchRequests;
        chrome.addListener(_onChromeChanged);
      }
    }
  }

  void _onChromeChanged() {
    final chrome = _chrome;
    if (chrome == null) return;
    if (chrome.discoverSearchRequests != _handledDiscoverSearchRequests) {
      _handledDiscoverSearchRequests = chrome.discoverSearchRequests;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _expandSearch();
      });
    }
  }

  /// 展开并聚焦顶部搜索框（在 M3 发现首页会把「发现」标题切换为输入框并隐藏重复搜索条）。
  void _expandSearch() {
    if (!_searchExpanded) {
      setState(() => _searchExpanded = true);
    }
    // 等本帧 TextField 挂载且顶栏退出 Offstage 后再请求焦点弹出键盘。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocusNode.requestFocus();
    });
  }

  void _closeExpandedSearch() {
    _suggestTimer?.cancel();
    _queryCtrl.clear();
    _searchFocusNode.unfocus();
    setState(() {
      _searchExpanded = false;
      _suggests = [];
      _activeQuery = '';
      _results.clear();
    });
  }

  @override
  void dispose() {
    _chrome?.removeListener(_onChromeChanged);
    _suggestTimer?.cancel();
    _queryCtrl.dispose();
    _searchFocusNode.dispose();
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

  Future<void> _loadInitial() async {
    final db = context.read<LocalDb>();
    final repo = context.read<ZhihuRepo>();
    final hist = await db.getSearchHistory();
    if (mounted) setState(() => _history = hist);
    try {
      final words = await repo.fetchHotSearch();
      if (mounted) setState(() => _hotWords = words);
    } on Object {
      // ignore
    }
  }

  void _onInputChanged(String text) {
    _suggestTimer?.cancel();
    if (text.trim().isEmpty) {
      setState(() {
        _suggests = [];
        if (_activeQuery.isNotEmpty) {
          _activeQuery = '';
          _results.clear();
        }
      });
      return;
    }
    _suggestTimer = Timer(const Duration(milliseconds: 260), () async {
      try {
        final list = await context.read<ZhihuRepo>().fetchSearchSuggest(text);
        if (mounted && _queryCtrl.text.trim() == text.trim()) {
          setState(() => _suggests = list);
        }
      } on Object {
        // ignore
      }
    });
  }

  Future<void> _runSearch(String query) async {
    final q = query.trim();
    if (q.isEmpty) return;
    final token = ++_searchToken;
    _queryCtrl.text = q;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _activeQuery = q;
      _suggests = [];
      _searching = true;
      _loadingMore = false;
      _error = null;
    });
    final db = context.read<LocalDb>();
    final repo = context.read<ZhihuRepo>();
    await db.addSearchQuery(q);
    final hist = await db.getSearchHistory();
    if (mounted) setState(() => _history = hist);

    try {
      final page = await repo.search(
        query: q,
        type: _type,
        sort: _sort,
        timeZone: _timeZone,
        restrictedMemberHashId: widget.restrictedMemberHashId,
      );
      if (!mounted || token != _searchToken) return;
      setState(() {
        _results
          ..clear()
          ..addAll(page.items);
        _nextUrl = page.nextUrl;
        _isEnd = page.isEnd;
        _searching = false;
      });
    } on Object catch (e) {
      if (mounted && token == _searchToken) {
        setState(() {
          _error = '$e';
          _searching = false;
        });
      }
    }
  }

  Future<void> _loadMore() async {
    if (_searching || _loadingMore || _isEnd || _nextUrl == null) return;
    final token = _searchToken;
    setState(() => _loadingMore = true);
    try {
      final page = await context.read<ZhihuRepo>().search(
        query: _activeQuery,
        type: _type,
        sort: _sort,
        timeZone: _timeZone,
        restrictedMemberHashId: widget.restrictedMemberHashId,
        nextUrl: _nextUrl,
      );
      if (!mounted || token != _searchToken) return;
      setState(() {
        _results.addAll(page.items);
        _nextUrl = page.nextUrl;
        _isEnd = page.isEnd;
        _loadingMore = false;
      });
    } on Object {
      if (mounted && token == _searchToken) {
        setState(() => _loadingMore = false);
      }
    }
  }

  /// 切换搜索分类：用户分类不支持排序与时间范围，重置筛选并清空旧分类结果。
  void _switchType(String next) {
    if (_type == next) return;
    setState(() {
      _type = next;
      _sort = '';
      _timeZone = '';
      _results.clear();
      _nextUrl = null;
      _isEnd = false;
      _error = null;
    });
    if (_activeQuery.isNotEmpty) _runSearch(_activeQuery);
  }

  /// 搜索结果卡片里直接关注 / 取消关注用户（乐观更新 + 失败回滚）。
  Future<void> _toggleMemberFollow(int index) async {
    if (index < 0 || index >= _results.length) return;
    final item = _results[index];
    final person = item.author;
    if (person.tokenOrId.isEmpty) return;
    if (!context.read<AccountStore>().isLoggedIn) {
      showBifuToast(context, '请先登录后再关注');
      return;
    }
    final next = !person.isFollowing;
    setState(
      () => _results[index] = item.copyWith(
        author: person.copyWith(isFollowing: next),
      ),
    );
    try {
      await context.read<ZhihuRepo>().toggleFollowUser(
        person.tokenOrId,
        follow: next,
      );
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _results[index] = item);
      showBifuToast(context, cleanError(e), level: BannerLevel.error);
    }
  }

  Future<void> _openClipboardLink() async {
    final data = await Clipboard.getData('text/plain');
    final text = data?.text ?? '';
    final url = extractFirstZhihuUrl(text);
    if (!mounted) return;
    if (url == null) {
      showBifuToast(context, '剪贴板中未发现知乎链接');
      return;
    }
    openZhihuUrl(context, url);
  }

  Future<void> _pickFilters() async {
    final chosen = await showBifuChoices<String>(
      context,
      title: '筛选排序与时间',
      choices: [
        BifuChoice(value: 'sort:', label: '综合排序', selected: _sort == ''),
        BifuChoice(
          value: 'sort:upvoted_count',
          label: '最多赞同',
          selected: _sort == 'upvoted_count',
        ),
        BifuChoice(
          value: 'sort:created_time',
          label: '最新发布',
          selected: _sort == 'created_time',
        ),
        BifuChoice(value: 'time:', label: '时间不限', selected: _timeZone == ''),
        BifuChoice(
          value: 'time:a_week',
          label: '一周内',
          selected: _timeZone == 'a_week',
        ),
        BifuChoice(
          value: 'time:three_months',
          label: '三个月内',
          selected: _timeZone == 'three_months',
        ),
        BifuChoice(
          value: 'time:a_year',
          label: '一年内',
          selected: _timeZone == 'a_year',
        ),
      ],
    );
    if (!mounted || chosen == null) return;
    if (chosen.startsWith('sort:')) {
      setState(() => _sort = chosen.substring(5));
    } else if (chosen.startsWith('time:')) {
      setState(() => _timeZone = chosen.substring(5));
    }
    if (_activeQuery.isNotEmpty) _runSearch(_activeQuery);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final isM3 = context.isM3;
    final filter = context.watch<FilterEngine>();
    final titleHint = widget.restrictedMemberName.isNotEmpty
        ? '搜索 ${widget.restrictedMemberName} 的创作'
        : '搜索知乎内容、问题、用户…';
    final useM3DiscoverHomeBar =
        isM3 &&
        !widget.showBack &&
        !_searchExpanded &&
        _activeQuery.isEmpty &&
        _suggests.isEmpty;

    return PrismScaffold(
      bar: BifuChromeAppBar(
        hiddenOverride: widget.showBack ? _localHidden : null,
        leading: widget.showBack ? const BifuBackButton() : null,
        title: useM3DiscoverHomeBar
            ? Text(
                '发现',
                style: AppTextStyle.pageTitle
                    .of(context, emphasized: true)
                    .copyWith(color: scheme.onSurface),
              )
            : TextField(
                key: const ValueKey('discover-search-field'),
                controller: _queryCtrl,
                focusNode: _searchFocusNode,
                autofocus: widget.showBack && widget.initialQuery.isEmpty,
                onChanged: _onInputChanged,
                onSubmitted: _runSearch,
                decoration: InputDecoration(hintText: titleHint),
              ),
        actions: [
          if (_activeQuery.isNotEmpty && _type != 'people')
            TextButton(onPressed: _pickFilters, child: const Text('筛选'))
          else if (isM3 &&
              !widget.showBack &&
              _searchExpanded &&
              _activeQuery.isEmpty)
            TextButton(
              onPressed: _closeExpandedSearch,
              child: const Text('取消'),
            )
          else if (_activeQuery.isEmpty)
            IconButton(
              onPressed: _openClipboardLink,
              tooltip: '识别剪贴板知乎链接',
              icon: const GlyphIcon(BifuGlyphs.link, size: 20),
            ),
        ],
      ),
      body: ChromeScrollListener(
        onHiddenChanged: _setBarHidden,
        child: _suggests.isNotEmpty && _activeQuery.isEmpty
            ? ListView.builder(
                padding: EdgeInsets.only(
                  top: pageTopInset(context),
                  bottom: widget.showBack ? 24 : pageBottomInset(context),
                ),
                itemCount: _suggests.length,
                itemBuilder: (context, i) {
                  final s = _suggests[i];
                  return BifuListRow(
                    leading: const GlyphIcon(BifuGlyphs.search, size: 17),
                    title: Text(s),
                    onPressed: () => _runSearch(s),
                  );
                },
              )
            : _activeQuery.isEmpty
            ? _buildDiscoveryHome(
                context,
                scheme,
                titleHint: titleHint,
                showM3SearchBar: useM3DiscoverHomeBar,
              )
            : _buildSearchResults(context, filter),
      ),
    );
  }

  Widget _buildDiscoveryHome(
    BuildContext context,
    ColorScheme scheme, {
    required String titleHint,
    required bool showM3SearchBar,
  }) {
    final isM3 = context.isM3;
    return ListView(
      padding: EdgeInsets.only(
        top: pageTopInset(context),
        bottom: widget.showBack ? 24 : pageBottomInset(context),
      ),
      children: [
        if (showM3SearchBar)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
            child: M3SearchBar(
              hintText: titleHint,
              onTap: () => openSearch(context),
              trailing: [
                IconButton(
                  onPressed: _openClipboardLink,
                  tooltip: '识别剪贴板知乎链接',
                  icon: const GlyphIcon(BifuGlyphs.link, size: 20),
                ),
              ],
            ),
          ),
        if (_history.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 6, 14, 8),
            child: Row(
              children: [
                Text(
                  '搜索历史',
                  style: AppTextStyle.footnote
                      .of(context, emphasized: true)
                      .copyWith(
                        color: isM3 ? scheme.primary : scheme.onSurfaceVariant,
                      ),
                ),
                const Spacer(),
                TextButton(
                  onPressed: () async {
                    await context.read<LocalDb>().clearSearchHistory();
                    if (mounted) setState(() => _history = []);
                  },
                  child: const Text('清空'),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final h in _history.take(12))
                  if (isM3)
                    AssistChip(
                      label: h,
                      onPressed: () => _runSearch(h),
                    )
                  else
                    BifuTapSurface(
                      pill: true,
                      fill: context.surfaceLevel.next.colorOf(scheme),
                      onPressed: () => _runSearch(h),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        child: Text(
                          h,
                          style: AppTextStyle.footnote.of(context),
                        ),
                      ),
                    ),
              ],
            ),
          ),
        ],
        if (_history.isEmpty && _hotWords.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 48, 16, 0),
            child: BifuEmpty(
              title: '探索知乎内容',
              message: '输入关键词搜索回答与文章，或点右上角链接图标直达剪贴板中的知乎链接',
              icon: BifuGlyphs.explore,
              action: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  FilledButton(
                    onPressed: _openClipboardLink,
                    child: const Text('打开剪贴板链接'),
                  ),
                  const SizedBox(width: 10),
                  TextButton(
                    onPressed: () => openLogin(context),
                    child: const Text('登录解锁热搜'),
                  ),
                ],
              ),
            ),
          ),
        if (_hotWords.isNotEmpty) ...[
          const BifuSectionTitle('知乎热搜'),
          BifuSettingsGroup(
            children: [
              for (var i = 0; i < _hotWords.length; i++)
                BifuListRow(
                  leading: SizedBox(
                    width: 24,
                    child: Text(
                      '${i + 1}',
                      textAlign: TextAlign.center,
                      style: AppTextStyle.footnote
                          .of(context)
                          .copyWith(
                            fontWeight: FontWeightScope.resolve(
                              context,
                              FontWeight.w700,
                            ),
                            color: i < 3 ? scheme.error : scheme.onSurfaceVariant,
                          ),
                    ),
                  ),
                  title: Text(_hotWords[i].displayQuery),
                  onPressed: () => _runSearch(_hotWords[i].query),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildSearchResults(BuildContext context, FilterEngine filter) {
    final topBarHides = context.select<BifuSettings, bool>(
      (s) => s.topBarHidesOnScroll,
    );
    final hidden = widget.showBack
        ? _localHidden
        : context.select<ChromeController, bool>((c) => c.hidden);
    final tabTop = (hidden && topBarHides)
        ? MediaQuery.paddingOf(context).top + 8
        : pageTopInset(context);
    final listTop = pageTopInset(context) + BifuSegmentedControl.height + 8;
    return Stack(
      children: [
        Positioned.fill(
          child: _buildSearchResultBody(context, filter, topPadding: listTop),
        ),
        AnimatedPositioned(
          duration: context.motionDuration(const Duration(milliseconds: 220)),
          curve: Curves.easeOutCubic,
          left: 14,
          right: 14,
          top: tabTop,
          child: BifuSegmentedControl<String>(
            value: _type,
            onChanged: _switchType,
            glass: true,
            segments: const [
              ('general', '综合'),
              ('answer', '回答'),
              ('article', '文章'),
              ('people', '用户'),
            ],
          ),
        ),
      ],
    );
  }

  /// 结果区：分类栏悬浮在滚动内容上方，加载 / 失败 / 空态只替换列表本身。
  Widget _buildSearchResultBody(
    BuildContext context,
    FilterEngine filter, {
    required double topPadding,
  }) {
    if (_searching && _results.isEmpty) {
      return const BifuLoading(label: '正在搜索…');
    }
    if (_error != null && _results.isEmpty) {
      return BifuEmpty(
        title: '搜索失败',
        message: _error,
        icon: BifuGlyphs.search,
        action: FilledButton(
          onPressed: () => _runSearch(_activeQuery),
          child: const Text('重试'),
        ),
      );
    }
    if (_results.isEmpty) {
      return BifuEmpty(
        title: _type == 'people' ? '未找到相关用户' : '未找到相关内容',
        icon: BifuGlyphs.search,
      );
    }
    return ListView.builder(
      controller: _scrollCtrl,
      scrollCacheExtent: const ScrollCacheExtent.pixels(600),
      padding: EdgeInsets.only(
        top: topPadding,
        bottom: widget.showBack ? 24 : pageBottomInset(context),
      ),
      itemCount: _results.length + (_loadingMore ? 1 : 0),
      itemBuilder: (context, i) {
        if (i >= _results.length) {
          return const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: ActivityIndicator(size: 18)),
          );
        }
        final item = _results[i];
        if (item.type == ZhihuItemType.member) {
          return ZhihuMemberCard(
            key: ValueKey(item.stableKey),
            item: item,
            onTap: () => openFeedItem(context, item),
            onFollow: () => _toggleMemberFollow(i),
          );
        }
        return ZhihuFeedCard(
          key: ValueKey(item.stableKey),
          item: item,
          isRead: filter.isRead('${item.type.name}:${item.id}'),
          onTap: () => openFeedItem(context, item, queue: _results, index: i),
          onVote: (desired) => voteFeedItem(context, item, desired, (updated) {
            if (mounted && i < _results.length) {
              setState(() => _results[i] = updated);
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
    );
  }
}
