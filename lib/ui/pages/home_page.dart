import 'dart:async';

import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/filter_engine.dart';
import '../../data/models.dart';
import '../../data/repo.dart';
import '../../data/settings.dart';
import '../chrome.dart';
import '../routes.dart';
import '../widgets/common.dart';
import '../widgets/feed_card.dart';
import '../widgets/glyphs.dart';
import '../widgets/notice_bell.dart';
import '../widgets/refresh.dart';
import '../widgets/remote_image.dart';

/// 首页：推荐（支持 Web/Android/混合 + 游客/登录切换）、热榜、知乎日报，支持横滑切换与下滑隐栏。
class HomePage extends StatefulWidget {
  const HomePage({super.key, this.onFirstLoadComplete});

  /// 首次推荐流请求结束（成功或失败）后回调一次，供壳层延后次要启动任务。
  final VoidCallback? onFirstLoadComplete;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _pageCtrl = PageController();
  final _recScroll = ScrollController();
  final _hotScroll = ScrollController();
  final _dailyScroll = ScrollController();

  int _tab = 0; // 0 推荐 / 1 热榜 / 2 日报
  int _handledRefreshCount = 0;
  int _handledTopRequests = 0;
  ChromeController? _chrome;
  bool _loadMoreScheduled = false;
  bool _firstLoadReported = false;

  // 推荐
  final List<ZhihuFeedItem> _recItems = [];
  String? _recNext;
  bool _recEnd = false;
  bool _recLoading = true;
  bool _recLoadingMore = false;
  String? _recError;
  String? _recLoadMoreError;
  String? _recRiskUrl;

  // 热榜
  final List<ZhihuFeedItem> _hotItems = [];
  bool _hotLoading = false;
  bool _hotLoaded = false;
  String? _hotError;
  String? _hotRiskUrl;

  // 日报
  final List<ZhihuDailyStory> _dailyStories = [];
  final List<({String date, List<ZhihuDailyStory> stories})> _dailySections = [];
  String? _dailyDate;
  bool _dailyLoading = false;
  bool _dailyLoadingMore = false;
  bool _dailyLoaded = false;
  String? _dailyError;
  String? _dailyLoadMoreError;

  @override
  void initState() {
    super.initState();
    _recScroll.addListener(() => _onVerticalScroll(_recScroll, loadMore: _loadMoreRec));
    _hotScroll.addListener(() => _onVerticalScroll(_hotScroll));
    _dailyScroll.addListener(() => _onVerticalScroll(_dailyScroll, loadMore: _loadMoreDaily));
    _refreshRec();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final chrome = context.read<ChromeController>();
    if (!identical(_chrome, chrome)) {
      _chrome?.removeListener(_onChromeChanged);
      _chrome = chrome;
      chrome.addListener(_onChromeChanged);
      _handledRefreshCount = chrome.homeRefreshCount;
      _handledTopRequests = chrome.homeTopRequests;
    }
  }

  void _onChromeChanged() {
    final chrome = _chrome;
    if (chrome == null) return;
    if (chrome.homeTopRequests != _handledTopRequests) {
      _handledTopRequests = chrome.homeTopRequests;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _scrollCurrentToTopOrRefresh();
      });
      return;
    }
    if (chrome.homeRefreshCount != _handledRefreshCount) {
      _handledRefreshCount = chrome.homeRefreshCount;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _scrollCurrentToTopAndRefresh();
      });
    }
  }

  @override
  void dispose() {
    _chrome?.removeListener(_onChromeChanged);
    _pageCtrl.dispose();
    _recScroll.dispose();
    _hotScroll.dispose();
    _dailyScroll.dispose();
    super.dispose();
  }

  void _onVerticalScroll(
    ScrollController ctrl, {
    VoidCallback? loadMore,
  }) {
    if (!ctrl.hasClients || loadMore == null || _loadMoreScheduled) return;
    if (ctrl.offset >= ctrl.position.maxScrollExtent - 340) {
      _loadMoreScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _loadMoreScheduled = false;
        if (mounted) loadMore();
      });
    }
  }

  ScrollController get _currentScroll => switch (_tab) {
    1 => _hotScroll,
    2 => _dailyScroll,
    _ => _recScroll,
  };

  /// 单击底栏「首页」：不在顶部时平滑回顶，已在顶部时刷新。
  Future<void> _scrollCurrentToTopOrRefresh() async {
    final ctrl = _currentScroll;
    if (ctrl.hasClients && ctrl.offset > 0) {
      await ctrl.animateTo(
        0,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
      );
      return;
    }
    await _scrollCurrentToTopAndRefresh();
  }

  Future<void> _scrollCurrentToTopAndRefresh() async {
    final ctrl = _currentScroll;
    if (ctrl.hasClients && ctrl.offset > 0) {
      await ctrl.animateTo(
        0,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
      );
    }
    switch (_tab) {
      case 0:
        await _refreshRec();
      case 1:
        await _refreshHot();
      case 2:
        await _refreshDaily();
    }
  }

  Future<void> _refreshRec() async {
    final _sw = Stopwatch()..start();
    debugPrint('BIFU_T refreshRec.start');
    setState(() {
      _recLoading = true;
      _recError = null;
      _recLoadMoreError = null;
      _recRiskUrl = null;
    });
    try {
      final page = await context.read<ZhihuRepo>().fetchRecommend();
      debugPrint('BIFU_T refreshRec.got ${page.items.length} items '
          'in ${_sw.elapsedMilliseconds}ms');
      if (!mounted) return;
      setState(() {
        _recItems
          ..clear()
          ..addAll(page.items);
        _recNext = page.nextUrl;
        _recEnd = page.isEnd;
        _recLoading = false;
      });
      if (_recItems.length < 6 &&
          !_recEnd &&
          _recNext != null &&
          _recNext!.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_loadMoreRec());
        });
      }
    } on ZhihuRiskControlException catch (e) {
      if (mounted) {
        setState(() {
          _recError = e.message;
          _recRiskUrl = e.redirectUrl;
          _recLoading = false;
        });
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _recError = cleanError(e);
          _recLoading = false;
        });
      }
    } finally {
      if (!_firstLoadReported) {
        _firstLoadReported = true;
        widget.onFirstLoadComplete?.call();
      }
    }
  }

  Future<void> _loadMoreRec() async {
    if (_recLoading || _recLoadingMore || _recEnd || _recNext == null) return;
    setState(() {
      _recLoadingMore = true;
      _recLoadMoreError = null;
    });
    try {
      final page = await context.read<ZhihuRepo>().fetchRecommend(
        nextUrl: _recNext,
      );
      if (!mounted) return;
      final existing = _recItems.map((e) => e.stableKey).toSet();
      final fresh = page.items.where((e) => existing.add(e.stableKey)).toList();
      setState(() {
        _recItems.addAll(fresh);
        _recNext = page.nextUrl;
        _recEnd = page.isEnd || (page.nextUrl == null || page.nextUrl!.isEmpty);
        _recLoadingMore = false;
      });
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _recLoadingMore = false;
          _recLoadMoreError = cleanError(e);
        });
      }
    }
  }

  Future<void> _refreshHot() async {
    setState(() {
      _hotLoading = true;
      _hotError = null;
      _hotRiskUrl = null;
    });
    try {
      final items = await context.read<ZhihuRepo>().fetchHotList();
      if (!mounted) return;
      setState(() {
        _hotItems
          ..clear()
          ..addAll(items);
        _hotLoaded = true;
        _hotLoading = false;
      });
    } on ZhihuRiskControlException catch (e) {
      if (mounted) {
        setState(() {
          _hotError = e.message;
          _hotRiskUrl = e.redirectUrl;
          _hotLoading = false;
        });
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _hotError = cleanError(e);
          _hotLoading = false;
        });
      }
    }
  }

  Future<void> _refreshDaily() async {
    setState(() {
      _dailyLoading = true;
      _dailyError = null;
      _dailyLoadMoreError = null;
    });
    try {
      final res = await context.read<ZhihuRepo>().fetchDaily();
      if (!mounted) return;
      setState(() {
        _dailyStories
          ..clear()
          ..addAll(res.stories);
        _dailySections
          ..clear()
          ..add((date: res.date, stories: List.of(res.stories)));
        _dailyDate = res.date;
        _dailyLoaded = true;
        _dailyLoading = false;
      });
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _dailyError = cleanError(e);
          _dailyLoading = false;
        });
      }
    }
  }

  Future<void> _loadMoreDaily() async {
    if (_dailyLoading ||
        _dailyLoadingMore ||
        _dailyDate == null ||
        _dailyDate!.isEmpty) {
      return;
    }
    setState(() {
      _dailyLoadingMore = true;
      _dailyLoadMoreError = null;
    });
    try {
      final res = await context.read<ZhihuRepo>().fetchDaily(
        beforeDate: _dailyDate,
      );
      if (!mounted) return;
      final existingIds = _dailyStories.map((s) => s.id).toSet();
      final fresh = res.stories.where((s) => existingIds.add(s.id)).toList();
      setState(() {
        _dailyStories.addAll(fresh);
        if (fresh.isNotEmpty) {
          _dailySections.add((date: res.date, stories: fresh));
        }
        _dailyDate = res.date;
        _dailyLoadingMore = false;
      });
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _dailyLoadingMore = false;
          _dailyLoadMoreError = cleanError(e);
        });
      }
    }
  }

  String _formatDailyDate(String raw) {
    final s = raw.trim();
    if (s.length == 8 && int.tryParse(s) != null) {
      return '${s.substring(0, 4)}年${s.substring(4, 6)}月${s.substring(6, 8)}日';
    }
    return s;
  }

  Future<void> _showRecommendModePicker() async {
    final s = context.read<BifuSettings>();
    final picked = await showBifuChoices<String>(
      context,
      title: '推荐源与防茧房设置',
      choices: [
        BifuChoice(
          value: 'web',
          label: 'Web 签名推荐',
          subtitle: 'x-zse-96 网页推荐流',
          selected: s.recommendMode == RecommendMode.web,
        ),
        BifuChoice(
          value: 'android',
          label: 'Android 客户端推荐',
          subtitle: '模拟安卓端 topstory 接口（默认）',
          selected: s.recommendMode == RecommendMode.android,
        ),
        BifuChoice(
          value: 'mixed',
          label: '混合推荐模式',
          subtitle: 'Web + Android 双路穿插去重',
          selected: s.recommendMode == RecommendMode.mixed,
        ),
        BifuChoice(
          value: 'toggle_guest',
          label: s.guestRecommend ? '关闭游客防茧房（切回登录推荐）' : '开启游客防茧房（无账号推荐）',
          subtitle: '在不退出账号的情况下浏览冷启动推荐',
        ),
      ],
    );
    if (!mounted || picked == null) return;
    switch (picked) {
      case 'web':
        await s.setRecommendMode(RecommendMode.web);
      case 'android':
        await s.setRecommendMode(RecommendMode.android);
      case 'mixed':
        await s.setRecommendMode(RecommendMode.mixed);
      case 'toggle_guest':
        await s.setGuestRecommend(!s.guestRecommend);
    }
    if (mounted) _refreshRec();
  }

  void _onTabChanged(int next) {
    setState(() => _tab = next);
    _pageCtrl.animateToPage(
      next,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
    context.read<ChromeController>().setHidden(false);
    if (next == 1 && !_hotLoaded && !_hotLoading) _refreshHot();
    if (next == 2 && !_dailyLoaded && !_dailyLoading) _refreshDaily();
  }

  @override
  Widget build(BuildContext context) {
    final (:recommendMode, :guestRecommend) = context
        .select<
          BifuSettings,
          ({RecommendMode recommendMode, bool guestRecommend})
        >(
          (s) => (
            recommendMode: s.recommendMode,
            guestRecommend: s.guestRecommend,
          ),
        );
    final filteredCount = context.select<FilterEngine, int>(
      (f) => f.sessionFilteredCount,
    );
    final filter = context.read<FilterEngine>();

    return PrismScaffold(
      bar: BifuChromeAppBar(
        centerTitle: true,
        leading: IconButton(
          onPressed: _showRecommendModePicker,
          tooltip: '切换推荐模式',
          icon: GlyphIcon(
            BifuGlyphs.shield,
            size: 20,
            color: guestRecommend
                ? context.colorScheme.primary
                : context.colorScheme.onSurface,
          ),
        ),
        title: SizedBox(
          width: 210,
          child: BifuSegmentedControl<int>(
            value: _tab,
            onChanged: _onTabChanged,
            pageController: _pageCtrl,
            translucentTrack: true,
            segments: const [
              (0, '推荐'),
              (1, '热榜'),
              (2, '日报'),
            ],
          ),
        ),
        actions: [
          const NoticeBellButton(),
          IconButton(
            onPressed: () => openSearch(context),
            tooltip: '搜索',
            icon: const GlyphIcon(BifuGlyphs.search, size: 20),
          ),
        ],
      ),
      body: ChromeScrollListener(
        onHiddenChanged: (hidden) =>
            context.read<ChromeController>().setHidden(hidden),
        child: PageView(
          controller: _pageCtrl,
          onPageChanged: (i) {
            if (_tab != i) {
              setState(() => _tab = i);
              context.read<ChromeController>().setHidden(false);
              if (i == 1 && !_hotLoaded && !_hotLoading) _refreshHot();
              if (i == 2 && !_dailyLoaded && !_dailyLoading) _refreshDaily();
            }
          },
          children: [
            _buildRecommendTab(
              context,
              recommendMode: recommendMode,
              guestRecommend: guestRecommend,
              filteredCount: filteredCount,
              filter: filter,
            ),
            _buildHotTab(context, filter),
            _buildDailyTab(context),
          ],
        ),
      ),
    );
  }

  Widget _buildRecommendTab(
    BuildContext context, {
    required RecommendMode recommendMode,
    required bool guestRecommend,
    required int filteredCount,
    required FilterEngine filter,
  }) {
    if (_recLoading && _recItems.isEmpty) {
      return const BifuLoading(label: '加载知乎推荐流…');
    }
    if (_recError != null && _recItems.isEmpty) {
      return BifuEmpty(
        title: '推荐流加载失败',
        message: cleanError(_recError!),
        icon: BifuGlyphs.home,
        action: Column(
          children: [
            if (_recRiskUrl != null) ...[
              FilledButton(
                onPressed: () async {
                  final ok = await openRiskControlVerify(context, _recRiskUrl!);
                  if (ok == true && mounted) _refreshRec();
                },
                child: const Text('前往安全验证'),
              ),
              const SizedBox(height: 8),
            ],
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (_recRiskUrl == null)
                  FilledButton(onPressed: _refreshRec, child: const Text('重试'))
                else
                  TextButton(onPressed: _refreshRec, child: const Text('重试')),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: () async {
                    final ok = await openLogin(context);
                    if (ok == true && mounted) _refreshRec();
                  },
                  child: const Text('前往登录 / 刷新 Cookie'),
                ),
              ],
            ),
          ],
        ),
      );
    }

    return BifuRefresh(
      topInset: pageTopInset(context),
      onRefresh: _refreshRec,
      child: ListView.builder(
        controller: _recScroll,
        scrollCacheExtent: const ScrollCacheExtent.pixels(600),
        padding: EdgeInsets.only(
          top: pageTopInset(context),
          bottom: pageBottomInset(context),
        ),
        itemCount: _recItems.length + 2,
        itemBuilder: (context, index) {
          if (index == 0) {
            final modeLabel = switch (recommendMode) {
              RecommendMode.web => 'Web',
              RecommendMode.android => 'Android',
              RecommendMode.mixed => '混合',
            };
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Row(
                children: [
                  Text(
                    '推荐源：$modeLabel${guestRecommend ? ' · 游客防茧房' : ''}',
                    style: AppTextStyle.caption1
                        .of(context)
                        .copyWith(color: context.colorScheme.onSurfaceVariant),
                  ),
                  const Spacer(),
                  if (filteredCount > 0)
                    GestureDetector(
                      onTap: () => openBlocklist(context),
                      child: Text(
                        '已净化 $filteredCount 条',
                        style: AppTextStyle.caption1
                            .of(context)
                            .copyWith(color: context.colorScheme.primary),
                      ),
                    ),
                ],
              ),
            );
          }
          if (index == _recItems.length + 1) {
            if (_recLoadingMore) {
              return const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: ActivityIndicator(size: 18)),
              );
            }
            if (_recLoadMoreError != null) {
              return Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '加载失败：$_recLoadMoreError',
                        textAlign: TextAlign.center,
                        style: AppTextStyle.caption1.of(context).copyWith(
                          color: context.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextButton(
                        onPressed: _loadMoreRec,
                        child: const Text('点击重试加载更多'),
                      ),
                    ],
                  ),
                ),
              );
            }
            if (!_recEnd && _recNext != null && _recNext!.isNotEmpty) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Center(
                  child: TextButton(
                    onPressed: _loadMoreRec,
                    child: const Text('加载更多推荐'),
                  ),
                ),
              );
            }
            if (_recEnd) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Center(
                  child: Text(
                    '没有更多内容了',
                    style: AppTextStyle.caption1.of(context).copyWith(
                      color: context.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              );
            }
            return const SizedBox(height: 12);
          }
          final item = _recItems[index - 1];
          final idx = index - 1;
          return ZhihuFeedCard(
            key: ValueKey(item.stableKey),
            item: item,
            isRead: filter.isRead('${item.type.name}:${item.id}'),
            onTap: () => openFeedItem(
              context,
              item,
              queue: _recItems,
              index: idx,
            ),
            onVote: (desired) => voteFeedItem(context, item, desired, (updated) {
              if (mounted && idx < _recItems.length) {
                setState(() => _recItems[idx] = updated);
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
            onMoreTap: () => showFeedCardMenu(context, item, onRemoved: () {
              setState(() => _recItems.removeAt(idx));
            }),
          );
        },
      ),
    );
  }

  Widget _buildHotTab(BuildContext context, FilterEngine filter) {
    if (_hotLoading && _hotItems.isEmpty) {
      return const BifuLoading(label: '加载知乎热榜…');
    }
    if (_hotError != null && _hotItems.isEmpty) {
      return BifuEmpty(
        title: '热榜加载失败',
        message: cleanError(_hotError!),
        icon: BifuGlyphs.flame,
        action: Column(
          children: [
            if (_hotRiskUrl != null) ...[
              FilledButton(
                onPressed: () async {
                  final ok = await openRiskControlVerify(context, _hotRiskUrl!);
                  if (ok == true && mounted) _refreshHot();
                },
                child: const Text('前往安全验证'),
              ),
              const SizedBox(height: 8),
            ],
            TextButton(onPressed: _refreshHot, child: const Text('重试')),
          ],
        ),
      );
    }
    return BifuRefresh(
      topInset: pageTopInset(context),
      onRefresh: _refreshHot,
      child: ListView.builder(
        controller: _hotScroll,
        scrollCacheExtent: const ScrollCacheExtent.pixels(600),
        padding: EdgeInsets.only(
          top: pageTopInset(context),
          bottom: pageBottomInset(context),
        ),
        itemCount: _hotItems.length,
        itemBuilder: (context, i) {
          final item = _hotItems[i];
          return ZhihuFeedCard(
            key: ValueKey(item.stableKey),
            item: item,
            isRead: filter.isRead('${item.type.name}:${item.id}'),
            onTap: () => openFeedItem(context, item),
            onMoreTap: () => showFeedCardMenu(context, item),
          );
        },
      ),
    );
  }

  Widget _buildDailyTab(BuildContext context) {
    if (_dailyLoading && _dailyStories.isEmpty) {
      return const BifuLoading(label: '加载知乎日报…');
    }
    if (_dailyError != null && _dailyStories.isEmpty) {
      return BifuEmpty(
        title: '日报加载失败',
        message: _dailyError,
        icon: BifuGlyphs.newspaper,
        action: FilledButton(onPressed: _refreshDaily, child: const Text('重试')),
      );
    }
    final rows = <Object>[];
    for (final section in _dailySections) {
      if (section.date.isNotEmpty) {
        rows.add(section.date);
      }
      rows.addAll(section.stories);
    }
    return BifuRefresh(
      topInset: pageTopInset(context),
      onRefresh: _refreshDaily,
      child: ListView.builder(
        controller: _dailyScroll,
        scrollCacheExtent: const ScrollCacheExtent.pixels(600),
        padding: EdgeInsets.only(
          top: pageTopInset(context),
          bottom: pageBottomInset(context),
        ),
        itemCount: rows.length + 1,
        itemBuilder: (context, i) {
          if (i == rows.length) {
            if (_dailyLoadingMore) {
              return const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: ActivityIndicator(size: 18)),
              );
            }
            if (_dailyLoadMoreError != null) {
              return Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '历史日报加载失败：$_dailyLoadMoreError',
                        textAlign: TextAlign.center,
                        style: AppTextStyle.caption1.of(context).copyWith(
                          color: context.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextButton(
                        onPressed: _loadMoreDaily,
                        child: const Text('重试加载前一天'),
                      ),
                    ],
                  ),
                ),
              );
            }
            if (_dailyDate != null && _dailyDate!.isNotEmpty) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 14),
                child: Center(
                  child: TextButton(
                    onPressed: _loadMoreDaily,
                    child: Text('查看前一天（${_formatDailyDate(_dailyDate!)} 之前）'),
                  ),
                ),
              );
            }
            return const SizedBox(height: 12);
          }
          final row = rows[i];
          if (row is String) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text(
                _formatDailyDate(row),
                style: AppTextStyle.footnote
                    .of(context, emphasized: true)
                    .copyWith(color: context.colorScheme.onSurfaceVariant),
              ),
            );
          }
          final s = row as ZhihuDailyStory;
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            child: BifuCard(
              onPressed: () => openArticle(
                context,
                type: ZhihuItemType.daily,
                id: s.id,
                initialTitle: s.title,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          s.title,
                          style: AppTextStyle.headline
                              .of(context)
                              .copyWith(height: 1.35),
                        ),
                        if (s.hint.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            s.hint,
                            style: AppTextStyle.caption1
                                .of(context)
                                .copyWith(
                                  color: context.colorScheme.onSurfaceVariant,
                                ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (s.imageUrl.isNotEmpty) ...[
                    const SizedBox(width: 12),
                    RemoteImage(
                      url: s.imageUrl,
                      width: 78,
                      height: 78,
                      maxCacheWidth: 320,
                      radius: BorderRadius.circular(10),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
