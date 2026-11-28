import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';

import '../core/html_ast.dart';
import '../core/zhihu_emojis.dart';
import '../core/zhihu_links.dart';
import 'account_store.dart';
import 'client.dart';
import 'filter_engine.dart';
import 'local_db.dart';
import 'models.dart';
import 'settings.dart';

/// 当知乎接口返回 403 风控（需在网页完成网络环境验证）时抛出。
class ZhihuRiskControlException implements Exception {
  const ZhihuRiskControlException(this.message, this.redirectUrl);

  final String message;
  final String redirectUrl;

  @override
  String toString() => message;
}

/// 知乎业务仓储层：封装信息流、热榜、日报、回答/文章/问题/想法详情、评论、互动、搜索、个人主页、收藏、历史与通知。
class ZhihuRepo {
  ZhihuRepo({
    required this.client,
    required this.accounts,
    required this.settings,
    required this.db,
    required this.filter,
  });

  final ZhihuHttpClient client;
  final AccountStore accounts;
  final BifuSettings settings;
  final LocalDb db;
  final FilterEngine filter;

  static const _answerInclude =
      'content,voteup_count,comment_count,thanks_count,created_time,updated_time,'
      'relationship.voting,relationship.is_thanked,relationship.is_favorited,'
      'author.badge_v2,author.headline,author.is_following,author.follower_count,'
      'question.title,question.detail,question.answer_count,question.follower_count,'
      'question.relationship.is_following,question.topics,ip_info';

  static const _articleInclude =
      'content,voteup_count,comment_count,created,updated,voting,is_favorited,'
      'author.badge_v2,author.headline,author.is_following,author.follower_count,'
      'topics,ip_info';

  static const _questionInclude =
      'detail,excerpt,answer_count,follower_count,comment_count,created,updated_time,'
      'relationship.is_following,topics,author.badge_v2';

  static const _memberInclude =
      'headline,description,cover_url,follower_count,following_count,answer_count,'
      'articles_count,pins_count,voteup_count,is_following,badge_v2,ip_info';

  Map<String, dynamic> _decodeMap(Response<String> resp, String op) {
    final code = resp.statusCode ?? 500;
    final text = resp.data ?? '';
    Map<String, dynamic>? map;
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map<String, dynamic>) map = decoded;
    } on Object {
      // ignore
    }
    if (code >= 400) {
      final err = map?['error'];
      final msg = err is Map ? err['message']?.toString() : null;
      final redirect = err is Map ? err['redirect']?.toString() : null;
      final errCode = err is Map ? int.tryParse(err['code']?.toString() ?? '') : null;
      if (code == 403 &&
          ((redirect != null && redirect.isNotEmpty) ||
              errCode == 40362 ||
              (msg ?? '').contains('网络环境存在异常') ||
              (msg ?? '').contains('验证'))) {
        throw ZhihuRiskControlException(
          msg ?? '知乎触发安全验证，请先完成验证后继续',
          (redirect != null && redirect.isNotEmpty)
              ? redirect
              : 'https://www.zhihu.com/account/risk_control/',
        );
      }
      throw StateError(msg ?? '$op失败（HTTP $code）');
    }
    if (map == null) throw StateError('$op返回格式异常');
    return map;
  }

  /// 获取当前登录用户资料，并回写到 AccountStore。
  Future<ZhihuAccountProfile> fetchSelfProfile() async {
    final resp = await client.get('https://www.zhihu.com/api/v4/me');
    final map = _decodeMap(resp, '获取个人资料');
    final profile = ZhihuAccountProfile.fromJson(map);
    if (profile.id.isNotEmpty) {
      await accounts.updateProfile(profile);
    }
    return profile;
  }

  /// 验证一组 Cookie 是否有效并返回资料。
  Future<ZhihuAccountProfile> verifyCookies(Map<String, String> cookies) async {
    final tempStore = AccountStore.open;
    // 用当前 Dio 临时附带待校验 Cookie 调用 /api/v4/me
    final resp = await client.get(
      'https://www.zhihu.com/api/v4/me',
      profile: ZhihuRequestProfile.guestWeb,
      extraHeaders: {
        'Cookie': cookies.entries.map((e) => '${e.key}=${e.value}').join('; '),
      },
    );
    final _ = tempStore;
    final map = _decodeMap(resp, '验证 Cookie');
    final profile = ZhihuAccountProfile.fromJson(map);
    if (profile.id.isEmpty) {
      throw StateError('Cookie 无效或已过期，未能识别用户身份');
    }
    return profile;
  }

  /// 首页推荐流（支持 Web / Android / 混合 + 登录态/游客态切换）。
  Future<ZhihuPageResult<ZhihuFeedItem>> fetchRecommend({
    String? nextUrl,
    RecommendMode? modeOverride,
    bool? guestOverride,
  }) async {
    final mode = modeOverride ?? settings.recommendMode;
    final useGuest = guestOverride ?? settings.guestRecommend;

    if (mode == RecommendMode.mixed && nextUrl == null) {
      final results = await Future.wait([
        fetchRecommend(modeOverride: RecommendMode.web, guestOverride: useGuest)
            .catchError((_) => const ZhihuPageResult<ZhihuFeedItem>(items: [])),
        fetchRecommend(modeOverride: RecommendMode.android)
            .catchError((_) => const ZhihuPageResult<ZhihuFeedItem>(items: [])),
      ]);
      final web = results[0];
      final mobile = results[1];
      final merged = <ZhihuFeedItem>[];
      final seen = <String>{};
      final maxLen = web.items.length > mobile.items.length
          ? web.items.length
          : mobile.items.length;
      for (var i = 0; i < maxLen; i++) {
        if (i < web.items.length && seen.add(web.items[i].stableKey)) {
          merged.add(web.items[i]);
        }
        if (i < mobile.items.length && seen.add(mobile.items[i].stableKey)) {
          merged.add(mobile.items[i]);
        }
      }
      return ZhihuPageResult(
        items: merged,
        nextUrl: web.nextUrl ?? mobile.nextUrl,
        isEnd: web.isEnd && mobile.isEnd,
      );
    }

    if (mode == RecommendMode.android) {
      final url = nextUrl ?? 'https://api.zhihu.com/topstory/recommend';
      final resp = await client.get(url, profile: ZhihuRequestProfile.mobile);
      final map = _decodeMap(resp, '加载移动端推荐');
      final rawList = (map['data'] as List?) ?? const [];
      final parsed = rawList
          .whereType<Map<String, dynamic>>()
          .map(parseMobileFeedCard)
          .whereType<ZhihuFeedItem>()
          .toList();
      final paging = (map['paging'] as Map<String, dynamic>?) ?? const {};
      return ZhihuPageResult(
        items: filter.filterFeeds(parsed),
        nextUrl: paging['next']?.toString(),
        isEnd: paging['is_end'] == true,
      );
    }

    final url =
        nextUrl ??
        'https://www.zhihu.com/api/v3/feed/topstory/recommend?desktop=true&limit=10';
    final profile = useGuest
        ? ZhihuRequestProfile.guestWeb
        : ZhihuRequestProfile.web;
    final resp = await client.get(url, profile: profile);
    final map = _decodeMap(resp, '加载首页推荐');
    final rawList = (map['data'] as List?) ?? const [];
    final parsed = rawList
        .whereType<Map<String, dynamic>>()
        .map(parseZhihuFeedObject)
        .whereType<ZhihuFeedItem>()
        .toList();
    final paging = (map['paging'] as Map<String, dynamic>?) ?? const {};
    return ZhihuPageResult(
      items: filter.filterFeeds(parsed),
      nextUrl: paging['next']?.toString(),
      isEnd: paging['is_end'] == true,
    );
  }

  /// 关注时间线：我关注的博主最近的动态（发布 / 赞同）。
  Future<ZhihuPageResult<ZhihuFeedItem>> fetchFollow({String? nextUrl}) async {
    final url =
        nextUrl ??
        'https://www.zhihu.com/api/v3/moments?limit=10&desktop=true';
    final resp = await client.get(url);
    final map = _decodeMap(resp, '加载关注动态');
    final rawList = (map['data'] as List?) ?? const [];
    final parsed = rawList
        .whereType<Map<String, dynamic>>()
        .map(parseZhihuFeedObject)
        .whereType<ZhihuFeedItem>()
        .toList();
    final paging = (map['paging'] as Map<String, dynamic>?) ?? const {};
    return ZhihuPageResult(
      items: filter.filterFeeds(parsed),
      nextUrl: paging['next']?.toString(),
      isEnd: paging['is_end'] == true,
    );
  }

  /// 单个博主的内容时间线（回答 / 文章 / 想法 / 赞同，按时间倒序）。
  Future<ZhihuPageResult<ZhihuFeedItem>> fetchMemberActivities({
    required String tokenOrId,
    String? nextUrl,
  }) async {
    final url =
        nextUrl ??
        'https://www.zhihu.com/api/v3/moments/$tokenOrId/activities?limit=10&desktop=true';
    final resp = await client.get(url);
    final map = _decodeMap(resp, '加载 TA 的动态');
    final rawList = (map['data'] as List?) ?? const [];
    final parsed = rawList
        .whereType<Map<String, dynamic>>()
        .map(parseZhihuFeedObject)
        .whereType<ZhihuFeedItem>()
        .toList();
    final paging = (map['paging'] as Map<String, dynamic>?) ?? const {};
    return ZhihuPageResult(
      items: filter.filterFeeds(parsed),
      nextUrl: paging['next']?.toString(),
      isEnd: paging['is_end'] == true,
    );
  }

  /// 关注的想法：我关注的人最近发布 / 转发的想法（移动端 moments_v3 的 pin 流）。
  Future<ZhihuPageResult<ZhihuFeedItem>> fetchFollowPins({String? nextUrl}) async {
    final url = nextUrl ?? 'https://api.zhihu.com/moments_v3?feed_type=pin';
    final resp = await client.get(url, profile: ZhihuRequestProfile.mobile);
    final map = _decodeMap(resp, '加载关注的想法');
    final rawList = (map['data'] as List?) ?? const [];
    final parsed = rawList
        .whereType<Map<String, dynamic>>()
        .map(parsePinCard)
        .whereType<ZhihuFeedItem>()
        .toList();
    final paging = (map['paging'] as Map<String, dynamic>?) ?? const {};
    return ZhihuPageResult(
      items: filter.filterFeeds(parsed),
      nextUrl: paging['next']?.toString(),
      isEnd: paging['is_end'] == true,
    );
  }

  /// 关注的问题。
  Future<ZhihuPageResult<ZhihuFeedItem>> fetchFollowingQuestions({
    required String tokenOrId,
    String? nextUrl,
  }) async {
    final url =
        nextUrl ??
        'https://www.zhihu.com/api/v4/members/$tokenOrId/following-questions?offset=0&limit=20';
    final resp = await client.get(url);
    final map = _decodeMap(resp, '加载关注的问题');
    final rawList = (map['data'] as List?) ?? const [];
    final parsed = rawList
        .whereType<Map<String, dynamic>>()
        .map(parseZhihuFeedObject)
        .whereType<ZhihuFeedItem>()
        .toList();
    final paging = (map['paging'] as Map<String, dynamic>?) ?? const {};
    return ZhihuPageResult(
      items: filter.filterFeeds(parsed),
      nextUrl: paging['next']?.toString(),
      isEnd: paging['is_end'] == true,
    );
  }

  /// 关注的话题。
  Future<ZhihuPageResult<ZhihuTopicDetail>> fetchFollowingTopics({
    required String tokenOrId,
    String? nextUrl,
  }) async {
    final url =
        nextUrl ??
        'https://www.zhihu.com/api/v4/members/$tokenOrId/following-topic-contributions?offset=0&limit=20';
    final resp = await client.get(url);
    final map = _decodeMap(resp, '加载关注的话题');
    final rawList = (map['data'] as List?) ?? const [];
    final parsed = rawList
        .whereType<Map<String, dynamic>>()
        .map(parseTopicContribution)
        .whereType<ZhihuTopicDetail>()
        .toList();
    final paging = (map['paging'] as Map<String, dynamic>?) ?? const {};
    return ZhihuPageResult(
      items: parsed,
      nextUrl: paging['next']?.toString(),
      isEnd: paging['is_end'] == true,
    );
  }

  /// 知乎热榜（使用 mobile=true 对齐原版 HotListViewModel.kt）。
  Future<List<ZhihuFeedItem>> fetchHotList() async {
    final resp = await client.get(
      'https://www.zhihu.com/api/v3/feed/topstory/hot-lists/total?limit=50&mobile=true',
    );
    final map = _decodeMap(resp, '加载热榜');
    final rawList = (map['data'] as List?) ?? const [];
    final items = <ZhihuFeedItem>[];
    var rank = 1;
    for (final raw in rawList.whereType<Map<String, dynamic>>()) {
      final parsed = parseZhihuFeedObject(raw, rank: rank);
      if (parsed != null) {
        items.add(parsed);
        rank++;
      }
    }
    return filter.filterFeeds(items);
  }

  /// 知乎日报最新一期 / 往期（与 ZhihuDailyClient.kt 对齐，支持主备域名回退）。
  Future<({String date, List<ZhihuDailyStory> stories})> fetchDaily({
    String? beforeDate,
  }) async {
    final suffix = beforeDate == null ? '/latest' : '/before/$beforeDate';
    Response<String> resp;
    try {
      resp = await client.get(
        'https://news-at.zhihu.com/api/4/stories$suffix',
        profile: ZhihuRequestProfile.guestWeb,
      );
      if ((resp.statusCode ?? 500) >= 400) {
        resp = await client.get(
          'https://daily.zhihu.com/api/4/stories$suffix',
          profile: ZhihuRequestProfile.guestWeb,
        );
      }
    } on Object {
      resp = await client.get(
        'https://daily.zhihu.com/api/4/stories$suffix',
        profile: ZhihuRequestProfile.guestWeb,
      );
    }
    final map = _decodeMap(resp, '加载知乎日报');
    final stories = ((map['stories'] as List?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(ZhihuDailyStory.fromJson)
        .toList();
    return (date: (map['date'] ?? '').toString(), stories: stories);
  }

  Future<ZhihuDailyStory> fetchDailyStoryDetail(int id) async {
    final resp = await client.get(
      'https://daily.zhihu.com/api/7/story/$id',
      profile: ZhihuRequestProfile.guestWeb,
    );
    final map = _decodeMap(resp, '加载日报正文');
    return ZhihuDailyStory.fromJson(map);
  }

  /// 回答详情。
  Future<ZhihuContentDetail> fetchAnswerDetail(int answerId) async {
    final url =
        'https://www.zhihu.com/api/v4/answers/$answerId?include=${Uri.encodeQueryComponent(_answerInclude)}';
    final resp = await client.get(url);
    final map = _decodeMap(resp, '加载回答');
    final question = jsonMap(map['question']);
    final rel = jsonMap(map['relationship']);
    final qRel = jsonMap(question['relationship']);
    final voting = jsonInt(rel['voting']);
    final topics = _parseTopicTuples(question['topics']);
    final qid = jsonInt(question['id']);

    return ZhihuContentDetail(
      type: ZhihuItemType.answer,
      id: answerId,
      questionId: qid,
      title: stripHtmlText((question['title'] ?? '').toString()),
      questionDetailHtml: (question['detail'] ?? '').toString(),
      contentHtml: (map['content'] ?? '').toString(),
      excerpt: stripHtmlText((map['excerpt'] ?? '').toString()),
      author: ZhihuAuthor.fromJson(jsonMap(map['author'])),
      voteupCount: jsonInt(map['voteup_count']),
      commentCount: jsonInt(map['comment_count']),
      thanksCount: jsonInt(map['thanks_count']),
      answerCount: jsonInt(question['answer_count']),
      followerCount: jsonInt(question['follower_count']),
      createdTime: jsonInt(map['created_time']),
      updatedTime: jsonInt(map['updated_time']),
      voteState: voting == 1
          ? VoteState.up
          : voting == -1
          ? VoteState.down
          : VoteState.neutral,
      isFavorited: rel['is_favorited'] == true,
      isThanked: rel['is_thanked'] == true,
      isFollowingQuestion: qRel['is_following'] == true,
      ipInfo: (map['ip_info'] ?? '').toString(),
      shareUrl: 'https://www.zhihu.com/question/$qid/answer/$answerId',
      topics: topics,
    );
  }

  /// 专栏文章详情。
  Future<ZhihuContentDetail> fetchArticleDetail(int articleId) async {
    final url =
        'https://www.zhihu.com/api/v4/articles/$articleId?include=${Uri.encodeQueryComponent(_articleInclude)}';
    final resp = await client.get(url);
    final map = _decodeMap(resp, '加载文章');
    final voting = jsonInt(map['voting']);
    return ZhihuContentDetail(
      type: ZhihuItemType.article,
      id: articleId,
      title: stripHtmlText((map['title'] ?? '').toString()),
      contentHtml: (map['content'] ?? '').toString(),
      excerpt: stripHtmlText((map['excerpt'] ?? '').toString()),
      author: ZhihuAuthor.fromJson(jsonMap(map['author'])),
      voteupCount: jsonInt(map['voteup_count']),
      commentCount: jsonInt(map['comment_count']),
      createdTime: jsonInt(map['created']),
      updatedTime: jsonInt(map['updated']),
      voteState: voting == 1
          ? VoteState.up
          : voting == -1
          ? VoteState.down
          : VoteState.neutral,
      isFavorited: map['is_favorited'] == true,
      ipInfo: (map['ip_info'] ?? '').toString(),
      shareUrl: 'https://zhuanlan.zhihu.com/p/$articleId',
      topics: _parseTopicTuples(map['topics']),
    );
  }

  /// 问题详情。
  Future<ZhihuContentDetail> fetchQuestionDetail(int questionId) async {
    final url =
        'https://www.zhihu.com/api/v4/questions/$questionId?include=${Uri.encodeQueryComponent(_questionInclude)}';
    final resp = await client.get(url);
    final map = _decodeMap(resp, '加载问题详情');
    final rel = jsonMap(map['relationship']);
    return ZhihuContentDetail(
      type: ZhihuItemType.question,
      id: questionId,
      questionId: questionId,
      title: stripHtmlText((map['title'] ?? '').toString()),
      questionDetailHtml: (map['detail'] ?? '').toString(),
      excerpt: stripHtmlText((map['excerpt'] ?? '').toString()),
      author: ZhihuAuthor.fromJson(jsonMap(map['author'])),
      answerCount: jsonInt(map['answer_count']),
      followerCount: jsonInt(map['follower_count']),
      commentCount: jsonInt(map['comment_count']),
      createdTime: jsonInt(map['created']),
      updatedTime: jsonInt(map['updated_time']),
      isFollowingQuestion: rel['is_following'] == true,
      shareUrl: 'https://www.zhihu.com/question/$questionId',
      topics: _parseTopicTuples(map['topics']),
    );
  }

  /// 问题下的回答列表（支持默认排序与按时间排序）。
  Future<ZhihuPageResult<ZhihuFeedItem>> fetchQuestionAnswers(
    int questionId, {
    String? nextUrl,
    String sortBy = 'default',
  }) async {
    final url =
        nextUrl ??
        'https://www.zhihu.com/api/v4/questions/$questionId/answers?limit=15&offset=0&sort_by=$sortBy&include=${Uri.encodeQueryComponent('content,excerpt,voteup_count,comment_count,created_time,updated_time,author.badge_v2,author.headline')}';
    final resp = await client.get(url);
    final map = _decodeMap(resp, '加载问题回答');
    final list = ((map['data'] as List?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .map((e) => parseZhihuFeedObject({...e, 'type': 'answer'}))
        .whereType<ZhihuFeedItem>()
        .toList();
    final paging = jsonMap(map['paging']);
    return ZhihuPageResult(
      items: filter.filterFeeds(list),
      nextUrl: paging['next']?.toString(),
      isEnd: paging['is_end'] == true,
      totals: jsonInt(paging['totals']),
    );
  }

  /// 想法（Pin）详情。
  Future<ZhihuContentDetail> fetchPinDetail(int pinId) async {
    final resp = await client.get('https://www.zhihu.com/api/v4/pins/$pinId');
    final map = _decodeMap(resp, '加载想法');
    final images = <String>[];
    final contentList = map['content'];
    final htmlBuf = StringBuffer();
    if (contentList is List) {
      for (final block in contentList.whereType<Map>()) {
        final bType = (block['type'] ?? '').toString();
        if (bType == 'text') {
          htmlBuf.writeln('<p>${block['content'] ?? ''}</p>');
        } else if (bType == 'image') {
          final imgUrl = (block['url'] ?? '').toString();
          if (imgUrl.isNotEmpty) images.add(imgUrl);
        } else if (bType == 'quote') {
          // 想法引用回答 / 文章 / 想法：url 是原文地址，content 是引用片段。
          final cite = (block['url'] ?? '').toString().trim();
          final text = (block['content'] ?? '').toString();
          if (text.isNotEmpty) {
            htmlBuf.writeln('<blockquote cite="$cite">$text</blockquote>');
          }
        } else if (bType == 'link') {
          final linkUrl = (block['url'] ?? '').toString().trim();
          final linkTitle = (block['title'] ?? '').toString().trim();
          if (linkUrl.isNotEmpty) {
            htmlBuf.writeln(
              '<a class="link-card" href="$linkUrl" data-text="$linkTitle"></a>',
            );
          }
        }
      }
    }
    final contentHtml = (map['content_html'] ?? '').toString().isNotEmpty
        ? (map['content_html'] ?? '').toString()
        : htmlBuf.toString();
    return ZhihuContentDetail(
      type: ZhihuItemType.pin,
      id: pinId,
      title: stripHtmlText((map['excerpt_title'] ?? '想法').toString()),
      contentHtml: contentHtml,
      author: ZhihuAuthor.fromJson(jsonMap(map['author'])),
      voteupCount: jsonInt(map['like_count']),
      commentCount: jsonInt(map['comment_count']),
      createdTime: jsonInt(map['created']),
      voteState: map['is_liked'] == true ? VoteState.up : VoteState.neutral,
      images: images,
      shareUrl: 'https://www.zhihu.com/pin/$pinId',
    );
  }

  /// 一级评论列表（orderBy: score | ts）。
  Future<ZhihuPageResult<ZhihuComment>> fetchRootComments({
    required ZhihuItemType contentType,
    required int contentId,
    String orderBy = 'score',
    String? nextUrl,
  }) async {
    final seg = switch (contentType) {
      ZhihuItemType.article => 'articles',
      ZhihuItemType.pin => 'pins',
      ZhihuItemType.question => 'questions',
      _ => 'answers',
    };
    final url =
        nextUrl ??
        'https://www.zhihu.com/api/v4/comment_v5/$seg/$contentId/root_comment?order_by=$orderBy&limit=20';
    final resp = await client.get(url);
    final map = _decodeMap(resp, '加载评论');
    final list = ((map['data'] as List?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(ZhihuComment.fromJson)
        .where((c) => !filter.isCommentBlocked(c))
        .toList();
    final paging = jsonMap(map['paging']);
    final counts = jsonMap(map['counts']);
    return ZhihuPageResult(
      items: list,
      nextUrl: paging['next']?.toString(),
      isEnd: paging['is_end'] == true,
      totals: jsonInt(counts['total_counts'], fallback: list.length),
    );
  }

  /// 楼中楼子评论列表。
  Future<ZhihuPageResult<ZhihuComment>> fetchChildComments({
    required String rootCommentId,
    String? nextUrl,
  }) async {
    final url =
        nextUrl ??
        'https://www.zhihu.com/api/v4/comment_v5/comment/$rootCommentId/child_comment?limit=20';
    final resp = await client.get(url);
    final map = _decodeMap(resp, '加载子评论');
    final list = ((map['data'] as List?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(ZhihuComment.fromJson)
        .where((c) => !filter.isCommentBlocked(c))
        .toList();
    final paging = (map['paging'] as Map<String, dynamic>?) ?? const {};
    return ZhihuPageResult(
      items: list,
      nextUrl: paging['next']?.toString(),
      isEnd: paging['is_end'] == true,
    );
  }

  /// 发表评论或回复。
  Future<ZhihuComment> postComment({
    required ZhihuItemType contentType,
    required int contentId,
    required String content,
    String? replyCommentId,
  }) async {
    final seg = switch (contentType) {
      ZhihuItemType.article => 'articles',
      ZhihuItemType.pin => 'pins',
      ZhihuItemType.question => 'questions',
      _ => 'answers',
    };
    final resp = await client.post(
      'https://www.zhihu.com/api/v4/comment_v5/$seg/$contentId/comment',
      contentType: 'application/json',
      data: jsonEncode({
        'content': content,
        'comment_id': replyCommentId ?? '',
        'extra_params': '',
        'has_img': false,
        'selected_settings': const [],
        'sticker_type': null,
        'unfriendly_check': 'strict',
      }),
    );
    final map = _decodeMap(resp, '发送评论');
    return ZhihuComment.fromJson(map);
  }

  /// 单条评论详情（用于通知跳楼定位评论本体及其所属一级评论）。
  Future<ZhihuComment> fetchCommentDetail(String commentId) async {
    final resp = await client.get(
      'https://www.zhihu.com/api/v4/comment_v5/comment/$commentId',
    );
    final map = _decodeMap(resp, '加载评论详情');
    return ZhihuComment.fromJson(map);
  }

  /// 解析通知中的锚点评论：若目标是楼中楼子评论，顺带解析其所属的一级主评论。
  Future<({ZhihuComment target, ZhihuComment root})> resolveCommentAnchor(
    String commentId,
  ) async {
    final target = await fetchCommentDetail(commentId);
    if (!target.isChildComment) {
      return (target: target, root: target);
    }
    final root = await fetchCommentDetail(target.replyRootCommentId);
    return (target: target, root: root);
  }

  /// 点赞 / 取消点赞评论（知乎 Web 端正式接口为 `/api/v4/comments/{id}/like`）。
  Future<void> toggleCommentLike(String commentId, {required bool like}) async {
    final url = 'https://www.zhihu.com/api/v4/comments/$commentId/like';
    final resp = like ? await client.post(url) : await client.delete(url);
    if ((resp.statusCode ?? 500) >= 400) {
      _decodeMap(resp, like ? '点赞评论' : '取消点赞');
    }
  }

  /// 赞同 / 反对 / 取消赞同回答或文章。
  Future<void> voteContent({
    required ZhihuItemType type,
    required int id,
    required VoteState targetState,
  }) async {
    final seg = type == ZhihuItemType.article ? 'articles' : 'answers';
    final typeStr = switch (targetState) {
      VoteState.up => 'up',
      VoteState.down => 'down',
      VoteState.neutral => 'neutral',
    };
    final resp = await client.post(
      'https://www.zhihu.com/api/v4/$seg/$id/voters',
      contentType: 'application/json',
      data: jsonEncode({'type': typeStr}),
    );
    if ((resp.statusCode ?? 500) >= 400) {
      throw StateError('投票操作失败（HTTP ${resp.statusCode}）');
    }
  }

  /// 关注 / 取消关注问题。
  Future<void> toggleFollowQuestion(int questionId, {required bool follow}) async {
    final url = 'https://www.zhihu.com/api/v4/questions/$questionId/followers';
    final resp = follow ? await client.post(url) : await client.delete(url);
    if ((resp.statusCode ?? 500) >= 400) {
      throw StateError('关注问题操作失败（HTTP ${resp.statusCode}）');
    }
  }

  /// 关注 / 取消关注用户。
  Future<void> toggleFollowUser(String urlToken, {required bool follow}) async {
    final url = 'https://www.zhihu.com/api/v4/members/$urlToken/followers';
    final resp = follow ? await client.post(url) : await client.delete(url);
    if ((resp.statusCode ?? 500) >= 400) {
      throw StateError('关注用户操作失败（HTTP ${resp.statusCode}）');
    }
  }

  /// 搜索热词。
  Future<List<ZhihuHotSearchWord>> fetchHotSearch() async {
    final resp = await client.get(
      'https://www.zhihu.com/api/v4/search/top_search',
    );
    final map = _decodeMap(resp, '获取热搜');
    final words = ((map['top_search']?['words'] as List?) ?? const [])
        .whereType<Map>()
        .map(
          (w) => ZhihuHotSearchWord(
            query: (w['query'] ?? '').toString(),
            displayQuery: (w['display_query'] ?? w['query'] ?? '').toString(),
            badge: (w['icon_type'] ?? '').toString(),
          ),
        )
        .where((w) => w.query.isNotEmpty)
        .toList();
    return words;
  }

  /// 搜索联想词。
  Future<List<String>> fetchSearchSuggest(String query) async {
    if (query.trim().isEmpty) return const [];
    final resp = await client.get(
      'https://www.zhihu.com/api/v4/search/suggest?q=${Uri.encodeQueryComponent(query.trim())}',
    );
    final map = _decodeMap(resp, '获取搜索联想');
    return ((map['suggest'] as List?) ?? const [])
        .whereType<Map>()
        .map((m) => (m['query'] ?? '').toString())
        .where((s) => s.isNotEmpty)
        .toList();
  }

  /// 全局搜索（支持类型、排序、时间范围、站内指定用户创作）。
  Future<ZhihuPageResult<ZhihuFeedItem>> search({
    required String query,
    String type = 'general',
    String sort = '',
    String timeZone = '',
    String restrictedMemberHashId = '',
    String? nextUrl,
  }) async {
    final url =
        nextUrl ??
        'https://www.zhihu.com/api/v4/search_v3?gk_version=gz-gaokao&t=$type'
            '&q=${Uri.encodeQueryComponent(query)}&correction=1&offset=0&limit=20'
            '${sort.isNotEmpty ? '&sort=$sort' : ''}'
            '${timeZone.isNotEmpty ? '&time_zone=$timeZone' : ''}'
            '${restrictedMemberHashId.isNotEmpty ? '&restricted_scene=member&restricted_field=member_hash_id&restricted_value=$restrictedMemberHashId' : ''}';
    final resp = await client.get(url);
    final map = _decodeMap(resp, '搜索');
    final list = ((map['data'] as List?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(parseZhihuFeedObject)
        .whereType<ZhihuFeedItem>()
        .toList();
    final paging = (map['paging'] as Map<String, dynamic>?) ?? const {};
    return ZhihuPageResult(
      items: filter.filterFeeds(list),
      nextUrl: paging['next']?.toString(),
      isEnd: paging['is_end'] == true,
    );
  }

  /// 用户主页资料。
  Future<ZhihuAuthor> fetchUserProfile(String tokenOrId) async {
    final url =
        'https://www.zhihu.com/api/v4/members/$tokenOrId?include=${Uri.encodeQueryComponent(_memberInclude)}';
    final resp = await client.get(url);
    final map = _decodeMap(resp, '加载用户资料');
    return ZhihuAuthor.fromJson(map);
  }

  /// 用户创作列表（answers / articles / pins）。
  Future<ZhihuPageResult<ZhihuFeedItem>> fetchUserCreations({
    required String tokenOrId,
    required String tab, // answers | articles | pins
    String? nextUrl,
  }) async {
    final url =
        nextUrl ??
        'https://www.zhihu.com/api/v4/members/$tokenOrId/$tab?offset=0&limit=15&sort_by=created';
    final resp = await client.get(url);
    final map = _decodeMap(resp, '加载用户创作');
    final typeFallback = switch (tab) {
      'articles' => 'article',
      'pins' => 'pin',
      _ => 'answer',
    };
    final list = ((map['data'] as List?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .map((e) => parseZhihuFeedObject({...e, 'type': e['type'] ?? typeFallback}))
        .whereType<ZhihuFeedItem>()
        .toList();
    final paging = (map['paging'] as Map<String, dynamic>?) ?? const {};
    return ZhihuPageResult(
      items: list,
      nextUrl: paging['next']?.toString(),
      isEnd: paging['is_end'] == true,
    );
  }

  /// 用户收藏夹列表。
  Future<ZhihuPageResult<ZhihuCollection>> fetchUserCollections(
    String tokenOrId, {
    String? nextUrl,
  }) async {
    final url =
        nextUrl ??
        'https://www.zhihu.com/api/v4/people/$tokenOrId/collections?offset=0&limit=20&include=data%5B*%5D.item_count,follower_count,is_public,description';
    final resp = await client.get(url);
    final map = _decodeMap(resp, '加载收藏夹');
    final list = ((map['data'] as List?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(ZhihuCollection.fromJson)
        .toList();
    final paging = (map['paging'] as Map<String, dynamic>?) ?? const {};
    return ZhihuPageResult(
      items: list,
      nextUrl: paging['next']?.toString(),
      isEnd: paging['is_end'] == true,
    );
  }

  /// 收藏夹内容。
  Future<ZhihuPageResult<ZhihuFeedItem>> fetchCollectionItems(
    String collectionId, {
    String? nextUrl,
  }) async {
    final url =
        nextUrl ??
        'https://www.zhihu.com/api/v4/collections/$collectionId/items?offset=0&limit=20';
    final resp = await client.get(url);
    final map = _decodeMap(resp, '加载收藏夹内容');
    final list = ((map['data'] as List?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .map((e) {
          final content = e['content'];
          if (content is Map<String, dynamic>) {
            return parseZhihuFeedObject(content);
          }
          return parseZhihuFeedObject(e);
        })
        .whereType<ZhihuFeedItem>()
        .toList();
    final paging = (map['paging'] as Map<String, dynamic>?) ?? const {};
    return ZhihuPageResult(
      items: list,
      nextUrl: paging['next']?.toString(),
      isEnd: paging['is_end'] == true,
    );
  }

  /// 添加内容到收藏夹。
  Future<void> addToCollection({
    required String collectionId,
    required ZhihuItemType contentType,
    required int contentId,
  }) async {
    final typeStr = contentType == ZhihuItemType.article ? 'article' : 'answer';
    final resp = await client.post(
      'https://www.zhihu.com/api/v4/collections/$collectionId/contents',
      contentType: 'application/x-www-form-urlencoded',
      data: 'content_id=$contentId&content_type=$typeStr',
    );
    if ((resp.statusCode ?? 500) >= 400) {
      throw StateError('收藏失败（HTTP ${resp.statusCode}）');
    }
  }

  /// 新建收藏夹。
  Future<ZhihuCollection> createCollection({
    required String title,
    String description = '',
    bool isPublic = false,
  }) async {
    final resp = await client.post(
      'https://www.zhihu.com/api/v4/collections',
      contentType: 'application/json',
      data: jsonEncode({
        'title': title,
        'description': description,
        'is_public': isPublic,
      }),
    );
    final map = _decodeMap(resp, '创建收藏夹');
    return ZhihuCollection.fromJson(map);
  }

  /// 在线浏览历史（对齐原版 OnlineHistoryViewModel.kt：api.zhihu.com/unify-consumption/read_history）。
  Future<ZhihuPageResult<ZhihuFeedItem>> fetchOnlineHistory({
    String? nextUrl,
  }) async {
    final url =
        nextUrl ??
        'https://api.zhihu.com/unify-consumption/read_history?offset=0&limit=20';
    final resp = await client.get(
      url.replaceFirst('http://', 'https://'),
      profile: ZhihuRequestProfile.mobile,
    );
    final map = _decodeMap(resp, '加载在线历史');
    final localList = await db.getLocalHistory(limit: 200);
    final localAvatarByKey = <String, String>{
      for (final e in localList)
        if (e.authorAvatar.isNotEmpty) e.contentKey: e.authorAvatar,
    };

    final rawList = (map['data'] as List?) ?? const [];
    final items = <ZhihuFeedItem>[];
    for (final raw in rawList.whereType<Map<String, dynamic>>()) {
      final data = jsonMap(raw['data']);
      final header = jsonMap(data['header']);
      final content = jsonMap(data['content']);
      final action = jsonMap(data['action']);
      final extra = jsonMap(data['extra']);
      final title = stripHtmlText((header['title'] ?? '').toString());
      final actionUrl = (action['url'] ?? '').toString();
      if (title.isEmpty && actionUrl.isEmpty) continue;

      final resolved = resolveZhihuLink(actionUrl);
      var type = ZhihuItemType.answer;
      var id = jsonInt(extra['content_token']);
      var qid = jsonInt(extra['question_token']);
      if (resolved is ZhihuAnswerTarget) {
        type = ZhihuItemType.answer;
        id = resolved.answerId;
        if (resolved.questionId > 0) qid = resolved.questionId;
      } else if (resolved is ZhihuArticleTarget) {
        type = ZhihuItemType.article;
        id = resolved.articleId;
      } else if (resolved is ZhihuQuestionTarget) {
        type = ZhihuItemType.question;
        id = resolved.questionId;
        qid = resolved.questionId;
      } else if (resolved is ZhihuPinTarget) {
        type = ZhihuItemType.pin;
        id = resolved.pinId;
      } else if (resolved is ZhihuPersonTarget) {
        type = ZhihuItemType.question;
        id = 0;
      } else {
        final ct = (extra['content_type'] ?? '').toString().toLowerCase();
        if (ct == 'article') type = ZhihuItemType.article;
        if (ct == 'question') type = ZhihuItemType.question;
        if (ct == 'pin') type = ZhihuItemType.pin;
        if (ct == 'people' || ct == 'member') {
          type = ZhihuItemType.question;
          id = 0;
        }
      }
      final key = '${type.name}:$id';
      final cachedAvatar = localAvatarByKey[key] ?? '';
      final cover = (content['cover_image'] ?? '').toString();
      final headerIcon = (header['icon'] ?? '').toString();
      items.add(
        ZhihuFeedItem(
          stableKey: 'online:$key:${items.length}',
          type: type,
          id: id,
          questionId: qid,
          title: title,
          excerpt: stripHtmlText((content['summary'] ?? '').toString()),
          author: ZhihuAuthor(
            name: (content['author_name'] ?? '').toString(),
            avatarUrl: cachedAvatar.isNotEmpty ? cachedAvatar : headerIcon,
          ),
          thumbnailUrl: cover,
          updatedTime: jsonInt(extra['read_time']),
          url: actionUrl,
        ),
      );
    }
    final paging = jsonMap(map['paging']);
    return ZhihuPageResult(
      items: items,
      nextUrl: paging['next']?.toString(),
      isEnd: paging['is_end'] == true,
    );
  }

  /// 话题详情与精华流。
  Future<ZhihuTopicDetail> fetchTopicDetail(String topicId) async {
    final resp = await client.get(
      'https://www.zhihu.com/api/v4/topics/$topicId',
    );
    final map = _decodeMap(resp, '加载话题');
    return ZhihuTopicDetail(
      id: (map['id'] ?? topicId).toString(),
      name: (map['name'] ?? '').toString(),
      introduction: stripHtmlText((map['introduction'] ?? '').toString()),
      avatarUrl: (map['avatar_url'] ?? '').toString(),
      followersCount: jsonInt(map['followers_count']),
      questionsCount: jsonInt(map['questions_count']),
      isFollowing: map['is_following'] == true,
    );
  }

  Future<ZhihuPageResult<ZhihuFeedItem>> fetchTopicFeeds(
    String topicId, {
    String? nextUrl,
  }) async {
    final url =
        nextUrl ??
        'https://www.zhihu.com/api/v4/topics/$topicId/feeds/essence?limit=15&offset=0';
    final resp = await client.get(url);
    final map = _decodeMap(resp, '加载话题内容');
    final list = ((map['data'] as List?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(parseZhihuFeedObject)
        .whereType<ZhihuFeedItem>()
        .toList();
    final paging = (map['paging'] as Map<String, dynamic>?) ?? const {};
    return ZhihuPageResult(
      items: filter.filterFeeds(list),
      nextUrl: paging['next']?.toString(),
      isEnd: paging['is_end'] == true,
    );
  }

  /// 通知中心列表（对齐原版 NotificationViewModel.kt 移动端协议：
  /// entry == 'message' 走 /notifications/v3/message/v3；
  /// 分类 comment / like / favlist_me / follow 走 /notifications/v3/timeline/entry/{entry}）。
  Future<ZhihuPageResult<ZhihuNotificationItem>> fetchNotifications({
    String entry = 'message',
    String? nextUrl,
  }) async {
    final rawUrl =
        nextUrl ??
        (entry == 'message'
            ? 'https://api.zhihu.com/notifications/v3/message/v3?limit=20'
            : 'https://api.zhihu.com/notifications/v3/timeline/entry/$entry?limit=20');
    final url = rawUrl.replaceFirst('http://', 'https://');
    final resp = await client.get(url, profile: ZhihuRequestProfile.mobile);
    final map = _decodeMap(resp, '加载通知');
    final rawList = (map['data'] as List?) ?? const [];
    final list = <ZhihuNotificationItem>[];
    for (final n in rawList.whereType<Map<String, dynamic>>()) {
      if ((n['type'] ?? '').toString() == 'empty') continue;
      final content = jsonMap(n['content']);
      final head = jsonMap(n['head']);
      final author = jsonMap(head['author']);
      final targetSource = jsonMap(n['target_source']);
      final target = jsonMap(n['target']);

      var avatar = (head['avatar_url'] ?? '').toString();
      if (avatar.isEmpty) avatar = (author['avatar_url'] ?? '').toString();
      if (avatar.isEmpty &&
          head['avatar_urls'] is List &&
          (head['avatar_urls'] as List).isNotEmpty) {
        final first = (head['avatar_urls'] as List).first;
        if (first is String) {
          avatar = first;
        } else if (first is Map) {
          avatar = (first['url'] ?? '').toString();
        }
      }
      if (avatar.isEmpty) avatar = (target['avatar_url'] ?? '').toString();

      final actorName = (author['name'] ?? '').toString();
      final rawTitle = [
        content['title']?.toString() ?? '',
        n['detail_title']?.toString() ?? '',
        actorName,
      ].firstWhere((s) => s.trim().isNotEmpty, orElse: () => '知乎通知');

      final rawBody = [
        content['text']?.toString() ?? '',
        content['sub_text']?.toString() ?? '',
        content['abstract_text']?.toString() ?? '',
        content['sub_title']?.toString() ?? '',
      ].firstWhere((s) => s.trim().isNotEmpty, orElse: () => '');

      final sourceText = [
        targetSource['text']?.toString() ?? '',
        targetSource['sub_text']?.toString() ?? '',
        target['title']?.toString() ?? '',
      ].firstWhere((s) => s.trim().isNotEmpty, orElse: () => '');

      final linkCandidates = <String>[
        content['target_link']?.toString() ?? '',
        content['sub_target_link']?.toString() ?? '',
        targetSource['target_link']?.toString() ?? '',
        head['target_link']?.toString() ?? '',
        target['url']?.toString() ?? '',
      ].map((s) => s.trim()).where((s) => s.isNotEmpty).toList();

      String pickBestNotificationLink() {
        String? firstNonPerson;
        String? firstResolvable;
        for (final link in linkCandidates) {
          final resolved = resolveZhihuLink(link);
          if (resolved is ZhihuCommentTarget) return link;
          if (resolved != null) {
            firstResolvable ??= link;
            if (resolved is! ZhihuPersonTarget) {
              firstNonPerson ??= link;
            }
          }
        }
        return firstNonPerson ??
            firstResolvable ??
            (linkCandidates.isNotEmpty ? linkCandidates.first : '');
      }

      final targetLink = pickBestNotificationLink();

      list.add(
        ZhihuNotificationItem(
          id: (n['unique_id'] ?? n['id'] ?? '${list.length}').toString(),
          title: stripHtmlText(rawTitle),
          body: stripHtmlText(rawBody),
          sourceText: stripHtmlText(sourceText),
          createdTime: jsonInt(n['created'] ?? n['create_time']),
          createdStr: (n['created_str'] ?? '').toString(),
          isRead: n['is_read'] != false,
          unreadCount: jsonInt(n['unread_count']),
          targetUrl: targetLink,
          actorAvatar: avatar,
          actorName: actorName,
        ),
      );
    }
    final paging = jsonMap(map['paging']);
    return ZhihuPageResult(
      items: list,
      nextUrl: paging['next']?.toString(),
      isEnd: paging['is_end'] == true,
    );
  }

  /// 将指定通知分类标记为全部已读。
  Future<void> markNotificationCategoryRead(String entry) async {
    if (entry == 'message') return;
    final resp = await client.post(
      'https://api.zhihu.com/notifications/v3/timeline/entry/$entry/actions/readall',
      profile: ZhihuRequestProfile.mobile,
    );
    if ((resp.statusCode ?? 500) >= 400) {
      throw StateError('标记已读失败（HTTP ${resp.statusCode}）');
    }
  }

  /// 静默增量同步知乎官方贴纸组（内置 56 个随时可用，此处补充可能新增的官方表情）。
  Future<int> syncOfficialEmojis() async {
    final cache = ZhihuEmojiCache.instance;
    if (!cache.markSyncAttempted()) return 0;
    try {
      final dir = await getApplicationDocumentsDirectory();
      await cache.loadLocalCache(dir);
      final resp = await client.get(
        'https://www.zhihu.com/api/v4/sticker-groups/1114161698310770688',
      );
      if ((resp.statusCode ?? 500) != 200) return 0;
      final raw = resp.data;
      if (raw == null || raw.isEmpty) return 0;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return 0;
      return await cache.ingestStickerGroupJson(
        Map<String, dynamic>.from(decoded),
        dir,
      );
    } on Object {
      return 0;
    }
  }

  /// 记录本地打开历史与已读状态（含作者头像）。
  Future<void> recordVisit({
    required ZhihuItemType type,
    required int id,
    int questionId = 0,
    required String title,
    String authorName = '',
    String authorAvatar = '',
    String excerpt = '',
  }) async {
    final key = '${type.name}:$id';
    await filter.markRead(key);
    await db.addLocalHistory(
      BifuHistoryEntry(
        contentKey: key,
        type: type.name,
        contentId: id,
        questionId: questionId,
        title: title,
        authorName: authorName,
        authorAvatar: authorAvatar,
        excerpt: excerpt,
        visitedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  List<({String id, String name})> _parseTopicTuples(Object? raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map(
          (m) => (
            id: (m['id'] ?? '').toString(),
            name: (m['name'] ?? '').toString(),
          ),
        )
        .where((t) => t.id.isNotEmpty && t.name.isNotEmpty)
        .toList();
  }
}
