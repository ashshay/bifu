import 'package:bifu/core/html_ast.dart';
import 'package:bifu/core/html_to_markdown.dart';
import 'package:bifu/core/zhihu_links.dart';
import 'package:bifu/data/update.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/predictive_back.dart';

void main() {
  test('selectApkAsset 按 supportedAbis 优先匹配架构并回退 universal', () {
    final assets = [
      {
        'name': 'bifu-2.0.0-x86_64.apk',
        'browser_download_url': 'https://example.com/x64.apk',
      },
      {
        'name': 'bifu-2.0.0-universal.apk',
        'browser_download_url': 'https://example.com/uni.apk',
      },
      {
        'name': 'bifu-2.0.0-arm64-v8a.apk',
        'browser_download_url': 'https://example.com/arm64.apk',
      },
    ];
    expect(
      Updater.selectApkAsset(assets, supportedAbis: ['x86_64'])?['name'],
      'bifu-2.0.0-x86_64.apk',
    );
    expect(
      Updater.selectApkAsset(assets, supportedAbis: ['arm64-v8a'])?['name'],
      'bifu-2.0.0-arm64-v8a.apk',
    );
    expect(
      Updater.selectApkAsset(assets, supportedAbis: ['armeabi-v7a'])?['name'],
      'bifu-2.0.0-universal.apk',
    );
  });

  test('htmlToMarkdown 与 extractTocEntries 输出结构化标题与正文', () {
    const html = '<h2>第一节</h2><p>你好 <b>世界</b></p><h3>子节</h3><blockquote>引用</blockquote>';
    final md = htmlToMarkdown(html, title: '测试标题', author: '知乎用户');
    expect(md, contains('# 测试标题'));
    expect(md, contains('## 第一节'));
    expect(md, contains('**世界**'));
    expect(md, contains('### 子节'));
    expect(md, contains('> 引用'));

    final toc = extractTocEntries(parseZhihuHtml(html));
    expect(toc.length, 2);
    expect(toc[0].level, 2);
    expect(toc[0].text, '第一节');
    expect(toc[1].level, 3);
    expect(toc[1].text, '子节');
  });

  test('PredictiveBack.coordinator 右边缘引用计数配对生效', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    expect(PredictiveBack.coordinator.rightEdgeClaimed, isFalse);
    PredictiveBack.coordinator.claimRightEdge();
    PredictiveBack.coordinator.claimRightEdge();
    expect(PredictiveBack.coordinator.rightEdgeClaimed, isTrue);
    PredictiveBack.coordinator.releaseRightEdge();
    expect(PredictiveBack.coordinator.rightEdgeClaimed, isTrue);
    PredictiveBack.coordinator.releaseRightEdge();
    expect(PredictiveBack.coordinator.rightEdgeClaimed, isFalse);
    // 多余释放不产生负数
    PredictiveBack.coordinator.releaseRightEdge();
    expect(PredictiveBack.coordinator.rightEdgeClaimed, isFalse);
  });

  test('resolveZhihuLink 解析 api.zhihu.com 官方消息链接，避免落入 WebView 404', () {
    final q = resolveZhihuLink('https://api.zhihu.com/questions/12345');
    expect(q, isA<ZhihuQuestionTarget>());
    expect((q as ZhihuQuestionTarget).questionId, 12345);

    final a = resolveZhihuLink('https://api.zhihu.com/v4/answers/67890');
    expect(a, isA<ZhihuAnswerTarget>());
    expect((a as ZhihuAnswerTarget).answerId, 67890);

    final art = resolveZhihuLink('https://api.zhihu.com/articles/112233');
    expect(art, isA<ZhihuArticleTarget>());
    expect((art as ZhihuArticleTarget).articleId, 112233);

    final p = resolveZhihuLink('https://api.zhihu.com/pins/445566');
    expect(p, isA<ZhihuPinTarget>());
    expect((p as ZhihuPinTarget).pinId, 445566);

    final user = resolveZhihuLink('https://api.zhihu.com/people/foo-bar');
    expect(user, isA<ZhihuPersonTarget>());
    expect((user as ZhihuPersonTarget).urlToken, 'foo-bar');
  });
}
