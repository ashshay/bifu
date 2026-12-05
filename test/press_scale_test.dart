import 'package:bifu/ui/widgets/press_scale.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// 目标实际绘制宽度（`getRect` 会带上祖先缩放变换），用来判断有没有缩小。
double _widthOf(WidgetTester tester, Key key) =>
    tester.getRect(find.byKey(key)).width;

Widget _host(Widget child) => MediaQuery(
  data: const MediaQueryData(size: Size(400, 400)),
  child: Directionality(
    textDirection: TextDirection.ltr,
    child: Center(child: child),
  ),
);

void main() {
  const targetKey = ValueKey('press-target');

  testWidgets('长按档：轻触不会出现缩放', (tester) async {
    await tester.pumpWidget(
      _host(
        PressScale(
          scale: 0.9,
          longPressOnly: true,
          child: const SizedBox(
            key: targetKey,
            width: 200,
            height: 120,
            child: Text('card'),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(targetKey));
    await tester.pump(const Duration(milliseconds: 200));
    expect(_widthOf(tester, targetKey), moreOrLessEquals(200.0, epsilon: 0.5));
  });

  testWidgets('长按档：按住超过长按阈值才缩放，松手回弹', (tester) async {
    await tester.pumpWidget(
      _host(
        PressScale(
          scale: 0.9,
          longPressOnly: true,
          child: const SizedBox(
            key: targetKey,
            width: 200,
            height: 120,
            child: Text('card'),
          ),
        ),
      ),
    );

    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(targetKey)),
    );
    await tester.pump(const Duration(milliseconds: 300));
    // 还没到长按阈值：仍是原尺寸
    expect(_widthOf(tester, targetKey), moreOrLessEquals(200.0, epsilon: 0.5));

    await tester.pump(const Duration(milliseconds: 400));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(_widthOf(tester, targetKey), lessThan(198.0));

    await gesture.up();
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(_widthOf(tester, targetKey), moreOrLessEquals(200.0, epsilon: 0.5));
  });

  testWidgets('长按档：按住后开始拖动立刻取消缩放', (tester) async {
    await tester.pumpWidget(
      _host(
        PressScale(
          scale: 0.9,
          longPressOnly: true,
          child: const SizedBox(
            key: targetKey,
            width: 200,
            height: 120,
            child: Text('card'),
          ),
        ),
      ),
    );

    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(targetKey)),
    );
    await tester.pump(const Duration(milliseconds: 700));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(_widthOf(tester, targetKey), lessThan(198.0));

    // 拖动阅读：手指移动超过系统滑动阈值即取消
    await gesture.moveBy(const Offset(0, -40));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(_widthOf(tester, targetKey), moreOrLessEquals(200.0, epsilon: 0.5));
    await gesture.up();
  });

  testWidgets('长按档：列表滚动时不缩放', (tester) async {
    final scrollController = ScrollController();
    addTearDown(scrollController.dispose);
    await tester.pumpWidget(
      _host(
        SizedBox(
          width: 200,
          height: 240,
          child: ListView.builder(
            controller: scrollController,
            itemCount: 20,
            itemBuilder: (context, index) => PressScale(
              scale: 0.9,
              longPressOnly: true,
              child: SizedBox(
                key: index == 0 ? targetKey : null,
                width: 200,
                height: 120,
                child: Text('row $index'),
              ),
            ),
          ),
        ),
      ),
    );

    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(targetKey)),
    );
    await tester.pump(const Duration(milliseconds: 200));
    // 拖动列表：滚动一旦发生就取消按压
    await gesture.moveBy(const Offset(0, -80));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 500));
    expect(_widthOf(tester, targetKey), moreOrLessEquals(200.0, epsilon: 0.5));
    await gesture.up();
    await tester.pumpAndSettle();
  });
}
