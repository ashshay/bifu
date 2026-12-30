import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'local_db.dart';
import 'models.dart';
import 'settings.dart';

/// 内容屏蔽与过滤引擎：广告、盐选付费、质量阈值、关键词/正则、用户、话题、反向屏蔽及 JSON 导入导出。
class FilterEngine extends ChangeNotifier {
  FilterEngine(this._db, this._settings);

  final LocalDb _db;
  final BifuSettings _settings;

  List<BlockedKeywordRule> _keywords = [];
  List<BlockedEntity> _users = [];
  List<BlockedEntity> _topics = [];
  Set<String> _readKeys = {};
  int _sessionFilteredCount = 0;

  // 白名单（优先级高于黑名单）与每条规则命中计数。
  final List<String> _whitelistKeywords = [];
  final Set<String> _whitelistUsers = {};
  final Map<String, int> _hitCounts = {};
  final Map<String, DateTime> _lastHitAt = {};

  // 预编译索引：避免每条信息流重复编译 RegExp 或 O(N) 线性扫描屏蔽名单。
  List<({String raw, String lower, RegExp? regex})> _compiledKeywords =
      const [];
  Set<String> _blockedUserIds = const {};
  Set<String> _blockedUserNames = const {};
  Map<String, String> _blockedUserNameById = const {};
  Map<String, String> _blockedTopicNameById = const {};

  List<BlockedKeywordRule> get keywords => List.unmodifiable(_keywords);
  List<BlockedEntity> get users => List.unmodifiable(_users);
  List<BlockedEntity> get topics => List.unmodifiable(_topics);
  List<String> get whitelistKeywords => List.unmodifiable(_whitelistKeywords);
  Set<String> get whitelistUsers => Set.unmodifiable(_whitelistUsers);
  Map<String, int> get hitCounts => Map.unmodifiable(_hitCounts);
  Map<String, DateTime> get lastHitAt => Map.unmodifiable(_lastHitAt);
  int get sessionFilteredCount => _sessionFilteredCount;

  int hitCountFor(String reasonKey) => _hitCounts[reasonKey] ?? 0;

  void resetHitCounts() {
    _hitCounts.clear();
    _lastHitAt.clear();
    _sessionFilteredCount = 0;
    notifyListeners();
  }

  void _recordHit(String reason) {
    _hitCounts[reason] = (_hitCounts[reason] ?? 0) + 1;
    _lastHitAt[reason] = DateTime.now();
  }

  void addWhitelistKeyword(String keyword) {
    final trimmed = keyword.trim();
    if (trimmed.isEmpty || _whitelistKeywords.contains(trimmed)) return;
    _whitelistKeywords.add(trimmed);
    notifyListeners();
  }

  void removeWhitelistKeyword(String keyword) {
    if (_whitelistKeywords.remove(keyword)) notifyListeners();
  }

  void addWhitelistUser(String tokenOrId) {
    final trimmed = tokenOrId.trim();
    if (trimmed.isEmpty) return;
    if (_whitelistUsers.add(trimmed)) notifyListeners();
  }

  void removeWhitelistUser(String tokenOrId) {
    if (_whitelistUsers.remove(tokenOrId)) notifyListeners();
  }

  bool isWhitelisted(ZhihuFeedItem item) {
    final a = item.author;
    if (_whitelistUsers.isNotEmpty) {
      if ((a.id.isNotEmpty && _whitelistUsers.contains(a.id)) ||
          (a.urlToken.isNotEmpty && _whitelistUsers.contains(a.urlToken)) ||
          (a.name.isNotEmpty && _whitelistUsers.contains(a.name))) {
        return true;
      }
    }
    if (_whitelistKeywords.isNotEmpty) {
      final text = '${item.title}\n${item.excerpt}\n${a.name}'.toLowerCase();
      for (final kw in _whitelistKeywords) {
        if (kw.isNotEmpty && text.contains(kw.toLowerCase())) {
          return true;
        }
      }
    }
    return false;
  }

  void _rebuildIndexes() {
    _compiledKeywords = [
      for (final rule in _keywords)
        if (rule.isRegex)
          (
            raw: rule.keyword,
            lower: '',
            regex: _tryCompileRegex(rule.keyword),
          )
        else
          (
            raw: rule.keyword,
            lower: rule.keyword.toLowerCase(),
            regex: null,
          ),
    ];
    final ids = <String>{};
    final names = <String>{};
    final nameById = <String, String>{};
    for (final u in _users) {
      if (u.id.isNotEmpty) {
        ids.add(u.id);
        nameById[u.id] = u.name;
      }
      if (u.name.isNotEmpty) names.add(u.name);
    }
    _blockedUserIds = ids;
    _blockedUserNames = names;
    _blockedUserNameById = nameById;
    _blockedTopicNameById = {
      for (final t in _topics)
        if (t.id.isNotEmpty) t.id: t.name,
    };
  }

  static RegExp? _tryCompileRegex(String pattern) {
    try {
      return RegExp(pattern, caseSensitive: false);
    } on Object {
      return null;
    }
  }

  Future<void> init() async {
    final (keywords, users, topics, readKeys) = await (
      _db.getBlockedKeywords(),
      _db.getBlockedUsers(),
      _db.getBlockedTopics(),
      _db.loadReadKeys(),
    ).wait;
    _keywords = keywords;
    _users = users;
    _topics = topics;
    _readKeys = readKeys;
    _rebuildIndexes();
    notifyListeners();
  }

  bool isRead(String contentKey) => _readKeys.contains(contentKey);

  Future<void> markRead(String contentKey) async {
    if (_readKeys.add(contentKey)) {
      await _db.markContentRead(contentKey);
    }
  }

  Future<void> addKeyword(String keyword, {bool isRegex = false}) async {
    if (isRegex) {
      // 校验正则合法性，不合法抛出异常由 UI 提示。
      RegExp(keyword);
    }
    await _db.addBlockedKeyword(keyword, isRegex: isRegex);
    _keywords = await _db.getBlockedKeywords();
    _rebuildIndexes();
    notifyListeners();
  }

  Future<void> removeKeyword(String keyword) async {
    await _db.removeBlockedKeyword(keyword);
    _keywords = await _db.getBlockedKeywords();
    _rebuildIndexes();
    notifyListeners();
  }

  Future<void> blockUser(String id, String name) async {
    await _db.addBlockedUser(id, name);
    _users = await _db.getBlockedUsers();
    _rebuildIndexes();
    notifyListeners();
  }

  Future<void> unblockUser(String id) async {
    await _db.removeBlockedUser(id);
    _users = await _db.getBlockedUsers();
    _rebuildIndexes();
    notifyListeners();
  }

  Future<void> blockTopic(String id, String name) async {
    await _db.addBlockedTopic(id, name);
    _topics = await _db.getBlockedTopics();
    _rebuildIndexes();
    notifyListeners();
  }

  Future<void> unblockTopic(String id) async {
    await _db.removeBlockedTopic(id);
    _topics = await _db.getBlockedTopics();
    _rebuildIndexes();
    notifyListeners();
  }

  /// 判断单条内容是否应被屏蔽；返回命中的原因，null 表示放行。
  String? matchReason(ZhihuFeedItem item) {
    if (isWhitelisted(item)) {
      return null;
    }
    if (item.isAd || item.type == ZhihuItemType.ad) {
      return '广告推广';
    }
    if (_settings.hidePaidContent && item.isPaid) {
      return '盐选/付费内容';
    }
    if (_settings.enableQualityFilter &&
        _settings.minVoteupCount > 0 &&
        (item.type == ZhihuItemType.answer ||
            item.type == ZhihuItemType.article) &&
        item.voteupCount < _settings.minVoteupCount) {
      return '赞同低于 ${_settings.minVoteupCount}';
    }
    if (_blockedUserIds.isNotEmpty || _blockedUserNames.isNotEmpty) {
      final a = item.author;
      if (a.id.isNotEmpty && _blockedUserIds.contains(a.id)) {
        return '屏蔽用户：${_blockedUserNameById[a.id] ?? a.name}';
      }
      if (a.urlToken.isNotEmpty && _blockedUserIds.contains(a.urlToken)) {
        return '屏蔽用户：${_blockedUserNameById[a.urlToken] ?? a.name}';
      }
      if (a.name.isNotEmpty && _blockedUserNames.contains(a.name)) {
        return '屏蔽用户：${a.name}';
      }
    }
    if (_blockedTopicNameById.isNotEmpty && item.topicIds.isNotEmpty) {
      for (final tid in item.topicIds) {
        final name = _blockedTopicNameById[tid];
        if (name != null) return '屏蔽话题：$name';
      }
    }
    if (_compiledKeywords.isNotEmpty) {
      final text = '${item.title}\n${item.excerpt}\n${item.author.name}';
      String? lowerText;
      for (final rule in _compiledKeywords) {
        final regex = rule.regex;
        if (regex != null) {
          if (regex.hasMatch(text)) {
            return '正则屏蔽：${rule.raw}';
          }
        } else if (rule.lower.isNotEmpty) {
          lowerText ??= text.toLowerCase();
          if (lowerText.contains(rule.lower)) {
            return '关键词屏蔽：${rule.raw}';
          }
        }
      }
    }
    return null;
  }

  bool isCommentBlocked(ZhihuComment comment) {
    if (_blockedUserIds.isEmpty && _blockedUserNames.isEmpty) return false;
    final a = comment.author;
    return (a.id.isNotEmpty && _blockedUserIds.contains(a.id)) ||
        (a.name.isNotEmpty && _blockedUserNames.contains(a.name));
  }

  List<ZhihuFeedItem> filterFeeds(List<ZhihuFeedItem> raw) {
    final reverse = _settings.reverseBlock;
    final out = <ZhihuFeedItem>[];
    for (final item in raw) {
      final reason = matchReason(item);
      if (reason == null) {
        if (!reverse) out.add(item);
      } else {
        _sessionFilteredCount++;
        _recordHit(reason);
        unawaited(_db.recordBlockedFeed(item.title, reason, item.url));
        if (reverse) out.add(item);
      }
    }
    return out;
  }

  /// 导出全部屏蔽规则为 JSON 字符串（支持跨设备迁移）。
  String exportRulesJson() {
    return const JsonEncoder.withIndent('  ').convert({
      'version': 2,
      'keywords': _keywords.map((e) => e.toJson()).toList(),
      'users': _users.map((e) => e.toJson()).toList(),
      'topics': _topics.map((e) => e.toJson()).toList(),
      'whitelist_keywords': _whitelistKeywords,
      'whitelist_users': _whitelistUsers.toList(),
    });
  }

  /// 从 JSON 导入屏蔽规则，返回导入条数。
  Future<int> importRulesJson(String rawJson) async {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('屏蔽规则格式错误，需为 JSON 对象');
    }
    var count = 0;
    final kws = decoded['keywords'];
    if (kws is List) {
      for (final item in kws) {
        if (item is Map) {
          final kw = (item['keyword'] ?? '').toString().trim();
          final isRegex = item['is_regex'] == true;
          if (kw.isNotEmpty) {
            await _db.addBlockedKeyword(kw, isRegex: isRegex);
            count++;
          }
        } else if (item is String && item.trim().isNotEmpty) {
          await _db.addBlockedKeyword(item.trim());
          count++;
        }
      }
    }
    final us = decoded['users'];
    if (us is List) {
      for (final item in us.whereType<Map>()) {
        final id = (item['id'] ?? '').toString().trim();
        final name = (item['name'] ?? id).toString().trim();
        if (id.isNotEmpty) {
          await _db.addBlockedUser(id, name);
          count++;
        }
      }
    }
    final ts = decoded['topics'];
    if (ts is List) {
      for (final item in ts.whereType<Map>()) {
        final id = (item['id'] ?? '').toString().trim();
        final name = (item['name'] ?? id).toString().trim();
        if (id.isNotEmpty) {
          await _db.addBlockedTopic(id, name);
          count++;
        }
      }
    }
    final wkw = decoded['whitelist_keywords'];
    if (wkw is List) {
      for (final item in wkw) {
        final text = item.toString().trim();
        if (text.isNotEmpty && !_whitelistKeywords.contains(text)) {
          _whitelistKeywords.add(text);
          count++;
        }
      }
    }
    final wu = decoded['whitelist_users'];
    if (wu is List) {
      for (final item in wu) {
        final text = item.toString().trim();
        if (text.isNotEmpty && _whitelistUsers.add(text)) {
          count++;
        }
      }
    }
    await init();
    return count;
  }
}
