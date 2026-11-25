import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/account_store.dart';
import '../../data/filter_engine.dart';
import '../../data/models.dart';
import '../../data/repo.dart';
import '../chrome.dart';
import '../routes.dart';
import '../widgets/common.dart';
import '../widgets/feed_card.dart';
import '../widgets/glyphs.dart';
import '../widgets/refresh.dart';

class FollowPage extends StatefulWidget {
  const FollowPage({super.key});

  @override
  State<FollowPage> createState() => _FollowPageState();
}

class _FollowPageState extends State<FollowPage> {
  final _scrollCtrl = ScrollController();
  final List<ZhihuFeedItem> _items = [];
  bool _momentsOnly = true;
  String? _nextUrl;
  bool _isEnd = false;
  bool _loading = true;
  bool _loadingMore = false;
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
    if (_scrollCtrl.offset >= _scrollCtrl.position.maxScrollExtent - 320) {
      _loadMore();
    }
  }

  Future<void> _refresh() async {
    if (!context.read<AccountStore>().isLoggedIn) {
      setState(() => _loading = false);
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await context.read<ZhihuRepo>().fetchFollow(
        momentsOnly: _momentsOnly,
      );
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
      final page = await context.read<ZhihuRepo>().fetchFollow(
        momentsOnly: _momentsOnly,
        nextUrl: _nextUrl,
      );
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

  @override
  Widget build(BuildContext context) {
    final loggedIn = context.watch<AccountStore>().isLoggedIn;
    final chrome = context.watch<ChromeController>();
    final filter = context.watch<FilterEngine>();

    return PrismScaffold(
      bar: BifuAppBar(
        hidden: chrome.hidden,
        centerTitle: true,
        title: SizedBox(
          width: 170,
          child: BifuSegmentedControl<bool>(
            value: _momentsOnly,
            onChanged: (v) {
              setState(() => _momentsOnly = v);
              _refresh();
            },
            segments: const [
              (true, '动态'),
              (false, '关注推荐'),
            ],
          ),
        ),
      ),
      body: !loggedIn
          ? BifuEmpty(
              title: '登录后查看关注动态',
              message: '支持手机验证码、扫码、网页和 Cookie 多种方式登录',
              icon: BifuGlyphs.follow,
              action: FilledButton(
                onPressed: () async {
                  final ok = await openLogin(context);
                  if (ok == true && mounted) _refresh();
                },
                child: const Text('登录知乎'),
              ),
            )
          : _loading && _items.isEmpty
          ? const BifuLoading(label: '加载关注动态…')
          : _error != null && _items.isEmpty
          ? BifuEmpty(
              title: '加载失败',
              message: _error,
              icon: BifuGlyphs.follow,
              action: FilledButton(
                onPressed: _refresh,
                child: const Text('重试'),
              ),
            )
          : ChromeScrollListener(
              onHiddenChanged: (hidden) =>
                  context.read<ChromeController>().setHidden(hidden),
              child: BifuRefresh(
                topInset: pageTopInset(context),
                onRefresh: () async {
                  context.read<ChromeController>().setHidden(false);
                  await _refresh();
                },
                child: ListView.builder(
                controller: _scrollCtrl,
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
                  final item = _items[i];
                  return ZhihuFeedCard(
                    key: ValueKey(item.stableKey),
                    item: item,
                    isRead: filter.isRead('${item.type.name}:${item.id}'),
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
                      setState(() => _items.removeAt(i));
                    }),
                  );
                },
              ),
            ),
            ),
    );
  }
}
