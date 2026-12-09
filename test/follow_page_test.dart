/// 关注页去掉标题栏：胶囊直接贴状态栏，未登录时也给登录入口。
library;

import 'dart:io';

import 'package:bifu/data/account_store.dart';
import 'package:bifu/ui/localizations.dart';
import 'package:bifu/ui/pages/follow_page.dart';
import 'package:bifu/ui/theme.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _pumpGuest(WidgetTester tester) async {
  final accounts = await tester.runAsync(() async {
    SharedPreferences.setMockInitialValues({});
    return AccountStore.open(
      await Directory.systemTemp.createTemp('bifu_follow_page_guest'),
    );
  });
  tester.view.physicalSize = const Size(412, 915);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MediaQuery(
      data: const MediaQueryData(size: Size(412, 915)),
      child: MultiProvider(
        providers: [
          ChangeNotifierProvider<AccountStore>.value(value: accounts!),
        ],
        child: PrismApp(
          theme: bifuTheme(
            brightness: Brightness.light,
            accentArgb: 0xFF0066FF,
          ),
          liquidGlass: null,
          localizationsDelegates: BifuUiLocalizations.delegates,
          supportedLocales: const [Locale('zh', 'CN')],
          locale: const Locale('zh', 'CN'),
          builder: (context, inner) => ViewScope(
            size: MediaQuery.sizeOf(context),
            isMobile: true,
            child: inner ?? const SizedBox.shrink(),
          ),
          home: const FollowPage(),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
}

void main() {
  testWidgets('关注页不再有「关注」标题栏', (tester) async {
    await _pumpGuest(tester);

    // 标题（原来顶栏那一行）已经不存在；胶囊与内容仍在。
    expect(find.text('关注'), findsNothing);
    expect(find.text('登录后查看关注内容'), findsOneWidget);
  });
}
