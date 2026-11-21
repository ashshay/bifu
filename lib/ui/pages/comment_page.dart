import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../core/zhihu_emojis.dart';
import '../../data/account_store.dart';
import '../../data/filter_engine.dart';
import '../../data/models.dart';
import '../../data/repo.dart';
import '../routes.dart';
import '../widgets/comment_tile.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';
import '../widgets/refresh.dart';

/// 评论区页面（一级评论 + 热度/时间排序 + 发送评论/回复）。
class CommentPage extends StatefulWidget {
  const CommentPage({
    super.key,
    required this.contentType,
    required this.contentId,
    this.totalCount = 0,
  });

  final ZhihuItemType contentType;
  final int contentId;
  final int totalCount;

  @override
  State<CommentPage> createState() => _CommentPageState();
}

class _CommentPageState extends State<CommentPage> {
  final _scrollCtrl = ScrollController();
  final _inputCtrl = TextEditingController();
  final List<ZhihuComment> _items = [];
  String _orderBy = 'score'; // score | ts
  String? _nextUrl;
  bool _isEnd = false;
  bool _loading = true;
  bool _loadingMore = false;
  bool _sending = false;
  String? _error;
  int _totals = 0;
  bool _barHidden = false;
  bool _showEmojiPicker = false;
  ZhihuComment? _replyTarget;

  @override
  void initState() {
    super.initState();
    _totals = widget.totalCount;
    _scrollCtrl.addListener(_onScroll);
    _refresh();
    _syncEmojis();
  }

  Future<void> _syncEmojis() async {
    final added = await context.read<ZhihuRepo>().syncOfficialEmojis();
    if (added > 0 && mounted) setState(() {});
  }

  void _insertEmoji(String placeholder) {
    final text = _inputCtrl.text;
    final sel = _inputCtrl.selection;
    final start = sel.isValid && sel.start >= 0 ? sel.start : text.length;
    final end = sel.isValid && sel.end >= 0 ? sel.end : text.length;
    final next = text.replaceRange(start, end, placeholder);
    _inputCtrl.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + placeholder.length),
    );
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    _inputCtrl.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollCtrl.position.pixels >=
        _scrollCtrl.position.maxScrollExtent - 280) {
      _loadMore();
    }
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await context.read<ZhihuRepo>().fetchRootComments(
        contentType: widget.contentType,
        contentId: widget.contentId,
        orderBy: _orderBy,
      );
      if (!mounted) return;
      setState(() {
        _items
          ..clear()
          ..addAll(page.items);
        _nextUrl = page.nextUrl;
        _isEnd = page.isEnd;
        if (page.totals > 0) _totals = page.totals;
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
      final page = await context.read<ZhihuRepo>().fetchRootComments(
        contentType: widget.contentType,
        contentId: widget.contentId,
        orderBy: _orderBy,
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

  Future<void> _toggleLike(int index) async {
    if (!context.read<AccountStore>().isLoggedIn) {
      showBifuToast(context, '请先登录后再点赞评论');
      return;
    }
    final c = _items[index];
    final nextLiked = !c.liked;
    if (nextLiked) HapticFeedback.lightImpact();
    setState(() {
      _items[index] = c.copyWith(
        liked: nextLiked,
        voteCount: (c.voteCount + (nextLiked ? 1 : -1)).clamp(0, 1 << 30),
      );
    });
    try {
      await context.read<ZhihuRepo>().toggleCommentLike(c.id, like: nextLiked);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _items[index] = c);
      showBifuToast(context, '$e', level: BannerLevel.error);
    }
  }

  Future<void> _sendComment() async {
    final text = _inputCtrl.text.trim();
    if (text.isEmpty || _sending) return;
    if (!context.read<AccountStore>().isLoggedIn) {
      showBifuToast(context, '请先登录后发表评论');
      return;
    }
    setState(() => _sending = true);
    try {
      final created = await context.read<ZhihuRepo>().postComment(
        contentType: widget.contentType,
        contentId: widget.contentId,
        content: text,
        replyCommentId: _replyTarget?.id,
      );
      if (!mounted) return;
      _inputCtrl.clear();
      setState(() {
        _replyTarget = null;
        _showEmojiPicker = false;
        _items.insert(0, created);
        _totals++;
      });
      showBifuToast(context, '评论已发送');
    } on Object catch (e) {
      if (mounted) showBifuToast(context, '$e', level: BannerLevel.error);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final accountName = context.watch<AccountStore>().session.displayName;

    return BifuPage(
      title: _totals > 0 ? '评论 ($_totals)' : '评论',
      hidden: _barHidden,
      actions: [
        TextButton(
          onPressed: () {
            setState(() => _orderBy = _orderBy == 'score' ? 'ts' : 'score');
            _refresh();
          },
          child: Text(_orderBy == 'score' ? '按热度' : '按时间'),
        ),
      ],
      body: Column(
        children: [
          Expanded(
            child: _loading && _items.isEmpty
                ? const BifuLoading(label: '加载评论中…')
                : _error != null && _items.isEmpty
                ? BifuEmpty(
                    title: '评论加载失败',
                    message: _error,
                    icon: BifuGlyphs.comment,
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
                      child: _items.isEmpty
                        ? ListView(
                            padding: EdgeInsets.only(
                              top: pageTopInset(context) + 60,
                            ),
                            children: const [
                              BifuEmpty(
                                title: '暂无评论',
                                message: '来做第一个发表看法的人吧',
                                icon: BifuGlyphs.comment,
                              ),
                            ],
                          )
                        : ListView.separated(
                            controller: _scrollCtrl,
                            padding: EdgeInsets.only(
                              top: pageTopInset(context),
                              bottom: 24,
                            ),
                            itemCount: _items.length + (_loadingMore ? 1 : 0),
                            separatorBuilder: (_, _) => Padding(
                              padding: const EdgeInsets.only(left: 56),
                              child: Container(
                                height: 0.5,
                                color: scheme.outlineVariant.withValues(
                                  alpha: 0.45,
                                ),
                              ),
                            ),
                            itemBuilder: (context, i) {
                              if (i >= _items.length) {
                                return const Padding(
                                  padding: EdgeInsets.all(16),
                                  child: Center(
                                    child: ActivityIndicator(size: 18),
                                  ),
                                );
                              }
                              final c = _items[i];
                              return CommentTile(
                                comment: c,
                                onLike: () => _toggleLike(i),
                                onReply: () => setState(() => _replyTarget = c),
                                onAuthorTap: () {
                                  if (c.author.tokenOrId.isNotEmpty) {
                                    openPeople(
                                      context,
                                      tokenOrId: c.author.tokenOrId,
                                      initialName: c.author.name,
                                    );
                                  }
                                },
                                onOpenChildren: () => openChildComments(
                                  context,
                                  rootComment: c,
                                  contentType: widget.contentType,
                                  contentId: widget.contentId,
                                ),
                                onImageTap: (urls, idx) =>
                                    openImageViewer(context, urls, idx),
                              );
                            },
                          ),
                  ),
                ),
          ),
          Container(
            padding: EdgeInsets.fromLTRB(12, 8, 12, bottomInset + 8),
            decoration: BoxDecoration(
              color: SurfaceLevel.page.colorOf(scheme),
              border: Border(
                top: BorderSide(
                  color: scheme.outlineVariant.withValues(alpha: 0.4),
                  width: 0.5,
                ),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_replyTarget != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '回复 ${_replyTarget!.author.name}',
                            style: AppTextStyle.caption1
                                .of(context)
                                .copyWith(color: scheme.primary),
                          ),
                        ),
                        GestureDetector(
                          onTap: () => setState(() => _replyTarget = null),
                          child: const GlyphIcon(Glyphs.close, size: 15),
                        ),
                      ],
                    ),
                  ),
                Row(
                  children: [
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => setState(
                        () => _showEmojiPicker = !_showEmojiPicker,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Image.asset(
                          kBundledZhihuEmojis['[微笑]']!,
                          width: 24,
                          height: 24,
                        ),
                      ),
                    ),
                    Expanded(
                      child: TextField(
                        controller: _inputCtrl,
                        decoration: InputDecoration(
                          hintText: '以「$accountName」发表评论…',
                        ),
                        onSubmitted: (_) => _sendComment(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      onPressed: _sending ? null : _sendComment,
                      tooltip: '发送',
                      icon: _sending
                          ? const ActivityIndicator(size: 16)
                          : GlyphIcon(
                              BifuGlyphs.send,
                              size: 20,
                              color: scheme.primary,
                            ),
                    ),
                  ],
                ),
                if (_showEmojiPicker) ...[
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 164,
                    child: GridView.builder(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 7,
                            mainAxisSpacing: 6,
                            crossAxisSpacing: 6,
                          ),
                      itemCount: ZhihuEmojiCache.instance.allPlaceholders.length,
                      itemBuilder: (context, idx) {
                        final placeholder =
                            ZhihuEmojiCache.instance.allPlaceholders[idx];
                        final resolved = ZhihuEmojiCache.instance.resolve(
                          placeholder,
                        );
                        return GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _insertEmoji(placeholder),
                          child: Center(
                            child: resolved.assetPath != null
                                ? Image.asset(
                                    resolved.assetPath!,
                                    width: 28,
                                    height: 28,
                                    fit: BoxFit.contain,
                                  )
                                : Image.file(
                                    File(resolved.filePath!),
                                    width: 28,
                                    height: 28,
                                    fit: BoxFit.contain,
                                  ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 楼中楼子评论页。
class ChildCommentPage extends StatefulWidget {
  const ChildCommentPage({
    super.key,
    required this.rootComment,
    required this.contentType,
    required this.contentId,
  });

  final ZhihuComment rootComment;
  final ZhihuItemType contentType;
  final int contentId;

  @override
  State<ChildCommentPage> createState() => _ChildCommentPageState();
}

class _ChildCommentPageState extends State<ChildCommentPage> {
  final List<ZhihuComment> _children = [];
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
      final page = await context.read<ZhihuRepo>().fetchChildComments(
        rootCommentId: widget.rootComment.id,
        nextUrl: more ? _nextUrl : null,
      );
      if (!mounted) return;
      setState(() {
        if (!more) _children.clear();
        _children.addAll(page.items);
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
    return BifuPage(
      title: '评论详情',
      body: ListView(
        padding: EdgeInsets.only(top: pageTopInset(context), bottom: 32),
        children: [
          CommentTile(
            comment: widget.rootComment,
            onLike: () {},
            onReply: () {},
            onAuthorTap: () {
              if (widget.rootComment.author.tokenOrId.isNotEmpty) {
                openPeople(
                  context,
                  tokenOrId: widget.rootComment.author.tokenOrId,
                  initialName: widget.rootComment.author.name,
                );
              }
            },
            onImageTap: (urls, idx) => openImageViewer(context, urls, idx),
          ),
          const BifuSectionTitle('全部回复'),
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(24),
              child: BifuLoading(),
            )
          else
            for (final c in _children)
              CommentTile(
                comment: c,
                onLike: () async {
                  try {
                    await context.read<ZhihuRepo>().toggleCommentLike(
                      c.id,
                      like: !c.liked,
                    );
                    await _load();
                  } on Object catch (e) {
                    if (context.mounted) {
                      showBifuToast(context, '$e', level: BannerLevel.error);
                    }
                  }
                },
                onReply: () async {
                  final text = await showBifuInputDialog(
                    context,
                    title: '回复 ${c.author.name}',
                    hint: '输入回复内容…',
                    multiline: true,
                    confirmText: '发送',
                  );
                  if (text == null || text.isEmpty || !context.mounted) return;
                  try {
                    await context.read<ZhihuRepo>().postComment(
                      contentType: widget.contentType,
                      contentId: widget.contentId,
                      content: text,
                      replyCommentId: c.id,
                    );
                    if (context.mounted) showBifuToast(context, '回复成功');
                    await _load();
                  } on Object catch (e) {
                    if (context.mounted) {
                      showBifuToast(context, '$e', level: BannerLevel.error);
                    }
                  }
                },
                onAuthorTap: () {
                  if (c.author.tokenOrId.isNotEmpty) {
                    openPeople(
                      context,
                      tokenOrId: c.author.tokenOrId,
                      initialName: c.author.name,
                    );
                  }
                },
                onImageTap: (urls, idx) => openImageViewer(context, urls, idx),
              ),
          if (_nextUrl != null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Center(
                child: TextButton(
                  onPressed: () => _load(more: true),
                  child: const Text('加载更多回复'),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 快捷屏蔽评论作者扩展入口（保留供后续弹窗复用）。
Future<void> blockCommentAuthor(
  BuildContext context,
  ZhihuComment comment,
) async {
  await context.read<FilterEngine>().blockUser(
    comment.author.id,
    comment.author.name,
  );
  if (context.mounted) showBifuToast(context, '已屏蔽用户「${comment.author.name}」');
}
