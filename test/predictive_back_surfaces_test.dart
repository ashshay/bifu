import 'dart:async';

import 'package:bifu/ui/localizations.dart';
import 'package:bifu/ui/predictive_back.dart';
import 'package:flutter/material.dart' as material;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart' hide PredictiveBackHost;

Future<void> _send(
  WidgetTester tester,
  String method, {
  double progress = 0,
  List<double>? touchOffset,
}) {
  final isGesture =
      method == 'startBackGesture' || method == 'updateBackGestureProgress';
  final args = isGesture
      ? <String, Object?>{
          'touchOffset': touchOffset ?? <double>[10, 300],
          'progress': progress,
          'swipeEdge': 0,
        }
      : null;
  unawaited(
    tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'flutter/backgesture',
      const StandardMethodCodec().encodeMethodCall(MethodCall(method, args)),
      null,
    ),
  );
  return tester.pump();
}

Future<GlobalKey<NavigatorState>> _pumpApp(
  WidgetTester tester, {
  Size size = const Size(412, 915),
  UiStyle uiStyle = UiStyle.prism,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final navKey = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    PrismApp(
      navigatorKey: navKey,
      uiStyle: uiStyle,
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
      builder: (context, child) => ViewScope(
        size: size,
        isMobile: size.shortestSide < 600,
        child: child ?? const SizedBox.shrink(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  PredictiveBack.coordinator.resetForTest();
  PredictiveBackCompat.resetForTest();
  return navKey;
}

void main() {
  tearDown(() {
    PredictiveBack.coordinator.resetForTest();
    PredictiveBackCompat.resetForTest();
    PredictiveBack.enabled = true;
  });

  group('弹层表面', () {
    testWidgets('底部弹窗跟手、取消回弹、提交关闭', (tester) async {
      final navKey = await _pumpApp(tester);
      unawaited(
        showSheet<void>(
          context: navKey.currentState!.context,
          builder: (_) => const SizedBox(
            height: 200,
            child: Center(child: material.Text('sheet')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('sheet'), findsOneWidget);

      await _send(tester, 'startBackGesture', progress: 0.4);
      await _send(tester, 'updateBackGestureProgress', progress: 0.6);
      expect(find.text('sheet'), findsOneWidget);

      await _send(tester, 'cancelBackGesture');
      await tester.pumpAndSettle();
      expect(find.text('sheet'), findsOneWidget);

      await _send(tester, 'startBackGesture', progress: 0.8);
      await _send(tester, 'commitBackGesture');
      await tester.pumpAndSettle();
      expect(find.text('sheet'), findsNothing);
    });

    testWidgets('M3 底部弹窗跟手、取消回弹、提交关闭', (tester) async {
      final navKey = await _pumpApp(tester, uiStyle: UiStyle.material3);
      unawaited(
        showM3ModalBottomSheet<void>(
          context: navKey.currentState!.context,
          builder: (_) => const SizedBox(
            height: 200,
            child: Center(child: material.Text('m3sheet')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('m3sheet'), findsOneWidget);

      final target = PredictiveBack.coordinator.resolveTarget();
      expect(target, isNotNull);

      await _send(tester, 'startBackGesture', progress: 0.4);
      expect(target!.animation!.value, closeTo(0.6, 0.01));
      await _send(tester, 'cancelBackGesture');
      await tester.pumpAndSettle();
      expect(find.text('m3sheet'), findsOneWidget);

      await _send(tester, 'startBackGesture', progress: 0.65);
      await _send(tester, 'commitBackGesture');
      expect(target.animation!.value, lessThanOrEqualTo(0.35));
      expect(target.animation!.value, greaterThan(0.0));
      await tester.pumpAndSettle();
      expect(find.text('m3sheet'), findsNothing);
    });

    testWidgets('对话框跟手，提交后关闭', (tester) async {
      final navKey = await _pumpApp(tester);
      unawaited(
        showFloatingDialog<void>(
          context: navKey.currentState!.context,
          child: const AlertDialog(
            title: '标题',
            child: material.Text('内容'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('内容'), findsOneWidget);

      await _send(tester, 'startBackGesture', progress: 0.3);
      await _send(tester, 'updateBackGestureProgress', progress: 0.5);
      expect(find.text('内容'), findsOneWidget);

      await _send(tester, 'commitBackGesture');
      await tester.pumpAndSettle();
      expect(find.text('内容'), findsNothing);
    });

    testWidgets('被 PopScope 拦下的页面不预览返回，也不被手势绕过', (tester) async {
      final navKey = await _pumpApp(tester);
      final route = CardPageRoute<void>(
        builder: (_) => const PopScope(
          canPop: false,
          child: Center(child: material.Text('锁定')),
        ),
      );
      unawaited(navKey.currentState!.push(route));
      await tester.pumpAndSettle();
      expect(find.text('锁定'), findsOneWidget);

      await _send(tester, 'startBackGesture', progress: 0.6);
      expect(route.animation!.value, 1);
      await _send(tester, 'commitBackGesture');
      await tester.pumpAndSettle();
      expect(find.text('锁定'), findsOneWidget);
    });
  });

  group('嵌套与优先级', () {
    testWidgets('嵌套 Navigator 时只驱动最内层', (tester) async {
      final navKey = await _pumpApp(tester);
      final innerKey = GlobalKey<NavigatorState>();
      final innerRoute = CardPageRoute<void>(
        builder: (_) => const material.Text('innermost'),
      );
      final outerRoute = CardPageRoute<void>(
        builder: (_) => Navigator(
          key: innerKey,
          onGenerateRoute: (_) => CardPageRoute<void>(
            builder: (_) => const material.Text('inner-root'),
          ),
        ),
      );
      unawaited(navKey.currentState!.push(outerRoute));
      await tester.pumpAndSettle();
      unawaited(innerKey.currentState!.push(innerRoute));
      await tester.pumpAndSettle();
      expect(find.text('innermost'), findsOneWidget);

      await _send(tester, 'startBackGesture', progress: 0.5);
      expect(innerRoute.animation!.value, closeTo(0.5, 0.01));
      expect(outerRoute.animation!.value, 1);

      await _send(tester, 'cancelBackGesture');
      await tester.pumpAndSettle();
      expect(innerRoute.animation!.value, 1);
      expect(find.text('innermost'), findsOneWidget);
    });

    testWidgets('根页面处没有可返回目标时不接管', (tester) async {
      await _pumpApp(tester);
      expect(PredictiveBack.coordinator.resolveTarget(), isNull);
      expect(find.text('root'), findsOneWidget);
    });
  });

  group('应用层档位', () {
    test('连续失败两次回到兜底档，连续成功两次转原生档', () {
      PredictiveBackCompat.onProbe(
        const PredictiveBackProbe(
          hadTouch: true,
          updateCount: 0,
          maxProgress: 0,
          duration: Duration(milliseconds: 120),
          committed: true,
          fromSystem: true,
        ),
      );
      PredictiveBackCompat.onProbe(
        const PredictiveBackProbe(
          hadTouch: true,
          updateCount: 0,
          maxProgress: 0,
          duration: Duration(milliseconds: 120),
          committed: true,
          fromSystem: true,
        ),
      );
      expect(PredictiveBackCompat.fallbackArmed, isTrue);
      expect(PredictiveBackCompat.nativeUsable, isFalse);

      for (var i = 0; i < PredictiveBackCompat.nativeConfidence; i++) {
        PredictiveBackCompat.onProbe(
          const PredictiveBackProbe(
            hadTouch: true,
            updateCount: 6,
            maxProgress: 0.7,
            duration: Duration(milliseconds: 320),
            committed: true,
            fromSystem: true,
          ),
        );
      }
      expect(PredictiveBackCompat.nativeUsable, isTrue);
      expect(PredictiveBackCompat.fallbackArmed, isFalse);
    });

    test('进度恒为 0 也判为失败，无触摸硬件返回键不计入失败统计', () {
      PredictiveBackCompat.onProbe(
        const PredictiveBackProbe(
          hadTouch: true,
          updateCount: 8,
          maxProgress: 0,
          duration: Duration(milliseconds: 300),
          committed: false,
          fromSystem: true,
        ),
      );
      expect(PredictiveBackCompat.nativeUsable, isFalse);

      for (var i = 0; i < PredictiveBackCompat.nativeConfidence; i++) {
        PredictiveBackCompat.onProbe(
          const PredictiveBackProbe(
            hadTouch: true,
            updateCount: 6,
            maxProgress: 0.7,
            duration: Duration(milliseconds: 300),
            committed: true,
            fromSystem: true,
          ),
        );
      }
      expect(PredictiveBackCompat.nativeUsable, isTrue);

      for (var i = 0; i < 3; i++) {
        PredictiveBackCompat.onProbe(
          const PredictiveBackProbe(
            hadTouch: false,
            updateCount: 0,
            maxProgress: 0,
            duration: Duration(milliseconds: 10),
            committed: true,
            fromSystem: true,
          ),
        );
      }
      expect(PredictiveBackCompat.nativeUsable, isTrue);
    });
  });
}
