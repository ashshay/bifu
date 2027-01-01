import 'dart:io';

import 'package:bifu/data/account_store.dart';
import 'package:bifu/data/client.dart';
import 'package:bifu/data/filter_engine.dart';
import 'package:bifu/data/local_db.dart';
import 'package:bifu/data/models.dart';
import 'package:bifu/data/repo.dart';
import 'package:bifu/data/settings.dart';
import 'package:bifu/ui/localizations.dart';
import 'package:bifu/ui/pages/comment_page.dart';
import 'package:bifu/ui/pages/settings_comment_page.dart';
import 'package:bifu/ui/theme.dart';
import 'package:bifu/ui/widgets/threaded_comment.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeRepo extends ZhihuRepo {
  _FakeRepo({
    required super.client,
    required super.accounts,
    required super.settings,
    required super.db,
    required super.filter,
    required this.pages,
    this.onPostComment,
  });

  final List<ZhihuPageResult<ZhihuComment>> pages;
  final List<({String orderBy, String? nextUrl})> calls = [];
  final ZhihuComment Function(String content, String? replyCommentId)?
  onPostComment;

  @override
  Future<int> syncOfficialEmojis() async => 0;

  @override
  Future<ZhihuPageResult<ZhihuComment>> fetchChildComments({
    required String rootCommentId,
    String orderBy = 'score',
    String? nextUrl,
    bool applyBlockFilter = true,
  }) async {
    calls.add((orderBy: orderBy, nextUrl: nextUrl));
    if (pages.isEmpty) {
      return const ZhihuPageResult(items: [], isEnd: true);
    }
    if (nextUrl == null) return pages.first;
    final idx = int.tryParse(nextUrl.replaceFirst('p:', '')) ?? -1;
    if (idx < 0 || idx >= pages.length) {
      return const ZhihuPageResult(items: [], isEnd: true);
    }
    return pages[idx];
  }

  @override
  Future<ZhihuComment> postComment({
    required ZhihuItemType contentType,
    required int contentId,
    required String content,
    String? replyCommentId,
    ZhihuSegmentTarget? segment,
  }) async {
    if (onPostComment != null) {
      return onPostComment!(content, replyCommentId);
    }
    return ZhihuComment(
      id: 'new-reply',
      contentHtml: content,
      plainText: content,
      author: const ZhihuAuthor(id: 'me', name: '我'),
      createdTime: 999999,
    );
  }
}

Future<
  ({
    BifuSettings settings,
    LocalDb db,
    FilterEngine filter,
    AccountStore accounts,
    ZhihuHttpClient client,
  })
>
_env([Map<String, Object> initialPrefs = const {}]) async {
  SharedPreferences.setMockInitialValues(initialPrefs);
  final prefs = await SharedPreferences.getInstance();
  final settings = BifuSettings(prefs);
  final db = LocalDb.inMemory();
  final filter = FilterEngine(db, settings);
  await filter.init();
  final dir = Directory.systemTemp.createTempSync('bifu_threaded_test_');
  addTearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  final accounts = AccountStore(File('${dir.path}/accounts.json'));
  final client = ZhihuHttpClient(accounts);
  addTearDown(client.close);
  return (
    settings: settings,
    db: db,
    filter: filter,
    accounts: accounts,
    client: client,
  );
}

Widget _wrap({
  required BifuSettings settings,
  required LocalDb db,
  required FilterEngine filter,
  required AccountStore accounts,
  required ZhihuRepo repo,
  required Widget home,
}) {
  return MultiProvider(
    providers: [
      Provider<LocalDb>.value(value: db),
      Provider<ZhihuRepo>.value(value: repo),
      ChangeNotifierProvider<BifuSettings>.value(value: settings),
      ChangeNotifierProvider<AccountStore>.value(value: accounts),
      ChangeNotifierProvider<FilterEngine>.value(value: filter),
    ],
    child: Consumer<BifuSettings>(
      builder: (context, s, _) => PrismApp(
        theme: bifuTheme(brightness: Brightness.light, accentArgb: 0),
        localizationsDelegates: BifuUiLocalizations.delegates,
        supportedLocales: const [Locale('zh', 'CN')],
        locale: const Locale('zh', 'CN'),
        builder: (context, inner) => ViewScope(
          size: MediaQuery.sizeOf(context),
          isMobile: true,
          child: inner ?? const SizedBox.shrink(),
        ),
        home: home,
      ),
    ),
  );
}

const _lz = ZhihuAuthor(id: 'lz', name: '楼主');
const _u1 = ZhihuAuthor(id: 'u1', name: '甲');
const _u2 = ZhihuAuthor(id: 'u2', name: '乙');

void main() {
  testWidgets('多轨竖线折叠上层分支、点击本体折叠自身与展开恢复', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final env = await _env();
    final repo = _FakeRepo(
      client: env.client,
      accounts: env.accounts,
      settings: env.settings,
      db: env.db,
      filter: env.filter,
      pages: const [
        ZhihuPageResult(
          isEnd: true,
          items: [
            ZhihuComment(
              id: 'r1',
              contentHtml: '第一条分支',
              plainText: '第一条分支',
              author: _u1,
              createdTime: 10,
            ),
            ZhihuComment(
              id: 'r1-1',
              contentHtml: '第二层回复',
              plainText: '第二层回复',
              author: _u2,
              replyCommentId: 'r1',
              replyToAuthor: _u1,
              createdTime: 20,
            ),
            ZhihuComment(
              id: 'r1-1-1',
              contentHtml: '第三层回复',
              plainText: '第三层回复',
              author: _lz,
              replyCommentId: 'r1-1',
              replyToAuthor: _u2,
              createdTime: 30,
            ),
          ],
        ),
      ],
    );

    await tester.pumpWidget(
      _wrap(
        settings: env.settings,
        db: env.db,
        filter: env.filter,
        accounts: env.accounts,
        repo: repo,
        home: const ChildCommentPage(
          rootComment: ZhihuComment(
            id: 'root',
            contentHtml: '主评',
            plainText: '主评',
            author: _lz,
            childCount: 3,
          ),
          contentType: ZhihuItemType.answer,
          contentId: 101,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('第一条分支'), findsOneWidget);
    expect(find.text('第二层回复'), findsOneWidget);
    expect(find.text('第三层回复'), findsOneWidget);

    // 点击第三层左侧属于 r1 的第 0 列祖先竖线 → 整棵 r1 分支折叠并显示 +2 徽标。
    await tester.tap(find.byKey(const ValueKey('thread-rail-r1-col-0')).last);
    await tester.pumpAndSettle();
    expect(find.text('第二层回复'), findsNothing);
    expect(find.text('第三层回复'), findsNothing);
    expect(find.text('+2'), findsOneWidget);

    // 点击折叠行展开。
    await tester.tap(find.text('+2'));
    await tester.pumpAndSettle();
    expect(find.text('第二层回复'), findsOneWidget);
    expect(find.text('第三层回复'), findsOneWidget);

    // 点击第二层本体折叠自身。
    await tester.tap(find.text('第二层回复'));
    await tester.pumpAndSettle();
    expect(find.text('第三层回复'), findsNothing);
    expect(find.text('+1'), findsOneWidget);
  });

  testWidgets('超过 5 层收为继续查看此对话，点击钻取全宽展开并返回退栈；平板 7 层不提前截断', (tester) async {
    final chain = [
      for (var d = 0; d <= 6; d++)
        ZhihuComment(
          id: 'd$d',
          contentHtml: '深度 $d 的对话',
          plainText: '深度 $d 的对话',
          author: d.isEven ? _u1 : _u2,
          replyCommentId: d == 0 ? '' : 'd${d - 1}',
          replyToAuthor: d == 0 ? _lz : (d.isEven ? _u2 : _u1),
          createdTime: (d + 1) * 10,
        ),
    ];

    final env = await _env();
    final repo = _FakeRepo(
      client: env.client,
      accounts: env.accounts,
      settings: env.settings,
      db: env.db,
      filter: env.filter,
      pages: [ZhihuPageResult(isEnd: true, items: chain)],
    );

    // 手机宽度（412 < 520）：超过 5 层出现「继续查看此对话」
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _wrap(
        settings: env.settings,
        db: env.db,
        filter: env.filter,
        accounts: env.accounts,
        repo: repo,
        home: const ChildCommentPage(
          rootComment: ZhihuComment(
            id: 'root',
            contentHtml: '主评',
            plainText: '主评',
            author: _lz,
            childCount: 7,
          ),
          contentType: ZhihuItemType.answer,
          contentId: 202,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('深度 4 的对话'), findsOneWidget);
    expect(find.text('深度 5 的对话'), findsNothing);
    expect(find.text('继续查看此对话 (2 条) ›'), findsOneWidget);

    await tester.tap(find.text('继续查看此对话 (2 条) ›'));
    await tester.pumpAndSettle();
    expect(find.text('← 返回上一层'), findsOneWidget);
    expect(find.text('深度 5 的对话'), findsOneWidget);
    expect(find.text('深度 6 的对话'), findsOneWidget);

    await tester.tap(find.text('← 返回上一层'));
    await tester.pumpAndSettle();
    expect(find.text('← 返回上一层'), findsNothing);
    expect(find.text('继续查看此对话 (2 条) ›'), findsOneWidget);

    // 平板宽容器（600 >= 520）：深度 0..6 全部直接可见，无截断。
    tester.view.physicalSize = const Size(600, 1200);
    await tester.pumpAndSettle();
    expect(find.textContaining('继续查看此对话'), findsNothing);
    expect(find.text('深度 6 的对话'), findsOneWidget);
  });

  testWidgets('分级自动拉齐：超过 100 条停在 100 条并展示手动加载更多；顶栏支持排序切换', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    List<ZhihuComment> makePage(int pageIdx) => [
      for (var i = 0; i < 20; i++)
        ZhihuComment(
          id: 'p${pageIdx}_$i',
          contentHtml: '回复 ${pageIdx * 20 + i}',
          plainText: '回复 ${pageIdx * 20 + i}',
          author: _u1,
          createdTime: 1000 + pageIdx * 20 + i,
        ),
    ];

    final env = await _env();
    final repo = _FakeRepo(
      client: env.client,
      accounts: env.accounts,
      settings: env.settings,
      db: env.db,
      filter: env.filter,
      pages: [
        for (var p = 0; p < 6; p++)
          ZhihuPageResult(
            items: makePage(p),
            nextUrl: p < 5 ? 'p:${p + 1}' : null,
            isEnd: p == 5,
          ),
      ],
    );

    await tester.pumpWidget(
      _wrap(
        settings: env.settings,
        db: env.db,
        filter: env.filter,
        accounts: env.accounts,
        repo: repo,
        home: const ChildCommentPage(
          rootComment: ZhihuComment(
            id: 'root',
            contentHtml: '主评',
            plainText: '主评',
            author: _lz,
            childCount: 120,
          ),
          contentType: ZhihuItemType.answer,
          contentId: 303,
        ),
      ),
    );
    // 等待自动节流拉完前 5 页（100 条）。
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();

    // 共拉了 5 页停在 100 条，不会自动拉第 6 页。
    expect(repo.calls.length, 5);
    expect(repo.calls.first.orderBy, 'score');

    // 切排序到「时间」后带 orderBy=ts 重新请求。
    await tester.tap(find.text('时间'));
    for (var i = 0; i < 2; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(repo.calls.last.orderBy, 'ts');
    expect(env.settings.commentSortDefault, 'ts');

    // 清理未完成的延迟定时器以免 testWidgets 报 pending timer。
    await tester.tap(find.byKey(const ValueKey('toggle-threaded-comments')));
    await tester.pumpAndSettle();
  });

  testWidgets('设置页「评论区样式」支持切换卡片/融合与线程式/平铺并实时预览', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final env = await _env();
    final repo = _FakeRepo(
      client: env.client,
      accounts: env.accounts,
      settings: env.settings,
      db: env.db,
      filter: env.filter,
      pages: const [],
    );

    await tester.pumpWidget(
      _wrap(
        settings: env.settings,
        db: env.db,
        filter: env.filter,
        accounts: env.accounts,
        repo: repo,
        home: const SettingsCommentPage(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('楼中楼排布'), findsOneWidget);
    expect(find.text('线程式'), findsOneWidget);
    expect(find.text('平铺'), findsOneWidget);
    expect(find.text('卡片 · 线程楼中楼'), findsOneWidget);
    expect(find.byType(ThreadedCommentTile), findsWidgets);

    await tester.tap(find.text('平铺'));
    await tester.pumpAndSettle();
    expect(env.settings.commentThreaded, isFalse);
    expect(find.text('卡片 · 平铺楼中楼'), findsOneWidget);

    await tester.tap(find.text('融合'));
    await tester.pumpAndSettle();
    expect(env.settings.commentStyle, CommentStyle.merged);
    expect(find.text('融合 · 平铺楼中楼'), findsOneWidget);
  });

  testWidgets('底部回复按钮发送新回复时原地插回父节点下方并自动展开父节点', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final env = await _env();
    await tester.runAsync(
      () => env.accounts.upsertAndActivate(
        const ZhihuAccountSession(
          login: true,
          username: 'me',
          cookies: {'z_c0': 'test'},
          profile: ZhihuAccountProfile(id: 'me', name: '我', urlToken: 'me'),
        ),
      ),
    );

    final repo = _FakeRepo(
      client: env.client,
      accounts: env.accounts,
      settings: env.settings,
      db: env.db,
      filter: env.filter,
      onPostComment: (content, replyId) => ZhihuComment(
        id: 'new-1',
        contentHtml: content,
        plainText: content,
        author: const ZhihuAuthor(id: 'me', name: '我'),
        // 故意不回填 replyCommentId，验证本地兜底原地插入。
        createdTime: 50,
      ),
      pages: const [
        ZhihuPageResult(
          isEnd: true,
          items: [
            ZhihuComment(
              id: 'a1',
              contentHtml: '第一分支',
              plainText: '第一分支',
              author: _u1,
              createdTime: 10,
            ),
            ZhihuComment(
              id: 'a2',
              contentHtml: '第二分支',
              plainText: '第二分支',
              author: _u2,
              createdTime: 20,
            ),
          ],
        ),
      ],
    );

    await tester.pumpWidget(
      _wrap(
        settings: env.settings,
        db: env.db,
        filter: env.filter,
        accounts: env.accounts,
        repo: repo,
        home: const ChildCommentPage(
          rootComment: ZhihuComment(
            id: 'root',
            contentHtml: '主评',
            plainText: '主评',
            author: _lz,
            childCount: 2,
          ),
          contentType: ZhihuItemType.answer,
          contentId: 404,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 点第一分支的「回复」按钮 → 输入并发送。
    await tester.tap(find.text('回复').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '插到第一分支下面');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pumpAndSettle();

    expect(find.text('插到第一分支下面'), findsOneWidget);
    final newTile = tester.widget<ThreadedCommentTile>(
      find.byKey(const ValueKey('threaded-comment-new-1')),
    );
    expect(newTile.item.depth, 1);
    expect(newTile.item.ancestorIds, ['a1']);
  });

  testWidgets('线程式列表滚到底部时最后一条回复不被底部回复框遮挡', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final env = await _env();
    final repo = _FakeRepo(
      client: env.client,
      accounts: env.accounts,
      settings: env.settings,
      db: env.db,
      filter: env.filter,
      pages: [
        ZhihuPageResult(
          isEnd: true,
          items: [
            for (var i = 0; i < 24; i++)
              ZhihuComment(
                id: 'scroll-$i',
                contentHtml: '滚动测试回复 $i',
                plainText: '滚动测试回复 $i',
                author: _u1,
                createdTime: 100 + i,
              ),
          ],
        ),
      ],
    );

    await tester.pumpWidget(
      _wrap(
        settings: env.settings,
        db: env.db,
        filter: env.filter,
        accounts: env.accounts,
        repo: repo,
        home: const ChildCommentPage(
          rootComment: ZhihuComment(
            id: 'root',
            contentHtml: '主评',
            plainText: '主评',
            author: _lz,
            childCount: 24,
          ),
          contentType: ZhihuItemType.answer,
          contentId: 505,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -10000));
    await tester.pumpAndSettle();

    final lastTile = find.byType(ThreadedCommentTile).last;
    final composer = find.byKey(const ValueKey('child-comment-composer'));
    expect(lastTile, findsOneWidget);
    expect(composer, findsOneWidget);
    expect(
      tester.getBottomLeft(lastTile).dy,
      lessThanOrEqualTo(tester.getTopLeft(composer).dy),
      reason: '线程式列表底部必须按固定回复框高度预留空间',
    );
  });
}
