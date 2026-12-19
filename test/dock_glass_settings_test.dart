import 'dart:io';

import 'package:bifu/data/account_store.dart';
import 'package:bifu/data/settings.dart';
import 'package:bifu/ui/localizations.dart';
import 'package:bifu/ui/pages/dock_glass_settings_page.dart';
import 'package:bifu/ui/routes.dart';
import 'package:bifu/ui/theme.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('Dock glass settings normalization & persistence', () {
    test('normalizes finite, out-of-range, and non-finite amounts safely', () {
      expect(normalizeDockGlassAmount(0.0), 0.0);
      expect(normalizeDockGlassAmount(0.254), 0.25);
      expect(normalizeDockGlassAmount(1.0), 1.0);
      expect(normalizeDockGlassAmount(-0.5), 0.0);
      expect(normalizeDockGlassAmount(2.3), 1.0);
      expect(normalizeDockGlassAmount(double.nan), 0.0);
      expect(normalizeDockGlassAmount(double.infinity), 0.0);
    });

    test('formats readable summaries for disabled, prism, and crystal states', () {
      expect(
        dockGlassSummary(
          glassEnabled: false,
          style: DockGlassPreset.crystal,
          frost: 0.2,
          refraction: 0.8,
        ),
        contains('已关闭'),
      );
      expect(
        dockGlassSummary(
          glassEnabled: true,
          style: DockGlassPreset.prism,
          frost: 0.2,
          refraction: 0.8,
        ),
        'Prism 磨砂',
      );
      expect(
        dockGlassSummary(
          glassEnabled: true,
          style: DockGlassPreset.crystal,
          frost: 0.2,
          refraction: 0.85,
        ),
        '清透液态 · 磨砂 20% · 折射 85%',
      );
    });

    test('persists style, frost, refraction, and resets back to defaults', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settings = BifuSettings(prefs);

      expect(settings.dockGlassStyle, DockGlassPreset.prism);
      expect(settings.dockFrostAmount, 0.0);
      expect(settings.dockRefractionAmount, 1.0);
      expect(settings.navigationDockGlassStyle.preset, DockGlassPreset.prism);

      settings
        ..applyDockGlassStyle(DockGlassPreset.crystal)
        ..applyDockFrostAmount(0.35)
        ..applyDockRefractionAmount(0.8);

      final reloaded = BifuSettings(prefs);
      expect(reloaded.dockGlassStyle, DockGlassPreset.crystal);
      expect(reloaded.dockFrostAmount, 0.35);
      expect(reloaded.dockRefractionAmount, 0.8);
      expect(reloaded.navigationDockGlassStyle.isCrystal, isTrue);
      expect(reloaded.navigationDockGlassStyle.frost, 0.35);
      expect(reloaded.navigationDockGlassStyle.refraction, 0.8);

      reloaded.resetDockGlass();
      expect(reloaded.dockGlassStyle, DockGlassPreset.prism);
      expect(reloaded.dockFrostAmount, 0.0);
      expect(reloaded.dockRefractionAmount, 1.0);
    });
  });

  group('DockGlassSettingsPage preview & controls', () {
    Future<(Widget, BifuSettings)> buildHarness({
      Map<String, Object> initialPrefs = const {},
    }) async {
      SharedPreferences.setMockInitialValues(initialPrefs);
      final prefs = await SharedPreferences.getInstance();
      final settings = BifuSettings(prefs);
      final accounts = AccountStore(
        File('${Directory.systemTemp.path}/bifu_dock_glass_test_accounts.json'),
      );

      final app = MultiProvider(
        providers: [
          ChangeNotifierProvider<BifuSettings>.value(value: settings),
          ChangeNotifierProvider<AccountStore>.value(value: accounts),
        ],
        child: Consumer<BifuSettings>(
          builder: (context, s, _) => PrismApp(
            theme: bifuTheme(
              brightness: Brightness.light,
              accentArgb: defaultAccent.toARGB32(),
            ),
            liquidGlass: s.blurEffects ? LiquidGlassQuality.standard : null,
            localizationsDelegates: BifuUiLocalizations.delegates,
            supportedLocales: const [Locale('zh', 'CN')],
            locale: const Locale('zh', 'CN'),
            builder: (context, child) => ViewScope(
              size: MediaQuery.sizeOf(context),
              isMobile: true,
              child: child ?? const SizedBox.shrink(),
            ),
            home: const DockGlassSettingsPage(),
          ),
        ),
      );
      return (app, settings);
    }

    testWidgets(
      'switches to crystal style, applies presets, steps sliders, and resets',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final (app, settings) = await buildHarness();
        await tester.pumpWidget(app);
        await tester.pumpAndSettle();

        NavigationDock previewDock() => tester.widget<NavigationDock>(
          find.byKey(const ValueKey('dock-glass-preview-dock')),
        );

        // 初始为 Prism 磨砂，预览底栏可用且不显示双滑块
        expect(previewDock().glassStyle?.preset, DockGlassPreset.prism);
        expect(previewDock().tintSelection, isFalse);
        expect(find.byKey(const ValueKey('dock-frost-slider')), findsNothing);
        expect(find.text('恢复默认'), findsNothing);

        // 切换到清透液态玻璃
        await tester.tap(find.byKey(const ValueKey('dock-glass-try-crystal')));
        await tester.pumpAndSettle();

        expect(settings.dockGlassStyle, DockGlassPreset.crystal);
        expect(previewDock().glassStyle?.isCrystal, isTrue);
        expect(previewDock().glassStyle?.frost, 0.0);
        expect(previewDock().glassStyle?.refraction, 1.0);
        expect(previewDock().tintSelection, isTrue);
        expect(find.byKey(const ValueKey('dock-frost-slider')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('dock-refraction-slider')),
          findsOneWidget,
        );
        expect(find.text('恢复默认'), findsOneWidget);

        // 点击「轻雾清透」预设（20% / 85%）
        await tester.tap(find.text('轻雾清透'));
        await tester.pumpAndSettle();
        expect(settings.dockFrostAmount, 0.2);
        expect(settings.dockRefractionAmount, 0.85);
        expect(previewDock().glassStyle?.frost, 0.2);
        expect(previewDock().glassStyle?.refraction, 0.85);

        // 点击端点微调：磨砂 +10%（30%）、折射 -10%（75%）
        await tester.tap(find.text('磨砂'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('无折射'));
        await tester.pumpAndSettle();
        expect(settings.dockFrostAmount, 0.3);
        expect(settings.dockRefractionAmount, 0.75);

        // 预览底栏本身可真实点击切换 Tab
        await tester.tap(find.text('发现'));
        await tester.pumpAndSettle();
        expect(previewDock().selectedIndex, 2);

        // 点击「恢复默认」回到 Prism 磨砂
        await tester.tap(find.text('恢复默认'));
        await tester.pumpAndSettle();
        expect(settings.dockGlassStyle, DockGlassPreset.prism);
        expect(settings.dockFrostAmount, 0.0);
        expect(settings.dockRefractionAmount, 1.0);
        expect(previewDock().glassStyle?.preset, DockGlassPreset.prism);
      },
    );

    testWidgets('allows enabling master blur switch inline when turned off', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final (app, settings) = await buildHarness(
        initialPrefs: const {'blur_effects': false},
      );
      await tester.pumpWidget(app);
      await tester.pumpAndSettle();

      expect(settings.blurEffects, isFalse);
      final toggle = find.byKey(const ValueKey('dock-glass-enable-switch'));
      expect(toggle, findsOneWidget);

      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(settings.blurEffects, isTrue);
      expect(toggle, findsNothing);
    });

    testWidgets(
      'disables horizontal drag-back on the pushed route and scrolls color cards behind the dock',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        SharedPreferences.setMockInitialValues({
          'dock_glass_style': DockGlassPreset.crystal.index,
        });
        final prefs = await SharedPreferences.getInstance();
        final settings = BifuSettings(prefs);
        final accounts = AccountStore(
          File(
            '${Directory.systemTemp.path}/bifu_dock_glass_route_test_accounts.json',
          ),
        );

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<BifuSettings>.value(value: settings),
              ChangeNotifierProvider<AccountStore>.value(value: accounts),
            ],
            child: PrismApp(
              theme: bifuTheme(
                brightness: Brightness.light,
                accentArgb: defaultAccent.toARGB32(),
              ),
              liquidGlass: LiquidGlassQuality.standard,
              localizationsDelegates: BifuUiLocalizations.delegates,
              supportedLocales: const [Locale('zh', 'CN')],
              locale: const Locale('zh', 'CN'),
              builder: (context, child) => ViewScope(
                size: MediaQuery.sizeOf(context),
                isMobile: true,
                child: child ?? const SizedBox.shrink(),
              ),
              home: Builder(
                builder: (context) => Center(
                  child: FilledButton(
                    onPressed: () => openDockGlassSettings(context),
                    child: const Text('打开预览页'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('打开预览页'));
        await tester.pumpAndSettle();
        expect(find.byType(DockGlassSettingsPage), findsOneWidget);

        // 在页面中部与预览底栏上大幅右滑，不能触发侧滑返回
        await tester.drag(
          find.byKey(const ValueKey('dock-glass-preview-dock')),
          const Offset(240, 0),
        );
        await tester.pumpAndSettle();
        expect(find.byType(DockGlassSettingsPage), findsOneWidget);

        await tester.dragFrom(const Offset(40, 320), const Offset(280, 0));
        await tester.pumpAndSettle();
        expect(find.byType(DockGlassSettingsPage), findsOneWidget);

        // 向上滚动列表，确认高对比色带与渐变横幅都能滚入底栏背后区域
        final listFinder = find.byKey(
          const ValueKey('dock-glass-preview-list'),
        );
        await tester.drag(listFinder, const Offset(0, -480));
        await tester.pumpAndSettle();
        final dockRect = tester.getRect(
          find.byKey(const ValueKey('dock-glass-preview-dock')),
        );
        final spectrumRect = tester.getRect(find.text('LIQUID GLASS'));
        expect(spectrumRect.top, lessThan(dockRect.bottom));
      },
    );
  });
}
