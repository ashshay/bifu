import 'dart:io';

import 'package:bifu/core/zhihu_editor.dart';
import 'package:bifu/data/account_store.dart';
import 'package:bifu/data/client.dart';
import 'package:bifu/data/filter_engine.dart';
import 'package:bifu/data/local_db.dart';
import 'package:bifu/data/models.dart';
import 'package:bifu/data/repo.dart';
import 'package:bifu/data/settings.dart';
import 'package:bifu/ui/localizations.dart';
import 'package:bifu/ui/pages/article_page.dart';
import 'package:bifu/ui/pages/question_page.dart';
import 'package:bifu/ui/pages/write_answer_page.dart';
import 'package:bifu/ui/theme.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('Zhihu editor compiler & publish protocol', () {
    test('compiles Markdown headings, formatting, code, math and zhimg images', () {
      const md = '''
# 一级标题

## 二级标题

### 三级标题

第一段含**加粗**、*斜体*、`行内代码`与\$E=mc^2\$以及[知乎](https://www.zhihu.com)。

> 这是一条引用

- 列表一
- 列表二

```dart
void main() {}
```

![配图](https://picx.zhimg.com/v2-demo.jpg "zhimg:w=800;h=600;wm=0")
''';
      final html = compileMarkdownToZhihuHtml(md);
      expect(html, contains('<h2>一级标题</h2>'));
      expect(html, contains('<h3>二级标题</h3>'));
      expect(html, contains('<p><strong>三级标题</strong></p>'));
      expect(html, contains('<b>加粗</b>'));
      expect(html, contains('<i>斜体</i>'));
      expect(html, contains('<code>行内代码</code>'));
      expect(html, contains('eeimg="1"'));
      expect(html, contains('<a href="https://www.zhihu.com">知乎</a>'));
      expect(html, contains('<blockquote><p>这是一条引用</p></blockquote>'));
      expect(html, contains('<ul><li>列表一</li><li>列表二</li></ul>'));
      expect(html, contains('<pre lang="dart">void main() {}</pre>'));
      expect(
        html,
        contains(
          'data-rawwidth="800" data-rawheight="600" data-watermark="none"',
        ),
      );
    });

    test('converts existing Zhihu HTML back to editable Markdown', () {
      const html =
          '<h2>结论</h2><p>这是<b>重点</b>，参见<a href="https://www.zhihu.com">链接</a>。</p>'
          '<pre lang="python">print(1)</pre>';
      final md = zhihuHtmlToEditableMarkdown(html);
      expect(md, contains('## 结论'));
      expect(md, contains('**重点**'));
      expect(md, contains('[链接](https://www.zhihu.com)'));
      expect(md, contains('```python\nprint(1)\n```'));
    });

    test('builds publish payload and parses double-encoded answer id', () {
      final payload = buildPublishAnswerPayload(
        questionId: 123456,
        contentHtml: '<p>测试回答</p>',
        existingAnswerId: 9988,
        tocEnabled: true,
        traceId: '1700000000000,uuid-test',
      );
      expect(payload['action'], 'answer');
      final data = payload['data'] as Map<String, dynamic>;
      expect((data['draft'] as Map)['isPublished'], isTrue);
      expect((data['draft'] as Map)['contentId'], '9988');
      expect((data['extra_info'] as Map)['question_id'], '123456');
      expect((data['hybrid'] as Map)['html'], '<p>测试回答</p>');
      expect((data['contentsTables'] as Map)['table_of_contents_enabled'], isTrue);

      expect(
        parsePublishAnswerId('{"publish":{"id":"77665544"}}'),
        77665544,
      );
      expect(parsePublishAnswerId('{"id":887766}'), 887766);
      expect(parsePublishAnswerId('invalid'), isNull);
    });
  });

  group('QuestionPage 回答问题入口与 WriteAnswerPage 交互', () {
    Future<({Widget widget, _MockAnswerRepo repo})> buildHarness({
      required bool loggedIn,
      int myAnswerId = 0,
    }) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settings = BifuSettings(prefs);
      final db = LocalDb.inMemory();
      final filter = FilterEngine(db, settings);
      await filter.init();
      final tempDir = await Directory.systemTemp.createTemp('bifu_q_test_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });
      final accounts = AccountStore(File('${tempDir.path}/accounts.json'));
      if (loggedIn) {
        await accounts.upsertAndActivate(
          const ZhihuAccountSession(
            login: true,
            username: 'writer',
            cookies: {'z_c0': 'ok', '_xsrf': 'xsrf_token'},
            profile: ZhihuAccountProfile(
              id: 'u_writer',
              name: '测试答主',
              urlToken: 'writer',
            ),
          ),
        );
      }
      final client = ZhihuHttpClient(accounts);
      final repo = _MockAnswerRepo(
        client: client,
        accounts: accounts,
        settings: settings,
        db: db,
        filter: filter,
        myAnswerId: myAnswerId,
      );

      final widget = MultiProvider(
        providers: [
          Provider<LocalDb>.value(value: db),
          Provider<ZhihuRepo>.value(value: repo),
          ChangeNotifierProvider<BifuSettings>.value(value: settings),
          ChangeNotifierProvider<AccountStore>.value(value: accounts),
          ChangeNotifierProvider<FilterEngine>.value(value: filter),
        ],
        child: PrismApp(
          theme: bifuTheme(brightness: Brightness.light, accentArgb: 0),
          localizationsDelegates: BifuUiLocalizations.delegates,
          supportedLocales: const [Locale('zh', 'CN')],
          locale: const Locale('zh', 'CN'),
          builder: (context, child) => ViewScope(
            size: MediaQuery.sizeOf(context),
            isMobile: true,
            child: child ?? const SizedBox.shrink(),
          ),
          home: const QuestionPage(
            questionId: 424242,
            initialTitle: '如何看待 Flutter 在 120Hz 手机上的滑动优化？',
          ),
        ),
      );
      return (widget: widget, repo: repo);
    }

    testWidgets('问题页展示写回答入口，已登录点击进入写回答并可保存草稿与发布', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final env = (await tester.runAsync(() => buildHarness(loggedIn: true)))!;
      await tester.pumpWidget(env.widget);
      await tester.pumpAndSettle();

      // 问题页头部、顶栏与右下角液态玻璃 FAB 均提供写回答入口。
      expect(find.text('写回答'), findsWidgets);
      expect(find.byTooltip('写回答'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('question-write-answer-fab')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey('question-write-answer-fab')),
      );
      await tester.pumpAndSettle();

      expect(find.byType(WriteAnswerPage), findsOneWidget);
      expect(find.text('如何看待 Flutter 在 120Hz 手机上的滑动优化？'), findsOneWidget);

      // 输入 Markdown 内容并保存草稿。
      await tester.enterText(
        find.byType(TextField),
        '## 核心结论\n\n启用 **Impeller** 与懒分配控制器收益最大。',
      );
      await tester.pump();

      await tester.tap(find.text('存草稿'));
      await tester.pumpAndSettle();
      expect(env.repo.savedDraftHtml, contains('<h2>核心结论</h2>'));
      expect(env.repo.savedDraftHtml, contains('<b>Impeller</b>'));

      // 切换预览模式验证实时原生渲染。
      await tester.tap(find.byTooltip('预览排版'));
      await tester.pumpAndSettle();
      expect(find.text('核心结论'), findsOneWidget);

      // 等待顶部「草稿已保存」横幅自动消失后再点击顶栏发布按钮。
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();

      // 点击发布后返回并打开新发布的回答详情页。
      await tester.tap(find.text('发布'));
      await tester.pumpAndSettle();
      expect(env.repo.publishedQuestionId, 424242);
      expect(env.repo.publishedHtml, contains('<h2>核心结论</h2>'));
      expect(find.byType(ArticlePage), findsOneWidget);
    });

    testWidgets('问题页检测到已有回答时入口显示为编辑回答并自动加载旧内容', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final env = (await tester.runAsync(
        () => buildHarness(loggedIn: true, myAnswerId: 9001),
      ))!;
      await tester.pumpWidget(env.widget);
      await tester.pumpAndSettle();

      // 头部、顶栏与 FAB 都显示「编辑回答」入口。
      expect(find.text('编辑回答'), findsWidgets);
      await tester.tap(
        find.byKey(const ValueKey('question-write-answer-fab')),
      );
      await tester.pumpAndSettle();

      expect(find.byType(WriteAnswerPage), findsOneWidget);
      expect(find.text('更新'), findsOneWidget);
      final tf = tester.widget<TextField>(find.byType(TextField));
      expect(tf.controller?.text, contains('已有回答正文'));
    });

    testWidgets('未登录点击写回答保持在问题页不崩溃', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final env = (await tester.runAsync(() => buildHarness(loggedIn: false)))!;
      await tester.pumpWidget(env.widget);
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('question-write-answer-fab')),
      );
      await tester.pumpAndSettle();
      expect(find.byType(WriteAnswerPage), findsNothing);
      expect(find.byType(QuestionPage), findsOneWidget);
    });
  });
}

class _MockAnswerRepo extends ZhihuRepo {
  _MockAnswerRepo({
    required super.client,
    required super.accounts,
    required super.settings,
    required super.db,
    required super.filter,
    this.myAnswerId = 0,
  });

  final int myAnswerId;
  String? savedDraftHtml;
  int? publishedQuestionId;
  String? publishedHtml;

  @override
  Future<ZhihuContentDetail> fetchQuestionDetail(int questionId) async {
    return ZhihuContentDetail(
      type: ZhihuItemType.question,
      id: questionId,
      questionId: questionId,
      title: '如何看待 Flutter 在 120Hz 手机上的滑动优化？',
      questionDetailHtml: '<p>问题描述正文</p>',
      answerCount: 42,
      followerCount: 128,
      commentCount: 5,
      myAnswerId: myAnswerId,
    );
  }

  @override
  Future<ZhihuPageResult<ZhihuFeedItem>> fetchQuestionAnswers(
    int questionId, {
    String? nextUrl,
    String sortBy = 'default',
  }) async {
    return const ZhihuPageResult(items: [], isEnd: true, totals: 0);
  }

  @override
  Future<int?> fetchMyAnswerId(int questionId) async =>
      myAnswerId > 0 ? myAnswerId : null;

  @override
  Future<({String contentHtml, bool tocEnabled})> fetchEditableAnswer(
    int answerId,
  ) async {
    return (contentHtml: '<p>已有回答正文内容</p>', tocEnabled: true);
  }

  @override
  Future<void> saveAnswerDraft({
    required int questionId,
    required String contentHtml,
    int? existingAnswerId,
    bool tocEnabled = false,
    String commentPermission = 'all',
    String reshipmentSettings = 'allowed',
  }) async {
    savedDraftHtml = contentHtml;
  }

  @override
  Future<int> publishAnswer({
    required int questionId,
    required String contentHtml,
    int? existingAnswerId,
    bool tocEnabled = false,
    String commentPermission = 'all',
    String reshipmentSettings = 'allowed',
  }) async {
    publishedQuestionId = questionId;
    publishedHtml = contentHtml;
    return existingAnswerId ?? 888001;
  }

  @override
  Future<ZhihuContentDetail> fetchAnswerDetail(int answerId) async {
    return ZhihuContentDetail(
      type: ZhihuItemType.answer,
      id: answerId,
      questionId: 424242,
      title: '如何看待 Flutter 在 120Hz 手机上的滑动优化？',
      contentHtml: publishedHtml ?? '<p>测试新回答</p>',
      author: const ZhihuAuthor(id: 'u_writer', name: '测试答主', urlToken: 'writer'),
    );
  }

  @override
  Future<ZhihuPageResult<ZhihuComment>> fetchRootComments({
    required ZhihuItemType contentType,
    required int contentId,
    String orderBy = 'score',
    String? nextUrl,
    String? segmentId,
  }) async {
    return const ZhihuPageResult(items: [], isEnd: true, totals: 0);
  }

  @override
  Future<int> syncOfficialEmojis() async => 0;
}
