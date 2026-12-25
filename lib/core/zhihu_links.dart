/// 解析知乎各类网页链接与 `zhihu://` 深链，移植自 Zhihu++ `NavDestination.kt`。
sealed class ZhihuRouteTarget {
  const ZhihuRouteTarget();
}

class ZhihuAnswerTarget extends ZhihuRouteTarget {
  const ZhihuAnswerTarget(this.answerId, {this.questionId = 0, this.title = ''});
  final int answerId;
  final int questionId;
  final String title;
}

class ZhihuArticleTarget extends ZhihuRouteTarget {
  const ZhihuArticleTarget(this.articleId, {this.title = ''});
  final int articleId;
  final String title;
}

class ZhihuQuestionTarget extends ZhihuRouteTarget {
  const ZhihuQuestionTarget(this.questionId, {this.title = ''});
  final int questionId;
  final String title;
}

class ZhihuPinTarget extends ZhihuRouteTarget {
  const ZhihuPinTarget(this.pinId);
  final int pinId;
}

class ZhihuPersonTarget extends ZhihuRouteTarget {
  const ZhihuPersonTarget({this.id = '', this.urlToken = '', this.name = ''});
  final String id;
  final String urlToken;
  final String name;
  String get tokenOrId => urlToken.isNotEmpty ? urlToken : id;
}

class ZhihuTopicTarget extends ZhihuRouteTarget {
  const ZhihuTopicTarget(this.topicId, {this.name = '', this.section = ''});
  final String topicId;
  final String name;
  final String section;
}

class ZhihuSearchTarget extends ZhihuRouteTarget {
  const ZhihuSearchTarget(this.query);
  final String query;
}

class ZhihuCollectionTarget extends ZhihuRouteTarget {
  const ZhihuCollectionTarget(this.collectionId);
  final String collectionId;
}

class ZhihuVideoTarget extends ZhihuRouteTarget {
  const ZhihuVideoTarget(this.videoId);
  final String videoId;
}

class ZhihuHotTarget extends ZhihuRouteTarget {
  const ZhihuHotTarget({this.domain = ''});
  final String domain;
}

class ZhihuCreatePinTarget extends ZhihuRouteTarget {
  const ZhihuCreatePinTarget();
}

class ZhihuColumnTarget extends ZhihuRouteTarget {
  const ZhihuColumnTarget(this.columnId);
  final String columnId;
}

class ZhihuCommentTarget extends ZhihuRouteTarget {
  const ZhihuCommentTarget({
    required this.commentId,
    required this.parent,
    this.isChild = false,
  });
  final String commentId;
  final ZhihuRouteTarget parent;
  final bool isChild;
}

class ZhihuHomeTarget extends ZhihuRouteTarget {
  const ZhihuHomeTarget();
}

/// 尝试将任意 URL / 剪贴板文本中的知乎链接解析为站内目标。
ZhihuRouteTarget? resolveZhihuLink(String rawUrl) {
  final trimmed = rawUrl.trim();
  if (trimmed.isEmpty) return null;
  final uri = Uri.tryParse(trimmed);
  if (uri == null) return null;
  final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  final scheme = uri.scheme.toLowerCase();
  final host = uri.host.toLowerCase();

  String extractAnchorCommentId(Uri u) {
    final raw =
        (u.queryParameters['anchor_comment_id'] ??
                u.queryParameters['comment_id'] ??
                '')
            .trim();
    return RegExp(r'^\d+$').hasMatch(raw) ? raw : '';
  }

  ZhihuRouteTarget wrapCommentIfAnchored(ZhihuRouteTarget parent) {
    final anchorId = extractAnchorCommentId(uri);
    if (anchorId.isEmpty) return parent;
    return ZhihuCommentTarget(
      commentId: anchorId,
      parent: parent,
      isChild: uri.queryParameters['is_child'] == 'true',
    );
  }

  if (scheme == 'http' || scheme == 'https') {
    if (host == 'api.zhihu.com') {
      // 官方消息/通知接口常直接下发 api.zhihu.com 资源地址（如 /questions/123、
      // /v4/answers/456、/articles/789、/pins/101），转成原生路由避免落入 WebView 404。
      final normalizedSegs = segments.isNotEmpty &&
              (segments[0] == 'v4' || segments[0] == 'v5')
          ? segments.sublist(1)
          : segments;
      if (normalizedSegs.length >= 2) {
        final kind = normalizedSegs[0].toLowerCase();
        final id = int.tryParse(normalizedSegs[1]);
        if (id != null) {
          final target = switch (kind) {
            'question' || 'questions' => ZhihuQuestionTarget(id),
            'answer' || 'answers' => ZhihuAnswerTarget(id),
            'article' || 'articles' => ZhihuArticleTarget(id),
            'pin' || 'pins' => ZhihuPinTarget(id),
            _ => null,
          };
          if (target != null) return wrapCommentIfAnchored(target);
        }
        if (kind == 'people' || kind == 'members' || kind == 'org') {
          return ZhihuPersonTarget(urlToken: normalizedSegs[1]);
        }
        if (kind == 'topic' || kind == 'topics') {
          return ZhihuTopicTarget(normalizedSegs[1]);
        }
        if (kind == 'collection' || kind == 'collections') {
          return ZhihuCollectionTarget(normalizedSegs[1]);
        }
        if (kind == 'video' || kind == 'zvideo' || kind == 'zvideos') {
          return ZhihuVideoTarget(normalizedSegs[1]);
        }
      }
      return null;
    }
    if (host == 'link.zhihu.com') {
      final target = uri.queryParameters['target'];
      if (target != null && target.isNotEmpty) {
        return resolveZhihuLink(target);
      }
      return null;
    }
    if (host == 'zhuanlan.zhihu.com') {
      if (segments.length >= 2 && segments[0] == 'p') {
        final id = int.tryParse(segments[1]);
        if (id != null) return wrapCommentIfAnchored(ZhihuArticleTarget(id));
      }
      if (segments.isNotEmpty && segments[0] != 'p') {
        return ZhihuColumnTarget(segments[0]);
      }
      return null;
    }
    if (host == 'video.zhihu.com') {
      if (segments.length >= 2 && segments[0] == 'video') {
        return ZhihuVideoTarget(segments[1]);
      }
      return null;
    }
    if (host == 'zhihu.com' || host == 'www.zhihu.com' || host == 'm.zhihu.com') {
      if (segments.length >= 4 &&
          segments[0] == 'question' &&
          segments[2] == 'answer') {
        final qid = int.tryParse(segments[1]) ?? 0;
        final aid = int.tryParse(segments[3]);
        if (aid != null) {
          return wrapCommentIfAnchored(ZhihuAnswerTarget(aid, questionId: qid));
        }
      }
      if (segments.length >= 2 && segments[0] == 'answer') {
        final aid = int.tryParse(segments[1]);
        if (aid != null) return wrapCommentIfAnchored(ZhihuAnswerTarget(aid));
      }
      if (segments.length >= 2 && segments[0] == 'question') {
        final qid = int.tryParse(segments[1]);
        if (qid != null) return wrapCommentIfAnchored(ZhihuQuestionTarget(qid));
      }
      if (segments.length >= 3 &&
          segments[0] == 'oia' &&
          segments[1] == 'articles') {
        final id = int.tryParse(segments[2]);
        if (id != null) return wrapCommentIfAnchored(ZhihuArticleTarget(id));
      }
      if (segments.length >= 2 &&
          (segments[0] == 'people' || segments[0] == 'org')) {
        final token = segments[1];
        final isHexId = token.length == 32 &&
            RegExp(r'^[0-9a-fA-F]{32}$').hasMatch(token);
        return ZhihuPersonTarget(
          id: isHexId ? token : '',
          urlToken: token,
        );
      }
      if (segments.length >= 2 && segments[0] == 'pin') {
        final pid = int.tryParse(segments[1]);
        if (pid != null) return wrapCommentIfAnchored(ZhihuPinTarget(pid));
      }
      if (segments.length >= 2 && segments[0] == 'topic') {
        return ZhihuTopicTarget(
          segments[1],
          section: segments.length > 2 ? segments[2] : '',
        );
      }
      if (segments.length >= 2 && segments[0] == 'collection') {
        return ZhihuCollectionTarget(segments[1]);
      }
      if (segments.length >= 2 &&
          (segments[0] == 'zvideo' || segments[0] == 'video')) {
        // `/video/{id}` 与 `/zvideo/{id}` 都是知乎视频：交给原生播放页。
        return ZhihuVideoTarget(segments[1]);
      }
      if (segments.length >= 3 && segments[0] == 'appview') {
        final id = int.tryParse(segments[2]);
        if (id != null) {
          final target = switch (segments[1]) {
            'pin' => ZhihuPinTarget(id),
            'answer' => ZhihuAnswerTarget(id),
            'p' => ZhihuArticleTarget(id),
            _ => null,
          };
          if (target != null) return wrapCommentIfAnchored(target);
        }
      }
      if (segments.length == 1 && segments[0] == 'search') {
        return ZhihuSearchTarget(uri.queryParameters['q'] ?? '');
      }
    }
  } else if (scheme == 'zhihu') {
    if (host == 'comment' && segments.length >= 3 && segments[0] == 'list') {
      final contentId = int.tryParse(segments[2]);
      final commentId = extractAnchorCommentId(uri);
      if (contentId != null) {
        final kind = segments[1].toLowerCase();
        final parent = switch (kind) {
          'answer' || 'answers' => ZhihuAnswerTarget(contentId),
          'article' || 'articles' => ZhihuArticleTarget(contentId),
          'pin' || 'pins' => ZhihuPinTarget(contentId),
          'question' || 'questions' => ZhihuQuestionTarget(contentId),
          _ => null,
        };
        if (parent != null) {
          return ZhihuCommentTarget(
            commentId: commentId,
            parent: parent,
            isChild: uri.queryParameters['is_child'] == 'true',
          );
        }
      }
    } else if (host == 'answers' && segments.isNotEmpty) {
      final id = int.tryParse(segments[0]);
      if (id != null) return wrapCommentIfAnchored(ZhihuAnswerTarget(id));
    } else if (host == 'answer' && segments.isNotEmpty) {
      final id = int.tryParse(segments[0]);
      if (id != null) return wrapCommentIfAnchored(ZhihuAnswerTarget(id));
    } else if ((host == 'questions' || host == 'question') &&
        segments.isNotEmpty) {
      final id = int.tryParse(segments[0]);
      if (id != null) return wrapCommentIfAnchored(ZhihuQuestionTarget(id));
    } else if ((host == 'articles' || host == 'article') &&
        segments.isNotEmpty) {
      final id = int.tryParse(segments[0]);
      if (id != null) return wrapCommentIfAnchored(ZhihuArticleTarget(id));
    } else if (host == 'pin' && segments.isNotEmpty) {
      if (segments[0] == 'create') {
        return const ZhihuCreatePinTarget();
      }
      final id = int.tryParse(segments[0]);
      if (id != null) return wrapCommentIfAnchored(ZhihuPinTarget(id));
    } else if (host == 'hot') {
      return ZhihuHotTarget(domain: uri.queryParameters['domain'] ?? '');
    } else if (host == 'column' && segments.isNotEmpty) {
      return ZhihuColumnTarget(segments[0]);
    } else if (host == 'people' && segments.isNotEmpty) {
      return ZhihuPersonTarget(urlToken: segments[0]);
    } else if (host == 'topic' || host == 'topics') {
      if (segments.isNotEmpty) {
        return ZhihuTopicTarget(
          segments[0],
          section: segments.length > 1 ? segments[1] : '',
        );
      }
    } else if (host == 'pin20') {
      final tid =
          uri.queryParameters['topic_id'] ??
          uri.queryParameters['topicId'] ??
          (segments.isNotEmpty && RegExp(r'^\d+$').hasMatch(segments.last)
              ? segments.last
              : null);
      if (tid != null) return ZhihuTopicTarget(tid);
    } else if (host == 'search') {
      return ZhihuSearchTarget(uri.queryParameters['q'] ?? '');
    } else if (host == 'feed') {
      return const ZhihuHomeTarget();
    }
  }
  return null;
}

/// 从任意文本（如剪贴板）提取首个知乎链接。
String? extractFirstZhihuUrl(String text) {
  final match = RegExp(
    r'(https?://(?:www\.|m\.|zhuanlan\.|link\.)?zhihu\.com/[^\s\u4e00-\u9fa5]+|zhihu://[^\s]+)',
    caseSensitive: false,
  ).firstMatch(text);
  return match?.group(1);
}

final RegExp _htmlPlayUrlRe = RegExp(r'"play_url"\s*:\s*"([^"]+)"');
final RegExp _htmlVideoUrlListRe = RegExp(r'"url"\s*:\s*\[\s*"([^"]+)"');
final RegExp _htmlVideoSrcRe = RegExp(r'"(?:src|playUrl)"\s*:\s*"([^"]+\.mp4[^"]*)"');

/// JSON 里的转义斜杠与 HTML 实体还原成可播放地址。
String _decodeHtmlJsonString(String raw) => raw
    .replaceAll(r'\/', '/')
    .replaceAll(r'\u002F', '/')
    .replaceAll('&amp;', '&');

/// 从知乎视频页 HTML 内嵌的 playlist JSON 里提取 mp4 直链。
///
/// 优先 `play_url`（独立视频页），其次 `"url": ["...mp4"]`（视频回答 playlist），
/// 最后兜底任意 `src/playUrl` 的 mp4 地址。
String extractZhihuVideoUrlFromHtml(String html) {
  if (html.isEmpty) return '';
  for (final re in [_htmlPlayUrlRe, _htmlVideoUrlListRe, _htmlVideoSrcRe]) {
    for (final match in re.allMatches(html)) {
      final url = _decodeHtmlJsonString(match.group(1) ?? '').trim();
      if (url.startsWith('http') &&
          (url.contains('.mp4') || url.contains('/video/'))) {
        return url;
      }
    }
  }
  return '';
}
