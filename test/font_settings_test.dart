import 'package:bifu/data/font_scale.dart';
import 'package:bifu/data/models.dart';
import 'package:bifu/data/settings.dart';
import 'package:bifu/ui/localizations.dart';
import 'package:bifu/ui/pages/font_settings_page.dart';
import 'package:bifu/ui/theme.dart';
import 'package:bifu/ui/widgets/comment_tile.dart';
import 'package:bifu/ui/widgets/common.dart';
import 'package:bifu/ui/widgets/feed_card.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _size = Size(412, 915);

Widget _host(BifuSettings settings, Widget child) {
  return ChangeNotifierProvider<BifuSettings>.value(
    value: settings,
    child: Consumer<BifuSettings>(
      builder: (context, s, _) => MediaQuery(
        data: const MediaQueryData(
          size: _size,
          padding: EdgeInsets.only(top: 44, bottom: 24),
          viewPadding: EdgeInsets.only(top: 44, bottom: 24),
        ),
        child: PrismApp(
          theme: bifuTheme(brightness: Brightness.light, accentArgb: 0),
          textScale: s.fontScale,
          minTextScale: fontScaleMin,
          maxTextScale: fontScaleMax,
          localizationsDelegates: BifuUiLocalizations.delegates,
          supportedLocales: const [Locale('zh', 'CN')],
          locale: const Locale('zh', 'CN'),
          builder: (context, inner) => ViewScope(
            size: _size,
            isMobile: true,
            child: inner ?? const SizedBox.shrink(),
          ),
          home: child,
        ),
      ),
    ),
  );
}

Future<BifuSettings> _settings([Map<String, Object> seed = const {}]) async {
  SharedPreferences.setMockInitialValues(seed);
  return BifuSettings(await SharedPreferences.getInstance());
}

void main() {
  group('FontTuning 数据层与设置持久化', () {
    test('stepFontTuning 步进对齐 5% 并夹住范围', () {
      expect(stepFontTuning(1.0, 1), 1.05);
      expect(stepFontTuning(1.0, -1), 0.95);
      expect(stepFontTuning(1.03, 0), 1.05);
      expect(stepFontTuning(2.0, 0), maxFontTuning);
      expect(stepFontTuning(0.1, 0), minFontTuning);
      expect(stepFontTuning(double.nan, 0), 1.0);
    });

    test('编解码往返，缺失分类补齐，未知值安全回退', () {
      final encoded = encodeFontTuning({
        FontCategory.title: const FontTuning(
          scale: 1.15,
          weight: FontWeightChoice.bold,
        ),
      });
      final decoded = decodeFontTuning(encoded);
      expect(decoded[FontCategory.title]!.scale, 1.15);
      expect(decoded[FontCategory.title]!.weight, FontWeightChoice.bold);
      expect(decoded[FontCategory.body]!.isNeutral, isTrue);
      expect(decoded.length, FontCategory.values.length);

      expect(decodeFontTuning('not json'), defaultFontTuning);
      expect(decodeFontTuning(null), defaultFontTuning);
      expect(
        decodeFontTuning('{"comment":{"scale":9,"weight":"nope"}}')[
                FontCategory.comment]!
            .scale,
        maxFontTuning,
      );
      expect(
        decodeFontTuning('{"comment":{"scale":9,"weight":"nope"}}')[
                FontCategory.comment]!
            .weight,
        FontWeightChoice.inherit,
      );
    });

    test('isDefaultFontTuning 只在全默认时返回 true', () {
      expect(isDefaultFontTuning(defaultFontTuning), isTrue);
      expect(
        isDefaultFontTuning(
          normalizeFontTuning({
            FontCategory.comment: const FontTuning(scale: 1.1),
          }),
        ),
        isFalse,
      );
    });

    test('shiftFontWeight 按档位偏移并夹紧到 w100..w900', () {
      expect(shiftFontWeight(FontWeight.w400, 0), FontWeight.w400);
      expect(shiftFontWeight(FontWeight.w400, -1), FontWeight.w300);
      expect(shiftFontWeight(FontWeight.w400, 1), FontWeight.w500);
      expect(shiftFontWeight(FontWeight.w400, 2), FontWeight.w600);
      expect(shiftFontWeight(FontWeight.w400, 3), FontWeight.w700);
      expect(shiftFontWeight(FontWeight.w600, 2), FontWeight.w800);
      expect(shiftFontWeight(FontWeight.w700, 5), FontWeight.w900);
      expect(shiftFontWeight(FontWeight.w200, -5), FontWeight.w100);
    });

    test('BifuSettings 持久化全局字号与分类微调，并支持一键重置', () async {
      final settings = await _settings({'font_scale': 1.8});
      expect(settings.fontScale, fontScaleMax);
      expect(isDefaultFontTuning(settings.fontTuning), isTrue);

      settings.applyFontScale(0.95);
      await settings.adjustFontTuning(FontCategory.title, scaleSteps: 2);
      await settings.adjustFontTuning(
        FontCategory.comment,
        weight: FontWeightChoice.bold,
      );

      expect(settings.fontScale, 0.95);
      expect(settings.tuningOf(FontCategory.title).scale, 1.1);
      expect(
        settings.tuningOf(FontCategory.comment).weight,
        FontWeightChoice.bold,
      );
      expect(settings.tuningOf(FontCategory.body).isNeutral, isTrue);

      final reloaded = BifuSettings(await SharedPreferences.getInstance());
      expect(reloaded.fontScale, 0.95);
      expect(reloaded.tuningOf(FontCategory.title).scale, 1.1);
      expect(
        reloaded.tuningOf(FontCategory.comment).weight,
        FontWeightChoice.bold,
      );

      settings.resetTypography();
      expect(settings.fontScale, 1.0);
      expect(isDefaultFontTuning(settings.fontTuning), isTrue);
      expect(
        (await SharedPreferences.getInstance()).getString('font_tuning'),
        isNull,
      );
    });
  });

  group('FontSettingsPage 分类调节与实时预览', () {
    testWidgets('五类预览独立响应，调标题不影响正文，全部重置归零', (tester) async {
      tester.view.physicalSize = _size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final settings = await _settings();
      await tester.pumpWidget(_host(settings, const FontSettingsPage()));
      await tester.pumpAndSettle();

      expect(find.text('预览'), findsOneWidget);
      expect(find.text('整体字号'), findsOneWidget);
      expect(find.byKey(const ValueKey('font-scale-slider')), findsOneWidget);
      expect(find.text('全部重置'), findsNothing);

      expect(find.text('生命、宇宙以及一切的终极答案到底是什么？'), findsOneWidget);
      expect(find.text('Longquawl'), findsOneWidget);
      expect(
        find.text('深思，快告诉我们答案！快告诉我们，生命、宇宙以及一切的伟大问题答案！'),
        findsOneWidget,
      );
      expect(find.text('你们不会喜欢这个答案的。'), findsOneWidget);
      expect(find.textContaining('42', findRichText: true), findsOneWidget);

      final titleBefore = tester
          .widget<Text>(find.text('生命、宇宙以及一切的终极答案到底是什么？'))
          .style!
          .fontSize!;
      final bodyBefore = tester
          .widget<Text>(
            find.text('深思，快告诉我们答案！快告诉我们，生命、宇宙以及一切的伟大问题答案！'),
          )
          .style!
          .fontSize!;

      // 标题 +1 档（105%）。
      await tester.scrollUntilVisible(
        find.text('问题标题与信息流标题'),
        220,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      final titleCard = find.ancestor(
        of: find.text('问题标题与信息流标题'),
        matching: find.byType(BifuCard),
      );
      await tester.tap(find.descendant(of: titleCard, matching: find.text('+')));
      await tester.pumpAndSettle();

      expect(settings.tuningOf(FontCategory.title).scale, 1.05);
      expect(find.text('全部重置'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('生命、宇宙以及一切的终极答案到底是什么？'),
        -220,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      final titleAfter = tester
          .widget<Text>(find.text('生命、宇宙以及一切的终极答案到底是什么？'))
          .style!
          .fontSize!;
      final bodyAfter = tester
          .widget<Text>(
            find.text('深思，快告诉我们答案！快告诉我们，生命、宇宙以及一切的伟大问题答案！'),
          )
          .style!
          .fontSize!;
      expect(titleAfter, closeTo(titleBefore * 1.05, 0.01));
      expect(bodyAfter, closeTo(bodyBefore, 0.01));

      // 调整答主名字重为特粗 + 全局缩放 120%，再点「全部重置」。
      await settings.adjustFontTuning(
        FontCategory.author,
        weight: FontWeightChoice.bold,
      );
      settings.applyFontScale(1.2);
      await tester.pumpAndSettle();

      expect(
        tester.widget<Text>(find.text('Longquawl')).style!.fontWeight,
        FontWeight.w700,
      );
      expect(find.text('重置 100%'), findsOneWidget);

      await tester.tap(find.text('全部重置'));
      await tester.pumpAndSettle();

      expect(settings.fontScale, 1.0);
      expect(isDefaultFontTuning(settings.fontTuning), isTrue);
      expect(
        tester.widget<Text>(find.text('Longquawl')).style!.fontWeight,
        FontWeight.w600,
      );
      expect(find.text('全部重置'), findsNothing);
    });

    testWidgets('ZhihuFeedCard 与 CommentTile 实时响应分类字号微调', (tester) async {
      final settings = await _settings({'comment_style': 'merged'});
      const item = ZhihuFeedItem(
        stableKey: 'answer:1',
        type: ZhihuItemType.answer,
        id: 1,
        questionId: 10,
        title: '知乎问题标题样例',
        excerpt: '知乎摘要正文样例',
        author: ZhihuAuthor(id: 'a1', name: '答主甲'),
      );
      const comment = ZhihuComment(
        id: 'c1',
        contentHtml: '<p>一级评论样例</p>',
        plainText: '一级评论样例',
        author: ZhihuAuthor(id: 'a2', name: '评论者乙'),
      );

      await tester.pumpWidget(
        _host(
          settings,
          Column(
            children: [
              ZhihuFeedCard(item: item, onTap: () {}),
              CommentTile(
                comment: comment,
                onLike: () {},
                onReply: () {},
                onAuthorTap: () {},
              ),
            ],
          ),
        ),
      );
      await tester.pump();

      final titleBefore = tester
          .widget<Text>(find.text('知乎问题标题样例'))
          .style!
          .fontSize!;
      final commentBefore = tester
          .widget<CommentRichText>(find.byType(CommentRichText))
          .style
          .fontSize!;

      await settings.adjustFontTuning(FontCategory.title, scaleSteps: 2);
      await settings.adjustFontTuning(
        FontCategory.comment,
        scaleSteps: -2,
        weight: FontWeightChoice.semibold,
      );
      await tester.pump();

      expect(
        tester.widget<Text>(find.text('知乎问题标题样例')).style!.fontSize,
        closeTo(titleBefore * 1.1, 0.01),
      );
      final tunedComment = tester
          .widget<CommentRichText>(find.byType(CommentRichText))
          .style;
      expect(tunedComment.fontSize, closeTo(commentBefore * 0.9, 0.01));
      expect(tunedComment.fontWeight, FontWeight.w600);
    });
  });
}
