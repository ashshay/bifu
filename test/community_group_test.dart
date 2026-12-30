import 'package:bifu/data/settings.dart';
import 'package:bifu/ui/localizations.dart';
import 'package:bifu/ui/pages/community_group_page.dart';
import 'package:bifu/ui/settings_index.dart';
import 'package:bifu/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _host(BifuSettings settings, Widget child) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<BifuSettings>.value(value: settings),
    ],
    child: MediaQuery(
      data: const MediaQueryData(
        size: Size(412, 915),
        padding: EdgeInsets.only(top: 44, bottom: 24),
        viewPadding: EdgeInsets.only(top: 44, bottom: 24),
      ),
      child: PrismApp(
        theme: bifuTheme(
          brightness: Brightness.light,
          accentArgb: defaultAccent.toARGB32(),
          style: settings.activeColorStyle,
          uiStyle: settings.uiStyle,
          contrastLevel: settings.contrastLevel.value,
          pureBlack: settings.pureBlack,
          m3Glass: settings.m3GlassConfig,
        ),
        localizationsDelegates: BifuUiLocalizations.delegates,
        supportedLocales: const [Locale('zh', 'CN')],
        locale: const Locale('zh', 'CN'),
        builder: (context, inner) => ViewScope(
          size: const Size(412, 915),
          isMobile: true,
          child: inner ?? const SizedBox.shrink(),
        ),
        home: child,
      ),
    ),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('交流群提示标记持久化，设置搜索能直达', () async {
    final prefs = await SharedPreferences.getInstance();
    final settings = BifuSettings(prefs);
    expect(settings.communityGroupPromptSeen, isFalse);

    settings.applyCommunityGroupPromptSeen(true);
    final reloaded = BifuSettings(await SharedPreferences.getInstance());
    expect(reloaded.communityGroupPromptSeen, isTrue);

    expect(
      searchSettingsIndex('交流群').map((entry) => entry.title),
      contains('软件交流群'),
    );
    expect(
      searchSettingsIndex('软件交流群').map((entry) => entry.title),
      contains('软件交流群'),
    );
    expect(
      searchSettingsIndex('1015923440').map((entry) => entry.title),
      contains('软件交流群'),
    );
  });

  test('交流群提示标记不随备份导出或导入', () async {
    final prefs = await SharedPreferences.getInstance();
    final settings = BifuSettings(prefs);
    settings.applyCommunityGroupPromptSeen(true);
    expect(settings.exportPrefsMap().containsKey('community_group_prompt_seen'), isFalse);

    // 换一台 / 恢复旧备份：导入里即使带了这个键，也不能把它写成「已展示」。
    SharedPreferences.setMockInitialValues({});
    final restored = BifuSettings(await SharedPreferences.getInstance());
    await restored.importPrefsMap({'community_group_prompt_seen': true});
    final reloaded = BifuSettings(await SharedPreferences.getInstance());
    expect(reloaded.communityGroupPromptSeen, isFalse);
  });

  testWidgets('软件交流群页面显示群名群号，复制按钮写入剪贴板', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final settings = BifuSettings(await SharedPreferences.getInstance());
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        calls.add(call);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await tester.pumpWidget(_host(settings, const CommunityGroupPage()));
    await tester.pumpAndSettle();

    expect(find.text(communityGroupName), findsOneWidget);
    expect(find.text(communityGroupNumber), findsOneWidget);
    final avatar = tester.widget<Image>(
      find.byKey(const ValueKey('community-group-avatar-96')),
    );
    expect(
      (avatar.image as AssetImage).assetName,
      communityGroupAvatarAsset,
    );
    await tester.tap(find.byKey(const ValueKey('community-group-copy')));
    await tester.pumpAndSettle();

    final writes = calls
        .where((call) => call.method == 'Clipboard.setData')
        .toList();
    expect(writes, hasLength(1));
    expect((writes.single.arguments as Map)['text'], communityGroupNumber);
  });
}
