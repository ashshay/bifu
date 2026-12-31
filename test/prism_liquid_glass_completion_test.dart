import 'dart:io';

import 'package:bifu/data/account_store.dart';
import 'package:bifu/data/client.dart';
import 'package:bifu/data/filter_engine.dart';
import 'package:bifu/data/local_db.dart';
import 'package:bifu/data/models.dart';
import 'package:bifu/data/notice_center.dart';
import 'package:bifu/data/repo.dart';
import 'package:bifu/data/settings.dart';
import 'package:bifu/ui/localizations.dart';
import 'package:bifu/ui/pages/article_page.dart';
import 'package:bifu/ui/pages/comment_page.dart';
import 'package:bifu/ui/pages/image_viewer_page.dart';
import 'package:bifu/ui/pages/notice_center_page.dart';
import 'package:bifu/ui/pages/video_page.dart';
import 'package:bifu/ui/theme.dart';
import 'package:bifu/ui/widgets/common.dart';
import 'package:bifu/ui/widgets/profile_header.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('Issue #12 Prism 液态玻璃补全', () {
    Future<({
      BifuSettings settings,
      AccountStore accounts,
      LocalDb db,
      FilterEngine filter,
      ZhihuRepo repo,
      NoticeCenter notices,
    })> makeDeps({Map<String, Object> prefsMap = const {}}) async {
      SharedPreferences.setMockInitialValues(prefsMap);
      final prefs = await SharedPreferences.getInstance();
      final settings = BifuSettings(prefs);
      final db = LocalDb.inMemory();
      final filter = FilterEngine(db, settings);
      await filter.init();
      final accounts = AccountStore(
        File('${Directory.systemTemp.path}/bifu_glass12_accounts.json'),
      );
      final client = ZhihuHttpClient(accounts);
      final repo = _FakeGlassRepo(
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
      return (
        settings: settings,
        accounts: accounts,
        db: db,
        filter: filter,
        repo: repo,
        notices: notices,
      );
    }

    Widget wrapApp(
      ({
        BifuSettings settings,
        AccountStore accounts,
        LocalDb db,
        FilterEngine filter,
        ZhihuRepo repo,
        NoticeCenter notices,
      }) deps,
      Widget home, {
      Brightness brightness = Brightness.light,
    }) {
      return MultiProvider(
        providers: [
          Provider<LocalDb>.value(value: deps.db),
          Provider<ZhihuRepo>.value(value: deps.repo),
          ChangeNotifierProvider<BifuSettings>.value(value: deps.settings),
          ChangeNotifierProvider<AccountStore>.value(value: deps.accounts),
          ChangeNotifierProvider<FilterEngine>.value(value: deps.filter),
          ChangeNotifierProvider<NoticeCenter>.value(value: deps.notices),
        ],
        child: Consumer<BifuSettings>(
          builder: (context, s, _) => PrismApp(
            theme: bifuTheme(
              brightness: brightness,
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

    testWidgets('BifuGlassFab 与液态玻璃档位 / 预设 / 滑块联动', (tester) async {
      final deps = await makeDeps();
      await tester.pumpWidget(
        wrapApp(
          deps,
          PrismScaffold(
            bar: const BifuAppBar(title: Text('测试')),
            body: const SizedBox.expand(),
            floatingActionButton: BifuGlassFab(
              onPressed: () {},
              icon: const SizedBox(width: 20, height: 20),
              label: const Text('写回答'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      LiquidGlass fabGlass() => tester.widget<LiquidGlass>(
        find.descendant(
          of: find.byType(BifuGlassFab),
          matching: find.byType(LiquidGlass),
        ),
      );

      // 默认 Prism 标准档：启用 hazeBlur=15.6 均匀磨砂，无色散
      final standard = fabGlass().style;
      expect(standard.haze, closeTo(0.72, 0.01));
      expect(standard.hazeBlur, closeTo(15.6, 0.01));
      expect(standard.dispersion, 0);
      expect(standard.blur, 0);

      // 切换超高档：启用分层模糊与色散折射
      deps.settings.applyLiquidGlass(LiquidGlassLevel.ultra);
      await tester.pumpAndSettle();
      final ultra = fabGlass().style;
      expect(ultra.blur, closeTo(2.5, 0.01));
      expect(ultra.refraction, closeTo(60, 0.01));
      expect(ultra.dispersion, greaterThan(0));
      expect(ultra.tint.a, lessThan(standard.tint.a));

      // 切换清透液态玻璃预设：跟随 frost / refraction 滑块
      deps.settings
        ..applyDockGlassStyle(DockGlassPreset.crystal)
        ..applyDockFrostAmount(0.25)
        ..applyDockRefractionAmount(0.8);
      await tester.pumpAndSettle();
      final crystal = fabGlass().style;
      expect(crystal.deepRefraction, isTrue);
      expect(crystal.blur, closeTo(6.0, 0.05));
      expect(crystal.refraction, closeTo(32.0, 0.05));

      // 关闭液态玻璃：退回实体 FloatingActionButton
      deps.settings.applyLiquidGlass(LiquidGlassLevel.off);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(BifuGlassFab),
          matching: find.byType(LiquidGlass),
        ),
        findsNothing,
      );
      expect(find.byType(FloatingActionButton), findsOneWidget);
    });

    testWidgets('bifuResolveGlassStyle(mediaDark: true) 在浅色主题下仍生成深色通透玻璃', (
      tester,
    ) async {
      final deps = await makeDeps();
      LiquidGlassStyle? captured;
      await tester.pumpWidget(
        wrapApp(
          deps,
          Builder(
            builder: (context) {
              captured = bifuResolveGlassStyle(context, mediaDark: true);
              return const SizedBox.shrink();
            },
          ),
          brightness: Brightness.light,
        ),
      );
      await tester.pump();
      expect(captured, isNotNull);
      expect(captured!.tint.computeLuminance(), lessThan(0.05));
      expect(captured!.tint.a, lessThan(0.6));
      expect(captured!.hazeBlur, closeTo(15.6, 0.01));
    });

    testWidgets('NoticeCenterPage 选项卡悬浮使用液态玻璃且覆盖在滚动内容上方', (tester) async {
      final deps = await makeDeps();
      await tester.pumpWidget(wrapApp(deps, const NoticeCenterPage()));
      await tester.pumpAndSettle();

      final seg = tester.widget<BifuSegmentedControl<String>>(
        find.byType(BifuSegmentedControl<String>),
      );
      expect(seg.glass, isTrue);
      expect(
        find.descendant(
          of: find.byType(BifuSegmentedControl<String>),
          matching: find.byType(LiquidGlass),
        ),
        findsOneWidget,
      );
      // 外层是 Stack 而非 Column，保证列表从选项卡背后滚过
      expect(
        find.ancestor(
          of: find.byType(BifuSegmentedControl<String>),
          matching: find.byType(Stack),
        ),
        findsWidgets,
      );
    });

    testWidgets('ProfileHeaderDelegate 折叠后顶栏渲染 BifuBlurBar / LiquidGlass', (
      tester,
    ) async {
      final deps = await makeDeps();
      await tester.pumpWidget(
        wrapApp(
          deps,
          PrismScaffold(
            bar: const PreferredSize(
              preferredSize: Size.zero,
              child: SizedBox.shrink(),
            ),
            body: CustomScrollView(
              slivers: [
                SliverPersistentHeader(
                  pinned: true,
                  delegate: ProfileHeaderDelegate(
                    topInset: 24,
                    nameLine: 28,
                    author: const ZhihuAuthor(id: 'u1', name: '知名用户'),
                    showBack: true,
                    onBack: () {},
                    actions: const [],
                  ),
                ),
                SliverList.builder(
                  itemCount: 30,
                  itemBuilder: (_, i) => SizedBox(
                    height: 80,
                    child: Text('动态 $i'),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 上滑至折叠态
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -400));
      await tester.pumpAndSettle();

      expect(find.byType(BifuBlurBar), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(BifuBlurBar),
          matching: find.byType(LiquidGlass),
        ),
        findsOneWidget,
      );
    });

    testWidgets('ArticlePage 底部操作栏与左右滑下一篇指示框均使用 LiquidGlass', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deps = await makeDeps();
      await tester.pumpWidget(
        wrapApp(
          deps,
          const ArticlePage(
            type: ZhihuItemType.answer,
            id: 501,
            initialTitle: '玻璃底栏与指示框测试',
            initialQuestionId: 901,
            readingQueue: [
              ZhihuFeedItem(
                stableKey: 'answer:501',
                type: ZhihuItemType.answer,
                id: 501,
                questionId: 901,
                title: '玻璃底栏与指示框测试',
                author: ZhihuAuthor(id: 'a1', name: '答主一'),
              ),
              ZhihuFeedItem(
                stableKey: 'answer:502',
                type: ZhihuItemType.answer,
                id: 502,
                questionId: 901,
                title: '玻璃底栏与指示框测试',
                author: ZhihuAuthor(id: 'a2', name: '答主二'),
              ),
            ],
            queueIndex: 0,
            sameQuestionQueue: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 悬浮底栏使用 LiquidGlass
      final dockBar = find.byKey(
        const ValueKey('answer-dock-bar'),
        skipOffstage: false,
      );
      expect(dockBar, findsOneWidget);
      expect(
        find.descendant(
          of: dockBar,
          matching: find.byType(LiquidGlass),
          skipOffstage: false,
        ),
        findsOneWidget,
      );

      // 左滑至触发下一篇态：指示框使用半透明蓝色 LiquidGlass（非纯不透明 primary）
      final start = tester.getCenter(
        find.textContaining('第一段用于验证', findRichText: true).first,
      );
      final gesture = await tester.startGesture(start);
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        await gesture.moveBy(const Offset(-14, 0));
      }
      await tester.pump();
      final hintFinder = find.text('松手切下一篇');
      expect(hintFinder, findsOneWidget);
      final hintGlass = tester.widget<LiquidGlass>(
        find
            .ancestor(of: hintFinder, matching: find.byType(LiquidGlass))
            .first,
      );
      expect(hintGlass.style.tint.a, lessThan(0.95));
      expect(hintGlass.style.tint.a, greaterThan(0.4));
      await gesture.cancel();
      await tester.pumpAndSettle();
    });

    testWidgets('CommentPage 底部输入栏叠放在列表之上以透出毛玻璃内容', (tester) async {
      final deps = await makeDeps();
      await tester.pumpWidget(
        wrapApp(
          deps,
          const CommentPage(
            contentType: ZhihuItemType.answer,
            contentId: 501,
            totalCount: 1,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final bottomBars = tester.widgetList<BifuBlurBar>(
        find.byType(BifuBlurBar),
      );
      expect(bottomBars.any((b) => b.isBottomBar), isTrue);
      final composerBar = find.byWidgetPredicate(
        (w) => w is BifuBlurBar && w.isBottomBar,
      );
      expect(
        find.ancestor(of: composerBar, matching: find.byType(Positioned)),
        findsWidgets,
      );
    });

    testWidgets('showBifuChoices(mediaSurface: true) 在浅色模式下弹出深色玻璃弹窗', (
      tester,
    ) async {
      final deps = await makeDeps();
      await tester.pumpWidget(
        wrapApp(
          deps,
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showBifuChoices<String>(
                context,
                title: '清晰度',
                mediaSurface: true,
                choices: const [
                  BifuChoice(value: '1080', label: '超清 1080P', selected: true),
                  BifuChoice(value: '720', label: '高清 720P'),
                ],
              ),
              child: const Text('打开弹窗'),
            ),
          ),
          brightness: Brightness.light,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('打开弹窗'));
      await tester.pumpAndSettle();

      final dialogTheme = Theme.of(tester.element(find.text('超清 1080P')));
      expect(dialogTheme.brightness, Brightness.dark);
      // Prism AlertDialog 使用 _AlertGlass（LiquidGlassPane）并把内层 Surface 置透明
      expect(
        dialogTheme.colorScheme.onSurface.computeLuminance(),
        greaterThan(0.5),
      );
      expect(
        find.byWidgetPredicate(
          (w) => w is Surface && w.color == const Color(0x00000000),
        ),
        findsWidgets,
      );
    });

    testWidgets('ZhihuVideoPage 顶栏控件使用深色 LiquidGlass', (tester) async {
      final deps = await makeDeps();
      await tester.pumpWidget(
        wrapApp(
          deps,
          const ZhihuVideoPage(videoId: '12345', title: '测试视频'),
          brightness: Brightness.light,
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.ancestor(
          of: find.text('测试视频'),
          matching: find.byType(BifuGlassSurface),
        ),
        findsNothing,
      );
      expect(
        find.byWidgetPredicate(
          (w) => w is BifuGlassSurface && w.mediaDark,
        ),
        findsWidgets,
      );
      final glass = tester.widgetList<LiquidGlass>(find.byType(LiquidGlass));
      expect(glass, isNotEmpty);
      expect(
        glass.every((g) => g.style.tint.computeLuminance() < 0.05),
        isTrue,
      );
    });

    testWidgets('ImageViewerPage 顶部栏与保存全部药丸使用深色 LiquidGlass', (tester) async {
      final deps = await makeDeps();
      await tester.pumpWidget(
        wrapApp(
          deps,
          const ImageViewerPage(
            urls: [
              'https://example.com/1.jpg',
              'https://example.com/2.jpg',
            ],
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final saveAll = find.text('保存全部 (2)');
      expect(saveAll, findsOneWidget);
      expect(
        find.ancestor(of: saveAll, matching: find.byType(LiquidGlass)),
        findsWidgets,
      );
      expect(
        find.ancestor(
          of: find.text('1 / 2'),
          matching: find.byType(LiquidGlass),
        ),
        findsWidgets,
      );
    });
  });
}

class _FakeGlassRepo extends ZhihuRepo {
  _FakeGlassRepo({
    required super.client,
    required super.accounts,
    required super.settings,
    required super.db,
    required super.filter,
  });

  @override
  Future<ZhihuContentDetail> fetchAnswerDetail(int answerId) async =>
      ZhihuContentDetail(
        type: ZhihuItemType.answer,
        id: answerId,
        questionId: 901,
        title: '玻璃底栏与指示框测试',
        contentHtml: List.generate(
          24,
          (i) => '<p>第 ${i + 1} 段，第一段用于验证回答底栏与左滑指示框液态玻璃效果。</p>',
        ).join(),
        author: const ZhihuAuthor(id: 'a1', name: '答主一'),
        voteupCount: 120,
        commentCount: 1,
        answerCount: 2,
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
        id: 'c1',
        contentHtml: '<p>测试评论</p>',
        plainText: '测试评论',
        author: ZhihuAuthor(id: 'u2', name: '评论者'),
        createdTime: 1700000000,
      ),
    ],
    isEnd: true,
    totals: 1,
  );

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
