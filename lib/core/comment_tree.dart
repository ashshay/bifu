import '../data/models.dart';

/// 卡片样式下，同一对话串（深度 0 分支及其所有可见后代）在连续大卡片中的位置。
enum ThreadGroupPosition { single, first, middle, last }

/// 展平后的线程列表条目：评论节点或深层「继续查看此对话」钻取入口。
sealed class ThreadedCommentEntry {
  const ThreadedCommentEntry({
    required this.depth,
    required this.ancestorIds,
    required this.groupPosition,
  });

  /// 当前视角下的相对深度（0 为顶层分支）。
  final int depth;

  /// 左侧多轨祖先竖线对应的节点 ID 列表（从相对深度 0 依次到直接父节点）。
  final List<String> ancestorIds;

  /// 当前行在所属对话串连续圆角卡片中的位置。
  final ThreadGroupPosition groupPosition;

  ThreadedCommentEntry withGroupPosition(ThreadGroupPosition next);
}

/// 展平后的一条线程评论行（包含展开态与折叠态所需的全部信息）。
final class ThreadedCommentItem extends ThreadedCommentEntry {
  const ThreadedCommentItem({
    required this.comment,
    required this.parentId,
    required this.isOrphan,
    required this.parentPromoted,
    required this.showReplyTo,
    required this.isCollapsed,
    required this.hiddenDescendantCount,
    required this.isFloorOwner,
    required this.replyToIsFloorOwner,
    required super.depth,
    required super.ancestorIds,
    required super.groupPosition,
  });

  final ZhihuComment comment;

  /// 在原始未屏蔽树中的直接父节点 ID（若挂在主评论或焦点评论下则为 null）。
  final String? parentId;

  /// 是否为孤儿节点（父回复暂未拉取到、已删除或破环挂回顶层）。
  final bool isOrphan;

  /// 直接父节点被屏蔽后被静默上提到了更上层。
  final bool parentPromoted;

  /// 是否显示 `▸ 回复对象`（紧邻真实父节点时为 false，孤儿/上提/跨兄弟子树时为 true）。
  final bool showReplyTo;

  final bool isCollapsed;

  /// 当前节点下的未屏蔽后代总数（折叠态徽标展示用）。
  final int hiddenDescendantCount;

  final bool isFloorOwner;
  final bool replyToIsFloorOwner;

  @override
  ThreadedCommentItem withGroupPosition(ThreadGroupPosition next) =>
      ThreadedCommentItem(
        comment: comment,
        parentId: parentId,
        isOrphan: isOrphan,
        parentPromoted: parentPromoted,
        showReplyTo: showReplyTo,
        isCollapsed: isCollapsed,
        hiddenDescendantCount: hiddenDescendantCount,
        isFloorOwner: isFloorOwner,
        replyToIsFloorOwner: replyToIsFloorOwner,
        depth: depth,
        ancestorIds: ancestorIds,
        groupPosition: next,
      );
}

/// 超过屏幕舒适缩进上限后，折叠生成的「继续查看此对话 ›」钻取入口。
final class ContinueThreadEntry extends ThreadedCommentEntry {
  const ContinueThreadEntry({
    required this.parentComment,
    required this.hiddenCount,
    required super.depth,
    required super.ancestorIds,
    required super.groupPosition,
  });

  /// 作为下一级钻取新根的父评论。
  final ZhihuComment parentComment;

  /// 被收起的未屏蔽后代总数。
  final int hiddenCount;

  @override
  ContinueThreadEntry withGroupPosition(ThreadGroupPosition next) =>
      ContinueThreadEntry(
        parentComment: parentComment,
        hiddenCount: hiddenCount,
        depth: depth,
        ancestorIds: ancestorIds,
        groupPosition: next,
      );
}

/// 一级评论页内迷你线程预览的单行数据。
class PreviewThreadRow {
  const PreviewThreadRow({
    required this.comment,
    required this.depth,
    required this.showReplyTo,
    required this.isFloorOwner,
    required this.replyToIsFloorOwner,
    required this.ancestorCount,
  });

  final ZhihuComment comment;
  final int depth;
  final bool showReplyTo;
  final bool isFloorOwner;
  final bool replyToIsFloorOwner;
  final int ancestorCount;
}

/// [CommentTreeBuilder.build] 的输出快照。
class CommentTreeResult {
  const CommentTreeResult({
    required this.entries,
    required this.focusComment,
    required this.focusChain,
    required this.ancestorsById,
    required this.depthById,
    required this.visibleCount,
    required this.hiddenByBlockCount,
    required this.nodeById,
  });

  /// 展平后直接交给 `SliverList.builder` 的条目列表。
  final List<ThreadedCommentEntry> entries;

  /// 当前钻取焦点父评论（非钻取态为 null）。
  final ZhihuComment? focusComment;

  /// 钻取焦点链路（从根之下第一个节点到 [focusComment]），未钻取时为空。
  final List<ZhihuComment> focusChain;

  /// 每个未屏蔽节点在完整可见树中的全部祖先 ID（从深度 0 到直接父节点）。
  final Map<String, List<String>> ancestorsById;

  /// 每个未屏蔽节点在完整可见树中的绝对深度（0 为主评直接回复）。
  final Map<String, int> depthById;

  /// 完整可见树中未屏蔽评论总数。
  final int visibleCount;

  /// 被屏蔽规则静默移除的节点数。
  final int hiddenByBlockCount;

  /// 完整可见树中 `id -> ZhihuComment` 映射。
  final Map<String, ZhihuComment> nodeById;

  /// 为锚点定位计算需要压入的钻取焦点栈（确保目标相对深度落在 `[0, maxVisualDepth - 1]`）。
  List<String> focusStackForAnchor(
    String anchorId, {
    required int maxVisualDepth,
  }) {
    final safeMax = maxVisualDepth < 1 ? 1 : maxVisualDepth;
    final depth = depthById[anchorId];
    final ancestors = ancestorsById[anchorId];
    if (depth == null || ancestors == null) return const [];
    if (depth < safeMax) return const [];
    // 需要把相对深度压到 safeMax - 1 内，每隔 safeMax - 1（至少 1）钻一层。
    final step = safeMax > 1 ? safeMax - 1 : 1;
    final stack = <String>[];
    var currentStart = 0;
    while (depth - currentStart >= safeMax) {
      final focusIdx = (currentStart + step - 1).clamp(0, ancestors.length - 1);
      stack.add(ancestors[focusIdx]);
      currentStart = focusIdx + 1;
    }
    return stack;
  }
}

class _MutableNode {
  _MutableNode({
    required this.comment,
    required this.serverIndex,
    required this.rawParentId,
    required this.isOrphan,
  });

  final ZhihuComment comment;
  final int serverIndex;
  String? rawParentId;
  bool isOrphan;
  bool parentPromoted = false;
  final List<_MutableNode> rawChildren = [];
  final List<_MutableNode> visibleChildren = [];
  int totalDescendants = 0;
  int absDepth = 0;
  List<String> absAncestors = const [];
}

/// 纯 Dart 评论树建树、屏蔽静默上提、排序、钻取截断与 DFS 前序展平引擎。
abstract final class CommentTreeBuilder {
  /// 手机窄屏舒适缩进上限（5 层，第 6 层起收为「继续查看此对话」）。
  static const int phoneMaxDepth = 5;

  /// 平板 / 宽右栏舒适缩进上限（7 层，第 8 层起收为「继续查看此对话」）。
  static const int tabletMaxDepth = 7;

  static int maxDepthForWidth(double width) =>
      width >= 520 ? tabletMaxDepth : phoneMaxDepth;

  static CommentTreeResult build({
    required List<ZhihuComment> rawComments,
    required String rootCommentId,
    required ZhihuAuthor rootAuthor,
    String orderBy = 'score',
    int maxVisualDepth = phoneMaxDepth,
    Set<String> collapsedIds = const {},
    String? focusCommentId,
    bool Function(ZhihuComment comment)? isBlocked,
  }) {
    final safeMaxDepth = maxVisualDepth < 1 ? 1 : maxVisualDepth;

    // 1. 去重并保留首次出现的服务端顺序索引。
    final nodesById = <String, _MutableNode>{};
    final orderedNodes = <_MutableNode>[];
    final cleanRootId = rootCommentId.trim();
    for (final c in rawComments) {
      if (c.id.isEmpty || nodesById.containsKey(c.id)) continue;
      final replyId = c.replyCommentId.trim();
      final pointsToRoot =
          replyId.isEmpty || replyId == '0' || replyId == cleanRootId || replyId == c.id;
      final node = _MutableNode(
        comment: c,
        serverIndex: orderedNodes.length,
        rawParentId: pointsToRoot ? null : replyId,
        isOrphan: false,
      );
      nodesById[c.id] = node;
      orderedNodes.add(node);
    }

    // 2. 建原始父子链接；父节点不在已加载集合中的标为孤儿并挂到顶层。
    final rawRoots = <_MutableNode>[];
    for (final node in orderedNodes) {
      final pid = node.rawParentId;
      if (pid == null) {
        rawRoots.add(node);
      } else {
        final parent = nodesById[pid];
        if (parent == null || identical(parent, node)) {
          node.rawParentId = null;
          node.isOrphan = true;
          rawRoots.add(node);
        } else {
          parent.rawChildren.add(node);
        }
      }
    }

    // 3. 检测并打破纯孤立环路（若存在 A -> B -> A 没有通向根的路径）。
    final reachable = <String>{};
    void markReachable(_MutableNode node) {
      final stack = <_MutableNode>[node];
      while (stack.isNotEmpty) {
        final cur = stack.removeLast();
        if (!reachable.add(cur.comment.id)) continue;
        for (final child in cur.rawChildren) {
          stack.add(child);
        }
      }
    }

    for (final r in rawRoots) {
      markReachable(r);
    }
    if (reachable.length < orderedNodes.length) {
      for (final node in orderedNodes) {
        if (reachable.contains(node.comment.id)) continue;
        final pid = node.rawParentId;
        if (pid != null) {
          nodesById[pid]?.rawChildren.remove(node);
        }
        node.rawParentId = null;
        node.isOrphan = true;
        rawRoots.add(node);
        markReachable(node);
      }
    }

    // 4. 屏蔽静默上提：命中 isBlocked 的节点不输出，其子节点挂到最近未屏蔽祖先并标记 parentPromoted。
    final visibleRoots = <_MutableNode>[];
    final visibleById = <String, _MutableNode>{};
    var hiddenByBlockCount = 0;

    void pruneAndAttach(
      _MutableNode node,
      _MutableNode? effectiveParent, {
      required bool promotedFromBlocked,
    }) {
      final blocked = isBlocked != null && isBlocked(node.comment);
      if (blocked) {
        hiddenByBlockCount++;
        for (final child in node.rawChildren) {
          pruneAndAttach(child, effectiveParent, promotedFromBlocked: true);
        }
        return;
      }
      if (promotedFromBlocked) {
        node.parentPromoted = true;
      }
      visibleById[node.comment.id] = node;
      if (effectiveParent == null) {
        visibleRoots.add(node);
      } else {
        effectiveParent.visibleChildren.add(node);
      }
      for (final child in node.rawChildren) {
        pruneAndAttach(child, node, promotedFromBlocked: false);
      }
    }

    for (final root in rawRoots) {
      pruneAndAttach(root, null, promotedFromBlocked: false);
    }

    // 5. 计算可见树绝对深度、祖先链与后代总数。
    final ancestorsById = <String, List<String>>{};
    final depthById = <String, int>{};
    final nodeById = <String, ZhihuComment>{};

    int computeMeta(_MutableNode node, int depth, List<String> ancestors) {
      node.absDepth = depth;
      node.absAncestors = ancestors;
      ancestorsById[node.comment.id] = ancestors;
      depthById[node.comment.id] = depth;
      nodeById[node.comment.id] = node.comment;
      final childAncestors = [...ancestors, node.comment.id];
      var count = 0;
      for (final child in node.visibleChildren) {
        count += 1 + computeMeta(child, depth + 1, childAncestors);
      }
      node.totalDescendants = count;
      return count;
    }

    for (final root in visibleRoots) {
      computeMeta(root, 0, const []);
    }

    // 6. 确定当前钻取视角。
    final _MutableNode? focusNode =
        (focusCommentId != null && focusCommentId.isNotEmpty)
        ? visibleById[focusCommentId]
        : null;
    final focusChain = <ZhihuComment>[];
    if (focusNode != null) {
      for (final aid in focusNode.absAncestors) {
        final an = visibleById[aid];
        if (an != null) focusChain.add(an.comment);
      }
      focusChain.add(focusNode.comment);
    }
    final topLevelNodes = List<_MutableNode>.from(
      focusNode != null ? focusNode.visibleChildren : visibleRoots,
    );

    // 7. 排序：按热度时当前视角顶层分支保留服务端热度顺序，子分支内按时间正序保对话连贯；
    // 按时间时整棵树每一层均按时间正序（同秒按 serverIndex 升序）。
    int compareChrono(_MutableNode a, _MutableNode b) {
      final at = a.comment.createdTime;
      final bt = b.comment.createdTime;
      if (at > 0 && bt > 0 && at != bt) return at.compareTo(bt);
      return a.serverIndex.compareTo(b.serverIndex);
    }

    int compareServer(_MutableNode a, _MutableNode b) =>
        a.serverIndex.compareTo(b.serverIndex);

    topLevelNodes.sort(orderBy == 'ts' ? compareChrono : compareServer);
    void sortChildren(_MutableNode node) {
      if (node.visibleChildren.length > 1) {
        node.visibleChildren.sort(compareChrono);
      }
      for (final child in node.visibleChildren) {
        sortChildren(child);
      }
    }

    for (final node in topLevelNodes) {
      sortChildren(node);
    }

    // 8. DFS 前序展平并按对话串分组打标。
    final flatEntries = <ThreadedCommentEntry>[];

    void emitGroup(_MutableNode topNode) {
      final groupItems = <ThreadedCommentEntry>[];
      String? prevVisibleCommentId;

      void visit(
        _MutableNode node, {
        required int relDepth,
        required List<String> relAncestors,
      }) {
        final c = node.comment;
        final isCollapsed = collapsedIds.contains(c.id);
        final hasReplyTo = c.replyToAuthor != null;
        final directParentVisibleId = node.rawParentId;
        final isDirectChildOfPrev =
            relDepth == 0
                ? (directParentVisibleId == null ||
                      directParentVisibleId == focusNode?.comment.id)
                : (directParentVisibleId != null &&
                      prevVisibleCommentId == directParentVisibleId);

        final showReplyTo =
            hasReplyTo &&
            (node.isOrphan || node.parentPromoted || !isDirectChildOfPrev);

        final isFloorOwner = c.author.isSameUser(rootAuthor);
        final replyToIsFloorOwner =
            c.replyToAuthor != null && c.replyToAuthor!.isSameUser(rootAuthor);

        groupItems.add(
          ThreadedCommentItem(
            comment: c,
            parentId: directParentVisibleId,
            isOrphan: node.isOrphan,
            parentPromoted: node.parentPromoted,
            showReplyTo: showReplyTo,
            isCollapsed: isCollapsed,
            hiddenDescendantCount: node.totalDescendants,
            isFloorOwner: isFloorOwner,
            replyToIsFloorOwner: replyToIsFloorOwner,
            depth: relDepth,
            ancestorIds: relAncestors,
            groupPosition: ThreadGroupPosition.middle,
          ),
        );
        prevVisibleCommentId = c.id;

        if (isCollapsed || node.visibleChildren.isEmpty) return;

        final nextDepth = relDepth + 1;
        final nextAncestors = [...relAncestors, c.id];
        if (nextDepth >= safeMaxDepth) {
          groupItems.add(
            ContinueThreadEntry(
              parentComment: c,
              hiddenCount: node.totalDescendants,
              depth: nextDepth,
              ancestorIds: nextAncestors,
              groupPosition: ThreadGroupPosition.last,
            ),
          );
          return;
        }
        for (final child in node.visibleChildren) {
          visit(child, relDepth: nextDepth, relAncestors: nextAncestors);
        }
      }

      visit(topNode, relDepth: 0, relAncestors: const []);

      if (groupItems.length == 1) {
        flatEntries.add(groupItems.first.withGroupPosition(ThreadGroupPosition.single));
      } else {
        for (var i = 0; i < groupItems.length; i++) {
          final pos = i == 0
              ? ThreadGroupPosition.first
              : (i == groupItems.length - 1
                    ? ThreadGroupPosition.last
                    : ThreadGroupPosition.middle);
          flatEntries.add(groupItems[i].withGroupPosition(pos));
        }
      }
    }

    for (final topNode in topLevelNodes) {
      emitGroup(topNode);
    }

    return CommentTreeResult(
      entries: flatEntries,
      focusComment: focusNode?.comment,
      focusChain: focusChain,
      ancestorsById: ancestorsById,
      depthById: depthById,
      visibleCount: visibleById.length,
      hiddenByBlockCount: hiddenByBlockCount,
      nodeById: nodeById,
    );
  }

  /// 一级评论页楼中楼迷你线程预览行构建（递归展开嵌套 `childComments`，
  /// 最多取前 [limit] 条，最大视觉深度 [maxDepth] 级）。
  static List<PreviewThreadRow> buildPreviewThreadRows({
    required List<ZhihuComment> previewComments,
    required String rootCommentId,
    required ZhihuAuthor rootAuthor,
    int limit = 6,
    int maxDepth = 4,
    bool Function(ZhihuComment comment)? isBlocked,
  }) {
    final flat = <ZhihuComment>[];
    final seen = <String>{};
    void collect(List<ZhihuComment> list) {
      for (final c in list) {
        if (c.id.isNotEmpty && !seen.add(c.id)) continue;
        flat.add(c);
        if (c.childComments.isNotEmpty) {
          collect(c.childComments);
        }
      }
    }

    collect(previewComments);
    if (flat.isEmpty) return const [];
    final result = build(
      rawComments: flat,
      rootCommentId: rootCommentId,
      rootAuthor: rootAuthor,
      orderBy: 'ts',
      maxVisualDepth: 99,
      isBlocked: isBlocked,
    );
    final rows = <PreviewThreadRow>[];
    for (final entry in result.entries) {
      if (entry is! ThreadedCommentItem) continue;
      if (rows.length >= limit) break;
      final clampedDepth = entry.depth.clamp(0, maxDepth);
      rows.add(
        PreviewThreadRow(
          comment: entry.comment,
          depth: clampedDepth,
          showReplyTo: entry.showReplyTo,
          isFloorOwner: entry.isFloorOwner,
          replyToIsFloorOwner: entry.replyToIsFloorOwner,
          ancestorCount: clampedDepth,
        ),
      );
    }
    return rows;
  }
}
