import 'package:bifu/core/html_ast.dart';
import 'package:bifu/core/mobile_crypto.dart';
import 'package:bifu/core/zhihu_emojis.dart';
import 'package:bifu/core/zhihu_links.dart';
import 'package:bifu/core/zse_signer.dart';
import 'package:bifu/data/filter_engine.dart';
import 'package:bifu/data/local_db.dart';
import 'package:bifu/data/login_service.dart';
import 'package:bifu/data/models.dart';
import 'package:bifu/data/settings.dart';
import 'package:bifu/ui/widgets/profile_header.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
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
}
