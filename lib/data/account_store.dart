import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

const String defaultZhihuWebUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/145.0.0.0 Safari/537.36';

class ZhihuAccountProfile {
  const ZhihuAccountProfile({
    this.id = '',
    this.name = '',
    this.urlToken = '',
    this.avatarUrl = '',
    this.headline = '',
  });

  final String id;
  final String name;
  final String urlToken;
  final String avatarUrl;
  final String headline;

  factory ZhihuAccountProfile.fromJson(Map<String, dynamic> json) {
    return ZhihuAccountProfile(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      urlToken: (json['url_token'] ?? json['urlToken'] ?? '').toString(),
      avatarUrl: (json['avatar_url'] ?? json['avatarUrl'] ?? '').toString(),
      headline: (json['headline'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'url_token': urlToken,
    'avatar_url': avatarUrl,
    'headline': headline,
  };
}

class ZhihuAccountSession {
  const ZhihuAccountSession({
    this.login = false,
    this.username = '',
    this.cookies = const {},
    this.userAgent = defaultZhihuWebUserAgent,
    this.profile,
    this.mobileAccessToken,
    this.mobileRefreshToken,
    this.mobileTokenType,
    this.mobileTokenExpiresAt,
  });

  final bool login;
  final String username;
  final Map<String, String> cookies;
  final String userAgent;
  final ZhihuAccountProfile? profile;
  final String? mobileAccessToken;
  final String? mobileRefreshToken;
  final String? mobileTokenType;
  final int? mobileTokenExpiresAt; // epoch seconds

  static const guest = ZhihuAccountSession();

  String get displayName {
    final pName = profile?.name.trim() ?? '';
    if (pName.isNotEmpty) return pName;
    if (username.trim().isNotEmpty) return username.trim();
    return login ? '知乎用户' : '游客模式';
  }

  String get slotId {
    if (profile != null && profile!.id.isNotEmpty) return profile!.id;
    if (profile != null && profile!.urlToken.isNotEmpty) {
      return profile!.urlToken;
    }
    if (username.isNotEmpty) return username;
    return 'account';
  }

  bool get hasMobileRefreshCredential =>
      login &&
      mobileRefreshToken != null &&
      mobileRefreshToken!.trim().isNotEmpty;

  ZhihuAccountSession copyWith({
    bool? login,
    String? username,
    Map<String, String>? cookies,
    String? userAgent,
    ZhihuAccountProfile? profile,
    String? mobileAccessToken,
    String? mobileRefreshToken,
    String? mobileTokenType,
    int? mobileTokenExpiresAt,
  }) {
    return ZhihuAccountSession(
      login: login ?? this.login,
      username: username ?? this.username,
      cookies: cookies ?? this.cookies,
      userAgent: userAgent ?? this.userAgent,
      profile: profile ?? this.profile,
      mobileAccessToken: mobileAccessToken ?? this.mobileAccessToken,
      mobileRefreshToken: mobileRefreshToken ?? this.mobileRefreshToken,
      mobileTokenType: mobileTokenType ?? this.mobileTokenType,
      mobileTokenExpiresAt: mobileTokenExpiresAt ?? this.mobileTokenExpiresAt,
    );
  }

  factory ZhihuAccountSession.fromJson(Map<String, dynamic> json) {
    final rawCookies = json['cookies'];
    final cookieMap = <String, String>{};
    if (rawCookies is Map) {
      rawCookies.forEach((k, v) {
        final key = k.toString().trim();
        final val = v?.toString().trim() ?? '';
        if (key.isNotEmpty && val.isNotEmpty) cookieMap[key] = val;
      });
    }
    return ZhihuAccountSession(
      login: json['login'] == true,
      username: (json['username'] ?? '').toString(),
      cookies: cookieMap,
      userAgent: (json['user_agent'] ?? defaultZhihuWebUserAgent).toString(),
      profile: json['profile'] is Map<String, dynamic>
          ? ZhihuAccountProfile.fromJson(
              json['profile'] as Map<String, dynamic>,
            )
          : null,
      mobileAccessToken: json['mobile_access_token']?.toString(),
      mobileRefreshToken: json['mobile_refresh_token']?.toString(),
      mobileTokenType: json['mobile_token_type']?.toString(),
      mobileTokenExpiresAt: _parseIntOrNull(json['mobile_token_expires_at']),
    );
  }

  static int? _parseIntOrNull(Object? v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v.trim());
    return null;
  }

  Map<String, dynamic> toJson() => {
    'login': login,
    'username': username,
    'cookies': cookies,
    'user_agent': userAgent,
    if (profile != null) 'profile': profile!.toJson(),
    if (mobileAccessToken != null) 'mobile_access_token': mobileAccessToken,
    if (mobileRefreshToken != null) 'mobile_refresh_token': mobileRefreshToken,
    if (mobileTokenType != null) 'mobile_token_type': mobileTokenType,
    if (mobileTokenExpiresAt != null)
      'mobile_token_expires_at': mobileTokenExpiresAt,
  };
}

class ZhihuSavedAccount {
  const ZhihuSavedAccount({required this.id, required this.session});

  final String id;
  final ZhihuAccountSession session;

  factory ZhihuSavedAccount.fromJson(Map<String, dynamic> json) {
    return ZhihuSavedAccount(
      id: (json['id'] ?? '').toString(),
      session: ZhihuAccountSession.fromJson(
        (json['session'] as Map<String, dynamic>?) ?? const {},
      ),
    );
  }

  Map<String, dynamic> toJson() => {'id': id, 'session': session.toJson()};
}

/// 移动端 RefreshToken 续期函数签名（由 LoginService 注入）。
typedef MobileRefreshExecutor =
    Future<ZhihuAccountSession> Function(ZhihuAccountSession current);

/// 多账号存储与移动端续期锁管理（遵守 Zhihu++ docs/mobile-session-refresh.md 契约）。
class AccountStore extends ChangeNotifier {
  AccountStore(this._file);

  final File _file;

  String? _activeAccountId;
  List<ZhihuSavedAccount> _accounts = [];

  final Map<String, Future<bool>> _inFlightRefresh = {};
  final Map<String, DateTime> _lastRefreshAttempt = {};
  MobileRefreshExecutor? _refreshExecutor;
  Future<void> _diskQueue = Future<void>.value();
  int _persistSeq = 0;

  static Future<AccountStore> open(Directory appDir) async {
    final file = File(p.join(appDir.path, 'accounts.json'));
    final store = AccountStore(file);
    await store._load();
    return store;
  }

  void bindRefreshExecutor(MobileRefreshExecutor executor) {
    _refreshExecutor = executor;
  }

  List<ZhihuSavedAccount> get accounts => List.unmodifiable(_accounts);
  String? get activeAccountId => _activeAccountId;

  ZhihuAccountSession get session {
    if (_activeAccountId == null) return ZhihuAccountSession.guest;
    for (final a in _accounts) {
      if (a.id == _activeAccountId) return a.session;
    }
    return ZhihuAccountSession.guest;
  }

  bool get isLoggedIn => session.login;

  Future<void> _load() async {
    if (!await _file.exists()) return;
    try {
      final raw = await _file.readAsString();
      if (raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        _activeAccountId = decoded['active_account_id']?.toString();
        final list = decoded['accounts'];
        if (list is List) {
          _accounts = list
              .whereType<Map<String, dynamic>>()
              .map(ZhihuSavedAccount.fromJson)
              .toList();
        }
      }
    } on Object {
      _accounts = [];
      _activeAccountId = null;
    }
  }

  /// 通过串行异步队列 + 临时文件原子替换落盘，避免高频 Set-Cookie 并发写入冲突或阻塞主流程。
  Future<void> _persist() {
    final seq = ++_persistSeq;
    final encoded = jsonEncode({
      'active_account_id': _activeAccountId,
      'accounts': _accounts.map((a) => a.toJson()).toList(),
    });
    final next = _diskQueue
        .catchError((Object _) {})
        .then((_) async {
          if (seq != _persistSeq) return;
          await _file.parent.create(recursive: true);
          final tmp = File('${_file.path}.tmp');
          await tmp.writeAsString(encoded, flush: false);
          if (seq != _persistSeq) {
            if (await tmp.exists()) await tmp.delete();
            return;
          }
          await tmp.rename(_file.path);
        });
    _diskQueue = next;
    return next;
  }

  /// 保存或更新一个登录账号，并自动设为当前活跃账号。
  Future<void> upsertAndActivate(ZhihuAccountSession newSession) async {
    final slot = newSession.slotId;
    final idx = _accounts.indexWhere((a) => a.id == slot);
    final saved = ZhihuSavedAccount(id: slot, session: newSession);
    if (idx >= 0) {
      _accounts[idx] = saved;
    } else {
      _accounts.add(saved);
    }
    _activeAccountId = slot;
    _lastRefreshAttempt.remove(slot);
    await _persist();
    notifyListeners();
  }

  Future<void> switchAccount(String accountId) async {
    if (_activeAccountId == accountId) return;
    if (!_accounts.any((a) => a.id == accountId)) return;
    _activeAccountId = accountId;
    await _persist();
    notifyListeners();
  }

  Future<void> switchToGuest() async {
    _activeAccountId = null;
    await _persist();
    notifyListeners();
  }

  Future<void> removeAccount(String accountId) async {
    _accounts.removeWhere((a) => a.id == accountId);
    _lastRefreshAttempt.remove(accountId);
    if (_activeAccountId == accountId) {
      _activeAccountId = _accounts.isNotEmpty ? _accounts.first.id : null;
    }
    await _persist();
    notifyListeners();
  }

  /// 更新当前或指定账号的资料快照，不覆盖最新凭据。
  Future<void> updateProfile(
    ZhihuAccountProfile profile, {
    String? accountId,
  }) async {
    final targetId = accountId ?? _activeAccountId;
    if (targetId == null) return;
    final idx = _accounts.indexWhere((a) => a.id == targetId);
    if (idx < 0) return;
    final current = _accounts[idx];
    final nextSession = current.session.copyWith(profile: profile);
    final newId = profile.id.isNotEmpty ? profile.id : current.id;
    _accounts[idx] = ZhihuSavedAccount(id: newId, session: nextSession);
    if (_activeAccountId == targetId) _activeAccountId = newId;
    await _persist();
    notifyListeners();
  }

  /// 增量吸收响应中的 Set-Cookie（无实际变化时不落盘）。
  Future<void> mergeCookies(
    Map<String, String> incoming, {
    String? accountId,
  }) async {
    final targetId = accountId ?? _activeAccountId;
    if (targetId == null || incoming.isEmpty) return;
    final idx = _accounts.indexWhere((a) => a.id == targetId);
    if (idx < 0) return;
    final current = _accounts[idx].session;
    final next = Map<String, String>.from(current.cookies);
    var changed = false;
    incoming.forEach((key, value) {
      if (key == 'z_c0' && value.trim().isEmpty) return;
      if (value.trim().isEmpty) return;
      if (next[key] != value) {
        next[key] = value;
        changed = true;
      }
    });
    if (!changed) return;
    _accounts[idx] = ZhihuSavedAccount(
      id: _accounts[idx].id,
      session: current.copyWith(cookies: next),
    );
    await _persist();
  }

  /// 按账号粒度并发合并 + 60 秒冷却的移动端 RefreshToken 续期。
  Future<bool> refreshCredentials({
    String? accountId,
    bool force = false,
  }) async {
    final targetId = accountId ?? _activeAccountId;
    final executor = _refreshExecutor;
    if (targetId == null || executor == null) return false;

    final existing = _inFlightRefresh[targetId];
    if (existing != null) return existing;

    final future = _runRefresh(targetId, executor, force: force);
    _inFlightRefresh[targetId] = future;
    try {
      return await future;
    } finally {
      _inFlightRefresh.remove(targetId);
    }
  }

  Future<bool> _runRefresh(
    String targetId,
    MobileRefreshExecutor executor, {
    required bool force,
  }) async {
    final idx = _accounts.indexWhere((a) => a.id == targetId);
    if (idx < 0) return false;
    final before = _accounts[idx].session;
    if (!before.hasMobileRefreshCredential) return false;

    // 启动预刷新仅在剩余不足 1 天或已过期时执行；force=true 时跳过临近到期判断。
    if (!force) {
      final exp = before.mobileTokenExpiresAt;
      if (exp == null) return false;
      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      if (exp - nowSec > 86400) return false;
    }

    // 同一账号 60 秒冷却。
    final lastAt = _lastRefreshAttempt[targetId];
    if (lastAt != null &&
        DateTime.now().difference(lastAt) < const Duration(seconds: 60)) {
      return false;
    }
    _lastRefreshAttempt[targetId] = DateTime.now();

    try {
      final refreshed = await executor(before);
      // 核对原账号槽位与原 refreshToken 未被中途替换。
      final afterIdx = _accounts.indexWhere((a) => a.id == targetId);
      if (afterIdx < 0) return false;
      if (_accounts[afterIdx].session.mobileRefreshToken !=
          before.mobileRefreshToken) {
        return false;
      }
      final mergedCookies = Map<String, String>.from(
        _accounts[afterIdx].session.cookies,
      )..addAll(refreshed.cookies);
      final updated = _accounts[afterIdx].session.copyWith(
        cookies: mergedCookies,
        mobileAccessToken: refreshed.mobileAccessToken,
        mobileRefreshToken: refreshed.mobileRefreshToken,
        mobileTokenType: refreshed.mobileTokenType,
        mobileTokenExpiresAt: refreshed.mobileTokenExpiresAt,
      );
      _accounts[afterIdx] = ZhihuSavedAccount(
        id: _accounts[afterIdx].id,
        session: updated,
      );
      await _persist();
      notifyListeners();
      return true;
    } on Object {
      return false;
    }
  }
}
