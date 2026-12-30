import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path_provider/path_provider.dart';

import '../core/html_ast.dart';
import '../core/segment_selection.dart';
import '../core/zhihu_editor.dart';
import '../core/zhihu_emojis.dart';
import '../core/zhihu_links.dart';
import 'account_store.dart';
import 'client.dart';
import 'filter_engine.dart';
import 'local_db.dart';
import 'login_service.dart';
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
      'question.relationship.is_following,question.topics,ip_info,'
      'segment_infos,allow_segment_interaction';

  static const _articleInclude =
      'content,voteup_count,comment_count,created,updated,voting,is_favorited,'
      'author.badge_v2,author.headline,author.is_following,author.follower_count,'
      'topics,ip_info,segment_infos,allow_segment_interaction';

  static const _questionInclude =
      'detail,excerpt,answer_count,follower_count,comment_count,created,updated_time,'
      'relationship.is_following,relationship.my_answer,topics,author.badge_v2';

  static const _memberInclude =
      'headline,description,cover_url,follower_count,following_count,answer_count,'
      'articles_count,pins_count,voteup_count,is_following,badge_v2,ip_info';

  /// 超过 32KB 的接口响应交由后台 Isolate 执行 `jsonDecode`，避免分页与长列表解析阻塞 UI 帧。
  static const _isolateDecodeThreshold = 32 * 1024;

  static Future<Object?> _decodeJsonOffMain(String text) {
    if (text.length <= _isolateDecodeThreshold) {
      return Future<Object?>.value(jsonDecode(text));
    }
    return Isolate.run(() => jsonDecode(text));
  }

  Future<Map<String, dynamic>> _decodeMapAsync(
    Response<String> resp,
    String op,
  ) async {
    final code = resp.statusCode ?? 500;
    final text = resp.data ?? '';
    Map<String, dynamic>? map;
    if (text.isNotEmpty) {
      try {
        final decoded = await _decodeJsonOffMain(text);
        if (decoded is Map<String, dynamic>) map = decoded;
      } on Object {
        // ignore
      }
    }
    if (code >= 400) {
      final err = map?['error'];
      final msg = err is Map ? err['message']?.toString() : null;
      final redirect = err is Map ? err['redirect']?.toString() : null;
      final errCode = err is Map
          ? int.tryParse(err['code']?.toString() ?? '')
          : null;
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
    final map = await _decodeMapAsync(resp, '获取个人资料');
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
    final map = await _decodeMapAsync(resp, '验证 Cookie');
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
      final sw = Stopwatch()..start();
      final results = await Future.wait([
        fetchRecommend(
          modeOverride: RecommendMode.web,
          guestOverride: useGuest,
        ).catchError((_) => const ZhihuPageResult<ZhihuFeedItem>(items: [])),
        fetchRecommend(
          modeOverride: RecommendMode.android,
        ).catchError((_) => const ZhihuPageResult<ZhihuFeedItem>(items: [])),
      ]);
      final web = results[0];
      final mobile = results[1];
      debugPrint(
        'BIFU_T fetchRecommend.mixed total=${sw.elapsedMilliseconds}ms '
        'web=${web.items.length} android=${mobile.items.length}',
      );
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
      final sw = Stopwatch()..start();
      final resp = await client.get(url, profile: ZhihuRequestProfile.mobile);
      final httpMs = sw.elapsedMilliseconds;
      final map = await _decodeMapAsync(resp, '加载移动端推荐');
      final rawList = (map['data'] as List?) ?? const [];
      final parsed = rawList
          .whereType<Map<String, dynamic>>()
          .map(parseMobileFeedCard)
          .whereType<ZhihuFeedItem>()
          .toList();
      final items = filter.filterFeeds(parsed);
      debugPrint(
        'BIFU_T fetchRecommend.android http=${httpMs}ms '
        'decode=${sw.elapsedMilliseconds - httpMs}ms '
        'bytes=${resp.data?.length ?? 0} status=${resp.statusCode} '
        'raw=${rawList.length} items=${items.length}',
      );
      final paging = (map['paging'] as Map<String, dynamic>?) ?? const {};
      return ZhihuPageResult(
        items: items,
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
    final sw = Stopwatch()..start();
    final resp = await client.get(url, profile: profile);
    final httpMs = sw.elapsedMilliseconds;
    final map = await _decodeMapAsync(resp, '加载首页推荐');
    final rawList = (map['data'] as List?) ?? const [];
    final parsed = rawList
        .whereType<Map<String, dynamic>>()
        .map(parseZhihuFeedObject)
        .whereType<ZhihuFeedItem>()
        .toList();
    final items = filter.filterFeeds(parsed);
    debugPrint(
      'BIFU_T fetchRecommend.web(${profile.name}) http=${httpMs}ms '
      'decode=${sw.elapsedMilliseconds - httpMs}ms '
      'bytes=${resp.data?.length ?? 0} status=${resp.statusCode} '
      'raw=${rawList.length} items=${items.length}',
    );
    final paging = (map['paging'] as Map<String, dynamic>?) ?? const {};
    return ZhihuPageResult(
      items: items,
      nextUrl: paging['next']?.toString(),
      isEnd: paging['is_end'] == true,
    );
  }

  /// 关注时间线：我关注的博主最近的动态（发布 / 赞同）。
  Future<ZhihuPageResult<ZhihuFeedItem>> fetchFollow({String? nextUrl}) async {
    final url =
        nextUrl ?? 'https://www.zhihu.com/api/v3/moments?limit=10&desktop=true';
    final resp = await client.get(url);
    final map = await _decodeMapAsync(resp, '加载关注动态');
    final rawList = (map['data'] as List?) ?? const [];
    final parsed = rawList
        .whereType<Map<String, dynamic>>()
        .map(parseZhihuFeedObject)
        .whereType<ZhihuFeedItem>()
        .toList();
    // 动态里也会夹着问题卡片，同样补齐关注数与回答数。
    final filled = await _fillQuestionCounts(parsed);
    final paging = (map['paging'] as Map<String, dynamic>?) ?? const {};
    return ZhihuPageResult(
      items: filter.filterFeeds(filled),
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
    final map = await _decodeMapAsync(resp, '加载 TA 的动态');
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
  Future<ZhihuPageResult<ZhihuFeedItem>> fetchFollowPins({
    String? nextUrl,
  }) async {
    final url = nextUrl ?? 'https://api.zhihu.com/moments_v3?feed_type=pin';
    final resp = await client.get(url, profile: ZhihuRequestProfile.mobile);
    final map = await _decodeMapAsync(resp, '加载关注的想法');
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
    final map = await _decodeMapAsync(resp, '加载关注的问题');
    final rawList = (map['data'] as List?) ?? const [];
    final parsed = rawList
        .whereType<Map<String, dynamic>>()
        .map(_parseFollowingQuestion)
        .whereType<ZhihuFeedItem>()
        .toList();
    // 这个列表接口有的版本只给标题，回答数与关注数要按 id 补一次详情。
    final filled = await _fillQuestionCounts(parsed);
    final paging = (map['paging'] as Map<String, dynamic>?) ?? const {};
    return ZhihuPageResult(
      items: filter.filterFeeds(filled),
      nextUrl: paging['next']?.toString(),
      isEnd: paging['is_end'] == true,
    );
  }

  /// 关注的问题列表的条目结构各版本不一：可能直接是 question，也可能包在
  /// `target` 或 `question` 字段里，甚至没有 `type`。三种都试一遍，别让整页空掉。
  ZhihuFeedItem? _parseFollowingQuestion(Map<String, dynamic> raw) {
    final direct = parseZhihuFeedObject(raw);
    if (direct != null && direct.type == ZhihuItemType.question) return direct;
    final question = raw['question'];
    if (question is Map<String, dynamic> && question['id'] != null) {
      final item = parseZhihuFeedObject({...question, 'type': 'question'});
      if (item != null) return item;
    }
    final target = raw['target'];
    if (target is Map<String, dynamic> && target['id'] != null) {
      final item = parseZhihuFeedObject({...target, 'type': 'question'});
      if (item != null) return item;
    }
    // 兜底：连 id 都得从 url 里抠（`.../questions/123`）。
    final url = (raw['url'] ?? raw['target_url'] ?? '').toString();
    final match = RegExp(r'/questions?/(\d+)').firstMatch(url);
    if (match != null) {
      final id = int.tryParse(match.group(1)!) ?? 0;
      if (id > 0) {
        return ZhihuFeedItem(
          stableKey: 'question:$id',
          type: ZhihuItemType.question,
          id: id,
          questionId: id,
          title: stripHtmlText((raw['title'] ?? '').toString()),
          excerpt: stripHtmlText((raw['excerpt'] ?? '').toString()),
          author: const ZhihuAuthor(name: ''),
          url: 'https://www.zhihu.com/question/$id',
        );
      }
    }
    return direct;
  }

  /// 缺计数的问题按 id 补一次详情；一次最多四条并发，避免把一页拉成二十个并发请求。
  Future<List<ZhihuFeedItem>> _fillQuestionCounts(
    List<ZhihuFeedItem> items,
  ) async {
    final missing = [
      for (final item in items)
        if (item.type == ZhihuItemType.question &&
            item.id > 0 &&
            item.voteupCount == 0 &&
            item.commentCount == 0)
          item,
    ];
    if (missing.isEmpty) return items;
    final counts = <int, ({int answers, int followers})>{};
    const batch = 4;
    for (var i = 0; i < missing.length; i += batch) {
      final chunk = missing.skip(i).take(batch).toList();
      await Future.wait([
        for (final item in chunk)
          _questionCounts(item.id).then((value) => counts[item.id] = value),
      ]);
    }
    return [
      for (final item in items)
        counts[item.id] == null
            ? item
            : item.copyWith(
                voteupCount: counts[item.id]!.answers,
                commentCount: counts[item.id]!.followers,
              ),
    ];
  }

  Future<({int answers, int followers})> _questionCounts(int id) async {
    // 三个入口都试：带 include 的详情最全，移动域偶尔比 web 稳。
    final urls = <String>[
      'https://www.zhihu.com/api/v4/questions/$id?include=answer_count,follower_count',
      'https://api.zhihu.com/questions/$id?include=answer_count,follower_count',
      'https://www.zhihu.com/api/v4/questions/$id',
    ];
    for (final url in urls) {
      try {
        final resp = await client.get(
          url,
          profile: url.contains('api.zhihu.com')
              ? ZhihuRequestProfile.mobile
              : ZhihuRequestProfile.web,
        );
        if ((resp.statusCode ?? 500) >= 400) continue;
        final map = await _decodeMapAsync(resp, '加载问题信息');
        final answers = jsonInt(
          map['answer_count'] ?? map['answerCount'] ?? map['count'],
        );
        final followers = jsonInt(
          map['follower_count'] ??
              map['followers_count'] ??
              map['followerCount'],
        );
        if (answers > 0 || followers > 0) {
          return (answers: answers, followers: followers);
        }
      } on Object {
        continue;
      }
    }
    return (answers: 0, followers: 0);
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
    final map = await _decodeMapAsync(resp, '加载关注的话题');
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
    final map = await _decodeMapAsync(resp, '加载热榜');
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
    final map = await _decodeMapAsync(resp, '加载知乎日报');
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
    final map = await _decodeMapAsync(resp, '加载日报正文');
    return ZhihuDailyStory.fromJson(map);
  }

  /// 回答详情。
  Future<ZhihuContentDetail> fetchAnswerDetail(int answerId) async {
    final url =
        'https://www.zhihu.com/api/v4/answers/$answerId?include=${Uri.encodeQueryComponent(_answerInclude)}';
    final resp = await client.get(url);
    final map = await _decodeMapAsync(resp, '加载回答');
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
      segmentInfos: _parseSegmentInfos(map),
      allowSegmentInteraction: _allowsSegmentInteraction(map),
    );
  }

  /// 专栏文章详情。
  Future<ZhihuContentDetail> fetchArticleDetail(int articleId) async {
    final url =
        'https://www.zhihu.com/api/v4/articles/$articleId?include=${Uri.encodeQueryComponent(_articleInclude)}';
    final resp = await client.get(url);
    final map = await _decodeMapAsync(resp, '加载文章');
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
      segmentInfos: _parseSegmentInfos(map),
      allowSegmentInteraction: _allowsSegmentInteraction(map),
    );
  }

  /// 正文划线数据；老接口不一定下发，缺失时按空列表处理。
  static List<ZhihuSegmentInfo> _parseSegmentInfos(Map<String, dynamic> map) {
    return parseSegmentInfos(map['segment_infos']);
  }

  /// `allow_segment_interaction` 可能是 0/1 或 bool，缺失时按允许处理，
  /// 由服务端做最终校验（老内容可能没有该字段）。
  static bool _allowsSegmentInteraction(Map<String, dynamic> map) {
    final raw = map['allow_segment_interaction'];
    if (raw == null) return true;
    return raw == true || raw == 1 || raw == '1' || raw == 'true';
  }

  static int _extractMyAnswerId(Map<String, dynamic> relationship) {
    final myAnswer = jsonMap(relationship['my_answer']);
    if (myAnswer.isEmpty || myAnswer['is_deleted'] == true) return 0;
    return jsonInt(myAnswer['answer_id'] ?? myAnswer['id']);
  }

  /// 问题详情。
  Future<ZhihuContentDetail> fetchQuestionDetail(int questionId) async {
    final url =
        'https://www.zhihu.com/api/v4/questions/$questionId?include=${Uri.encodeQueryComponent(_questionInclude)}';
    final resp = await client.get(url);
    final map = await _decodeMapAsync(resp, '加载问题详情');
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
      myAnswerId: _extractMyAnswerId(rel),
      shareUrl: 'https://www.zhihu.com/question/$questionId',
      topics: _parseTopicTuples(map['topics']),
    );
  }

  /// 查询当前登录用户在指定问题下是否已有未删除回答；无则返回 null。
  Future<int?> fetchMyAnswerId(int questionId) async {
    if (!accounts.isLoggedIn) return null;
    final url =
        'https://www.zhihu.com/api/v4/questions/$questionId'
        '?include=${Uri.encodeQueryComponent('relationship,relationship.my_answer')}';
    final resp = await client.get(url);
    if ((resp.statusCode ?? 500) >= 400) return null;
    final map = await _decodeMapAsync(resp, '查询已有回答');
    final id = _extractMyAnswerId(jsonMap(map['relationship']));
    return id > 0 ? id : null;
  }

  /// 拉取当前用户已有回答的可编辑 HTML 与目录开关设置。
  Future<({String contentHtml, bool tocEnabled})> fetchEditableAnswer(
    int answerId,
  ) async {
    final url =
        'https://www.zhihu.com/api/v4/answers/$answerId'
        '?include=${Uri.encodeQueryComponent('editable_content,content,settings.table_of_contents.enabled')}';
    final resp = await client.get(url);
    final map = await _decodeMapAsync(resp, '加载已有回答');
    final editable = (map['editable_content'] ?? '').toString();
    final content = editable.trim().isNotEmpty
        ? editable
        : (map['content'] ?? '').toString();
    final settingsMap = jsonMap(map['settings']);
    final tocMap = jsonMap(settingsMap['table_of_contents']);
    return (contentHtml: content, tocEnabled: tocMap['enabled'] == true);
  }

  /// 保存回答草稿（发回答前需先同步草稿，对齐知乎 Web 端与 Zhihu++ 协议）。
  Future<void> saveAnswerDraft({
    required int questionId,
    required String contentHtml,
    int? existingAnswerId,
    bool tocEnabled = false,
    String commentPermission = 'all',
    String reshipmentSettings = 'allowed',
  }) async {
    final xsrf = accounts.session.cookies['_xsrf'] ?? '';
    if (xsrf.isEmpty) {
      throw StateError('缺少 _xsrf 登录凭据，请先重新登录后再写入草稿');
    }
    final payload = buildAnswerDraftPayload(
      contentHtml: contentHtml,
      tocEnabled: tocEnabled,
      commentPermission: commentPermission,
      reshipmentSettings: reshipmentSettings,
    );
    final resp = await client.post(
      'https://www.zhihu.com/api/v4/questions/$questionId/draft',
      contentType: 'application/json',
      data: jsonEncode(payload),
      extraHeaders: {
        'Referer':
            'https://www.zhihu.com/question/$questionId/answer/${existingAnswerId ?? ''}',
        'x-xsrftoken': xsrf,
      },
    );
    await _decodeMapAsync(resp, '保存回答草稿');
  }

  /// 发布新回答或更新已有回答：先保存草稿再提交 `/api/v4/content/publish`，返回发布后的回答 ID。
  Future<int> publishAnswer({
    required int questionId,
    required String contentHtml,
    int? existingAnswerId,
    bool tocEnabled = false,
    String commentPermission = 'all',
    String reshipmentSettings = 'allowed',
  }) async {
    await saveAnswerDraft(
      questionId: questionId,
      contentHtml: contentHtml,
      existingAnswerId: existingAnswerId,
      tocEnabled: tocEnabled,
      commentPermission: commentPermission,
      reshipmentSettings: reshipmentSettings,
    );
    final xsrf = accounts.session.cookies['_xsrf'] ?? '';
    final payload = buildPublishAnswerPayload(
      questionId: questionId,
      contentHtml: contentHtml,
      existingAnswerId: existingAnswerId,
      tocEnabled: tocEnabled,
      commentPermission: commentPermission,
      reshipmentSettings: reshipmentSettings,
    );
    final resp = await client.post(
      'https://www.zhihu.com/api/v4/content/publish',
      contentType: 'application/json',
      data: jsonEncode(payload),
      extraHeaders: {
        'Referer': 'https://www.zhihu.com/question/$questionId',
        if (xsrf.isNotEmpty) 'x-xsrftoken': xsrf,
      },
    );
    final map = await _decodeMapAsync(resp, '发布回答');
    final message = (map['message'] ?? '').toString();
    final code = jsonInt(map['code']);
    if (message.isNotEmpty && message.toLowerCase() != 'success') {
      if (code == 103003) {
        throw StateError('已回答过该问题，创建回答失败');
      }
      throw StateError('发布失败：$message');
    }
    final data = jsonMap(map['data']);
    final publishedId =
        parsePublishAnswerId(data['result']) ??
        (existingAnswerId != null && existingAnswerId > 0
            ? existingAnswerId
            : null);
    if (publishedId == null || publishedId <= 0) {
      throw StateError('发布成功但未能解析回答 ID');
    }
    return publishedId;
  }

  /// 上传图片到知乎图床（供写回答插图使用）：申请凭证 → OSS PUT → 回报状态 → 轮询成图地址。
  Future<
    ({String url, int width, int height, bool? watermark, String? watermarkUrl})
  >
  uploadEditorImage({
    required Uint8List bytes,
    required String mimeType,
    String? fileName,
  }) async {
    final ext = _guessImageExt(mimeType, fileName);
    final dims = decodeImageDimensions(bytes);
    final imageHash = md5.convert(bytes).toString();

    final applyResp = await client.post(
      'https://api.zhihu.com/images',
      contentType: 'application/json',
      data: jsonEncode({'image_hash': imageHash, 'source': 'article'}),
    );
    final applyMap = await _decodeMapAsync(applyResp, '申请上传图片');
    final uploadFile = jsonMap(applyMap['upload_file']);
    final imageId = (uploadFile['image_id'] ?? '').toString();
    if (imageId.isEmpty) {
      throw StateError('知乎图床未返回有效的 image_id');
    }
    final state = jsonInt(uploadFile['state']);
    if (state == 2) {
      final token = jsonMap(applyMap['upload_token']);
      final accessId = (token['access_id'] ?? '').toString();
      final accessKey = (token['access_key'] ?? '').toString();
      final accessToken = (token['access_token'] ?? '').toString();
      if (accessId.isEmpty || accessKey.isEmpty || accessToken.isEmpty) {
        throw StateError('知乎图床缺少 OSS 上传凭证');
      }
      final rfcDate = formatRfc1123Gmt(DateTime.now().toUtc());
      final auth = buildZhihuOssPutAuth(
        accessId: accessId,
        accessKey: accessKey,
        securityToken: accessToken,
        mimeType: mimeType,
        rfc1123Date: rfcDate,
        imageHash: imageHash,
      );
      final putResp = await client.putRawBytes(
        'https://zhihu-pics-upload.zhimg.com/v2-$imageHash',
        bytes: bytes,
        contentType: mimeType,
        headers: {
          'x-oss-date': rfcDate,
          'x-oss-user-agent': zhihuOssUserAgent,
          'x-oss-security-token': accessToken,
          'Authorization': auth,
        },
      );
      if ((putResp.statusCode ?? 500) >= 400) {
        throw StateError('图片上传 OSS 失败（HTTP ${putResp.statusCode}）');
      }
      final notifyResp = await client.put(
        'https://api.zhihu.com/images/$imageId/uploading_status',
        contentType: 'application/json',
        data: '{"upload_result":"success"}',
      );
      if ((notifyResp.statusCode ?? 500) >= 400) {
        throw StateError('回报图片上传状态失败（HTTP ${notifyResp.statusCode}）');
      }
    }

    Map<String, dynamic> statusMap = const {};
    for (var attempt = 0; attempt < 10; attempt++) {
      final stResp = await client.get('https://api.zhihu.com/images/$imageId');
      statusMap = await _decodeMapAsync(stResp, '查询图片处理状态');
      if ((statusMap['status'] ?? '').toString() == 'success') break;
      await Future<void>.delayed(const Duration(seconds: 2));
    }

    final rawSrc =
        (statusMap['src'] ??
                statusMap['watermark_src'] ??
                statusMap['original_src'] ??
                'https://picx.zhimg.com/v2-$imageHash')
            .toString();
    final url = _appendImageExtIfMissing(rawSrc, ext);
    final rawWmSrc = statusMap['watermark_src']?.toString();
    final wmStr = (statusMap['watermark'] ?? '').toString().toLowerCase();
    final bool? wmFlag = switch (wmStr) {
      'watermark' || 'true' || '1' => true,
      'original' || 'false' || '0' => false,
      _ => null,
    };
    return (
      url: url,
      width: dims.width,
      height: dims.height,
      watermark: wmFlag,
      watermarkUrl: rawWmSrc == null || rawWmSrc.isEmpty
          ? null
          : _appendImageExtIfMissing(rawWmSrc, ext),
    );
  }

  static String _guessImageExt(String mimeType, String? fileName) {
    final lower = (fileName ?? '').toLowerCase();
    if (lower.endsWith('.png') || mimeType.contains('png')) return 'png';
    if (lower.endsWith('.gif') || mimeType.contains('gif')) return 'gif';
    if (lower.endsWith('.webp') || mimeType.contains('webp')) return 'webp';
    return 'jpg';
  }

  static String _appendImageExtIfMissing(String rawUrl, String ext) {
    final trimmed = rawUrl.trim();
    // 带 auth_key 签名的私有图床链接严禁改写路径，否则 CDN 验签必报 403。
    if (trimmed.contains('auth_key=') ||
        trimmed.contains('pic-private.zhihu.com')) {
      return trimmed;
    }
    final qIdx = trimmed.indexOf('?');
    final base = qIdx >= 0 ? trimmed.substring(0, qIdx) : trimmed;
    final query = qIdx >= 0 ? trimmed.substring(qIdx) : '';
    final lastSlash = base.lastIndexOf('/');
    final segment = lastSlash >= 0 ? base.substring(lastSlash + 1) : base;
    final withExt = segment.contains('.') ? base : '$base.$ext';
    return '$withExt$query';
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
    final map = await _decodeMapAsync(resp, '加载问题回答');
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
    final map = await _decodeMapAsync(resp, '加载想法');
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
      segmentInfos: _parseSegmentInfos(map),
      allowSegmentInteraction: _allowsSegmentInteraction(map),
    );
  }

  /// 一级评论列表（orderBy: score | ts）。
  Future<ZhihuPageResult<ZhihuComment>> fetchRootComments({
    required ZhihuItemType contentType,
    required int contentId,
    String orderBy = 'score',
    String? nextUrl,
    String? segmentId,
  }) async {
    final seg = switch (contentType) {
      ZhihuItemType.article => 'articles',
      ZhihuItemType.pin => 'pins',
      ZhihuItemType.question => 'questions',
      _ => 'answers',
    };
    final hasSegment = segmentId != null && segmentId.isNotEmpty;
    final url =
        nextUrl ??
        (hasSegment
            ? 'https://www.zhihu.com/api/v4/comment_v5/$seg/$contentId/segment/root_comment'
                  '?segment_id=${Uri.encodeQueryComponent(segmentId)}'
                  '&order_by=$orderBy&limit=20'
            : 'https://www.zhihu.com/api/v4/comment_v5/$seg/$contentId/root_comment?order_by=$orderBy&limit=20');
    final resp = await client.get(url);
    final map = await _decodeMapAsync(resp, '加载评论');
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

  /// 楼中楼子评论列表（orderBy: score | ts）。
  ///
  /// 线程模式下可传 [applyBlockFilter] 为 `false`，先保留被屏蔽节点以完成
  /// 「静默上提子回复」，再由树引擎剔除被屏蔽项。
  Future<ZhihuPageResult<ZhihuComment>> fetchChildComments({
    required String rootCommentId,
    String orderBy = 'score',
    String? nextUrl,
    bool applyBlockFilter = true,
  }) async {
    final normalizedOrder = orderBy == 'ts' ? 'ts' : 'score';
    final url =
        nextUrl ??
        'https://www.zhihu.com/api/v4/comment_v5/comment/$rootCommentId/child_comment?limit=20&order_by=$normalizedOrder';
    final resp = await client.get(url);
    final map = await _decodeMapAsync(resp, '加载子评论');
    final parsed = ((map['data'] as List?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(ZhihuComment.fromJson);
    final list = (applyBlockFilter
            ? parsed.where((c) => !filter.isCommentBlocked(c))
            : parsed)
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
    ZhihuSegmentTarget? segment,
  }) async {
    final seg = switch (contentType) {
      ZhihuItemType.article => 'articles',
      ZhihuItemType.pin => 'pins',
      ZhihuItemType.question => 'questions',
      _ => 'answers',
    };
    // 划线（段评）走独立的 segment/comment 写接口，且正文位置必须放进请求体，
    // 不能像普通评论一样只带 content。
    final url = segment == null
        ? 'https://www.zhihu.com/api/v4/comment_v5/$seg/$contentId/comment'
        : 'https://www.zhihu.com/api/v4/comment_v5/$seg/$contentId/segment/comment';
    final resp = await client.post(
      url,
      contentType: 'application/json',
      data: segment == null
          ? jsonEncode({
              'content': content,
              'comment_id': replyCommentId ?? '',
              'extra_params': '',
              'has_img': false,
              'selected_settings': const [],
              'sticker_type': null,
              'unfriendly_check': 'strict',
            })
          : jsonEncode({
              'content': '<p>${_escapeHtmlText(content)}</p>',
              if (replyCommentId != null && replyCommentId.isNotEmpty)
                'reply_comment_id': replyCommentId,
              'segment': {
                'content': segment.content,
                'position': {
                  'start': {
                    'offset': segment.startOffset,
                    'paragraph_id': segment.paragraphId,
                  },
                  'end': {
                    'offset': segment.endOffset,
                    'paragraph_id': segment.paragraphId,
                  },
                },
              },
            }),
    );
    final map = await _decodeMapAsync(resp, '发送评论');
    return ZhihuComment.fromJson(map);
  }

  static String _escapeHtmlText(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&#39;');

  /// 给正文里的一段划线点赞 / 取消点赞（知乎 `segment_reaction` 接口）。
  ///
  /// 新划线还没有 `seg_id`，点赞请求只带正文与位置，由服务端返回 `payload.segId`。
  Future<ZhihuSegmentMark> toggleSegmentReaction({
    required ZhihuItemType contentType,
    required int contentId,
    required ZhihuSegmentTarget target,
    required bool like,
  }) async {
    final seg = switch (contentType) {
      ZhihuItemType.article => 'articles',
      ZhihuItemType.pin => 'pins',
      ZhihuItemType.question => 'questions',
      _ => 'answers',
    };
    final url =
        'https://www.zhihu.com/api/v4/reaction/$seg/$contentId/segment_reaction';
    if (!like) {
      final resp = await client.request(
        'DELETE',
        url,
        contentType: 'application/json',
        data: jsonEncode({'seg_ids': target.segmentId}),
      );
      if ((resp.statusCode ?? 500) >= 400) {
        await _decodeMapAsync(resp, '取消划线点赞');
      }
      final remaining = target.segmentId
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      return ZhihuSegmentMark(
        startIndex: target.startOffset,
        endIndex: target.endOffset,
        segIds: remaining,
        isLike: false,
        likeCount: (target.likeCount - 1).clamp(0, 1 << 30),
        commentCount: target.commentCount,
      );
    }
    final resp = await client.post(
      url,
      contentType: 'application/json',
      data: jsonEncode({
        if (target.segmentId.isNotEmpty) 'seg_id': target.segmentId,
        'content': target.content,
        'position': {
          'start': {
            'paragraph_id': target.paragraphId,
            'offset': target.startOffset,
          },
          'end': {
            'paragraph_id': target.paragraphId,
            'offset': target.endOffset,
          },
        },
      }),
    );
    final map = await _decodeMapAsync(resp, '点赞划线');
    final payload = jsonMap(map['payload']);
    final rawIds = payload['segId'] ?? payload['seg_id'];
    final ids = <String>[];
    if (rawIds != null) {
      for (final id in rawIds.toString().split(',')) {
        final s = id.trim();
        if (s.isNotEmpty) ids.add(s);
      }
    }
    return ZhihuSegmentMark(
      startIndex: target.startOffset,
      endIndex: target.endOffset,
      segIds: ids.isEmpty ? target.segmentId.split(',').where((e) => e.isNotEmpty).toList() : ids,
      isLike: true,
      likeCount: target.likeCount + 1,
      commentCount: target.commentCount,
    );
  }

  /// 单条评论详情（用于通知跳楼定位评论本体及其所属一级评论）。
  Future<ZhihuComment> fetchCommentDetail(String commentId) async {
    final resp = await client.get(
      'https://www.zhihu.com/api/v4/comment_v5/comment/$commentId',
    );
    final map = await _decodeMapAsync(resp, '加载评论详情');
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
      await _decodeMapAsync(resp, like ? '点赞评论' : '取消点赞');
    }
  }

  /// 赞同 / 反对 / 取消赞同回答或文章。
  Future<void> voteContent({
    required ZhihuItemType type,
    required int id,
    required VoteState targetState,
  }) async {
    // 想法只有「赞 / 取消赞」两态，没有踩：接口是 actions/like 的 POST / DELETE。
    if (type == ZhihuItemType.pin) {
      await _votePin(id: id, up: targetState == VoteState.up);
      return;
    }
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

  /// 上次成功的想法点赞 body（`{"type":"up"}` / `{"action":"like"}`）。
  String? _pinLikeBody;

  /// 想法点赞：知乎的写接口是 `/pins/{id}/reactions`（`/like`、`/actions/like`、
  /// `/voters` 都是 HTML 404）。赞用 POST，取消用 DELETE；body 有两种写法，按顺序试。
  static const _pinReactionsUrl =
      'https://www.zhihu.com/api/v4/pins/{id}/reactions';
  static const _pinReactionsMobileUrl =
      'https://api.zhihu.com/pins/{id}/reactions';

  Future<void> _votePin({required int id, required bool up}) async {
    Object? lastError;
    final rememberBody = _pinLikeBody;
    final bodies = <String>[
      ?rememberBody,
      '{"type":"up"}',
      '{"action":"like"}',
      '{"type":"like"}',
    ];
    final templates = <({String template, bool mobile})>[
      (template: _pinReactionsUrl, mobile: false),
      (template: _pinReactionsMobileUrl, mobile: true),
    ];
    for (final entry in templates) {
      final url = entry.template.replaceFirst('{id}', '$id');
      final profile = entry.mobile
          ? ZhihuRequestProfile.mobile
          : ZhihuRequestProfile.web;
      if (up) {
        for (final body in bodies) {
          try {
            final resp = await client.post(
              url,
              profile: profile,
              contentType: 'application/json',
              data: body,
            );
            final code = resp.statusCode ?? 500;
            if (code < 400) {
              _pinLikeBody = body;
              return;
            }
            lastError = 'HTTP $code';
          } on Object catch (error) {
            lastError = error;
          }
        }
      } else {
        try {
          final resp = await client.delete(url, profile: profile);
          if ((resp.statusCode ?? 500) < 400) return;
          lastError = 'DELETE ${resp.statusCode}';
        } on Object catch (error) {
          lastError = error;
        }
        // 少数版本取消赞也走 POST，用 neutral 表示撤掉。
        try {
          final resp = await client.post(
            url,
            profile: profile,
            contentType: 'application/json',
            data: '{"type":"neutral"}',
          );
          if ((resp.statusCode ?? 500) < 400) return;
          lastError = 'neutral ${resp.statusCode}';
        } on Object catch (error) {
          lastError = error;
        }
      }
    }
    throw StateError('点赞失败（$lastError）');
  }

  /// 关注 / 取消关注问题。
  Future<void> toggleFollowQuestion(
    int questionId, {
    required bool follow,
  }) async {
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
    final map = await _decodeMapAsync(resp, '获取热搜');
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
    final map = await _decodeMapAsync(resp, '获取搜索联想');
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
    final map = await _decodeMapAsync(resp, '搜索');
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
    final map = await _decodeMapAsync(resp, '加载用户资料');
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
    final map = await _decodeMapAsync(resp, '加载用户创作');
    final typeFallback = switch (tab) {
      'articles' => 'article',
      'pins' => 'pin',
      _ => 'answer',
    };
    final list = ((map['data'] as List?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(
          (e) =>
              parseZhihuFeedObject({...e, 'type': e['type'] ?? typeFallback}),
        )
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
    final map = await _decodeMapAsync(resp, '加载收藏夹');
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
    final map = await _decodeMapAsync(resp, '加载收藏夹内容');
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
    // 收藏夹里的问题同样常常只带标题：缺数的按 id 补一次详情。
    final filled = await _fillQuestionCounts(list);
    final paging = (map['paging'] as Map<String, dynamic>?) ?? const {};
    return ZhihuPageResult(
      items: filled,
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
    final map = await _decodeMapAsync(resp, '创建收藏夹');
    return ZhihuCollection.fromJson(map);
  }

  /// 修改收藏夹信息（名称 / 简介 / 公开性），供收藏夹内容编辑页使用。
  Future<void> updateCollection({
    required String collectionId,
    String? title,
    String? description,
    bool? isPublic,
  }) async {
    final resp = await client.put(
      'https://www.zhihu.com/api/v4/collections/$collectionId',
      contentType: 'application/json',
      data: jsonEncode({
        if (title != null) 'title': title,
        if (description != null) 'description': description,
        if (isPublic != null) 'is_public': isPublic,
      }),
    );
    if ((resp.statusCode ?? 500) >= 400) {
      await _decodeMapAsync(resp, '保存收藏夹信息');
    }
  }

  /// 从收藏夹移除单条内容。
  ///
  /// 正式接口为 `PUT api.zhihu.com/collections/contents/{type}/{id}` +
  /// 表单 `remove_collections={collectionId}`；失败时回退 www 域同名路径。
  Future<void> removeFromCollection({
    required String collectionId,
    required ZhihuItemType contentType,
    required int contentId,
  }) async {
    if (collectionId.isEmpty || contentId <= 0) return;
    final typeStr = switch (contentType) {
      ZhihuItemType.article => 'article',
      ZhihuItemType.pin => 'pin',
      _ => 'answer',
    };
    final body = 'remove_collections=$collectionId';
    final resp = await client.put(
      'https://api.zhihu.com/collections/contents/$typeStr/$contentId',
      contentType: 'application/x-www-form-urlencoded',
      data: body,
    );
    if ((resp.statusCode ?? 500) < 400) return;
    final fallback = await client.put(
      'https://www.zhihu.com/api/v4/collections/contents/$typeStr/$contentId',
      contentType: 'application/x-www-form-urlencoded',
      data: body,
    );
    if ((fallback.statusCode ?? 500) < 400) return;
    final legacy = await client.delete(
      'https://www.zhihu.com/api/v4/collections/$collectionId/contents/$typeStr/$contentId',
    );
    if ((legacy.statusCode ?? 500) >= 400) {
      throw StateError('移除内容失败（HTTP ${legacy.statusCode}）');
    }
  }

  /// 解析知乎视频直链，按以下顺序兜底，任一命中即返回最高码率 mp4：
  /// 1. `/api/v4/video/play_info`（正文内嵌视频，需要来源内容 id）；
  /// 2. `/api/v4/videos/{id}`、`/api/v4/zvideos/{id}`（独立视频与视频回答）；
  /// 3. 视频页 HTML 内嵌的 playlist JSON（无内容上下文时的最后兜底）。
  Future<ZhihuVideoPlayInfo> fetchVideoPlayInfo({
    required String videoId,
    int contentId = 0,
    ZhihuItemType contentType = ZhihuItemType.answer,
    String title = '',
    String coverUrl = '',
  }) async {
    if (videoId.isEmpty) throw StateError('缺少视频 ID，无法播放');
    final typeStr = switch (contentType) {
      ZhihuItemType.article => 'article',
      ZhihuItemType.pin => 'pin',
      _ => 'answer',
    };

    ZhihuVideoPlayInfo? pick(Map<String, dynamic> map) {
      final info = ZhihuVideoPlayInfo.fromPlayInfo(
        map,
        fallbackTitle: title,
        fallbackCover: coverUrl,
      );
      return info.isEmpty ? null : info;
    }

    // 1. 正式的播放信息接口：必须带上来源内容 id，否则知乎返回 param_invalid。
    if (contentId > 0) {
      try {
        final resp = await client.post(
          'https://www.zhihu.com/api/v4/video/play_info?r=$videoId',
          contentType: 'application/json',
          extraHeaders: const {'x-app-za': 'OS=webplayer', 'x-referer': ''},
          data: jsonEncode({
            'content_id': '$contentId',
            'content_type_str': typeStr,
            'video_id': videoId,
            'scene_code': 'answer_detail_web',
            'is_only_video': true,
          }),
        );
        final info = pick(await _decodeMapAsync(resp, '解析视频地址'));
        if (info != null) return info;
      } on Object {
        // 继续走兜底链路
      }
    }

    // 2. 独立视频详情接口。
    for (final path in const ['videos', 'zvideos']) {
      try {
        final resp = await client.get(
          'https://www.zhihu.com/api/v4/$path/$videoId',
        );
        if ((resp.statusCode ?? 500) >= 400) continue;
        final decoded = await _decodeJsonOffMain(resp.data ?? '');
        if (decoded is Map<String, dynamic>) {
          final info = pick(decoded);
          if (info != null) return info;
        }
      } on Object {
        // 换下一个候选
      }
    }

    // 3. 视频页 HTML 里内嵌的 playlist JSON。
    for (final pageUrl in [
      'https://www.zhihu.com/video/$videoId',
      'https://www.zhihu.com/zvideo/$videoId',
    ]) {
      try {
        final resp = await client.get(pageUrl);
        final html = resp.data ?? '';
        final url = extractZhihuVideoUrlFromHtml(html);
        if (url.isNotEmpty) {
          return ZhihuVideoPlayInfo.singleUrl(
            url,
            title: title,
            coverUrl: coverUrl,
          );
        }
      } on Object {
        // 换下一个候选
      }
    }
    throw StateError('该视频暂无可播放的地址');
  }

  /// 视频流请求头：知乎 CDN 需要站内 Referer，登录态再补上 Cookie。
  Map<String, String> videoHeaders() {
    final headers = Map<String, String>.from(client.imageHeaders());
    final session = accounts.session;
    if (accounts.isLoggedIn && session.cookies.isNotEmpty) {
      headers['Cookie'] = toCookieHeader(session.cookies);
    }
    return headers;
  }

  /// 我赞同过的内容：回答 / 文章各一条列表。
  ///
  /// 正式接口是 `/api/v4/members/me/voted_answers` 与 `voted_articles`（只认登录态，
  /// 匿名请求返回 404，所以调用方要先判登录）。两条列表都拿不到时退到个人动态里筛
  /// 「赞同了…」，保证这类页面不会因为一个接口改版就彻底空掉。
  Future<ZhihuPageResult<ZhihuFeedItem>> fetchMyVoted({
    required String tab, // answers | articles
    String? nextUrl,
  }) async {
    if (!accounts.isLoggedIn) {
      throw StateError('登录后才能查看自己赞同过的内容');
    }
    final endpoint = tab == 'articles' ? 'voted_articles' : 'voted_answers';
    final include = tab == 'articles'
        ? 'data[*].content,voteup_count,comment_count,created,voting,excerpt'
        : 'data[*].content,voteup_count,comment_count,created_time,excerpt,'
              'question.title,relationship.voting';
    final url =
        nextUrl ??
        'https://www.zhihu.com/api/v4/members/me/$endpoint'
            '?limit=20&offset=0&include=${Uri.encodeQueryComponent(include)}';
    final ZhihuPageResult<ZhihuFeedItem> page;
    try {
      page = await _fetchVotedPage(url, tab);
    } on Object {
      return _fetchVotedFromActivities(tab);
    }
    // 接口通了但一条都没有，也当作空，不要再去拉动态。
    return page;
  }

  Future<ZhihuPageResult<ZhihuFeedItem>> _fetchVotedPage(
    String url,
    String tab,
  ) async {
    final resp = await client.get(url);
    final map = await _decodeMapAsync(resp, '加载点赞内容');
    final fallbackType = tab == 'articles' ? 'article' : 'answer';
    final list = ((map['data'] as List?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .map((e) => parseVotedEntry(e, fallbackType: fallbackType))
        .whereType<ZhihuFeedItem>()
        // 「我赞同的」天然都是赞同态：把关系标记补上，卡片按钮才不会显示成未点。
        .map(
          (e) => e.voteState == VoteState.neutral
              ? e.copyWith(voteState: VoteState.up)
              : e,
        )
        .toList();
    final paging = jsonMap(map['paging']);
    return ZhihuPageResult(
      items: filter.filterFeeds(list),
      nextUrl: paging['next']?.toString(),
      isEnd: paging['is_end'] == true,
      totals: jsonInt(paging['totals']),
    );
  }

  /// 兜底：从自己的动态时间线里挑出赞同动作。
  Future<ZhihuPageResult<ZhihuFeedItem>> _fetchVotedFromActivities(
    String tab,
  ) async {
    final me = await _selfToken();
    if (me.isEmpty) throw StateError('拿不到当前账号，暂时无法加载点赞内容');
    final page = await fetchMemberActivities(tokenOrId: me);
    final wanted = tab == 'articles'
        ? ZhihuItemType.article
        : ZhihuItemType.answer;
    final items = page.items
        .where((item) => item.type == wanted || item.voteState == VoteState.up)
        .map(
          (e) => e.voteState == VoteState.neutral
              ? e.copyWith(voteState: VoteState.up)
              : e,
        )
        .toList();
    return ZhihuPageResult(
      items: items,
      nextUrl: page.nextUrl,
      isEnd: page.isEnd,
    );
  }

  /// 我发出过的评论（含它所在的内容）。
  ///
  /// 知乎没有稳定公开的「我的评论」读接口：Web 的 `/api/v4/members/me/commented`
  /// 与 App 侧同名路由都返回 404。这里按可达性依次尝试几个候选路径，全都不通时
  /// 退到自己的动态时间线里筛「评论了…」。选中的那条会记在 [myCommentFeedSource]
  /// 里，同一个会话内不用每条都从头试。
  Future<ZhihuPageResult<MyCommentEntry>> fetchMyComments({
    String? nextUrl,
  }) async {
    if (!accounts.isLoggedIn) {
      throw StateError('登录后才能查看自己发过的评论');
    }
    if (nextUrl != null && _myCommentSourceUrl != null) {
      return _fetchMyCommentPage(
        nextUrl,
        fromActivity: _myCommentSourceIsActivity,
      );
    }
    final me = await _selfToken();
    final urls = <String>[
      for (final path in _myCommentCandidates)
        path.replaceFirst('{me}', me.isEmpty ? 'me' : me),
    ];
    Object? lastError;
    for (final url in urls) {
      try {
        return await _fetchMyCommentPage(url, fromActivity: false);
      } on Object catch (error) {
        lastError = error;
      }
    }
    try {
      final page = await _fetchMyCommentsFromActivities(me);
      _myCommentSourceUrl = '';
      _myCommentSourceIsActivity = true;
      return page;
    } on Object {
      throw lastError ?? StateError('评论列表暂时不可用');
    }
  }

  /// 依次尝试的几个「我的评论」候选路径；`{me}` 会替换成当前账号 token。
  static const _myCommentCandidates = <String>[
    'https://www.zhihu.com/api/v4/members/{me}/commented?limit=20&offset=0',
    'https://www.zhihu.com/api/v4/members/me/commented?limit=20&offset=0',
    'https://www.zhihu.com/api/v4/members/{me}/comments?limit=20&offset=0',
    'https://api.zhihu.com/members/{me}/commented?limit=20&offset=0',
  ];

  String? _myCommentSourceUrl;
  bool _myCommentSourceIsActivity = false;

  Future<ZhihuPageResult<MyCommentEntry>> _fetchMyCommentPage(
    String url, {
    required bool fromActivity,
  }) async {
    // api.zhihu.com 的翻页地址只认移动端请求头；www.zhihu.com 走 Web 签名。
    final mobile = fromActivity || url.contains('api.zhihu.com');
    final resp = await client.get(
      url,
      profile: mobile ? ZhihuRequestProfile.mobile : ZhihuRequestProfile.web,
    );
    final map = await _decodeMapAsync(resp, '加载我的评论');
    final paging = jsonMap(map['paging']);
    final next = paging['next']?.toString();
    _myCommentSourceUrl = next;
    final list = <MyCommentEntry>[];
    for (final raw
        in ((map['data'] as List?) ?? const [])
            .whereType<Map<String, dynamic>>()) {
      final entry = parseMyCommentEntry(raw);
      if (entry == null) continue;
      // 自己评论的不会因为屏蔽自己而消失；只挡掉被屏蔽用户的内容。
      list.add(entry);
    }
    return ZhihuPageResult(
      items: list,
      nextUrl: next,
      isEnd: paging['is_end'] == true,
    );
  }

  Future<ZhihuPageResult<MyCommentEntry>> _fetchMyCommentsFromActivities(
    String me,
  ) async {
    if (me.isEmpty) throw StateError('拿不到当前账号，暂时无法加载评论');
    final url =
        'https://www.zhihu.com/api/v4/members/$me/activities'
        '?limit=20&offset=0';
    final resp = await client.get(url);
    final map = await _decodeMapAsync(resp, '加载我的评论');
    final paging = jsonMap(map['paging']);
    final list = <MyCommentEntry>[];
    for (final raw
        in ((map['data'] as List?) ?? const [])
            .whereType<Map<String, dynamic>>()) {
      if (!isCommentActivity(raw) && parseMyCommentEntry(raw) == null) {
        continue;
      }
      final entry = parseMyCommentEntry(raw);
      if (entry != null) list.add(entry);
    }
    return ZhihuPageResult(
      items: list,
      nextUrl: paging['next']?.toString(),
      isEnd: paging['is_end'] == true,
    );
  }

  /// 当前登录账号的 tokenOrId：优先用资料里的，再退到 `/me`。
  Future<String> _selfToken() async {
    final profile = accounts.session.profile;
    final fromSession = profile == null
        ? ''
        : (profile.urlToken.trim().isNotEmpty
              ? profile.urlToken.trim()
              : profile.id.trim());
    if (fromSession.isNotEmpty) return fromSession;
    try {
      final fetched = await fetchSelfProfile();
      return fetched.urlToken.trim().isNotEmpty
          ? fetched.urlToken.trim()
          : fetched.id.trim();
    } on Object {
      return '';
    }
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
    final map = await _decodeMapAsync(resp, '加载在线历史');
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
    final map = await _decodeMapAsync(resp, '加载话题');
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
    final map = await _decodeMapAsync(resp, '加载话题内容');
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
    final map = await _decodeMapAsync(resp, '加载通知');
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
        content['url']?.toString() ?? '',
        targetSource['target_link']?.toString() ?? '',
        targetSource['url']?.toString() ?? '',
        head['target_link']?.toString() ?? '',
        target['url']?.toString() ?? '',
      ]
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .where((s) => !s.contains('api.zhihu.com/notifications/'))
          .toList();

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
      final decoded = await _decodeJsonOffMain(raw);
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
