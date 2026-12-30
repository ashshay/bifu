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
import 'package:bifu/ui/localizations.dart';
import 'package:bifu/ui/pages/onboarding_page.dart';
import 'package:bifu/ui/pages/settings_page.dart';
import 'package:bifu/ui/theme.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _QuietRepo extends ZhihuRepo {
  _QuietRepo({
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
  Future<List<ZhihuHotSearchWord>> fetchHotSearch() async => const [];
}

Future<
  ({
    BifuSettings settings,
    AccountStore accounts,
    LocalDb db,
    FilterEngine filter,
    ZhihuRepo repo,
    NoticeCenter notices,
  })
>
_pumpApp(
  WidgetTester tester, {
  Size size = const Size(412, 915),
  Map<String, Object> initialPrefs = const {},
  bool loggedIn = false,
}) async {
  SharedPreferences.setMockInitialValues({
    'community_group_prompt_seen': true,
    'notify_interval': 0,
    'auto_check_update': false,
    ...initialPrefs,
  });
  final prefs = await SharedPreferences.getInstance();
  final settings = BifuSettings(prefs);
  final tmp = Directory.systemTemp.createTempSync('bifu_v2_onboarding_test_');
  final accounts = AccountStore(File('${tmp.path}/accounts.json'));
  if (loggedIn) {
    await tester.runAsync(
      () => accounts.upsertAndActivate(
        const ZhihuAccountSession(
          login: true,
          username: 'reader',
          cookies: {'z_c0': 'ok'},
          profile: ZhihuAccountProfile(
            id: 'u_reader',
            name: '测试读者',
            urlToken: 'reader',
          ),
        ),
      ),
    );
  }
  final db = LocalDb.inMemory();
  final filter = FilterEngine(db, settings);
  await tester.runAsync(filter.init);
  final repo = _QuietRepo(
    client: ZhihuHttpClient(accounts),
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

  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    if (tmp.existsSync()) {
      try {
        tmp.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows 临时句柄未释放时忽略
      }
    }
    tester.view.reset();
  });

  await tester.pumpWidget(
    BifuApp(
      key: UniqueKey(),
      settings: settings,
      accounts: accounts,
      db: db,
      filter: filter,
      repo: repo,
      notices: notices,
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  return (
    settings: settings,
    accounts: accounts,
    db: db,
    filter: filter,
    repo: repo,
    notices: notices,
  );
}

void main() {
  testWidgets('新装与 1.x 旧数据未看过时均进入 4 屏欢迎页，第 2 屏直选 M3 立即生效', (tester) async {
    final env = await _pumpApp(
      tester,
      initialPrefs: {
        'color_style': ColorStyle.soft.index,
        'dock_layout': DockLayout.fixed.index,
      },
    );
    expect(find.byType(OnboardingPage), findsOneWidget);
    expect(find.text('欢迎来到 Bifu 2.0'), findsOneWidget);

    await tester.tap(find.text('开始探索 2.0'));
    await tester.pumpAndSettle();
    expect(find.text('选择你喜欢的设计语言'), findsOneWidget);

    await tester.tap(find.text('Material 3 Expressive'));
    await tester.pumpAndSettle();
    expect(env.settings.uiStyle, UiStyle.material3);
    expect(env.settings.activeColorStyle, ColorStyle.expressive);
    expect(env.settings.colorStyle, ColorStyle.soft);
    expect(env.settings.dockLayout, DockLayout.fixed);

    await tester.tap(find.text('下一步'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('下一步'));
    await tester.pumpAndSettle();
    expect(find.text('先登录账号再进入'), findsOneWidget);

    await tester.tap(find.text('进入 Bifu 2.0'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(env.settings.v2WelcomeShown, isTrue);
    expect(find.byType(OnboardingPage), findsNothing);
  });

  testWidgets('右上角跳过严格保留默认 Prism 并记录 v2_welcome_shown', (tester) async {
    final env = await _pumpApp(tester);
    expect(find.byType(OnboardingPage), findsOneWidget);

    await tester.tap(find.text('开始探索 2.0'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Material 3 Expressive'));
    await tester.pumpAndSettle();
    expect(env.settings.uiStyle, UiStyle.material3);

    await tester.tap(find.text('跳过'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(env.settings.v2WelcomeShown, isTrue);
    expect(env.settings.uiStyle, UiStyle.prism);
  });

  testWidgets('已登录态第 4 屏自动隐藏「先登录账号再进入」', (tester) async {
    await _pumpApp(tester, loggedIn: true);
    await tester.tap(find.text('开始探索 2.0'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('下一步'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('下一步'));
    await tester.pumpAndSettle();
    expect(find.text('进入 Bifu 2.0'), findsOneWidget);
    expect(find.text('先登录账号再进入'), findsNothing);
  });

  testWidgets('设置页可随时重新打开「重温 2.0 欢迎页与使用指南」', (tester) async {
    SharedPreferences.setMockInitialValues({
      'v2_welcome_shown': true,
      'community_group_prompt_seen': true,
      'notify_interval': 0,
      'auto_check_update': false,
    });
    final prefs = await SharedPreferences.getInstance();
    final settings = BifuSettings(prefs);
    final tmp = Directory.systemTemp.createTempSync('bifu_revisit_v2_');
    addTearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });
    final accounts = AccountStore(File('${tmp.path}/accounts.json'));
    final db = LocalDb.inMemory();
    final filter = FilterEngine(db, settings);
    await tester.runAsync(filter.init);
    final repo = _QuietRepo(
      client: ZhihuHttpClient(accounts),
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
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MultiProvider(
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
        ],
        child: PrismApp(
          theme: bifuTheme(brightness: Brightness.light, accentArgb: 0),
          localizationsDelegates: BifuUiLocalizations.delegates,
          supportedLocales: const [Locale('zh', 'CN')],
          locale: const Locale('zh', 'CN'),
          builder: (context, inner) => ViewScope(
            size: const Size(412, 915),
            isMobile: true,
            child: inner ?? const SizedBox.shrink(),
          ),
          home: const SettingsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 2.0 欢迎页入口已收口到「关于 Bifu」。
    await tester.scrollUntilVisible(
      find.text('关于 Bifu'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('关于 Bifu'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('重温 2.0 欢迎页与使用指南'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('重温 2.0 欢迎页与使用指南'));
    await tester.pumpAndSettle();
    expect(find.byType(OnboardingPage), findsOneWidget);
    expect(find.text('欢迎来到 Bifu 2.0'), findsOneWidget);
  });

  testWidgets('四个标准视口（412×915 / 915×412 / 800×1280 / 1280×800）零溢出', (
    tester,
  ) async {
    for (final size in const [
      Size(412, 915),
      Size(915, 412),
      Size(800, 1280),
      Size(1280, 800),
    ]) {
      await _pumpApp(tester, size: size);
      for (var step = 0; step < 3; step++) {
        expect(tester.takeException(), isNull, reason: 'step $step @ $size');
        await tester.tap(find.text(step == 0 ? '开始探索 2.0' : '下一步'));
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull, reason: 'step 3 @ $size');
    }
  });
}
