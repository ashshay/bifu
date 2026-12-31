import 'dart:io';

import 'package:bifu/data/account_store.dart';
import 'package:bifu/data/client.dart';
import 'package:bifu/data/filter_engine.dart';
import 'package:bifu/data/local_db.dart';
import 'package:bifu/data/notice_center.dart';
import 'package:bifu/data/repo.dart';
import 'package:bifu/data/settings.dart';
import 'package:bifu/data/update_controller.dart';
import 'package:bifu/ui/localizations.dart';
import 'package:bifu/ui/pages/about_page.dart';
import 'package:bifu/ui/pages/background_settings_page.dart';
import 'package:bifu/ui/pages/blocklist_page.dart';
import 'package:bifu/ui/pages/font_settings_page.dart';
import 'package:bifu/ui/pages/settings_browse_page.dart';
import 'package:bifu/ui/pages/settings_comment_page.dart';
import 'package:bifu/ui/pages/settings_data_page.dart';
import 'package:bifu/ui/pages/settings_interaction_page.dart';
import 'package:bifu/ui/pages/settings_layout_page.dart';
import 'package:bifu/ui/pages/settings_notice_page.dart';
import 'package:bifu/ui/pages/settings_page.dart';
import 'package:bifu/ui/pages/settings_update_page.dart';
import 'package:bifu/ui/pages/ui_style_settings_page.dart';
import 'package:bifu/ui/theme.dart';
import 'package:bifu/ui/widgets/common.dart';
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
    required this.updater,
  });

  final BifuSettings settings;
  final AccountStore accounts;
  final LocalDb db;
  final FilterEngine filter;
  final ZhihuRepo repo;
  final NoticeCenter notices;
  final UpdateController updater;
}

Future<_Env> _createEnv() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final settings = BifuSettings(prefs);
  final tmp = Directory.systemTemp.createTempSync('bifu_settings_hierarchy_');
  addTearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });
  final accounts = AccountStore(File('${tmp.path}/accounts.json'));
  final db = LocalDb.inMemory();
  final filter = FilterEngine(db, settings);
  await filter.init();
  final client = ZhihuHttpClient(accounts);
  final repo = ZhihuRepo(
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
  final updater = UpdateController();
  addTearDown(() {
    notices.dispose();
    updater.dispose();
    client.close();
  });
  return _Env(
    settings: settings,
    accounts: accounts,
    db: db,
    filter: filter,
    repo: repo,
    notices: notices,
    updater: updater,
  );
}

Widget _host(_Env env, Widget home) {
  return MultiProvider(
    providers: [
      Provider<LocalDb>.value(value: env.db),
      Provider<ZhihuRepo>.value(value: env.repo),
      ChangeNotifierProvider<BifuSettings>.value(value: env.settings),
      ChangeNotifierProvider<AccountStore>.value(value: env.accounts),
      ChangeNotifierProvider<FilterEngine>.value(value: env.filter),
      ChangeNotifierProvider<NoticeCenter>.value(value: env.notices),
      ChangeNotifierProvider<UpdateController>.value(value: env.updater),
    ],
    child: PrismApp(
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
  );
}

Future<void> _reveal(WidgetTester tester, String text) async {
  await tester.scrollUntilVisible(
    find.text(text),
    220,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  expect(find.text(text), findsOneWidget);
}

/// 从头滚到底扫一遍，避免 ListView 把滚出视口的行回收后造成「找不到」的假阴性。
Future<bool> _pageContains(WidgetTester tester, String text) async {
  await tester.drag(find.byType(Scrollable).first, const Offset(0, 2400));
  await tester.pumpAndSettle();
  for (var i = 0; i < 14; i++) {
    if (find.text(text).evaluate().isNotEmpty) return true;
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -320));
    await tester.pumpAndSettle();
  }
  return false;
}

void main() {
  testWidgets('设置首页：账号卡 + 四组 13 行 + 拼音首字母搜索直达', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final env = await _createEnv();
    await tester.pumpWidget(_host(env, const SettingsPage()));
    await tester.pumpAndSettle();

    // 顶部账号卡（游客态）。
    expect(find.text('当前为游客模式，点此登录或管理多账号'), findsOneWidget);

    // 四组标题与 13 个入口全部存在。
    for (final label in const [
      '外观与布局',
      '主题与外观',
      '背景与头图',
      '字体与排版',
      '布局与导航',
      '内容与体验',
      '浏览与显示',
      '评论区样式',
      '互动与习惯',
      '屏蔽与净化',
      '通知与数据',
      '通知与提醒',
      '数据、缓存与网络',
      '系统与关于',
      '应用更新',
      '关于 Bifu',
      '捐赠与支持',
    ]) {
      await _reveal(tester, label);
    }

    // 搜索入口在顶栏 actions，进入后是 SearchField + 取消。
    await tester.tap(find.byKey(const ValueKey('settings-search-button')));
    await tester.pumpAndSettle();
    expect(find.byType(SearchField), findsOneWidget);
    expect(find.text('取消'), findsOneWidget);

    Future<void> search(String query) async {
      await tester.enterText(find.byType(SearchField), query);
      await tester.pumpAndSettle();
    }

    await search('zzzz');
    expect(find.text('没有匹配的设置项'), findsOneWidget);

    await search('hj');
    expect(find.text('正文行高'), findsOneWidget);

    await search('wt');
    expect(find.text('图片加载模式（省流 / 无图）'), findsOneWidget);

    await search('ch');
    expect(find.text('AMOLED 纯黑深色'), findsOneWidget);

    await search('pb');
    expect(find.text('屏蔽与净化'), findsWidgets);

    await search('tz');
    expect(find.text('通知与提醒'), findsWidgets);

    await search('bf');
    expect(find.text('导出配置备份（JSON）'), findsOneWidget);

    await search('gx');
    expect(find.text('应用更新'), findsWidgets);

    await search('pp');
    expect(find.text('回答正文样式'), findsOneWidget);

    // 空格分隔的多个词必须同时匹配。
    await search('pbms 平板');
    expect(find.text('平板模式'), findsOneWidget);

    await search('pbms');
    await tester.tap(find.text('平板模式'));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsLayoutPage), findsOneWidget);
    expect(find.text('屏幕形态'), findsOneWidget);
    expect(find.text('平板模式'), findsOneWidget);

    // 取消搜索会清空关键词并回到设置首页。
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.byType(SearchField), findsNothing);
    expect(find.text('主题与外观'), findsOneWidget);
  });

  testWidgets('二级页承载迁移后的设置在', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final env = await _createEnv();

    Future<void> open(Widget page) async {
      await tester.pumpWidget(_host(env, page));
      await tester.pumpAndSettle();
    }

    await open(const SettingsLayoutPage());
    await _reveal(tester, '平板模式');
    await _reveal(tester, '底栏样式');
    await _reveal(tester, '底栏液态玻璃样式');
    await _reveal(tester, '底栏「我的」显示头像');
    await _reveal(tester, '滚动时自动隐藏顶栏');
    await _reveal(tester, '滚动时自动隐藏底栏');
    await _reveal(tester, '顶栏不隐藏');
    await _reveal(tester, '预测性返回手势');

    await open(const SettingsBrowsePage());
    await _reveal(tester, '首页推荐源');
    await _reveal(tester, '游客模式推荐（防信息茧房）');
    await _reveal(tester, '刷新时保留旧帖');
    await _reveal(tester, '回答正文样式');
    await _reveal(tester, '沉浸式阅读');
    await _reveal(tester, '切换下一回答自动跳过已读');
    await _reveal(tester, '图片加载模式（省流 / 无图）');

    await open(const SettingsInteractionPage());
    await _reveal(tester, '正文双击操作');
    await _reveal(tester, '评论默认排序');
    await _reveal(tester, '无痕阅读');
    await _reveal(tester, '剪贴板知乎链接检测');

    await open(const SettingsCommentPage());
    await tester.pumpAndSettle();
    expect(find.text('卡片'), findsWidgets);
    expect(find.text('融合'), findsWidgets);
    expect(find.text('预览'), findsOneWidget);
  });

  testWidgets('通知 / 数据 / 更新 / 关于页承载迁移项', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final env = await _createEnv();

    Future<void> open(Widget page) async {
      await tester.pumpWidget(_host(env, page));
      await tester.pumpAndSettle();
    }

    await open(const SettingsNoticePage());
    await _reveal(tester, '通知中心');
    await _reveal(tester, '评论');
    await _reveal(tester, '赞同');
    await _reveal(tester, '关注');
    await _reveal(tester, '消息');
    await _reveal(tester, '收藏');
    await _reveal(tester, '前台横幅');
    await _reveal(tester, '系统通知');
    await _reveal(tester, '自动检查');
    await _reveal(tester, '发一条测试通知');

    await open(const SettingsDataPage());
    await _reveal(tester, '导出配置备份（JSON）');
    await _reveal(tester, '从 JSON 恢复配置备份');
    await _reveal(tester, '清除图片缓存');
    await _reveal(tester, '复制网络诊断');

    await open(const SettingsUpdatePage());
    await _reveal(tester, '自动检查更新');
    await _reveal(tester, '检查更新');
    await _reveal(tester, 'GitHub 发布页');

    await open(const AboutPage());
    await _reveal(tester, 'Bifu for Zhihu');
    await _reveal(tester, '重温 2.0 欢迎页与使用指南');
    await _reveal(tester, '项目主页（GitHub Pages）');
    await _reveal(tester, '开源协议');
  });

  testWidgets('主题外观 / 字体 / 背景头图 / 屏蔽页的条目归位', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final env = await _createEnv();

    Future<void> open(Widget page) async {
      await tester.pumpWidget(_host(env, page));
      await tester.pumpAndSettle();
    }

    await open(const UiStyleSettingsPage());
    await _reveal(tester, '深色模式');
    await _reveal(tester, '主题强调色');
    await _reveal(tester, '自定义调色盘');
    await _reveal(tester, '配色风格（Prism 独立存档）');
    await _reveal(tester, 'AMOLED 纯黑深色');
    await _reveal(tester, '对比度档位');
    await _reveal(tester, '液态玻璃档位');
    await _reveal(tester, '顶栏毛玻璃模糊');
    await _reveal(tester, '顶栏玻璃描边');
    await _reveal(tester, '界面圆角');
    await _reveal(tester, '减少界面动效');
    // 底栏 / 2.0 欢迎页已迁出本页。
    expect(await _pageContains(tester, '底栏样式'), isFalse);
    expect(await _pageContains(tester, 'M3 底栏形态'), isFalse);
    expect(await _pageContains(tester, '底栏液态玻璃样式'), isFalse);
    expect(await _pageContains(tester, '重温 2.0 欢迎页与使用指南'), isFalse);

    await open(const FontSettingsPage());
    await _reveal(tester, '正文行高');
    await _reveal(tester, '正文段间距');

    await open(const BackgroundSettingsPage());
    await tester.scrollUntilVisible(
      find.text('个人页头图').last,
      220,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('个人页头图'), findsNWidgets(2));
    expect(find.text('登录后可为自己的主页更换头图'), findsOneWidget);

    await open(const BlocklistPage());
    await _reveal(tester, '屏蔽知乎盐选付费内容');
    await _reveal(tester, '最低赞同数过滤');
    await _reveal(tester, '反向屏蔽模式（仅看被过滤项）');
    await _reveal(tester, '关键词 (0)');
    expect(find.byType(BifuCard), findsWidgets);
  });
}
