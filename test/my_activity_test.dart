/// 「我的评论」「我的赞同」：接口条目的解析口径 + 两个页面的登录态与渲染。
///
/// 知乎这两个读接口只认登录态（匿名请求 404），所以这里不联外网：解析口径拿固定 JSON
/// 直接断言，页面用桩 repo（`_StubActivityRepo`）喂预置条目。
library;

import 'dart:io';

import 'package:bifu/data/account_store.dart';
import 'package:bifu/data/client.dart';
import 'package:bifu/data/filter_engine.dart';
import 'package:bifu/data/local_db.dart';
import 'package:bifu/data/models.dart';
import 'package:bifu/data/repo.dart';
import 'package:bifu/data/settings.dart';
import 'package:bifu/ui/localizations.dart';
import 'package:bifu/ui/pages/my_activity_pages.dart';
import 'package:bifu/ui/theme.dart';
import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SilentClient extends ZhihuHttpClient {
  _SilentClient(super.accounts);

  @override
  Future<Response<String>> request(
    String method,
    String url, {
    ZhihuRequestProfile profile = ZhihuRequestProfile.web,
    Object? data,
    Map<String, String>? extraHeaders,
    String? contentType,
    bool allowRefreshRetry = true,
  }) async => Response<String>(
    requestOptions: RequestOptions(path: url, method: method),
    statusCode: 200,
    data: '{}',
  );
}

/// 只喂预置数据的 repo：页面不触碰网络，也不依赖知乎接口是否还在。
class _StubActivityRepo extends ZhihuRepo {
  _StubActivityRepo({
    required super.client,
    required super.accounts,
    required super.settings,
    required super.db,
    required super.filter,
    required this.voted,
    required this.comments,
  });

  final Map<String, ZhihuPageResult<ZhihuFeedItem>> voted;
  final ZhihuPageResult<MyCommentEntry> comments;
  final List<String> votedTabs = <String>[];

  @override
  Future<ZhihuPageResult<ZhihuFeedItem>> fetchMyVoted({
    required String tab,
    String? nextUrl,
  }) async {
    votedTabs.add(tab);
    return voted[tab] ??
        const ZhihuPageResult<ZhihuFeedItem>(items: [], isEnd: true);
  }

  @override
  Future<ZhihuPageResult<MyCommentEntry>> fetchMyComments({
    String? nextUrl,
  }) async => comments;

  @override
  Future<int> syncOfficialEmojis() async => 0;
}

typedef _Env = ({
  BifuSettings settings,
  LocalDb db,
  FilterEngine filter,
  AccountStore accounts,
  SharedPreferences prefs,
});

Future<_Env> _createEnv({bool loggedIn = true}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final settings = BifuSettings(prefs);
  final db = LocalDb.inMemory();
  final filter = FilterEngine(db, settings);
  await filter.init();
  final accounts = AccountStore(
    File('${Directory.systemTemp.path}/bifu_my_activity_test.json'),
  );
  if (loggedIn) {
    await accounts.upsertAndActivate(
      const ZhihuAccountSession(
        login: true,
        cookies: {'z_c0': 'test'},
        profile: ZhihuAccountProfile(
          id: 'self-id',
          urlToken: 'self-token',
          name: '我自己',
        ),
      ),
    );
  }
  return (
    settings: settings,
    db: db,
    filter: filter,
    accounts: accounts,
    prefs: prefs,
  );
}

Widget _host(_Env env, ZhihuRepo repo, Widget home) {
  return MultiProvider(
    providers: [
      Provider<LocalDb>.value(value: env.db),
      Provider<ZhihuRepo>.value(value: repo),
      ChangeNotifierProvider<BifuSettings>.value(value: env.settings),
      ChangeNotifierProvider<AccountStore>.value(value: env.accounts),
      ChangeNotifierProvider<FilterEngine>.value(value: env.filter),
    ],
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
      home: home,
    ),
  );
}

void main() {
  group('赞同 / 评论条目的解析口径', () {
    test('裸内容对象按 fallbackType 解析成卡片', () {
      final answer = parseVotedEntry({
        'id': 123,
        'type': 'answer',
        'voteup_count': 42,
        'comment_count': 7,
        'excerpt': '一段摘要',
        'question': {'id': 9, 'title': '问题标题'},
        'author': {'id': 'a1', 'name': '作者'},
      }, fallbackType: 'answer');
      expect(answer, isNotNull);
      expect(answer!.type, ZhihuItemType.answer);
      expect(answer.id, 123);
      expect(answer.questionId, 9);
      expect(answer.title, '问题标题');
      expect(answer.voteupCount, 42);

      // 接口没给 type 时用调用方给的兜底类型。
      final article = parseVotedEntry({
        'id': 777,
        'title': '文章标题',
        'excerpt': '文章摘要',
      }, fallbackType: 'article');
      expect(article, isNotNull);
      expect(article!.type, ZhihuItemType.article);
      expect(article.id, 777);
      expect(article.title, '文章标题');
    });

    test('活动外壳按 target 的内容类型取，不按外壳 type 取', () {
      final item = parseVotedEntry({
        'type': 'feed',
        'target': {
          'id': 55,
          'type': 'article',
          'title': '被赞同的文章',
          'excerpt': '摘要',
        },
      }, fallbackType: 'answer');
      expect(item, isNotNull);
      // 外壳说是 feed，真正的类型在 target 上。
      expect(item!.type, ZhihuItemType.article);
      expect(item.id, 55);
    });

    test('评论条目：评论本体 + 所在回答', () {
      final entry = parseMyCommentEntry({
        'id': 'c-1',
        'comment': {
          'id': 'c-1',
          'content': '我写的评论',
          'created_time': 1700000000,
          'like_count': 3,
          'author': {'id': 'self-id', 'name': '我自己'},
        },
        'target': {
          'id': 888,
          'type': 'answer',
          'question': {'id': 66, 'title': '这是问题'},
          'author': {'id': 'a2', 'name': '答主'},
        },
        'action_text': '评论了回答',
      });
      expect(entry, isNotNull);
      expect(entry!.id, 'c-1');
      expect(entry.plainText, '我写的评论');
      expect(entry.comment!.voteCount, 3);
      expect(entry.actionText, '评论了回答');
      expect(entry.createdTime, 1700000000);
      expect(entry.target, isNotNull);
      expect(entry.target!.type, ZhihuItemType.answer);
      expect(entry.target!.id, 888);
      expect(entry.target!.questionId, 66);
      expect(entry.target!.title, '这是问题');
      expect(entry.stableKey, 'mycomment:c-1');
    });

    test('评论条目：评论字段就在顶层', () {
      final entry = parseMyCommentEntry({
        'id': 'c-2',
        'type': 'comment',
        'content': '顶层的评论',
        'created_time': 1700000123,
        'author': {'name': '我自己'},
        'resource_type': 'article',
        'resource_id': 4242,
        'title': '文章标题',
      });
      expect(entry, isNotNull);
      expect(entry!.plainText, '顶层的评论');
      expect(entry.target?.type, ZhihuItemType.article);
      expect(entry.target?.id, 4242);
    });

    test('评论条目：只有链接时按站内链接认内容', () {
      final entry = parseMyCommentEntry({
        'id': 'c-3',
        'content': '只有链接',
        'url': 'https://www.zhihu.com/question/123/answer/456',
      });
      expect(entry, isNotNull);
      expect(entry!.target?.type, ZhihuItemType.answer);
      expect(entry.target?.id, 456);
      expect(entry.target?.questionId, 123);
    });

    test('压根不是评论的条目返回 null', () {
      expect(parseMyCommentEntry({'id': 'x', 'type': 'feed'}), isNull);
      expect(parseMyCommentEntry(const {}), isNull);
      // 动态兜底里 target 是回答：它也有 content 字段，不能被当成评论正文。
      final activity = parseMyCommentEntry({
        'id': 'act-1',
        'source': {'action_text': '评论了回答'},
        'target': {
          'id': 321,
          'type': 'answer',
          'content': '这是回答的正文，不是评论',
          'question': {'id': 65, 'title': '问题'},
        },
      });
      expect(activity, isNotNull);
      expect(activity!.comment, isNull);
      expect(activity.plainText, isEmpty);
      expect(activity.target?.type, ZhihuItemType.answer);
      expect(activity.target?.id, 321);
    });

    test('type=comment 的 target 才算评论本体', () {
      final entry = parseMyCommentEntry({
        'id': 'act-2',
        'target': {
          'id': 'c-7',
          'type': 'comment',
          'content': '这是评论',
          'author': {'name': '我自己'},
        },
        'resource': {'id': 12, 'type': 'pin', 'excerpt_title': '被评论的想法'},
      });
      expect(entry, isNotNull);
      expect(entry!.comment?.id, 'c-7');
      expect(entry.plainText, '这是评论');
      expect(entry.target?.type, ZhihuItemType.pin);
      expect(entry.target?.id, 12);
    });

    test('动作判定：赞同 / 评论分开，且「赞同了评论」不算评论', () {
      expect(isVoteActivity({'verb': 'VOTEUP'}), isTrue);
      expect(isVoteActivity({'action_text': '赞同了回答'}), isTrue);
      expect(isVoteActivity({'action_text': '关注了问题'}), isFalse);

      expect(isCommentActivity({'verb': 'COMMENT'}), isTrue);
      expect(isCommentActivity({'action_text': '评论了想法'}), isTrue);
      // 赞同一条评论不是「我评论过」。
      expect(isCommentActivity({'action_text': '赞同了评论'}), isFalse);

      // 只说「关注了你」：两个判定都不该命中。
      expect(isVoteActivity({'action_text': '关注了你'}), isFalse);
      expect(isCommentActivity({'action_text': '关注了你'}), isFalse);
    });
  });

  group('我的赞同页', () {
    testWidgets('未登录时给登录入口，不发请求', (tester) async {
      final env = await tester.runAsync(() => _createEnv(loggedIn: false));
      final repo = _StubActivityRepo(
        client: _SilentClient(env!.accounts),
        accounts: env.accounts,
        settings: env.settings,
        db: env.db,
        filter: env.filter,
        voted: const {},
        comments: const ZhihuPageResult<MyCommentEntry>(items: [], isEnd: true),
      );
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_host(env, repo, const MyVotesPage()));
      await tester.pumpAndSettle();

      expect(find.text('登录后查看自己赞同过的内容'), findsOneWidget);
      expect(find.text('前往登录'), findsOneWidget);
      expect(repo.votedTabs, isEmpty);
    });

    testWidgets('登录后渲染赞同过的回答，切到文章栏会换一套数据', (tester) async {
      final env = await tester.runAsync(() => _createEnv());
      const answer = ZhihuFeedItem(
        stableKey: 'answer:1',
        type: ZhihuItemType.answer,
        id: 1,
        title: '被赞同的回答标题',
        excerpt: '回答摘要',
        author: ZhihuAuthor(id: 'a1', name: '答主甲'),
        voteupCount: 21,
      );
      const article = ZhihuFeedItem(
        stableKey: 'article:2',
        type: ZhihuItemType.article,
        id: 2,
        title: '被赞同的文章标题',
        excerpt: '文章摘要',
        author: ZhihuAuthor(id: 'a2', name: '作者乙'),
        voteupCount: 9,
      );
      final repo = _StubActivityRepo(
        client: _SilentClient(env!.accounts),
        accounts: env.accounts,
        settings: env.settings,
        db: env.db,
        filter: env.filter,
        voted: const {
          'answers': ZhihuPageResult<ZhihuFeedItem>(
            items: [answer],
            isEnd: true,
          ),
          'articles': ZhihuPageResult<ZhihuFeedItem>(
            items: [article],
            isEnd: true,
          ),
        },
        comments: const ZhihuPageResult<MyCommentEntry>(items: [], isEnd: true),
      );
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_host(env, repo, const MyVotesPage()));
      await tester.pumpAndSettle();

      expect(find.text('我的赞同'), findsOneWidget);
      expect(find.text('被赞同的回答标题'), findsOneWidget);
      expect(repo.votedTabs, ['answers']);

      await tester.tap(find.text('文章'));
      await tester.pumpAndSettle();

      expect(repo.votedTabs, ['answers', 'articles']);
      expect(find.text('被赞同的文章标题'), findsOneWidget);
      expect(find.text('被赞同的回答标题'), findsNothing);
    });

    testWidgets('空列表给出「还没有赞同过」而不是空白页', (tester) async {
      final env = await tester.runAsync(() => _createEnv());
      final repo = _StubActivityRepo(
        client: _SilentClient(env!.accounts),
        accounts: env.accounts,
        settings: env.settings,
        db: env.db,
        filter: env.filter,
        voted: const {},
        comments: const ZhihuPageResult<MyCommentEntry>(items: [], isEnd: true),
      );
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_host(env, repo, const MyVotesPage()));
      await tester.pumpAndSettle();

      expect(find.text('还没有赞同过回答'), findsOneWidget);
    });
  });

  group('我的评论页', () {
    testWidgets('未登录时给登录入口', (tester) async {
      final env = await tester.runAsync(() => _createEnv(loggedIn: false));
      final repo = _StubActivityRepo(
        client: _SilentClient(env!.accounts),
        accounts: env.accounts,
        settings: env.settings,
        db: env.db,
        filter: env.filter,
        voted: const {},
        comments: const ZhihuPageResult<MyCommentEntry>(items: [], isEnd: true),
      );
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_host(env, repo, const MyCommentsPage()));
      await tester.pumpAndSettle();

      expect(find.text('登录后查看自己发过的评论'), findsOneWidget);
    });

    testWidgets('渲染评论正文 + 所在内容，两段都在一张卡里', (tester) async {
      final env = await tester.runAsync(() => _createEnv());
      final entry = MyCommentEntry(
        id: 'c-9',
        actionText: '评论了回答',
        createdTime: 1700000000,
        comment: const ZhihuComment(
          id: 'c-9',
          contentHtml: '<p>我说了这一句</p>',
          plainText: '我说了这一句',
          author: ZhihuAuthor(id: 'self-id', name: '我自己'),
          voteCount: 4,
        ),
        target: const ZhihuFeedItem(
          stableKey: 'answer:888',
          type: ZhihuItemType.answer,
          id: 888,
          questionId: 66,
          title: '这是那条回答的问题',
          excerpt: '回答摘要',
          author: ZhihuAuthor(id: 'a2', name: '答主'),
          voteupCount: 30,
          commentCount: 12,
        ),
      );
      final repo = _StubActivityRepo(
        client: _SilentClient(env!.accounts),
        accounts: env.accounts,
        settings: env.settings,
        db: env.db,
        filter: env.filter,
        voted: const {},
        comments: ZhihuPageResult<MyCommentEntry>(items: [entry], isEnd: true),
      );
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_host(env, repo, const MyCommentsPage()));
      await tester.pumpAndSettle();

      expect(find.text('我的评论'), findsOneWidget);
      expect(find.text('我说了这一句'), findsOneWidget);
      expect(find.text('这是那条回答的问题'), findsOneWidget);
      // 所在内容那行的副标题：类型 + 作者 + 赞同/评论数。
      expect(find.textContaining('回答 · 答主'), findsOneWidget);
      expect(find.textContaining('4 赞'), findsOneWidget);
    });

    testWidgets('没有评论时给空态文案', (tester) async {
      final env = await tester.runAsync(() => _createEnv());
      final repo = _StubActivityRepo(
        client: _SilentClient(env!.accounts),
        accounts: env.accounts,
        settings: env.settings,
        db: env.db,
        filter: env.filter,
        voted: const {},
        comments: const ZhihuPageResult<MyCommentEntry>(items: [], isEnd: true),
      );
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_host(env, repo, const MyCommentsPage()));
      await tester.pumpAndSettle();

      expect(find.text('还没有发过评论'), findsOneWidget);
    });
  });
}
