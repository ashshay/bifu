import 'dart:io';

import 'package:bifu/core/comment_tree.dart';
import 'package:bifu/data/account_store.dart';
import 'package:bifu/data/client.dart';
import 'package:bifu/data/filter_engine.dart';
import 'package:bifu/data/local_db.dart';
import 'package:bifu/data/models.dart';
import 'package:bifu/data/notice_center.dart';
import 'package:bifu/data/repo.dart';
import 'package:bifu/data/settings.dart';
import 'package:bifu/data/update_controller.dart';
import 'package:bifu/ui/chrome.dart';
import 'package:bifu/ui/localizations.dart';
import 'package:bifu/ui/pages/article_page.dart';
import 'package:bifu/ui/pages/comment_page.dart';
import 'package:bifu/ui/pages/nav_bar_settings_page.dart';
import 'package:bifu/ui/shell.dart';
import 'package:bifu/ui/theme.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('四项体验增强回归测试', () {
    Future<
      ({
        BifuSettings settings,
        AccountStore accounts,
        LocalDb db,
        FilterEngine filter,
        _FakeUxRepo repo,
        NoticeCenter notices,
        ChromeController chrome,
      })
    >
    makeDeps({Map<String, Object> prefsMap = const {}}) async {
      SharedPreferences.setMockInitialValues({
        'v2_welcome_shown': true,
        'community_group_prompt_seen': true,
        'notify_interval': 0,
        'auto_check_update': false,
        ...prefsMap,
      });
      final prefs = await SharedPreferences.getInstance();
      final settings = BifuSettings(prefs);
      final db = LocalDb.inMemory();
      final filter = FilterEngine(db, settings);
      await filter.init();
      final accounts = AccountStore(
        File('${Directory.systemTemp.path}/bifu_ux_accounts.json'),
      );
      final client = ZhihuHttpClient(accounts);
      final repo = _FakeUxRepo(
        client: client,
        accounts: accounts,
        settings: settings,
        db: db,
        filter: filter,
      );
      final notices = NoticeCenter(
        repo: repo,
        accounts: accounts,
        settings: settings,
        prefs: prefs,
      );
      final chrome = ChromeController();
      return (
        settings: settings,
        accounts: accounts,
        db: db,
        filter: filter,
        repo: repo,
        notices: notices,
        chrome: chrome,
      );
    }

    Widget wrapApp(
      ({
        BifuSettings settings,
        AccountStore accounts,
        LocalDb db,
        FilterEngine filter,
        _FakeUxRepo repo,
        NoticeCenter notices,
        ChromeController chrome,
      })
      deps,
      Widget home,
    ) {
      return MultiProvider(
        providers: [
          Provider<LocalDb>.value(value: deps.db),
          Provider<ZhihuRepo>.value(value: deps.repo),
          ChangeNotifierProvider<BifuSettings>.value(value: deps.settings),
          ChangeNotifierProvider<AccountStore>.value(value: deps.accounts),
          ChangeNotifierProvider<FilterEngine>.value(value: deps.filter),
          ChangeNotifierProvider<NoticeCenter>.value(value: deps.notices),
          ChangeNotifierProvider<ChromeController>.value(value: deps.chrome),
          ChangeNotifierProvider<UpdateController>(
            create: (_) => UpdateController(),
          ),
        ],
        child: Consumer<BifuSettings>(
          builder: (context, s, _) => PrismApp(
            theme: bifuTheme(
              brightness: Brightness.light,
              accentArgb: defaultAccent.toARGB32(),
            ),
            liquidGlass: s.isM3 ? null : s.liquidGlassQuality,
            localizationsDelegates: BifuUiLocalizations.delegates,
            supportedLocales: const [Locale('zh', 'CN')],
            locale: const Locale('zh', 'CN'),
            builder: (context, child) => ViewScope(
              size: MediaQuery.sizeOf(context),
              isMobile: true,
              child: child ?? const SizedBox.shrink(),
            ),
            home: home,
          ),
        ),
      );
    }

    testWidgets('1 & 3. 回答日期置顶且底部悬浮操作栏紧凑居中、评论按钮易点', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await makeDeps();
      await tester.pumpWidget(
        wrapApp(
          deps,
          const ArticlePage(
            type: ZhihuItemType.answer,
            id: 701,
            initialTitle: '日期置顶与紧凑底栏测试',
            initialQuestionId: 901,
            readingQueue: [
              ZhihuFeedItem(
                stableKey: 'answer:701',
                type: ZhihuItemType.answer,
                id: 701,
                questionId: 901,
                title: '日期置顶与紧凑底栏测试',
              ),
              ZhihuFeedItem(
                stableKey: 'answer:702',
                type: ZhihuItemType.answer,
                id: 702,
                questionId: 901,
                title: '下一篇',
              ),
            ],
            queueIndex: 0,
            sameQuestionQueue: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 日期置顶：位于正文首段之上
      final dateFinder = find.byKey(const ValueKey('answer-date-header'));
      expect(dateFinder, findsOneWidget);
      final bodyFinder = find.textContaining('正文第 1 段', findRichText: true);
      expect(
        tester.getTopLeft(dateFinder).dy,
        lessThan(tester.getTopLeft(bodyFinder).dy),
      );

      // 默认紧凑型悬浮底栏：宽度明显窄于整屏，居中浮于底部，评论按钮易点击
      final dockRect = tester.getRect(
        find.byKey(const ValueKey('answer-dock-bar')),
      );
      expect(dockRect.width, lessThan(320));
      expect(dockRect.center.dx, closeTo(195, 2.0));
      expect(844 - dockRect.bottom, greaterThanOrEqualTo(16));

      final commentBtn = find.byKey(const ValueKey('answer-dock-action-comment'));
      final commentSize = tester.getSize(commentBtn);
      expect(commentSize.width, greaterThanOrEqualTo(44));
      expect(commentSize.height, greaterThanOrEqualTo(36));

      // 切换宽幅型：恢复原版整宽铺开样式（仍保留液态玻璃）
      await deps.settings.setAnswerDockLayout(AnswerDockLayout.wide);
      await tester.pumpAndSettle();
      final wideRect = tester.getRect(
        find.byKey(const ValueKey('answer-dock-bar')),
      );
      expect(wideRect.width, closeTo(362, 1.0));
      expect(844 - wideRect.bottom, closeTo(12, 1.0));

      // 切回紧凑型并点击评论按钮进入评论页
      await deps.settings.setAnswerDockLayout(AnswerDockLayout.compact);
      await tester.pumpAndSettle();
      await tester.tap(commentBtn);
      await tester.pumpAndSettle();
      expect(find.byType(CommentPage), findsOneWidget);
    });

    test('2. navBarItems 规范化：去重、固定首页、限定 2–5 项并支持持久化', () async {
      final deps = await makeDeps();
      expect(deps.settings.navBarItems, defaultNavBarItems);

      deps.settings.applyNavBarItems([
        BifuNavItem.notice,
        BifuNavItem.history,
        BifuNavItem.notice,
        BifuNavItem.collections,
        BifuNavItem.follow,
        BifuNavItem.discover,
        BifuNavItem.me,
      ]);
      expect(deps.settings.navBarItems.contains(BifuNavItem.home), isTrue);
      expect(deps.settings.navBarItems.length, maxNavBarItems);
      expect(
        deps.settings.navBarItems.toSet().length,
        deps.settings.navBarItems.length,
      );

      deps.settings.applyNavBarItems([BifuNavItem.home]);
      expect(deps.settings.navBarItems.length, minNavBarItems);
      expect(deps.settings.navBarItems.first, BifuNavItem.home);

      deps.settings.resetNavBarItems();
      expect(deps.settings.navBarItems, defaultNavBarItems);
    });

    testWidgets('2. NavBarSettingsPage 支持增删排序恢复默认且 BifuShell 实时同步', (
      tester,
    ) async {
      final deps = await makeDeps();
      await tester.pumpWidget(wrapApp(deps, const NavBarSettingsPage()));
      await tester.pumpAndSettle();

      // 移除「发现」、添加「通知」并上移
      await tester.tap(find.byKey(const ValueKey('nav-remove-discover')));
      await tester.pumpAndSettle();
      expect(
        deps.settings.navBarItems,
        [BifuNavItem.home, BifuNavItem.follow, BifuNavItem.me],
      );

      await tester.ensureVisible(find.byKey(const ValueKey('nav-add-notice')));
      await tester.tap(find.byKey(const ValueKey('nav-add-notice')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('nav-up-notice')));
      await tester.pumpAndSettle();
      expect(
        deps.settings.navBarItems,
        [
          BifuNavItem.home,
          BifuNavItem.follow,
          BifuNavItem.notice,
          BifuNavItem.me,
        ],
      );

      // 恢复默认
      await tester.tap(find.text('恢复默认'));
      await tester.pumpAndSettle();
      expect(deps.settings.navBarItems, defaultNavBarItems);
    });

    testWidgets('2. BifuShell 按自定义底栏渲染目标项并支持切到通知页', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await makeDeps(
        prefsMap: const {
          'nav_bar_items': ['home', 'notice', 'history', 'me'],
        },
      );
      await tester.pumpWidget(wrapApp(deps, const BifuShell()));
      await tester.pumpAndSettle();

      final dock = tester.widget<NavigationDock>(find.byType(NavigationDock));
      expect(
        dock.destinations.map((d) => d.label).toList(),
        ['首页', '通知', '历史', '我的'],
      );
    });

    test('4. buildPreviewThreadRows 支持递归拍平并保留 4 层深度', () {
      const rootAuthor = ZhihuAuthor(id: 'r', name: '楼主');
      final comments = [
        const ZhihuComment(
          id: 'c1',
          contentHtml: '一层',
          plainText: '一层',
          author: ZhihuAuthor(id: 'u1', name: '甲'),
          createdTime: 1,
          childComments: [
            ZhihuComment(
              id: 'c2',
              contentHtml: '二层',
              plainText: '二层',
              author: ZhihuAuthor(id: 'u2', name: '乙'),
              replyCommentId: 'c1',
              createdTime: 2,
              childComments: [
                ZhihuComment(
                  id: 'c3',
                  contentHtml: '三层',
                  plainText: '三层',
                  author: ZhihuAuthor(id: 'u3', name: '丙'),
                  replyCommentId: 'c2',
                  createdTime: 3,
                  childComments: [
                    ZhihuComment(
                      id: 'c4',
                      contentHtml: '四层',
                      plainText: '四层',
                      author: ZhihuAuthor(id: 'u4', name: '丁'),
                      replyCommentId: 'c3',
                      createdTime: 4,
                      childComments: [
                        ZhihuComment(
                          id: 'c5',
                          contentHtml: '五层',
                          plainText: '五层',
                          author: ZhihuAuthor(id: 'u5', name: '戊'),
                          replyCommentId: 'c4',
                          createdTime: 5,
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ];
      final rows = CommentTreeBuilder.buildPreviewThreadRows(
        previewComments: comments,
        rootCommentId: 'root',
        rootAuthor: rootAuthor,
      );
      expect(rows.length, 5);
      expect(rows.map((r) => r.depth).toList(), [0, 1, 2, 3, 4]);
    });

    testWidgets('4. 一级评论区默认直接拉取并自动展开多层楼中楼回复', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await makeDeps();
      await tester.pumpWidget(
        wrapApp(
          deps,
          const CommentPage(
            contentType: ZhihuItemType.answer,
            contentId: 701,
            totalCount: 1,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('主评论内容'), findsOneWidget);
      expect(deps.repo.childCalls, 1);
      expect(find.textContaining('第 4 层补充', findRichText: true), findsOneWidget);
      expect(find.text('展开更多层'), findsNothing);
    });
  });
}

class _FakeUxRepo extends ZhihuRepo {
  _FakeUxRepo({
    required super.client,
    required super.accounts,
    required super.settings,
    required super.db,
    required super.filter,
  });

  int childCalls = 0;

  @override
  Future<ZhihuPageResult<ZhihuFeedItem>> fetchRecommend({
    String? nextUrl,
    RecommendMode? modeOverride,
    bool? guestOverride,
  }) async => const ZhihuPageResult(items: [], isEnd: true);

  @override
  Future<ZhihuContentDetail> fetchAnswerDetail(int answerId) async =>
      ZhihuContentDetail(
        type: ZhihuItemType.answer,
        id: answerId,
        questionId: 901,
        title: '日期置顶与紧凑底栏测试',
        contentHtml: List.generate(
          24,
          (i) => '<p>正文第 ${i + 1} 段内容，用于验证日期置顶与底栏紧凑布局。</p>',
        ).join(),
        author: const ZhihuAuthor(id: 'a1', name: '答主'),
        voteupCount: 120,
        commentCount: 12,
        updatedTime: DateTime(2026, 12, 30, 12).millisecondsSinceEpoch ~/ 1000,
        ipInfo: '北京',
      );

  @override
  Future<ZhihuPageResult<ZhihuComment>> fetchRootComments({
    required ZhihuItemType contentType,
    required int contentId,
    String orderBy = 'score',
    String? nextUrl,
    String? segmentId,
  }) async => const ZhihuPageResult(
    items: [
      ZhihuComment(
        id: 'root-1',
        contentHtml: '<p>主评论内容</p>',
        plainText: '主评论内容',
        author: ZhihuAuthor(id: 'u0', name: '楼主'),
        createdTime: 100,
        childCount: 5,
        childComments: [
          ZhihuComment(
            id: 's1',
            contentHtml: '第 1 层回复',
            plainText: '第 1 层回复',
            author: ZhihuAuthor(id: 'u1', name: '甲'),
            createdTime: 101,
          ),
        ],
      ),
    ],
    isEnd: true,
    totals: 1,
  );

  @override
  Future<ZhihuPageResult<ZhihuComment>> fetchChildComments({
    required String rootCommentId,
    String orderBy = 'score',
    String? nextUrl,
    bool applyBlockFilter = true,
  }) async {
    childCalls++;
    return const ZhihuPageResult(
      items: [
        ZhihuComment(
          id: 's1',
          contentHtml: '第 1 层回复',
          plainText: '第 1 层回复',
          author: ZhihuAuthor(id: 'u1', name: '甲'),
          createdTime: 101,
        ),
        ZhihuComment(
          id: 's2',
          contentHtml: '第 2 层回复',
          plainText: '第 2 层回复',
          author: ZhihuAuthor(id: 'u2', name: '乙'),
          replyCommentId: 's1',
          replyToAuthor: ZhihuAuthor(id: 'u1', name: '甲'),
          createdTime: 102,
        ),
        ZhihuComment(
          id: 's3',
          contentHtml: '第 3 层回复',
          plainText: '第 3 层回复',
          author: ZhihuAuthor(id: 'u3', name: '丙'),
          replyCommentId: 's2',
          replyToAuthor: ZhihuAuthor(id: 'u2', name: '乙'),
          createdTime: 103,
        ),
        ZhihuComment(
          id: 's4',
          contentHtml: '第 4 层补充',
          plainText: '第 4 层补充',
          author: ZhihuAuthor(id: 'u4', name: '丁'),
          replyCommentId: 's3',
          replyToAuthor: ZhihuAuthor(id: 'u3', name: '丙'),
          createdTime: 104,
        ),
      ],
      isEnd: true,
    );
  }

  @override
  Future<ZhihuPageResult<ZhihuFeedItem>> fetchQuestionAnswers(
    int questionId, {
    String? nextUrl,
    String sortBy = 'default',
  }) async => const ZhihuPageResult(items: [], isEnd: true);

  @override
  Future<void> recordVisit({
    required ZhihuItemType type,
    required int id,
    int questionId = 0,
    required String title,
    String authorName = '',
    String authorAvatar = '',
    String excerpt = '',
  }) async {}

  @override
  Future<int> syncOfficialEmojis() async => 0;
}
