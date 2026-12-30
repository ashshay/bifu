import 'package:bifu/ui/localizations.dart';
import 'package:bifu/ui/predictive_back.dart';
import 'package:flutter/material.dart' as material;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart' hide PredictiveBackHost;

Future<GlobalKey<NavigatorState>> _pumpApp(
  WidgetTester tester, {
  bool armed = true,
  Size size = const Size(412, 915),
  double armExtent = double.infinity,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final navKey = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    material.MaterialApp(
      navigatorKey: navKey,
      localizationsDelegates: const [
        ...BifuUiLocalizations.delegates,
        material.DefaultMaterialLocalizations.delegate,
        DefaultWidgetsLocalizations.delegate,
      ],
      supportedLocales: const [Locale('en', 'US')],
      locale: const Locale('en', 'US'),
      home: const material.Scaffold(body: Center(child: material.Text('root'))),
      builder: (context, child) => PredictiveBackEdgeDetector(
        armed: armed,
        armExtent: armExtent,
        child: child ?? const SizedBox.shrink(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  PredictiveBack.coordinator.resetForTest();
  PredictiveBackCompat.resetForTest();
  return navKey;
}

Future<void> _dragFromEdge(
  WidgetTester tester, {
  required Offset from,
  required Offset to,
  int steps = 12,
  bool release = true,
}) async {
  final gesture = await tester.startGesture(from);
  await tester.pump();
  for (var i = 1; i <= steps; i++) {
    final t = i / steps;
    await gesture.moveTo(Offset.lerp(from, to, t)!);
    await tester.pump(const Duration(milliseconds: 16));
  }
  if (release) {
    await gesture.up();
    await tester.pump();
  }
}

CardPageRoute<void> _edgeOnlyRoute(Widget child) =>
    CardPageRoute<void>(builder: (_) => child, dragBackEnabled: false);

void main() {
  tearDown(() {
    PredictiveBack.coordinator.resetForTest();
    PredictiveBackCompat.resetForTest();
    PredictiveBack.enabled = true;
  });

  group('应用内边缘兜底', () {
    testWidgets('左边缘向右拖，页面跟手', (tester) async {
      final navKey = await _pumpApp(tester);
      final route = _edgeOnlyRoute(const material.Text('page2'));
      navKey.currentState!.push(route);
      await tester.pumpAndSettle();
      expect(route.animation!.value, 1);

      await _dragFromEdge(
        tester,
        from: const Offset(4, 570),
        to: const Offset(200, 570),
        release: false,
      );
      expect(route.animation!.value, lessThan(1));
      expect(route.animation!.value, greaterThan(0));
    });

    testWidgets('拖过阈值提交后关闭', (tester) async {
      final navKey = await _pumpApp(tester);
      final route = _edgeOnlyRoute(const material.Text('page2'));
      navKey.currentState!.push(route);
      await tester.pumpAndSettle();

      await _dragFromEdge(
        tester,
        from: const Offset(4, 570),
        to: const Offset(320, 570),
      );
      await tester.pumpAndSettle();
      expect(find.text('page2'), findsNothing);
    });

    testWidgets('拖一点点松手，弹回不关闭', (tester) async {
      final navKey = await _pumpApp(tester);
      final route = _edgeOnlyRoute(const material.Text('page2'));
      navKey.currentState!.push(route);
      await tester.pumpAndSettle();

      await _dragFromEdge(
        tester,
        from: const Offset(4, 570),
        to: const Offset(40, 570),
        steps: 4,
      );
      await tester.pumpAndSettle();
      expect(find.text('page2'), findsOneWidget);
      expect(route.animation!.value, closeTo(1, 0.01));
    });

    testWidgets('右边缘向左拖同样跟手（ColorOS 右侧失效回归）', (tester) async {
      final navKey = await _pumpApp(tester);
      final route = _edgeOnlyRoute(const material.Text('page2'));
      navKey.currentState!.push(route);
      await tester.pumpAndSettle();

      await _dragFromEdge(
        tester,
        from: const Offset(408, 570),
        to: const Offset(200, 570),
        release: false,
      );
      expect(route.animation!.value, lessThan(1));
    });

    testWidgets('右边缘拖过阈值提交后关闭', (tester) async {
      final navKey = await _pumpApp(tester);
      final route = _edgeOnlyRoute(const material.Text('page2'));
      navKey.currentState!.push(route);
      await tester.pumpAndSettle();

      await _dragFromEdge(
        tester,
        from: const Offset(408, 570),
        to: const Offset(60, 570),
      );
      await tester.pumpAndSettle();
      expect(find.text('page2'), findsNothing);
    });

    testWidgets('armed=false 时完全不接管', (tester) async {
      final navKey = await _pumpApp(tester, armed: false);
      final route = _edgeOnlyRoute(const material.Text('page2'));
      navKey.currentState!.push(route);
      await tester.pumpAndSettle();

      await _dragFromEdge(
        tester,
        from: const Offset(4, 570),
        to: const Offset(320, 570),
        release: false,
      );
      expect(route.animation!.value, 1);
      expect(find.text('page2'), findsOneWidget);
    });

    testWidgets('屏幕中部起手不接管', (tester) async {
      final navKey = await _pumpApp(tester);
      final route = _edgeOnlyRoute(const material.Text('page2'));
      navKey.currentState!.push(route);
      await tester.pumpAndSettle();

      await _dragFromEdge(
        tester,
        from: const Offset(200, 570),
        to: const Offset(400, 570),
        release: false,
      );
      expect(route.animation!.value, 1);
    });

    testWidgets('有限 200dp 条带之外仍不接管', (tester) async {
      final navKey = await _pumpApp(tester, armExtent: 200);
      final route = _edgeOnlyRoute(const material.Text('page2'));
      navKey.currentState!.push(route);
      await tester.pumpAndSettle();

      await _dragFromEdge(
        tester,
        from: const Offset(4, 120),
        to: const Offset(320, 120),
        release: false,
      );
      expect(route.animation!.value, 1);
    });

    testWidgets('默认整屏高度都接管：顶部边缘也跟手', (tester) async {
      final navKey = await _pumpApp(tester);
      final route = _edgeOnlyRoute(const material.Text('page2'));
      navKey.currentState!.push(route);
      await tester.pumpAndSettle();

      await _dragFromEdge(
        tester,
        from: const Offset(4, 80),
        to: const Offset(200, 80),
        release: false,
      );
      expect(route.animation!.value, lessThan(1));
      expect(route.animation!.value, greaterThan(0));
    });

    testWidgets('默认整屏高度都接管：底部边缘也跟手', (tester) async {
      final navKey = await _pumpApp(tester);
      final route = _edgeOnlyRoute(const material.Text('page2'));
      navKey.currentState!.push(route);
      await tester.pumpAndSettle();

      await _dragFromEdge(
        tester,
        from: const Offset(408, 860),
        to: const Offset(200, 860),
        release: false,
      );
      expect(route.animation!.value, lessThan(1));
      expect(route.animation!.value, greaterThan(0));
    });

    testWidgets('根页面处没有可返回目标，不接管也不崩', (tester) async {
      await _pumpApp(tester);
      expect(PredictiveBack.coordinator.resolveTarget(), isNull);
      await _dragFromEdge(
        tester,
        from: const Offset(4, 570),
        to: const Offset(320, 570),
      );
      await tester.pumpAndSettle();
      expect(find.text('root'), findsOneWidget);
    });

    testWidgets('RTL 下反向：从左边缘起手不算返回', (tester) async {
      final navKey = GlobalKey<NavigatorState>();
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        material.MaterialApp(
          navigatorKey: navKey,
          localizationsDelegates: const [
            ...BifuUiLocalizations.delegates,
            material.DefaultMaterialLocalizations.delegate,
            DefaultWidgetsLocalizations.delegate,
          ],
          supportedLocales: const [Locale('en', 'US')],
          locale: const Locale('en', 'US'),
          home: const material.Scaffold(
            body: Center(child: material.Text('root')),
          ),
          builder: (context, child) => Directionality(
            textDirection: TextDirection.rtl,
            child: PredictiveBackEdgeDetector(
              child: child ?? const SizedBox.shrink(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      PredictiveBack.coordinator.resetForTest();

      final route = _edgeOnlyRoute(const material.Text('page2'));
      navKey.currentState!.push(route);
      await tester.pumpAndSettle();

      await _dragFromEdge(
        tester,
        from: const Offset(4, 570),
        to: const Offset(320, 570),
        release: false,
      );
      expect(route.animation!.value, 1);
    });
  });

  group('档位联动', () {
    test('armed 变化会推给监听者', () {
      PredictiveBackCompat.resetForTest();
      expect(PredictiveBackCompat.armedListenable.value, isTrue);
      for (var i = 0; i < PredictiveBackCompat.fallbackConfidence; i++) {
        PredictiveBackCompat.onProbe(
          const PredictiveBackProbe(
            hadTouch: true,
            updateCount: 0,
            maxProgress: 0,
            duration: Duration(milliseconds: 100),
            committed: true,
            fromSystem: true,
          ),
        );
      }
      expect(PredictiveBackCompat.armedListenable.value, isTrue);

      for (var i = 0; i < PredictiveBackCompat.nativeConfidence; i++) {
        PredictiveBackCompat.onProbe(
          const PredictiveBackProbe(
            hadTouch: true,
            updateCount: 5,
            maxProgress: 0.6,
            duration: Duration(milliseconds: 300),
            committed: true,
            fromSystem: true,
          ),
        );
      }
      expect(PredictiveBackCompat.armedListenable.value, isFalse);
    });
  });
}
