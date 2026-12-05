import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../core/zhihu_links.dart';
import '../data/account_store.dart';
import '../data/filter_engine.dart';
import '../data/models.dart';
import '../data/native_channels.dart';
import '../data/repo.dart';
import 'nav.dart';
import 'pages/article_page.dart';
import 'pages/comment_page.dart';
import 'pages/discover_page.dart';
import 'pages/dock_glass_settings_page.dart';
import 'pages/font_settings_page.dart';
import 'pages/image_viewer_page.dart';
import 'pages/library_pages.dart';
import 'pages/login_page.dart';
import 'pages/people_page.dart';
import 'pages/question_page.dart';
import 'pages/settings_page.dart';
import 'pages/video_page.dart';
import 'pages/web_page.dart';
import 'pages/write_answer_page.dart';
import 'widgets/common.dart';

Future<bool?> openLogin(BuildContext context) =>
    pushPage<bool>(context, const LoginPage());

Future<void> openSettings(BuildContext context) =>
    pushPage<void>(context, const SettingsPage());

Future<void> openFontSettings(BuildContext context) =>
    pushPage<void>(context, const FontSettingsPage());

Future<void> openDockGlassSettings(BuildContext context) =>
    pushPage<void>(context, const DockGlassSettingsPage(), dragBack: false);

Future<void> openBlocklist(BuildContext context) =>
    pushPage<void>(context, const BlocklistPage());

Future<void> openAccounts(BuildContext context) =>
    pushPage<void>(context, const AccountsPage());

Future<void> openHistory(BuildContext context) =>
    pushPage<void>(context, const HistoryPage());

Future<void> openNotifications(BuildContext context) =>
    pushPage<void>(context, const NotificationsPage());

Future<void> openCollections(
  BuildContext context, {
  required String tokenOrId,
}) => pushPage<void>(context, CollectionsPage(tokenOrId: tokenOrId));

Future<void> openCollectionDetail(
  BuildContext context, {
  required String collectionId,
  required String title,
}) => pushPage<void>(
  context,
  CollectionDetailPage(collectionId: collectionId, title: title),
);

Future<void> openTopic(
  BuildContext context,
  String topicId, {
  String name = '',
}) => pushPage<void>(context, TopicPage(topicId: topicId, initialName: name));

Future<void> openSearch(
  BuildContext context, {
  String initialQuery = '',
  String restrictedMemberHashId = '',
  String restrictedMemberName = '',
}) => pushPage<void>(
  context,
  DiscoverPage(
    showBack: true,
    initialQuery: initialQuery,
    restrictedMemberHashId: restrictedMemberHashId,
    restrictedMemberName: restrictedMemberName,
  ),
);

Future<void> openArticle(
  BuildContext context, {
  required ZhihuItemType type,
  required int id,
  String initialTitle = '',
  int initialQuestionId = 0,
  List<ZhihuFeedItem> readingQueue = const [],
  int queueIndex = -1,
  bool sameQuestionQueue = false,
  String? questionNextUrl,
  String questionSortBy = 'default',
}) => pushPage<void>(
  context,
  ArticlePage(
    type: type,
    id: id,
    initialTitle: initialTitle,
    initialQuestionId: initialQuestionId,
    readingQueue: readingQueue,
    queueIndex: queueIndex,
    sameQuestionQueue: sameQuestionQueue,
    questionNextUrl: questionNextUrl,
    questionSortBy: questionSortBy,
  ),
);

Future<void> openQuestion(
  BuildContext context,
  int questionId, {
  String initialTitle = '',
}) => pushPage<void>(
  context,
  QuestionPage(questionId: questionId, initialTitle: initialTitle),
);

Future<int?> openWriteAnswer(
  BuildContext context, {
  required int questionId,
  String questionTitle = '',
  int? existingAnswerId,
}) => pushPage<int>(
  context,
  WriteAnswerPage(
    questionId: questionId,
    questionTitle: questionTitle,
    existingAnswerId: existingAnswerId,
  ),
);

Future<void> openPeople(
  BuildContext context, {
  required String tokenOrId,
  String initialName = '',
}) => pushPage<void>(
  context,
  PeoplePage(tokenOrId: tokenOrId, initialName: initialName),
);

Future<void> openComments(
  BuildContext context, {
  required ZhihuItemType contentType,
  required int contentId,
  int totalCount = 0,
  String? anchorCommentId,
}) => pushPage<void>(
  context,
  CommentPage(
    contentType: contentType,
    contentId: contentId,
    totalCount: totalCount,
    anchorCommentId: anchorCommentId,
  ),
);

Future<void> openChildComments(
  BuildContext context, {
  required ZhihuComment rootComment,
  required ZhihuItemType contentType,
  required int contentId,
  String? anchorCommentId,
  ZhihuComment? initialAnchorComment,
}) => pushPage<void>(
  context,
  ChildCommentPage(
    rootComment: rootComment,
    contentType: contentType,
    contentId: contentId,
    anchorCommentId: anchorCommentId,
    initialAnchorComment: initialAnchorComment,
  ),
);

Future<void> openImageViewer(
  BuildContext context,
  List<String> urls,
  int index,
) => pushPage<void>(context, ImageViewerPage(urls: urls, initialIndex: index));

Future<void> openWebPage(
  BuildContext context,
  String url, {
  String title = '网页',
}) => pushPage<void>(context, WebPage(url: url, title: title));

/// 打开知乎视频原生播放页（自动解析最高清 mp4 直链）。
Future<void> openZhihuVideo(
  BuildContext context, {
  required String videoId,
  String title = '',
  String coverUrl = '',
  int contentId = 0,
  ZhihuItemType contentType = ZhihuItemType.answer,
  String shareUrl = '',
}) => pushPage<void>(
  context,
  ZhihuVideoPage(
    videoId: videoId,
    title: title,
    coverUrl: coverUrl,
    contentId: contentId,
    contentType: contentType,
    shareUrl: shareUrl,
  ),
);

Future<bool?> openRiskControlVerify(BuildContext context, String url) =>
    pushPage<bool>(context, RiskControlVerifyPage(url: url));

/// 打开任意信息流卡片条目。
Future<void> openFeedItem(
  BuildContext context,
  ZhihuFeedItem item, {
  List<ZhihuFeedItem> queue = const [],
  int index = -1,
  bool sameQuestionQueue = false,
  String? questionNextUrl,
  String questionSortBy = 'default',
}) async {
  if (item.type == ZhihuItemType.member) {
    await openPeople(
      context,
      tokenOrId: item.author.tokenOrId,
      initialName: item.author.name,
    );
    return;
  }
  if (item.type == ZhihuItemType.question) {
    await openQuestion(
      context,
      item.questionId > 0 ? item.questionId : item.id,
      initialTitle: item.title,
    );
    return;
  }
  if (item.type == ZhihuItemType.video) {
    final src = item.url.isNotEmpty
        ? item.url
        : (item.id > 0 ? 'https://www.zhihu.com/video/${item.id}' : '');
    if (src.isNotEmpty) {
      final target = resolveZhihuLink(src);
      await openZhihuVideo(
        context,
        videoId: target is ZhihuVideoTarget ? target.videoId : '${item.id}',
        title: item.title,
        coverUrl: item.thumbnailUrl,
        contentId: item.id,
        shareUrl: src,
      );
      return;
    }
  }
  if (item.id > 0) {
    await openArticle(
      context,
      type: item.type,
      id: item.id,
      initialTitle: item.title,
      initialQuestionId: item.questionId,
      readingQueue: queue,
      queueIndex: index,
      sameQuestionQueue: sameQuestionQueue,
      questionNextUrl: questionNextUrl,
      questionSortBy: questionSortBy,
    );
    return;
  }
  if (item.url.isNotEmpty) {
    await openZhihuUrl(context, item.url);
  }
}

/// 统一站内链接路由分发（优先解析为原生知乎页面，其余交给内置网页）。
Future<void> openZhihuUrl(BuildContext context, String rawUrl) async {
  final target = resolveZhihuLink(rawUrl);
  if (target == null) {
    if (rawUrl.startsWith('http://') || rawUrl.startsWith('https://')) {
      await openWebPage(context, rawUrl);
    }
    return;
  }
  switch (target) {
    case ZhihuAnswerTarget(:final answerId, :final questionId, :final title):
      await openArticle(
        context,
        type: ZhihuItemType.answer,
        id: answerId,
        initialTitle: title,
        initialQuestionId: questionId,
      );
    case ZhihuArticleTarget(:final articleId, :final title):
      await openArticle(
        context,
        type: ZhihuItemType.article,
        id: articleId,
        initialTitle: title,
      );
    case ZhihuQuestionTarget(:final questionId, :final title):
      await openQuestion(context, questionId, initialTitle: title);
    case ZhihuPinTarget(:final pinId):
      await openArticle(context, type: ZhihuItemType.pin, id: pinId);
    case ZhihuPersonTarget(:final tokenOrId, :final name):
      await openPeople(context, tokenOrId: tokenOrId, initialName: name);
    case ZhihuTopicTarget(:final topicId, :final name):
      await openTopic(context, topicId, name: name);
    case ZhihuSearchTarget(:final query):
      await openSearch(context, initialQuery: query);
    case ZhihuCollectionTarget(:final collectionId):
      await openCollectionDetail(
        context,
        collectionId: collectionId,
        title: '收藏夹',
      );
    case ZhihuCommentTarget(:final commentId, :final parent):
      final (ZhihuItemType? contentType, int contentId) = switch (parent) {
        ZhihuAnswerTarget(:final answerId) => (ZhihuItemType.answer, answerId),
        ZhihuArticleTarget(:final articleId) => (
          ZhihuItemType.article,
          articleId,
        ),
        ZhihuPinTarget(:final pinId) => (ZhihuItemType.pin, pinId),
        ZhihuQuestionTarget(:final questionId) => (
          ZhihuItemType.question,
          questionId,
        ),
        _ => (null, 0),
      };
      if (contentType != null && contentId > 0) {
        await openComments(
          context,
          contentType: contentType,
          contentId: contentId,
          anchorCommentId: commentId.isNotEmpty ? commentId : null,
        );
      }
    case ZhihuVideoTarget(:final videoId):
      await openZhihuVideo(context, videoId: videoId, shareUrl: rawUrl);
    case ZhihuHomeTarget():
      break;
  }
}

/// 卡片内直接赞同 / 反对（踩）：乐观更新 + 触觉反馈 + 失败回滚。
Future<void> voteFeedItem(
  BuildContext context,
  ZhihuFeedItem item,
  VoteState desired,
  void Function(ZhihuFeedItem updated) applyUpdate,
) async {
  if (!context.read<AccountStore>().isLoggedIn) {
    showBifuToast(context, '请先登录后再投票');
    return;
  }
  if (item.id <= 0) return;
  final nextState = item.voteState == desired ? VoteState.neutral : desired;
  final delta =
      (nextState == VoteState.up ? 1 : 0) -
      (item.voteState == VoteState.up ? 1 : 0);
  if (nextState == VoteState.up) HapticFeedback.lightImpact();
  applyUpdate(
    item.copyWith(
      voteState: nextState,
      voteupCount: (item.voteupCount + delta).clamp(0, 1 << 30),
    ),
  );
  try {
    await context.read<ZhihuRepo>().voteContent(
      type: item.type,
      id: item.id,
      targetState: nextState,
    );
  } on Object catch (e) {
    applyUpdate(item);
    if (context.mounted) {
      showBifuToast(context, cleanError(e), level: BannerLevel.error);
    }
  }
}

/// 卡片「更多 / 长按」快捷操作弹窗（屏蔽作者、按关键词屏蔽、复制链接、分享）。
Future<void> showFeedCardMenu(
  BuildContext context,
  ZhihuFeedItem item, {
  VoidCallback? onRemoved,
}) async {
  final choice = await showBifuChoices<String>(
    context,
    title: item.title.isEmpty ? '内容操作' : item.title,
    choices: [
      if (item.questionId > 0)
        const BifuChoice(value: 'question', label: '查看所属问题'),
      if (item.url.isNotEmpty) const BifuChoice(value: 'copy', label: '复制链接'),
      if (item.url.isNotEmpty) const BifuChoice(value: 'share', label: '分享'),
      const BifuChoice(value: 'block_kw', label: '添加屏蔽词…'),
      if (item.author.id.isNotEmpty || item.author.name.isNotEmpty)
        BifuChoice(
          value: 'block_user',
          label: '屏蔽作者「${item.author.name}」',
          destructive: true,
        ),
    ],
  );
  if (!context.mounted || choice == null) return;
  switch (choice) {
    case 'question':
      await openQuestion(context, item.questionId, initialTitle: item.title);
    case 'copy':
      await Clipboard.setData(ClipboardData(text: item.url));
      if (context.mounted) showBifuToast(context, '链接已复制');
    case 'share':
      await NativeChannels.shareText('${item.title}\n${item.url}');
    case 'block_kw':
      final kw = await showBifuInputDialog(
        context,
        title: '添加屏蔽词',
        initial: item.title.length > 10
            ? item.title.substring(0, 10)
            : item.title,
        hint: '输入要屏蔽的词语',
      );
      if (kw != null && kw.isNotEmpty && context.mounted) {
        await context.read<FilterEngine>().addKeyword(kw);
        onRemoved?.call();
        if (context.mounted) showBifuToast(context, '已屏蔽关键词「$kw」');
      }
    case 'block_user':
      await context.read<FilterEngine>().blockUser(
        item.author.id.isNotEmpty ? item.author.id : item.author.urlToken,
        item.author.name,
      );
      onRemoved?.call();
      if (context.mounted) showBifuToast(context, '已屏蔽用户「${item.author.name}」');
  }
}
