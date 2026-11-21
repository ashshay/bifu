import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

class BlockedKeywordRule {
  const BlockedKeywordRule({
    required this.id,
    required this.keyword,
    required this.isRegex,
    required this.createdAt,
  });

  final int id;
  final String keyword;
  final bool isRegex;
  final int createdAt;

  Map<String, dynamic> toJson() => {
    'keyword': keyword,
    'is_regex': isRegex,
    'created_at': createdAt,
  };
}

class BlockedEntity {
  const BlockedEntity({
    required this.id,
    required this.name,
    required this.createdAt,
  });

  final String id;
  final String name;
  final int createdAt;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'created_at': createdAt,
  };
}

class BlockedFeedLog {
  const BlockedFeedLog({
    required this.id,
    required this.title,
    required this.reason,
    required this.url,
    required this.createdAt,
  });

  final int id;
  final String title;
  final String reason;
  final String url;
  final int createdAt;
}

class BifuHistoryEntry {
  const BifuHistoryEntry({
    required this.contentKey,
    required this.type,
    required this.contentId,
    required this.questionId,
    required this.title,
    required this.authorName,
    this.authorAvatar = '',
    required this.excerpt,
    required this.visitedAt,
  });

  final String contentKey;
  final String type;
  final int contentId;
  final int questionId;
  final String title;
  final String authorName;
  final String authorAvatar;
  final String excerpt;
  final int visitedAt;
}

/// 本地 SQLite 存储（屏蔽规则、屏蔽记录、已读去重、本地浏览历史、搜索历史）。
class LocalDb {
  LocalDb._(this._db);

  final Database? _db;

  // 纯 Dart 单测无 SQLite 插件时的内存降级存储。
  final List<BlockedKeywordRule> _memKeywords = [];
  final Map<String, BlockedEntity> _memUsers = {};
  final Map<String, BlockedEntity> _memTopics = {};
  final List<BlockedFeedLog> _memLogs = [];
  final Set<String> _memRead = {};
  final Map<String, BifuHistoryEntry> _memHistory = {};
  final List<String> _memSearch = [];
  int _memAutoId = 1;

  factory LocalDb.inMemory() => LocalDb._(null);

  static Future<LocalDb> open() async {
    final dir = await getDatabasesPath();
    final dbPath = p.join(dir, 'bifu_local.db');
    final db = await openDatabase(
      dbPath,
      version: 2,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE blocked_keywords (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            keyword TEXT NOT NULL UNIQUE,
            is_regex INTEGER NOT NULL DEFAULT 0,
            created_at INTEGER NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE blocked_users (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            created_at INTEGER NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE blocked_topics (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            created_at INTEGER NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE blocked_feed_history (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            title TEXT NOT NULL,
            reason TEXT NOT NULL,
            url TEXT NOT NULL,
            created_at INTEGER NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE read_contents (
            content_key TEXT PRIMARY KEY,
            opened_at INTEGER NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE local_history (
            content_key TEXT PRIMARY KEY,
            type TEXT NOT NULL,
            content_id INTEGER NOT NULL,
            question_id INTEGER NOT NULL DEFAULT 0,
            title TEXT NOT NULL,
            author_name TEXT NOT NULL,
            author_avatar TEXT NOT NULL DEFAULT '',
            excerpt TEXT NOT NULL,
            visited_at INTEGER NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE search_history (
            query TEXT PRIMARY KEY,
            updated_at INTEGER NOT NULL
          )
        ''');
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute(
            "ALTER TABLE local_history ADD COLUMN author_avatar TEXT NOT NULL DEFAULT ''",
          );
        }
      },
    );
    return LocalDb._(db);
  }

  Future<List<BlockedKeywordRule>> getBlockedKeywords() async {
    final db = _db;
    if (db == null) return List.unmodifiable(_memKeywords);
    final rows = await db.query('blocked_keywords', orderBy: 'created_at DESC');
    return rows
        .map(
          (r) => BlockedKeywordRule(
            id: (r['id'] as num).toInt(),
            keyword: r['keyword'] as String,
            isRegex: (r['is_regex'] as num).toInt() == 1,
            createdAt: (r['created_at'] as num).toInt(),
          ),
        )
        .toList();
  }

  Future<void> addBlockedKeyword(String keyword, {bool isRegex = false}) async {
    final clean = keyword.trim();
    if (clean.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final db = _db;
    if (db == null) {
      _memKeywords.removeWhere((k) => k.keyword == clean);
      _memKeywords.insert(
        0,
        BlockedKeywordRule(
          id: _memAutoId++,
          keyword: clean,
          isRegex: isRegex,
          createdAt: now,
        ),
      );
      return;
    }
    await db.insert('blocked_keywords', {
      'keyword': clean,
      'is_regex': isRegex ? 1 : 0,
      'created_at': now,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> removeBlockedKeyword(String keyword) async {
    final db = _db;
    if (db == null) {
      _memKeywords.removeWhere((k) => k.keyword == keyword);
      return;
    }
    await db.delete(
      'blocked_keywords',
      where: 'keyword = ?',
      whereArgs: [keyword],
    );
  }

  Future<List<BlockedEntity>> getBlockedUsers() async {
    final db = _db;
    if (db == null) return _memUsers.values.toList();
    final rows = await db.query('blocked_users', orderBy: 'created_at DESC');
    return rows
        .map(
          (r) => BlockedEntity(
            id: r['id'] as String,
            name: r['name'] as String,
            createdAt: (r['created_at'] as num).toInt(),
          ),
        )
        .toList();
  }

  Future<void> addBlockedUser(String id, String name) async {
    if (id.trim().isEmpty && name.trim().isEmpty) return;
    final key = id.trim().isNotEmpty ? id.trim() : name.trim();
    final now = DateTime.now().millisecondsSinceEpoch;
    final db = _db;
    if (db == null) {
      _memUsers[key] = BlockedEntity(id: key, name: name, createdAt: now);
      return;
    }
    await db.insert('blocked_users', {
      'id': key,
      'name': name,
      'created_at': now,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> removeBlockedUser(String id) async {
    final db = _db;
    if (db == null) {
      _memUsers.remove(id);
      return;
    }
    await db.delete('blocked_users', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<BlockedEntity>> getBlockedTopics() async {
    final db = _db;
    if (db == null) return _memTopics.values.toList();
    final rows = await db.query('blocked_topics', orderBy: 'created_at DESC');
    return rows
        .map(
          (r) => BlockedEntity(
            id: r['id'] as String,
            name: r['name'] as String,
            createdAt: (r['created_at'] as num).toInt(),
          ),
        )
        .toList();
  }

  Future<void> addBlockedTopic(String id, String name) async {
    if (id.trim().isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final db = _db;
    if (db == null) {
      _memTopics[id] = BlockedEntity(id: id, name: name, createdAt: now);
      return;
    }
    await db.insert('blocked_topics', {
      'id': id,
      'name': name,
      'created_at': now,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> removeBlockedTopic(String id) async {
    final db = _db;
    if (db == null) {
      _memTopics.remove(id);
      return;
    }
    await db.delete('blocked_topics', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> recordBlockedFeed(String title, String reason, String url) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final db = _db;
    if (db == null) {
      _memLogs.insert(
        0,
        BlockedFeedLog(
          id: _memAutoId++,
          title: title,
          reason: reason,
          url: url,
          createdAt: now,
        ),
      );
      if (_memLogs.length > 300) _memLogs.removeLast();
      return;
    }
    await db.insert('blocked_feed_history', {
      'title': title,
      'reason': reason,
      'url': url,
      'created_at': now,
    });
    // 保持日志轻量（最多保留 300 条）。
    await db.execute('''
      DELETE FROM blocked_feed_history WHERE id NOT IN (
        SELECT id FROM blocked_feed_history ORDER BY created_at DESC LIMIT 300
      )
    ''');
  }

  Future<List<BlockedFeedLog>> getBlockedFeedLogs() async {
    final db = _db;
    if (db == null) return List.unmodifiable(_memLogs);
    final rows = await db.query(
      'blocked_feed_history',
      orderBy: 'created_at DESC',
      limit: 200,
    );
    return rows
        .map(
          (r) => BlockedFeedLog(
            id: (r['id'] as num).toInt(),
            title: r['title'] as String,
            reason: r['reason'] as String,
            url: r['url'] as String,
            createdAt: (r['created_at'] as num).toInt(),
          ),
        )
        .toList();
  }

  Future<void> clearBlockedFeedLogs() async {
    final db = _db;
    if (db == null) {
      _memLogs.clear();
      return;
    }
    await db.delete('blocked_feed_history');
  }

  Future<void> markContentRead(String contentKey) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final db = _db;
    if (db == null) {
      _memRead.add(contentKey);
      return;
    }
    await db.insert('read_contents', {
      'content_key': contentKey,
      'opened_at': now,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<Set<String>> loadReadKeys() async {
    final db = _db;
    if (db == null) return Set.from(_memRead);
    final rows = await db.query('read_contents', columns: ['content_key']);
    return rows.map((r) => r['content_key'] as String).toSet();
  }

  Future<void> addLocalHistory(BifuHistoryEntry entry) async {
    final db = _db;
    if (db == null) {
      _memHistory[entry.contentKey] = entry;
      return;
    }
    await db.insert('local_history', {
      'content_key': entry.contentKey,
      'type': entry.type,
      'content_id': entry.contentId,
      'question_id': entry.questionId,
      'title': entry.title,
      'author_name': entry.authorName,
      'author_avatar': entry.authorAvatar,
      'excerpt': entry.excerpt,
      'visited_at': entry.visitedAt,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<List<BifuHistoryEntry>> getLocalHistory({int limit = 150}) async {
    final db = _db;
    if (db == null) {
      final list = _memHistory.values.toList()
        ..sort((a, b) => b.visitedAt.compareTo(a.visitedAt));
      return list.take(limit).toList();
    }
    final rows = await db.query(
      'local_history',
      orderBy: 'visited_at DESC',
      limit: limit,
    );
    return rows
        .map(
          (r) => BifuHistoryEntry(
            contentKey: r['content_key'] as String,
            type: r['type'] as String,
            contentId: (r['content_id'] as num).toInt(),
            questionId: (r['question_id'] as num).toInt(),
            title: r['title'] as String,
            authorName: r['author_name'] as String,
            authorAvatar: (r['author_avatar'] ?? '').toString(),
            excerpt: r['excerpt'] as String,
            visitedAt: (r['visited_at'] as num).toInt(),
          ),
        )
        .toList();
  }

  Future<void> removeLocalHistory(String contentKey) async {
    final db = _db;
    if (db == null) {
      _memHistory.remove(contentKey);
      return;
    }
    await db.delete(
      'local_history',
      where: 'content_key = ?',
      whereArgs: [contentKey],
    );
  }

  Future<void> clearLocalHistory() async {
    final db = _db;
    if (db == null) {
      _memHistory.clear();
      return;
    }
    await db.delete('local_history');
  }

  Future<List<String>> getSearchHistory() async {
    final db = _db;
    if (db == null) return List.unmodifiable(_memSearch);
    final rows = await db.query(
      'search_history',
      orderBy: 'updated_at DESC',
      limit: 30,
    );
    return rows.map((r) => r['query'] as String).toList();
  }

  Future<void> addSearchQuery(String query) async {
    final q = query.trim();
    if (q.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final db = _db;
    if (db == null) {
      _memSearch.remove(q);
      _memSearch.insert(0, q);
      return;
    }
    await db.insert('search_history', {
      'query': q,
      'updated_at': now,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> clearSearchHistory() async {
    final db = _db;
    if (db == null) {
      _memSearch.clear();
      return;
    }
    await db.delete('search_history');
  }
}
