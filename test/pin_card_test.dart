/// 想法（pin）卡片：一级页不显示标题、带点赞与回复按钮；二级页顶栏不占标题高度；
/// 点赞走 `pins/{id}/actions/like` 的 POST / DELETE。
library;

import 'dart:convert';
import 'dart:io';

import 'package:bifu/data/account_store.dart';
import 'package:bifu/data/client.dart';
import 'package:bifu/data/filter_engine.dart';
import 'package:bifu/data/local_db.dart';
import 'package:bifu/data/models.dart';
import 'package:bifu/data/repo.dart';
import 'package:bifu/data/settings.dart';
import 'package:bifu/ui/localizations.dart';
import 'package:bifu/ui/theme.dart';
import 'package:bifu/ui/widgets/answer_header.dart';
import 'package:bifu/ui/widgets/feed_card.dart';
import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingClient extends ZhihuHttpClient {
  _RecordingClient(super.accounts);

  final List<({String method, String url, Object? data})> requests = [];
  Response<String> Function(String method, String url, Object? data)? responder;

  @override
  Future<Response<String>> request(
    String method,
    String url, {
    ZhihuRequestProfile profile = ZhihuRequestProfile.web,
    Object? data,
    Map<String, String>? extraHeaders,
    String? contentType,
    bool allowRefreshRetry = true,
  }) async {
    requests.add((method: method, url: url, data: data));
    if (responder != null) return responder!(method, url, data);
    return Response<String>(
      requestOptions: RequestOptions(path: url, method: method),
      statusCode: 200,
      data: '{}',
    );
  }
}

ZhihuFeedItem _pin() => const ZhihuFeedItem(
  stableKey: 'pin:42',
  type: ZhihuItemType.pin,
  id: 42,
  // 卡片本来会把这 42 个字当标题显示；showTitle: false 之后不该再出现。
  title: '想法正文的前四十二个字标题在这里',
  excerpt: '想法正文的前四十二个字标题在这里，后面还有一整段正文，应该只显示这一段。',
  author: ZhihuAuthor(name: '小明'),
  voteupCount: 7,
  commentCount: 3,
  createdTime: 1764720000,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('想法卡片', () {
    testWidgets('不显示标题，正文铺开，带点赞与回复按钮', (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      var voted = 0;
      var commented = 0;
      VoteState? lastVote;

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(size: Size(412, 915)),
          child: PrismApp(
            theme: bifuTheme(
              brightness: Brightness.light,
              accentArgb: 0xFF0066FF,
            ),
            liquidGlass: null,
            localizationsDelegates: BifuUiLocalizations.delegates,
            supportedLocales: const [Locale('zh', 'CN')],
            locale: const Locale('zh', 'CN'),
            builder: (context, inner) => ViewScope(
              size: MediaQuery.sizeOf(context),
              isMobile: true,
              child: inner ?? const SizedBox.shrink(),
            ),
            home: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 412,
                child: ZhihuFeedCard(
                  item: _pin(),
                  showTitle: false,
                  onTap: () {},
                  onVote: (desired) {
                    voted++;
                    lastVote = desired;
                  },
                  onCommentTap: () => commented++,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // 标题不再渲染，正文只出现一次（不再「标题 + 摘要」各来一遍）。
      expect(find.text('想法正文的前四十二个字标题在这里'), findsNothing);
      expect(
        find.textContaining('后面还有一整段正文'),
        findsOneWidget,
      );

      // 想法叫「赞」，且没有踩按钮。
      expect(find.text('赞 7'), findsOneWidget);
      expect(find.text('3'), findsOneWidget);

      await tester.tap(find.text('赞 7'));
      await tester.pump();
      expect(voted, 1);
      expect(lastVote, VoteState.up);

      await tester.tap(find.text('3'));
      await tester.pump();
      expect(commented, 1);
    });

    testWidgets('回答卡片仍然是「赞同 + 踩」', (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(size: Size(412, 915)),
          child: PrismApp(
            theme: bifuTheme(
              brightness: Brightness.light,
              accentArgb: 0xFF0066FF,
            ),
            liquidGlass: null,
            localizationsDelegates: BifuUiLocalizations.delegates,
            supportedLocales: const [Locale('zh', 'CN')],
            locale: const Locale('zh', 'CN'),
            builder: (context, inner) => ViewScope(
              size: MediaQuery.sizeOf(context),
              isMobile: true,
              child: inner ?? const SizedBox.shrink(),
            ),
            home: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 412,
                child: ZhihuFeedCard(
                  item: const ZhihuFeedItem(
                    stableKey: 'answer:1',
                    type: ZhihuItemType.answer,
                    id: 1,
                    title: '一个回答的标题',
                    excerpt: '回答摘要',
                    author: ZhihuAuthor(name: '小红'),
                    voteupCount: 12,
                  ),
                  onTap: () {},
                  onVote: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('赞同 12'), findsOneWidget);
      // 回答用「赞同」，不跟着想法改成「赞」。
      expect(find.text('赞 12'), findsNothing);
    });
  });

  group('想法二级页', () {
    test('没有标题时顶栏只占折叠高度', () {
      expect(
        AnswerHeaderDelegate.expandedExtent(
          topInset: 24,
          expandedTitleHeight: 0,
          hasMetaRow: false,
          metaHeight: 20,
          hasTitle: false,
        ),
        AnswerHeaderDelegate.collapsedExtent(24),
      );
      // 有标题时才会多出标题与元信息两段高度。
      expect(
        AnswerHeaderDelegate.expandedExtent(
          topInset: 24,
          expandedTitleHeight: 60,
          hasMetaRow: false,
          metaHeight: 20,
        ),
        greaterThan(AnswerHeaderDelegate.collapsedExtent(24)),
      );
    });

    test('点赞走 pins/{id}/reactions 的 POST，取消走 DELETE', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settings = BifuSettings(prefs);
      final db = LocalDb.inMemory();
      final filter = FilterEngine(db, settings);
      final accounts = AccountStore(
        File('${Directory.systemTemp.path}/bifu_pin_test.json'),
      );
      final client = _RecordingClient(accounts);
      final repo = ZhihuRepo(
        client: client,
        accounts: accounts,
        settings: settings,
        db: db,
        filter: filter,
      );

      await repo.voteContent(
        type: ZhihuItemType.pin,
        id: 42,
        targetState: VoteState.up,
      );
      await repo.voteContent(
        type: ZhihuItemType.pin,
        id: 42,
        targetState: VoteState.neutral,
      );

      expect(client.requests.map((r) => '${r.method} ${r.url}').toList(), [
        'POST https://www.zhihu.com/api/v4/pins/42/reactions',
        'DELETE https://www.zhihu.com/api/v4/pins/42/reactions',
      ]);
    });

    test('想法点赞不会打到 answers 的 voters 接口', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settings = BifuSettings(prefs);
      final db = LocalDb.inMemory();
      final filter = FilterEngine(db, settings);
      final accounts = AccountStore(
        File('${Directory.systemTemp.path}/bifu_pin_test2.json'),
      );
      final client = _RecordingClient(accounts);
      final repo = ZhihuRepo(
        client: client,
        accounts: accounts,
        settings: settings,
        db: db,
        filter: filter,
      );

      await repo.voteContent(
        type: ZhihuItemType.pin,
        id: 7,
        targetState: VoteState.up,
      );

      expect(
        client.requests.every((r) => !r.url.contains('/answers/')),
        isTrue,
      );
    });

    test('第一种 body 被拒时换另一种 body，仍然算点赞成功', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settings = BifuSettings(prefs);
      final db = LocalDb.inMemory();
      final filter = FilterEngine(db, settings);
      final accounts = AccountStore(
        File('${Directory.systemTemp.path}/bifu_pin_test3.json'),
      );
      final client = _RecordingClient(accounts)
        ..responder = (method, url, data) {
          // 只认 {"action":"like"}，第一种 {"type":"up"} 返回 400。
          final ok = data == '{"action":"like"}';
          return Response<String>(
            requestOptions: RequestOptions(path: url, method: method),
            statusCode: ok ? 200 : 400,
            data: ok ? '{}' : '{"error":{"code":100}}',
          );
        };
      final repo = ZhihuRepo(
        client: client,
        accounts: accounts,
        settings: settings,
        db: db,
        filter: filter,
      );

      await repo.voteContent(
        type: ZhihuItemType.pin,
        id: 9,
        targetState: VoteState.up,
      );

      expect(
        client.requests.map((r) => r.data).toList(),
        ['{"type":"up"}', '{"action":"like"}'],
      );
      expect(
        client.requests.every(
          (r) => r.url.endsWith('/pins/9/reactions'),
        ),
        isTrue,
      );
    });

    test('列表项包在 question 字段里也能解析并补出计数', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settings = BifuSettings(prefs);
      final db = LocalDb.inMemory();
      final filter = FilterEngine(db, settings);
      final accounts = AccountStore(
        File('${Directory.systemTemp.path}/bifu_pin_test5.json'),
      );
      final client = _RecordingClient(accounts)
        ..responder = (method, url, data) {
          if (url.contains('following-questions')) {
            return Response<String>(
              requestOptions: RequestOptions(path: url, method: method),
              statusCode: 200,
              data: jsonEncode({
                'data': [
                  {
                    'created': 1764720000,
                    'question': {'id': 88, 'title': '包在 question 字段里'},
                  },
                ],
              }),
            );
          }
          if (url.contains('/questions/88')) {
            return Response<String>(
              requestOptions: RequestOptions(path: url, method: method),
              statusCode: 200,
              data: jsonEncode({'answer_count': 5, 'follower_count': 9}),
            );
          }
          return Response<String>(
            requestOptions: RequestOptions(path: url, method: method),
            statusCode: 200,
            data: '{}',
          );
        };
      final repo = ZhihuRepo(
        client: client,
        accounts: accounts,
        settings: settings,
        db: db,
        filter: filter,
      );

      final page = await repo.fetchFollowingQuestions(tokenOrId: 'me');

      expect(page.items.single.title, '包在 question 字段里');
      expect(page.items.single.voteupCount, 5);
      expect(page.items.single.commentCount, 9);
    });

    test('只剩 url 的条目也能从路径里抠出 id 并补计数', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settings = BifuSettings(prefs);
      final db = LocalDb.inMemory();
      final filter = FilterEngine(db, settings);
      final accounts = AccountStore(
        File('${Directory.systemTemp.path}/bifu_pin_test6.json'),
      );
      final client = _RecordingClient(accounts)
        ..responder = (method, url, data) {
          if (url.contains('following-questions')) {
            return Response<String>(
              requestOptions: RequestOptions(path: url, method: method),
              statusCode: 200,
              data: jsonEncode({
                'data': [
                  {
                    'url': 'https://www.zhihu.com/api/v4/questions/99',
                    'title': '只有 url 的条目',
                  },
                ],
              }),
            );
          }
          if (url.contains('/questions/99')) {
            return Response<String>(
              requestOptions: RequestOptions(path: url, method: method),
              statusCode: 200,
              data: jsonEncode({'answer_count': 2, 'follower_count': 3}),
            );
          }
          return Response<String>(
            requestOptions: RequestOptions(path: url, method: method),
            statusCode: 200,
            data: '{}',
          );
        };
      final repo = ZhihuRepo(
        client: client,
        accounts: accounts,
        settings: settings,
        db: db,
        filter: filter,
      );

      final page = await repo.fetchFollowingQuestions(tokenOrId: 'me');

      expect(page.items.single.id, 99);
      expect(page.items.single.voteupCount, 2);
      expect(page.items.single.commentCount, 3);
    });
    test('列表没给计数时按 id 补一次问题详情', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final settings = BifuSettings(prefs);
      final db = LocalDb.inMemory();
      final filter = FilterEngine(db, settings);
      final accounts = AccountStore(
        File('${Directory.systemTemp.path}/bifu_pin_test4.json'),
      );
      final client = _RecordingClient(accounts)
        ..responder = (method, url, data) {
          if (url.contains('following-questions')) {
            return Response<String>(
              requestOptions: RequestOptions(path: url, method: method),
              statusCode: 200,
              data: jsonEncode({
                'data': [
                  {'type': 'question', 'id': 42, 'title': '关注的问题'},
                ],
              }),
            );
          }
          if (url.contains('/api/v4/questions/42')) {
            return Response<String>(
              requestOptions: RequestOptions(path: url, method: method),
              statusCode: 200,
              data: jsonEncode({'answer_count': 12, 'follower_count': 345}),
            );
          }
          return Response<String>(
            requestOptions: RequestOptions(path: url, method: method),
            statusCode: 200,
            data: '{}',
          );
        };
      final repo = ZhihuRepo(
        client: client,
        accounts: accounts,
        settings: settings,
        db: db,
        filter: filter,
      );

      final page = await repo.fetchFollowingQuestions(tokenOrId: 'me');

      expect(page.items, hasLength(1));
      expect(page.items.single.voteupCount, 12);
      expect(page.items.single.commentCount, 345);
    });
  });

  group('关注的问题卡片', () {
    test('问题对象直接给出关注数与回答数', () {
      final item = parseZhihuFeedObject({
        'type': 'question',
        'id': 123,
        'title': '怎样才算会写 Flutter？',
        'answer_count': 42,
        'follower_count': 1800,
        'created': 1764720000,
      });
      expect(item, isNotNull);
      expect(item!.type, ZhihuItemType.question);
      expect(item.commentCount, 1800);
      expect(item.voteupCount, 42);
    });

    test('字段名换成驼峰 / followers_count 也能读出来', () {
      final item = parseZhihuFeedObject({
        'type': 'question',
        'id': 7,
        'title': '另一个问题',
        'answerCount': 6,
        'followers_count': 300,
      });
      expect(item, isNotNull);
      expect(item!.voteupCount, 6);
      expect(item.commentCount, 300);
    });

    testWidgets('卡片左下角显示「N 关注 · N 回答」', (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(size: Size(412, 915)),
          child: PrismApp(
            theme: bifuTheme(
              brightness: Brightness.light,
              accentArgb: 0xFF0066FF,
            ),
            liquidGlass: null,
            localizationsDelegates: BifuUiLocalizations.delegates,
            supportedLocales: const [Locale('zh', 'CN')],
            locale: const Locale('zh', 'CN'),
            builder: (context, inner) => ViewScope(
              size: MediaQuery.sizeOf(context),
              isMobile: true,
              child: inner ?? const SizedBox.shrink(),
            ),
            home: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 412,
                child: ZhihuFeedCard(
                  item: const ZhihuFeedItem(
                    stableKey: 'question:1',
                    type: ZhihuItemType.question,
                    id: 1,
                    questionId: 1,
                    title: '一个关注的问题',
                    excerpt: '问题描述',
                    author: ZhihuAuthor(name: ''),
                    voteupCount: 42,
                    commentCount: 1800,
                  ),
                  onTap: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.textContaining('1800 关注'), findsOneWidget);
      expect(find.textContaining('42 回答'), findsOneWidget);
    });
  });
}
