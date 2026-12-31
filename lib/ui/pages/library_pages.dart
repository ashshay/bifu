import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/account_store.dart';
import '../../data/local_db.dart';
import '../../data/models.dart';
import '../../data/repo.dart';
import '../../data/settings.dart';
import '../routes.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/feed_card.dart';
import '../widgets/glyphs.dart';
import '../widgets/refresh.dart';
import '../widgets/remote_image.dart';

/// 收藏夹列表页。
class CollectionsPage extends StatefulWidget {
  const CollectionsPage({
    super.key,
    required this.tokenOrId,
    this.showBack = true,
  });
  final String tokenOrId;
  final bool showBack;

  @override
  State<CollectionsPage> createState() => _CollectionsPageState();
}

class _CollectionsPageState extends State<CollectionsPage> {
  final List<ZhihuCollection> _items = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await context.read<ZhihuRepo>().fetchUserCollections(
        widget.tokenOrId,
      );
      if (!mounted) return;
      setState(() {
        _items
          ..clear()
          ..addAll(page.items);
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

  Future<void> _createCollection() async {
    final name = await showBifuInputDialog(
      context,
      title: '新建收藏夹',
      hint: '输入收藏夹名称',
      confirmText: '创建',
    );
    if (name == null || name.isEmpty || !mounted) return;
    try {
      await context.read<ZhihuRepo>().createCollection(title: name);
      if (mounted) showBifuToast(context, '已创建收藏夹「$name」');
      await _refresh();
    } on Object catch (e) {
      if (mounted) showBifuToast(context, '$e', level: BannerLevel.error);
    }
  }

  /// 收藏夹本身的信息编辑：重命名 / 简介 / 公开性。
  Future<void> _editCollection(ZhihuCollection c) async {
    final choice = await showBifuChoices<String>(
      context,
      title: c.title,
      actionIcons: true,
      choices: [
        const BifuChoice(value: 'rename', label: '重命名收藏夹'),
        const BifuChoice(value: 'desc', label: '修改简介'),
        BifuChoice(
          value: 'public',
          label: c.isPublic ? '设为私密收藏夹' : '设为公开收藏夹',
        ),
      ],
    );
    if (!mounted || choice == null) return;
    final repo = context.read<ZhihuRepo>();
    try {
      switch (choice) {
        case 'rename':
          final name = await showBifuInputDialog(
            context,
            title: '重命名收藏夹',
            initial: c.title,
            hint: '收藏夹名称',
            confirmText: '保存',
          );
          if (name == null || name.isEmpty || name == c.title || !mounted) {
            return;
          }
          await repo.updateCollection(collectionId: c.id, title: name);
          if (mounted) showBifuToast(context, '已重命名为「$name」');
        case 'desc':
          final desc = await showBifuInputDialog(
            context,
            title: '修改简介',
            initial: c.description,
            hint: '这个收藏夹收集了什么？',
            multiline: true,
            confirmText: '保存',
          );
          if (desc == null || !mounted) return;
          await repo.updateCollection(collectionId: c.id, description: desc);
          if (mounted) showBifuToast(context, '简介已更新');
        case 'public':
          await repo.updateCollection(
            collectionId: c.id,
            isPublic: !c.isPublic,
          );
          if (mounted) {
            showBifuToast(context, c.isPublic ? '已设为私密' : '已设为公开');
          }
      }
      if (mounted) await _refresh();
    } on Object catch (e) {
      if (mounted) {
        showBifuToast(context, cleanError(e), level: BannerLevel.error);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return BifuPage(
      title: '收藏夹',
      showBack: widget.showBack,
      actions: [
        IconButton(
          onPressed: _createCollection,
          tooltip: '新建收藏夹',
          icon: const GlyphIcon(BifuGlyphs.add, size: 22),
        ),
      ],
      body: _loading && _items.isEmpty
          ? const BifuLoading()
          : _error != null && _items.isEmpty
          ? BifuEmpty(
              title: '加载失败',
              message: _error,
              action: FilledButton(
                onPressed: _refresh,
                child: const Text('重试'),
              ),
            )
          : BifuRefresh(
              topInset: pageTopInset(context),
              onRefresh: _refresh,
              child: ListView(
                padding: EdgeInsets.only(
                  top: pageTopInset(context),
                  bottom: widget.showBack ? 32 : pageBottomInset(context),
                ),
                children: [
                  if (_items.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 80),
                      child: BifuEmpty(
                        title: '暂无收藏夹',
                        icon: BifuGlyphs.bookmark,
                      ),
                    )
                  else
                    BifuSettingsGroup(
                      children: [
                        for (final c in _items)
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onLongPress: () => _editCollection(c),
                            child: BifuListRow(
                              title: Text(c.title),
                              subtitle: Text(
                                '${c.itemCount} 条内容 · ${c.isPublic ? '公开' : '私密'}',
                              ),
                              trailing: const GlyphIcon(
                                Glyphs.chevronForward,
                                size: 16,
                              ),
                              onPressed: () async {
                                await openCollectionDetail(
                                  context,
                                  collectionId: c.id,
                                  title: c.title,
                                );
                                // 内容可能被编辑移除，返回后刷新条目数。
                                if (mounted) await _refresh();
                              },
                            ),
                          ),
                      ],
                    ),
                ],
              ),
            ),
    );
  }
}

/// 收藏夹内容详情页（支持编辑：多选移除、单条移除、重命名收藏夹）。
class CollectionDetailPage extends StatefulWidget {
  const CollectionDetailPage({
    super.key,
    required this.collectionId,
    required this.title,
  });

  final String collectionId;
  final String title;

  @override
  State<CollectionDetailPage> createState() => _CollectionDetailPageState();
}

class _CollectionDetailPageState extends State<CollectionDetailPage> {
  final List<ZhihuFeedItem> _items = [];
  final Set<String> _selected = {};

  String? _nextUrl;
  bool _loading = true;
  bool _editing = false;
  bool _mutating = false;
  late String _title = widget.title;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool more = false}) async {
    if (more && _nextUrl == null) return;
    if (!more) setState(() => _loading = true);
    try {
      final page = await context.read<ZhihuRepo>().fetchCollectionItems(
        widget.collectionId,
        nextUrl: more ? _nextUrl : null,
      );
      if (!mounted) return;
      setState(() {
        if (!more) {
          _items.clear();
          _selected.clear();
        }
        _items.addAll(page.items);
        _nextUrl = page.nextUrl;
        _loading = false;
      });
    } on Object catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        showBifuToast(context, '$e', level: BannerLevel.error);
      }
    }
  }

  String _titleOf(ZhihuFeedItem item) {
    if (item.title.trim().isNotEmpty) return item.title.trim();
    final excerpt = item.excerpt.trim();
    if (excerpt.isNotEmpty) return excerpt;
    return '无标题内容';
  }

  String _typeLabelOf(ZhihuFeedItem item) => switch (item.type) {
    ZhihuItemType.answer => '回答',
    ZhihuItemType.article => '文章',
    ZhihuItemType.pin => '想法',
    ZhihuItemType.question => '问题',
    ZhihuItemType.video => '视频',
    _ => '内容',
  };

  void _enterEditing() {
    setState(() {
      _editing = true;
      _selected.clear();
    });
  }

  void _exitEditing() {
    setState(() {
      _editing = false;
      _selected.clear();
    });
  }

  void _toggleItem(ZhihuFeedItem item) {
    setState(() {
      if (!_selected.remove(item.stableKey)) {
        _selected.add(item.stableKey);
      }
    });
  }

  void _toggleSelectAll() {
    setState(() {
      if (_selected.length == _items.length) {
        _selected.clear();
      } else {
        _selected
          ..clear()
          ..addAll(_items.map((e) => e.stableKey));
      }
    });
  }

  /// 批量移除所选内容（只解绑收藏关系，不删知乎原内容）。
  Future<void> _removeSelected() async {
    if (_selected.isEmpty || _mutating) return;
    final targets = _items
        .where((e) => _selected.contains(e.stableKey))
        .toList();
    if (targets.isEmpty) return;
    final ok = await showBifuConfirm(
      context,
      title: '移除 ${targets.length} 条内容？',
      message: '只会从「$_title」取消收藏，不会删除知乎上的原始内容。',
      confirmText: '移除',
      destructive: true,
    );
    if (ok != true || !mounted) return;

    setState(() => _mutating = true);
    final repo = context.read<ZhihuRepo>();
    final removed = <String>{};
    var failed = 0;
    String? firstError;
    for (final item in targets) {
      try {
        await repo.removeFromCollection(
          collectionId: widget.collectionId,
          contentType: item.type,
          contentId: item.id,
        );
        removed.add(item.stableKey);
      } on Object catch (e) {
        failed++;
        firstError ??= cleanError(e);
      }
    }
    if (!mounted) return;
    setState(() {
      _mutating = false;
      _items.removeWhere((e) => removed.contains(e.stableKey));
      _selected.removeAll(removed);
      if (_items.isEmpty) _editing = false;
    });
    if (failed == 0) {
      showBifuToast(context, '已移除 ${removed.length} 条内容');
    } else {
      showBifuToast(
        context,
        '${removed.length} 条已移除，$failed 条失败：${firstError ?? ''}',
        level: BannerLevel.error,
      );
    }
  }

  /// 单条内容的更多操作（打开 / 复制 / 移出收藏夹）。
  Future<void> _showItemMenu(ZhihuFeedItem item) async {
    final choice = await showBifuChoices<String>(
      context,
      title: _titleOf(item),
      actionIcons: true,
      choices: [
        const BifuChoice(value: 'open', label: '打开内容'),
        if (item.url.isNotEmpty)
          const BifuChoice(value: 'copy', label: '复制链接'),
        const BifuChoice(value: 'edit', label: '编辑收藏内容'),
        const BifuChoice(value: 'remove', label: '从收藏夹移除', destructive: true),
      ],
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'open':
        await openFeedItem(context, item, queue: _items, index: _items.indexOf(item));
      case 'copy':
        await Clipboard.setData(ClipboardData(text: item.url));
        if (mounted) showBifuToast(context, '链接已复制');
      case 'edit':
        _enterEditing();
        _toggleItem(item);
      case 'remove':
        setState(() => _selected
          ..clear()
          ..add(item.stableKey));
        await _removeSelected();
    }
  }

  Future<void> _renameCollection() async {
    final name = await showBifuInputDialog(
      context,
      title: '重命名收藏夹',
      initial: _title,
      hint: '收藏夹名称',
      confirmText: '保存',
    );
    if (name == null || name.isEmpty || name == _title || !mounted) return;
    try {
      await context.read<ZhihuRepo>().updateCollection(
        collectionId: widget.collectionId,
        title: name,
      );
      if (!mounted) return;
      setState(() => _title = name);
      showBifuToast(context, '已重命名为「$name」');
    } on Object catch (e) {
      if (mounted) showBifuToast(context, cleanError(e), level: BannerLevel.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return BifuPage(
      title: _editing ? '已选 ${_selected.length} 项' : _title,
      actions: [
        if (_editing)
          TextButton(onPressed: _exitEditing, child: const Text('完成'))
        else ...[
          if (_items.isNotEmpty)
            IconButton(
              onPressed: _enterEditing,
              tooltip: '编辑收藏内容',
              icon: const GlyphIcon(BifuGlyphs.edit, size: 20),
            ),
          IconButton(
            onPressed: _renameCollection,
            tooltip: '重命名收藏夹',
            icon: const GlyphIcon(BifuGlyphs.more, size: 22),
          ),
        ],
      ],
      foot: _editing ? _buildEditFoot(context, scheme) : null,
      body: _loading && _items.isEmpty
          ? const BifuLoading()
          : BifuRefresh(
              topInset: pageTopInset(context),
              onRefresh: () => _load(),
              child: _editing
                  ? _buildEditList(context, scheme)
                  : ListView.builder(
                      scrollCacheExtent: const ScrollCacheExtent.pixels(600),
                      padding: EdgeInsets.only(
                        top: pageTopInset(context),
                        bottom: 32,
                      ),
                      itemCount: _items.length + (_nextUrl != null ? 1 : 0),
                      itemBuilder: (context, i) {
                        if (i >= _items.length) {
                          return Padding(
                            padding: const EdgeInsets.all(16),
                            child: Center(
                              child: TextButton(
                                onPressed: () => _load(more: true),
                                child: const Text('加载更多'),
                              ),
                            ),
                          );
                        }
                        final item = _items[i];
                        return ZhihuFeedCard(
                          key: ValueKey(item.stableKey),
                          item: item,
                          onTap: () => openFeedItem(
                            context,
                            item,
                            queue: _items,
                            index: i,
                          ),
                          onMoreTap: () => _showItemMenu(item),
                          onLongPress: () => _showItemMenu(item),
                        );
                      },
                    ),
            ),
    );
  }

  Widget _buildEditFoot(BuildContext context, ColorScheme scheme) {
    final allSelected = _items.isNotEmpty && _selected.length == _items.length;
    return BifuBlurBar(
      isBottomBar: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
        child: Row(
          children: [
            TextButton(
              onPressed: _items.isEmpty ? null : _toggleSelectAll,
              child: Text(allSelected ? '取消全选' : '全选'),
            ),
            const Spacer(),
            Text(
              '已选 ${_selected.length}',
              style: AppTextStyle.footnote
                  .of(context)
                  .copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(width: 10),
            BifuTapSurface(
              pill: true,
              fill: _selected.isEmpty
                  ? scheme.error.withValues(alpha: 0.35)
                  : scheme.error,
              onPressed: _selected.isEmpty || _mutating ? null : _removeSelected,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 9,
                ),
                child: _mutating
                    ? const ActivityIndicator(size: 15)
                    : Text(
                        '移除',
                        style: AppTextStyle.footnote
                            .of(context, emphasized: true)
                            .copyWith(color: scheme.onError),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEditList(BuildContext context, ColorScheme scheme) {
    return ListView(
      scrollCacheExtent: const ScrollCacheExtent.pixels(600),
      padding: EdgeInsets.only(top: pageTopInset(context), bottom: 120),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
          child: Text(
            '点选要移出「$_title」的内容',
            style: AppTextStyle.footnote
                .of(context)
                .copyWith(color: scheme.onSurfaceVariant),
          ),
        ),
        BifuSettingsGroup(
          children: [
            for (final item in _items)
              _buildEditRow(context, scheme, item),
          ],
        ),
      ],
    );
  }

  Widget _buildEditRow(
    BuildContext context,
    ColorScheme scheme,
    ZhihuFeedItem item,
  ) {
    final selected = _selected.contains(item.stableKey);
    return BifuTapSurface(
      radius: AppCorner.md,
      onPressed: () => _toggleItem(item),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
        child: Row(
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeOutCubic,
              width: 22,
              height: 22,
              decoration: ShapeDecoration(
                color: selected ? scheme.primary : const Color(0x00000000),
                shape: AppShape.full.copyWith(
                  side: BorderSide(
                    color: selected ? scheme.primary : scheme.outlineVariant,
                    width: 1.6,
                  ),
                ),
              ),
              child: selected
                  ? GlyphIcon(Glyphs.check, size: 14, color: scheme.onPrimary)
                  : null,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _titleOf(item),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.subheadline.of(context, emphasized: true),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    joinMeta([
                      _typeLabelOf(item),
                      if (item.author.name.isNotEmpty) item.author.name,
                    ]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.caption1
                        .of(context)
                        .copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 浏览历史页（在线历史 + 本地历史双模式，完整显示作者头像与左对齐排版）。
class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key, this.showBack = true});

  final bool showBack;

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  int _tab = 0; // 0 本地历史 / 1 在线历史
  List<BifuHistoryEntry> _local = [];
  List<ZhihuFeedItem> _online = [];
  String? _onlineNext;
  bool _loading = true;
  bool _barHidden = false;
  String? _onlineError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool more = false}) async {
    if (more && _onlineNext == null) return;
    if (!more) {
      setState(() {
        _loading = true;
        _onlineError = null;
      });
    }
    if (_tab == 0) {
      final list = await context.read<LocalDb>().getLocalHistory();
      if (mounted) {
        setState(() {
          _local = list;
          _loading = false;
        });
      }
    } else {
      if (!context.read<AccountStore>().isLoggedIn) {
        setState(() => _loading = false);
        return;
      }
      try {
        final page = await context.read<ZhihuRepo>().fetchOnlineHistory(
          nextUrl: more ? _onlineNext : null,
        );
        if (mounted) {
          setState(() {
            if (!more) _online = [];
            _online = [..._online, ...page.items];
            _onlineNext = page.isEnd ? null : page.nextUrl;
            _loading = false;
          });
        }
      } on Object catch (e) {
        if (mounted) {
          setState(() {
            _onlineError = cleanError(e);
            _loading = false;
          });
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final topBarHides = context.select<BifuSettings, bool>(
      (s) => s.topBarHidesOnScroll,
    );
    final tabTop = (_barHidden && topBarHides)
        ? MediaQuery.paddingOf(context).top + 8
        : pageTopInset(context);
    final listTop = pageTopInset(context) + BifuSegmentedControl.height + 8;
    final bottomInset = widget.showBack
        ? MediaQuery.paddingOf(context).bottom + 24
        : pageBottomInset(context);
    return BifuPage(
      title: '浏览历史',
      showBack: widget.showBack,
      hidden: _barHidden,
      actions: [
        if (_tab == 0 && _local.isNotEmpty)
          TextButton(
            onPressed: () async {
              final ok = await showBifuConfirm(
                context,
                title: '清空本地浏览历史？',
                destructive: true,
              );
              if (ok == true && context.mounted) {
                await context.read<LocalDb>().clearLocalHistory();
                _load();
              }
            },
            child: const Text('清空'),
          ),
      ],
      body: ChromeScrollListener(
        onHiddenChanged: (h) {
          if (_barHidden != h) setState(() => _barHidden = h);
        },
        child: Stack(
          children: [
            Positioned.fill(
              child: _loading
                  ? const BifuLoading()
                  : _tab == 0
                  ? _local.isEmpty
                        ? const BifuEmpty(
                            title: '暂无本地历史',
                            icon: BifuGlyphs.clock,
                          )
                        : ListView.builder(
                            padding: EdgeInsets.only(
                              top: listTop,
                              bottom: bottomInset,
                            ),
                            itemCount: _local.length,
                            itemBuilder: (context, i) {
                              final e = _local[i];
                              final type = ZhihuItemType.values.firstWhere(
                                (t) => t.name == e.type,
                                orElse: () => ZhihuItemType.answer,
                              );
                              return Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 4,
                                ),
                                child: BifuCard(
                                  onPressed: () => openArticle(
                                    context,
                                    type: type,
                                    id: e.contentId,
                                    initialTitle: e.title,
                                    initialQuestionId: e.questionId,
                                  ),
                                  onLongPress: () async {
                                    await context
                                        .read<LocalDb>()
                                        .removeLocalHistory(e.contentKey);
                                    _load();
                                  },
                                  child: SizedBox(
                                    width: double.infinity,
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          e.title,
                                          style: AppTextStyle.headline
                                              .of(context)
                                              .copyWith(height: 1.35),
                                        ),
                                        const SizedBox(height: 8),
                                        Row(
                                          children: [
                                            Avatar(
                                              url: e.authorAvatar,
                                              size: 22,
                                            ),
                                            const SizedBox(width: 7),
                                            Flexible(
                                              child: Text(
                                                e.authorName.isEmpty
                                                    ? '知乎用户'
                                                    : e.authorName,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: AppTextStyle.footnote
                                                    .of(context)
                                                    .copyWith(
                                                      color: scheme.onSurface,
                                                      fontWeight:
                                                          FontWeightScope
                                                              .resolve(
                                                                context,
                                                                FontWeight.w500,
                                                              ),
                                                    ),
                                              ),
                                            ),
                                            const SizedBox(width: 6),
                                            Text(
                                              '· ${formatZhihuTime(e.visitedAt ~/ 1000)}',
                                              style: AppTextStyle.caption1
                                                  .of(context)
                                                  .copyWith(
                                                    color:
                                                        scheme.onSurfaceVariant,
                                                  ),
                                            ),
                                          ],
                                        ),
                                        if (e.excerpt.isNotEmpty) ...[
                                          const SizedBox(height: 6),
                                          Text(
                                            e.excerpt,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: AppTextStyle.footnote
                                                .of(context)
                                                .copyWith(
                                                  color:
                                                      scheme.onSurfaceVariant,
                                                  height: 1.4,
                                                ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            },
                          )
                  : _onlineError != null && _online.isEmpty
                  ? BifuEmpty(
                      title: '在线历史加载失败',
                      message: _onlineError,
                      icon: BifuGlyphs.clock,
                      action: FilledButton(
                        onPressed: _load,
                        child: const Text('重试'),
                      ),
                    )
                  : _online.isEmpty
                  ? const BifuEmpty(title: '暂无在线历史', icon: BifuGlyphs.clock)
                  : BifuRefresh(
                      topInset: listTop,
                      onRefresh: () => _load(),
                      child: ListView.builder(
                        padding: EdgeInsets.only(
                          top: listTop,
                          bottom: bottomInset,
                        ),
                        itemCount:
                            _online.length + (_onlineNext != null ? 1 : 0),
                        itemBuilder: (context, i) {
                          if (i >= _online.length) {
                            return Padding(
                              padding: const EdgeInsets.all(16),
                              child: Center(
                                child: TextButton(
                                  onPressed: () => _load(more: true),
                                  child: const Text('加载更多历史'),
                                ),
                              ),
                            );
                          }
                          final item = _online[i];
                          return ZhihuFeedCard(
                            item: item,
                            onTap: () => openFeedItem(
                              context,
                              item,
                              queue: _online,
                              index: i,
                            ),
                            onVote: (desired) =>
                                voteFeedItem(context, item, desired, (updated) {
                                  if (mounted && i < _online.length) {
                                    setState(() => _online[i] = updated);
                                  }
                                }),
                            onCommentTap: () => openComments(
                              context,
                              contentType: item.type,
                              contentId: item.id,
                              totalCount: item.commentCount,
                            ),
                          );
                        },
                      ),
                    ),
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
                glass: true,
                onChanged: (v) {
                  setState(() {
                    _tab = v;
                    _barHidden = false;
                  });
                  _load();
                },
                segments: const [
                  (0, '本地历史'),
                  (1, '在线历史'),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 通知中心页（完整适配移动端通知协议：全部消息 + 评论@ / 赞同 / 收藏 / 关注四大分类）。
class NotificationsPage extends StatefulWidget {
  const NotificationsPage({super.key});

  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage> {
  static const _entries = <(String, String)>[
    ('message', '消息'),
    ('comment', '评论'),
    ('like', '赞同'),
    ('favlist_me', '收藏'),
    ('follow', '关注'),
  ];

  String _entry = 'message';
  final List<ZhihuNotificationItem> _items = [];
  String? _nextUrl;
  bool _loading = true;
  bool _barHidden = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh({bool more = false}) async {
    if (!context.read<AccountStore>().isLoggedIn) {
      setState(() => _loading = false);
      return;
    }
    if (more && _nextUrl == null) return;
    if (!more) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final page = await context.read<ZhihuRepo>().fetchNotifications(
        entry: _entry,
        nextUrl: more ? _nextUrl : null,
      );
      if (!mounted) return;
      setState(() {
        if (!more) _items.clear();
        _items.addAll(page.items);
        _nextUrl = page.isEnd ? null : page.nextUrl;
        _loading = false;
      });
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _error = cleanError(e);
          _loading = false;
        });
      }
    }
  }

  Future<void> _markAllRead() async {
    try {
      await context.read<ZhihuRepo>().markNotificationCategoryRead(_entry);
      if (mounted) showBifuToast(context, '已将该分类全部标为已读');
      await _refresh();
    } on Object catch (e) {
      if (mounted) {
        showBifuToast(context, cleanError(e), level: BannerLevel.error);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final loggedIn = context.select<AccountStore, bool>((a) => a.isLoggedIn);
    final topBarHides = context.select<BifuSettings, bool>(
      (s) => s.topBarHidesOnScroll,
    );
    final tabTop = (_barHidden && topBarHides)
        ? MediaQuery.paddingOf(context).top + 8
        : pageTopInset(context);
    final listTop = pageTopInset(context) + BifuSegmentedControl.height + 8;
    return BifuPage(
      title: '消息通知',
      hidden: _barHidden,
      actions: [
        if (loggedIn && _entry != 'message')
          TextButton(onPressed: _markAllRead, child: const Text('全部已读')),
      ],
      body: !loggedIn
          ? BifuEmpty(
              title: '登录后查看消息通知',
              icon: BifuGlyphs.bell,
              action: FilledButton(
                onPressed: () => openLogin(context),
                child: const Text('前往登录'),
              ),
            )
          : ChromeScrollListener(
              onHiddenChanged: (h) {
                if (_barHidden != h) setState(() => _barHidden = h);
              },
              child: Stack(
                children: [
                  Positioned.fill(
                    child: _loading && _items.isEmpty
                        ? const BifuLoading(label: '加载消息通知…')
                        : _error != null && _items.isEmpty
                        ? BifuEmpty(
                            title: '通知加载失败',
                            message: _error,
                            icon: BifuGlyphs.bell,
                            action: FilledButton(
                              onPressed: _refresh,
                              child: const Text('重试'),
                            ),
                          )
                        : BifuRefresh(
                            topInset: listTop,
                            onRefresh: () => _refresh(),
                            child: _items.isEmpty
                                ? ListView(
                                    padding: EdgeInsets.only(top: listTop + 64),
                                    children: const [
                                      BifuEmpty(
                                        title: '暂无通知',
                                        icon: BifuGlyphs.bell,
                                      ),
                                    ],
                                  )
                                : ListView.builder(
                                    scrollCacheExtent:
                                        const ScrollCacheExtent.pixels(600),
                                    padding: EdgeInsets.only(
                                      top: listTop,
                                      bottom:
                                          MediaQuery.paddingOf(context).bottom +
                                          24,
                                    ),
                                    itemCount:
                                        _items.length +
                                        (_nextUrl != null ? 1 : 0),
                                    itemBuilder: (context, i) {
                                      if (i >= _items.length) {
                                        return Padding(
                                          padding: const EdgeInsets.all(16),
                                          child: Center(
                                            child: TextButton(
                                              onPressed: () =>
                                                  _refresh(more: true),
                                              child: const Text('加载更多'),
                                            ),
                                          ),
                                        );
                                      }
                                      final n = _items[i];
                                      final parsedStrTs = int.tryParse(
                                        n.createdStr.trim(),
                                      );
                                      final timeLabel = parsedStrTs != null
                                          ? formatZhihuTime(parsedStrTs)
                                          : n.createdStr.isNotEmpty
                                          ? n.createdStr
                                          : formatZhihuTime(n.createdTime);
                                      final showSource =
                                          n.sourceText.isNotEmpty &&
                                          n.sourceText != n.body &&
                                          n.sourceText != n.title;
                                      return Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 4,
                                        ),
                                        child: BifuCard(
                                          onPressed: n.targetUrl.isNotEmpty
                                              ? () => openZhihuUrl(
                                                  context,
                                                  n.targetUrl,
                                                )
                                              : null,
                                          child: SizedBox(
                                            width: double.infinity,
                                            child: Row(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Avatar(
                                                  url: n.actorAvatar,
                                                  size: 38,
                                                ),
                                                const SizedBox(width: 10),
                                                Expanded(
                                                  child: Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    children: [
                                                      Row(
                                                        children: [
                                                          Expanded(
                                                            child: Text(
                                                              n.title,
                                                              maxLines: 2,
                                                              overflow:
                                                                  TextOverflow
                                                                      .ellipsis,
                                                              style: AppTextStyle
                                                                  .subheadline
                                                                  .of(
                                                                    context,
                                                                    emphasized:
                                                                        true,
                                                                  ),
                                                            ),
                                                          ),
                                                          if (!n.isRead ||
                                                              n.unreadCount > 0)
                                                            Container(
                                                              margin:
                                                                  const EdgeInsets.only(
                                                                    left: 6,
                                                                  ),
                                                              padding:
                                                                  const EdgeInsets.symmetric(
                                                                    horizontal:
                                                                        6,
                                                                    vertical:
                                                                        1.5,
                                                                  ),
                                                              decoration:
                                                                  ShapeDecoration(
                                                                    color: scheme
                                                                        .error,
                                                                    shape: AppShape
                                                                        .full,
                                                                  ),
                                                              child: Text(
                                                                n.unreadCount >
                                                                        0
                                                                    ? '${n.unreadCount}'
                                                                    : '新',
                                                                style: AppTextStyle
                                                                    .caption2
                                                                    .of(context)
                                                                    .copyWith(
                                                                      color: const Color(
                                                                        0xFFFFFFFF,
                                                                      ),
                                                                      fontWeight:
                                                                          FontWeightScope
                                                                              .resolve(
                                                                                context,
                                                                                FontWeight
                                                                                    .w700,
                                                                              ),
                                                                    ),
                                                              ),
                                                            ),
                                                        ],
                                                      ),
                                                      if (n
                                                          .body
                                                          .isNotEmpty) ...[
                                                        const SizedBox(
                                                          height: 4,
                                                        ),
                                                        Text(
                                                          n.body,
                                                          maxLines: 3,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style: AppTextStyle
                                                              .footnote
                                                              .of(context)
                                                              .copyWith(
                                                                color: scheme
                                                                    .onSurfaceVariant,
                                                                height: 1.4,
                                                              ),
                                                        ),
                                                      ],
                                                      if (showSource) ...[
                                                        const SizedBox(
                                                          height: 6,
                                                        ),
                                                        Container(
                                                          width:
                                                              double.infinity,
                                                          padding:
                                                              const EdgeInsets.symmetric(
                                                                horizontal: 9,
                                                                vertical: 6,
                                                              ),
                                                          decoration: ShapeDecoration(
                                                            color: scheme
                                                                .surfaceContainerHighest
                                                                .withValues(
                                                                  alpha: 0.55,
                                                                ),
                                                            shape: AppShape.all(
                                                              context.corner(8),
                                                            ),
                                                          ),
                                                          child: Text(
                                                            n.sourceText,
                                                            maxLines: 2,
                                                            overflow:
                                                                TextOverflow
                                                                    .ellipsis,
                                                            style: AppTextStyle
                                                                .caption1
                                                                .of(context)
                                                                .copyWith(
                                                                  color: scheme
                                                                      .onSurfaceVariant,
                                                                ),
                                                          ),
                                                        ),
                                                      ],
                                                      if (timeLabel
                                                          .isNotEmpty) ...[
                                                        const SizedBox(
                                                          height: 5,
                                                        ),
                                                        Text(
                                                          timeLabel,
                                                          style: AppTextStyle
                                                              .caption2
                                                              .of(context)
                                                              .copyWith(
                                                                color: scheme
                                                                    .onSurfaceVariant,
                                                              ),
                                                        ),
                                                      ],
                                                    ],
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                          ),
                  ),
                  AnimatedPositioned(
                    duration: context.motionDuration(
                      const Duration(milliseconds: 220),
                    ),
                    curve: Curves.easeOutCubic,
                    left: 12,
                    right: 12,
                    top: tabTop,
                    child: BifuSegmentedControl<String>(
                      value: _entry,
                      glass: true,
                      onChanged: (v) {
                        setState(() {
                          _entry = v;
                          _barHidden = false;
                          _nextUrl = null;
                        });
                        _refresh();
                      },
                      segments: _entries,
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

/// 话题详情页。
class TopicPage extends StatefulWidget {
  const TopicPage({super.key, required this.topicId, this.initialName = ''});

  final String topicId;
  final String initialName;

  @override
  State<TopicPage> createState() => _TopicPageState();
}

class _TopicPageState extends State<TopicPage> {
  ZhihuTopicDetail? _topic;
  final List<ZhihuFeedItem> _items = [];
  String? _nextUrl;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool more = false}) async {
    if (more && _nextUrl == null) return;
    if (!more) setState(() => _loading = true);
    try {
      final repo = context.read<ZhihuRepo>();
      final topic = more ? _topic : await repo.fetchTopicDetail(widget.topicId);
      final page = await repo.fetchTopicFeeds(
        widget.topicId,
        nextUrl: more ? _nextUrl : null,
      );
      if (!mounted) return;
      setState(() {
        _topic = topic;
        if (!more) _items.clear();
        _items.addAll(page.items);
        _nextUrl = page.nextUrl;
        _loading = false;
      });
    } on Object catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        showBifuToast(context, '$e', level: BannerLevel.error);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = _topic;
    return BifuPage(
      title: t?.name ?? (widget.initialName.isEmpty ? '话题' : widget.initialName),
      body: _loading && _items.isEmpty
          ? const BifuLoading()
          : BifuRefresh(
              topInset: pageTopInset(context),
              onRefresh: () => _load(),
              child: ListView.builder(
                scrollCacheExtent: const ScrollCacheExtent.pixels(600),
                padding: EdgeInsets.only(
                  top: pageTopInset(context),
                  bottom: 32,
                ),
                itemCount: _items.length + 2,
                itemBuilder: (context, i) {
                  if (i == 0) {
                    if (t == null) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                      child: BifuCard(
                        child: Row(
                          children: [
                            RemoteImage(
                              url: t.avatarUrl,
                              width: 52,
                              height: 52,
                              radius: BorderRadius.circular(12),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    t.name,
                                    style: AppTextStyle.headline.of(context).copyWith(
                                      fontWeight: FontWeightScope.resolve(
                                        context,
                                        FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    '${formatCount(t.followersCount)} 关注 · ${formatCount(t.questionsCount)} 问题',
                                    style: AppTextStyle.caption1
                                        .of(context)
                                        .copyWith(
                                          color: context
                                              .colorScheme
                                              .onSurfaceVariant,
                                        ),
                                  ),
                                  if (t.introduction.isNotEmpty) ...[
                                    const SizedBox(height: 4),
                                    Text(
                                      t.introduction,
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTextStyle.footnote
                                          .of(context)
                                          .copyWith(
                                            color: context
                                                .colorScheme
                                                .onSurfaceVariant,
                                          ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }
                  if (i == _items.length + 1) {
                    if (_nextUrl == null) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.all(16),
                      child: Center(
                        child: TextButton(
                          onPressed: () => _load(more: true),
                          child: const Text('加载更多'),
                        ),
                      ),
                    );
                  }
                  final item = _items[i - 1];
                  return ZhihuFeedCard(
                    item: item,
                    onTap: () =>
                        openFeedItem(context, item, queue: _items, index: i - 1),
                    onMoreTap: () => showFeedCardMenu(context, item),
                  );
                },
              ),
            ),
    );
  }
}
