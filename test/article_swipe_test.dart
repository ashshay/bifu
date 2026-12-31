import 'dart:io';

import 'package:bifu/data/account_store.dart';
import 'package:bifu/data/client.dart';
import 'package:bifu/data/filter_engine.dart';
import 'package:bifu/data/local_db.dart';
import 'package:bifu/data/models.dart';
import 'package:bifu/data/repo.dart';
import 'package:bifu/data/settings.dart';
import 'package:bifu/ui/localizations.dart';
import 'package:bifu/ui/pages/article_page.dart';
import 'package:bifu/ui/theme.dart';
import 'package:bifu/ui/widgets/rich_content.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('ArticlePage 正文卡片左右滑动切回答', () {
    const qId = 20001;
    const qTitle = '如何修复正文卡片内左右滑切回答失效？';

    final details = <int, ZhihuContentDetail>{
      101: ZhihuContentDetail(
        type: ZhihuItemType.answer,
        id: 101,
        questionId: qId,
        title: qTitle,
        contentHtml:
            '<p data-pid="p1">第一篇正文内容第一行文字，后面还有<a href="https://example.com/a">测试链接</a>以及被划线句子。</p>'
            '<p data-pid="p2">第一篇第二段较长内容，用于测试正文卡片范围内左右滑动切换回答是否顺畅。</p>'
            '<pre><code class="language-dart">${List.filled(20, 'final value = computeSomethingVeryLong(arg1, arg2);').join('\n')}</code></pre>'
            '${List.generate(18, (i) => '<p data-pid="px$i">第 ${i + 3} 段填充文字，用于测试斜向滑动时竖向滚动优先级。</p>').join()}',
        author: const ZhihuAuthor(
          id: 'u1',
          name: '答主甲',
          urlToken: 'author-1',
        ),
        voteupCount: 100,
        commentCount: 2,
        answerCount: 3,
        segmentInfos: const [
          ZhihuSegmentInfo(
            pid: 'p1',
            text: '第一篇正文内容第一行文字，后面还有测试链接以及被划线句子。',
            marks: [
              ZhihuSegmentMark(
                startIndex: 22,
                endIndex: 27,
                segIds: ['seg-1'],
                likeCount: 1,
                commentCount: 1,
              ),
            ],
          ),
        ],
      ),
      102: const ZhihuContentDetail(
        type: ZhihuItemType.answer,
        id: 102,
        questionId: qId,
        title: qTitle,
        contentHtml:
            '<p data-pid="p1">第二篇正文内容，测试从正文内右滑回第一篇以及继续左滑到第三篇。</p>'
            '<p data-pid="p2">第二篇第二段文字内容，保持足够高度便于手势命中。</p>',
        author: ZhihuAuthor(
          id: 'u2',
          name: '答主乙',
          urlToken: 'author-2',
        ),
        voteupCount: 200,
        commentCount: 1,
        answerCount: 3,
      ),
      103: const ZhihuContentDetail(
        type: ZhihuItemType.answer,
        id: 103,
        questionId: qId,
        title: qTitle,
        contentHtml: '<p data-pid="p1">第三篇正文内容，这是最后一篇回答。</p>',
        author: ZhihuAuthor(
          id: 'u3',
          name: '答主丙',
          urlToken: 'author-3',
        ),
        voteupCount: 300,
        commentCount: 0,
        answerCount: 3,
      ),
    };

    const queue = [
      ZhihuFeedItem(
        stableKey: 'answer:101',
        type: ZhihuItemType.answer,
        id: 101,
        questionId: qId,
        title: qTitle,
        author: ZhihuAuthor(id: 'u1', name: '答主甲', urlToken: 'author-1'),
      ),
      ZhihuFeedItem(
        stableKey: 'answer:102',
        type: ZhihuItemType.answer,
        id: 102,
        questionId: qId,
        title: qTitle,
        author: ZhihuAuthor(id: 'u2', name: '答主乙', urlToken: 'author-2'),
      ),
      ZhihuFeedItem(
        stableKey: 'answer:103',
        type: ZhihuItemType.answer,
        id: 103,
        questionId: qId,
        title: qTitle,
        author: ZhihuAuthor(id: 'u3', name: '答主丙', urlToken: 'author-3'),
      ),
    ];

    Future<Widget> buildHarness({
      int initialIndex = 0,
      bool isMobile = true,
      Size size = const Size(390, 844),
      double? touchSlop,
    }) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settings = BifuSettings(prefs);
      final db = LocalDb.inMemory();
      final filter = FilterEngine(db, settings);
      await filter.init();
      final accounts = AccountStore(
        File('${Directory.systemTemp.path}/bifu_swipe_test_accounts.json'),
      );
      final client = ZhihuHttpClient(accounts);
      final repo = _FakeQueueRepo(
        client: client,
        accounts: accounts,
        settings: settings,
        db: db,
        filter: filter,
        details: details,
      );

      final app = MultiProvider(
        providers: [
          Provider<LocalDb>.value(value: db),
          Provider<ZhihuRepo>.value(value: repo),
          ChangeNotifierProvider<BifuSettings>.value(value: settings),
          ChangeNotifierProvider<AccountStore>.value(value: accounts),
          ChangeNotifierProvider<FilterEngine>.value(value: filter),
        ],
        child: PrismApp(
          theme: bifuTheme(
            brightness: Brightness.light,
            accentArgb: const Color(0xFF2D7A5E).toARGB32(),
          ),
          localizationsDelegates: BifuUiLocalizations.delegates,
          supportedLocales: const [Locale('zh', 'CN')],
          locale: const Locale('zh', 'CN'),
          builder: (context, child) {
            final media = MediaQuery.of(context);
            final wrapped = touchSlop == null
                ? child ?? const SizedBox.shrink()
                : MediaQuery(
                    data: media.copyWith(
                      gestureSettings: DeviceGestureSettings(
                        touchSlop: touchSlop,
                      ),
                    ),
                    child: child ?? const SizedBox.shrink(),
                  );
            return ViewScope(
              size: size,
              isMobile: isMobile,
              child: wrapped,
            );
          },
          home: ArticlePage(
            type: ZhihuItemType.answer,
            id: queue[initialIndex].id,
            initialTitle: qTitle,
            initialQuestionId: qId,
            readingQueue: queue,
            queueIndex: initialIndex,
            sameQuestionQueue: true,
          ),
        ),
      );

      return app;
    }

    Future<void> slowDrag(
      WidgetTester tester,
      Offset start,
      Offset totalDelta, {
      int steps = 10,
      Duration stepDelay = const Duration(milliseconds: 16),
      PointerDeviceKind kind = PointerDeviceKind.touch,
    }) async {
      final gesture = await tester.startGesture(start, kind: kind);
      for (var i = 1; i <= steps; i++) {
        await tester.pump(stepDelay);
        await gesture.moveBy(totalDelta / steps.toDouble());
      }
      await tester.pump(stepDelay);
      await gesture.up();
    }

    testWidgets(
      'Android（touchSlop=8）正文段落内左滑切下一篇、右滑回上一篇',
      variant: TargetPlatformVariant.only(TargetPlatform.android),
      (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(await buildHarness(touchSlop: 8.0));
      await tester.pumpAndSettle();
      expect(find.text('答主甲'), findsOneWidget);

      final bodyCenter = tester.getCenter(
        find.textContaining('第一篇第二段较长内容', findRichText: true),
      );
      await slowDrag(tester, bodyCenter, const Offset(-140, 0), steps: 14);
      await tester.pumpAndSettle();
      expect(find.text('答主乙'), findsOneWidget);

      final bodyCenter2 = tester.getCenter(
        find.textContaining('第二篇第二段文字内容', findRichText: true),
      );
      await slowDrag(tester, bodyCenter2, const Offset(140, 0), steps: 14);
      await tester.pumpAndSettle();
      expect(find.text('答主甲'), findsOneWidget);
    });

    testWidgets(
      'Android 默认 slop 下正文段落内与空白处均可左滑切回答',
      variant: TargetPlatformVariant.only(TargetPlatform.android),
      (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(await buildHarness());
      await tester.pumpAndSettle();
      expect(find.text('答主甲'), findsOneWidget);

      // 段落正中左滑
      final p1Center = tester.getCenter(
        find.textContaining('第一篇正文内容第一行文字', findRichText: true),
      );
      await slowDrag(tester, p1Center, const Offset(-130, 0), steps: 8);
      await tester.pumpAndSettle();
      expect(find.text('答主乙'), findsOneWidget);

      // SelectionArea 内的空白右侧区域继续左滑
      final p2Rect = tester.getRect(
        find.textContaining('第二篇正文内容', findRichText: true),
      );
      await slowDrag(
        tester,
        Offset(p2Rect.right - 8, p2Rect.bottom + 4),
        const Offset(-130, 0),
        steps: 8,
      );
      await tester.pumpAndSettle();
      expect(find.text('答主丙'), findsOneWidget);
    });

    testWidgets(
      'Android 正文内拖动时位移单调跟手，无 Transform.translate 反馈抖动',
      variant: TargetPlatformVariant.only(TargetPlatform.android),
      (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(await buildHarness(touchSlop: 8.0));
      await tester.pumpAndSettle();

      final start = tester.getCenter(
        find.textContaining('第一篇第二段较长内容', findRichText: true),
      );
      final beforeLeft = tester.getTopLeft(find.byType(RichContentView)).dx;
      final gesture = await tester.startGesture(start);
      var prevLeft = beforeLeft;
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        await gesture.moveBy(const Offset(-12, 0));
        await tester.pump();
        final currentLeft = tester.getTopLeft(find.byType(RichContentView)).dx;
        expect(currentLeft, lessThanOrEqualTo(prevLeft + 0.01));
        prevLeft = currentLeft;
      }
      expect(prevLeft, lessThan(beforeLeft - 50));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.text('答主乙'), findsOneWidget);
    });

    testWidgets(
      'Android 斜向滑动：偏横向切回答，偏竖向保持上下滚动',
      variant: TargetPlatformVariant.only(TargetPlatform.android),
      (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(await buildHarness(touchSlop: 8.0));
      await tester.pumpAndSettle();

      final bodyCenter = tester.getCenter(
        find.textContaining('第一篇第二段较长内容', findRichText: true),
      );
      final scrollPos = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      expect(scrollPos.pixels, 0);

      // 偏竖向（dy >> dx）：应滚动列表而不切回答
      await slowDrag(tester, bodyCenter, const Offset(-30, -240), steps: 12);
      await tester.pumpAndSettle();
      expect(find.text('答主甲'), findsOneWidget);
      expect(scrollPos.pixels, greaterThan(100));

      // 偏横向（dx > dy）：应切换到下一篇
      final bodyCenterAfter = tester.getCenter(
        find.textContaining('第 4 段填充文字', findRichText: true),
      );
      await slowDrag(
        tester,
        bodyCenterAfter,
        const Offset(-120, 45),
        steps: 12,
      );
      await tester.pumpAndSettle();
      expect(find.text('答主乙'), findsOneWidget);
    });

    testWidgets(
      '正文内可横滑代码块保持内部横滑，不误切回答',
      variant: TargetPlatformVariant.only(TargetPlatform.android),
      (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(await buildHarness(touchSlop: 8.0));
      await tester.pumpAndSettle();

      final codeFinder = find.textContaining(
        'computeSomethingVeryLong',
        findRichText: true,
      );
      await tester.scrollUntilVisible(
        codeFinder,
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      final codeCenter = tester.getCenter(codeFinder);
      await slowDrag(tester, codeCenter, const Offset(-140, 0), steps: 10);
      await tester.pumpAndSettle();

      // 仍在第一篇回答内，代码横向滚条已移动
      expect(find.text('答主甲'), findsOneWidget);
      final codeScroll = tester
          .state<ScrollableState>(
            find.ancestor(
              of: codeFinder,
              matching: find.byType(Scrollable),
            ).first,
          )
          .position;
      expect(codeScroll.pixels, greaterThan(0));
    });

    testWidgets(
      '正文双击后拖动让位给 SelectionArea 按词选区，不误切回答',
      variant: TargetPlatformVariant.only(TargetPlatform.android),
      (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(await buildHarness(touchSlop: 8.0));
      await tester.pumpAndSettle();

      final start = tester.getCenter(
        find.textContaining('第一篇第二段较长内容', findRichText: true),
      );
      // 第一次轻触
      final tap1 = await tester.startGesture(start);
      await tester.pump(const Duration(milliseconds: 40));
      await tap1.up();
      await tester.pump(const Duration(milliseconds: 80));

      // 紧接着第二次按下并拖动（double-tap + drag）
      await slowDrag(tester, start, const Offset(-120, 0), steps: 10);
      await tester.pumpAndSettle();
      expect(
        find.text('答主甲'),
        findsOneWidget,
        reason: '答主乙=${find.text('答主乙').evaluate().length}',
      );

      // 隔过双击超时后的普通左滑应恢复切回答
      await tester.pump(const Duration(milliseconds: 400));
      await slowDrag(tester, start, const Offset(-140, 0), steps: 12);
      await tester.pumpAndSettle();
      expect(find.text('答主乙'), findsOneWidget);
    });

    testWidgets(
      '鼠标拖动在 SelectionArea 内不触发切回答，保留框选体验',
      variant: TargetPlatformVariant.only(TargetPlatform.android),
      (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(await buildHarness(touchSlop: 8.0));
      await tester.pumpAndSettle();

      final start = tester.getCenter(
        find.textContaining('第一篇第二段较长内容', findRichText: true),
      );
      await slowDrag(
        tester,
        start,
        const Offset(-140, 0),
        steps: 10,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(find.text('答主甲'), findsOneWidget);
    });

    testWidgets(
      '第 1 篇右滑与双栏宽屏左右滑均不切回答',
      variant: TargetPlatformVariant.only(TargetPlatform.android),
      (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      // 第 1 篇右滑保持在答主甲
      await tester.pumpWidget(await buildHarness(touchSlop: 8.0));
      await tester.pumpAndSettle();
      final body1 = tester.getCenter(
        find.textContaining('第一篇第二段较长内容', findRichText: true),
      );
      await slowDrag(tester, body1, const Offset(140, 0), steps: 10);
      await tester.pumpAndSettle();
      expect(find.text('答主甲'), findsOneWidget);

      // 双栏宽屏禁用左右滑切回答
      tester.view.physicalSize = const Size(1280, 800);
      await tester.pumpWidget(
        await buildHarness(
          isMobile: false,
          size: const Size(1280, 800),
          touchSlop: 8.0,
        ),
      );
      await tester.pumpAndSettle();
      final bodyTablet = tester.getCenter(
        find.textContaining('第一篇第二段较长内容', findRichText: true),
      );
      await slowDrag(tester, bodyTablet, const Offset(-140, 0), steps: 10);
      await tester.pumpAndSettle();
      expect(find.text('答主甲'), findsOneWidget);
    });

    testWidgets(
      'iOS 正文卡片内左滑正常切换回答',
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(await buildHarness());
      await tester.pumpAndSettle();
      final bodyIos = tester.getCenter(
        find.textContaining('第一篇第二段较长内容', findRichText: true),
      );
      await slowDrag(tester, bodyIos, const Offset(-140, 0), steps: 10);
      await tester.pumpAndSettle();
      expect(find.text('答主乙'), findsOneWidget);
    });
  });
}

class _FakeQueueRepo extends ZhihuRepo {
  _FakeQueueRepo({
    required super.client,
    required super.accounts,
    required super.settings,
    required super.db,
    required super.filter,
    required this.details,
  });

  final Map<int, ZhihuContentDetail> details;

  @override
  Future<ZhihuContentDetail> fetchAnswerDetail(int answerId) async =>
      details[answerId]!;

  @override
  Future<ZhihuPageResult<ZhihuComment>> fetchRootComments({
    required ZhihuItemType contentType,
    required int contentId,
    String orderBy = 'score',
    String? nextUrl,
    String? segmentId,
  }) async => const ZhihuPageResult(items: [], isEnd: true, totals: 0);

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
