import 'dart:convert';
import 'dart:io';

import 'package:bifu/data/models.dart';
import 'package:bifu/data/monet_color.dart';
import 'package:bifu/data/settings.dart';
import 'package:bifu/ui/localizations.dart';
import 'package:bifu/ui/pages/background_settings_page.dart';
import 'package:bifu/ui/theme.dart';
import 'package:bifu/ui/widgets/app_background.dart';
import 'package:bifu/ui/widgets/profile_header.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/hct/hct.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 1×1 的合法 PNG：让 Image.file 有东西可解码，测试里不依赖真实相册。
const _onePixelPng =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUB'
    'AScY42YAAAAASUVORK5CYII=';

void main() {
  group('外观批次与自定义背景设置', () {
    test('默认值、敏感边界与落盘读回', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final s = BifuSettings(prefs);
      expect(s.colorStyle, ColorStyle.soft);
      expect(s.liquidGlass, LiquidGlassLevel.standard);
      expect(s.topBarGlassEdge, isFalse);
      expect(s.dockLayout, DockLayout.floating);
      expect(s.cornerScale, 1.0);
      expect(s.reduceMotion, isFalse);
      expect(s.autoHideBars, isTrue);
      expect(s.autoHideBottomBar, isTrue);
      expect(s.keepTopBar, isFalse);
      expect(s.accentPalette, isEmpty);
      expect(s.backgroundImagePath, isEmpty);
      expect(s.backgroundBlur, defaultBackgroundBlur);
      expect(s.backgroundMonet, isFalse);
      expect(s.backgroundSeed, 0);
      expect(s.profileCoverFor('42'), isEmpty);
      expect(s.profileCoverFor(''), isEmpty);

      s.applyColorStyle(ColorStyle.tinted);
      s.applyLiquidGlass(LiquidGlassLevel.ultra);
      s.applyTopBarGlassEdge(true);
      s.applyDockLayout(DockLayout.fixed);
      s.applyCornerScale(0.35);
      s.applyReduceMotion(true);
      s.applyAutoHideBars(false);
      s.applyAutoHideBottomBar(false);
      s.applyKeepTopBar(true);
      s.applyAccentPalette([0xFF112233, 0xFF112233, 0, accentHueCycle]);
      expect(s.accentPalette, [0xFF112233]);
      s.applyBackgroundImage('  /tmp/bg.jpg  ');
      expect(s.backgroundImagePath, '/tmp/bg.jpg');
      s.applyBackgroundBlur(99);
      expect(s.backgroundBlur, maxBackgroundBlur);
      s.applyBackgroundBlur(-3);
      expect(s.backgroundBlur, minBackgroundBlur);
      s.applyBackgroundBlur(18);
      s.applyBackgroundSeed(0x00123456);
      expect(s.backgroundSeed, 0xFF123456);
      s.applyBackgroundMonet(true);
      s.applyProfileCover('42', '/tmp/cover.jpg');
      expect(s.profileCoverFor('42'), '/tmp/cover.jpg');

      final reloaded = BifuSettings(prefs);
      expect(reloaded.colorStyle, ColorStyle.tinted);
      expect(reloaded.liquidGlass, LiquidGlassLevel.ultra);
      expect(reloaded.topBarGlassEdge, isTrue);
      expect(reloaded.dockLayout, DockLayout.fixed);
      expect(reloaded.cornerScale, 0.35);
      expect(reloaded.reduceMotion, isTrue);
      expect(reloaded.autoHideBars, isFalse);
      expect(reloaded.autoHideBottomBar, isFalse);
      expect(reloaded.keepTopBar, isTrue);
      expect(reloaded.accentPalette, [0xFF112233]);
      expect(reloaded.backgroundImagePath, '/tmp/bg.jpg');
      expect(reloaded.backgroundBlur, 18);
      expect(reloaded.backgroundMonet, isTrue);
      expect(reloaded.backgroundSeed, 0xFF123456);
      expect(reloaded.profileCoverFor('42'), '/tmp/cover.jpg');

      // 换背景图会作废旧种子；清除头图后读回为空。
      reloaded.applyBackgroundImage('/tmp/bg2.jpg');
      expect(reloaded.backgroundSeed, 0);
      expect(BifuSettings(prefs).backgroundSeed, 0);
      reloaded.markBackgroundSeedFailed();
      expect(reloaded.backgroundSeedFailed, isTrue);
      reloaded.applyBackgroundSeed(0xFF3366FF);
      expect(reloaded.backgroundSeedFailed, isFalse);
      reloaded.markBackgroundSeedFailed();
      reloaded.applyBackgroundImage('/tmp/bg3.jpg');
      expect(reloaded.backgroundSeedFailed, isFalse);
      reloaded.applyProfileCover('42', ' ');
      expect(reloaded.profileCoverFor('42'), isEmpty);
      expect(BifuSettings(prefs).profileCoverFor('42'), isEmpty);
    });

    test('旧键迁移、结构开关与调色盘整理', () async {
      SharedPreferences.setMockInitialValues({'monet_cards': true});
      final legacy = BifuSettings(await SharedPreferences.getInstance());
      expect(legacy.colorStyle, ColorStyle.tinted);
      expect(legacy.monetCards, isTrue);

      SharedPreferences.setMockInitialValues({
        'monet_cards': true,
        'color_style': ColorStyle.monochrome.index,
      });
      final newer = BifuSettings(await SharedPreferences.getInstance());
      expect(newer.colorStyle, ColorStyle.monochrome);

      SharedPreferences.setMockInitialValues({
        'blur_effects': false,
        'liquid_glass': LiquidGlassLevel.ultra.index,
        'keep_top_bar': true,
        'auto_hide_bars': true,
      });
      final s = BifuSettings(await SharedPreferences.getInstance());
      expect(s.glassEnabled, isFalse);
      expect(s.liquidGlassQuality, isNull);
      expect(s.topBarHidesOnScroll, isFalse);
      s.applyAutoHideBottomBar(false);
      expect(s.bottomBarHidesOnScroll, isFalse);
      s.applyLiquidGlass(LiquidGlassLevel.off);
      await s.setBlurEffects(true);
      expect(s.liquidGlassQuality, isNull);
      expect(s.navigationDockStyle, NavigationDockStyle.floating);
      s.applyDockLayout(DockLayout.fixed);
      expect(s.navigationDockStyle, NavigationDockStyle.fixed);

      expect(
        normalizeAccentPalette([
          for (var i = 0; i < 20; i++) 0xFF000000 | i,
        ]).length,
        maxAccentPaletteColors,
      );
    });

    test('坏存档不把设置读崩', () async {
      SharedPreferences.setMockInitialValues({
        'background_blur': 999,
        'profile_covers': 'not-json',
      });
      final s = BifuSettings(await SharedPreferences.getInstance());
      expect(s.backgroundBlur, maxBackgroundBlur);
      expect(s.profileCoverFor('42'), isEmpty);
    });

    test('旧版本遗留的错误类型偏好项按默认值兜底，不挡启动', () async {
      SharedPreferences.setMockInitialValues({
        'dark_mode': 'legacy',
        'font_scale': 'legacy',
        'font_tuning': '{"body":{"scale":"legacy"}}',
        'accent_color': true,
        'color_style': 'legacy',
        'liquid_glass': 'legacy',
        'corner_scale': true,
        'dock_layout': 'legacy',
        'accent_palette': 'legacy',
        'monet_cards': 'legacy',
        'profile_covers': 123,
        'background_blur': 'legacy',
        'background_seed': 'legacy',
        'notify_interval': 'legacy',
      });
      final s = BifuSettings(await SharedPreferences.getInstance());
      expect(s.darkMode, 0);
      expect(s.fontScale, 1.0);
      expect(s.accentColor, 0);
      expect(s.colorStyle, ColorStyle.soft);
      expect(s.liquidGlass, LiquidGlassLevel.standard);
      expect(s.cornerScale, 1.0);
      expect(s.dockLayout, DockLayout.floating);
      expect(s.accentPalette, isEmpty);
      expect(s.backgroundBlur, defaultBackgroundBlur);
      expect(s.backgroundSeed, 0);
      expect(s.notifyInterval, NotifyInterval.fifteen);
    });
  });

  group('从背景图 Monet 取色', () {
    test('有彩色时优先取面积大的彩色块，而不是灰白底', () {
      final pixels = <int>[
        for (var i = 0; i < 60; i++) 0xFFC62828, // 红
        for (var i = 0; i < 300; i++) 0xFF808080, // 灰底
        for (var i = 0; i < 20; i++) 0xFF1565C0, // 蓝
      ];
      final seed = monetSeedArgbFromPixels(pixels);
      expect(seed, isNot(0));
      final hct = Hct.fromInt(seed);
      expect(hct.hue < 60 || hct.hue > 330, isTrue, reason: '应落在红色相');
      expect(hct.chroma, greaterThan(20));
    });

    test('全灰图退回面积最大的颜色，全透明返回 0', () {
      final gray = monetSeedArgbFromPixels([
        for (var i = 0; i < 100; i++) 0xFFF5F5F5,
        for (var i = 0; i < 10; i++) 0xFF202020,
      ]);
      expect(gray, isNot(0));
      expect(Hct.fromInt(gray).chroma, lessThan(10));
      expect(
        monetSeedArgbFromPixels([for (var i = 0; i < 50; i++) 0x00FF0000]),
        0,
      );
      expect(monetSeedArgbFromPixels(const []), 0);
    });

    test('浅 / 深两档种子落在 tone 40 / 80，色相保持一致', () {
      final pair = monetSeedsFromArgb(0xFFC62828);
      final source = Hct.fromInt(0xFFC62828);
      final light = Hct.fromInt(pair.light);
      final dark = Hct.fromInt(pair.dark);
      expect((light.tone - 40).abs(), lessThan(2));
      expect((dark.tone - 80).abs(), lessThan(2));
      expect((light.hue - source.hue).abs(), lessThan(4));
      expect((dark.hue - source.hue).abs(), lessThan(4));
      expect(light.hue, closeTo(dark.hue, 4));
    });
  });

  test('背景图模式下表面色变半透明，普通模式保持不透明', () {
    final opaque = bifuTheme(
      brightness: Brightness.light,
      accentArgb: 0xFF3366FF,
      style: ColorStyle.soft,
    );
    final backdrop = bifuTheme(
      brightness: Brightness.light,
      accentArgb: 0xFF3366FF,
      style: ColorStyle.soft,
      backdrop: true,
    );
    expect(opaque.colorScheme.surfaceContainer.a, 1.0);
    expect(opaque.scaffoldBackgroundColor.a, 1.0);
    expect(backdrop.colorScheme.surfaceContainer.a, lessThan(1.0));
    expect(backdrop.colorScheme.surfaceBright.a, lessThan(1.0));
    expect(backdrop.scaffoldBackgroundColor.a, lessThan(1.0));
    final mono = bifuTheme(
      brightness: Brightness.light,
      accentArgb: 0xFF3366FF,
      style: ColorStyle.monochrome,
    );
    final tinted = bifuTheme(
      brightness: Brightness.light,
      accentArgb: 0xFF3366FF,
      style: ColorStyle.tinted,
    );
    expect(mono.colorScheme.surface, isNot(tinted.colorScheme.surface));
  });

  test('色相循环按 600ms 量化，Bifu 哨兵 -1 走循环分支', () {
    expect(hueCycleStepMs, 600);
    expect(hueCyclePeriodMs, 36000);
    expect(hueCycleSteps, 60);
    final t0 = DateTime.fromMillisecondsSinceEpoch(36000 * 3);
    final t1 = t0.add(const Duration(milliseconds: 599));
    final t2 = t0.add(const Duration(milliseconds: 600));
    expect(hueCycleStepAt(t0), 0);
    expect(hueCycleStepAt(t1), 0);
    expect(hueCycleStepAt(t2), 1);
    expect(
      accentArgbAt(accentHueCycle, dark: false, now: t0),
      hueCycleArgb(0, dark: false),
    );
    expect(
      accentArgbAt(accentHueCycle, dark: false, now: t2),
      hueCycleArgb(1, dark: false),
    );
    expect(accentHueCycle, -1);
    expect(accentArgbAt(0, dark: false), defaultAccent.toARGB32());
    expect(accentArgbAt(0xFF123456, dark: true), 0xFF123456);
  });

  test('自定义头图变化会触发个人页折叠头重建', () {
    const author = ZhihuAuthor(id: '42', name: '自己');
    ProfileHeaderDelegate make(String cover, [VoidCallback? onTap]) =>
        ProfileHeaderDelegate(
          topInset: 24,
          nameLine: 28.6,
          author: author,
          showBack: true,
          onBack: () {},
          actions: const [],
          customCoverPath: cover,
          onCoverTap: onTap,
        );
    final plain = make('');
    final custom = make('/tmp/cover.jpg');
    expect(custom.shouldRebuild(plain), isTrue);
    expect(plain.shouldRebuild(make('')), isFalse);
    final tapped = make('', () {});
    expect(tapped.shouldRebuild(plain), isTrue);
  });

  testWidgets('背景设置页：滑杆改模糊度、开关开启 Monet 取色', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = BifuSettings(await SharedPreferences.getInstance());
    final tmp = Directory.systemTemp.createTempSync('bifu_background_page_');
    addTearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });
    final image = File('${tmp.path}${Platform.pathSeparator}bg.png')
      ..writeAsBytesSync(base64Decode(_onePixelPng));
    settings.applyBackgroundImage(image.path);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<BifuSettings>.value(value: settings),
        ],
        child: PrismApp(
          theme: bifuTheme(brightness: Brightness.dark, accentArgb: 0),
          localizationsDelegates: BifuUiLocalizations.delegates,
          supportedLocales: const [Locale('zh', 'CN')],
          locale: const Locale('zh', 'CN'),
          builder: (context, inner) => ViewScope(
            size: MediaQuery.sizeOf(context),
            isMobile: true,
            child: inner ?? const SizedBox.shrink(),
          ),
          home: const BackgroundSettingsPage(),
        ),
      ),
    );
    // 预览里的 Image.file 走真实解码，用固定帧推进而不是 pumpAndSettle。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('自定义背景'), findsWidgets);
    expect(find.text('还没有选择背景图'), findsNothing);
    expect(find.byType(BifuImageBackdrop), findsOneWidget);

    final scrollable = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('background-blur-slider')),
      160,
      scrollable: scrollable,
    );
    final slider = tester.widget<Slider>(
      find.byKey(const ValueKey('background-blur-slider')),
    );
    slider.onChanged!(20);
    await tester.pump();
    expect(settings.backgroundBlur, 20);

    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('background-monet-switch')),
      160,
      scrollable: scrollable,
    );
    final monetSwitch = tester.widget<Switch>(
      find.byKey(const ValueKey('background-monet-switch')),
    );
    expect(monetSwitch.onChanged, isNotNull);
    monetSwitch.onChanged!(true);
    await tester.pump();
    expect(settings.backgroundMonet, isTrue);
    expect(find.text('正在从背景图取色…'), findsOneWidget);
  });
}
