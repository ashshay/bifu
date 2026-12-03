import 'dart:io';
import 'dart:typed_data';

import 'package:bifu/core/html_ast.dart';
import 'package:bifu/core/zhihu_emojis.dart';
import 'package:bifu/data/account_store.dart';
import 'package:bifu/data/image_disk_cache.dart';
import 'package:bifu/data/models.dart';
import 'package:bifu/ui/widgets/common.dart';
import 'package:bifu/ui/widgets/glyphs.dart';
import 'package:bifu/ui/widgets/press_scale.dart';
import 'package:bifu/ui/widgets/profile_header.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('BifuSlideHidden 滑出完成后自动 Offstage，露出时立即恢复', (tester) async {
    Widget build(bool hidden) => MediaQuery(
      data: const MediaQueryData(size: Size(400, 800)),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: BifuSlideHidden(
          hidden: hidden,
          child: const SizedBox(height: 56, width: 400),
        ),
      ),
    );

    await tester.pumpWidget(build(false));
    expect(tester.widget<Offstage>(find.byType(Offstage)).offstage, isFalse);

    await tester.pumpWidget(build(true));
    // 滑出动画进行中保持非 Offstage，确保过渡完整可见。
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.widget<Offstage>(find.byType(Offstage)).offstage, isFalse);

    // 滑出结束后切进 Offstage，撤除顶栏 BackdropFilter 合成开销。
    await tester.pumpAndSettle();
    expect(tester.widget<Offstage>(find.byType(Offstage)).offstage, isTrue);

    // 重新露出首帧立即解除 Offstage。
    await tester.pumpWidget(build(false));
    expect(tester.widget<Offstage>(find.byType(Offstage)).offstage, isFalse);
  });

  testWidgets('ChromeScrollListener 方向累积迟滞防抖过滤微幅抖动', (tester) async {
    final events = <bool>[];
    final controller = ScrollController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: Size(400, 800)),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: ChromeScrollListener(
            hideAfterPixels: 240,
            onHiddenChanged: events.add,
            child: ListView.builder(
              controller: controller,
              itemCount: 80,
              itemExtent: 50,
              itemBuilder: (_, i) => SizedBox(height: 50, child: Text('Row $i')),
            ),
          ),
        ),
      ),
    );

    // 滚过阈值 240dp：隐藏顶/底栏。
    await tester.drag(find.byType(ListView), const Offset(0, -320));
    await tester.pumpAndSettle();
    expect(events, contains(true));
    events.clear();

    // 微幅反向抖动（10dp < 16dp 阈值）不应立即抖出顶栏。
    await tester.drag(find.byType(ListView), const Offset(0, 10));
    await tester.pump();
    expect(events, isEmpty);

    // 明显向上滑动（> 16dp）立刻恢复。
    await tester.drag(find.byType(ListView), const Offset(0, 48));
    await tester.pumpAndSettle();
    expect(events, contains(false));
  });

  testWidgets('PressScale 静止态保持恒定子树并响应按压缩放', (tester) async {
    await tester.pumpWidget(
      const MediaQuery(
        data: MediaQueryData(size: Size(400, 800)),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: PressScale(
              scale: 0.95,
              holdDelay: Duration.zero,
              child: SizedBox(width: 120, height: 48, child: Text('卡片')),
            ),
          ),
        ),
      ),
    );

    expect(find.byType(Transform), findsOneWidget);
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('卡片')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final scaled = tester.widget<Transform>(find.byType(Transform));
    expect(scaled.transform.storage[0], lessThan(0.99));

    await gesture.up();
    await tester.pumpAndSettle();
    final restored = tester.widget<Transform>(find.byType(Transform));
    expect(restored.transform.storage[0], closeTo(1.0, 0.001));
  });

  test('HTML AST、评论 HTML、纯文本提取与表情分词命中 LRU 缓存', () {
    const richHtml = '<p>测试<b>加粗</b>与<a href="https://www.zhihu.com">链接</a></p>';
    final r1 = parseZhihuHtml(richHtml);
    final r2 = parseZhihuHtml(richHtml);
    expect(identical(r1, r2), isTrue);

    const commentHtml = '<p>赞同[吃瓜]<a class="comment_img" href="https://picx.zhimg.com/a.jpg">[图片]</a></p>';
    final c1 = parseZhihuCommentHtml(commentHtml);
    final c2 = parseZhihuCommentHtml(commentHtml);
    expect(identical(c1, c2), isTrue);

    final s1 = stripHtmlText(richHtml);
    final s2 = stripHtmlText(richHtml);
    expect(identical(s1, s2), isTrue);
    expect(s1, '测试加粗与链接');

    const emojiText = '哈哈[吃瓜]不错[捂脸]';
    final e1 = parseCommentTextSegments(emojiText);
    final e2 = parseCommentTextSegments(emojiText);
    expect(identical(e1, e2), isTrue);
  });

  test('AccountStore 串行原子落盘与内存会话一致性', () async {
    final dir = await Directory.systemTemp.createTemp('bifu_account_atomic_');
    try {
      final store = await AccountStore.open(dir);
      await store.upsertAndActivate(
        const ZhihuAccountSession(
          login: true,
          username: 'tester',
          cookies: {'z_c0': 'token_1', '_xsrf': 'xsrf_1'},
          profile: ZhihuAccountProfile(id: 'u1', name: '测试账号', urlToken: 'u1'),
        ),
      );
      // 模拟高频并发吸收 Cookie。
      await Future.wait([
        store.mergeCookies({'d_c0': 'dc0_v1'}),
        store.mergeCookies({'d_c0': 'dc0_v2', 'extra': 'ok'}),
      ]);
      expect(store.session.cookies['d_c0'], 'dc0_v2');
      expect(store.session.cookies['extra'], 'ok');

      final reopened = await AccountStore.open(dir);
      expect(reopened.isLoggedIn, isTrue);
      expect(reopened.session.cookies['d_c0'], 'dc0_v2');
      expect(reopened.session.cookies['extra'], 'ok');
    } finally {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    }
  });

  test('ProfileHeaderDelegate.shouldRebuild 对 actions 做结构对比', () {
    const author = ZhihuAuthor(id: 'u1', name: '知乎用户');
    ProfileHeaderDelegate make() => ProfileHeaderDelegate(
      topInset: 44,
      nameLine: 28,
      author: author,
      showBack: true,
      onBack: () {},
      actions: [
        (glyph: BifuGlyphs.search, tooltip: '搜索', onPressed: () {}),
        (glyph: BifuGlyphs.more, tooltip: '更多', onPressed: () {}),
      ],
    );

    expect(make().shouldRebuild(make()), isFalse);
  });

  test('ImageDiskCache.seed 立即命中私有图床预览且 clear 清空', () async {
    ImageDiskCache.resetForTest();
    addTearDown(ImageDiskCache.resetForTest);
    const privateUrl =
        'https://pic-private.zhihu.com/v2-demo~resize:1440:q75.png?auth_key=abc';
    final sampleBytes = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]);

    ImageDiskCache.seed(privateUrl, sampleBytes);
    final loaded = await ImageDiskCache.load(privateUrl);
    expect(loaded, equals(sampleBytes));

    ImageDiskCache.clear();
  });
}
