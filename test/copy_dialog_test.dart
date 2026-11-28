import 'package:bifu/data/models.dart';
import 'package:bifu/ui/localizations.dart';
import 'package:bifu/ui/theme.dart';
import 'package:bifu/ui/widgets/comment_tile.dart';
import 'package:bifu/ui/widgets/copy_dialog.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';

/// 弹窗走 prism_ui 的浮动对话框路由，需要 App 里那套本地化委托。
/// 页面里放一个按钮，由它用真正的页面上下文打开面板。
Widget _host(String text) => PrismApp(
  theme: bifuTheme(brightness: Brightness.light, accentArgb: 0),
  localizationsDelegates: BifuUiLocalizations.delegates,
  supportedLocales: const [Locale('zh', 'CN')],
  locale: const Locale('zh', 'CN'),
  builder: (context, inner) => ViewScope(
    size: MediaQuery.sizeOf(context),
    isMobile: true,
    child: inner ?? const SizedBox.shrink(),
  ),
  home: Builder(
    builder: (context) => TextButton(
      onPressed: () => showBifuCopyDialog(context, text),
      child: const Text('open'),
    ),
  ),
);

Future<void> _open(WidgetTester tester, String text) async {
  await tester.pumpWidget(_host(text));
  await tester.pumpAndSettle();
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('复制面板先摆全文，点「复制全部」才写进剪贴板', (tester) async {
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

    await _open(tester, '第一行\n第二行');

    // 面板打开时还没动剪贴板，用户先看到全文再决定复制什么。
    expect(find.textContaining('长按正文选中一段'), findsOneWidget);
    expect(find.text('第一行\n第二行'), findsOneWidget);
    expect(calls.where((c) => c.method == 'Clipboard.setData'), isEmpty);

    await tester.tap(find.text('复制全部'));
    await tester.pumpAndSettle();

    final writes = calls.where((c) => c.method == 'Clipboard.setData').toList();
    expect(writes, hasLength(1));
    expect((writes.single.arguments as Map)['text'], '第一行\n第二行');
    // 复制完面板自动关闭。
    expect(find.text('复制全部'), findsNothing);
  });

  testWidgets('空内容不弹面板', (tester) async {
    await _open(tester, '   ');

    expect(find.text('复制全部'), findsNothing);
  });

  testWidgets('面板里长按正文可以框选', (tester) async {
    await _open(tester, '第一行 第二行 第三行');

    await tester.longPress(find.text('第一行 第二行 第三行'));
    await tester.pumpAndSettle();

    expect(find.byType(TextSelectionMenu), findsOneWidget);
  });

  group('评论可复制的纯文本', () {
    const author = ZhihuAuthor(id: 'u1', name: '爱丽丝');

    test('接口给了 plainText 就直接用', () {
      const comment = ZhihuComment(
        id: 'c1',
        contentHtml: '<p>富文本</p>',
        plainText: '纯文本评论',
        author: author,
      );
      expect(commentPlainText(comment), '纯文本评论');
    });

    test('plainText 缺失时从评论 HTML 里解析', () {
      const comment = ZhihuComment(
        id: 'c2',
        contentHtml: '<p>从 HTML 来的评论<br>第二行</p>',
        author: author,
      );
      final text = commentPlainText(comment);
      expect(text, contains('从 HTML 来的评论'));
      expect(text, contains('第二行'));
    });
  });
}
