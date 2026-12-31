import 'package:bifu/core/comment_tree.dart';
import 'package:bifu/data/models.dart';
import 'package:flutter_test/flutter_test.dart';

const _rootAuthor = ZhihuAuthor(id: 'lz', name: '楼主');
const _alice = ZhihuAuthor(id: 'a', name: 'Alice');
const _bob = ZhihuAuthor(id: 'b', name: 'Bob');
const _carol = ZhihuAuthor(id: 'c', name: 'Carol');

ZhihuComment _c(
  String id, {
  ZhihuAuthor author = _alice,
  String replyCommentId = '',
  ZhihuAuthor? replyToAuthor,
  int createdTime = 0,
  String text = '',
}) => ZhihuComment(
  id: id,
  contentHtml: text.isEmpty ? id : text,
  plainText: text.isEmpty ? id : text,
  author: author,
  replyCommentId: replyCommentId,
  replyToAuthor: replyToAuthor,
  createdTime: createdTime,
);

List<ThreadedCommentItem> _items(CommentTreeResult r) =>
    r.entries.whereType<ThreadedCommentItem>().toList();

void main() {
  group('CommentTreeBuilder 核心建树与展平', () {
    test('支持乱序到达归位、多级缩进与连续卡片 groupPosition 标记', () {
      final res = CommentTreeBuilder.build(
        rootCommentId: 'root',
        rootAuthor: _rootAuthor,
        orderBy: 'ts',
        rawComments: [
          // 故意把子孙放到父节点前面
          _c('n1-1-1', author: _carol, replyCommentId: 'n1-1', replyToAuthor: _bob, createdTime: 30),
          _c('n2', author: _bob, createdTime: 50),
          _c('n1-1', author: _bob, replyCommentId: 'n1', replyToAuthor: _alice, createdTime: 20),
          _c('n1', author: _alice, createdTime: 10),
        ],
      );

      final items = _items(res);
      expect(items.map((e) => e.comment.id).toList(), [
        'n1',
        'n1-1',
        'n1-1-1',
        'n2',
      ]);
      expect(items[0].depth, 0);
      expect(items[0].ancestorIds, isEmpty);
      expect(items[0].groupPosition, ThreadGroupPosition.first);

      expect(items[1].depth, 1);
      expect(items[1].ancestorIds, ['n1']);
      expect(items[1].groupPosition, ThreadGroupPosition.middle);
      expect(items[1].showReplyTo, isFalse);

      expect(items[2].depth, 2);
      expect(items[2].ancestorIds, ['n1', 'n1-1']);
      expect(items[2].groupPosition, ThreadGroupPosition.last);
      expect(items[2].showReplyTo, isFalse);

      expect(items[3].depth, 0);
      expect(items[3].groupPosition, ThreadGroupPosition.single);
    });

    test('屏蔽父节点时静默上提子节点并强制显示 ▸ 回复对象，不留占位行', () {
      final res = CommentTreeBuilder.build(
        rootCommentId: 'root',
        rootAuthor: _rootAuthor,
        orderBy: 'ts',
        rawComments: [
          _c('p', author: _alice, createdTime: 10),
          _c('blocked', author: _bob, replyCommentId: 'p', replyToAuthor: _alice, createdTime: 20),
          _c('child', author: _carol, replyCommentId: 'blocked', replyToAuthor: _bob, createdTime: 30),
          _c('grand', author: _alice, replyCommentId: 'child', replyToAuthor: _carol, createdTime: 40),
        ],
        isBlocked: (c) => c.id == 'blocked',
      );

      final items = _items(res);
      expect(res.hiddenByBlockCount, 1);
      expect(items.map((e) => e.comment.id).toList(), ['p', 'child', 'grand']);

      // child 上提到 p 下方，depth 为 1，且 parentPromoted=true 强制显示回复对象。
      expect(items[1].depth, 1);
      expect(items[1].ancestorIds, ['p']);
      expect(items[1].parentPromoted, isTrue);
      expect(items[1].showReplyTo, isTrue);

      // grand 紧跟在未屏蔽的 child 下方，隐藏冗余 ▸ 回复对象。
      expect(items[2].depth, 2);
      expect(items[2].parentPromoted, isFalse);
      expect(items[2].showReplyTo, isFalse);
    });

    test('紧邻真实父节点隐藏 ▸ 回复对象；隔开兄弟子树时保留 ▸ 回复对象', () {
      final res = CommentTreeBuilder.build(
        rootCommentId: 'root',
        rootAuthor: _rootAuthor,
        orderBy: 'ts',
        rawComments: [
          _c('p', author: _alice, createdTime: 10),
          _c('b1', author: _bob, replyCommentId: 'p', replyToAuthor: _alice, createdTime: 20),
          _c('b1-c', author: _carol, replyCommentId: 'b1', replyToAuthor: _bob, createdTime: 25),
          _c('b2', author: _rootAuthor, replyCommentId: 'p', replyToAuthor: _alice, createdTime: 30),
        ],
      );

      final items = _items(res);
      expect(items.map((e) => e.comment.id).toList(), ['p', 'b1', 'b1-c', 'b2']);
      expect(items[1].showReplyTo, isFalse); // b1 紧跟 p
      expect(items[2].showReplyTo, isFalse); // b1-c 紧跟 b1
      expect(items[3].showReplyTo, isTrue); // b2 前面隔了 b1-c，保留 ▸ Alice
    });

    test('孤儿节点挂顶层并保留 ▸ 回复对象；父节点后续合并后自动归位', () {
      final partial = CommentTreeBuilder.build(
        rootCommentId: 'root',
        rootAuthor: _rootAuthor,
        rawComments: [
          _c('orphan', author: _bob, replyCommentId: 'missing-parent', replyToAuthor: _alice, createdTime: 20),
        ],
      );
      final o = _items(partial).single;
      expect(o.depth, 0);
      expect(o.isOrphan, isTrue);
      expect(o.showReplyTo, isTrue);

      final complete = CommentTreeBuilder.build(
        rootCommentId: 'root',
        rootAuthor: _rootAuthor,
        rawComments: [
          _c('orphan', author: _bob, replyCommentId: 'missing-parent', replyToAuthor: _alice, createdTime: 20),
          _c('missing-parent', author: _alice, createdTime: 10),
        ],
      );
      final items = _items(complete);
      expect(items.map((e) => e.comment.id).toList(), ['missing-parent', 'orphan']);
      expect(items[1].depth, 1);
      expect(items[1].isOrphan, isFalse);
      expect(items[1].showReplyTo, isFalse);
    });

    test('孤立环路自动破环不死循环', () {
      final res = CommentTreeBuilder.build(
        rootCommentId: 'root',
        rootAuthor: _rootAuthor,
        rawComments: [
          _c('x', replyCommentId: 'y', createdTime: 10),
          _c('y', replyCommentId: 'x', createdTime: 20),
        ],
      );
      final items = _items(res);
      expect(items.length, 2);
      expect(items.first.depth, 0);
      expect(items.first.isOrphan, isTrue);
    });

    test('score 排序顶层保持热度顺序、分支内按时间正序；ts 排序全树时间正序', () {
      final raw = [
        _c('hot-first', createdTime: 500),
        _c('hot-second', createdTime: 100),
        _c('child-late', replyCommentId: 'hot-first', createdTime: 900),
        _c('child-early', replyCommentId: 'hot-first', createdTime: 600),
      ];

      final byScore = _items(
        CommentTreeBuilder.build(
          rootCommentId: 'root',
          rootAuthor: _rootAuthor,
          orderBy: 'score',
          rawComments: raw,
        ),
      );
      expect(byScore.map((e) => e.comment.id).toList(), [
        'hot-first',
        'child-early',
        'child-late',
        'hot-second',
      ]);

      final byTs = _items(
        CommentTreeBuilder.build(
          rootCommentId: 'root',
          rootAuthor: _rootAuthor,
          orderBy: 'ts',
          rawComments: raw,
        ),
      );
      expect(byTs.map((e) => e.comment.id).toList(), [
        'hot-second',
        'hot-first',
        'child-early',
        'child-late',
      ]);
    });

    test('折叠态隐藏所有子孙并准确统计 hiddenDescendantCount', () {
      final res = CommentTreeBuilder.build(
        rootCommentId: 'root',
        rootAuthor: _rootAuthor,
        orderBy: 'ts',
        collapsedIds: const {'n1'},
        rawComments: [
          _c('n1', createdTime: 10),
          _c('n1-1', replyCommentId: 'n1', createdTime: 20),
          _c('n1-1-1', replyCommentId: 'n1-1', createdTime: 30),
          _c('n2', createdTime: 40),
        ],
      );

      final items = _items(res);
      expect(items.map((e) => e.comment.id).toList(), ['n1', 'n2']);
      expect(items[0].isCollapsed, isTrue);
      expect(items[0].hiddenDescendantCount, 2);
      expect(items[0].groupPosition, ThreadGroupPosition.single);
    });

    test('超过 maxVisualDepth 收为 ContinueThreadEntry，钻取后全宽展开并支持锚点聚焦', () {
      // 构造 0..7 共 8 层链式对话
      final raw = <ZhihuComment>[
        for (var d = 0; d <= 7; d++)
          _c(
            'd$d',
            replyCommentId: d == 0 ? '' : 'd${d - 1}',
            replyToAuthor: d == 0 ? _rootAuthor : _alice,
            createdTime: (d + 1) * 10,
          ),
      ];

      final res = CommentTreeBuilder.build(
        rootCommentId: 'root',
        rootAuthor: _rootAuthor,
        orderBy: 'ts',
        maxVisualDepth: 5,
        rawComments: raw,
      );
      // 深度 0..4 可见（共 5 层），深度 5 起收成 ContinueThreadEntry
      expect(res.entries.length, 6);
      expect(res.entries.last, isA<ContinueThreadEntry>());
      final cont = res.entries.last as ContinueThreadEntry;
      expect(cont.parentComment.id, 'd4');
      expect(cont.hiddenCount, 3);
      expect(cont.depth, 5);
      expect(cont.ancestorIds, ['d0', 'd1', 'd2', 'd3', 'd4']);
      expect(cont.groupPosition, ThreadGroupPosition.last);

      // 钻取到 d4：d5..d7 相对深度重排为 0..2
      final focused = CommentTreeBuilder.build(
        rootCommentId: 'root',
        rootAuthor: _rootAuthor,
        orderBy: 'ts',
        maxVisualDepth: 5,
        focusCommentId: 'd4',
        rawComments: raw,
      );
      expect(focused.focusComment?.id, 'd4');
      final fItems = _items(focused);
      expect(fItems.map((e) => e.comment.id).toList(), ['d5', 'd6', 'd7']);
      expect(fItems[0].depth, 0);
      expect(fItems[0].showReplyTo, isFalse);

      // 锚点 d7 在 maxVisualDepth=5 时自动计算钻取焦点栈
      final stack = res.focusStackForAnchor('d7', maxVisualDepth: 5);
      expect(stack, ['d3']);
    });

    test('buildPreviewThreadRows 默认展示更多层（最多 6 条 / 4 级缩进），并支持显式限额', () {
      final sample = [
        _c('p1', createdTime: 10),
        _c('p2', replyCommentId: 'p1', createdTime: 20),
        _c('p3', replyCommentId: 'p2', createdTime: 30),
        _c('p4', replyCommentId: 'p3', createdTime: 40),
      ];
      final rows = CommentTreeBuilder.buildPreviewThreadRows(
        rootCommentId: 'root',
        rootAuthor: _rootAuthor,
        previewComments: sample,
      );
      expect(rows.length, 4);
      expect(rows.map((r) => r.depth).toList(), [0, 1, 2, 3]);

      final capped = CommentTreeBuilder.buildPreviewThreadRows(
        rootCommentId: 'root',
        rootAuthor: _rootAuthor,
        previewComments: sample,
        limit: 3,
        maxDepth: 2,
      );
      expect(capped.length, 3);
      expect(capped.map((r) => r.depth).toList(), [0, 1, 2]);
    });
  });
}
