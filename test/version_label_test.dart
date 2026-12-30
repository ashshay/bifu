import 'dart:io';

import 'package:bifu/data/account_store.dart';
import 'package:bifu/data/client.dart';
import 'package:bifu/data/filter_engine.dart';
import 'package:bifu/data/local_db.dart';
import 'package:bifu/data/notice_center.dart';
import 'package:bifu/data/repo.dart';
import 'package:bifu/data/settings.dart';
import 'package:bifu/data/update.dart';
import 'package:bifu/data/update_controller.dart';
import 'package:bifu/ui/localizations.dart';
import 'package:bifu/ui/pages/settings_update_page.dart';
import 'package:bifu/ui/theme.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<Widget> _host() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final settings = BifuSettings(prefs);
  final tmp = Directory.systemTemp.createTempSync('bifu_version_label_test_');
  addTearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });
  final accounts = AccountStore(File('${tmp.path}/accounts.json'));
  final db = LocalDb.inMemory();
  final filter = FilterEngine(db, settings);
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
  return MultiProvider(
    providers: [
      Provider<LocalDb>.value(value: db),
      Provider<ZhihuRepo>.value(value: repo),
      ChangeNotifierProvider<BifuSettings>.value(value: settings),
      ChangeNotifierProvider<AccountStore>.value(value: accounts),
      ChangeNotifierProvider<FilterEngine>.value(value: filter),
      ChangeNotifierProvider<NoticeCenter>.value(value: notices),
      ChangeNotifierProvider<UpdateController>.value(value: updater),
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
      home: const SettingsUpdatePage(),
    ),
  );
}

void main() {
  setUp(() {
    Updater.resetInstalledVersionForTest();
    PackageInfo.setMockInitialValues(
      appName: 'Bifu',
      packageName: 'com.bifu.app',
      version: '2.1.2',
      buildNumber: '23',
      buildSignature: '',
    );
  });

  tearDown(Updater.resetInstalledVersionForTest);

  testWidgets('设置-应用更新页显示安装包版本与构建号', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.runAsync(Updater.loadInstalledVersion);
    expect(Updater.versionLabel, '2.1.2（build 23）');
    expect(await Updater.currentVersion(), '2.1.2');

    await tester.pumpWidget(await _host());
    await tester.pumpAndSettle();

    expect(find.text('Bifu 2.1.2（build 23）'), findsOneWidget);
    expect(
      find.textContaining('当前版本 2.1.2（build 23）'),
      findsOneWidget,
    );
  });
}
