import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/account_store.dart';
import '../../data/notice_center.dart';
import '../routes.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';
import '../widgets/notice_card.dart';
import '../widgets/refresh.dart';

/// 通知中心：评论 / 赞同 / 关注 / 消息 / 收藏合成一屏可左右滑的时间线，
/// 未读按账号记在本地。
///
/// 胶囊与 [PageView] 双向联动：点胶囊滚到那一页，手滑页面胶囊跟着走。
/// 消息页（`NotificationsPage`）按知乎的分类分栏浏览，这里给的是「最近发生了什么」。
class NoticeCenterPage extends StatefulWidget {
  const NoticeCenterPage({super.key, this.showBack = true});

  final bool showBack;

  @override
  State<NoticeCenterPage> createState() => _NoticeCenterPageState();
}

class _NoticeCenterPageState extends State<NoticeCenterPage> {
  /// 与知乎的 entry 对齐：`all` 是本地合成的「全部」，其余直接就是接口分类。
  static const _keys = <String>[
    'all',
    'comment',
    'like',
    'follow',
    'message',
    'favlist_me',
  ];

  static const _segments = <(String, String)>[
    ('all', '全部'),
    ('comment', '评论'),
    ('like', '赞同'),
    ('follow', '关注'),
    ('message', '消息'),
    ('favlist_me', '收藏'),
  ];

  final PageController _pageCtrl = PageController();
  int _index = 0;

  @override
  void initState() {
    super.initState();
    // 打开就回源一次，但不再弹横幅（用户已经在看通知了）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(context.read<NoticeCenter>().refresh(announce: false));
      }
    });
  }

  @override
  void dispose() {
    _pageCtrl.dispose();
    super.dispose();
  }

  void _onSegmentChanged(String value) {
    final next = _keys.indexOf(value);
    if (next < 0 || next == _index) return;
    setState(() => _index = next);
    _pageCtrl.animateToPage(
      next,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
    _markIndexSeen(next);
  }

  /// 评论 / 赞同 / 关注 / 收藏分屏看过即视为已读；「全部」不在这里清，
  /// 保留给点单条或「全部已读」。
  void _markIndexSeen(int index) {
    if (!_isForeground) return;
    final kind = index <= 0
        ? null
        : NoticeKind.fromEntry(_keys[index]);
    if (kind == null) return;
    try {
      context.read<NoticeCenter>().markKindSeen(kind);
    } on ProviderNotFoundException {
      // 单测 / 未挂通知中心时忽略。
    }
  }

  /// 通知中心被详情页等新路由盖住时仍在前台应用里，但不该清未读；
  /// 刷新在后台完成时也要保留未读，等用户真正回到这一页再清。
  bool get _isForeground {
    if (!mounted) return false;
    final route = ModalRoute.of(context);
    return route == null || route.isCurrent;
  }

  /// 刷新完成：只有通知中心仍在前台且停在分类分屏时才清该类未读。
  Future<void> _refreshFromBar() async {
    final center = context.read<NoticeCenter>();
    await center.refresh(announce: false);
    if (!mounted || !_isForeground) return;
    _markIndexSeen(_index);
  }

  @override
  Widget build(BuildContext context) {
    final center = context.watch<NoticeCenter>();
    final contentTop = pageTopInset(context) + BifuSegmentedControl.height + 8;
    return BifuPage(
      title: '通知中心',
      showBack: widget.showBack,
      actions: [
        IconButton(
          onPressed: () => unawaited(_refreshFromBar()),
          tooltip: '刷新',
          icon: const GlyphIcon(BifuGlyphs.refresh, size: 20),
        ),
        IconButton(
          onPressed: () => openNotifications(context),
          tooltip: '按分类查看',
          icon: const GlyphIcon(BifuGlyphs.list, size: 20),
        ),
        if (center.unreadCount > 0)
          TextButton(
            onPressed: () => unawaited(center.markAllSeen()),
            child: const Text('全部已读'),
          ),
      ],
      body: Stack(
        children: [
          Positioned.fill(
            child: PageView.builder(
              controller: _pageCtrl,
              itemCount: _keys.length,
              onPageChanged: (index) {
                if (_index != index) {
                  setState(() => _index = index);
                  _markIndexSeen(index);
                }
              },
              itemBuilder: (context, index) => _FilterPane(
                key: ValueKey(_keys[index]),
                center: center,
                kind: index <= 0 ? null : NoticeKind.fromEntry(_keys[index]),
                emptyTitle: _emptyTitleAt(index),
                topInset: contentTop,
                bottomInset: widget.showBack
                    ? MediaQuery.paddingOf(context).bottom + 24
                    : pageBottomInset(context),
                onLoaded: () {
                  if (_index == index && _isForeground) {
                    _markIndexSeen(index);
                  }
                },
              ),
            ),
          ),
          Positioned(
            left: 12,
            right: 12,
            top: pageTopInset(context),
            child: BifuSegmentedControl<String>(
              value: _keys[_index],
              pageController: _pageCtrl,
              onChanged: _onSegmentChanged,
              glass: true,
              segments: _segments,
            ),
          ),
        ],
      ),
    );
  }

  String _emptyTitleAt(int index) => switch (_keys[index]) {
    'comment' => '还没有收到评论',
    'like' => '还没有人赞同你',
    'follow' => '还没有人关注你',
    'message' => '还没有新消息',
    'favlist_me' => '还没有人收藏你的内容',
    _ => '还没有通知',
  };
}

/// 一页筛选结果：只读通知中心里属于这一类的那部分。
///
/// 每页各自 KeepAlive，左右滑回来还停在原来的位置。
class _FilterPane extends StatefulWidget {
  const _FilterPane({
    super.key,
    required this.center,
    required this.kind,
    required this.emptyTitle,
    required this.topInset,
    required this.bottomInset,
    required this.onLoaded,
  });

  final NoticeCenter center;

  /// null 表示「全部」。
  final NoticeKind? kind;

  final String emptyTitle;
  final double topInset;
  final double bottomInset;

  /// 列表原地刷新成功后回调，由外层判断「当前分屏 + 页面在前台」后再清未读。
  final VoidCallback onLoaded;

  @override
  State<_FilterPane> createState() => _FilterPaneState();
}

class _FilterPaneState extends State<_FilterPane>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  List<NoticeItem> get _items {
    final kind = widget.kind;
    if (kind == null) return widget.center.items;
    return [
      for (final item in widget.center.items)
        if (item.kind == kind) item,
    ];
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final center = widget.center;
    final items = _items;
    if (items.isEmpty) {
      if (center.loading) return const BifuLoading(label: '正在读取通知…');
      final error = center.error;
      final loggedIn = context.select<AccountStore, bool>(
        (accounts) => accounts.isLoggedIn,
      );
      return BifuRefresh(
        topInset: widget.topInset,
        onRefresh: () async {
          await center.refresh(announce: false);
          if (mounted) widget.onLoaded();
        },
        child: ListView(
          padding: EdgeInsets.only(top: widget.topInset + 64),
          children: [
            BifuEmpty(
              title: error != null
                  ? '加载通知失败'
                  : (loggedIn ? widget.emptyTitle : '登录后才有通知'),
              message: error != null
                  ? cleanError(error)
                  : '有人评论、赞同你的内容、关注你或发来消息时，会集中出现在这里',
              icon: BifuGlyphs.bell,
              action: loggedIn
                  ? null
                  : FilledButton(
                      onPressed: () => openLogin(context),
                      child: const Text('前往登录'),
                    ),
            ),
          ],
        ),
      );
    }
    return BifuRefresh(
      topInset: widget.topInset,
      onRefresh: () async {
        await center.refresh(announce: false);
        if (mounted) widget.onLoaded();
      },
      child: ListView.builder(
        padding: EdgeInsets.only(
          top: widget.topInset,
          bottom: widget.bottomInset,
        ),
        itemCount: items.length + 1,
        itemBuilder: (context, index) {
          if (index >= items.length) {
            return Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 4),
              child: Center(
                child: Text(
                  noticeFooter(center),
                  style: AppTextStyle.caption1
                      .of(context)
                      .copyWith(color: context.colorScheme.onSurfaceVariant),
                ),
              ),
            );
          }
          final item = items[index];
          return NoticeCard(
            item: item,
            unread: center.isUnread(item.id),
            onTap: () {
              center.markSeen(item.id);
              if (item.targetUrl.isNotEmpty) {
                unawaited(openZhihuUrl(context, item.targetUrl));
              }
            },
          );
        },
      ),
    );
  }
}
