/// 平板模式回归：断点纯函数、导航命中几何、手机不变量、双栏与右栏返回语义、
/// 平板模式三态开关、多尺寸不溢出，外加宽栏里的图片上限。
///
/// 这些断言都在**目标尺寸的画布**上跑（1280×800 十寸横屏、800×1280 八寸竖屏、
/// 412×915 手机竖屏、915×412 手机横屏），不靠改模拟器分辨率造平板。
library;

import 'package:bifu/core/html_ast.dart';
import 'package:bifu/data/settings.dart';
import 'package:bifu/ui/localizations.dart';
import 'package:bifu/ui/nav.dart';
import 'package:bifu/ui/shell.dart';
import 'package:bifu/ui/theme.dart';
import 'package:bifu/ui/widgets/glyphs.dart';
import 'package:bifu/ui/widgets/remote_image.dart';
import 'package:bifu/ui/widgets/rich_content.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 形态作用域：与 `app.dart` 同款装配（`AdaptiveLayoutScope` 包 `ViewScope`），
/// 只是形态来自一个可监听的值，好让测试中途翻转「平板模式」。
class _LayoutHost extends StatelessWidget {
  const _LayoutHost({
    required this.size,
    required this.child,
    this.layout,
  });

  final Size size;
  final Widget child;

  /// null 等于「跟随屏幕」（装一个 auto 的 scope）；测试用它注入强制形态。
  final ValueListenable<AdaptiveLayout>? layout;

  @override
  Widget build(BuildContext context) {
    Widget wrap(AdaptiveLayout value) => AdaptiveLayoutScope(
      layout: value,
      child: ViewScope(size: size, isMobile: true, child: child),
    );
    final listenable = layout;
    if (listenable == null) return wrap(AdaptiveLayout.auto);
    return ValueListenableBuilder<AdaptiveLayout>(
      valueListenable: listenable,
      builder: (context, value, _) => wrap(value),
    );
  }
}

/// 平板壳层的探针：用**和真机同一份** [buildShellContent] + [openDetail] 装配，
/// 只把四个栏目的内容换成不会联网的占位页。
class _ProbeShell extends StatefulWidget {
  const _ProbeShell({super.key, required this.exitRequests});

  final ValueNotifier<int> exitRequests;

  @override
  State<_ProbeShell> createState() => _ProbeShellState();
}

class _ProbeShellState extends State<_ProbeShell> {
  final DetailPaneController pane = DetailPaneController();
  int index = 0;

  @override
  void dispose() {
    pane.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final twoPane = context.canShowTwoPane;
    final pages = <Widget>[
      const _ProbeMaster(),
      const _ProbeTab(label: '关注页'),
      const _ProbeTab(label: '发现页'),
      const _ProbeTab(label: '我的页'),
    ];
    return PopScope(
      // 和 shell.dart 一样的接力：双栏先让右栏退，退空了才交回宿主（真机是根路由/退出）。
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (twoPane && pane.hasContent) {
          pane.handleBack();
          return;
        }
        widget.exitRequests.value++;
      },
      child: AdaptiveShellScaffold(
        body: buildShellContent(
          twoPane: twoPane,
          pane: pane,
          master: IndexedStack(index: index, children: pages),
        ),
        destinations: const [
          NavigationDockDestination(glyph: BifuGlyphs.home, label: '首页'),
          NavigationDockDestination(glyph: BifuGlyphs.follow, label: '关注'),
          NavigationDockDestination(glyph: BifuGlyphs.explore, label: '发现'),
          NavigationDockDestination(glyph: BifuGlyphs.person, label: '我的'),
        ],
        selectedIndex: index,
        onSelected: (value) => setState(() => index = value),
        capped: !twoPane,
      ),
    );
  }
}

/// 主栏占位：一个「开详情」的落点、一个「整页推入」的落点。
class _ProbeMaster extends StatelessWidget {
  const _ProbeMaster();

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topLeft,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('首页列表'),
          GestureDetector(
            key: const ValueKey('open-detail'),
            behavior: HitTestBehavior.opaque,
            onTap: () => openDetail(
              context,
              const SizedBox.expand(key: ValueKey('detail-page')),
              selection: 'probe',
            ),
            child: const SizedBox(height: 60),
          ),
          GestureDetector(
            key: const ValueKey('open-push'),
            behavior: HitTestBehavior.opaque,
            onTap: () => pushPage(
              context,
              const SizedBox.expand(key: ValueKey('pushed-page')),
            ),
            child: const SizedBox(height: 60),
          ),
        ],
      ),
    );
  }
}

class _ProbeTab extends StatelessWidget {
  const _ProbeTab({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) => Text(label);
}

Future<GlobalKey<_ProbeShellState>> _pumpProbe(
  WidgetTester tester,
  Size size, {
  ValueNotifier<int>? exitRequests,
  ValueListenable<AdaptiveLayout>? layout,
  UiStyle uiStyle = UiStyle.prism,
}) async {
  final key = GlobalKey<_ProbeShellState>();
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(size: size),
      child: PrismApp(
        uiStyle: uiStyle,
        theme: bifuTheme(
          brightness: Brightness.light,
          accentArgb: 0xFF0066FF,
          style: uiStyle == UiStyle.material3
              ? ColorStyle.expressive
              : ColorStyle.soft,
          uiStyle: uiStyle,
        ),
        liquidGlass: null,
        localizationsDelegates: BifuUiLocalizations.delegates,
        supportedLocales: const [Locale('zh', 'CN')],
        locale: const Locale('zh', 'CN'),
        builder: (context, inner) => _LayoutHost(
          size: size,
          layout: layout,
          child: inner ?? const SizedBox.shrink(),
        ),
        home: _ProbeShell(
          key: key,
          exitRequests: exitRequests ?? ValueNotifier<int>(0),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return key;
}

void main() {
  group('平板断点', () {
    test('窗口尺寸类按 600 / 840 / 1200 切分', () {
      expect(windowSizeOf(320), WindowSize.compact);
      expect(windowSizeOf(599.9), WindowSize.compact);
      expect(windowSizeOf(600), WindowSize.medium);
      expect(windowSizeOf(839), WindowSize.medium);
      expect(windowSizeOf(840), WindowSize.expanded);
      expect(windowSizeOf(1199), WindowSize.expanded);
      expect(windowSizeOf(1200), WindowSize.large);
    });

    test('媒体宽度上限只在超过 720 后咬合', () {
      expect(mediaMaxWidthFor(320), 320);
      expect(mediaMaxWidthFor(412), 412);
      expect(mediaMaxWidthFor(760), mediaMaxWidth);
      expect(mediaMaxWidthFor(double.infinity), mediaMaxWidth);
    });

    test('形态开关优先于尺寸，但双栏仍要宽度', () {
      const phone = Size(412, 915);
      const wideLandscape = Size(915, 412);
      expect(usesTabletLayoutFor(phone), isFalse);
      expect(usesTabletLayoutFor(wideLandscape), isFalse);
      expect(usesTabletLayoutFor(phone, layout: AdaptiveLayout.tablet), isTrue);
      expect(
        usesTabletLayoutFor(wideLandscape, layout: AdaptiveLayout.auto),
        isFalse,
      );
      expect(
        usesTabletLayoutFor(const Size(1280, 800),
            layout: AdaptiveLayout.phone),
        isFalse,
      );
      // 钉成平板也要宽 ≥ 720 才开双栏：412 宽只能侧栏 + 单栏。
      expect(twoPaneMinWidth, 720);
    });

    test('网格列数按可用宽度算，不再写死', () {
      expect(gridColumnsFor(380, minTile: 170), 2);
      expect(gridColumnsFor(668, minTile: 170), 3);
      expect(gridColumnsFor(808, minTile: 170), 4);
      expect(gridColumnsFor(double.infinity, minTile: 170), 1);
    });
  });

  group('导航命中几何', () {
    const phone = Size(412, 915);

    test('底栏宽度按格数算，四格才是 360', () {
      expect(dockBarWidthFor(phone.width, 4), 360);
      expect(dockBarWidthFor(phone.width, 3), 274);
      expect(dockBarWidthFor(phone.width, 5), phone.width - 42);
    });

    test('每一格的落点与越界空白', () {
      const count = 4;
      final barWidth = dockBarWidthFor(phone.width, count);
      final barLeft = (phone.width - barWidth) / 2;
      // 药丸外面两侧点不中任何一格。
      expect(dockIndexAt(Offset(barLeft - 6, 30), count, phone), -1);
      expect(dockIndexAt(Offset(barLeft + barWidth + 6, 30), count, phone), -1);
      for (var i = 0; i < count; i++) {
        final center = barLeft + 4 + (barWidth - 8) * (i + 0.5) / count;
        expect(dockIndexAt(Offset(center, 30), count, phone), i);
      }
    });

    test('侧栏行号：居中首行偏移、含状态栏修正、快捷区/开关区与列外越界', () {
      const paneWidth = railCompactWidth;
      const paneHeight = 800.0;
      final row0 = railDestinationCenterY(
        0,
        count: 4,
        paneHeight: paneHeight,
      );
      final row1 = railDestinationCenterY(
        1,
        count: 4,
        paneHeight: paneHeight,
      );
      final row3 = railDestinationCenterY(
        3,
        count: 4,
        paneHeight: paneHeight,
      );
      expect(
        railIndexAt(
          Offset(paneWidth / 2, row0),
          count: 4,
          paneWidth: paneWidth,
          paneHeight: paneHeight,
        ),
        0,
      );
      expect(
        railIndexAt(
          Offset(paneWidth / 2, row1),
          count: 4,
          paneWidth: paneWidth,
          paneHeight: paneHeight,
        ),
        1,
      );
      expect(
        railIndexAt(
          Offset(paneWidth / 2, row3),
          count: 4,
          paneWidth: paneWidth,
          paneHeight: paneHeight,
        ),
        3,
      );
      // 顶部留白与底部展开开关行不是目的地。
      expect(
        railIndexAt(
          const Offset(paneWidth / 2, 20),
          count: 4,
          paneWidth: paneWidth,
          paneHeight: paneHeight,
        ),
        -1,
      );
      expect(
        railIndexAt(
          const Offset(paneWidth / 2, paneHeight - 24),
          count: 4,
          paneWidth: paneWidth,
          paneHeight: paneHeight,
        ),
        -1,
      );
      // 侧栏左右内缩之外不算命中。
      expect(
        railIndexAt(
          Offset(paneWidth - 2, row0),
          count: 4,
          paneWidth: paneWidth,
          paneHeight: paneHeight,
        ),
        -1,
      );
      // 真机有 24dp 状态栏：整列要跟着下移。
      const safe = EdgeInsets.only(top: 24);
      final safeRow0 = railDestinationCenterY(
        0,
        count: 4,
        paneHeight: paneHeight,
        safeArea: safe,
      );
      expect(safeRow0, greaterThan(row0));
      expect(
        railIndexAt(
          Offset(paneWidth / 2, safeRow0),
          count: 4,
          paneWidth: paneWidth,
          paneHeight: paneHeight,
          safeArea: safe,
        ),
        0,
      );
      expect(
        railIndexAt(
          const Offset(paneWidth / 2, 12),
          count: 4,
          paneWidth: paneWidth,
          paneHeight: paneHeight,
          safeArea: safe,
        ),
        -1,
      );
    });
  });

  group('手机模式不变量', () {
    testWidgets('平板才有的东西一个都不出现', (tester) async {
      await _pumpProbe(tester, const Size(412, 915));

      expect(find.byType(NavigationDock), findsOneWidget);
      expect(find.byType(NavigationSidebar), findsNothing);
      expect(find.byType(TwoPaneScaffold), findsNothing);
      expect(find.text('从左边的列表里点一条看详情'), findsNothing);
    });

    testWidgets('内容铺满整屏，没有被内容列收窄', (tester) async {
      await _pumpProbe(tester, const Size(412, 915));

      final body = tester.getRect(find.byType(IndexedStack));
      expect(body.left, 0);
      expect(body.width, 412);
    });

    testWidgets('openDetail 不写右栏，推入页铺满整屏', (tester) async {
      final key = await _pumpProbe(tester, const Size(412, 915));

      await tester.tap(find.byKey(const ValueKey('open-detail')));
      await tester.pumpAndSettle();

      expect(key.currentState!.pane.hasContent, isFalse);
      final page = tester.getRect(find.byKey(const ValueKey('detail-page')));
      expect(page.left, 0);
      expect(page.width, 412);
    });

    testWidgets('手机横屏同样按手机处理', (tester) async {
      await _pumpProbe(tester, const Size(915, 412));

      expect(find.byType(NavigationDock), findsOneWidget);
      expect(find.byType(NavigationSidebar), findsNothing);
      expect(find.byType(TwoPaneScaffold), findsNothing);
      expect(tester.getRect(find.byType(IndexedStack)).width, 915);
    });

    testWidgets('M3 手机竖屏与横屏同样无侧栏、无双栏并铺满整屏', (tester) async {
      for (final size in const [Size(412, 915), Size(915, 412)]) {
        await _pumpProbe(tester, size, uiStyle: UiStyle.material3);

        expect(find.byType(NavigationBar), findsOneWidget);
        expect(find.byType(NavigationDock), findsNothing);
        expect(find.byType(NavigationSidebar), findsNothing);
        expect(find.byType(TwoPaneScaffold), findsNothing);
        expect(find.text('从左边的列表里点一条看详情'), findsNothing);
        final body = tester.getRect(find.byType(IndexedStack));
        expect(body.left, 0);
        expect(body.width, size.width);
      }
    });
  });

  group('平板双栏', () {
    testWidgets('导航换成侧栏，主栏与右栏并排', (tester) async {
      await _pumpProbe(tester, const Size(1280, 800));

      expect(find.byType(NavigationSidebar), findsOneWidget);
      expect(find.byType(NavigationDock), findsNothing);
      expect(find.byType(TwoPaneScaffold), findsOneWidget);
      expect(find.text('从左边的列表里点一条看详情'), findsOneWidget);

      final rail = tester.getRect(find.byType(NavigationSidebar));
      expect(rail.width, closeTo(railCompactWidth, 0.5));

      // 主栏是 380（列表默认宽），且不超可用宽度的一半。
      final master = tester.getRect(find.byType(IndexedStack));
      final body = tester.getRect(find.byType(TwoPaneScaffold));
      expect(master.left, closeTo(rail.right, 0.5));
      expect(master.width, closeTo(380, 1));
      expect(master.width, lessThanOrEqualTo(body.width / 2 + 0.5));
    });

    testWidgets('点列表项写进右栏，而不是整页盖住左边', (tester) async {
      final key = await _pumpProbe(tester, const Size(1280, 800));

      await tester.tap(find.byKey(const ValueKey('open-detail')));
      await tester.pumpAndSettle();

      expect(key.currentState!.pane.hasContent, isTrue);
      expect(key.currentState!.pane.selection, 'probe');
      expect(find.text('从左边的列表里点一条看详情'), findsNothing);

      final detail = tester.getRect(find.byKey(const ValueKey('detail-page')));
      // 详情只占右半边：左边的主栏还在。
      expect(detail.left, greaterThan(railCompactWidth));
      expect(detail.width, lessThan(1280 - railCompactWidth - 380));
      expect(find.text('首页列表'), findsOneWidget);
    });

    testWidgets('系统返回三段接力：退下钻页 → 清空右栏 → 交回宿主', (tester) async {
      final exits = ValueNotifier<int>(0);
      final key = await _pumpProbe(
        tester,
        const Size(1280, 800),
        exitRequests: exits,
      );
      final pane = key.currentState!.pane;

      await tester.tap(find.byKey(const ValueKey('open-detail')));
      await tester.pumpAndSettle();
      expect(pane.hasContent, isTrue);

      // 右栏里再下钻一页（回答 → 评论 / 用户主页那种）。
      pane.navigatorKey.currentState!.push(
        CardPageRoute<void>(
          builder: (_) => const SizedBox.expand(key: ValueKey('nested-page')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('nested-page')), findsOneWidget);

      // ① 先退下钻页，右栏还在。
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(exits.value, 0);
      expect(pane.hasContent, isTrue);
      expect(find.byKey(const ValueKey('nested-page')), findsNothing);
      expect(find.byKey(const ValueKey('detail-page')), findsOneWidget);

      // ② 再清空右栏，回到占位。
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(exits.value, 0);
      expect(pane.hasContent, isFalse);
      expect(find.text('从左边的列表里点一条看详情'), findsOneWidget);

      // ③ 右栏空了，返回才交回宿主。
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(exits.value, 1);
    });
  });

  group('平板模式开关', () {
    testWidgets('412 强制平板：出侧栏，但不开双栏', (tester) async {
      await _pumpProbe(
        tester,
        const Size(412, 915),
        layout: ValueNotifier(AdaptiveLayout.tablet),
      );

      expect(find.byType(NavigationSidebar), findsOneWidget);
      expect(find.byType(NavigationDock), findsNothing);
      // 412 宽放不下两栏：仍是单栏铺满（扣掉侧栏那 48），只是导航换成了侧栏。
      expect(find.byType(TwoPaneScaffold), findsNothing);
      expect(
        tester.getRect(find.byType(IndexedStack)).width,
        closeTo(412 - railCompactWidth, 0.5),
      );
    });

    testWidgets('915×412 强制平板：够宽就开双栏', (tester) async {
      await _pumpProbe(
        tester,
        const Size(915, 412),
        layout: ValueNotifier(AdaptiveLayout.tablet),
      );

      expect(find.byType(NavigationSidebar), findsOneWidget);
      expect(find.byType(TwoPaneScaffold), findsOneWidget);
    });

    testWidgets('1097×617 强制手机：退底栏并铺满', (tester) async {
      await _pumpProbe(
        tester,
        const Size(1097, 617),
        layout: ValueNotifier(AdaptiveLayout.phone),
      );

      expect(find.byType(NavigationDock), findsOneWidget);
      expect(find.byType(NavigationSidebar), findsNothing);
      expect(find.byType(TwoPaneScaffold), findsNothing);
      final body = tester.getRect(find.byType(IndexedStack));
      expect(body.left, 0);
      expect(body.width, 1097);
    });

    testWidgets('翻转开关当场生效，不用重开页面', (tester) async {
      final layout = ValueNotifier<AdaptiveLayout>(AdaptiveLayout.phone);
      addTearDown(layout.dispose);
      await _pumpProbe(tester, const Size(1097, 617), layout: layout);
      expect(find.byType(NavigationDock), findsOneWidget);

      layout.value = AdaptiveLayout.tablet;
      await tester.pumpAndSettle();
      expect(find.byType(NavigationSidebar), findsOneWidget);
      expect(find.byType(TwoPaneScaffold), findsOneWidget);

      layout.value = AdaptiveLayout.auto;
      await tester.pumpAndSettle();
      // 1097×617 本来就是平板档，切回跟随屏幕应与强制平板一致。
      expect(find.byType(NavigationSidebar), findsOneWidget);
      expect(find.byType(TwoPaneScaffold), findsOneWidget);
    });

    testWidgets('跟随屏幕时 412 仍是手机形态', (tester) async {
      await _pumpProbe(tester, const Size(412, 915));

      expect(find.byType(NavigationDock), findsOneWidget);
      expect(find.byType(NavigationSidebar), findsNothing);
      expect(find.byType(TwoPaneScaffold), findsNothing);
    });

    test('平板模式三态落盘并夹在合法档位内', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      expect(TabletLayout.fromIndex(null), TabletLayout.auto);
      expect(TabletLayout.fromIndex(1), TabletLayout.tablet);
      expect(TabletLayout.fromIndex(9), TabletLayout.phone);
      expect(TabletLayout.fromIndex(-3), TabletLayout.auto);
      final settings = BifuSettings(prefs);
      expect(settings.tabletLayout, TabletLayout.auto);
      await settings.applyTabletLayout(TabletLayout.phone);
      expect(prefs.getInt('tablet_layout'), TabletLayout.phone.index);
      // 重新读一遍：落盘的档位要被读回来。
      expect(BifuSettings(prefs).tabletLayout, TabletLayout.phone);
      settings.dispose();
    });
  });

  group('多尺寸不溢出', () {
    const sizes = [Size(1280, 800), Size(800, 1280), Size(412, 915)];

    for (final size in sizes) {
      testWidgets('${size.width.toInt()}×${size.height.toInt()} 下点遍四格', (
        tester,
      ) async {
        final key = await _pumpProbe(tester, size);
        final railMode = size.shortestSide >= tabletMinShortestSide;
        expect(
          find.byType(NavigationSidebar),
          railMode ? findsOneWidget : findsNothing,
        );

        for (var index = 0; index < 4; index++) {
          if (railMode) {
            // 侧栏主导航垂直居中：按 railDestinationCenterY 精准命中。
            final rail = tester.getRect(find.byType(NavigationSidebar));
            final dy = rail.top +
                railDestinationCenterY(
                  index,
                  count: 4,
                  paneHeight: rail.height,
                );
            await tester.tapAt(Offset(rail.left + rail.width / 2, dy));
          } else {
            final bar = tester.getRect(find.byType(NavigationDock));
            final barWidth = dockBarWidthFor(bar.width, 4);
            final left = bar.left + (bar.width - barWidth) / 2;
            await tester.tapAt(
              Offset(
                left + 4 + (barWidth - 8) * (index + 0.5) / 4,
                bar.center.dy,
              ),
            );
          }
          await tester.pumpAndSettle();

          // 真的切过去了（不然坐标打偏时这个用例就是在空跑），且没有溢出。
          expect(
            key.currentState!.index,
            index,
            reason: '${size.width.toInt()}×${size.height.toInt()} 第 $index 格没切过去',
          );
          expect(tester.takeException(), isNull);
        }
      });
    }

    for (final size in const [
      Size(1280, 800),
      Size(800, 1280),
      Size(412, 915),
      Size(915, 412),
    ]) {
      testWidgets('M3 ${size.width.toInt()}×${size.height.toInt()} 下四格与侧栏/底栏不溢出', (
        tester,
      ) async {
        final key = await _pumpProbe(tester, size, uiStyle: UiStyle.material3);
        final railMode = size.shortestSide >= tabletMinShortestSide;
        expect(
          find.byType(NavigationSidebar),
          railMode ? findsOneWidget : findsNothing,
        );
        if (railMode) {
          final rail = tester.getRect(find.byType(NavigationSidebar));
          expect(rail.width, closeTo(m3RailCompactWidth, 0.5));
          for (var index = 0; index < 4; index++) {
            await tester.tap(find.text(['首页', '关注', '发现', '我的'][index]).first);
            await tester.pumpAndSettle();
            expect(key.currentState!.index, index);
            expect(tester.takeException(), isNull);
          }
        } else {
          final bar = tester.getRect(find.byType(NavigationBar));
          expect(bar.width, closeTo(size.width, 0.5));
          for (var index = 0; index < 4; index++) {
            await tester.tapAt(
              Offset(bar.left + bar.width * (index + 0.5) / 4, bar.center.dy),
            );
            await tester.pumpAndSettle();
            expect(key.currentState!.index, index);
            expect(tester.takeException(), isNull);
          }
        }
      });
    }
  });

  group('宽栏里的图片', () {
    testWidgets('正文单图最多 720 宽，手机宽度原样', (tester) async {
      Future<double> widthIn(WidgetTester tester, double width) async {
        tester.view.physicalSize = Size(width, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        SharedPreferences.setMockInitialValues({});
        final settings = BifuSettings(await SharedPreferences.getInstance());
        addTearDown(settings.dispose);
        await tester.pumpWidget(
          MediaQuery(
            data: MediaQueryData(size: Size(width, 800)),
            child: PrismApp(
              theme: bifuTheme(
                brightness: Brightness.light,
                accentArgb: 0xFF0066FF,
              ),
              liquidGlass: null,
              localizationsDelegates: BifuUiLocalizations.delegates,
              supportedLocales: const [Locale('zh', 'CN')],
              locale: const Locale('zh', 'CN'),
              builder: (context, inner) => ChangeNotifierProvider<BifuSettings>
                  .value(
                    value: settings,
                    child: inner ?? const SizedBox.shrink(),
                  ),
              home: const Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 900,
                  child: RichContentView(
                    content: _singlePic,
                    onLinkTap: _noop,
                    onImageTap: _noopImages,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        return tester.getSize(find.byType(RemoteImage).first).width;
      }

      expect(await widthIn(tester, 900), mediaMaxWidth);
      expect(await widthIn(tester, 412), 412);
    });
  });
}

void _noop(String _) {}

void _noopImages(List<String> _, int _) {}

/// 1600×900 的横图：单图在宽容器里应当停在 720，而不是跟着容器一路放大。
const _singlePic = ParsedRichContent(
  blocks: [
    ImageBlock(
      url: 'https://pic1.zhimg.com/v2-test.jpg',
      originalUrl: 'https://pic1.zhimg.com/v2-test.jpg',
      width: 1600,
      height: 900,
    ),
  ],
  imageUrls: ['https://pic1.zhimg.com/v2-test.jpg'],
);
