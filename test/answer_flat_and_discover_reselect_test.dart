import 'dart:io';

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
import 'package:bifu/ui/pages/settings_browse_page.dart';
import 'package:bifu/ui/shell.dart';
import 'package:bifu/ui/theme.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Env {
  _Env({
    required this.settings,
    required this.accounts,
    required this.db,
    required this.filter,
    required this.repo,
    required this.notices,
    required this.chrome,
    required this.updater,
  });

  final BifuSettings settings;
  final AccountStore accounts;
  final LocalDb db;
  final FilterEngine filter;
  final _FakeRepo repo;
  final NoticeCenter notices;
  final ChromeController chrome;
  final UpdateController updater;
}

class _FakeRepo extends ZhihuRepo {
  _FakeRepo({
    required super.client,
    required super.accounts,
    required super.settings,
    required super.db,
    required super.filter,
  });

  @override
  Future<ZhihuPageResult<ZhihuFeedItem>> fetchRecommend({
    String? nextUrl,
    RecommendMode? modeOverride,
    bool? guestOverride,
  }) async => const ZhihuPageResult(items: [], isEnd: true);

  @override
  Future<List<ZhihuHotSearchWord>> fetchHotSearch() async => const [
    ZhihuHotSearchWord(query: 'Flutter', displayQuery: 'Flutter 3.x'),
  ];

  @override
  Future<ZhihuContentDetail> fetchAnswerDetail(int answerId) async =>
      ZhihuContentDetail(
        type: ZhihuItemType.answer,
        id: answerId,
        questionId: 501,
        title: '卡片与平铺模式切换测试',
        contentHtml: '<p>这是第一段回答正文，用于对比卡片和平铺模式的边距与底色。</p>',
        author: const ZhihuAuthor(id: 'u1', name: '测试答主', urlToken: 'u1'),
        voteupCount: 42,
        commentCount: 2,
      );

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

Future<_Env> _createEnv({Map<String, Object> extraPrefs = const {}}) async {
  SharedPreferences.setMockInitialValues({
    'v2_welcome_shown': true,
    'community_group_prompt_seen': true,
    'notify_interval': 0,
    'auto_check_update': false,
    ...extraPrefs,
  });
  final prefs = await SharedPreferences.getInstance();
  final settings = BifuSettings(prefs);
  final tmp = Directory.systemTemp.createTempSync('bifu_flat_discover_');
  addTearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });
  final accounts = AccountStore(File('${tmp.path}/accounts.json'));
  final db = LocalDb.inMemory();
  final filter = FilterEngine(db, settings);
  await filter.init();
  final client = ZhihuHttpClient(accounts);
  final repo = _FakeRepo(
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
  final chrome = ChromeController();
  final updater = UpdateController();
  addTearDown(() {
    notices.dispose();
    updater.dispose();
    chrome.dispose();
    client.close();
  });
  return _Env(
    settings: settings,
    accounts: accounts,
    db: db,
    filter: filter,
    repo: repo,
    notices: notices,
    chrome: chrome,
    updater: updater,
  );
}

Widget _wrap(_Env env, Widget home) {
  return MultiProvider(
    providers: [
      Provider<LocalDb>.value(value: env.db),
      Provider<ZhihuRepo>.value(value: env.repo),
      ChangeNotifierProvider<BifuSettings>.value(value: env.settings),
      ChangeNotifierProvider<AccountStore>.value(value: env.accounts),
      ChangeNotifierProvider<FilterEngine>.value(value: env.filter),
      ChangeNotifierProvider<NoticeCenter>.value(value: env.notices),
      ChangeNotifierProvider<ChromeController>.value(value: env.chrome),
      ChangeNotifierProvider<UpdateController>.value(value: env.updater),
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
          size: MediaQuery.sizeOf(context),
          isMobile: true,
          child: child ?? const SizedBox.shrink(),
        ),
        home: home,
      ),
    ),
  );
}

void main() {
  test('AnswerBodyStyle 支持默认值、持久化与未知值兜底', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = BifuSettings(prefs);
    expect(settings.answerBodyStyle, AnswerBodyStyle.card);
    expect(settings.flatAnswerBody, isFalse);

    await settings.setAnswerBodyStyle(AnswerBodyStyle.flat);
    expect(settings.answerBodyStyle, AnswerBodyStyle.flat);
    expect(settings.flatAnswerBody, isTrue);

    final reloaded = BifuSettings(prefs);
    expect(reloaded.answerBodyStyle, AnswerBodyStyle.flat);
    expect(AnswerBodyStyle.fromKey('unknown'), AnswerBodyStyle.card);
  });

  testWidgets('浏览与显示设置页可切换回答正文样式为平铺', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final env = await _createEnv();
    await tester.pumpWidget(_wrap(env, const SettingsBrowsePage()));
    await tester.pumpAndSettle();

    final row = find.byKey(const ValueKey('settings-answer-body-style'));
    await tester.scrollUntilVisible(
      row,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('当前：卡片'), findsOneWidget);

    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.tap(find.text('平铺'));
    await tester.pumpAndSettle();

    expect(env.settings.answerBodyStyle, AnswerBodyStyle.flat);
    expect(find.textContaining('当前：平铺'), findsOneWidget);
  });

  testWidgets('ArticlePage 卡片与平铺模式切换：无卡片底色且左右边距更紧凑', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final env = await _createEnv();
    await tester.pumpWidget(
      _wrap(
        env,
        const ArticlePage(
          type: ZhihuItemType.answer,
          id: 801,
          initialTitle: '卡片与平铺模式切换测试',
          initialQuestionId: 501,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final bodyBox = find.byKey(const ValueKey('answer-body-container'));
    final bodyText = find.textContaining('这是第一段回答正文', findRichText: true);
    expect(bodyBox, findsOneWidget);
    expect(
      tester.widget<Container>(bodyBox).decoration,
      isA<ShapeDecoration>(),
    );
    expect(tester.getTopLeft(bodyText).dx, closeTo(34.0, 0.5));

    await env.settings.setAnswerBodyStyle(AnswerBodyStyle.flat);
    await tester.pumpAndSettle();

    final flatContainer = tester.widget<Container>(bodyBox);
    expect(flatContainer.decoration, isA<BoxDecoration>());
    final deco = flatContainer.decoration as BoxDecoration;
    expect(deco.color, isNull);
    expect(deco.border, isNotNull);
    expect(tester.getTopLeft(bodyText).dx, closeTo(16.0, 0.5));
    expect(find.byKey(const ValueKey('answer-card-actions')), findsOneWidget);
  });

  testWidgets('Prism 模式：处于发现页再次点击发现按钮显示顶栏并聚焦搜索框', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    // 关闭底栏随滚动隐藏，以便模拟「顶栏已隐藏但仍点击底栏发现按钮」的场景。
    final env = await _createEnv(
      extraPrefs: {'auto_hide_bottom_bar': false},
    );
    await tester.pumpWidget(_wrap(env, const BifuShell()));
    await tester.pumpAndSettle();

    final discoverTab = find.descendant(
      of: find.byType(NavigationDock),
      matching: find.text('发现'),
    );

    // 首次切到发现页：搜索框尚未聚焦
    await tester.tap(discoverTab);
    await tester.pumpAndSettle();

    final searchField = find.byKey(const ValueKey('discover-search-field'));
    expect(searchField, findsOneWidget);
    expect(tester.widget<TextField>(searchField).focusNode!.hasFocus, isFalse);

    // 模拟滚动隐藏顶栏后再点击「发现」
    env.chrome.setHidden(true);
    await tester.pumpAndSettle();

    await tester.tap(discoverTab);
    await tester.pumpAndSettle();

    expect(env.chrome.hidden, isFalse);
    expect(tester.widget<TextField>(searchField).focusNode!.hasFocus, isTrue);
  });

  testWidgets('M3 模式：处于发现页再次点击发现按钮展开搜索框，点取消收起', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final env = await _createEnv(
      extraPrefs: {'ui_style': UiStyle.material3.index},
    );
    await tester.pumpWidget(_wrap(env, const BifuShell()));
    await tester.pumpAndSettle();

    final discoverTab = find.descendant(
      of: find.byType(NavigationBar),
      matching: find.text('发现'),
    );

    // 首次切到发现页：展示「发现」标题与 M3SearchBar，尚未展开输入框
    await tester.tap(discoverTab);
    await tester.pumpAndSettle();

    final searchField = find.byKey(const ValueKey('discover-search-field'));
    expect(find.byType(M3SearchBar), findsOneWidget);
    expect(searchField, findsNothing);

    // 再次点击「发现」：展开并聚焦顶栏输入框，隐藏重复的 M3SearchBar
    await tester.tap(discoverTab);
    await tester.pumpAndSettle();

    expect(find.byType(M3SearchBar), findsNothing);
    expect(searchField, findsOneWidget);
    expect(tester.widget<TextField>(searchField).focusNode!.hasFocus, isTrue);
    expect(find.text('取消'), findsOneWidget);

    // 点取消收起回发现首页
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    expect(searchField, findsNothing);
    expect(find.byType(M3SearchBar), findsOneWidget);
  });

  testWidgets('平板侧栏：处于发现页再次点击发现按钮聚焦搜索框', (tester) async {
    tester.view.physicalSize = const Size(1024, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final env = await _createEnv();
    await tester.pumpWidget(_wrap(env, const BifuShell()));
    await tester.pumpAndSettle();

    final discoverRailItem = find.descendant(
      of: find.byType(NavigationSidebar),
      matching: find.text('发现'),
    );

    await tester.tap(discoverRailItem);
    await tester.pumpAndSettle();

    final searchField = find.byKey(const ValueKey('discover-search-field'));
    expect(searchField, findsOneWidget);
    expect(tester.widget<TextField>(searchField).focusNode!.hasFocus, isFalse);

    await tester.tap(discoverRailItem);
    await tester.pumpAndSettle();

    expect(tester.widget<TextField>(searchField).focusNode!.hasFocus, isTrue);
  });
}
