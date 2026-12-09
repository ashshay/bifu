/// 通知中心的聚合、未读、播报时机与落盘。
///
/// 全部用注入的 loader 跑，不碰知乎接口；账号用临时目录里的 [AccountStore]，
/// 免去真实登录。
library;

import 'dart:io';

import 'package:bifu/data/account_store.dart';
import 'package:bifu/data/models.dart';
import 'package:bifu/data/notice_center.dart';
import 'package:bifu/data/settings.dart';
import 'package:bifu/ui/localizations.dart';
import 'package:bifu/ui/pages/notice_center_page.dart';
import 'package:bifu/ui/theme.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

ZhihuNotificationItem _item(
  String id, {
  int time = 100,
  String name = '甲',
  String title = '回答标题',
  String body = '回复正文',
}) => ZhihuNotificationItem(
  id: id,
  title: title,
  body: body,
  createdTime: time,
  actorName: name,
  targetUrl: 'https://www.zhihu.com/question/1/answer/$id',
);

Future<AccountStore> _loggedInStore({String id = 'u1'}) async {
  final dir = await Directory.systemTemp.createTemp('bifu_notice_test');
  final store = await AccountStore.open(dir);
  await store.upsertAndActivate(
    ZhihuAccountSession(
      login: true,
      username: 'tester',
      cookies: const {'z_c0': 'fake'},
      profile: ZhihuAccountProfile(id: id, name: 'Tester $id', urlToken: id),
    ),
  );
  return store;
}

/// 默认只留「评论 / 赞同」两类开着，其余关掉，请求就只打这两路。
Future<BifuSettings> _settings(SharedPreferences prefs) async {
  final settings = BifuSettings(prefs);
  await settings.setNotifyFollows(false);
  await settings.setNotifyMessages(false);
  await settings.setNotifyFavorites(false);
  return settings;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('两类通知合成一条时间线，按时间倒序并各算未读', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = await _settings(prefs);
    final accounts = await _loggedInStore();
    final calls = <NoticeKind, int>{};
    final center = NoticeCenter(
      settings: settings,
      accounts: accounts,
      prefs: prefs,
      loaders: {
        NoticeKind.comment: () async {
          calls[NoticeKind.comment] = (calls[NoticeKind.comment] ?? 0) + 1;
          return (items: [_item('1', time: 300)], hasMore: false);
        },
        NoticeKind.like: () async {
          calls[NoticeKind.like] = (calls[NoticeKind.like] ?? 0) + 1;
          return (items: [_item('2', time: 200)], hasMore: false);
        },
      },
    );
    center.syncBackgroundSchedule = (_) async => true;
    addTearDown(center.dispose);

    await center.refresh(announce: false);

    expect(center.items.map((item) => item.id).toList(), [
      'comment:1',
      'like:2',
    ]);
    expect(center.items.first.kind, NoticeKind.comment);
    expect(center.unreadCount, 2);
    expect(center.unreadOf(NoticeKind.like), 1);
    expect(center.unreadOf(NoticeKind.follow), 0);
    expect(calls, {NoticeKind.comment: 1, NoticeKind.like: 1});
    expect(center.lastCheckedAt, isNotNull);
  });

  test('第一次拉取只落盘不播报，第二次的新通知才弹横幅与系统通知', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = await _settings(prefs);
    final accounts = await _loggedInStore();
    var comments = [_item('1', time: 300)];
    var headsUp = 0;
    var system = 0;
    final center = NoticeCenter(
      settings: settings,
      accounts: accounts,
      prefs: prefs,
      loaders: {
        NoticeKind.comment: () async => (items: comments, hasMore: false),
        NoticeKind.like: () async =>
            (items: <ZhihuNotificationItem>[], hasMore: false),
      },
    );
    center.syncBackgroundSchedule = (_) async => true;
    center.onHeadsUp = (_) => headsUp++;
    center.onSystemNotify = (_) => system++;
    addTearDown(center.dispose);

    // 首次：几条历史通知一起回来，静默落盘。
    await center.refresh();
    expect(center.items, hasLength(1));
    expect(headsUp, 0);
    expect(system, 0);

    // 第二次：多了一条新的，横幅与系统通知各一次。
    comments = [...comments, _item('3', time: 400, name: '乙')];
    await center.refresh();
    expect(center.items, hasLength(2));
    expect(headsUp, 1);
    expect(system, 1);
  });

  test('关掉系统通知后只弹横幅，不再推通知栏', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = await _settings(prefs);
    await settings.setNotifySystem(false);
    final accounts = await _loggedInStore();
    var comments = [_item('1', time: 300)];
    var headsUp = 0;
    var system = 0;
    final center = NoticeCenter(
      settings: settings,
      accounts: accounts,
      prefs: prefs,
      loaders: {
        NoticeKind.comment: () async => (items: comments, hasMore: false),
        NoticeKind.like: () async =>
            (items: <ZhihuNotificationItem>[], hasMore: false),
      },
    );
    center.syncBackgroundSchedule = (_) async => true;
    center.onHeadsUp = (_) => headsUp++;
    center.onSystemNotify = (_) => system++;
    addTearDown(center.dispose);

    await center.refresh();
    comments = [...comments, _item('9', time: 500)];
    await center.refresh();

    expect(headsUp, 1);
    expect(system, 0);
  });

  test('已读按 id 落盘，全部已读清空未读并回调清通知栏', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = await _settings(prefs);
    final accounts = await _loggedInStore();
    final center = NoticeCenter(
      settings: settings,
      accounts: accounts,
      prefs: prefs,
      loaders: {
        NoticeKind.comment: () async => (
          items: [_item('1', time: 300), _item('2', time: 100)],
          hasMore: false,
        ),
        NoticeKind.like: () async =>
            (items: <ZhihuNotificationItem>[], hasMore: false),
      },
    );
    center.syncBackgroundSchedule = (_) async => true;
    var cleared = 0;
    center.onClearSystemNotices = () => cleared++;
    addTearDown(center.dispose);

    await center.refresh(announce: false);
    expect(center.unreadCount, 2);

    expect(center.markSeen(center.items.first.id), isTrue);
    expect(center.unreadCount, 1);
    final key = 'notice_state_${accounts.activeAccountId}';
    expect(prefs.getString(key), contains(center.items.first.id));

    await center.markAllSeen();
    expect(center.unreadCount, 0);
    expect(cleared, 1);

    // 重新构造一个中心：同一份 prefs 里读回来仍是全部已读。
    final restored = NoticeCenter(
      settings: settings,
      accounts: accounts,
      prefs: prefs,
      loaders: {
        NoticeKind.comment: () async =>
            (items: <ZhihuNotificationItem>[], hasMore: false),
        NoticeKind.like: () async =>
            (items: <ZhihuNotificationItem>[], hasMore: false),
      },
    );
    restored.syncBackgroundSchedule = (_) async => true;
    addTearDown(restored.dispose);
    expect(restored.items, hasLength(2));
    expect(restored.unreadCount, 0);
  });

  test('关掉的分类不再发请求', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = await _settings(prefs);
    await settings.setNotifyLikes(false);
    final accounts = await _loggedInStore();
    var liked = 0;
    var commented = 0;
    final center = NoticeCenter(
      settings: settings,
      accounts: accounts,
      prefs: prefs,
      loaders: {
        NoticeKind.comment: () async {
          commented++;
          return (items: <ZhihuNotificationItem>[], hasMore: false);
        },
        NoticeKind.like: () async {
          liked++;
          return (items: <ZhihuNotificationItem>[], hasMore: false);
        },
      },
    );
    center.syncBackgroundSchedule = (_) async => true;
    addTearDown(center.dispose);

    await center.refresh(announce: false);

    expect(commented, 1);
    expect(liked, 0);
  });

  test('退出登录后清空，重登录再按新账号重读', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = await _settings(prefs);
    final accounts = await _loggedInStore();
    final center = NoticeCenter(
      settings: settings,
      accounts: accounts,
      prefs: prefs,
      loaders: {
        NoticeKind.comment: () async =>
            (items: [_item('1', time: 300)], hasMore: false),
        NoticeKind.like: () async =>
            (items: <ZhihuNotificationItem>[], hasMore: false),
      },
    );
    center.syncBackgroundSchedule = (_) async => true;
    addTearDown(center.dispose);

    await center.refresh(announce: false);
    expect(center.items, hasLength(1));

    await accounts.switchToGuest();
    await center.refresh(announce: false);
    expect(center.items, isEmpty);
    expect(center.unreadCount, 0);
    expect(center.lastCheckedAt, isNull);
  });

  test('后台调度跟着「登录 + 系统通知 + 任一分类」三件事走', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = await _settings(prefs);
    final accounts = await _loggedInStore();
    final scheduled = <int>[];
    final center = NoticeCenter(
      settings: settings,
      accounts: accounts,
      prefs: prefs,
      loaders: {
        NoticeKind.comment: () async =>
            (items: <ZhihuNotificationItem>[], hasMore: false),
        NoticeKind.like: () async =>
            (items: <ZhihuNotificationItem>[], hasMore: false),
      },
    );
    center.syncBackgroundSchedule = (minutes) async {
      scheduled.add(minutes);
      return true;
    };
    addTearDown(center.dispose);

    center.bootstrap();
    expect(scheduled.last, NotifyInterval.fifteen.minutes);

    await settings.setNotifySystem(false);
    expect(scheduled.last, 0);

    await settings.setNotifySystem(true);
    expect(scheduled.last, NotifyInterval.fifteen.minutes);
  });

  group('通知中心页', () {
    Future<void> pumpPage(
      WidgetTester tester, {
      required BifuSettings settings,
      required AccountStore accounts,
      required NoticeCenter center,
    }) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<BifuSettings>.value(value: settings),
            ChangeNotifierProvider<AccountStore>.value(value: accounts),
            ChangeNotifierProvider<NoticeCenter>.value(value: center),
          ],
          child: PrismApp(
            theme: bifuTheme(
              brightness: Brightness.light,
              accentArgb: 0xFF0066FF,
            ),
            liquidGlass: null,
            localizationsDelegates: BifuUiLocalizations.delegates,
            supportedLocales: const [Locale('zh', 'CN')],
            locale: const Locale('zh', 'CN'),
            // 与 app.dart 同款：prism_ui 的顶栏/底栏都从 ViewScope 判断手机布局。
            builder: (context, inner) => ViewScope(
              size: MediaQuery.sizeOf(context),
              isMobile: true,
              child: inner ?? const SizedBox.shrink(),
            ),
            home: const NoticeCenterPage(),
          ),
        ),
      );
      // 页面里挂着 Prism 的常驻动效，pumpAndSettle 等不到静止；固定推几帧即可。
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
    }

    testWidgets('未登录时给出登录入口', (tester) async {
      // testWidgets 跑在 fake async 里，真实 IO（临时目录、prefs 落盘）必须放进
      // runAsync，否则这一行永远等不到事件循环。
      final env = await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final settings = await _settings(prefs);
        final accounts = await AccountStore.open(
          await Directory.systemTemp.createTemp('bifu_notice_ui_guest'),
        );
        return (prefs: prefs, settings: settings, accounts: accounts);
      });
      final accounts = env!.accounts;
      final center = NoticeCenter(
        settings: env.settings,
        accounts: accounts,
        prefs: env.prefs,
        loaders: <NoticeKind, NoticeLoader>{},
      );
      center.syncBackgroundSchedule = (_) async => true;
      addTearDown(center.dispose);

      await pumpPage(
        tester,
        settings: env.settings,
        accounts: accounts,
        center: center,
      );

      expect(find.text('登录后才有通知'), findsOneWidget);
      expect(find.text('前往登录'), findsOneWidget);
    });

    testWidgets('点分类胶囊只留那一类', (tester) async {
      final env = await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final settings = await _settings(prefs);
        final accounts = await _loggedInStore();
        return (prefs: prefs, settings: settings, accounts: accounts);
      });
      final accounts = env!.accounts;
      final center = NoticeCenter(
        settings: env.settings,
        accounts: accounts,
        prefs: env.prefs,
        loaders: {
          NoticeKind.comment: () async => (
            items: [_item('1', time: 300, name: '甲')],
            hasMore: false,
          ),
          NoticeKind.like: () async => (
            items: [_item('2', time: 200, name: '乙')],
            hasMore: false,
          ),
        },
      );
      center.syncBackgroundSchedule = (_) async => true;
      addTearDown(center.dispose);

      await pumpPage(
        tester,
        settings: env.settings,
        accounts: accounts,
        center: center,
      );

      expect(find.text('甲'), findsOneWidget);
      expect(find.text('乙'), findsOneWidget);

      // 胶囊上的「赞同」是唯一的同字文案：卡片里写的是「赞同了你的内容」。
      await tester.tap(find.text('赞同'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('乙'), findsOneWidget);
      expect(find.text('甲'), findsNothing);
    });

    testWidgets('左右滑页面胶囊跟着切', (tester) async {
      final env = await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final settings = await _settings(prefs);
        final accounts = await _loggedInStore();
        return (prefs: prefs, settings: settings, accounts: accounts);
      });
      final center = NoticeCenter(
        settings: env!.settings,
        accounts: env.accounts,
        prefs: env.prefs,
        loaders: {
          NoticeKind.comment: () async => (
            items: [_item('1', time: 300, name: '甲')],
            hasMore: false,
          ),
          NoticeKind.like: () async => (
            items: [_item('2', time: 200, name: '乙')],
            hasMore: false,
          ),
        },
      );
      center.syncBackgroundSchedule = (_) async => true;
      addTearDown(center.dispose);

      await pumpPage(
        tester,
        settings: env.settings,
        accounts: env.accounts,
        center: center,
      );

      // 「全部」页：两条都在。
      expect(find.text('甲'), findsOneWidget);
      expect(find.text('乙'), findsOneWidget);

      // 往左滑一页到「评论」：只剩评论那条。
      await tester.fling(find.byType(PageView), const Offset(-420, 0), 1200);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('甲'), findsOneWidget);
      expect(find.text('乙'), findsNothing);
    });
  });
}
