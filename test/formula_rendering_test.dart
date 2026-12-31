import 'dart:convert';
import 'dart:typed_data';

import 'package:bifu/core/html_ast.dart';
import 'package:bifu/core/latex_text.dart';
import 'package:bifu/data/image_disk_cache.dart';
import 'package:bifu/data/settings.dart';
import 'package:bifu/ui/pages/image_viewer_page.dart';
import 'package:bifu/ui/theme.dart';
import 'package:bifu/ui/widgets/rich_content.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 1×1 透明 PNG，供查看器测试种子到内存图片缓存，避免真实网络请求。
final Uint8List _tinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

void main() {
  group('latexToReadableText', () {
    test('分式转成可读文本', () {
      expect(latexToReadableText(r'\frac{a}{b}'), '(a)/(b)');
      expect(latexToReadableText(r'\frac{1}{2}'), '1/2');
      expect(latexToReadableText(r'\dfrac{x+1}{y}'), '(x+1)/(y)');
    });

    test('上标和下标转成 Unicode', () {
      expect(latexToReadableText(r'x^{2} + y^{n+1}'), 'x² + yⁿ⁺¹');
      expect(latexToReadableText(r'a_{i} + b_{k+1}'), 'aᵢ + bₖ₊₁');
      expect(latexToReadableText(r'x^{-1}'), 'x⁻¹');
    });

    test('无法映射的上下标退回 ^(...) / _(...) 写法', () {
      expect(latexToReadableText(r'x^{中}'), 'x^(中)');
      expect(latexToReadableText(r'x_{中}'), 'x_(中)');
    });

    test('根号', () {
      expect(latexToReadableText(r'\sqrt{x+1}'), '√(x+1)');
      expect(latexToReadableText(r'\sqrt[3]{x}'), '√[3](x)');
    });

    test('常见符号与函数名', () {
      expect(latexToReadableText(r'\alpha + \beta = \gamma'), 'α + β = γ');
      expect(latexToReadableText(r'\sum_{i=1}^{n} i'), '∑ᵢ₌₁ⁿ i');
      expect(latexToReadableText(r'\sin^2 x + \cos^2 x = 1'), 'sin² x + cos² x = 1');
      expect(latexToReadableText(r'a \le b \ne c \to d'), 'a ≤ b ≠ c → d');
      expect(latexToReadableText(r'\mathbb{R}'), 'ℝ');
    });

    test('left/right、字体命令、text 与花括号', () {
      expect(latexToReadableText(r'\left( \frac{a}{b} \right)'), '((a)/(b))');
      expect(latexToReadableText(r'\mathrm{d}x'), 'dx');
      expect(latexToReadableText(r'\mathbf{v}'), 'v');
      expect(latexToReadableText(r'\text{速度} v'), '速度 v');
      expect(latexToReadableText(r'\{x\}'), '{x}');
    });

    test('矩阵环境不输出原始环境标记', () {
      final text = latexToReadableText(
        r'\begin{pmatrix} a & b \\ c & d \end{pmatrix}',
      );
      expect(text, contains('a'));
      expect(text, contains('b'));
      expect(text, contains('\n'));
      expect(text, isNot(contains('begin')));
      expect(text, isNot(contains('end')));
      expect(text, isNot(contains('\\')));
    });

    test('复杂或未知命令不抛异常且不留反斜杠', () {
      const tricky =
          r'\unknowncmd{\frac{\alpha_1}{\sqrt[3]{x}}} \qquad \foo \left. x \right|';
      final text = latexToReadableText(tricky);
      expect(text, isNot(contains('\\')));
      expect(text, contains('α'));
    });

    test('空白输入返回空字符串', () {
      expect(latexToReadableText(''), '');
      expect(latexToReadableText('   '), '');
    });
  });

  group('知乎公式 HTML 解析', () {
    test('只有 src tex 参数、没有 alt 的 IMG 解析为 MathBlock', () {
      final parsed = parseZhihuHtml(
        '<p><img eeimg="1" src="//www.zhihu.com/equation?tex=E%3Dmc%5E2"></p>',
      );
      expect(parsed.blocks, hasLength(1));
      expect(parsed.blocks.single, isA<MathBlock>());
      expect((parsed.blocks.single as MathBlock).tex, 'E=mc^2');
      expect(parsed.imageUrls, isEmpty);
    });

    test('段落里的公式 IMG 解析为 MathInline，且不当作普通图片', () {
      final parsed = parseZhihuHtml(
        '<p>质能方程 <img eeimg="1" '
        'src="https://www.zhihu.com/equation?tex=a%2Bb%3Dc"> 成立</p>',
      );
      final paragraph = parsed.blocks.single as ParagraphBlock;
      final math = paragraph.inlines.whereType<MathInline>().single;
      expect(math.tex, 'a+b=c');
      expect(parsed.blocks.whereType<ImageBlock>(), isEmpty);
      expect(parsed.imageUrls, isEmpty);
    });

    test('未带 eeimg 标记但 src 是 equation 地址也识别为公式', () {
      final parsed = parseZhihuHtml(
        '<p><img src="https://www.zhihu.com/equation?tex=%5Cfrac%7Ba%7D%7Bb%7D"></p>',
      );
      final block = parsed.blocks.single;
      expect(block, isA<MathBlock>());
      expect((block as MathBlock).tex, r'\frac{a}{b}');
      expect(parsed.imageUrls, isEmpty);
    });

    test('query 参数中的 + 按 query 规则还原为空格', () {
      final parsed = parseZhihuHtml(
        '<p><img eeimg="1" src="//www.zhihu.com/equation?tex=x+y"></p>',
      );
      expect((parsed.blocks.single as MathBlock).tex, 'x y');
    });

    test('alt 存在时优先使用 alt', () {
      final parsed = parseZhihuHtml(
        '<p><img eeimg="1" alt="x^2" '
        'src="//www.zhihu.com/equation?tex=y%5E3"></p>',
      );
      expect((parsed.blocks.single as MathBlock).tex, 'x^2');
    });

    test('ztext-math span 的 data-tex 与嵌套公式 img 都能识别', () {
      final fromAttr = parseZhihuHtml(
        '<p><span class="ztext-math" data-tex="x^2"></span></p>',
      );
      expect((fromAttr.blocks.single as MathBlock).tex, 'x^2');

      final fromImg = parseZhihuHtml(
        '<p><span class="ztext-math">'
        '<img src="//www.zhihu.com/equation?tex=%5Calpha"></span></p>',
      );
      expect((fromImg.blocks.single as MathBlock).tex, r'\alpha');
    });

    test('公式图片不会污染普通图片列表', () {
      final parsed = parseZhihuHtml(
        '<p><img src="https://www.zhihu.com/equation?tex=x"></p>'
        '<figure><img src="https://pic1.zhimg.com/v2-real.jpg"></figure>',
      );
      expect(parsed.blocks.whereType<ImageBlock>(), hasLength(1));
      expect(parsed.imageUrls, ['https://pic1.zhimg.com/v2-real.jpg']);
      expect(parsed.blocks.whereType<MathBlock>(), hasLength(1));
    });
  });

  group('RichContentView 公式渲染', () {
    late BifuSettings settings;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      settings = BifuSettings(prefs);
    });

    Widget host(ParsedRichContent content) {
      return ChangeNotifierProvider<BifuSettings>.value(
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
                content: content,
                onLinkTap: (_) {},
                onImageTap: (_, _) {},
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('段落里的公式渲染为可读文本且不抛异常', (tester) async {
      await tester.pumpWidget(
        host(
          parseZhihuHtml(
            '<p>质能方程 '
            '<img eeimg="1" src="//www.zhihu.com/equation?tex=E%3Dmc%5E2"> '
            '与 '
            '<img eeimg="1" src="https://www.zhihu.com/equation?tex=%5Cfrac%7Ba%7D%7Bb%7D">'
            '</p>',
          ),
        ),
      );
      await tester.pump();

      expect(find.text('E=mc²'), findsOneWidget);
      expect(find.text('(a)/(b)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('独立公式块渲染根号与分数', (tester) async {
      await tester.pumpWidget(
        host(
          parseZhihuHtml(
            '<p><img eeimg="1" '
            'src="//www.zhihu.com/equation?tex=%5Csqrt%7B%5Cfrac%7B1%7D%7B2%7D%7D"></p>',
          ),
        ),
      );
      await tester.pump();

      expect(find.text('√(1/2)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('全屏查看器默认文字样式', () {
    testWidgets('ImageViewerPage 的文字不继承黄色双下划线 48px 回退样式', (tester) async {
      const url = 'https://pic1.zhimg.com/v2-viewer-test.jpg';
      ImageDiskCache.seed(url, _tinyPng);

      await tester.pumpWidget(
        PrismApp(
          theme: bifuTheme(brightness: Brightness.light, accentArgb: 0xFF0066FF),
          home: const ImageViewerPage(urls: [url]),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));

      final finder = find.text('1 / 1');
      expect(finder, findsOneWidget);

      // DefaultTextStyle 本身：无下划线、非回退的 48px。
      final element = tester.element(finder);
      final inherited = DefaultTextStyle.of(element).style;
      expect(inherited.decoration, TextDecoration.none);
      expect(inherited.decorationStyle, isNot(TextDecorationStyle.double));
      expect(inherited.fontSize, isNot(48));
      expect(inherited.color, const Color(0xFFFFFFFF));

      // 实际渲染段落拿到的合并样式：保留显式 14px，不带下划线。
      final paragraph = tester.renderObject<RenderParagraph>(finder);
      final effective = paragraph.text.style!;
      expect(effective.decoration, TextDecoration.none);
      expect(effective.decorationStyle, isNot(TextDecorationStyle.double));
      expect(effective.fontSize, 14);
      expect(effective.color, const Color(0xFFFFFFFF));
      expect(tester.takeException(), isNull);
    });
  });
}
