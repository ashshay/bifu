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

  List<BlockedKeywordRule> get keywords => List.unmodifiable(_keywords);
  List<BlockedEntity> get users => List.unmodifiable(_users);
  List<BlockedEntity> get topics => List.unmodifiable(_topics);
  int get sessionFilteredCount => _sessionFilteredCount;

  Future<void> init() async {
    _keywords = await _db.getBlockedKeywords();
    _users = await _db.getBlockedUsers();
    _topics = await _db.getBlockedTopics();
    _readKeys = await _db.loadReadKeys();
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
    notifyListeners();
  }

  Future<void> removeKeyword(String keyword) async {
    await _db.removeBlockedKeyword(keyword);
    _keywords = await _db.getBlockedKeywords();
    notifyListeners();
  }

  Future<void> blockUser(String id, String name) async {
    await _db.addBlockedUser(id, name);
    _users = await _db.getBlockedUsers();
    notifyListeners();
  }

  Future<void> unblockUser(String id) async {
    await _db.removeBlockedUser(id);
    _users = await _db.getBlockedUsers();
    notifyListeners();
  }

  Future<void> blockTopic(String id, String name) async {
    await _db.addBlockedTopic(id, name);
    _topics = await _db.getBlockedTopics();
    notifyListeners();
  }

  Future<void> unblockTopic(String id) async {
    await _db.removeBlockedTopic(id);
    _topics = await _db.getBlockedTopics();
    notifyListeners();
  }

  /// 判断单条内容是否应被屏蔽；返回命中的原因，null 表示放行。
  String? matchReason(ZhihuFeedItem item) {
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
    for (final u in _users) {
      if ((item.author.id.isNotEmpty && item.author.id == u.id) ||
          (item.author.urlToken.isNotEmpty && item.author.urlToken == u.id) ||
          (item.author.name.isNotEmpty && item.author.name == u.name)) {
        return '屏蔽用户：${u.name}';
      }
    }
    for (final t in _topics) {
      if (item.topicIds.contains(t.id)) {
        return '屏蔽话题：${t.name}';
      }
    }
    final text = '${item.title}\n${item.excerpt}\n${item.author.name}';
    for (final rule in _keywords) {
      if (rule.isRegex) {
        try {
          if (RegExp(rule.keyword, caseSensitive: false).hasMatch(text)) {
            return '正则屏蔽：${rule.keyword}';
          }
        } on Object {
          // 忽略非法正则
        }
      } else if (text.toLowerCase().contains(rule.keyword.toLowerCase())) {
        return '关键词屏蔽：${rule.keyword}';
      }
    }
    return null;
  }

  bool isCommentBlocked(ZhihuComment comment) {
    for (final u in _users) {
      if ((comment.author.id.isNotEmpty && comment.author.id == u.id) ||
          (comment.author.name.isNotEmpty && comment.author.name == u.name)) {
        return true;
      }
    }
    return false;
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
        unawaited(_db.recordBlockedFeed(item.title, reason, item.url));
        if (reverse) out.add(item);
      }
    }
    return out;
  }

  /// 导出全部屏蔽规则为 JSON 字符串（支持跨设备迁移）。
  String exportRulesJson() {
    return const JsonEncoder.withIndent('  ').convert({
      'version': 1,
      'keywords': _keywords.map((e) => e.toJson()).toList(),
      'users': _users.map((e) => e.toJson()).toList(),
      'topics': _topics.map((e) => e.toJson()).toList(),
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
    await init();
    return count;
  }
}
