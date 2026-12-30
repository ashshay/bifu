import '../core/html_ast.dart';
import '../core/zhihu_emojis.dart';
import '../core/zhihu_links.dart';

/// `member` 为搜索结果里的用户条目（不是可投票的内容）。
enum ZhihuItemType {
  answer,
  article,
  question,
  pin,
  member,
  hot,
  daily,
  video,
  ad,
}

enum VoteState { neutral, up, down }

class ZhihuAuthor {
  const ZhihuAuthor({
    this.id = '',
    this.name = '匿名用户',
    this.urlToken = '',
    this.avatarUrl = '',
    this.headline = '',
    this.badgeText = '',
    this.isFollowing = false,
    this.followerCount = 0,
    this.followingCount = 0,
    this.answerCount = 0,
    this.articlesCount = 0,
    this.pinsCount = 0,
    this.voteupCount = 0,
    this.coverUrl = '',
    this.ipInfo = '',
  });

  final String id;
  final String name;
  final String urlToken;
  final String avatarUrl;
  final String headline;
  final String badgeText;
  final bool isFollowing;
  final int followerCount;
  final int followingCount;
  final int answerCount;
  final int articlesCount;
  final int pinsCount;
  final int voteupCount;
  final String coverUrl;
  final String ipInfo;

  String get tokenOrId => urlToken.isNotEmpty ? urlToken : id;

  /// 判断两位作者是否为同一知乎用户（匿名用户或空 ID 不按昵称误判）。
  bool isSameUser(ZhihuAuthor other) {
    final aId = id.trim();
    final bId = other.id.trim();
    if (aId.isNotEmpty && aId != '0' && bId.isNotEmpty && bId != '0') {
      return aId == bId;
    }
    final aToken = urlToken.trim();
    final bToken = other.urlToken.trim();
    if (aToken.isNotEmpty && bToken.isNotEmpty) {
      return aToken == bToken;
    }
    return false;
  }

  ZhihuAuthor copyWith({bool? isFollowing, int? followerCount}) {
    return ZhihuAuthor(
      id: id,
      name: name,
      urlToken: urlToken,
      avatarUrl: avatarUrl,
      headline: headline,
      badgeText: badgeText,
      isFollowing: isFollowing ?? this.isFollowing,
      followerCount: followerCount ?? this.followerCount,
      followingCount: followingCount,
      answerCount: answerCount,
      articlesCount: articlesCount,
      pinsCount: pinsCount,
      voteupCount: voteupCount,
      coverUrl: coverUrl,
      ipInfo: ipInfo,
    );
  }

  factory ZhihuAuthor.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const ZhihuAuthor();
    var badge = '';
    final badgeV2 = json['badge_v2'];
    if (badgeV2 is Map<String, dynamic>) {
      badge = (badgeV2['title'] ?? badgeV2['merged_badges']?.toString() ?? '')
          .toString();
      if (badge.startsWith('[')) {
        final merged = badgeV2['merged_badges'];
        if (merged is List && merged.isNotEmpty && merged.first is Map) {
          badge = ((merged.first as Map)['description'] ?? '').toString();
        } else {
          badge = '';
        }
      }
    }
    return ZhihuAuthor(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '知乎用户').toString(),
      urlToken: (json['url_token'] ?? '').toString(),
      avatarUrl: (json['avatar_url_template'] ?? json['avatar_url'] ?? '')
          .toString()
          .replaceAll('{size}', 'xl'),
      headline: stripHtmlText((json['headline'] ?? '').toString()),
      badgeText: badge,
      isFollowing: json['is_following'] == true,
      followerCount: _asInt(json['follower_count']),
      followingCount: _asInt(json['following_count']),
      answerCount: _asInt(json['answer_count']),
      articlesCount: _asInt(json['articles_count']),
      pinsCount: _asInt(json['pins_count']),
      voteupCount: _asInt(json['voteup_count']),
      coverUrl: (json['cover_url'] ?? '').toString(),
      ipInfo: (json['ip_info'] ?? '').toString(),
    );
  }
}

class ZhihuFeedItem {
  const ZhihuFeedItem({
    required this.stableKey,
    required this.type,
    required this.id,
    this.questionId = 0,
    required this.title,
    this.excerpt = '',
    this.htmlContent = '',
    this.author = const ZhihuAuthor(),
    this.voteupCount = 0,
    this.commentCount = 0,
    this.createdTime = 0,
    this.updatedTime = 0,
    this.thumbnailUrl = '',
    this.actionText = '',
    this.isPaid = false,
    this.isAd = false,
    this.topicIds = const [],
    this.hotMetrics = '',
    this.rank = 0,
    this.url = '',
    this.voteState = VoteState.neutral,
  });

  final String stableKey;
  final ZhihuItemType type;
  final int id;
  final int questionId;
  final String title;
  final String excerpt;
  final String htmlContent;
  final ZhihuAuthor author;
  final int voteupCount;
  final int commentCount;
  final int createdTime;
  final int updatedTime;
  final String thumbnailUrl;
  final String actionText;
  final bool isPaid;
  final bool isAd;
  final List<String> topicIds;
  final String hotMetrics;
  final int rank;
  final String url;
  final VoteState voteState;

  ZhihuFeedItem copyWith({
    VoteState? voteState,
    int? voteupCount,
    int? commentCount,
    ZhihuAuthor? author,
  }) {
    return ZhihuFeedItem(
      stableKey: stableKey,
      type: type,
      id: id,
      questionId: questionId,
      title: title,
      excerpt: excerpt,
      htmlContent: htmlContent,
      author: author ?? this.author,
      voteupCount: voteupCount ?? this.voteupCount,
      commentCount: commentCount ?? this.commentCount,
      createdTime: createdTime,
      updatedTime: updatedTime,
      thumbnailUrl: thumbnailUrl,
      actionText: actionText,
      isPaid: isPaid,
      isAd: isAd,
      topicIds: topicIds,
      hotMetrics: hotMetrics,
      rank: rank,
      url: url,
      voteState: voteState ?? this.voteState,
    );
  }
}

class ZhihuPageResult<T> {
  const ZhihuPageResult({
    required this.items,
    this.nextUrl,
    this.isEnd = false,
    this.totals = 0,
  });

  final List<T> items;
  final String? nextUrl;
  final bool isEnd;
  final int totals;
}

/// 知乎「划线评论」：正文段落上的一段高亮划线（服务端 `segment_infos[].marks[]`）。
class ZhihuSegmentMark {
  const ZhihuSegmentMark({
    required this.startIndex,
    required this.endIndex,
    this.segIds = const [],
    this.isLike = false,
    this.isSpan = false,
    this.likeCount = 0,
    this.commentCount = 0,
    this.myCommentCount = 0,
  });

  final int startIndex;
  final int endIndex;
  final List<String> segIds;
  final bool isLike;
  final bool isSpan;
  final int likeCount;
  final int commentCount;
  final int myCommentCount;

  String get segmentId => segIds.join(',');

  factory ZhihuSegmentMark.fromJson(Map<String, dynamic> json) {
    final info = jsonMap(json['seg_info'] ?? json['segInfo']);
    final rawIds = info['seg_ids'] ?? info['segIds'] ?? json['seg_ids'];
    final ids = <String>[];
    if (rawIds is List) {
      for (final id in rawIds) {
        final s = id?.toString().trim() ?? '';
        if (s.isNotEmpty) ids.add(s);
      }
    } else if (rawIds != null) {
      for (final id in rawIds.toString().split(',')) {
        final s = id.trim();
        if (s.isNotEmpty) ids.add(s);
      }
    }
    return ZhihuSegmentMark(
      startIndex: jsonInt(json['start_index'] ?? json['startIndex']),
      endIndex: jsonInt(json['end_index'] ?? json['endIndex']),
      segIds: ids,
      isLike: _jsonBool(info['is_like'] ?? info['isLike']),
      isSpan: _jsonBool(info['is_span'] ?? info['isSpan']),
      likeCount: jsonInt(info['like_count'] ?? info['likeCount']),
      commentCount: jsonInt(info['comment_count'] ?? info['commentCount']),
      myCommentCount: jsonInt(
        info['my_comment_count'] ?? info['myCommentCount'],
      ),
    );
  }

  ZhihuSegmentMark copyWith({
    List<String>? segIds,
    bool? isLike,
    int? likeCount,
    int? commentCount,
    int? myCommentCount,
  }) {
    return ZhihuSegmentMark(
      startIndex: startIndex,
      endIndex: endIndex,
      segIds: segIds ?? this.segIds,
      isLike: isLike ?? this.isLike,
      isSpan: isSpan,
      likeCount: likeCount ?? this.likeCount,
      commentCount: commentCount ?? this.commentCount,
      myCommentCount: myCommentCount ?? this.myCommentCount,
    );
  }
}

bool _jsonBool(Object? v) => v == true || v == 1 || v == '1' || v == 'true';

/// 知乎「划线评论」：一个正文段落（`p[data-pid]`）上的全部划线。
class ZhihuSegmentInfo {
  const ZhihuSegmentInfo({
    required this.pid,
    required this.text,
    this.marks = const [],
  });

  final String pid;
  final String text;
  final List<ZhihuSegmentMark> marks;

  factory ZhihuSegmentInfo.fromJson(Map<String, dynamic> json) {
    final marks = <ZhihuSegmentMark>[];
    final rawMarks = json['marks'];
    if (rawMarks is List) {
      for (final m in rawMarks.whereType<Map>()) {
        final mark = ZhihuSegmentMark.fromJson(Map<String, dynamic>.from(m));
        if (mark.endIndex > mark.startIndex) marks.add(mark);
      }
    }
    return ZhihuSegmentInfo(
      pid: (json['pid'] ?? '').toString(),
      text: (json['text'] ?? '').toString(),
      marks: marks,
    );
  }

  ZhihuSegmentInfo copyWith({List<ZhihuSegmentMark>? marks}) =>
      ZhihuSegmentInfo(pid: pid, text: text, marks: marks ?? this.marks);
}

/// 一次划线评论的目标：既可以是已存在的划线（带 `segmentId`），
/// 也可以是用户刚刚在正文里选中的新片段（尚未有 `segmentId`）。
class ZhihuSegmentTarget {
  const ZhihuSegmentTarget({
    this.segmentId = '',
    required this.content,
    required this.paragraphId,
    required this.startOffset,
    required this.endOffset,
    this.isLike = false,
    this.likeCount = 0,
    this.commentCount = 0,
  });

  final String segmentId;
  final String content;
  final String paragraphId;
  final int startOffset;
  final int endOffset;
  final bool isLike;
  final int likeCount;
  final int commentCount;

  bool get hasSegmentId => segmentId.isNotEmpty;

  ZhihuSegmentTarget copyWith({
    String? segmentId,
    bool? isLike,
    int? likeCount,
    int? commentCount,
  }) {
    return ZhihuSegmentTarget(
      segmentId: segmentId ?? this.segmentId,
      content: content,
      paragraphId: paragraphId,
      startOffset: startOffset,
      endOffset: endOffset,
      isLike: isLike ?? this.isLike,
      likeCount: likeCount ?? this.likeCount,
      commentCount: commentCount ?? this.commentCount,
    );
  }
}

class ZhihuContentDetail {
  const ZhihuContentDetail({
    required this.type,
    required this.id,
    this.questionId = 0,
    required this.title,
    this.questionDetailHtml = '',
    this.contentHtml = '',
    this.excerpt = '',
    this.author = const ZhihuAuthor(),
    this.voteupCount = 0,
    this.commentCount = 0,
    this.thanksCount = 0,
    this.answerCount = 0,
    this.followerCount = 0,
    this.createdTime = 0,
    this.updatedTime = 0,
    this.voteState = VoteState.neutral,
    this.isFavorited = false,
    this.isThanked = false,
    this.isFollowingQuestion = false,
    this.myAnswerId = 0,
    this.ipInfo = '',
    this.shareUrl = '',
    this.images = const [],
    this.videoUrl = '',
    this.topics = const [],
    this.segmentInfos = const [],
    this.allowSegmentInteraction = true,
  });

  final ZhihuItemType type;
  final int id;
  final int questionId;
  final String title;
  final String questionDetailHtml;
  final String contentHtml;
  final String excerpt;
  final ZhihuAuthor author;
  final int voteupCount;
  final int commentCount;
  final int thanksCount;
  final int answerCount;
  final int followerCount;
  final int createdTime;
  final int updatedTime;
  final VoteState voteState;
  final bool isFavorited;
  final bool isThanked;
  final bool isFollowingQuestion;

  /// 当前登录用户在该问题下已发表的回答 ID（未回答或已删除时为 0）。
  final int myAnswerId;
  final String ipInfo;
  final String shareUrl;
  final List<String> images;
  final String videoUrl;
  final List<({String id, String name})> topics;

  /// 正文划线数据（`segment_infos`），按段落 pid 对应 `ParagraphBlock.paragraphId`。
  final List<ZhihuSegmentInfo> segmentInfos;

  /// 服务端 `allow_segment_interaction`（0/1）开关。
  final bool allowSegmentInteraction;

  ZhihuContentDetail copyWith({
    VoteState? voteState,
    int? voteupCount,
    bool? isFavorited,
    bool? isThanked,
    bool? isFollowingQuestion,
    int? myAnswerId,
    int? commentCount,
    ZhihuAuthor? author,
  }) {
    return ZhihuContentDetail(
      type: type,
      id: id,
      questionId: questionId,
      title: title,
      questionDetailHtml: questionDetailHtml,
      contentHtml: contentHtml,
      excerpt: excerpt,
      author: author ?? this.author,
      voteupCount: voteupCount ?? this.voteupCount,
      commentCount: commentCount ?? this.commentCount,
      thanksCount: thanksCount,
      answerCount: answerCount,
      followerCount: followerCount,
      createdTime: createdTime,
      updatedTime: updatedTime,
      voteState: voteState ?? this.voteState,
      isFavorited: isFavorited ?? this.isFavorited,
      isThanked: isThanked ?? this.isThanked,
      isFollowingQuestion: isFollowingQuestion ?? this.isFollowingQuestion,
      myAnswerId: myAnswerId ?? this.myAnswerId,
      ipInfo: ipInfo,
      shareUrl: shareUrl,
      images: images,
      videoUrl: videoUrl,
      topics: topics,
      segmentInfos: segmentInfos,
      allowSegmentInteraction: allowSegmentInteraction,
    );
  }
}

class ZhihuComment {
  const ZhihuComment({
    required this.id,
    required this.contentHtml,
    required this.author,
    this.plainText = '',
    this.replyToAuthor,
    this.replyCommentId = '',
    this.replyRootCommentId = '',
    this.createdTime = 0,
    this.voteCount = 0,
    this.liked = false,
    this.childCount = 0,
    this.childComments = const [],
    this.isAuthor = false,
    this.isTop = false,
    this.ipInfo = '',
    this.imageUrls = const [],
    this.media = const [],
  });

  final String id;
  final String contentHtml;
  final String plainText;
  final ZhihuAuthor author;
  final ZhihuAuthor? replyToAuthor;
  final String replyCommentId;
  final String replyRootCommentId;
  final int createdTime;
  final int voteCount;
  final bool liked;
  final int childCount;
  final List<ZhihuComment> childComments;
  final bool isAuthor;
  final bool isTop;
  final String ipInfo;
  final List<String> imageUrls;
  final List<ParsedCommentMedia> media;

  /// 是否为楼中楼子评论（拥有指向其他主评论的 `replyRootCommentId`）。
  bool get isChildComment =>
      replyRootCommentId.isNotEmpty && replyRootCommentId != id;

  ZhihuComment copyWith({
    bool? liked,
    int? voteCount,
    ZhihuAuthor? replyToAuthor,
    String? replyCommentId,
    String? replyRootCommentId,
  }) {
    return ZhihuComment(
      id: id,
      contentHtml: contentHtml,
      plainText: plainText,
      author: author,
      replyToAuthor: replyToAuthor ?? this.replyToAuthor,
      replyCommentId: replyCommentId ?? this.replyCommentId,
      replyRootCommentId: replyRootCommentId ?? this.replyRootCommentId,
      createdTime: createdTime,
      voteCount: voteCount ?? this.voteCount,
      liked: liked ?? this.liked,
      childCount: childCount,
      childComments: childComments,
      isAuthor: isAuthor,
      isTop: isTop,
      ipInfo: ipInfo,
      imageUrls: imageUrls,
      media: media,
    );
  }

  factory ZhihuComment.fromJson(Map<String, dynamic> json) {
    final authorObj = json['author'];
    final authorMap = authorObj is Map<String, dynamic>
        ? (authorObj['member'] is Map<String, dynamic>
              ? authorObj['member'] as Map<String, dynamic>
              : authorObj)
        : null;
    final replyObj = json['reply_to_author'];
    final replyMap = replyObj is Map<String, dynamic>
        ? (replyObj['member'] is Map<String, dynamic>
              ? replyObj['member'] as Map<String, dynamic>
              : replyObj)
        : null;

    var ip = '';
    final tags = json['comment_tag'];
    if (tags is List) {
      for (final t in tags) {
        if (t is Map && t['type'] == 'ip_info') {
          ip = (t['text'] ?? '').toString();
        }
      }
    }

    var hasAuthorTag = false;
    final authorTags = json['author_tag'];
    if (authorTags is List) {
      for (final t in authorTags) {
        if (t is Map) {
          final type = (t['type'] ?? '').toString();
          final text = (t['text'] ?? '').toString();
          if (type == 'content_author' || text == '作者') {
            hasAuthorTag = true;
          }
        }
      }
    }

    String cleanCommentId(Object? raw) {
      final s = (raw ?? '').toString().trim();
      return (s.isEmpty || s == '0') ? '' : s;
    }

    final rawContent = (json['content'] ?? '').toString();
    final parsed = parseZhihuCommentHtml(rawContent);
    final mediaList = List<ParsedCommentMedia>.from(parsed.media);
    final seenUrls = {for (final m in mediaList) m.url};

    // 兜底检查 JSON 额外字段（部分版本会在 sticker / attachments 里附带贴纸 URL）。
    void addExtraMedia(Object? rawUrl, {bool isSticker = true}) {
      if (rawUrl is! String || rawUrl.trim().isEmpty) return;
      final norm = normalizeZhihuImageUrl(rawUrl);
      if (norm.startsWith('https://') && seenUrls.add(norm)) {
        mediaList.add(ParsedCommentMedia(url: norm, isSticker: isSticker));
      }
    }

    final stickerObj = json['sticker'];
    if (stickerObj is Map) {
      addExtraMedia(
        stickerObj['dynamic_image_url'] ??
            stickerObj['static_image_url'] ??
            stickerObj['url'],
      );
    }
    final attachments = json['attachments'];
    if (attachments is List) {
      for (final att in attachments.whereType<Map>()) {
        final attType = (att['type'] ?? '').toString().toLowerCase();
        final isSticker =
            attType.contains('sticker') || attType.contains('gif');
        addExtraMedia(
          att['dynamic_image_url'] ??
              att['static_image_url'] ??
              att['image_url'] ??
              att['url'],
          isSticker: isSticker,
        );
      }
    }

    final imgs = [for (final m in mediaList) m.url];

    final childrenRaw = json['child_comments'];
    final children = childrenRaw is List
        ? childrenRaw
              .whereType<Map<String, dynamic>>()
              .map(ZhihuComment.fromJson)
              .toList()
        : const <ZhihuComment>[];

    return ZhihuComment(
      id: (json['id'] ?? '').toString(),
      contentHtml: rawContent,
      plainText: parsed.text,
      author: ZhihuAuthor.fromJson(authorMap),
      replyToAuthor: replyMap != null ? ZhihuAuthor.fromJson(replyMap) : null,
      replyCommentId: cleanCommentId(json['reply_comment_id']),
      replyRootCommentId: cleanCommentId(json['reply_root_comment_id']),
      createdTime: _asInt(json['created_time']),
      voteCount: _asInt(json['like_count'] ?? json['vote_count']),
      liked:
          json['liked'] == true ||
          json['is_liked'] == true ||
          json['voting'] == true,
      childCount: _asInt(json['child_comment_count']),
      childComments: children,
      isAuthor: json['is_author'] == true || hasAuthorTag,
      isTop: json['top'] == true || json['is_top'] == true,
      ipInfo: ip,
      imageUrls: imgs,
      media: mediaList,
    );
  }
}

/// 我发出的一条评论：评论本体 + 它所在的内容（回答 / 文章 / 想法 / 问题）。
///
/// 「我的评论」接口的条目结构各版本不一：有的直接把评论字段放在顶层，有的把评论包在
/// `comment` 里、所在内容放在 `target` / `resource` / `source` 里，还有的一层活动外壳
/// 只给「评论了回答」这句文案。这里把几种都收成同一个形状，缺哪一半界面就只渲染另一半。
class MyCommentEntry {
  const MyCommentEntry({
    required this.id,
    this.comment,
    this.target,
    this.actionText = '',
    this.createdTime = 0,
  });

  final String id;

  /// 评论本体；动态类回退源里可能只有「评论了什么」而没有评论正文。
  final ZhihuComment? comment;

  /// 评论所在的内容。
  final ZhihuFeedItem? target;

  /// 接口给的动作文案（「评论了回答」之类），没有就为空。
  final String actionText;
  final int createdTime;

  /// 评论正文纯文本：接口给了纯文本就用它，缺了再从 HTML 里剥一遍。
  String get plainText {
    final c = comment;
    if (c == null) return '';
    if (c.plainText.trim().isNotEmpty) return c.plainText;
    return stripHtmlText(c.contentHtml);
  }

  String get stableKey => id.isNotEmpty
      ? 'mycomment:$id'
      : 'mycomment:${target?.stableKey ?? ''}:$createdTime';

  MyCommentEntry copyWith({ZhihuComment? comment}) => MyCommentEntry(
    id: id,
    comment: comment ?? this.comment,
    target: target,
    actionText: actionText,
    createdTime: createdTime,
  );
}

class ZhihuCollection {
  const ZhihuCollection({
    required this.id,
    required this.title,
    this.description = '',
    this.itemCount = 0,
    this.followerCount = 0,
    this.isPublic = true,
    this.creator = const ZhihuAuthor(),
  });

  final String id;
  final String title;
  final String description;
  final int itemCount;
  final int followerCount;
  final bool isPublic;
  final ZhihuAuthor creator;

  factory ZhihuCollection.fromJson(Map<String, dynamic> json) {
    return ZhihuCollection(
      id: (json['id'] ?? '').toString(),
      title: (json['title'] ?? '未命名收藏夹').toString(),
      description: (json['description'] ?? '').toString(),
      itemCount: _asInt(json['item_count'] ?? json['answer_count']),
      followerCount: _asInt(json['follower_count']),
      isPublic: json['is_public'] != false,
      creator: ZhihuAuthor.fromJson(json['creator'] as Map<String, dynamic>?),
    );
  }
}

/// 知乎视频的单一清晰度档位（`video_play.playlist.mp4[]` 的一项）。
class ZhihuVideoQuality {
  const ZhihuVideoQuality({
    required this.url,
    this.width = 0,
    this.height = 0,
    this.bitrate = 0,
  });

  final String url;
  final int width;
  final int height;
  final int bitrate;

  String get label {
    if (height >= 2160) return '超清 4K';
    if (height >= 1440) return '超清 2K';
    if (height >= 1080) return '超清 1080P';
    if (height >= 720) return '高清 720P';
    if (height >= 480) return '标清 480P';
    if (height >= 360) return '流畅 360P';
    return bitrate > 0 ? '${bitrate}P' : '默认清晰度';
  }

  String get detail => (width > 0 && height > 0) ? '$width×$height' : '';

  /// 视频短边，用于挑选默认清晰度。
  int get shortSide =>
      width > 0 && height > 0 ? (width < height ? width : height) : height;
}

/// 知乎视频播放信息（来自 `/api/v4/video/play_info` 等多条接口），含全部清晰度档位。
class ZhihuVideoPlayInfo {
  const ZhihuVideoPlayInfo({
    this.url = '',
    this.width = 0,
    this.height = 0,
    this.bitrate = 0,
    this.durationMs = 0,
    this.coverUrl = '',
    this.title = '',
    this.qualities = const [],
  });

  /// 默认档直链 mp4 地址（挑选规则见 [fromPlayInfo]）。
  final String url;
  final int width;
  final int height;
  final int bitrate;
  final int durationMs;
  final String coverUrl;
  final String title;

  /// 全部可播放档位，按清晰度从高到低排列；单档来源时长度为 1。
  final List<ZhihuVideoQuality> qualities;

  bool get isEmpty => url.isEmpty;

  ZhihuVideoQuality? get current => qualities.isEmpty ? null : qualities.first;

  double get aspectRatio =>
      (width > 0 && height > 0) ? width / height : (16 / 9);

  Duration get duration => Duration(milliseconds: durationMs);

  /// 兼容 `video_play.playlist.mp4[]`（多档）与旧版 `playlist.hd/sd.play_url`。
  ///
  /// 默认档遵循 hobo 的做法：优先 1080P 及以下里最高的一档，避免一上来就拉 4K
  /// 把低端机卡的动不了；更高清晰度仍保留在 [qualities] 里可选。
  factory ZhihuVideoPlayInfo.fromPlayInfo(
    Map<String, dynamic> json, {
    String fallbackTitle = '',
    String fallbackCover = '',
  }) {
    final videoPlay = json['video_play'] is Map<String, dynamic>
        ? json['video_play'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final playlist = videoPlay['playlist'] is Map<String, dynamic>
        ? videoPlay['playlist'] as Map<String, dynamic>
        : const <String, dynamic>{};

    final collected = <ZhihuVideoQuality>[];
    final seen = <String>{};

    void add(int width, int height, int bitrate, String rawUrl) {
      final url = rawUrl.trim();
      if (url.isEmpty || !seen.add(url)) return;
      collected.add(
        ZhihuVideoQuality(
          url: url,
          width: width,
          height: height,
          bitrate: bitrate,
        ),
      );
    }

    final mp4 = playlist['mp4'];
    if (mp4 is List) {
      for (final raw in mp4.whereType<Map>()) {
        final entry = raw.cast<String, dynamic>();
        final urls = entry['url'];
        final rawUrl = urls is List && urls.isNotEmpty
            ? urls.first.toString()
            : (urls ?? '').toString();
        add(
          _asInt(entry['width']),
          _asInt(entry['height']),
          _asInt(entry['bitrate']),
          rawUrl,
        );
      }
    }
    if (collected.isEmpty) {
      for (final key in const ['hd', 'sd', 'ld']) {
        final node = playlist[key];
        if (node is Map) {
          add(
            _asInt(node['width']),
            _asInt(node['height']),
            _asInt(node['bitrate']),
            (node['play_url'] ?? node['url'] ?? '').toString(),
          );
        } else if (node is String) {
          add(0, 0, 0, node);
        }
      }
    }

    collected.sort((a, b) {
      final bySide = b.shortSide.compareTo(a.shortSide);
      if (bySide != 0) return bySide;
      return b.bitrate.compareTo(a.bitrate);
    });

    ZhihuVideoQuality? pickDefault() {
      if (collected.isEmpty) return null;
      final standard = collected
          .where((q) => q.shortSide > 0 && q.shortSide <= 1080)
          .toList();
      final pool = standard.isNotEmpty ? standard : collected;
      return pool.first;
    }

    var durationMs = _asInt(videoPlay['duration'] ?? json['duration']);
    if (durationMs > 0 && durationMs < 10000) durationMs *= 1000;

    final videoNode = json['video'] is Map ? json['video'] as Map : const {};
    final best = pickDefault();
    return ZhihuVideoPlayInfo(
      url: best?.url ?? '',
      width: best?.width ?? 0,
      height: best?.height ?? 0,
      bitrate: best?.bitrate ?? 0,
      durationMs: durationMs,
      coverUrl: (json['cover_url'] ?? videoNode['cover_url'] ?? fallbackCover)
          .toString(),
      title: (json['title'] ?? videoNode['title'] ?? fallbackTitle).toString(),
      qualities: List<ZhihuVideoQuality>.unmodifiable([
        if (best != null) best,
        ...collected.where((q) => q != best),
      ]),
    );
  }

  /// 直链兜底来源（视频页 HTML 解析出的单个 mp4）。
  factory ZhihuVideoPlayInfo.singleUrl(
    String url, {
    String title = '',
    String coverUrl = '',
    int width = 0,
    int height = 0,
  }) {
    final quality = ZhihuVideoQuality(url: url, width: width, height: height);
    return ZhihuVideoPlayInfo(
      url: url,
      width: width,
      height: height,
      coverUrl: coverUrl,
      title: title,
      qualities: [quality],
    );
  }

  /// 切换默认档（选中某一清晰度后用于重新建控制器）。
  ZhihuVideoPlayInfo withQuality(ZhihuVideoQuality quality) {
    final ordered = [quality, ...qualities.where((q) => q.url != quality.url)];
    return ZhihuVideoPlayInfo(
      url: quality.url,
      width: quality.width,
      height: quality.height,
      bitrate: quality.bitrate,
      durationMs: durationMs,
      coverUrl: coverUrl,
      title: title,
      qualities: List<ZhihuVideoQuality>.unmodifiable(ordered),
    );
  }
}

class ZhihuDailyStory {
  const ZhihuDailyStory({
    required this.id,
    required this.title,
    this.hint = '',
    this.imageUrl = '',
    this.url = '',
    this.bodyHtml = '',
  });

  final int id;
  final String title;
  final String hint;
  final String imageUrl;
  final String url;
  final String bodyHtml;

  factory ZhihuDailyStory.fromJson(Map<String, dynamic> json) {
    var img = (json['image'] ?? '').toString();
    if (img.isEmpty &&
        json['images'] is List &&
        (json['images'] as List).isNotEmpty) {
      img = (json['images'] as List).first.toString();
    }
    return ZhihuDailyStory(
      id: _asInt(json['id']),
      title: (json['title'] ?? '').toString(),
      hint: (json['hint'] ?? '').toString(),
      imageUrl: img,
      url: (json['url'] ?? '').toString(),
      bodyHtml: (json['body'] ?? '').toString(),
    );
  }
}

class ZhihuNotificationItem {
  const ZhihuNotificationItem({
    required this.id,
    required this.title,
    required this.body,
    this.sourceText = '',
    this.createdTime = 0,
    this.createdStr = '',
    this.isRead = false,
    this.unreadCount = 0,
    this.targetUrl = '',
    this.actorAvatar = '',
    this.actorName = '',
  });

  final String id;
  final String title;
  final String body;
  final String sourceText;
  final int createdTime;
  final String createdStr;
  final bool isRead;
  final int unreadCount;
  final String targetUrl;
  final String actorAvatar;
  final String actorName;
}

class ZhihuTopicDetail {
  const ZhihuTopicDetail({
    required this.id,
    required this.name,
    this.introduction = '',
    this.avatarUrl = '',
    this.followersCount = 0,
    this.questionsCount = 0,
    this.isFollowing = false,
  });

  final String id;
  final String name;
  final String introduction;
  final String avatarUrl;
  final int followersCount;
  final int questionsCount;
  final bool isFollowing;
}

/// 解析移动端 `moments_v3?feed_type=pin` 的想法卡片（ComponentCard）。
///
/// 卡片把正文、作者、统计和发布时间都塞在 `extra` 里，`action.parameter` 是
/// `route_url=https://www.zhihu.com/pins/<id>?native=1&scene=follow` 形式的跳转参数。
ZhihuFeedItem? parsePinCard(Map<String, dynamic> card) {
  final extra = jsonMap(card['extra']);
  // 业务字段都在 extra.business_ext_map 下（个别卡片会平铺在 extra 上，做兜底）。
  final biz = extra['business_ext_map'] is Map<String, dynamic>
      ? jsonMap(extra['business_ext_map'])
      : extra;
  final contentInfo = jsonMap(biz['content_info']);
  final id =
      int.tryParse(
        (card['content_id'] ?? contentInfo['content_id'] ?? '').toString(),
      ) ??
      0;
  if (id <= 0) return null;

  final detail = jsonMap(contentInfo['detail']);
  final plain = (detail['plain_content'] ?? '').toString();
  final summary = stripHtmlText(
    (detail['summary'] ?? detail['content'] ?? '').toString(),
  );
  final body = plain.isNotEmpty ? plain : summary;
  final bizExt = jsonMap(biz['biz_ext']);
  final author = jsonMap(biz['author']);
  final profile = jsonMap(author['profile']);
  final meta = jsonMap(author['meta']);
  final statistics = jsonMap(biz['statistics']);
  final moments = jsonMap(biz['moments_biz_data']);
  final images =
      (jsonMap(contentInfo['media_detail'])['images'] as List?) ?? const [];

  final titleText = stripHtmlText((detail['title'] ?? '').toString());
  final headLine = titleText.isNotEmpty
      ? titleText
      : (body.length > 42 ? '${body.substring(0, 42)}…' : body);

  return ZhihuFeedItem(
    stableKey: 'pin:$id',
    type: ZhihuItemType.pin,
    id: id,
    title: headLine,
    excerpt: summary.isNotEmpty ? summary : body,
    author: ZhihuAuthor(
      id: (meta['uid'] ?? '').toString(),
      name: (profile['full_name'] ?? '知乎用户').toString(),
      urlToken: (meta['url_token'] ?? '').toString(),
      avatarUrl: (jsonMap(profile['avatar'])['url'] ?? '').toString(),
      headline: stripHtmlText((profile['headline'] ?? '').toString()),
      isFollowing: jsonMap(author['relation'])['is_following'] == true,
    ),
    voteupCount: jsonInt(statistics['up_vote_count']),
    commentCount: jsonInt(statistics['comment_count']),
    createdTime: jsonInt(contentInfo['published_at']),
    thumbnailUrl: images.whereType<Map>().isEmpty
        ? ''
        : (images.whereType<Map>().first['url'] ?? '').toString(),
    actionText: (moments['action_text'] ?? '').toString(),
    isPaid: bizExt['quote']?.toString().isNotEmpty == true,
    url: 'https://www.zhihu.com/pin/$id',
  );
}

/// 解析「关注的话题」条目：`{topic: {...}, contributions_count: n}`。
ZhihuTopicDetail? parseTopicContribution(Map<String, dynamic> item) {
  final topic = jsonMap(item['topic']);
  final id = (topic['id'] ?? '').toString();
  if (id.isEmpty) return null;
  return ZhihuTopicDetail(
    id: id,
    name: stripHtmlText((topic['name'] ?? '').toString()),
    introduction: stripHtmlText(
      (topic['introduction'] ?? topic['excerpt'] ?? '').toString(),
    ),
    avatarUrl: (topic['avatar_url'] ?? '').toString(),
    followersCount: jsonInt(topic['followers_count']),
    questionsCount: jsonInt(topic['questions_count']),
    isFollowing: topic['is_following'] == true,
  );
}

class ZhihuHotSearchWord {
  const ZhihuHotSearchWord({
    required this.query,
    required this.displayQuery,
    this.badge = '',
  });

  final String query;
  final String displayQuery;
  final String badge;
}

/// 解析 Web / 关注 / 话题 / 搜索通用的单条 Feed 对象。
ZhihuFeedItem? parseZhihuFeedObject(Map<String, dynamic> raw, {int rank = 0}) {
  final rawType = (raw['type'] ?? '').toString();
  if (rawType == 'feed_advert' ||
      rawType == 'advert' ||
      raw['ad'] != null ||
      raw['adjson'] != null) {
    final adTitle = _extractAdTitle(raw);
    return ZhihuFeedItem(
      stableKey: 'ad:${raw['id'] ?? adTitle.hashCode}',
      type: ZhihuItemType.ad,
      id: 0,
      title: adTitle.isEmpty ? '推广广告' : adTitle,
      actionText: (raw['action_text'] ?? '广告').toString(),
      isAd: true,
    );
  }

  // 热榜条目
  if (rawType == 'hot_list_feed' || raw['detail_text'] != null) {
    final target = (raw['target'] as Map<String, dynamic>?) ?? const {};
    final children = raw['children'];
    var thumb = '';
    if (children is List && children.isNotEmpty && children.first is Map) {
      thumb = ((children.first as Map)['thumbnail'] ?? '').toString();
    }
    final qid = _asInt(target['id']);
    final targetType = (target['type'] ?? 'question').toString();
    final isArticle = targetType == 'article';
    return ZhihuFeedItem(
      stableKey: 'hot:$qid:$rank',
      type: isArticle ? ZhihuItemType.article : ZhihuItemType.question,
      id: qid,
      questionId: isArticle ? 0 : qid,
      title: stripHtmlText((target['title'] ?? '').toString()),
      excerpt: stripHtmlText((target['excerpt'] ?? '').toString()),
      hotMetrics: (raw['detail_text'] ?? '').toString(),
      thumbnailUrl: thumb,
      rank: rank,
      url: (target['url'] ?? '').toString(),
    );
  }

  // 搜索结果对象（search_v3 的 object 字段）
  final target =
      (raw['target'] as Map<String, dynamic>?) ??
      (raw['object'] as Map<String, dynamic>?) ??
      raw;
  final targetType = (target['type'] ?? rawType).toString();
  final actionText = (raw['action_text'] ?? raw['verb'] ?? '').toString();
  final paid = _isPaidTarget(target) || _isPaidTarget(raw);

  // 搜索结果里的用户条目：`search_v3` 在 `t=people` 与综合结果里都以
  // `{type: search_result, object: {type: people, ...}}` 下发，姓名可能带 `<em>` 高亮。
  if (targetType == 'people' || targetType == 'member') {
    final name = stripHtmlText((target['name'] ?? '').toString());
    final person = ZhihuAuthor.fromJson({
      ...target,
      if (name.isNotEmpty) 'name': name,
    });
    final token = person.tokenOrId;
    if (token.isEmpty || token == '0') return null;
    return ZhihuFeedItem(
      stableKey: 'member:$token',
      type: ZhihuItemType.member,
      id: 0,
      title: person.name,
      excerpt: person.headline,
      author: person,
      actionText: actionText,
      url: 'https://www.zhihu.com/people/$token',
    );
  }

  if (targetType == 'answer') {
    final question = (target['question'] as Map<String, dynamic>?) ?? const {};
    final qTitle = stripHtmlText(
      (question['title'] ?? target['title'] ?? '').toString(),
    );
    final id = _asInt(target['id']);
    if (id <= 0) return null;
    final relVoting = _asInt(
      target['relationship'] is Map
          ? target['relationship']['voting']
          : target['voting'],
    );
    return ZhihuFeedItem(
      stableKey: 'answer:$id',
      type: ZhihuItemType.answer,
      id: id,
      questionId: _asInt(question['id']),
      title: qTitle,
      excerpt: stripHtmlText(
        (target['excerpt'] ?? target['excerpt_new'] ?? '').toString(),
      ),
      htmlContent: (target['content'] ?? '').toString(),
      author: ZhihuAuthor.fromJson(target['author'] as Map<String, dynamic>?),
      voteupCount: _asInt(target['voteup_count']),
      commentCount: _asInt(target['comment_count']),
      createdTime: _asInt(target['created_time']),
      updatedTime: _asInt(target['updated_time']),
      thumbnailUrl: _extractThumb(target),
      actionText: actionText,
      isPaid: paid,
      topicIds: _extractTopics(question['topics'] ?? target['topics']),
      url:
          'https://www.zhihu.com/question/${_asInt(question['id'])}/answer/$id',
      voteState: relVoting == 1
          ? VoteState.up
          : relVoting == -1
          ? VoteState.down
          : VoteState.neutral,
    );
  }

  if (targetType == 'article') {
    final id = _asInt(target['id']);
    if (id <= 0) return null;
    final relVoting = _asInt(
      target['relationship'] is Map
          ? target['relationship']['voting']
          : target['voting'],
    );
    return ZhihuFeedItem(
      stableKey: 'article:$id',
      type: ZhihuItemType.article,
      id: id,
      title: stripHtmlText((target['title'] ?? '').toString()),
      excerpt: stripHtmlText((target['excerpt'] ?? '').toString()),
      htmlContent: (target['content'] ?? '').toString(),
      author: ZhihuAuthor.fromJson(target['author'] as Map<String, dynamic>?),
      voteupCount: _asInt(target['voteup_count']),
      commentCount: _asInt(target['comment_count']),
      createdTime: _asInt(target['created']),
      updatedTime: _asInt(target['updated']),
      thumbnailUrl: _extractThumb(target),
      actionText: actionText,
      isPaid: paid,
      topicIds: _extractTopics(target['topics']),
      url: 'https://zhuanlan.zhihu.com/p/$id',
      voteState: relVoting == 1
          ? VoteState.up
          : relVoting == -1
          ? VoteState.down
          : VoteState.neutral,
    );
  }

  if (targetType == 'question') {
    final id = _asInt(target['id']);
    if (id <= 0) return null;
    return ZhihuFeedItem(
      stableKey: 'question:$id',
      type: ZhihuItemType.question,
      id: id,
      questionId: id,
      title: stripHtmlText((target['title'] ?? '').toString()),
      excerpt: stripHtmlText((target['excerpt'] ?? '').toString()),
      // 问题列表接口（如关注的问题）不带 author，缺省时不要伪造「匿名用户」。
      author: target['author'] is Map<String, dynamic>
          ? ZhihuAuthor.fromJson(target['author'] as Map<String, dynamic>)
          : const ZhihuAuthor(name: ''),
      // 关注的问题列表里字段名各版本不一样：answer_count / follower_count 是
      // v4 的写法，另一些接口给 answerCount / followers_count。
      voteupCount: _asInt(
        target['answer_count'] ?? target['answerCount'] ?? target['count'],
      ),
      commentCount: _asInt(
        target['follower_count'] ??
            target['followers_count'] ??
            target['followerCount'],
      ),
      createdTime: _asInt(target['created']),
      actionText: actionText,
      isPaid: paid,
      topicIds: _extractTopics(target['topics']),
      url: 'https://www.zhihu.com/question/$id',
    );
  }

  if (targetType == 'pin') {
    final id = _asInt(target['id']);
    if (id <= 0) return null;
    final excerpt = stripHtmlText(
      (target['excerpt_title'] ?? target['content_html'] ?? '').toString(),
    );
    return ZhihuFeedItem(
      stableKey: 'pin:$id',
      type: ZhihuItemType.pin,
      id: id,
      title: excerpt.length > 42 ? '${excerpt.substring(0, 42)}…' : excerpt,
      excerpt: excerpt,
      htmlContent: (target['content_html'] ?? '').toString(),
      author: ZhihuAuthor.fromJson(target['author'] as Map<String, dynamic>?),
      voteupCount: _asInt(target['like_count']),
      commentCount: _asInt(target['comment_count']),
      createdTime: _asInt(target['created']),
      thumbnailUrl: _extractThumb(target),
      actionText: actionText.isEmpty ? '发布了想法' : actionText,
      isPaid: paid,
      url: 'https://www.zhihu.com/pin/$id',
    );
  }

  return null;
}

/// 把「我赞同过的内容」列表里的一条解析成卡片（`voted_answers` / `voted_articles` 给的是
/// 裸内容对象，动态类回退源给的是带 `target` 的活动外壳，两种都走这里）。
ZhihuFeedItem? parseVotedEntry(
  Map<String, dynamic> raw, {
  required String fallbackType,
}) {
  final type = (raw['type'] ?? '').toString();
  return parseZhihuFeedObject({
    ...raw,
    'type': type.isNotEmpty ? type : fallbackType,
  });
}

/// 动态条目（v4 `activities` / v3 `moments`）里找「我评论了什么」：评论本体 + 所在内容。
MyCommentEntry? parseMyCommentEntry(Map<String, dynamic> raw) {
  final comment = _commentOf(raw);
  final target = _commentTargetOf(raw);
  if (comment == null && target == null) return null;
  final source = jsonMap(raw['source']);
  final rawId =
      (comment?.id.isNotEmpty == true
              ? comment!.id
              : (raw['id'] ?? '').toString())
          .trim();
  return MyCommentEntry(
    id: rawId,
    comment: comment,
    target: target,
    actionText: stripHtmlText(
      (raw['action_text'] ?? source['action_text'] ?? '').toString(),
    ),
    createdTime: jsonInt(
      raw['created_time'] ??
          raw['created'] ??
          raw['action_time'] ??
          source['action_time'] ??
          comment?.createdTime,
    ),
  );
}

/// 条目里的评论本体：整条就是评论，或包在 `comment` / `target` 里。
///
/// 注意 `target` 里装的往往是「回答 / 文章」，它们同样有 `content` 字段，
/// 所以**只有显式标了 comment 类型**才认；`comment` / `reply` 这类字段名本身
/// 不会歧义，可以不带类型直接认。
ZhihuComment? _commentOf(Map<String, dynamic> raw) {
  bool hasBody(Map<String, dynamic> m) =>
      m['content'] is String && m['id'] != null;
  bool isCommentType(Map<String, dynamic> m) =>
      (m['type'] ?? '').toString().toLowerCase().contains('comment');

  if (hasBody(raw) && isCommentType(raw)) return ZhihuComment.fromJson(raw);
  for (final key in const ['comment', 'comment_item', 'reply']) {
    final value = raw[key];
    if (value is Map<String, dynamic> && hasBody(value)) {
      return ZhihuComment.fromJson(value);
    }
  }
  final target = raw['target'];
  if (target is Map<String, dynamic> &&
      hasBody(target) &&
      isCommentType(target)) {
    return ZhihuComment.fromJson(target);
  }
  return null;
}

/// 条目里评论所在的内容：先按常见字段名找内容对象，再退到 id / 链接。
ZhihuFeedItem? _commentTargetOf(Map<String, dynamic> raw) {
  for (final key in const [
    'target',
    'resource',
    'comment_target',
    'object',
    'source',
    'question',
    'answer',
    'article',
    'pin',
  ]) {
    final value = raw[key];
    if (value is! Map<String, dynamic>) continue;
    final type = (value['type'] ?? '').toString().toLowerCase();
    if (type.contains('comment')) continue;
    final item = parseZhihuFeedObject({
      ...value,
      'type': value['type'] ?? _inferContentType(value),
    });
    if (item == null) continue;
    if (item.type == ZhihuItemType.member || item.type == ZhihuItemType.ad) {
      continue;
    }
    return item;
  }
  final url = (raw['url'] ?? raw['target_url'] ?? raw['link'] ?? '').toString();
  final fromLink = _itemFromZhihuLink(url);
  if (fromLink != null) return fromLink;
  final id = jsonIntOrNull(
    raw['resource_id'] ??
        raw['target_id'] ??
        raw['content_id'] ??
        raw['object_id'],
  );
  if (id == null || id <= 0) return null;
  final typeStr =
      (raw['resource_type'] ?? raw['target_type'] ?? raw['content_type'] ?? '')
          .toString()
          .toLowerCase();
  final type = switch (typeStr) {
    'article' || 'articles' => ZhihuItemType.article,
    'pin' || 'pins' => ZhihuItemType.pin,
    'question' || 'questions' => ZhihuItemType.question,
    _ => ZhihuItemType.answer,
  };
  final authorMap = raw['target_author'];
  return ZhihuFeedItem(
    stableKey: '${type.name}:$id',
    type: type,
    id: id,
    questionId: type == ZhihuItemType.question ? id : 0,
    title: stripHtmlText(
      (raw['title'] ?? raw['target_title'] ?? raw['question_title'] ?? '')
          .toString(),
    ),
    excerpt: stripHtmlText(
      (raw['excerpt'] ?? raw['target_excerpt'] ?? '').toString(),
    ),
    // 没有作者信息时别伪造「匿名用户」，留空让卡片自己决定怎么显示。
    author: authorMap is Map<String, dynamic>
        ? ZhihuAuthor.fromJson(authorMap)
        : const ZhihuAuthor(name: ''),
    url: url,
  );
}

String _inferContentType(Map<String, dynamic> value) {
  if (value['question'] is Map) return 'answer';
  if (value.containsKey('excerpt_title') || value.containsKey('content_html')) {
    return 'pin';
  }
  final url = (value['url'] ?? '').toString();
  if (url.contains('zhuanlan.zhihu.com/p/')) return 'article';
  if (url.contains('/pin/')) return 'pin';
  if (url.contains('/answer/')) return 'answer';
  if (url.contains('/question/')) return 'question';
  return 'answer';
}

ZhihuFeedItem? _itemFromZhihuLink(String url) {
  if (url.trim().isEmpty) return null;
  return switch (resolveZhihuLink(url)) {
    ZhihuAnswerTarget(:final answerId, :final questionId, :final title) =>
      ZhihuFeedItem(
        stableKey: 'answer:$answerId',
        type: ZhihuItemType.answer,
        id: answerId,
        questionId: questionId,
        title: stripHtmlText(title),
        author: const ZhihuAuthor(name: ''),
        url: url,
      ),
    ZhihuArticleTarget(:final articleId, :final title) => ZhihuFeedItem(
      stableKey: 'article:$articleId',
      type: ZhihuItemType.article,
      id: articleId,
      title: stripHtmlText(title),
      author: const ZhihuAuthor(name: ''),
      url: url,
    ),
    ZhihuPinTarget(:final pinId) => ZhihuFeedItem(
      stableKey: 'pin:$pinId',
      type: ZhihuItemType.pin,
      id: pinId,
      title: '',
      author: const ZhihuAuthor(name: ''),
      url: url,
    ),
    ZhihuQuestionTarget(:final questionId, :final title) => ZhihuFeedItem(
      stableKey: 'question:$questionId',
      type: ZhihuItemType.question,
      id: questionId,
      questionId: questionId,
      title: stripHtmlText(title),
      author: const ZhihuAuthor(name: ''),
      url: url,
    ),
    _ => null,
  };
}

/// 动态条目是不是「赞同」动作（v4 `activities` / v3 `moments` 的 verb 或文案）。
bool isVoteActivity(Map<String, dynamic> raw) {
  final source = jsonMap(raw['source']);
  for (final raw0 in [raw['verb'], raw['action_type'], source['action_type']]) {
    final verb = (raw0 ?? '').toString().toUpperCase();
    if (verb.contains('VOTEUP') || verb.contains('VOTE_UP') || verb == 'VOTE') {
      return true;
    }
  }
  final text = (raw['action_text'] ?? source['action_text'] ?? '').toString();
  return text.contains('赞同');
}

/// 动态条目是不是「评论」动作。「赞同了评论」这类文案不算。
bool isCommentActivity(Map<String, dynamic> raw) {
  final source = jsonMap(raw['source']);
  for (final raw0 in [raw['verb'], raw['action_type'], source['action_type']]) {
    final verb = (raw0 ?? '').toString().toUpperCase();
    if (verb.contains('COMMENT')) return true;
  }
  final text = (raw['action_text'] ?? source['action_text'] ?? '').toString();
  if (text.contains('赞同')) return false;
  return text.contains('评论');
}

/// 解析 Android 移动端 `/topstory/recommend` 卡片（兼容新版 ComponentCard 与旧版 common_card）。
ZhihuFeedItem? parseMobileFeedCard(Map<String, dynamic> card) {
  final cardType = (card['type'] ?? '').toString();
  if (cardType.contains('advert') || card['ad'] != null) {
    return ZhihuFeedItem(
      stableKey: 'ad:${card['id'] ?? card.hashCode}',
      type: ZhihuItemType.ad,
      id: 0,
      title: '推广内容',
      isAd: true,
    );
  }

  // 新版 Android 客户端推荐卡片格式（对照 AndroidHomeFeedViewModel.kt）
  if (cardType == 'ComponentCard') {
    final param = (card['action']?['parameter'] ?? '').toString();
    final routeIdx = param.indexOf('route_url=');
    if (routeIdx < 0) return null;
    final rawRoute = param
        .substring(routeIdx + 'route_url='.length)
        .split('&')
        .first;
    final routeUrl = Uri.decodeComponent(rawRoute);
    final resolved = resolveZhihuLink(routeUrl);
    if (resolved == null) return null;

    final children = ((card['children'] as List?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    String title = '';
    String excerpt = '';
    String authorName = '';
    String avatar = '';
    int votes = 0;
    int comments = 0;
    var lineIndex = 0;
    for (final child in children) {
      final cid = (child['id'] ?? '').toString();
      final ctype = (child['type'] ?? '').toString();
      final style = (child['style'] ?? '').toString();
      if (cid == 'Text' && title.isEmpty) {
        title = stripHtmlText((child['text'] ?? '').toString());
      } else if (cid == 'text_pin_summary' && excerpt.isEmpty) {
        excerpt = stripHtmlText((child['text'] ?? '').toString());
      } else if (style.startsWith('RecommendAuthorLine') ||
          style.startsWith('LineAuthor_default')) {
        for (final el
            in ((child['elements'] as List?) ?? const [])
                .whereType<Map<String, dynamic>>()) {
          if ((el['style'] ?? '') == 'Avatar_default' && avatar.isEmpty) {
            avatar = (el['image']?['url'] ?? '').toString();
          } else if ((el['type'] ?? '') == 'Text' && authorName.isEmpty) {
            authorName = (el['text'] ?? '').toString();
          }
        }
      }
      if (ctype == 'Line') {
        if (lineIndex >= 1) {
          for (final el
              in ((child['elements'] as List?) ?? const [])
                  .whereType<Map<String, dynamic>>()) {
            final reaction = (el['reaction'] ?? '').toString();
            if (reaction == 'Vote' && votes == 0) votes = _asInt(el['count']);
            if (reaction == 'Comment' && comments == 0) {
              comments = _asInt(el['count']);
            }
            if ((el['type'] ?? '') == 'Text') {
              final rawText = (el['text'] ?? '').toString();
              if (votes == 0) {
                votes = _parseMetricFromText(rawText, const ['赞同', '赞']);
              }
              if (comments == 0) {
                comments = _parseMetricFromText(rawText, const ['评论']);
              }
            }
          }
        }
        lineIndex++;
      }
    }

    final (itemType, id, qid) = switch (resolved) {
      ZhihuAnswerTarget(:final answerId, :final questionId) => (
        ZhihuItemType.answer,
        answerId,
        questionId,
      ),
      ZhihuArticleTarget(:final articleId) => (
        ZhihuItemType.article,
        articleId,
        0,
      ),
      ZhihuPinTarget(:final pinId) => (ZhihuItemType.pin, pinId, 0),
      ZhihuQuestionTarget(:final questionId) => (
        ZhihuItemType.question,
        questionId,
        questionId,
      ),
      _ => (ZhihuItemType.answer, 0, 0),
    };
    if (id <= 0 || (title.isEmpty && excerpt.isEmpty)) return null;
    final isPaid =
        routeUrl.contains('market') ||
        routeUrl.contains('xen') ||
        title.contains('盐选');
    return ZhihuFeedItem(
      stableKey: 'mobile:${itemType.name}:$id',
      type: itemType,
      id: id,
      questionId: qid,
      title: title.isNotEmpty ? title : excerpt,
      excerpt: excerpt,
      author: ZhihuAuthor(
        name: authorName.isEmpty ? '知乎用户' : authorName,
        avatarUrl: avatar,
      ),
      voteupCount: votes,
      commentCount: comments,
      isPaid: isPaid,
      url: routeUrl,
    );
  }

  final commonCard = card['common_card'] as Map<String, dynamic>?;
  if (commonCard == null) {
    return parseZhihuFeedObject(card);
  }
  final feedContent =
      (commonCard['feed_content'] as Map<String, dynamic>?) ?? const {};
  final titleMap = (feedContent['title'] as Map<String, dynamic>?) ?? const {};
  final contentMap =
      (feedContent['content'] as Map<String, dynamic>?) ?? const {};
  final sourceLine =
      (feedContent['source_line'] as Map<String, dynamic>?) ?? const {};
  final title = stripHtmlText((titleMap['panel_text'] ?? '').toString());
  final excerpt = stripHtmlText((contentMap['panel_text'] ?? '').toString());
  final actionUrl =
      (commonCard['action']?['intent_url'] ?? card['extra']?['url'] ?? '')
          .toString();
  final extra = (card['extra'] as Map<String, dynamic>?) ?? const {};
  final contentType = (extra['type'] ?? '').toString();
  final id = _asInt(extra['id']);
  if (title.isEmpty && excerpt.isEmpty) return null;

  var authorName = '';
  var avatar = '';
  final elements = sourceLine['elements'];
  if (elements is List) {
    for (final e in elements) {
      if (e is Map) {
        if (e['avatar'] is Map && avatar.isEmpty) {
          avatar = (e['avatar']['image']?['image_url'] ?? '').toString();
        }
        if (e['text'] is Map && authorName.isEmpty) {
          authorName = (e['text']['panel_text'] ?? '').toString();
        }
      }
    }
  }

  final isPaid =
      actionUrl.contains('market') ||
      actionUrl.contains('xen') ||
      (commonCard['label_info']?.toString().contains('盐选') ?? false);

  final itemType = switch (contentType) {
    'article' => ZhihuItemType.article,
    'pin' => ZhihuItemType.pin,
    'question' => ZhihuItemType.question,
    _ => ZhihuItemType.answer,
  };
  return ZhihuFeedItem(
    stableKey: 'mobile:${itemType.name}:$id:${title.hashCode}',
    type: itemType,
    id: id,
    title: title.isNotEmpty ? title : excerpt,
    excerpt: excerpt,
    author: ZhihuAuthor(
      name: authorName.isEmpty ? '知乎用户' : authorName,
      avatarUrl: avatar,
    ),
    isPaid: isPaid,
    url: actionUrl,
  );
}

/// 容错读取 JSON 整数（兼容 int / double / String / null，杜绝知乎接口字段类型漂移崩溃）。
int jsonInt(Object? v, {int fallback = 0}) => jsonIntOrNull(v) ?? fallback;

int? jsonIntOrNull(Object? v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) {
    final s = v.trim();
    if (s.isEmpty) return null;
    return int.tryParse(s) ?? double.tryParse(s)?.toInt();
  }
  return null;
}

Map<String, dynamic> jsonMap(Object? v) =>
    v is Map<String, dynamic> ? v : const {};

int _asInt(Object? v) => jsonInt(v);

/// 从移动端卡片的纯文本底栏（如 "1.2 万赞同 · 345 评论"）提取整数计数。
int _parseMetricFromText(String text, List<String> suffixes) {
  for (final suffix in suffixes) {
    final m = RegExp(
      '([0-9]+(?:\\.[0-9]+)?)\\s*(万|亿)?\\s*$suffix',
    ).firstMatch(text);
    if (m != null) {
      final numVal = double.tryParse(m.group(1) ?? '');
      if (numVal != null) {
        final unit = m.group(2);
        if (unit == '万') return (numVal * 10000).round();
        if (unit == '亿') return (numVal * 100000000).round();
        return numVal.round();
      }
    }
  }
  return 0;
}

String _extractAdTitle(Map<String, dynamic> raw) {
  final ad = raw['ad'];
  if (ad is Map &&
      ad['creatives'] is List &&
      (ad['creatives'] as List).isNotEmpty) {
    final first = (ad['creatives'] as List).first;
    if (first is Map) return (first['title'] ?? '').toString();
  }
  return '';
}

bool _isPaidTarget(Map<String, dynamic> map) {
  if (map['is_paid'] == true) return true;
  // 知乎给每条普通回答都下发 `paid_info: {type: "", content: "", has_purchased: false}`，
  // 只有 type/content 真的有值才是盐选付费内容；按「非 null 即付费」判断会把整条信息流清空。
  final paidInfo = map['paid_info'];
  if (paidInfo is Map) {
    final type = (paidInfo['type'] ?? '').toString().trim();
    final content = (paidInfo['content'] ?? '').toString().trim();
    if (type.isNotEmpty || content.isNotEmpty) return true;
  } else if (paidInfo != null) {
    return true;
  }
  final label = map['label_info']?.toString() ?? '';
  if (label.contains('盐选') || label.contains('付费')) return true;
  final biz = (map['biz_ext'] ?? '').toString();
  if (biz.contains('salt') || biz.contains('paid')) return true;
  return false;
}

String _extractThumb(Map<String, dynamic> target) {
  final t1 = (target['thumbnail'] ?? target['image_url'] ?? '').toString();
  if (t1.isNotEmpty) return t1;
  final thumbInfo = target['thumbnail_info'];
  if (thumbInfo is Map &&
      thumbInfo['thumbnails'] is List &&
      (thumbInfo['thumbnails'] as List).isNotEmpty) {
    final first = (thumbInfo['thumbnails'] as List).first;
    if (first is Map) return (first['url'] ?? '').toString();
  }
  return '';
}

List<String> _extractTopics(Object? raw) {
  if (raw is! List) return const [];
  return raw
      .whereType<Map>()
      .map((m) => (m['id'] ?? '').toString())
      .where((id) => id.isNotEmpty)
      .toList();
}

String formatZhihuTime(int epochSeconds) {
  if (epochSeconds <= 0) return '';
  final dt = DateTime.fromMillisecondsSinceEpoch(epochSeconds * 1000);
  final now = DateTime.now();
  final diff = now.difference(dt);
  String two(int n) => n < 10 ? '0$n' : '$n';
  final hm = '${two(dt.hour)}:${two(dt.minute)}';
  if (diff.inMinutes < 1) return '刚刚 · $hm';
  if (diff.inMinutes < 60) return '${diff.inMinutes}分钟前 · $hm';
  if (diff.inHours < 24 && dt.day == now.day) return '${diff.inHours}小时前 · $hm';
  if (dt.year == now.year) return '${two(dt.month)}-${two(dt.day)} $hm';
  return '${dt.year}-${two(dt.month)}-${two(dt.day)}';
}

/// 完整发布时间：始终输出 `YYYY-MM-DD HH:mm`（如 `2026-12-29 15:12`）。
///
/// 长图等需要「准确时间」而不要「刚刚 / N分钟前」相对表述的场景使用；
/// 原始时间为空时返回空串。
String formatZhihuTimeFull(int epochSeconds) {
  if (epochSeconds <= 0) return '';
  final dt = DateTime.fromMillisecondsSinceEpoch(epochSeconds * 1000);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${dt.year.toString().padLeft(4, '0')}-${two(dt.month)}-'
      '${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}';
}
