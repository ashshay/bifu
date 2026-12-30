import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bifu/ui/widgets/tab_transition.dart';

void main() {
  testWidgets('切换页签时播放 Fade-Through，Prism 与 M3 共用', (tester) async {
    var index = 0;
    late StateSetter setState;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: StatefulBuilder(
            builder: (context, set) {
              setState = set;
              return TabCrossFadeHost(
                index: index,
                children: const [Text('feed'), Text('discover')],
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<FadeTransition>(find.byType(FadeTransition)).opacity.value,
      1,
    );

    setState(() => index = 1);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    expect(
      tester.widget<FadeTransition>(find.byType(FadeTransition)).opacity.value,
      lessThan(1),
    );

    await tester.pumpAndSettle();
    expect(
      tester.widget<FadeTransition>(find.byType(FadeTransition)).opacity.value,
      1,
    );
    expect(find.text('discover'), findsOneWidget);
  });

  testWidgets('系统要求移除动画时直接切页', (tester) async {
    var index = 0;
    late StateSetter setState;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: StatefulBuilder(
            builder: (context, set) {
              setState = set;
              return TabCrossFadeHost(
                index: index,
                children: const [Text('feed'), Text('discover')],
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(FadeTransition), findsNothing);

    setState(() => index = 1);
    await tester.pump();
    expect(find.byType(FadeTransition), findsNothing);
    expect(find.text('discover'), findsOneWidget);
  });
}
