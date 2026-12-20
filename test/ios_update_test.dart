import 'dart:convert';
import 'dart:io';

import 'package:bifu/data/account_store.dart';
import 'package:bifu/data/client.dart';
import 'package:bifu/data/filter_engine.dart';
import 'package:bifu/data/local_db.dart';
import 'package:bifu/data/native_http.dart';
import 'package:bifu/data/notice_center.dart';
import 'package:bifu/data/repo.dart';
import 'package:bifu/data/settings.dart';
import 'package:bifu/data/update.dart';
import 'package:bifu/data/update_controller.dart';
import 'package:bifu/ui/localizations.dart';
import 'package:bifu/ui/pages/settings_page.dart';
import 'package:bifu/ui/theme.dart';
import 'package:bifu/ui/widgets/update_dialog.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _host(Widget child) {
  return PrismApp(
    theme: bifuTheme(brightness: Brightness.light, accentArgb: 0),
    localizationsDelegates: BifuUiLocalizations.delegates,
    supportedLocales: const [Locale('zh', 'CN')],
    locale: const Locale('zh', 'CN'),
    builder: (context, inner) => ViewScope(
      size: MediaQuery.sizeOf(context),
      isMobile: true,
      child: inner ?? const SizedBox.shrink(),
    ),
    home: child,
  );
}

String _releaseJson({required bool includeIpa}) {
  return jsonEncode([
    {
      'tag_name': 'v1.3.0',
      'prerelease': false,
      'draft': false,
      'html_url': 'https://github.com/ashshay/bifu/releases/tag/v1.3.0',
      'body': '- iOS 适配',
      'assets': [
        {
          'name': 'bifu-1.3.0-arm64.apk',
          'browser_download_url':
              'https://github.com/ashshay/bifu/releases/download/v1.3.0/bifu-1.3.0-arm64.apk',
          'size': 23068672,
        },
        if (includeIpa)
          {
            'name': 'Bifu-1.3.0-20-unsigned.ipa',
            'browser_download_url':
                'https://github.com/ashshay/bifu/releases/download/v1.3.0/Bifu-1.3.0-20-unsigned.ipa',
            'size': 15728640,
          },
      ],
    },
  ]);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = BifuNativeHttpAdapter.defaultChannel;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  group('iOS 更新解析', () {
    test('iOS 选 IPA 附件，不拿 Android APK 当安装包', () {
      final body = _releaseJson(includeIpa: true);
      final android = Updater.parseLatest(body, '1.2.0');
      expect(android, isNotNull);
      expect(android!.downloadUrl, endsWith('.apk'));
      expect(android.sizeLabel, '22 MB');

      final ios = Updater.parseLatest(body, '1.2.0', forIOS: true);
      expect(ios, isNotNull);
      expect(ios!.downloadUrl, endsWith('.ipa'));
      expect(ios.assetName, 'Bifu-1.3.0-20-unsigned.ipa');
      expect(ios.sizeLabel, '15 MB');

      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      expect(ios.canDownloadInApp, isFalse);
    });

    test('iOS 没有 IPA 附件时下载地址为空、不显示 Android 包大小', () {
      final body = _releaseJson(includeIpa: false);
      final ios = Updater.parseLatest(body, '1.2.0', forIOS: true);
      expect(ios, isNotNull);
      expect(ios!.downloadUrl, isEmpty);
      expect(ios.sizeLabel, isEmpty);
      expect(
        ios.targetReleaseUrl,
        'https://github.com/ashshay/bifu/releases/tag/v1.3.0',
      );
    });
  });

  test('iOS 检查更新走 bifu/http 原生通道并解析 IPA 安装包', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    SharedPreferences.setMockInitialValues({});
    final settings = BifuSettings(await SharedPreferences.getInstance());
    final captured = <Map<String, dynamic>>[];
    final releaseBody = _releaseJson(includeIpa: true);
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'request');
      final args = Map<String, dynamic>.from(call.arguments as Map);
      captured.add(args);
      return <String, dynamic>{
        'statusCode': 200,
        'reasonPhrase': 'OK',
        'headers': <String, List<String>>{
          'etag': ['"etag-bifu-1"'],
          'content-type': ['application/json; charset=utf-8'],
        },
        'body': Uint8List.fromList(utf8.encode(releaseBody)),
        'isRedirect': false,
        'redirects': <Map<String, dynamic>>[],
      };
    });

    final result = await Updater.checkForUpdate(
      settings: settings,
      force: true,
      currentVersionOverride: '1.2.0',
      nowMillis: 1234567890000,
    );

    expect(result.hasUpdate, isTrue);
    expect(result.error, isNull);
    expect(result.update!.version, '1.3.0');
    expect(result.update!.downloadUrl, endsWith('.ipa'));
    expect(result.update!.sizeLabel, '15 MB');
    expect(settings.updateEtag, '"etag-bifu-1"');
    expect(settings.updateCache, isNotEmpty);
    expect(captured, hasLength(1));
    expect(captured.single['method'], 'GET');
    expect(captured.single['url'], Updater.releasesUrl);
    final headers = Map<String, dynamic>.from(
      captured.single['headers'] as Map,
    );
    expect(headers['Accept'], 'application/vnd.github+json');
    expect(headers['User-Agent'], 'Bifu');
  });

  testWidgets('iOS 更新弹窗显示「前往发布页」且不承诺应用内安装', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      const sample = UpdateInfo(
        version: '1.3.0',
        tag: 'v1.3.0',
        notes: '- iOS 适配',
        pageUrl: 'https://github.com/ashshay/bifu/releases/tag/v1.3.0',
        downloadUrl:
            'https://github.com/ashshay/bifu/releases/download/v1.3.0/Bifu-1.3.0-20-unsigned.ipa',
        size: 15728640,
      );
      UpdateDialogResult? result;
      await tester.pumpWidget(
        _host(
          Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () async {
                  result = await showUpdateDialog(
                    context,
                    sample,
                    currentVersion: '1.2.0',
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('发现新版本 v1.3.0'), findsOneWidget);
      expect(find.text('当前版本 v1.2.0 · IPA 15 MB'), findsOneWidget);
      expect(find.text('前往发布页'), findsOneWidget);
      expect(find.text('下载并安装'), findsNothing);
      expect(find.textContaining('iOS 版不在应用内下载安装'), findsOneWidget);

      await tester.tap(find.text('前往发布页'));
      await tester.pumpAndSettle();
      expect(result, isNotNull);
      expect(result!.update, isTrue);
      expect(result!.openPage, isTrue);
      expect(result!.downloadStarted, isFalse);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('iOS 设置页隐藏 Android 专属通知行并切换强调色/更新文案', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;

    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = BifuSettings(prefs);
    final accounts = AccountStore(
      File('${Directory.systemTemp.path}/bifu_ios_settings_test.json'),
    );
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
      loaders: <NoticeKind, NoticeLoader>{},
    );
    final updater = UpdateController();
    addTearDown(() {
      notices.dispose();
      updater.dispose();
      client.close();
    });

    try {
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<LocalDb>.value(value: db),
            Provider<ZhihuRepo>.value(value: repo),
            ChangeNotifierProvider<BifuSettings>.value(value: settings),
            ChangeNotifierProvider<AccountStore>.value(value: accounts),
            ChangeNotifierProvider<FilterEngine>.value(value: filter),
            ChangeNotifierProvider<NoticeCenter>.value(value: notices),
            ChangeNotifierProvider<UpdateController>.value(value: updater),
          ],
          child: _host(const SettingsPage()),
        ),
      );
      await tester.pumpAndSettle();

      // 强调色默认档不再写 Android 专属的「跟随壁纸（Monet）」。
      expect(find.text('默认强调色（知乎蓝）'), findsOneWidget);
      expect(find.text('跟随壁纸（Monet）'), findsNothing);

      // 向下滚动检查通知与更新分区。
      final list = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
        find.text('GitHub 发布页'),
        400,
        scrollable: list,
      );
      await tester.pumpAndSettle();

      expect(find.text('发一条测试通知'), findsNothing);
      expect(find.text('系统通知'), findsNothing);
      expect(find.text('前往发布页获取未签名 IPA（需自签安装）'), findsOneWidget);
      expect(find.textContaining('应用内下载并安装'), findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
