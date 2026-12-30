import 'dart:convert';
import 'dart:io';

import 'package:bifu/core/zhihu_links.dart';
import 'package:bifu/data/account_store.dart';
import 'package:bifu/data/client.dart';
import 'package:bifu/data/filter_engine.dart';
import 'package:bifu/data/local_db.dart';
import 'package:bifu/data/models.dart';
import 'package:bifu/data/notice_center.dart';
import 'package:bifu/data/repo.dart';
import 'package:bifu/data/settings.dart';
import 'package:bifu/data/update_controller.dart';
import 'package:bifu/ui/localizations.dart';
import 'package:bifu/ui/pages/comment_page.dart';
import 'package:bifu/ui/pages/settings_page.dart';
import 'package:bifu/ui/theme.dart';
import 'package:bifu/ui/widgets/answer_header.dart';
import 'package:bifu/ui/widgets/comment_tile.dart';
import 'package:bifu/ui/widgets/threaded_comment.dart';
import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingClient extends ZhihuHttpClient {
  _RecordingClient(super.accounts);

  final List<({String method, String url, ZhihuRequestProfile profile})>
  requests = [];
  Response<String> Function(String method, String url)? responder;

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
    requests.add((method: method, url: url, profile: profile));
    if (responder != null) return responder!(method, url);
    return Response<String>(
      requestOptions: RequestOptions(path: url, method: method),
      statusCode: 200,
      data: '{}',
    );
  }
}

class _StubCommentRepo extends ZhihuRepo {
  _StubCommentRepo({
    required super.client,
    required super.accounts,
    required super.settings,
    required super.db,
    required super.filter,
    required this.rootPage,
    required this.childPages,
    required this.detailsById,
  });

  final ZhihuPageResult<ZhihuComment> rootPage;
  final Map<String, List<ZhihuPageResult<ZhihuComment>>> childPages;
  final Map<String, ZhihuComment> detailsById;

  @override
  Future<int> syncOfficialEmojis() async => 0;

  @override
  Future<ZhihuPageResult<ZhihuComment>> fetchRootComments({
    required ZhihuItemType contentType,
    required int contentId,
    String orderBy = 'score',
    String? nextUrl,
    String? segmentId,
  }) async => rootPage;

  @override
  Future<ZhihuComment> fetchCommentDetail(String commentId) async {
    final c = detailsById[commentId];
    if (c == null) throw StateError('Comment $commentId not found');
    return c;
  }

  @override
  Future<ZhihuPageResult<ZhihuComment>> fetchChildComments({
    required String rootCommentId,
    String orderBy = 'score',
    String? nextUrl,
    bool applyBlockFilter = true,
  }) async {
    final pages = childPages[rootCommentId] ?? const [];
    if (pages.isEmpty) {
      return const ZhihuPageResult<ZhihuComment>(items: [], isEnd: true);
    }
    if (nextUrl == null) return pages.first;
    final idx = int.tryParse(nextUrl.replaceFirst('page:', '')) ?? 0;
    if (idx < 0 || idx >= pages.length) {
      return const ZhihuPageResult<ZhihuComment>(items: [], isEnd: true);
    }
    return pages[idx];
  }
}

/// 测试里最近一次 [_createEnv] 的 prefs，供通知中心落盘用。
late SharedPreferences _noticePrefs;

Future<
  ({
    BifuSettings settings,
    LocalDb db,
    FilterEngine filter,
    AccountStore accounts,
    _RecordingClient client,
    SharedPreferences prefs,
  })
>
_createEnv() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  _noticePrefs = prefs;
  final settings = BifuSettings(prefs);
  final db = LocalDb.inMemory();
  final filter = FilterEngine(db, settings);
  await filter.init();
  final accounts = AccountStore(
    File('${Directory.systemTemp.path}/bifu_comment_donate_test.json'),
  );
  final client = _RecordingClient(accounts);
  return (
    settings: settings,
    db: db,
    filter: filter,
    accounts: accounts,
    client: client,
    prefs: prefs,
  );
}

Widget _wrapApp({
  required BifuSettings settings,
  required LocalDb db,
  required FilterEngine filter,
  required AccountStore accounts,
  required ZhihuRepo repo,
  required Widget home,
  SharedPreferences? prefs,
}) {
  return MultiProvider(
    providers: [
      Provider<LocalDb>.value(value: db),
      Provider<ZhihuRepo>.value(value: repo),
      ChangeNotifierProvider<BifuSettings>.value(value: settings),
      ChangeNotifierProvider<AccountStore>.value(value: accounts),
      ChangeNotifierProvider<FilterEngine>.value(value: filter),
      // 设置页会读通知中心的未读数：给一个不联网、不落盘的实例即可。
      ChangeNotifierProvider<NoticeCenter>(
        create: (_) => NoticeCenter(
          settings: settings,
          accounts: accounts,
          prefs: prefs ?? _noticePrefs,
          loaders: <NoticeKind, NoticeLoader>{},
        ),
      ),
      // 设置页的「更新」分区读应用内下载器状态；空实例就是 idle，不碰网络。
      ChangeNotifierProvider<UpdateController>(
        create: (_) => UpdateController(),
      ),
    ],
    child: Consumer<BifuSettings>(
      builder: (context, s, _) => PrismApp(
        theme: bifuTheme(brightness: Brightness.light, accentArgb: 0),
        textScale: s.fontScale,
        minTextScale: fontScaleMin,
        maxTextScale: fontScaleMax,
        fontWeightDelta: s.fontWeightDelta,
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
    ),
  );
}

void main() {
  group('评论点赞接口修复', () {
    test('toggleCommentLike 使用正式 /api/v4/comments/{id}/like 端点并透传错误', () async {
      final env = await _createEnv();
      final repo = ZhihuRepo(
        client: env.client,
        accounts: env.accounts,
        settings: env.settings,
        db: env.db,
        filter: env.filter,
      );

      await repo.toggleCommentLike('10998877', like: true);
      await repo.toggleCommentLike('10998877', like: false);

      expect(env.client.requests.length, 2);
      expect(env.client.requests[0].method, 'POST');
      expect(
        env.client.requests[0].url,
        'https://www.zhihu.com/api/v4/comments/10998877/like',
      );
      expect(env.client.requests[1].method, 'DELETE');
      expect(
        env.client.requests[1].url,
        'https://www.zhihu.com/api/v4/comments/10998877/like',
      );

      env.client.responder = (method, url) => Response<String>(
        requestOptions: RequestOptions(path: url, method: method),
        statusCode: 403,
        data: jsonEncode({
          'error': {'message': '请先登录后操作'},
        }),
      );
      await expectLater(
        () => repo.toggleCommentLike('10998877', like: true),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('请先登录后操作'),
          ),
        ),
      );
    });
  });

  group('通知链接解析与评论模型', () {
    test('resolveZhihuLink 识别多种评论锚点深链与网页参数', () {
      final deep = resolveZhihuLink(
        'zhihu://comment/list/answer/9001?anchor_comment_id=190001&is_child=true',
      );
      expect(deep, isA<ZhihuCommentTarget>());
      final t1 = deep as ZhihuCommentTarget;
      expect(t1.commentId, '190001');
      expect(t1.isChild, isTrue);
      expect((t1.parent as ZhihuAnswerTarget).answerId, 9001);

      final pinDeep = resolveZhihuLink(
        'zhihu://comment/list/pin/88?anchor_comment_id=99&is_child=false',
      );
      expect(pinDeep, isA<ZhihuCommentTarget>());
      expect(
        ((pinDeep as ZhihuCommentTarget).parent as ZhihuPinTarget).pinId,
        88,
      );

      final webAnchor = resolveZhihuLink(
        'https://www.zhihu.com/question/100/answer/200?comment_id=300',
      );
      expect(webAnchor, isA<ZhihuCommentTarget>());
      expect((webAnchor as ZhihuCommentTarget).commentId, '300');
      expect((webAnchor.parent as ZhihuAnswerTarget).answerId, 200);
    });

    test('fetchNotifications 优先选择包含评论锚点的通知链接', () async {
      final env = await _createEnv();
      env.client.responder = (method, url) => Response<String>(
        requestOptions: RequestOptions(path: url, method: method),
        statusCode: 200,
        data: jsonEncode({
          'data': [
            {
              'unique_id': 'n1',
              'head': {
                'author': {'name': '回复者'},
                'target_link': 'https://www.zhihu.com/people/replier',
              },
              'content': {
                'title': '回复者',
                'sub_title': '回复了你的评论',
                'text': '非常认同你的观点',
                'target_link': 'https://www.zhihu.com/people/replier',
                'sub_target_link':
                    'zhihu://comment/list/answer/42?anchor_comment_id=999&is_child=true',
              },
              'target_source': {
                'text': '原回答标题',
                'target_link': 'https://www.zhihu.com/question/1/answer/42',
              },
            },
          ],
          'paging': {'is_end': true},
        }),
      );
      final repo = ZhihuRepo(
        client: env.client,
        accounts: env.accounts,
        settings: env.settings,
        db: env.db,
        filter: env.filter,
      );

      final res = await repo.fetchNotifications(entry: 'comment');
      expect(res.items.length, 1);
      expect(
        res.items.first.targetUrl,
        'zhihu://comment/list/answer/42?anchor_comment_id=999&is_child=true',
      );
    });

    test('ZhihuAuthor.isSameUser 精确匹配且不误判匿名用户', () {
      const a = ZhihuAuthor(id: 'u1', urlToken: 'alice', name: 'Alice');
      const aSameId = ZhihuAuthor(id: 'u1', name: 'Alice改名');
      const aSameToken = ZhihuAuthor(urlToken: 'alice', name: 'Alice');
      const b = ZhihuAuthor(id: 'u2', urlToken: 'bob', name: 'Alice');
      const anon1 = ZhihuAuthor(id: '0', name: '匿名用户');
      const anon2 = ZhihuAuthor(id: '0', name: '匿名用户');

      expect(a.isSameUser(aSameId), isTrue);
      expect(a.isSameUser(aSameToken), isTrue);
      expect(a.isSameUser(b), isFalse);
      expect(anon1.isSameUser(anon2), isFalse);
    });
  });

  group('被回复消息跳楼与楼中楼标示楼主', () {
    testWidgets('携带子评论锚点进入 CommentPage 自动跳转楼中楼定位并标示楼主', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final env = await _createEnv();
      const lzAuthor = ZhihuAuthor(id: 'lz-1', urlToken: 'lz1', name: '张三');
      const otherAuthor = ZhihuAuthor(id: 'u-2', urlToken: 'lisi', name: '李四');

      const rootComment = ZhihuComment(
        id: 'root-100',
        contentHtml: '<p>主评论内容</p>',
        plainText: '主评论内容',
        author: lzAuthor,
        childCount: 15,
        childComments: [
          ZhihuComment(
            id: 'child-1',
            contentHtml: '<p>楼主自己在楼中楼补充说明</p>',
            plainText: '楼主自己在楼中楼补充说明',
            author: lzAuthor,
            replyRootCommentId: 'root-100',
          ),
        ],
      );

      final page1Children = [
        for (var i = 1; i <= 10; i++)
          ZhihuComment(
            id: 'child-$i',
            contentHtml: '<p>普通楼中楼回复 $i</p>',
            plainText: '普通楼中楼回复 $i',
            author: i == 1 ? lzAuthor : otherAuthor,
            replyRootCommentId: 'root-100',
          ),
      ];
      const targetChild = ZhihuComment(
        id: 'child-target',
        contentHtml: '<p>这就是回复你的目标楼层内容</p>',
        plainText: '这就是回复你的目标楼层内容',
        author: lzAuthor,
        replyToAuthor: otherAuthor,
        replyCommentId: 'child-2',
        replyRootCommentId: 'root-100',
      );
      const page2Children = [
        ZhihuComment(
          id: 'child-11',
          contentHtml: '<p>楼层 11</p>',
          plainText: '楼层 11',
          author: otherAuthor,
          replyToAuthor: lzAuthor,
          replyRootCommentId: 'root-100',
        ),
        targetChild,
      ];

      final repo = _StubCommentRepo(
        client: env.client,
        accounts: env.accounts,
        settings: env.settings,
        db: env.db,
        filter: env.filter,
        rootPage: const ZhihuPageResult(
          items: [rootComment],
          isEnd: true,
          totals: 1,
        ),
        childPages: {
          'root-100': [
            ZhihuPageResult(
              items: page1Children,
              nextUrl: 'page:1',
              isEnd: false,
            ),
            const ZhihuPageResult(items: page2Children, isEnd: true),
          ],
        },
        detailsById: {'root-100': rootComment, 'child-target': targetChild},
      );

      await tester.pumpWidget(
        _wrapApp(
          settings: env.settings,
          db: env.db,
          filter: env.filter,
          accounts: env.accounts,
          repo: repo,
          home: const CommentPage(
            contentType: ZhihuItemType.answer,
            contentId: 5001,
            anchorCommentId: 'child-target',
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 默认开启线程模式：已自动进入楼中楼详情页，并加载第 2 页把目标回复定位到可见区域且高亮。
      expect(find.byType(ChildCommentPage), findsOneWidget);
      expect(find.text('这就是回复你的目标楼层内容'), findsOneWidget);

      final targetTile = tester.widget<ThreadedCommentTile>(
        find.byKey(const ValueKey('threaded-comment-child-target')),
      );
      expect(targetTile.highlighted, isTrue);
      expect(targetTile.item.isFloorOwner, isTrue);

      // 楼中楼中标示了「楼主」标签（主评或楼主子评可见）。
      expect(find.text('楼主'), findsWidgets);

      // 非楼主回复楼主时，replyToIsFloorOwner 正确标示 [楼主]。
      final replyToLzFinder = find.byKey(
        const ValueKey('threaded-comment-child-11'),
      );
      if (replyToLzFinder.evaluate().isNotEmpty) {
        final replyTile = tester.widget<ThreadedCommentTile>(replyToLzFinder);
        expect(replyTile.item.isFloorOwner, isFalse);
        expect(replyTile.item.replyToIsFloorOwner, isTrue);
      }

      // 切换为平铺模式后，SubCommentTile 同样保持高亮与楼主标记。
      await tester.drag(find.byType(CustomScrollView).last, const Offset(0, 1200));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('toggle-threaded-comments')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('sub-comment-child-target')),
        220,
        scrollable: find
            .descendant(
              of: find.byType(CustomScrollView).last,
              matching: find.byType(Scrollable),
            )
            .first,
      );
      final flatTarget = tester.widget<SubCommentTile>(
        find.byKey(const ValueKey('sub-comment-child-target')),
      );
      expect(flatTarget.highlighted, isTrue);
      expect(flatTarget.isFloorOwner, isTrue);
    });

    testWidgets('一级评论的楼中楼预览块同样标示 [楼主]', (tester) async {
      final env = await _createEnv();
      const lzAuthor = ZhihuAuthor(id: 'lz-9', name: '大明');
      const guest = ZhihuAuthor(id: 'u-9', name: '路人甲');

      const root = ZhihuComment(
        id: 'r1',
        contentHtml: '<p>主楼</p>',
        plainText: '主楼',
        author: lzAuthor,
        childCount: 2,
        childComments: [
          ZhihuComment(
            id: 'c1',
            contentHtml: '<p>我来补充一下</p>',
            plainText: '我来补充一下',
            author: lzAuthor,
          ),
          ZhihuComment(
            id: 'c2',
            contentHtml: '<p>谢谢楼主</p>',
            plainText: '谢谢楼主',
            author: guest,
            replyToAuthor: lzAuthor,
          ),
        ],
      );

      final repo = ZhihuRepo(
        client: env.client,
        accounts: env.accounts,
        settings: env.settings,
        db: env.db,
        filter: env.filter,
      );

      await tester.pumpWidget(
        _wrapApp(
          settings: env.settings,
          db: env.db,
          filter: env.filter,
          accounts: env.accounts,
          repo: repo,
          home: PrismScaffold(
            bar: const ZeroAppBar(),
            body: ListView(
              children: [
                CommentTile(
                  comment: root,
                  onLike: () {},
                  onReply: () {},
                  onAuthorTap: () {},
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 线程模式下：c1（楼主发言）标示 [楼主]；c2 直接回复主评且紧邻主评，隐藏冗余 ▸ 大明 [楼主]。
      expect(find.textContaining('[楼主]'), findsOneWidget);

      // 平铺模式下（对标 TiebaFrosted）：两条均标示 [楼主]。
      await env.settings.setCommentThreaded(false);
      await tester.pumpAndSettle();
      expect(find.textContaining('[楼主]'), findsNWidgets(2));
    });
  });

  group('设置页字体入口与 Tieba 同款捐赠弹窗', () {
    testWidgets('展示字体与字号摘要并可打开赞赏码捐赠弹窗', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final env = await _createEnv();
      final repo = ZhihuRepo(
        client: env.client,
        accounts: env.accounts,
        settings: env.settings,
        db: env.db,
        filter: env.filter,
      );

      await tester.pumpWidget(
        _wrapApp(
          settings: env.settings,
          db: env.db,
          filter: env.filter,
          accounts: env.accounts,
          repo: repo,
          home: const SettingsPage(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('字体与排版'), findsOneWidget);
      expect(
        find.text('标题 100% · 正文 100% · 评论 100% · 楼中楼 100%'),
        findsOneWidget,
      );

      // 滚动到底部找到「系统与关于」组末行的「捐赠与支持」。
      await tester.scrollUntilVisible(
        find.text('捐赠与支持'),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('系统与关于'), findsOneWidget);
      expect(find.text('捐赠与支持'), findsOneWidget);
      expect(find.text('赞赏码 · 自愿赠予，感谢支持'), findsOneWidget);

      await tester.tap(find.text('捐赠与支持'));
      await tester.pumpAndSettle();

      expect(find.text('赞赏码'), findsOneWidget);
      expect(find.text('微信扫一扫，感谢支持'), findsOneWidget);
      expect(find.text('赞赏完全出于自愿，属于对作者的无偿赠予，不换取任何服务或权益。'), findsOneWidget);

      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(find.text('赞赏码'), findsNothing);
    });
  });
}
