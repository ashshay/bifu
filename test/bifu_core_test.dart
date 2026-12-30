import 'dart:io';

import 'package:bifu/core/html_ast.dart';
import 'package:bifu/core/mobile_crypto.dart';
import 'package:bifu/core/zhihu_emojis.dart';
import 'package:bifu/core/zhihu_links.dart';
import 'package:bifu/core/zse_signer.dart';
import 'package:bifu/data/account_store.dart';
import 'package:bifu/data/client.dart';
import 'package:bifu/data/filter_engine.dart';
import 'package:bifu/data/local_db.dart';
import 'package:bifu/data/login_service.dart';
import 'package:bifu/data/models.dart';
import 'package:bifu/data/repo.dart';
import 'package:bifu/data/settings.dart';
import 'package:bifu/ui/localizations.dart';
import 'package:bifu/ui/pages/article_page.dart';
import 'package:bifu/ui/pages/comment_page.dart';
import 'package:bifu/ui/theme.dart';
import 'package:bifu/ui/widgets/answer_header.dart';
import 'package:bifu/ui/widgets/comment_tile.dart';
import 'package:bifu/ui/widgets/profile_header.dart';
import 'package:bifu/ui/widgets/rich_content.dart';
import 'package:bifu/ui/widgets/segmented_capsule.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('ZseSigner (x-zse-96 v2)', () {
    test('produces deterministic valid 2.0_ signature header', () {
      const url =
          'https://www.zhihu.com/api/v3/feed/topstory/recommend?desktop=true&limit=10';
      const dc0 = 'ABC1234567890|1700000000';
      final sig1 = ZseSigner.createZse96Header(url: url, dc0: dc0);
      final sig2 = ZseSigner.createZse96Header(url: url, dc0: dc0);
      expect(sig1, startsWith('2.0_'));
      expect(sig1, equals(sig2));
      expect(sig1.length, greaterThan(40));
    });

    test('incorporates JSON body when provided', () {
      const url = 'https://www.zhihu.com/api/v4/answers/123/voters';
      const dc0 = 'TEST_DC0';
      final noBody = ZseSigner.createZse96Header(url: url, dc0: dc0);
      final withBody = ZseSigner.createZse96Header(
        url: url,
        dc0: dc0,
        body: '{"type":"up"}',
      );
      expect(noBody, isNot(equals(withBody)));
    });
  });

  group('Mobile Crypto & Login helpers', () {
    test('ZhihuMessageBodyEncryptor produces base64 cipher', () {
      final cipher = ZhihuMessageBodyEncryptor.encrypt(
        'client_id=8d5227e0aaaa4797a763ac64e0c3b8&grant_type=digits',
      );
      expect(cipher, isNotEmpty);
      expect(cipher.length % 4, 0);
    });

    test('HMAC-SHA1 matches RFC 2202 vector', () {
      expect(
        hmacSha1Hex('key', 'The quick brown fox jumps over the lazy dog'),
        'de7c9b85b8b78aa6bc8a7a36f70a90701c9db4d9',
      );
    });

    test('Phone normalization validates mainland numbers', () {
      expect(ZhihuPhoneLoginSession.normalizePhone('13800138000'), '+8613800138000');
      expect(ZhihuPhoneLoginSession.normalizePhone('+86 138-0013-8000'), '+8613800138000');
      expect(
        () => ZhihuPhoneLoginSession.normalizePhone('12345'),
        throwsArgumentError,
      );
    });

    test('parseCookieAssignments skips cookie attributes', () {
      final map = parseCookieAssignments(
        'z_c0=abc123; Path=/; HttpOnly; d_c0=xyz=789; Domain=.zhihu.com',
      );
      expect(map['z_c0'], 'abc123');
      expect(map['d_c0'], 'xyz=789');
      expect(map.containsKey('Path'), isFalse);
      expect(map.containsKey('Domain'), isFalse);
    });
  });

  group('Zhihu link resolver', () {
    test('resolves web, zhuanlan, redirect and zhihu:// links', () {
      final ans = resolveZhihuLink(
        'https://www.zhihu.com/question/12345/answer/67890',
      );
      expect(ans, isA<ZhihuAnswerTarget>());
      expect((ans as ZhihuAnswerTarget).answerId, 67890);
      expect(ans.questionId, 12345);

      final art = resolveZhihuLink('https://zhuanlan.zhihu.com/p/555666');
      expect(art, isA<ZhihuArticleTarget>());
      expect((art as ZhihuArticleTarget).articleId, 555666);

      final redir = resolveZhihuLink(
        'https://link.zhihu.com/?target=https%3A%2F%2Fwww.zhihu.com%2Fquestion%2F999',
      );
      expect(redir, isA<ZhihuQuestionTarget>());
      expect((redir as ZhihuQuestionTarget).questionId, 999);

      final scheme = resolveZhihuLink('zhihu://pin/777888');
      expect(scheme, isA<ZhihuPinTarget>());
      expect((scheme as ZhihuPinTarget).pinId, 777888);
    });

    test('parses mobile ComponentCard recommend item', () {
      final item = parseMobileFeedCard({
        'type': 'ComponentCard',
        'action': {
          'parameter':
              'foo=1&route_url=${Uri.encodeComponent('zhihu://answers/99887766')}',
        },
        'children': [
          {'id': 'Text', 'type': 'Text', 'text': '为什么知乎手机端推荐不触发风控？'},
          {
            'style': 'RecommendAuthorLine_1',
            'type': 'Line',
            'elements': [
              {
                'style': 'Avatar_default',
                'image': {'url': 'https://picx.zhimg.com/a.jpg'},
              },
              {'type': 'Text', 'text': '测试答主'},
            ],
          },
          {'id': 'text_pin_summary', 'type': 'Text', 'text': '这是一段移动端摘要'},
          {
            'type': 'Line',
            'elements': [
              {'reaction': 'Vote', 'count': 321},
              {'reaction': 'Comment', 'count': 45},
            ],
          },
        ],
      });
      expect(item, isNotNull);
      expect(item!.type, ZhihuItemType.answer);
      expect(item.id, 99887766);
      expect(item.author.name, '测试答主');
      expect(item.voteupCount, 321);
      expect(item.commentCount, 45);
    });

    test('jsonInt safely handles String, int, double, and null', () {
      expect(jsonInt('512345678'), 512345678);
      expect(jsonInt(' 42 '), 42);
      expect(jsonInt(99.0), 99);
      expect(jsonInt(''), 0);
      expect(jsonInt(null, fallback: 7), 7);
    });
  });

  group('HTML AST parser', () {
    test('parses headings, paragraphs, images, code and math', () {
      const html = '''
        <h2>核心结论</h2>
        <p>这是一段<b>加粗</b>文字，含公式<img eeimg="1" alt="E=mc^2" />与<a href="https://zhuanlan.zhihu.com/p/123">文章链接</a>。</p>
        <figure><img data-original="https://pic1.zhimg.com/orig.jpg" data-rawwidth="800" data-rawheight="400" /><figcaption>图注</figcaption></figure>
        <pre><code class="language-dart">void main() {}</code></pre>
      ''';
      final parsed = parseZhihuHtml(html);
      expect(parsed.blocks.length, 4);
      expect(parsed.blocks[0], isA<HeadingBlock>());
      expect(parsed.blocks[1], isA<ParagraphBlock>());
      expect(parsed.blocks[2], isA<ImageBlock>());
      expect(parsed.blocks[3], isA<CodeBlock>());
      expect(parsed.imageUrls, ['https://pic1.zhimg.com/orig.jpg']);
      final img = parsed.blocks[2] as ImageBlock;
      expect(img.aspectRatio, closeTo(2.0, 0.001));
      expect(img.caption, '图注');
    });
  });

  group('FilterEngine', () {
    test('filters ads, paid content, regex keywords, users and exports/imports', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settings = BifuSettings(prefs);
      final db = LocalDb.inMemory();
      final engine = FilterEngine(db, settings);
      await engine.init();

      await engine.addKeyword(r'软文|带货', isRegex: true);
      await engine.blockUser('u_bad', '营销号');

      final items = [
        const ZhihuFeedItem(
          stableKey: 'ad:1',
          type: ZhihuItemType.ad,
          id: 0,
          title: '广告',
          isAd: true,
        ),
        const ZhihuFeedItem(
          stableKey: 'answer:1',
          type: ZhihuItemType.answer,
          id: 1,
          title: '盐选故事',
          isPaid: true,
        ),
        const ZhihuFeedItem(
          stableKey: 'answer:2',
          type: ZhihuItemType.answer,
          id: 2,
          title: '这是一篇隐形带货评测',
        ),
        const ZhihuFeedItem(
          stableKey: 'answer:3',
          type: ZhihuItemType.answer,
          id: 3,
          title: '正常标题',
          author: ZhihuAuthor(id: 'u_bad', name: '营销号'),
        ),
        const ZhihuFeedItem(
          stableKey: 'answer:4',
          type: ZhihuItemType.answer,
          id: 4,
          title: '高质量技术回答',
          voteupCount: 520,
        ),
      ];

      final kept = engine.filterFeeds(items);
      expect(kept.length, 1);
      expect(kept.first.id, 4);

      final exported = engine.exportRulesJson();
      final db2 = LocalDb.inMemory();
      final engine2 = FilterEngine(db2, settings);
      final importedCount = await engine2.importRulesJson(exported);
      expect(importedCount, 2);
      expect(engine2.keywords.length, 1);
      expect(engine2.users.length, 1);
    });
  });

  group('ProfileHeaderLayout geometry', () {
    test('avatar and name stay inside extent across progress 0..1', () {
      for (var step = 0; step <= 40; step++) {
        final p = step / 40.0;
        final layout = ProfileHeaderLayout.at(
          progress: p,
          topInset: 44,
          nameLine: 28,
          textScale: 1.0,
          showBack: true,
          onSurface: const Color(0xFF111111),
        );
        expect(layout.avatarTop, greaterThanOrEqualTo(0));
        expect(
          layout.avatarTop + layout.avatarSize,
          lessThanOrEqualTo(layout.extent + 0.5),
        );
        expect(
          layout.nameTop + layout.nameHeight,
          lessThanOrEqualTo(layout.extent + 0.5),
        );
      }
    });
  });

  group('Comment emoji & sticker parsing', () {
    test('parses comment_sticker / comment_gif / comment_img and decodes &amp;', () {
      const html = '''
<p>太真实了[吃瓜]<a class="comment_sticker" data-width="240" data-height="240" href="http://s3.zhimg.com/sticker/v2-abc.gif?source=382ee89a&amp;biz_tag=Comment">查看图片</a></p>
<p><a class="comment_img" href="//picx.zhimg.com/v2-xyz.webp?source=1&amp;b=2">[图片]</a></p>
''';
      final parsed = parseZhihuCommentHtml(html);
      expect(parsed.text, '太真实了[吃瓜]');
      expect(parsed.media.length, 2);
      expect(
        parsed.media[0].url,
        'https://s3.zhimg.com/sticker/v2-abc.gif?source=382ee89a&biz_tag=Comment',
      );
      expect(parsed.media[0].isSticker, isTrue);
      expect(parsed.media[0].width, 240);
      expect(
        parsed.media[1].url,
        'https://picx.zhimg.com/v2-xyz.webp?source=1&b=2',
      );
      expect(parsed.media[1].isSticker, isFalse);
    });

    test('tokenizes built-in Zhihu emojis and keeps unmatched brackets intact', () {
      final segs = parseCommentTextSegments('哈哈[吃瓜][未知标签][嵌套[捂脸]结束');
      expect(segs.length, 5);
      expect(segs[0].text, '哈哈');
      expect(segs[1].isEmoji, isTrue);
      expect(segs[1].assetPath, kBundledZhihuEmojis['[吃瓜]']);
      expect(segs[2].isEmoji, isFalse);
      expect(segs[2].text, '[未知标签][嵌套');
      expect(segs[3].isEmoji, isTrue);
      expect(segs[3].assetPath, kBundledZhihuEmojis['[捂脸]']);
      expect(segs[4].text, '结束');
    });
  });

  group('AnswerHeaderLayout geometry', () {
    test('single-line and multi-line titles fold smoothly without clipping', () {
      const topInset = 44.0;
      const barBottom = topInset + AnswerHeaderDelegate.barHeight;

      for (final isMultiLine in const [false, true]) {
        for (final hasMeta in const [true, false]) {
          for (final textScale in const [1.0, 1.3]) {
            final singleLine = 22.0 * 1.32 * textScale;
            final expandedH = isMultiLine ? singleLine * 2.0 : singleLine;
            final metaH = 20.0 * textScale;

            final start = AnswerHeaderLayout.at(
              progress: 0.0,
              topInset: topInset,
              expandedTitleHeight: expandedH,
              singleLineHeight: singleLine,
              hasMetaRow: hasMeta,
              metaHeight: metaH,
              isMultiLine: isMultiLine,
            );
            expect(start.titleTop, greaterThanOrEqualTo(barBottom));
            expect(start.titleLeft, AnswerHeaderDelegate.horizontalPadding);
            expect(start.titleScale, closeTo(1.0, 0.001));
            expect(start.barFill, 0.0);
            expect(start.metaOpacity, hasMeta ? 1.0 : 0.0);
            if (isMultiLine) {
              expect(start.expandedOpacity, 1.0);
              expect(start.collapsedOpacity, 0.0);
            } else {
              expect(start.expandedOpacity, 0.0);
              expect(start.collapsedOpacity, 1.0);
            }

            for (var step = 0; step <= 40; step++) {
              final p = step / 40.0;
              final m = AnswerHeaderLayout.at(
                progress: p,
                topInset: topInset,
                expandedTitleHeight: expandedH,
                singleLineHeight: singleLine,
                hasMetaRow: hasMeta,
                metaHeight: metaH,
                isMultiLine: isMultiLine,
              );
              expect(m.titleTop, greaterThanOrEqualTo(topInset));
              expect(
                m.titleTop + m.singleLineHeight,
                lessThanOrEqualTo(m.extent + 0.5),
              );
              // 标题进入顶栏高度区间时必须已避开左侧返回按钮
              if (m.titleTop < barBottom - 2) {
                expect(m.titleLeft, greaterThanOrEqualTo(46.0));
              }
            }

            final end = AnswerHeaderLayout.at(
              progress: 1.0,
              topInset: topInset,
              expandedTitleHeight: expandedH,
              singleLineHeight: singleLine,
              hasMetaRow: hasMeta,
              metaHeight: metaH,
              isMultiLine: isMultiLine,
            );
            expect(end.extent, closeTo(barBottom, 0.001));
            expect(end.titleLeft, AnswerHeaderDelegate.collapsedTitleLeft);
            expect(end.titleRight, AnswerHeaderDelegate.collapsedTitleRight);
            expect(
              end.titleTop + end.singleLineHeight / 2,
              closeTo(topInset + AnswerHeaderDelegate.barHeight / 2, 0.5),
            );
            expect(end.expandedOpacity, 0.0);
            expect(end.collapsedOpacity, 1.0);
            expect(end.metaOpacity, 0.0);
            expect(end.barFill, 1.0);
          }
        }
      }
    });
  });

  group('ArticlePage layout & collapsing header widget tests', () {
    Future<Widget> buildTestHarness({
      required ZhihuContentDetail detail,
      required List<ZhihuComment> comments,
      List<ZhihuFeedItem> readingQueue = const [],
      int queueIndex = -1,
      bool sameQuestionQueue = false,
      Map<String, Object> initialPrefs = const {},
    }) async {
      SharedPreferences.setMockInitialValues(initialPrefs);
      final prefs = await SharedPreferences.getInstance();
      final settings = BifuSettings(prefs);
      final db = LocalDb.inMemory();
      final filter = FilterEngine(db, settings);
      await filter.init();
      final accounts = AccountStore(
        File('${Directory.systemTemp.path}/bifu_test_accounts.json'),
      );
      final client = ZhihuHttpClient(accounts);
      final repo = _FakeZhihuRepo(
        client: client,
        accounts: accounts,
        settings: settings,
        db: db,
        filter: filter,
        detail: detail,
        comments: comments,
      );

      return MultiProvider(
        providers: [
          Provider<LocalDb>.value(value: db),
          Provider<ZhihuRepo>.value(value: repo),
          ChangeNotifierProvider<BifuSettings>.value(value: settings),
          ChangeNotifierProvider<AccountStore>.value(value: accounts),
          ChangeNotifierProvider<FilterEngine>.value(value: filter),
        ],
        child: PrismApp(
          theme: bifuTheme(
            brightness: Brightness.light,
            accentArgb: const Color(0xFF2D7A5E).toARGB32(),
          ),
          localizationsDelegates: BifuUiLocalizations.delegates,
          supportedLocales: const [Locale('zh', 'CN')],
          locale: const Locale('zh', 'CN'),
          builder: (context, child) => ViewScope(
            size: MediaQuery.sizeOf(context),
            isMobile: true,
            child: child ?? const SizedBox.shrink(),
          ),
          home: ArticlePage(
            type: detail.type,
            id: detail.id,
            initialTitle: detail.title,
            initialQuestionId: detail.questionId,
            readingQueue: readingQueue,
            queueIndex: queueIndex,
            sameQuestionQueue: sameQuestionQueue,
          ),
        ),
      );
    }

    testWidgets(
      'renders Image 1 card + inline comments without duplicate title',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        const qTitle = '本届深圳APEC会议的意义是什么？';
        final detail = ZhihuContentDetail(
          type: ZhihuItemType.answer,
          id: 10001,
          questionId: 20001,
          title: qTitle,
          contentHtml: '<p>这是一段测试回答正文内容。</p>',
          author: const ZhihuAuthor(
            id: 'u1',
            name: '天天',
            urlToken: 'tiantian',
          ),
          voteupCount: 2382,
          commentCount: 2,
          answerCount: 0,
          updatedTime: nowSec - 7200,
        );
        final comments = [
          ZhihuComment(
            id: 'c1',
            contentHtml: '<p>这个解读角度挺新颖的，有意思。</p>',
            plainText: '这个解读角度挺新颖的，有意思。',
            author: const ZhihuAuthor(id: 'u2', name: '小明', urlToken: 'xm'),
            createdTime: nowSec - 180,
            voteCount: 12,
          ),
          ZhihuComment(
            id: 'c2',
            contentHtml: '<p>确实，现在的合作模式跟以前大不相同。</p>',
            plainText: '确实，现在的合作模式跟以前大不相同。',
            author: const ZhihuAuthor(id: 'u3', name: '行路人', urlToken: 'xlr'),
            createdTime: nowSec - 600,
            voteCount: 8,
          ),
        ];

        await tester.pumpWidget(
          await buildTestHarness(
            detail: detail,
            comments: comments,
            initialPrefs: const {'comment_threaded': false},
          ),
        );
        await tester.pumpAndSettle();

        // 问题标题只出现一次（顶栏无重复）
        expect(find.text(qTitle), findsOneWidget);
        expect(find.text('天天'), findsOneWidget);
        expect(find.text('关注'), findsOneWidget);
        expect(find.text('全部评论 (2)'), findsOneWidget);
        expect(find.text('说点什么...'), findsOneWidget);
        expect(find.text('小明'), findsOneWidget);
        expect(find.text('行路人'), findsOneWidget);
        expect(find.text('赞 12'), findsOneWidget);
        expect(find.text('赞 8'), findsOneWidget);
        // 短回答首帧内嵌操作行就在视口内：仅卡片内嵌操作行可见，悬浮栏已淡出让位（无双底栏）
        expect(find.text('2382'), findsOneWidget);
        expect(find.text('2382', skipOffstage: false), findsNWidgets(2));
        expect(
          find.byKey(
            const ValueKey('answer-dock-action-comment'),
            skipOffstage: false,
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('answer-card-action-comment')),
          findsOneWidget,
        );
        expect(
          find.byKey(
            const ValueKey('answer-dock-action-favorite'),
            skipOffstage: false,
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('answer-card-action-favorite')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'scrolling up on a long answer folds question title into the pinned top bar',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const qTitle = 'DeepSeek是要抛弃免费用户了吗？';
        final longHtml = List.generate(
          24,
          (i) => '<p>第 ${i + 1} 段较长的分析正文内容，用于验证向上滑动时问题标题能够平滑折叠到顶栏中且不重复出现。</p>',
        ).join();
        final detail = ZhihuContentDetail(
          type: ZhihuItemType.answer,
          id: 10002,
          questionId: 20002,
          title: qTitle,
          contentHtml: longHtml,
          author: const ZhihuAuthor(
            id: 'u1',
            name: '还是不注名好',
            urlToken: 'anon',
            headline: '技术观察者',
          ),
          voteupCount: 1763,
          commentCount: 234,
          answerCount: 531,
        );

        await tester.pumpWidget(
          await buildTestHarness(detail: detail, comments: const []),
        );
        await tester.pumpAndSettle();

        // 展开态：仅一处问题标题，且位于顶栏下方
        final titleFinder = find.text(qTitle);
        expect(titleFinder, findsOneWidget);
        final expandedRect = tester.getRect(titleFinder);
        expect(expandedRect.top, greaterThanOrEqualTo(AnswerHeaderDelegate.barHeight));
        expect(expandedRect.left, closeTo(16.0, 2.0));

        // 向上滑动阅读长回答
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -320));
        await tester.pumpAndSettle();

        // 折叠态：标题依然只有一处，并已平滑收进顶栏且避开左侧返回按钮
        expect(titleFinder, findsOneWidget);
        final collapsedRect = tester.getRect(titleFinder);
        expect(collapsedRect.center.dy, lessThan(AnswerHeaderDelegate.barHeight));
        expect(collapsedRect.left, greaterThanOrEqualTo(48.0));
      },
    );

    testWidgets(
      'multi-line question title transitions cleanly into single-line top bar',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const qTitle = '为什么很多开发者在长期维护大型移动应用之后，依然认为做好折叠顶栏与手势细节非常不容易？';
        final longHtml = List.generate(
          20,
          (i) => '<p>第 ${i + 1} 段正文内容，测试多行超长问题在窄屏下的展开和向上滑动折叠效果。</p>',
        ).join();
        final detail = ZhihuContentDetail(
          type: ZhihuItemType.answer,
          id: 10003,
          questionId: 20003,
          title: qTitle,
          contentHtml: longHtml,
          author: const ZhihuAuthor(
            id: 'u9',
            name: '工程师',
            urlToken: 'dev',
          ),
          voteupCount: 12800,
          commentCount: 1520,
          answerCount: 99,
        );

        await tester.pumpWidget(
          await buildTestHarness(detail: detail, comments: const []),
        );
        await tester.pumpAndSettle();

        final titleFinder = find.text(qTitle);
        // 展开态仅显示完整多行标题，不与单行折叠标题同时存在
        expect(titleFinder, findsOneWidget);
        final expandedRect = tester.getRect(titleFinder);
        expect(expandedRect.top, greaterThanOrEqualTo(AnswerHeaderDelegate.barHeight));

        await tester.drag(find.byType(CustomScrollView), const Offset(0, -360));
        await tester.pumpAndSettle();

        // 折叠态仅显示顶栏单行标题，位于顶栏内且避开左侧返回按钮
        expect(titleFinder, findsOneWidget);
        final collapsedRect = tester.getRect(titleFinder);
        expect(collapsedRect.center.dy, lessThan(AnswerHeaderDelegate.barHeight));
        expect(collapsedRect.left, greaterThanOrEqualTo(48.0));
      },
    );

    testWidgets(
      'limits inline comments to 3, hides bottom bar on scroll down, and opens card-style CommentPage & ChildCommentPage',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        // 正文必须比一屏长：否则整张回答卡片（含内嵌操作行）一开始就在视野里，
        // 悬浮栏会按「融入卡片」让位，测不到滚动隐藏。
        final longHtml = List.generate(
          30,
          (i) => '<p>第 ${i + 1} 段正文内容，验证滑动阅读时底栏隐藏且评论区仅预览前三条。</p>',
        ).join();
        final detail = ZhihuContentDetail(
          type: ZhihuItemType.answer,
          id: 10005,
          questionId: 20005,
          title: '测试前三条评论与卡片式楼中楼',
          contentHtml: longHtml,
          author: const ZhihuAuthor(id: 'u1', name: '答主', urlToken: 'dz'),
          voteupCount: 520,
          commentCount: 5,
          answerCount: 12,
        );
        final childReply = ZhihuComment(
          id: 'child-1',
          contentHtml: '<p>这是一条楼中楼子回复</p>',
          plainText: '这是一条楼中楼子回复',
          author: const ZhihuAuthor(id: 'uc1', name: '子回复者', urlToken: 'sub1'),
          createdTime: nowSec - 60,
          voteCount: 3,
        );
        final comments = [
          for (var i = 1; i <= 5; i++)
            ZhihuComment(
              id: 'c-$i',
              contentHtml: '<p>评论内容 $i</p>',
              plainText: '评论内容 $i',
              author: ZhihuAuthor(id: 'u$i', name: '用户$i', urlToken: 'u$i'),
              createdTime: nowSec - i * 120,
              voteCount: i * 2,
              childCount: i == 1 ? 2 : 0,
              childComments: i == 1 ? [childReply] : const [],
            ),
        ];

        await tester.pumpWidget(
          await buildTestHarness(
            detail: detail,
            comments: comments,
            initialPrefs: const {'comment_threaded': false},
          ),
        );
        await tester.pumpAndSettle();

        // 正文卡片内嵌操作行可见时，悬浮栏淡出让位（操作栏融进回答卡片）
        AnimatedOpacity findBottomBarOpacity() {
          // 隐藏后 BifuSlideHidden 会把底栏 Offstage（不再绘制/命中），
          // 但淡出用的 AnimatedOpacity 仍在树里，查样式时要允许 offstage。
          final bar = find.byKey(
            const ValueKey('answer-dock-bar'),
            skipOffstage: false,
          );
          AnimatedOpacity? found;
          tester.element(bar).visitAncestorElements((ancestor) {
            final widget = ancestor.widget;
            if (widget is AnimatedOpacity) {
              found = widget;
              return false;
            }
            return true;
          });
          return found!;
        }

        final position = tester
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position;

        // 初始：正文卡片操作行还在视口下方，悬浮栏照常浮在页面底部
        expect(findBottomBarOpacity().opacity, 1.0);

        // 向下滑动阅读回答：底栏隐藏
        position.jumpTo(400);
        await tester.pumpAndSettle();
        expect(findBottomBarOpacity().opacity, 0.0);

        // 滚到回答卡片底部：内嵌操作行进入视野，悬浮栏让位（操作栏融进卡片）
        position.jumpTo(1530);
        await tester.pumpAndSettle();
        expect(findBottomBarOpacity().opacity, 0.0);
        expect(
          find.byKey(const ValueKey('answer-card-actions')).hitTestable(),
          findsOneWidget,
        );

        // 滚到评论区检查只显示前 3 条（用户1~3，不显示用户4、用户5）
        position.jumpTo(position.maxScrollExtent);
        await tester.pumpAndSettle();
        expect(find.text('用户1'), findsOneWidget);
        expect(find.text('用户2'), findsOneWidget);
        expect(find.text('用户3'), findsOneWidget);
        expect(find.text('用户4'), findsNothing);
        expect(find.text('用户5'), findsNothing);
        expect(find.text('查看全部 5 条评论 ›'), findsOneWidget);

        // 回到回答卡片底部，点内嵌操作行的评论按钮（图标优先 + 计数，无 FittedBox 缩放）进入全部评论页
        position.jumpTo(1530);
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('answer-card-actions')),
            matching: find.byType(FittedBox),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: find.byKey(
              const ValueKey('answer-dock-bar'),
              skipOffstage: false,
            ),
            matching: find.byType(FittedBox),
          ),
          findsNothing,
        );
        final commentBtn = find.descendant(
          of: find.byKey(const ValueKey('answer-card-actions')),
          matching: find.byKey(const ValueKey('answer-card-action-comment')),
        );
        expect(
          find.descendant(of: commentBtn, matching: find.text('5')),
          findsOneWidget,
        );
        await tester.tap(commentBtn);
        await tester.pumpAndSettle();
        expect(find.byType(CommentPage), findsOneWidget);
        expect(find.byType(CommentTile), findsWidgets);
        expect(find.text('用户1'), findsOneWidget);
        expect(find.text('查看全部 2 条回复'), findsOneWidget);

        // 点击楼中楼预览块进入卡片式楼中楼详情页
        await tester.tap(find.text('查看全部 2 条回复'));
        await tester.pumpAndSettle();
        expect(find.byType(ChildCommentPage), findsOneWidget);
        expect(find.byType(SubCommentTile), findsOneWidget);
        expect(find.text('子回复者'), findsOneWidget);
      },
    );

    testWidgets(
      '360dp 小屏长数字下底栏不缩字且短回答首帧不出现双底栏',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const detail = ZhihuContentDetail(
          type: ZhihuItemType.answer,
          id: 999002,
          questionId: 888002,
          title: '短回答双底栏与小屏底栏字号回归测试',
          contentHtml: '<p>这是一条很短的回答。</p>',
          author: ZhihuAuthor(id: 'u1', name: '作者', urlToken: 'u1'),
          voteupCount: 128000,
          commentCount: 45820,
          shareUrl: 'https://www.zhihu.com/question/888002/answer/999002',
        );

        await tester.pumpWidget(
          await buildTestHarness(
            detail: detail,
            comments: const [],
            readingQueue: const [
              ZhihuFeedItem(
                stableKey: 'answer:999002',
                type: ZhihuItemType.answer,
                id: 999002,
                questionId: 888002,
                title: '短回答双底栏与小屏底栏字号回归测试',
              ),
              ZhihuFeedItem(
                stableKey: 'answer:999003',
                type: ZhihuItemType.answer,
                id: 999003,
                questionId: 888002,
                title: '下一篇测试回答',
              ),
            ],
            queueIndex: 0,
            sameQuestionQueue: true,
          ),
        );
        await tester.pumpAndSettle();

        // 短回答首帧内嵌操作行就在视野内：悬浮底栏应立刻隐藏，避免出现双底栏。
        final dockBar = find.byKey(
          const ValueKey('answer-dock-bar'),
          skipOffstage: false,
        );
        AnimatedOpacity? dockOpacity;
        tester.element(dockBar).visitAncestorElements((ancestor) {
          if (ancestor.widget is AnimatedOpacity) {
            dockOpacity = ancestor.widget as AnimatedOpacity;
            return false;
          }
          return true;
        });
        expect(dockOpacity?.opacity, 0.0);
        expect(
          find.byKey(const ValueKey('answer-card-actions')).hitTestable(),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('answer-card-actions')),
            matching: find.byType(FittedBox),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('answer-card-actions')),
            matching: find.text('12.8万'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('answer-card-actions')),
            matching: find.text('4.6万'),
          ),
          findsOneWidget,
        );
      },
    );
  });

  group('BifuSegmentedControl non-linear spring physics', () {
    test('CapsulePillGeometry keeps pill inside track with elastic wall squash', () {
      const trackW = 204.0;
      const trackH = 36.0;
      const count = 3;
      const slotW = trackW / count;

      // 静止居中
      final rest = CapsulePillGeometry.compute(
        position: 1.0,
        stretch: 0.0,
        pressBoost: 0.0,
        count: count,
        trackWidth: trackW,
        trackHeight: trackH,
      );
      expect(rest.left, closeTo(slotW, 0.01));
      expect(rest.width, closeTo(slotW, 0.01));
      expect(rest.height, closeTo(trackH, 0.01));

      // 高速滑行：水平拉伸 + 垂直微压
      final stretched = CapsulePillGeometry.compute(
        position: 1.0,
        stretch: 0.14,
        pressBoost: 0.0,
        count: count,
        trackWidth: trackW,
        trackHeight: trackH,
      );
      expect(stretched.width, greaterThan(slotW));
      expect(stretched.height, lessThan(trackH));

      // 左右边界过冲转为压墙形变且绝不越界
      for (final pos in const [-0.35, -0.08, 0.0, 1.0, 2.0, 2.08, 2.35]) {
        for (final stretch in const [-0.1, 0.0, 0.15]) {
          final g = CapsulePillGeometry.compute(
            position: pos,
            stretch: stretch,
            pressBoost: 0.5,
            count: count,
            trackWidth: trackW,
            trackHeight: trackH,
          );
          expect(g.left, greaterThanOrEqualTo(-0.01));
          expect(g.left + g.width, lessThanOrEqualTo(trackW + 0.01));
          expect(g.top, greaterThanOrEqualTo(-0.01));
          expect(g.top + g.height, lessThanOrEqualTo(trackH + 0.01));
        }
      }

      // 撞击右壁时右缘贴边并产生水平压缩
      final rightHit = CapsulePillGeometry.compute(
        position: 2.15,
        stretch: 0.0,
        pressBoost: 0.0,
        count: count,
        trackWidth: trackW,
        trackHeight: trackH,
      );
      expect(rightHit.left + rightHit.width, closeTo(trackW, 0.01));
      expect(rightHit.width, lessThan(slotW));
    });

    testWidgets(
      'animates with mid-flight stretch, handles rapid interruption and drag',
      (tester) async {
        var current = 0;
        late StateSetter setHostState;

        await tester.pumpWidget(
          PrismApp(
            theme: bifuTheme(
              brightness: Brightness.light,
              accentArgb: defaultAccent.toARGB32(),
            ),
            localizationsDelegates: BifuUiLocalizations.delegates,
            supportedLocales: const [Locale('zh', 'CN')],
            locale: const Locale('zh', 'CN'),
            home: Center(
              child: SizedBox(
                width: 248,
                child: StatefulBuilder(
                  builder: (context, setState) {
                    setHostState = setState;
                    return BifuSegmentedControl<int>(
                      value: current,
                      onChanged: (v) => setState(() => current = v),
                      segments: const [
                        (0, '推荐'),
                        (1, '热榜'),
                        (2, '日报'),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        Positioned pillBox() => tester.widget<Positioned>(
          find
              .descendant(
                of: find.byType(BifuSegmentedControl<int>),
                matching: find.byType(Positioned),
              )
              .first,
        );

        final restWidth = pillBox().width!;

        // 点击「日报」启动弹簧动画，推进 2 帧后中段应产生明显拉伸形变
        await tester.tap(find.text('日报'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 64));
        expect(current, 2);
        final midPill = pillBox();
        expect(midPill.width!, greaterThan(restWidth));

        // 动画中途快速打断切到「热榜」，继承速度并顺利落位居中
        await tester.tap(find.text('热榜'));
        await tester.pumpAndSettle();
        expect(current, 1);
        final settledMid = pillBox();
        expect(settledMid.left!, closeTo(restWidth, 1.0));
        expect(settledMid.width!, closeTo(restWidth, 1.0));

        // 直接水平拖拽胶囊从「热榜」拖回「推荐」
        await tester.drag(
          find.byType(BifuSegmentedControl<int>),
          const Offset(-90, 0),
        );
        await tester.pumpAndSettle();
        expect(current, 0);
        expect(pillBox().left!, closeTo(0.0, 1.0));

        // 外部状态变更同步回正
        setHostState(() => current = 2);
        await tester.pumpAndSettle();
        expect(pillBox().left!, closeTo(restWidth * 2, 1.0));
      },
    );
  });

  group('搜索结果用户分类解析', () {
    Map<String, dynamic> peopleObject({
      String name = '李四',
      String token = 'lisi',
      bool withHighlight = false,
    }) => {
      'type': 'people',
      'id': 'abcdef123456',
      'url_token': token,
      'name': withHighlight ? '<em>$name</em>' : name,
      'headline': '某公司 <b>工程师</b>',
      'avatar_url': 'https://pic1.zhimg.com/v2-abc_l.jpg',
      'avatar_url_template': 'https://pic1.zhimg.com/v2-abc_{size}.jpg',
      'follower_count': 12345,
      'answer_count': 678,
      'voteup_count': 9000,
      'is_following': false,
      'badge_v2': {'title': '优秀回答者'},
    };

    test('t=people 的 search_result 条目解析为 member 条目', () {
      final item = parseZhihuFeedObject({
        'type': 'search_result',
        'object': peopleObject(),
      });
      expect(item, isNotNull);
      expect(item!.type, ZhihuItemType.member);
      expect(item.stableKey, 'member:lisi');
      expect(item.title, '李四');
      expect(item.author.tokenOrId, 'lisi');
      expect(item.author.followerCount, 12345);
      expect(item.author.badgeText, '优秀回答者');
      expect(item.url, 'https://www.zhihu.com/people/lisi');
    });

    test('综合搜索混入的用户条目同样保留，姓名高亮标签被剥离', () {
      final item = parseZhihuFeedObject({
        'type': 'search_result',
        'object': peopleObject(
          name: '张三',
          token: 'zhangsan',
          withHighlight: true,
        ),
      });
      expect(item?.type, ZhihuItemType.member);
      expect(item?.title, '张三');
      expect(item?.author.name, '张三');
    });

    test('既无 url_token 也无 id 的用户条目被丢弃', () {
      final raw = peopleObject(token: '');
      raw['id'] = '';
      expect(
        parseZhihuFeedObject({'type': 'search_result', 'object': raw}),
        isNull,
      );
    });

    test('复制用户条目可替换关注状态', () {
      final item = parseZhihuFeedObject({
        'type': 'search_result',
        'object': peopleObject(),
      })!;
      final followed = item.copyWith(
        author: item.author.copyWith(isFollowing: true),
      );
      expect(followed.type, ZhihuItemType.member);
      expect(followed.author.isFollowing, isTrue);
      expect(item.author.isFollowing, isFalse);
    });

    test('回答条目解析不受新增用户分支影响', () {
      final item = parseZhihuFeedObject({
        'type': 'search_result',
        'object': {
          'type': 'answer',
          'id': 123,
          'question': {'id': 456, 'title': '问题标题'},
          'excerpt': '摘要',
          'voteup_count': 7,
          'comment_count': 2,
          'author': {'id': 'u1', 'name': '作者'},
        },
      });
      expect(item?.type, ZhihuItemType.answer);
      expect(item?.id, 123);
      expect(item?.questionId, 456);
    });
  });

  group('想法引用与关注时间线', () {
    test('空壳 paid_info 不算盐选付费，关注动态不会被整条清空', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settings = BifuSettings(prefs);
      final engine = FilterEngine(LocalDb.inMemory(), settings);
      await engine.init();

      // 真实 moments 响应里每条普通回答都带 {type:"", content:"", has_purchased:false}
      final item = parseZhihuFeedObject({
        'type': 'feed',
        'verb': 'MEMBER_ANSWER_QUESTION',
        'target': {
          'type': 'answer',
          'id': 123,
          'question': {'id': 456, 'title': '怎样评价深度学习装备'},
          'excerpt': '摘要',
          'voteup_count': 3,
          'author': {'id': 'a1', 'name': '某博主'},
          'paid_info': {'type': '', 'content': '', 'has_purchased': false},
        },
      });
      expect(item, isNotNull);
      expect(item!.isPaid, isFalse);
      expect(engine.filterFeeds([item]).length, 1);

      final paid = parseZhihuFeedObject({
        'type': 'search_result',
        'object': {
          'type': 'answer',
          'id': 9,
          'question': {'id': 8, 'title': '盐选故事'},
          'paid_info': {'type': 'salt', 'content': '付费章节'},
        },
      });
      expect(paid?.isPaid, isTrue);
      expect(engine.filterFeeds([paid!]).length, 0);
    });

    test('blockquote 的 cite 被保留，可打开被引用的回答', () {
      const html = '<p>李沐分享 DGX-1 使用体验</p>'
          '<blockquote cite="http://www.zhihu.com/question/42770716/answer/137835011">'
          '小厂和个人用户推荐 Pascal Titan X。</blockquote>';
      final parsed = parseZhihuHtml(html);
      final quote = parsed.blocks.whereType<QuoteBlock>().single;
      expect(
        quote.cite,
        'http://www.zhihu.com/question/42770716/answer/137835011',
      );
    });

    test('a.link-box 用 data-icon-name 的真实地址生成可点卡片', () {
      const html = '<a href="zhicon_icon_24_paper_plain_text" class="link-box"'
          ' data-icon-name="https://zhuanlan.zhihu.com/p/12345">'
          '<img class="thumbnail" src="https://pic2.zhimg.com/x.jpg">'
          '<span class="content">深度学习装备清单</span></a>';
      final parsed = parseZhihuHtml(html);
      final card = parsed.blocks.whereType<LinkCardBlock>().single;
      expect(card.href, 'https://zhuanlan.zhihu.com/p/12345');
      expect(card.title, '深度学习装备清单');
    });

    test('普通引用块没有 cite 时不产生跳转地址', () {
      final parsed = parseZhihuHtml('<blockquote>只是一个引用排版</blockquote>');
      final quote = parsed.blocks.whereType<QuoteBlock>().single;
      expect(quote.cite, isEmpty);
    });

    testWidgets('点「查看引用内容」用 cite 打开被引用的回答', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settings = BifuSettings(prefs);
      const cite = 'http://www.zhihu.com/question/42770716/answer/137835011';
      String? opened;

      await tester.pumpWidget(
        ChangeNotifierProvider<BifuSettings>.value(
          value: settings,
          child: PrismApp(
            theme: bifuTheme(brightness: Brightness.light, accentArgb: 0xFF0066FF),
            home: PrismScaffold(
              bar: const PreferredSize(
                preferredSize: Size.zero,
                child: SizedBox.shrink(),
              ),
              body: SingleChildScrollView(
                child: RichContentView(
                  content: parseZhihuHtml(
                    '<p>李沐分享 DGX-1 使用体验</p>'
                    '<blockquote cite="$cite">小厂推荐 Pascal Titan X。</blockquote>',
                  ),
                  onLinkTap: (url) => opened = url,
                  onImageTap: (_, _) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('查看引用内容'), findsOneWidget);
      await tester.tap(find.text('查看引用内容'));
      await tester.pump();
      expect(opened, cite);
    });
  });

  group('关注想法 / 问题 / 话题', () {
    test('moments_v3 想法卡片解析出作者、正文、计数与发布时间', () {
      final item = parsePinCard({
        'type': 'ComponentCard',
        'content_id': '2108985336164508965',
        'content_type': 'pin',
        'action': {
          'type': 'Route',
          'parameter':
              'route_url=https%3A%2F%2Fwww.zhihu.com%2Fpins%2F2108985336164508965%3Fnative%3D1%26scene%3Dfollow',
        },
        'extra': {
          'business_ext_map': {
            'author': {
              'meta': {'uid': 13304, 'url_token': 'zhang-jia-wei'},
              'profile': {
                'full_name': '张佳玮',
                'headline': '公号：张佳玮写字的地方',
                'avatar': {'url': 'https://pic1.zhimg.com/avatar_xl.jpg'},
              },
              'relation': {'is_following': true},
            },
            'content_info': {
              'content_id': '2108985336164508965',
              'detail': {
                'content': '<p>《好兵帅克》里，帅克战前跟哥们老沃分手。</p>',
                'plain_content': '《好兵帅克》里，帅克战前跟哥们老沃分手。',
                'summary': '《好兵帅克》里，帅克战前跟哥们老沃分手。 [图片]',
                'title': '',
              },
              'published_at': 1795601303,
              'media_detail': {
                'images': [
                  {'url': 'https://pic2.zhimg.com/pin_image.jpg'},
                ],
              },
            },
            'moments_biz_data': {'action_text': '发布了想法'},
            'statistics': {'up_vote_count': 43, 'comment_count': 3},
          },
        },
      });

      expect(item, isNotNull);
      expect(item!.type, ZhihuItemType.pin);
      expect(item.id, 2108985336164508965);
      expect(item.stableKey, 'pin:2108985336164508965');
      expect(item.author.name, '张佳玮');
      expect(item.author.urlToken, 'zhang-jia-wei');
      expect(item.author.isFollowing, isTrue);
      expect(item.excerpt, contains('好兵帅克'));
      expect(item.voteupCount, 43);
      expect(item.commentCount, 3);
      expect(item.createdTime, 1795601303);
      expect(item.thumbnailUrl, 'https://pic2.zhimg.com/pin_image.jpg');
      expect(item.actionText, '发布了想法');
      expect(item.url, 'https://www.zhihu.com/pin/2108985336164508965');
    });

    test('缺 id 的想法卡片被丢弃', () {
      expect(parsePinCard({'type': 'ComponentCard', 'extra': {}}), isNull);
    });

    test('关注话题条目从 topic 字段解析', () {
      final topic = parseTopicContribution({
        'contributions_count': 12,
        'topic': {
          'id': '19550246',
          'type': 'topic',
          'name': '史蒂夫·乔布斯（Steve Jobs）',
          'introduction': '<p>活着就是为了改变世界。</p>',
          'avatar_url': 'https://pic1.zhimg.com/topic.jpg',
          'excerpt': '',
        },
      });
      expect(topic, isNotNull);
      expect(topic!.id, '19550246');
      expect(topic.name, '史蒂夫·乔布斯（Steve Jobs）');
      expect(topic.introduction, '活着就是为了改变世界。');
      expect(topic.avatarUrl, 'https://pic1.zhimg.com/topic.jpg');
    });

    test('关注问题条目复用问题解析', () {
      final item = parseZhihuFeedObject({
        'question_type': 'normal',
        'created': 1780366225,
        'url': 'https://www.zhihu.com/api/v4/questions/2045084856711894410',
        'title': '如何评价张家裔从天才少女到退学流浪街头？',
        'type': 'question',
        'id': '2045084856711894410',
        'updated_time': 1781318948,
      });
      expect(item?.type, ZhihuItemType.question);
      expect(item?.id, 2045084856711894410);
      expect(item?.title, '如何评价张家裔从天才少女到退学流浪街头？');
    });
  });
}

class _FakeZhihuRepo extends ZhihuRepo {
  _FakeZhihuRepo({
    required super.client,
    required super.accounts,
    required super.settings,
    required super.db,
    required super.filter,
    required this.detail,
    required this.comments,
  });

  final ZhihuContentDetail detail;
  final List<ZhihuComment> comments;

  @override
  Future<ZhihuContentDetail> fetchAnswerDetail(int answerId) async => detail;

  @override
  Future<ZhihuPageResult<ZhihuComment>> fetchRootComments({
    required ZhihuItemType contentType,
    required int contentId,
    String orderBy = 'score',
    String? nextUrl,
    String? segmentId,
  }) async => ZhihuPageResult(
    items: comments,
    isEnd: true,
    totals: detail.commentCount,
  );

  @override
  Future<ZhihuPageResult<ZhihuComment>> fetchChildComments({
    required String rootCommentId,
    String orderBy = 'score',
    String? nextUrl,
    bool applyBlockFilter = true,
  }) async {
    final root = comments.where((c) => c.id == rootCommentId).firstOrNull;
    return ZhihuPageResult(
      items: root?.childComments ?? const [],
      isEnd: true,
    );
  }

  @override
  Future<ZhihuPageResult<ZhihuFeedItem>> fetchQuestionAnswers(
    int questionId, {
    String? nextUrl,
    String sortBy = 'default',
  }) async => const ZhihuPageResult(items: [], isEnd: true);

  @override
  Future<void> recordVisit({
    required ZhihuItemType type,
    required int id,
    int questionId = 0,
    required String title,
    String authorName = '',
    String authorAvatar = '',
    String excerpt = '',
  }) async {}

  @override
  Future<int> syncOfficialEmojis() async => 0;
}
