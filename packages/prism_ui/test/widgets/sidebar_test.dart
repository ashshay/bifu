import 'package:prism_ui/icons/icons.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';

import '../helpers/test_app.dart';
import '../helpers/host_scaffold.dart';

final _paneFinder = find
    .byWidgetPredicate((widget) => widget is Surface && widget.elevation > 0)
    .first;

const _destinations = [
  SidebarDestination(glyph: Glyphs.pin, label: 'Dashboard'),
  SidebarDestination(glyph: Glyphs.search, label: 'Proxies'),
  SidebarDestination(glyph: Glyphs.sort, label: 'Profiles'),
];

Finder _glyph(Glyph glyph) => find.byWidgetPredicate(
  (widget) => widget is AnimatedGlyph && widget.glyph == glyph,
);

double _fillOf(WidgetTester tester, Glyph glyph) {
  final paint = tester.widget<CustomPaint>(
    find.descendant(of: _glyph(glyph), matching: find.byType(CustomPaint)),
  );
  return (paint.painter! as GlyphPainter).fill;
}

Widget _sidebar({
  List<SidebarDestination> destinations = _destinations,
  List<SidebarAction> leadingActions = const [],
  int selectedIndex = 0,
  bool expanded = true,
  ValueChanged<int>? onSelected,
  VoidCallback? onToggle,
  Size windowControls = Size.zero,
  EdgeInsets safePadding = EdgeInsets.zero,
  double height = 560,
  UiStyle uiStyle = UiStyle.prism,
}) {
  return TestApp(
    child: UiStyleScope(
      style: uiStyle,
      child: HostScaffold(
        body: Row(
          children: [
            SizedBox(
              height: height,
              child: Builder(
                builder: (context) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(padding: safePadding),
                  child: NavigationSidebar(
                    destinations: destinations,
                    leadingActions: leadingActions,
                    selectedIndex: selectedIndex,
                    expanded: expanded,
                    onSelected: onSelected ?? (_) {},
                    onToggle: onToggle,
                    windowControls: windowControls,
                  ),
                ),
              ),
            ),
            const Expanded(child: SizedBox.expand(key: ValueKey('content'))),
          ],
        ),
      ),
    ),
  );
}

Finder get _sidebarFinder => find.byType(NavigationSidebar);

Finder get _indicator => find.byKey(const ValueKey('rail-selection-indicator'));

Finder _labels(String label) => find.ancestor(
  of: find.text(label),
  matching: find.byWidgetPredicate(
    (widget) => widget is Opacity && widget.alwaysIncludeSemantics,
  ),
);

Iterable<double> _labelOpacities(WidgetTester tester, String label) {
  return tester.widgetList<Opacity>(_labels(label)).map((o) => o.opacity);
}

Finder _shown(String label) => find.descendant(
  of: find.byWidgetPredicate(
    (widget) =>
        widget is Opacity &&
        widget.alwaysIncludeSemantics &&
        widget.opacity == 1,
  ),
  matching: find.text(label),
);

Finder _rowTooltip(String message) => find.byWidgetPredicate(
  (widget) => widget is Tooltip && widget.message == message,
);

void main() {
  testWidgets('the selected row carries a rounded-square indicator', (
    tester,
  ) async {
    await tester.pumpWidget(_sidebar(selectedIndex: 1, expanded: false));

    final indicator = tester.getRect(_indicator);
    expect(indicator.width, closeTo(railItemSize, 0.5));
    expect(indicator.height, closeTo(railItemSize, 0.5));
    expect(tester.getSize(_sidebarFinder).width, railCompactWidth);
    // Compact mode keeps short labels directly visible under icons.
    expect(find.text('Proxies'), findsOneWidget);
    expect(
      tester.getSemantics(find.text('Proxies')),
      isSemantics(isSelected: true, isButton: true),
    );

    // Expanded state widens the indicator to match the drawer row.
    await tester.pumpWidget(_sidebar(selectedIndex: 1, expanded: true));
    await tester.pumpAndSettle();
    final expandedIndicator = tester.getRect(_indicator);
    expect(expandedIndicator.height, closeTo(railItemSize, 0.5));
    expect(expandedIndicator.width, closeTo(railExpandedWidth - 20, 0.5));
    expect(
      expandedIndicator.center.dy,
      moreOrLessEquals(tester.getCenter(_glyph(Glyphs.search)).dy),
    );
    expect(tester.getSize(_sidebarFinder).width, railExpandedWidth);
    expect(_labelOpacities(tester, 'Proxies'), [1]);
  });

  testWidgets('the indicator slides toward the new row and settles on it', (
    tester,
  ) async {
    await tester.pumpWidget(_sidebar(expanded: false));
    final start = tester.getRect(_indicator);

    await tester.pumpWidget(_sidebar(selectedIndex: 2, expanded: false));
    await tester.pump(const Duration(milliseconds: 120));
    final middle = tester.getRect(_indicator);
    expect(middle.top, greaterThan(start.top));

    await tester.pumpAndSettle();
    final end = tester.getRect(_indicator);
    expect(end.height, closeTo(railItemSize, 0.5));
    expect(end.top, greaterThan(middle.top));
    expect(
      end.top - start.top,
      closeTo((railItemSize + railItemGap) * 2, 0.5),
    );
  });

  testWidgets('only the selected row fills its icon', (tester) async {
    await tester.pumpWidget(_sidebar());
    expect(_fillOf(tester, Glyphs.pin), 1);
    expect(_fillOf(tester, Glyphs.sort), 0);

    await tester.pumpWidget(_sidebar(selectedIndex: 2));
    await tester.pumpAndSettle();
    expect(_fillOf(tester, Glyphs.pin), 0);
    expect(_fillOf(tester, Glyphs.sort), 1);
  });

  testWidgets('the toggle widens the sidebar in place when it can', (
    tester,
  ) async {
    var toggled = 0;
    int? selected;
    await tester.pumpWidget(
      _sidebar(
        expanded: false,
        onToggle: () => toggled++,
        onSelected: (index) => selected = index,
      ),
    );

    expect(tester.getSize(_sidebarFinder).width, railCompactWidth);
    expect(find.text('Proxies'), findsOneWidget);
    expect(_rowTooltip('Proxies'), findsOneWidget);
    await tester.tap(_glyph(Glyphs.sort));
    expect(selected, 2);

    await tester.tap(find.byTooltip('Expand'));
    await tester.pump();
    expect(toggled, 1);

    await tester.pumpWidget(_sidebar(onToggle: () {}));
    await tester.pump(const Duration(milliseconds: 120));
    final width = tester.getSize(_sidebarFinder).width;
    expect(
      width,
      allOf(greaterThan(railCompactWidth), lessThan(railExpandedWidth)),
    );
    expect(tester.takeException(), isNull);

    await tester.pumpAndSettle();
    expect(tester.getSize(_sidebarFinder).width, railExpandedWidth);
    expect(_rowTooltip('Proxies'), findsNothing);
    expect(find.byTooltip('Collapse'), findsOneWidget);
  });

  testWidgets('an expanded row whose label is cut off keeps its tooltip', (
    tester,
  ) async {
    const long = 'Подключения и активные соединения';
    await tester.pumpWidget(
      _sidebar(
        destinations: const [
          ..._destinations,
          SidebarDestination(glyph: Glyphs.copy, label: long),
        ],
        onToggle: () {},
      ),
    );

    expect(_rowTooltip(long), findsOneWidget);
    expect(_rowTooltip('Proxies'), findsNothing);
  });

  testWidgets('the toggle glyph follows the pane as it widens', (tester) async {
    List<Rect> glyph(String tooltip) => [
      for (final shape
          in tester
              .widget<GlyphIcon>(
                find.descendant(
                  of: find.byTooltip(tooltip),
                  matching: find.byType(GlyphIcon),
                ),
              )
              .glyph
              .shapes)
        shape.path.getBounds(),
    ];

    await tester.pumpWidget(_sidebar(expanded: false, onToggle: () {}));
    final collapsed = glyph('Expand');

    await tester.pumpWidget(_sidebar(onToggle: () {}));
    await tester.pump(const Duration(milliseconds: 120));
    final midway = glyph('Collapse');
    expect(midway, isNot(collapsed));

    await tester.pumpAndSettle();
    expect(glyph('Collapse'), isNot(midway));
  });

  testWidgets('window controls keep their corner clear', (tester) async {
    await tester.pumpWidget(
      _sidebar(
        expanded: false,
        onToggle: () {},
        windowControls: const Size(84, 32),
      ),
    );

    final sidebar = tester.getRect(_sidebarFinder);
    expect(sidebar.width, 84);
    final toggle = find.byTooltip('Expand');
    expect(
      tester.getTopLeft(toggle).dy,
      greaterThanOrEqualTo(sidebar.top + 32),
    );
    expect(tester.getCenter(toggle).dx, closeTo(sidebar.center.dx, 0.5));
    expect(
      tester.getCenter(_glyph(Glyphs.sort)).dx,
      closeTo(sidebar.center.dx, 0.5),
    );
    final selectedItem = tester.getRect(_indicator);
    expect(selectedItem.size, const Size(railItemSize, railItemSize));
    expect(selectedItem.center.dx, closeTo(sidebar.center.dx, 0.5));

    await tester.pumpWidget(
      _sidebar(onToggle: () {}, windowControls: const Size(84, 32)),
    );
    await tester.pumpAndSettle();
    expect(tester.getSize(_sidebarFinder).width, railExpandedWidth);
  });

  testWidgets(
    'leading actions sit at top while destinations centre vertically',
    (tester) async {
      var searched = 0;
      var accountSwitched = 0;
      final actions = [
        SidebarAction(
          tooltip: '账号',
          glyph: ActionGlyphs.person,
          onTap: () {},
          onLongPress: () => accountSwitched++,
        ),
        SidebarAction(
          tooltip: '通知中心',
          glyph: ActionGlyphs.bell,
          badge: '5',
          onTap: () {},
        ),
        SidebarAction(
          tooltip: '搜索',
          glyph: Glyphs.search,
          onTap: () => searched++,
        ),
      ];

      for (final style in UiStyle.values) {
        await tester.pumpWidget(
          _sidebar(
            expanded: false,
            height: 760,
            leadingActions: actions,
            uiStyle: style,
            destinations: const [
              SidebarDestination(glyph: ActionGlyphs.home, label: '首页'),
              SidebarDestination(glyph: ActionGlyphs.explore, label: '发现'),
              SidebarDestination(
                glyph: ActionGlyphs.messages,
                label: '消息',
                badge: '12',
              ),
              SidebarDestination(glyph: ActionGlyphs.person, label: '我的'),
            ],
          ),
        );
        await tester.pumpAndSettle();

        final rail = tester.getRect(_sidebarFinder);
        expect(rail.width, closeTo(railCompactWidth, 0.5));

        final searchRect = tester.getRect(find.byTooltip('搜索'));
        final firstDest = tester.getRect(find.text('首页'));
        final toggleRect = tester.getRect(find.byTooltip('Expand'));
        // 顶部快捷入口在主导航上方，展开开关在主导航下方。
        expect(searchRect.bottom, lessThan(firstDest.top));
        expect(firstDest.bottom, lessThan(toggleRect.top));
        // 徽章同时显示在顶部通知按钮和主导航消息格。
        expect(find.text('5'), findsOneWidget);
        expect(find.text('12'), findsOneWidget);

        // railDestinationCenterY 与真实渲染按钮中心对齐。
        final expectedCenterY = rail.top +
            railDestinationCenterY(
              0,
              count: 4,
              paneHeight: rail.height,
              leadingActionCount: actions.length,
            );
        expect(
          tester.getRect(_indicator).center.dy,
          closeTo(expectedCenterY, 0.5),
        );
        expect(
          railIndexAt(
            Offset(rail.width / 2, expectedCenterY - rail.top),
            count: 4,
            paneWidth: rail.width,
            paneHeight: rail.height,
            leadingActionCount: actions.length,
            uiStyle: style,
          ),
          0,
        );
      }

      await tester.tap(find.byTooltip('搜索'));
      expect(searched, 1);
      await tester.longPress(find.byTooltip('账号'));
      expect(accountSwitched, 1);
    },
  );

  testWidgets('short viewport scrolls cleanly without overflow', (
    tester,
  ) async {
    await tester.pumpWidget(
      _sidebar(
        expanded: false,
        height: 360,
        leadingActions: [
          SidebarAction(tooltip: '账号', glyph: ActionGlyphs.person, onTap: () {}),
          SidebarAction(tooltip: '通知', glyph: ActionGlyphs.bell, onTap: () {}),
          SidebarAction(tooltip: '搜索', glyph: Glyphs.search, onTap: () {}),
        ],
        destinations: const [
          SidebarDestination(glyph: ActionGlyphs.home, label: '首页'),
          SidebarDestination(glyph: ActionGlyphs.explore, label: '发现'),
          SidebarDestination(glyph: ActionGlyphs.messages, label: '消息'),
          SidebarDestination(glyph: ActionGlyphs.person, label: '我的'),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('AdaptiveShellScaffold tablet FAB sits at bottom-right in both styles', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    for (final style in UiStyle.values) {
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(size: Size(1280, 800)),
          child: TestApp(
            child: ViewScope(
              size: const Size(1280, 800),
              isMobile: true,
              child: UiStyleScope(
                style: style,
                child: AdaptiveShellScaffold(
                  body: const SizedBox.expand(),
                  destinations: const [
                    NavigationDockDestination(
                      glyph: ActionGlyphs.home,
                      label: '首页',
                    ),
                    NavigationDockDestination(
                      glyph: ActionGlyphs.explore,
                      label: '发现',
                    ),
                  ],
                  railLeadingActions: [
                    SidebarAction(
                      tooltip: '搜索',
                      glyph: Glyphs.search,
                      onTap: () {},
                    ),
                  ],
                  selectedIndex: 0,
                  onSelected: (_) {},
                  floatingActionButton: FloatingActionButton(
                    onPressed: () {},
                    icon: const GlyphIcon(Glyphs.add),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final fabRect = tester.getRect(find.byType(FloatingActionButton));
      final railRect = tester.getRect(find.byType(NavigationSidebar));
      expect(railRect.width, closeTo(railCompactWidth, 0.5));
      expect(fabRect.right, closeTo(1280 - 16, 0.5));
      expect(fabRect.bottom, closeTo(800 - 16, 0.5));
      expect(fabRect.left, greaterThan(railRect.right));
      expect(tester.takeException(), isNull);
    }
  });

  group('without room to widen', () {
    Future<void> openOverlay(WidgetTester tester) async {
      await tester.tap(find.byTooltip('Expand'));
      await tester.pumpAndSettle();
      expect(find.text('Proxies'), findsNWidgets(2));
    }

    testWidgets('the toggle opens the pane over the content', (tester) async {
      await tester.pumpWidget(_sidebar(expanded: false));
      final contentWidth = tester
          .getSize(find.byKey(const ValueKey('content')))
          .width;

      await openOverlay(tester);

      expect(tester.getSize(_sidebarFinder).width, railCompactWidth);
      expect(
        tester.getSize(find.byKey(const ValueKey('content'))).width,
        contentWidth,
      );
      expect(_labelOpacities(tester, 'Proxies'), [1]);
      expect(
        tester.getTopLeft(find.byTooltip('Collapse')),
        tester.getTopLeft(find.byTooltip('Expand')),
      );
      final colorScheme = Theme.of(tester.element(_sidebarFinder)).colorScheme;
      final pane = tester.widget<Surface>(_paneFinder);
      expect(pane.color, colorScheme.chromeSurface);
      expect(
        (pane.shape! as BorderDirectional).end,
        Divider.createBorderSide(tester.element(_sidebarFinder)),
      );

      await tester.tap(find.byTooltip('Collapse'));
      await tester.pumpAndSettle();
      expect(find.text('Proxies'), findsOneWidget);
    });

    testWidgets('the pane covers the safe area around the sidebar', (
      tester,
    ) async {
      const safePadding = EdgeInsets.only(left: 40, top: 24, bottom: 16);
      await tester.pumpWidget(
        _sidebar(expanded: false, safePadding: safePadding),
      );
      final sidebar = tester.getRect(_sidebarFinder);
      expect(sidebar.width, railCompactWidth + safePadding.left);
      final toggle = tester.getTopLeft(find.byTooltip('Expand'));
      expect(toggle.dx, greaterThanOrEqualTo(sidebar.left + safePadding.left));
      expect(toggle.dy, greaterThanOrEqualTo(sidebar.top + safePadding.top));

      await openOverlay(tester);

      final pane = tester.getRect(_paneFinder);
      expect(pane.topLeft, sidebar.topLeft);
      expect(pane.height, sidebar.height);
      expect(pane.width, railExpandedWidth + safePadding.left);
      expect(tester.getTopLeft(find.byTooltip('Collapse')), toggle);
    });

    testWidgets('choosing a row selects it and closes the pane', (
      tester,
    ) async {
      int? selected;
      await tester.pumpWidget(
        _sidebar(expanded: false, onSelected: (index) => selected = index),
      );
      await openOverlay(tester);

      await tester.tap(_shown('Profiles'));
      await tester.pumpAndSettle();
      expect(selected, 2);
      expect(find.text('Profiles'), findsOneWidget);
    });

    testWidgets('a tap outside or escape dismisses the pane', (tester) async {
      await tester.pumpWidget(_sidebar(expanded: false));

      await openOverlay(tester);
      await tester.tapAt(const Offset(600, 300));
      await tester.pumpAndSettle();
      expect(find.text('Proxies'), findsOneWidget);

      await openOverlay(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Proxies'), findsOneWidget);
    });

    testWidgets('a tooltip inside the pane lays out over it', (tester) async {
      const long = 'Подключения и активные соединения';
      await tester.pumpWidget(
        _sidebar(
          expanded: false,
          destinations: const [
            ..._destinations,
            SidebarDestination(glyph: Glyphs.copy, label: long),
          ],
        ),
      );
      await openOverlay(tester);

      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(gesture.removePointer);
      await gesture.addPointer(
        location: tester.getCenter(_shown(long)),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(find.text(long), findsWidgets);
    });

    testWidgets('widening the window closes the pane', (tester) async {
      await tester.pumpWidget(_sidebar(expanded: false));
      await openOverlay(tester);

      await tester.pumpWidget(_sidebar(expanded: false, onToggle: () {}));
      await tester.pump();
      expect(find.text('Proxies'), findsOneWidget);
    });
  });
}
