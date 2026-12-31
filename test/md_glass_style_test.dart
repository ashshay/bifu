import 'dart:io';

import 'package:bifu/app.dart';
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
import 'package:bifu/ui/pages/discover_page.dart';
import 'package:bifu/ui/pages/question_page.dart';
import 'package:bifu/ui/pages/settings_page.dart';
import 'package:bifu/ui/pages/ui_style_settings_page.dart';
import 'package:bifu/ui/theme.dart';
import 'package:bifu/ui/widgets/common.dart';
import 'package:bifu/ui/widgets/feed_card.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubRepo extends ZhihuRepo {
  _StubRepo({
    required super.client,
    required super.accounts,
    required super.settings,
    required super.db,
    required super.filter,
  });

  @override
  Future<int> syncOfficialEmojis() async => 0;

  @override
  Future<ZhihuPageResult<ZhihuFeedItem>> fetchRecommend({
    String? nextUrl,
    RecommendMode? modeOverride,
    bool? guestOverride,
  }) async => const ZhihuPageResult(items: [], isEnd: true);

  @override
  Future<List<ZhihuHotSearchWord>> fetchHotSearch() async => const [];

  @override
  Future<ZhihuContentDetail> fetchQuestionDetail(int questionId) async {
    return ZhihuContentDetail(
      type: ZhihuItemType.question,
      id: questionId,
      questionId: questionId,
      title: '如何评价 MD Glass 2.0？',
      questionDetailHtml: '<p>测试问题描述</p>',
      answerCount: 30,
      followerCount: 120,
      commentCount: 3,
      topics: const [(id: '1', name: 'Material Design')],
    );
  }

  @override
  Future<ZhihuPageResult<ZhihuFeedItem>> fetchQuestionAnswers(
    int questionId, {
    String? nextUrl,
    String sortBy = 'default',
  }) async {
    return ZhihuPageResult(
      items: [
        for (var i = 1; i <= 12; i++)
          ZhihuFeedItem(
            stableKey: 'ans:$i',
            type: ZhihuItemType.answer,
            id: i,
            questionId: questionId,
            title: '如何评价 MD Glass 2.0？',
            excerpt: '第 $i 条回答摘要内容，用于制造足够长的列表以验证 Extended FAB 随滚动折叠。',
            author: ZhihuAuthor(id: 'u$i', name: '答主 $i'),
            voteupCount: 100 + i,
            commentCount: 5,
          ),
      ],
      isEnd: true,
      totals: 12,
    );
  }

  @override
  Future<ZhihuContentDetail> fetchAnswerDetail(int answerId) async {
    return ZhihuContentDetail(
      type: ZhihuItemType.answer,
      id: answerId,
      questionId: 1001,
      title: '长文阅读测试问题',
      contentHtml: '<p>这是一段用于验证 M3 Expressive 阅读页的正文内容。</p>',
      author: const ZhihuAuthor(id: 'u1', urlToken: 'alice', name: 'Alice'),
      voteupCount: 256,
      commentCount: 12,
    );
  }

  @override
  Future<ZhihuPageResult<ZhihuComment>> fetchRootComments({
    required ZhihuItemType contentType,
    required int contentId,
    String orderBy = 'score',
    String? nextUrl,
    String? segmentId,
  }) async => const ZhihuPageResult(items: [], isEnd: true, totals: 0);
}

Future<
  ({
    BifuSettings settings,
    AccountStore accounts,
    LocalDb db,
    FilterEngine filter,
    _StubRepo repo,
    NoticeCenter notices,
    Directory tmp,
  })
>
_createEnv({
  Map<String, Object> initialPrefs = const {},
  bool loggedIn = false,
}) async {
  SharedPreferences.setMockInitialValues({
    'v2_welcome_shown': true,
    'community_group_prompt_seen': true,
    'notify_interval': 0,
    'auto_check_update': false,
    ...initialPrefs,
  });
  final prefs = await SharedPreferences.getInstance();
  final settings = BifuSettings(prefs);
  final tmp = Directory.systemTemp.createTempSync('bifu_md_glass_test_');
  final accounts = AccountStore(File('${tmp.path}/accounts.json'));
  if (loggedIn) {
    await accounts.upsertAndActivate(
      const ZhihuAccountSession(
        login: true,
        username: 'tester',
        cookies: {'z_c0': 'ok'},
        profile: ZhihuAccountProfile(
          id: 'u_test',
          name: '测试员',
          urlToken: 'tester',
        ),
      ),
    );
  }
  final db = LocalDb.inMemory();
  final filter = FilterEngine(db, settings);
  await filter.init();
  final client = ZhihuHttpClient(accounts);
  final repo = _StubRepo(
    client: client,
    accounts: accounts,
    settings: settings,
    db: db,
    filter: filter,
  );
  final notices = NoticeCenter(
    settings: settings,
    accounts: accounts,
    prefs: prefs,
    loaders: const {},
  );
  return (
    settings: settings,
    accounts: accounts,
    db: db,
    filter: filter,
    repo: repo,
    notices: notices,
    tmp: tmp,
  );
}

Future<BifuSettings> _pumpApp(
  WidgetTester tester, {
  Size size = const Size(412, 915),
  Map<String, Object> initialPrefs = const {},
  bool loggedIn = false,
  double textScale = 1.0,
}) async {
  final env = (await tester.runAsync(
    () => _createEnv(
      initialPrefs: {'font_scale': textScale, ...initialPrefs},
      loggedIn: loggedIn,
    ),
  ))!;
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(() {
    if (env.tmp.existsSync()) {
      try {
        env.tmp.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows 临时句柄未释放时忽略
      }
    }
    tester.view.reset();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });

  await tester.pumpWidget(
    BifuApp(
      key: UniqueKey(),
      settings: env.settings,
      accounts: env.accounts,
      db: env.db,
      filter: env.filter,
      repo: env.repo,
      notices: env.notices,
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  return env.settings;
}

Widget _wrapPage({
  required BifuSettings settings,
  required AccountStore accounts,
  required LocalDb db,
  required FilterEngine filter,
  required ZhihuRepo repo,
  required NoticeCenter notices,
  required Widget home,
  Size size = const Size(412, 915),
}) {
  return MultiProvider(
    providers: [
      Provider<LocalDb>.value(value: db),
      Provider<ZhihuRepo>.value(value: repo),
      ChangeNotifierProvider<BifuSettings>.value(value: settings),
      ChangeNotifierProvider<AccountStore>.value(value: accounts),
      ChangeNotifierProvider<FilterEngine>.value(value: filter),
      ChangeNotifierProvider<NoticeCenter>.value(value: notices),
      ChangeNotifierProvider<UpdateController>(
        create: (_) => UpdateController(),
      ),
      ChangeNotifierProvider<ChromeController>(
        create: (_) => ChromeController(),
      ),
    ],
    child: Consumer<BifuSettings>(
      builder: (context, s, _) => PrismApp(
        uiStyle: s.uiStyle,
        m3Glass: s.m3GlassConfig,
        m3DockLayout: s.m3DockLayout,
        pureBlack: s.pureBlack,
        contrastLevel: s.contrastLevel,
        liquidGlass: s.isM3 ? null : s.liquidGlassQuality,
        theme: bifuTheme(
          brightness: Brightness.light,
          accentArgb: defaultAccent.toARGB32(),
          style: s.activeColorStyle,
          uiStyle: s.uiStyle,
          contrastLevel: s.contrastLevel.value,
          pureBlack: s.pureBlack,
          m3Glass: s.m3GlassConfig,
        ),
        localizationsDelegates: BifuUiLocalizations.delegates,
        supportedLocales: const [Locale('zh', 'CN')],
        locale: const Locale('zh', 'CN'),
        builder: (context, child) => ViewScope(
          size: size,
          isMobile: true,
          child: child ?? const SizedBox.shrink(),
        ),
        home: home,
      ),
    ),
  );
}

void main() {
  testWidgets('更新后首次启动弹出交流群提示，可复制群号且只弹一次', (tester) async {
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        calls.add(call);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    final settings = await _pumpApp(
      tester,
      initialPrefs: {'community_group_prompt_seen': false},
    );
    await tester.pumpAndSettle();

    expect(find.text('软件交流群'), findsOneWidget);
    expect(find.text('群号 1015923440'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('community-group-avatar-64')),
      findsOneWidget,
      reason: '首次提示也展示群头像',
    );
    expect(
      settings.communityGroupPromptSeen,
      isTrue,
      reason: '提示展示后立即记录，重启不会再弹',
    );

    await tester.tap(find.text('复制群号'));
    await tester.pumpAndSettle();
    final writes = calls
        .where((call) => call.method == 'Clipboard.setData')
        .toList();
    expect(
      (writes.last.arguments as Map)['text'],
      '1015923440',
      reason: '提示里可以直接复制群号',
    );
    expect(find.text('软件交流群'), findsNothing);

    await tester.pump(const Duration(seconds: 1));
    expect(find.text('软件交流群'), findsNothing, reason: '同一进程内不会重复弹');
  });

  group('分层存储与默认风格不变量', () {
    test('全新安装与 1.x 旧数据均默认 Prism，切到 M3 再切回无损隔离', () async {
      SharedPreferences.setMockInitialValues({
        'color_style': ColorStyle.soft.index,
        'dock_layout': DockLayout.fixed.index,
        'liquid_glass': LiquidGlassLevel.ultra.index,
        'dock_frost_amount': 0.35,
      });
      final prefs = await SharedPreferences.getInstance();
      final settings = BifuSettings(prefs);

      expect(settings.uiStyle, UiStyle.prism);
      expect(settings.activeColorStyle, ColorStyle.soft);
      expect(settings.dockLayout, DockLayout.fixed);
      expect(settings.m3ColorStyle, ColorStyle.expressive);
      expect(settings.liquidGlass, LiquidGlassLevel.ultra);
      expect(accentHueCycle, -1);

      settings.applyUiStyle(UiStyle.material3);
      expect(settings.activeColorStyle, ColorStyle.expressive);
      settings.applyActiveColorStyle(ColorStyle.fidelity);

      // 切回 Prism 后老键与液态玻璃参数零污染
      settings.applyUiStyle(UiStyle.prism);
      expect(settings.activeColorStyle, ColorStyle.soft);
      expect(settings.dockLayout, DockLayout.fixed);
      expect(settings.liquidGlass, LiquidGlassLevel.ultra);
      expect(settings.dockFrostAmount, 0.35);

      // 再切回 M3 记住刚才的选择
      settings.applyUiStyle(UiStyle.material3);
      expect(settings.activeColorStyle, ColorStyle.fidelity);

      // M3 毛玻璃与悬浮底栏独立持久化，不污染 Prism
      expect(settings.m3GlassMode, M3GlassMode.subtle);
      expect(
        settings.m3GlassOpacity,
        closeTo(M3GlassConfig.defaultOpacity, 0.001),
      );
      expect(
        settings.m3GlassBlur,
        closeTo(M3GlassConfig.defaultBlurScale, 0.001),
      );
      expect(settings.m3DockLayout, M3DockLayout.fixed);
      settings.applyM3GlassPreset(M3GlassPreset.frosted);
      settings.applyM3GlassOpacity(0.68);
      settings.applyM3GlassBlur(1.2);
      settings.applyM3DockLayout(M3DockLayout.floating);

      // 冷启动读回依然各自独立
      final reloaded = BifuSettings(prefs);
      expect(reloaded.uiStyle, UiStyle.material3);
      expect(reloaded.colorStyle, ColorStyle.soft);
      expect(reloaded.m3ColorStyle, ColorStyle.fidelity);
      expect(reloaded.m3GlassMode, M3GlassMode.full);
      expect(reloaded.m3GlassOpacity, closeTo(0.68, 0.001));
      expect(reloaded.m3GlassBlur, closeTo(1.2, 0.001));
      expect(reloaded.m3DockLayout, M3DockLayout.floating);
      expect(reloaded.liquidGlass, LiquidGlassLevel.ultra);
      expect(reloaded.dockLayout, DockLayout.fixed);
    });
  });

  group('M3 视觉、材质、纯黑与对比度', () {
    testWidgets('M3 默认轻雾模式启用原生 BackdropFilter 且 LiquidGlassScope 为 false', (
      tester,
    ) async {
      final settings = await _pumpApp(
        tester,
        initialPrefs: {
          'ui_style': UiStyle.material3.index,
          'liquid_glass': LiquidGlassLevel.ultra.index,
        },
      );
      expect(settings.liquidGlass, LiquidGlassLevel.ultra);
      expect(settings.m3GlassMode, M3GlassMode.subtle);
      final ctx = tester.element(find.byType(AdaptiveShellScaffold));
      expect(LiquidGlassScope.of(ctx), isFalse);
      expect(find.byType(BackdropFilter), findsWidgets);
    });

    testWidgets('M3 关闭毛玻璃后零 BackdropFilter', (tester) async {
      await _pumpApp(
        tester,
        initialPrefs: {
          'ui_style': UiStyle.material3.index,
          'm3_glass_mode': M3GlassMode.off.indexValue,
          'liquid_glass': LiquidGlassLevel.ultra.index,
        },
      );
      final ctx = tester.element(find.byType(AdaptiveShellScaffold));
      expect(LiquidGlassScope.of(ctx), isFalse);
      expect(find.byType(BackdropFilter), findsNothing);
    });

    test('pure_black 在双风格深色下 surface 为纯黑，浅色不受影响', () {
      for (final uiStyle in UiStyle.values) {
        final dark = bifuTheme(
          brightness: Brightness.dark,
          accentArgb: defaultAccent.toARGB32(),
          style: uiStyle == UiStyle.material3
              ? ColorStyle.expressive
              : ColorStyle.soft,
          uiStyle: uiStyle,
          pureBlack: true,
        );
        expect(dark.colorScheme.surface, const Color(0xFF000000));

        final light = bifuTheme(
          brightness: Brightness.light,
          accentArgb: defaultAccent.toARGB32(),
          style: uiStyle == UiStyle.material3
              ? ColorStyle.expressive
              : ColorStyle.soft,
          uiStyle: uiStyle,
          pureBlack: true,
        );
        expect(light.colorScheme.surface, isNot(const Color(0xFF000000)));
      }
    });

    test('M3 背景图模式使用轻雾默认 5 阶 Tonal 色阶（0.56–0.88）', () {
      final theme = bifuTheme(
        brightness: Brightness.light,
        accentArgb: defaultAccent.toARGB32(),
        style: ColorStyle.expressive,
        uiStyle: UiStyle.material3,
        backdrop: true,
      );
      expect(theme.colorScheme.surface.a, closeTo(0.56, 0.01));
      expect(theme.colorScheme.surfaceContainerLow.a, closeTo(0.76, 0.01));
      expect(theme.colorScheme.surfaceContainer.a, closeTo(0.80, 0.01));
      expect(theme.colorScheme.surfaceContainerHigh.a, closeTo(0.84, 0.01));
      expect(theme.colorScheme.surfaceContainerHighest.a, closeTo(0.88, 0.01));
    });

    test('contrast_level 提升 M3 前景背景对比度', () {
      final std = bifuTheme(
        brightness: Brightness.light,
        accentArgb: defaultAccent.toARGB32(),
        style: ColorStyle.expressive,
        uiStyle: UiStyle.material3,
        contrastLevel: M3ContrastLevel.standard.value,
      ).colorScheme;
      final high = bifuTheme(
        brightness: Brightness.light,
        accentArgb: defaultAccent.toARGB32(),
        style: ColorStyle.expressive,
        uiStyle: UiStyle.material3,
        contrastLevel: M3ContrastLevel.high.value,
      ).colorScheme;
      double lumDiff(Color a, Color b) =>
          (a.computeLuminance() - b.computeLuminance()).abs();
      expect(
        lumDiff(high.onSurfaceVariant, high.surface),
        greaterThanOrEqualTo(lumDiff(std.onSurfaceVariant, std.surface)),
      );
    });

    testWidgets('M3 BifuSettingsGroup 渲染 2dp 缝隙分段圆角卡片且设置页可进入风格预览子页', (
      tester,
    ) async {
      final env = (await tester.runAsync(
        () => _createEnv(initialPrefs: {'ui_style': UiStyle.material3.index}),
      ))!;
      addTearDown(() {
        if (env.tmp.existsSync()) env.tmp.deleteSync(recursive: true);
      });
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _wrapPage(
          settings: env.settings,
          accounts: env.accounts,
          db: env.db,
          filter: env.filter,
          repo: env.repo,
          notices: env.notices,
          home: const SettingsPage(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('外观与布局'), findsOneWidget);
      expect(find.text('主题与外观'), findsOneWidget);
      expect(find.text('液态玻璃档位'), findsNothing);
      expect(
        find.byWidgetPredicate((w) => w is SizedBox && w.height == 2),
        findsWidgets,
      );

      await tester.tap(find.text('主题与外观'));
      await tester.pumpAndSettle();
      expect(find.byType(UiStyleSettingsPage), findsOneWidget);
      expect(find.text('Material 3 Expressive 实时预览'), findsOneWidget);

      await tester.tap(find.text('Prism 液态玻璃'));
      await tester.pumpAndSettle();
      expect(env.settings.uiStyle, UiStyle.prism);
      expect(find.text('Prism 液态玻璃 实时预览'), findsOneWidget);
    });
  });

  group('M3 底栏、平板侧栏与 reduce_motion', () {
    testWidgets('412dp / 360dp / 1.25x 大字号下均使用贴底标准栏且无溢出', (tester) async {
      for (final (size, scale) in const [
        (Size(412, 915), 1.0),
        (Size(360, 800), 1.0),
        (Size(412, 915), 1.25),
      ]) {
        await _pumpApp(
          tester,
          size: size,
          textScale: scale,
          initialPrefs: {'ui_style': UiStyle.material3.index},
        );
        final barRect = tester.getRect(find.byType(NavigationBar));
        expect(barRect.width, closeTo(size.width, 0.5));
        expect(find.byType(NavigationDock), findsNothing);
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('M3 悬浮胶囊底栏在 412dp / 360dp / 1.25x 大字号下均渲染且无溢出', (tester) async {
      for (final (size, scale) in const [
        (Size(412, 915), 1.0),
        (Size(360, 800), 1.0),
        (Size(412, 915), 1.25),
      ]) {
        await _pumpApp(
          tester,
          size: size,
          textScale: scale,
          initialPrefs: {
            'ui_style': UiStyle.material3.index,
            'm3_dock_layout': M3DockLayout.floating.indexValue,
          },
        );
        final bar = find.byType(M3FloatingNavigationBar);
        final barRect = tester.getRect(bar);
        expect(
          barRect.height,
          closeTo(NavigationDock.heightOf(tester.element(bar)), 0.5),
        );
        expect(barRect.width, closeTo(dockBarWidthFor(size.width, 4), 0.5));
        expect(barRect.center.dx, closeTo(size.width / 2, 0.5));
        expect(find.byType(NavigationDock), findsNothing);
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('双风格平板侧栏统一为 76dp 宽并带顶部快捷区', (tester) async {
      await _pumpApp(
        tester,
        size: const Size(1280, 800),
        initialPrefs: {'ui_style': UiStyle.material3.index},
      );
      final m3Rail = tester.getSize(find.byType(NavigationSidebar));
      expect(m3Rail.width, closeTo(m3RailCompactWidth, 0.5));

      await _pumpApp(
        tester,
        size: const Size(1280, 800),
        initialPrefs: {'ui_style': UiStyle.prism.index},
      );
      final prismRail = tester.getSize(find.byType(NavigationSidebar));
      expect(prismRail.width, closeTo(railCompactWidth, 0.5));
      expect(
        tester
            .widget<NavigationSidebar>(find.byType(NavigationSidebar))
            .leadingActions
            .length,
        3,
      );
    });

    testWidgets('M3 下开启 reduce_motion 时 disableAnimations 生效且无溢出', (
      tester,
    ) async {
      await _pumpApp(
        tester,
        size: const Size(412, 915),
        initialPrefs: {
          'ui_style': UiStyle.material3.index,
          'reduce_motion': true,
        },
      );
      final ctx = tester.element(find.byType(AdaptiveShellScaffold));
      expect(ctx.disableAnimations, isTrue);
      expect(tester.takeException(), isNull);
    });
  });

  group('Bifu 重点业务页 M3 Expressive 精修', () {
    testWidgets('ZhihuFeedCard M3 赞同胶囊按 Tonal 色阶渲染', (tester) async {
      final env = (await tester.runAsync(
        () => _createEnv(initialPrefs: {'ui_style': UiStyle.material3.index}),
      ))!;
      addTearDown(() {
        if (env.tmp.existsSync()) env.tmp.deleteSync(recursive: true);
      });

      const voted = ZhihuFeedItem(
        stableKey: 'a1',
        type: ZhihuItemType.answer,
        id: 1,
        questionId: 10,
        title: '测试问题',
        excerpt: '测试摘要',
        voteupCount: 42,
        voteState: VoteState.up,
      );
      await tester.pumpWidget(
        _wrapPage(
          settings: env.settings,
          accounts: env.accounts,
          db: env.db,
          filter: env.filter,
          repo: env.repo,
          notices: env.notices,
          home: Center(
            child: ZhihuFeedCard(item: voted, onTap: () {}, onVote: (_) {}),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final ctx = tester.element(find.byType(ZhihuFeedCard));
      final scheme = ctx.colorScheme;
      final surfaces = tester
          .widgetList<BifuTapSurface>(find.byType(BifuTapSurface))
          .toList();
      expect(
        surfaces.any((s) => s.fill == scheme.primaryContainer),
        isTrue,
        reason: '已赞同胶囊应采用 M3 primaryContainer',
      );
    });

    testWidgets('DiscoverPage M3 发现首页展示 M3SearchBar', (tester) async {
      final env = (await tester.runAsync(
        () => _createEnv(initialPrefs: {'ui_style': UiStyle.material3.index}),
      ))!;
      addTearDown(() {
        if (env.tmp.existsSync()) env.tmp.deleteSync(recursive: true);
      });
      await tester.pumpWidget(
        _wrapPage(
          settings: env.settings,
          accounts: env.accounts,
          db: env.db,
          filter: env.filter,
          repo: env.repo,
          notices: env.notices,
          home: const DiscoverPage(showBack: false),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(M3SearchBar), findsOneWidget);
    });

    testWidgets('QuestionPage M3 展示写回答 Extended FAB 且下滑后折叠', (tester) async {
      final env = (await tester.runAsync(
        () => _createEnv(
          initialPrefs: {'ui_style': UiStyle.material3.index},
          loggedIn: true,
        ),
      ))!;
      addTearDown(() {
        if (env.tmp.existsSync()) env.tmp.deleteSync(recursive: true);
      });
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _wrapPage(
          settings: env.settings,
          accounts: env.accounts,
          db: env.db,
          filter: env.filter,
          repo: env.repo,
          notices: env.notices,
          home: const QuestionPage(questionId: 1001, initialTitle: '测试问题'),
        ),
      );
      await tester.pumpAndSettle();

      final fabFinder = find.byKey(const ValueKey('question-write-answer-fab'));
      expect(fabFinder, findsOneWidget);
      expect(tester.widget<BifuGlassFab>(fabFinder).extended, isTrue);

      await tester.drag(find.byType(ListView), const Offset(0, -320));
      await tester.pumpAndSettle();
      expect(tester.widget<BifuGlassFab>(fabFinder).extended, isFalse);
    });

    testWidgets('ArticlePage M3 底部赞同条使用 Connected 按钮组', (tester) async {
      final env = (await tester.runAsync(
        () => _createEnv(initialPrefs: {'ui_style': UiStyle.material3.index}),
      ))!;
      addTearDown(() {
        if (env.tmp.existsSync()) env.tmp.deleteSync(recursive: true);
      });
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _wrapPage(
          settings: env.settings,
          accounts: env.accounts,
          db: env.db,
          filter: env.filter,
          repo: env.repo,
          notices: env.notices,
          home: const ArticlePage(
            type: ZhihuItemType.answer,
            id: 5001,
            initialTitle: '长文阅读测试问题',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('m3-connected-vote-group')),
        findsWidgets,
      );
      expect(
        find.ancestor(
          of: find.byKey(
            const ValueKey('answer-dock-bar'),
            skipOffstage: false,
          ),
          matching: find.byType(BifuSlideHidden),
        ),
        findsOneWidget,
      );
    });

    testWidgets('CommentPage M3 点回复条拉起 M3 ModalBottomSheet 回复面板', (
      tester,
    ) async {
      final env = (await tester.runAsync(
        () => _createEnv(
          initialPrefs: {'ui_style': UiStyle.material3.index},
          loggedIn: true,
        ),
      ))!;
      addTearDown(() {
        if (env.tmp.existsSync()) env.tmp.deleteSync(recursive: true);
      });
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _wrapPage(
          settings: env.settings,
          accounts: env.accounts,
          db: env.db,
          filter: env.filter,
          repo: env.repo,
          notices: env.notices,
          home: const CommentPage(
            contentType: ZhihuItemType.answer,
            contentId: 5001,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('m3-comment-reply-trigger')));
      await tester.pumpAndSettle();
      expect(find.text('发送'), findsOneWidget);
      expect(find.text('取消'), findsOneWidget);
    });
  });
}
