import 'dart:convert';
import 'dart:io';

import 'package:bifu/data/native_channels.dart';
import 'package:bifu/data/settings.dart';
import 'package:bifu/data/update.dart';
import 'package:bifu/data/update_controller.dart';
import 'package:bifu/ui/localizations.dart';
import 'package:bifu/ui/theme.dart';
import 'package:bifu/ui/widgets/update_dialog.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';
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

void main() {
  group('Bifu 更新解析与版本比较', () {
    test('挑出更高正式版，跳过草稿与预发布，优先匹配 arm64 APK', () {
      final body = jsonEncode([
        {
          'tag_name': 'v1.1.0-beta.1',
          'prerelease': true,
          'draft': false,
          'html_url':
              'https://github.com/ashshay/bifu/releases/tag/v1.1.0-beta.1',
          'body': '测试版',
        },
        {
          'tag_name': 'v1.2.0',
          'prerelease': false,
          'draft': true,
          'html_url': 'https://github.com/ashshay/bifu/releases/tag/v1.2.0',
          'body': '草稿',
        },
        {
          'tag_name': 'v1.0.5',
          'prerelease': false,
          'draft': false,
          'html_url': 'https://github.com/ashshay/bifu/releases/tag/v1.0.5',
          'body': '## 更新内容\n- 新增自动检查更新\n- 优化性能',
          'assets': [
            {
              'name': 'bifu-1.0.5-x86_64.apk',
              'browser_download_url':
                  'https://github.com/ashshay/bifu/releases/download/v1.0.5/bifu-1.0.5-x86_64.apk',
              'size': 24000000,
            },
            {
              'name': 'bifu-1.0.5-arm64.apk',
              'browser_download_url':
                  'https://github.com/ashshay/bifu/releases/download/v1.0.5/bifu-1.0.5-arm64.apk',
              'digest': 'sha256:${'a' * 64}',
              'size': 22020096,
            },
          ],
        },
        {
          'tag_name': 'v1.0.4',
          'prerelease': false,
          'draft': false,
          'html_url': 'https://github.com/ashshay/bifu/releases/tag/v1.0.4',
          'body': '当前版',
        },
      ]);

      final found = Updater.parseLatest(body, '1.0.4');
      expect(found, isNotNull);
      expect(found!.version, '1.0.5');
      expect(found.downloadUrl, contains('arm64.apk'));
      expect(found.assetName, 'bifu-1.0.5-arm64.apk');
      expect(found.sha256, 'a' * 64);
      expect(found.canDownloadInApp, isTrue);
      expect(found.sizeLabel, '21 MB');
      expect(
        found.targetReleaseUrl,
        'https://github.com/ashshay/bifu/releases/tag/v1.0.5',
      );
      expect(Updater.parseLatest(body, '1.0.5'), isNull);

      final notes = Updater.plainReleaseNotes(found.notes);
      expect(notes, '更新内容\n· 新增自动检查更新\n· 优化性能');
    });

    test('单条 release 没有 APK 附件仍返回有效 pageUrl', () {
      final body = jsonEncode({
        'tag_name': 'v1.0.5',
        'prerelease': false,
        'draft': false,
        'html_url': 'https://github.com/ashshay/bifu/releases/tag/v1.0.5',
        'body': '纯说明发布',
        'assets': [],
      });
      final found = Updater.parseLatest(body, '1.0.4');
      expect(found, isNotNull);
      expect(found!.downloadUrl, isEmpty);
      expect(found.canDownloadInApp, isFalse);
      expect(found.sha256, isEmpty);
      expect(
        found.targetReleaseUrl,
        'https://github.com/ashshay/bifu/releases/tag/v1.0.5',
      );
    });

    test('缓存命中时遵守自动开关与「不再提醒」记录', () async {
      final now = DateTime(2026, 11, 26, 22).millisecondsSinceEpoch;
      final cachedJson = jsonEncode([
        {
          'tag_name': 'v1.0.5',
          'prerelease': false,
          'draft': false,
          'html_url': 'https://github.com/ashshay/bifu/releases/tag/v1.0.5',
          'body': '- 新增自动检查更新',
        },
      ]);
      SharedPreferences.setMockInitialValues({
        'auto_check_update': true,
        'update_checked_at': now - 60 * 1000,
        'update_cache': cachedJson,
      });
      final prefs = await SharedPreferences.getInstance();
      final settings = BifuSettings(prefs);

      final first = await Updater.checkForUpdate(
        settings: settings,
        currentVersionOverride: '1.0.4',
        nowMillis: now,
      );
      expect(first.hasUpdate, isTrue);
      expect(first.shouldPrompt, isTrue);

      settings.applySkippedUpdate('1.0.5');
      final skipped = await Updater.checkForUpdate(
        settings: settings,
        currentVersionOverride: '1.0.4',
        nowMillis: now,
      );
      expect(skipped.hasUpdate, isTrue);
      expect(skipped.skipped, isTrue);
      expect(skipped.shouldPrompt, isFalse);

      settings.applyAutoCheckUpdate(false);
      final disabled = await Updater.checkForUpdate(
        settings: settings,
        currentVersionOverride: '1.0.4',
        nowMillis: now,
      );
      expect(disabled.hasUpdate, isFalse);
      expect(disabled.shouldPrompt, isFalse);
    });
  });

  group('Bifu 更新弹窗与应用内安装', () {
    const sample = UpdateInfo(
      version: '1.0.5',
      tag: 'v1.0.5',
      notes: '- 自动检查更新\n- 性能优化',
      pageUrl: 'https://github.com/ashshay/bifu/releases/tag/v1.0.5',
      downloadUrl: 'https://example.com/bifu-1.0.5-arm64.apk',
      assetName: 'bifu-1.0.5-arm64.apk',
      size: 22276842,
    );

    // 目录与文件读写都在 FakeAsync 之外的 setUp 里做，测试体里只用同步 IO。
    late Directory dir;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('bifu_dialog_test_');
    });

    tearDown(() async {
      if (dir.existsSync()) await dir.delete(recursive: true);
    });

    UpdateController makeController({void Function(String path)? onInstall}) {
      final controller = UpdateController(
        directoryResolver: () async => Directory('${dir.path}/updates'),
        installer: (path) async {
          onInstall?.call(path);
          return const ApkInstallResult(ApkInstallResult.started);
        },
        inspector: (_) async => null,
        permissionOpener: () async => true,
        currentVersion: () async => '1.0.4',
      );
      addTearDown(controller.dispose);
      return controller;
    }

    /// 往缓存目录塞一个「已下好」的 1.0.5 安装包 + 元数据。
    void seedReadyApk() {
      final updates = Directory('${dir.path}/updates')
        ..createSync(recursive: true);
      final apk = File('${updates.path}/bifu-v1.0.5-arm64.apk')
        ..writeAsBytesSync(<int>[0x50, 0x4b, 0x03, 0x04, 1, 2, 3, 4]);
      File('${apk.path}.json').writeAsStringSync(
        jsonEncode({
          'version': '1.0.5',
          'tag': 'v1.0.5',
          'notes': '- 自动检查更新',
          'pageUrl': 'https://github.com/ashshay/bifu/releases/tag/v1.0.5',
          'downloadUrl': 'https://example.com/bifu-1.0.5-arm64.apk',
          'assetName': 'bifu-1.0.5-arm64.apk',
        }),
      );
    }

    Future<void> openDialog(
      WidgetTester tester,
      UpdateInfo info,
      UpdateController controller,
      void Function(UpdateDialogResult?) onResult, {
      bool showDontRemind = true,
    }) async {
      await tester.pumpWidget(
        _host(
          Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () async {
                  onResult(
                    await showUpdateDialog(
                      context,
                      info,
                      currentVersion: '1.0.4',
                      showDontRemind: showDontRemind,
                      controller: controller,
                    ),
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
    }

    testWidgets('默认展示版本、体积与「下载并安装」，点稍后返回 update=false', (tester) async {
      final controller = makeController();
      UpdateDialogResult? result;
      await openDialog(tester, sample, controller, (value) => result = value);

      expect(find.text('发现新版本 v1.0.5'), findsOneWidget);
      expect(find.text('当前版本 v1.0.4 · 安装包 21 MB'), findsOneWidget);
      expect(find.text('下载并安装'), findsOneWidget);
      expect(find.text('此版本不再提醒'), findsOneWidget);

      await tester.tap(find.text('稍后'));
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.update, isFalse);
      expect(result!.dontRemind, isFalse);
    });

    testWidgets('勾选「此版本不再提醒」后点稍后返回 dontRemind=true', (tester) async {
      final controller = makeController();
      UpdateDialogResult? result;
      await openDialog(tester, sample, controller, (value) => result = value);

      await tester.tap(find.text('此版本不再提醒'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('稍后'));
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.update, isFalse);
      expect(result!.dontRemind, isTrue);
    });

    testWidgets('安装包已就绪时点「立即安装」交给系统安装器并返回 update=true', (tester) async {
      seedReadyApk();
      final installed = <String>[];
      final controller = makeController(onInstall: installed.add);
      await controller.restore();
      expect(controller.isReady, isTrue, reason: controller.error ?? '');

      UpdateDialogResult? result;
      await openDialog(
        tester,
        sample,
        controller,
        (value) => result = value,
        showDontRemind: false,
      );

      expect(find.textContaining('安装包已就绪'), findsOneWidget);
      expect(find.text('立即安装'), findsOneWidget);

      await tester.tap(find.text('立即安装'));
      await tester.pumpAndSettle();

      expect(installed.length, 1);
      expect(installed.single, endsWith('bifu-v1.0.5-arm64.apk'));
      expect(result, isNotNull);
      expect(result!.update, isTrue);
      expect(controller.isReady, isTrue, reason: '安装器起来后包还留着，可重复安装');
    });

    testWidgets('附件缺失时主按钮变成「去 GitHub 下载」', (tester) async {
      const noAsset = UpdateInfo(
        version: '1.0.5',
        tag: 'v1.0.5',
        notes: '只有说明没有附件',
        pageUrl: 'https://github.com/ashshay/bifu/releases/tag/v1.0.5',
      );
      final controller = makeController();
      UpdateDialogResult? result;
      await openDialog(tester, noAsset, controller, (value) => result = value);

      expect(find.text('去 GitHub 下载'), findsOneWidget);
      expect(find.text('下载并安装'), findsNothing);
      expect(find.textContaining('没有提供 APK 附件'), findsOneWidget);

      // 弹窗只负责把「要去发布页」这件事交回调用方，不在自己身上推路由。
      await tester.tap(find.text('去 GitHub 下载'));
      await tester.pumpAndSettle();
      expect(result?.openPage, isTrue);
      expect(result?.update, isFalse);
    });
  });
}
