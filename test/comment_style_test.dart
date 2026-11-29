import 'package:bifu/data/models.dart';
import 'package:bifu/data/settings.dart';
import 'package:bifu/ui/localizations.dart';
import 'package:bifu/ui/theme.dart';
import 'package:bifu/ui/widgets/comment_tile.dart';
import 'package:bifu/ui/widgets/common.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _author = ZhihuAuthor(id: 'u1', name: '爱丽丝');
const _comment = ZhihuComment(
  id: 'c1',
  contentHtml: '<p>评论区样式的样例评论</p>',
  plainText: '评论区样式的样例评论',
  author: _author,
  ipInfo: '北京',
  voteCount: 7,
  childCount: 2,
);

Future<BifuSettings> _settings([
  Map<String, Object> initial = const {},
]) async {
  SharedPreferences.setMockInitialValues(initial);
  return BifuSettings(await SharedPreferences.getInstance());
}

Widget _host(BifuSettings settings) {
  return ChangeNotifierProvider<BifuSettings>.value(
    value: settings,
    child: PrismApp(
      theme: bifuTheme(brightness: Brightness.light, accentArgb: 0),
      localizationsDelegates: BifuUiLocalizations.delegates,
      supportedLocales: const [Locale('zh', 'CN')],
      locale: const Locale('zh', 'CN'),
      builder: (context, inner) => ViewScope(
        size: MediaQuery.sizeOf(context),
        isMobile: true,
        child: inner ?? const SizedBox.shrink(),
      ),
      home: Padding(
        padding: const EdgeInsets.all(14),
        child: CommentTile(
          comment: _comment,
          onLike: () {},
          onReply: () {},
          onAuthorTap: () {},
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('卡片样式画一张卡片，融合样式贴在页面底色上', (tester) async {
    final settings = await _settings();
    await tester.pumpWidget(_host(settings));
    await tester.pumpAndSettle();

    expect(settings.commentStyle, CommentStyle.card);
    expect(find.byType(BifuCard), findsOneWidget);
    expect(find.textContaining('查看全部 2 条回复'), findsOneWidget);

    await settings.setCommentStyle(CommentStyle.merged);
    await tester.pumpAndSettle();

    expect(find.byType(BifuCard), findsNothing);
    // 融合样式把楼中楼收成一条横条，文案不变，字号与卡片式对齐不再偏大。
    expect(find.textContaining('查看全部 2 条回复'), findsOneWidget);
    expect(find.text('评论区样式的样例评论'), findsOneWidget);

    final mergedAuthor = tester.widget<Text>(find.text('爱丽丝'));
    final mergedBody = tester.widget<CommentRichText>(
      find.byType(CommentRichText),
    );
    final mergedMeta = tester.widget<Text>(find.textContaining('北京'));
    final mergedBar = tester.widget<Text>(find.text('查看全部 2 条回复'));
    expect(mergedAuthor.style?.fontSize, closeTo(15.0, 0.01));
    expect(mergedBody.style.fontSize, closeTo(15.0, 0.01));
    expect(mergedMeta.style?.fontSize, closeTo(12.0, 0.01));
    expect(mergedBar.style?.fontSize, closeTo(13.0, 0.01));
  });

  testWidgets('楼中楼融合样式字号与卡片式对齐（15pt）', (tester) async {
    final settings = await _settings({'comment_style': 'merged'});
    await tester.pumpWidget(
      ChangeNotifierProvider<BifuSettings>.value(
        value: settings,
        child: PrismApp(
          theme: bifuTheme(brightness: Brightness.light, accentArgb: 0),
          localizationsDelegates: BifuUiLocalizations.delegates,
          supportedLocales: const [Locale('zh', 'CN')],
          locale: const Locale('zh', 'CN'),
          builder: (context, inner) => ViewScope(
            size: MediaQuery.sizeOf(context),
            isMobile: true,
            child: inner ?? const SizedBox.shrink(),
          ),
          home: Padding(
            padding: const EdgeInsets.all(14),
            child: SubCommentTile(
              comment: _comment,
              onLike: () {},
              onReply: () {},
              onAuthorTap: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final subAuthor = tester.widget<Text>(find.text('爱丽丝'));
    final subBody = tester.widget<CommentRichText>(
      find.byType(CommentRichText),
    );
    final subMeta = tester.widget<Text>(find.textContaining('北京'));
    expect(subAuthor.style?.fontSize, closeTo(15.0, 0.01));
    expect(subBody.style.fontSize, closeTo(15.0, 0.01));
    expect(subMeta.style?.fontSize, closeTo(12.0, 0.01));
  });

  test('评论区样式写进 SharedPreferences，读到就还原', () async {
    final settings = await _settings();
    await settings.setCommentStyle(CommentStyle.merged);

    final reopened = await _settings({'comment_style': 'merged'});
    expect(reopened.commentStyle, CommentStyle.merged);

    final fallback = await _settings({'comment_style': 'unexpected'});
    expect(fallback.commentStyle, CommentStyle.card);
  });
}
