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
import 'package:bifu/ui/chrome.dart';
import 'package:bifu/ui/localizations.dart';
import 'package:bifu/ui/pages/home_page.dart';
import 'package:bifu/ui/theme.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingRepo extends ZhihuRepo {
  _RecordingRepo({
    required super.client,
    required super.accounts,
    required super.settings,
    required super.db,
    required super.filter,
  });

  int recommendCalls = 0;
  int followCalls = 0;
  int hotSearchCalls = 0;
  int userProfileCalls = 0;
  int userCreationsCalls = 0;

  @override
  Future<ZhihuPageResult<ZhihuFeedItem>> fetchRecommend({
    String? nextUrl,
    RecommendMode? modeOverride,
    bool? guestOverride,
  }) async {
    recommendCalls++;
    return const ZhihuPageResult(items: [], isEnd: true);
  }

  @override
  Future<ZhihuPageResult<ZhihuFeedItem>> fetchFollow({String? nextUrl}) async {
    followCalls++;
    return const ZhihuPageResult(items: [], isEnd: true);
  }

  @override
  Future<List<ZhihuHotSearchWord>> fetchHotSearch() async {
    hotSearchCalls++;
    return const [];
  }

  @override
  Future<ZhihuAuthor> fetchUserProfile(String tokenOrId) async {
    userProfileCalls++;
    return ZhihuAuthor(id: tokenOrId, name: '测试读者', urlToken: tokenOrId);
  }

  @override
  Future<ZhihuPageResult<ZhihuFeedItem>> fetchUserCreations({
    required String tokenOrId,
    required String tab,
    String? nextUrl,
  }) async {
    userCreationsCalls++;
    return const ZhihuPageResult(items: [], isEnd: true);
  }
}

void main() {
  testWidgets('冷启动仅拉取首页推荐，非当前页签按需激活，切号不触发隐藏页签请求', (tester) async {
    SharedPreferences.setMockInitialValues({
      'v2_welcome_shown': true,
      'community_group_prompt_seen': true,
      'notify_interval': 0,
      'auto_check_update': false,
    });
    final prefs = await SharedPreferences.getInstance();
    final settings = BifuSettings(prefs);
    final tmp = Directory.systemTemp.createTempSync('bifu_lazy_tabs_test_');
    final accounts = AccountStore(File('${tmp.path}/accounts.json'));
    await tester.runAsync(() async {
      await accounts.upsertAndActivate(
        const ZhihuAccountSession(
          login: true,
          username: 'reader1',
          cookies: {'z_c0': 'ok1'},
          profile: ZhihuAccountProfile(
            id: 'u_1',
            name: '读者一',
            urlToken: 'reader1',
          ),
        ),
      );
      await accounts.upsertAndActivate(
        const ZhihuAccountSession(
          login: true,
          username: 'reader2',
          cookies: {'z_c0': 'ok2'},
          profile: ZhihuAccountProfile(
            id: 'u_2',
            name: '读者二',
            urlToken: 'reader2',
          ),
        ),
      );
      await accounts.switchAccount('u_1');
    });

    final db = LocalDb.inMemory();
    final filter = FilterEngine(db, settings);
    await tester.runAsync(filter.init);
    final repo = _RecordingRepo(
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
    await tester.pumpAndSettle();

    expect(repo.recommendCalls, 1);
    expect(repo.followCalls, 0);
    expect(repo.hotSearchCalls, 0);
    expect(repo.userProfileCalls, 0);
    expect(repo.userCreationsCalls, 0);

    await tester.tap(find.text('发现'));
    await tester.pumpAndSettle();
    expect(repo.hotSearchCalls, 1);
    expect(repo.followCalls, 0);
    expect(repo.userProfileCalls, 0);

    await tester.tap(find.text('关注'));
    await tester.pumpAndSettle();
    expect(repo.followCalls, 1);
    expect(repo.userProfileCalls, 0);

    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();
    expect(repo.userProfileCalls, 1);
    expect(repo.userCreationsCalls, 1);

    // 切回首页后切换账号：只重拉当前首页，不触发后台隐藏页签重拉。
    await tester.tap(find.text('首页'));
    await tester.pumpAndSettle();
    await tester.runAsync(() => accounts.switchAccount('u_2'));
    await tester.pumpAndSettle();

    expect(repo.recommendCalls, 2);
    expect(repo.followCalls, 1);
    expect(repo.hotSearchCalls, 1);
    expect(repo.userProfileCalls, 1);
    expect(repo.userCreationsCalls, 1);
  });

  testWidgets('HomePage 首次加载完成后触发回调，推荐源弹窗正确标注 Android 为默认', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = BifuSettings(prefs);
    final tmp = Directory.systemTemp.createTempSync('bifu_home_default_test_');
    final accounts = AccountStore(File('${tmp.path}/accounts.json'));
    final db = LocalDb.inMemory();
    final filter = FilterEngine(db, settings);
    await tester.runAsync(filter.init);
    final repo = _RecordingRepo(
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
    var firstLoadDoneCount = 0;
    tester.view.physicalSize = const Size(412, 915);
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
      MultiProvider(
        providers: [
          Provider<ZhihuRepo>.value(value: repo),
          ChangeNotifierProvider<BifuSettings>.value(value: settings),
          ChangeNotifierProvider<FilterEngine>.value(value: filter),
          ChangeNotifierProvider<NoticeCenter>.value(value: notices),
          ChangeNotifierProvider<ChromeController>(
            create: (_) => ChromeController(),
          ),
        ],
        child: MediaQuery(
          data: const MediaQueryData(size: Size(412, 915)),
          child: PrismApp(
            theme: bifuTheme(brightness: Brightness.light, accentArgb: 0xFF0066FF),
            liquidGlass: null,
            localizationsDelegates: BifuUiLocalizations.delegates,
            supportedLocales: const [Locale('zh', 'CN')],
            locale: const Locale('zh', 'CN'),
            builder: (context, inner) => ViewScope(
              size: const Size(412, 915),
              isMobile: true,
              child: inner ?? const SizedBox.shrink(),
            ),
            home: HomePage(onFirstLoadComplete: () => firstLoadDoneCount++),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(firstLoadDoneCount, 1);

    await tester.tap(find.byTooltip('切换推荐模式'));
    await tester.pumpAndSettle();

    expect(find.text('x-zse-96 网页推荐流'), findsOneWidget);
    expect(find.text('模拟安卓端 topstory 接口（默认）'), findsOneWidget);
    expect(find.text('x-zse-96 网页推荐流（默认）'), findsNothing);
  });
}
