/// 通知中心：把知乎的评论 / 赞同 / 关注 / 消息 / 收藏几类通知聚成一条时间线，
/// 负责未读、定时拉取、前台横幅与系统通知。
///
/// 与 TiebaFrosted 的 `data/notice_center.dart` 同一套结构：消息页按分类分栏浏览，
/// 这里给的是跨类的一屏（设置 → 通知 → 通知中心）。未读按账号落在
/// SharedPreferences 里（通知 id 集合），冷启动、切号、退出重进都不会把看过的再数一遍。
///
/// 与 TiebaFrosted 的一处差异：**第一次拉取只落盘、不播报**。清过数据后首次进入时，
/// 知乎会把最近几十条历史通知一起返回，照发系统通知会一次炸出十几条横幅。
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'account_store.dart';
import 'models.dart';
import 'native_channels.dart';
import 'repo.dart';
import 'settings.dart';

/// 通知属于哪一类：key 与知乎的通知分类（也是请求路径）一致。
enum NoticeKind {
  comment('comment', '评论', '评论了你'),
  like('like', '赞同', '赞同了你的内容'),
  follow('follow', '关注', '关注了你'),
  message('message', '消息', '发来一条消息'),
  favorite('favlist_me', '收藏', '收藏了你的内容');

  const NoticeKind(this.entry, this.label, this.action);

  /// 知乎 `/notifications/v3/timeline/entry/{entry}` 里的 entry。
  final String entry;

  final String label;

  /// 卡片上「谁做了什么」里的那半句。
  final String action;

  static NoticeKind? fromEntry(String? entry) {
    for (final kind in values) {
      if (kind.entry == entry) return kind;
    }
    return null;
  }
}

/// 一条通知：谁、做了什么、什么时候、指向哪个页面。
///
/// 落盘只留渲染与跳转要用的字段（[toJson] / [fromJson]），不存整份响应。
class NoticeItem {
  const NoticeItem({required this.id, required this.kind, required this.item});

  /// `comment:123456` / `like:789`：知乎的 unique_id 已跨类唯一，再带上分类前缀，
  /// 避免两类接口偶尔共用同一个 id 时互相顶掉。
  final String id;
  final NoticeKind kind;
  final ZhihuNotificationItem item;

  String get action => kind.action;
  String get userName => item.actorName.isNotEmpty ? item.actorName : '知乎用户';

  /// 通知时间（秒），排序用。
  int get time => item.createdTime;

  /// 通知指向的站内地址；为空表示这条只说明「谁做了什么」，点不进内容页。
  String get targetUrl => item.targetUrl;

  /// 正文摘要：给系统通知用，去掉换行与连续空白。
  String get snippet {
    final body = item.body.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (body.isNotEmpty) return body;
    final title = item.title.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (title.isNotEmpty) return title;
    return action;
  }

  static NoticeItem? fromNotification(
    ZhihuNotificationItem item,
    NoticeKind kind,
  ) {
    final raw = item.id.trim();
    final key = raw.isEmpty || raw == '0'
        // 没有稳定 id 的老接口：用「时间 + 发件人」拼一个，同一条不会每轮都算新的。
        ? '${item.createdTime}:${item.actorName}'
        : raw;
    if (key.isEmpty || key == '0:') return null;
    return NoticeItem(id: '${kind.entry}:$key', kind: kind, item: item);
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': kind.entry,
    'item': {
      'id': item.id,
      'title': item.title,
      'body': item.body,
      'sourceText': item.sourceText,
      'createdTime': item.createdTime,
      'createdStr': item.createdStr,
      'isRead': item.isRead,
      'unreadCount': item.unreadCount,
      'targetUrl': item.targetUrl,
      'actorAvatar': item.actorAvatar,
      'actorName': item.actorName,
    },
  };

  static NoticeItem? fromJson(Map<String, dynamic> o) {
    final id = o['id']?.toString() ?? '';
    final raw = o['item'];
    if (id.isEmpty || raw is! Map) return null;
    final kind = NoticeKind.fromEntry(o['kind']?.toString());
    if (kind == null) return null;
    return NoticeItem(
      id: id,
      kind: kind,
      item: ZhihuNotificationItem(
        id: raw['id']?.toString() ?? '',
        title: raw['title']?.toString() ?? '',
        body: raw['body']?.toString() ?? '',
        sourceText: raw['sourceText']?.toString() ?? '',
        createdTime: _int(raw['createdTime']),
        createdStr: raw['createdStr']?.toString() ?? '',
        isRead: raw['isRead'] != false,
        unreadCount: _int(raw['unreadCount']),
        targetUrl: raw['targetUrl']?.toString() ?? '',
        actorAvatar: raw['actorAvatar']?.toString() ?? '',
        actorName: raw['actorName']?.toString() ?? '',
      ),
    );
  }

  static int _int(Object? value) =>
      value is num ? value.toInt() : int.tryParse('${value ?? ''}') ?? 0;
}

/// 一页通知的取数方式（测试里可以换掉）。
typedef NoticePage = ({List<ZhihuNotificationItem> items, bool hasMore});
typedef NoticeLoader = Future<NoticePage> Function();

/// 通知中心：拉取、排序、未读、横幅与系统通知都在这里。
class NoticeCenter extends ChangeNotifier {
  NoticeCenter({
    this.repo,
    required this.settings,
    required this.accounts,
    required this.prefs,
    Map<NoticeKind, NoticeLoader>? loaders,
  }) : _loaders = loaders {
    _accountId = accounts.activeAccountId ?? '';
    _identity = _identityOf();
    _restore();
    _tuning = _tuningOf(settings);
    settings.addListener(_onSettings);
    accounts.addListener(_onAccounts);
  }

  final ZhihuRepo? repo;
  final BifuSettings settings;
  final AccountStore accounts;
  final SharedPreferences prefs;
  final Map<NoticeKind, NoticeLoader>? _loaders;

  /// 一屏最多留多少条、记住多少个已读 id。
  static const maxItems = 60;
  static const maxSeen = 500;

  /// 首次拉取只落盘不播报（见文件头）。
  String _accountId = '';
  String _identity = '';
  List<NoticeItem> _items = const [];
  final Set<String> _seen = {};
  List<String> _seenOrder = const [];
  int? _lastCheckedAt;
  bool _loading = false;
  bool _busy = false;
  bool _booted = false;
  bool _disposed = false;
  bool _foreground = true;
  String? _error;
  Timer? _timer;
  ({
    bool comment,
    bool like,
    bool follow,
    bool message,
    bool favorite,
    bool system,
    NotifyInterval interval,
  })?
  _tuning;

  /// 拿到这一次的新通知（不含已经见过的）：前台界面据此弹应用内横幅。
  void Function(List<NoticeItem> fresh)? onHeadsUp;

  /// 拿到这一次的新通知且开着系统通知栏时调用。
  void Function(List<NoticeItem> fresh)? onSystemNotify;

  /// 未读全部清空时调用，清掉系统通知栏里残留的通知卡片。
  VoidCallback? onClearSystemNotices;

  /// 同步 Android 原生后台周期通知检查（测试里可注入替换）。
  Future<bool> Function(int intervalMinutes)? syncBackgroundSchedule;

  List<NoticeItem> get items => _items;
  bool get loading => _loading;
  String? get error => _error;
  int? get lastCheckedAt => _lastCheckedAt;

  bool isUnread(String id) => !_seen.contains(id);
  int get unreadCount => _items.where((item) => isUnread(item.id)).length;
  int unreadOf(NoticeKind kind) =>
      _items.where((item) => item.kind == kind && isUnread(item.id)).length;

  /// 是否开着任意一类通知（只在开启的分类上发请求）。
  bool get _anyKindEnabled => _enabledKinds.isNotEmpty;

  List<NoticeKind> get _enabledKinds => [
    if (settings.notifyComments) NoticeKind.comment,
    if (settings.notifyLikes) NoticeKind.like,
    if (settings.notifyFollows) NoticeKind.follow,
    if (settings.notifyMessages) NoticeKind.message,
    if (settings.notifyFavorites) NoticeKind.favorite,
  ];

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    settings.removeListener(_onSettings);
    accounts.removeListener(_onAccounts);
    onHeadsUp = null;
    onSystemNotify = null;
    onClearSystemNotices = null;
    super.dispose();
  }

  /// 应用起来后调一次：恢复上次的未读并排下一次拉取（同时同步 Android 后台周期任务）。
  ///
  /// 冷启动不主动回源：第一次拉取发生在定时器到点、回到前台且已经过期，
  /// 或用户打开通知中心时。
  void bootstrap() {
    if (_booted || _disposed) return;
    _booted = true;
    _schedule();
    _syncNativeSchedule();
  }

  /// 从磁盘重读通知状态（后台任务拉取过新通知后，前台恢复时立刻同步进来）。
  Future<void> reloadFromStorage() async {
    if (_disposed) return;
    await prefs.reload();
    if (_disposed) return;
    _restore();
    notifyListeners();
  }

  /// 前后台切换：后台交给 Android JobScheduler 定时检查；回到前台时先同步后台结果，
  /// 过期再补一次。
  void setForeground(bool value) {
    if (_foreground == value) return;
    _foreground = value;
    _schedule();
    if (value && _booted) {
      unawaited(_onResume());
    }
  }

  Future<void> _onResume() async {
    await reloadFromStorage();
    if (!_disposed && _foreground && _isDue) {
      await refresh();
    }
  }

  /// 手动 / 定时拉取。`announce` 为真时把新到的通知交给 [onHeadsUp] 与
  /// [onSystemNotify]（各自还要过一遍设置开关）。
  Future<void> refresh({bool announce = true}) async {
    if (_disposed) return;
    if (!accounts.isLoggedIn) {
      if (_items.isEmpty && _seen.isEmpty && _lastCheckedAt == null) return;
      _items = const [];
      _seen.clear();
      _seenOrder = const [];
      _lastCheckedAt = null;
      _persist();
      notifyListeners();
      return;
    }
    if (_busy) return;
    _busy = true;
    final firstLoad = _lastCheckedAt == null;
    if (_items.isEmpty) {
      _loading = true;
      _error = null;
      notifyListeners();
    }
    try {
      final kinds = _enabledKinds;
      // 各路请求同时发出，先发后等。
      final pending = <NoticeKind, Future<(NoticePage?, Object?)>>{
        for (final kind in kinds) kind: _fetch(kind),
      };
      final known = {for (final item in _items) item.id};
      final merged = <String, NoticeItem>{
        for (final item in _items) item.id: item,
      };
      Object? error;
      for (final kind in kinds) {
        final (page, failure) = await pending[kind]!;
        error ??= failure;
        for (final notification in page?.items ?? const []) {
          final item = NoticeItem.fromNotification(notification, kind);
          if (item != null) merged[item.id] = item;
        }
      }
      if (_disposed) return;
      final next = merged.values.toList()..sort(_newestFirst);
      final fresh = <NoticeItem>[
        for (final item in next)
          if (!known.contains(item.id) && isUnread(item.id)) item,
      ];
      _items = List.unmodifiable(next.take(maxItems));
      _error = error?.toString();
      _lastCheckedAt = DateTime.now().millisecondsSinceEpoch;
      _persist();
      notifyListeners();
      // 首次拉取（清过数据 / 刚登录）把历史一次带回，只落盘不播报。
      if (announce && !firstLoad && fresh.isNotEmpty) {
        if (settings.notifyBanner) onHeadsUp?.call(fresh);
        if (settings.notifySystem) onSystemNotify?.call(fresh);
      }
    } finally {
      _loading = false;
      _busy = false;
    }
  }

  /// 记一条已读；返回是否真的变过（调用方据此决定要不要刷新界面）。
  bool markSeen(String id) {
    if (id.isEmpty || !_seen.add(id)) return false;
    _rememberSeen([id]);
    _persist();
    if (unreadCount == 0) onClearSystemNotices?.call();
    notifyListeners();
    return true;
  }

  /// 只看某一个分类时，把该类的未读清掉（通知中心切到对应分屏即视为看过）。
  bool markKindSeen(NoticeKind kind) {
    final unread = [
      for (final item in _items)
        if (item.kind == kind && isUnread(item.id)) item.id,
    ];
    if (unread.isEmpty) return false;
    _seen.addAll(unread);
    _rememberSeen(unread);
    _persist();
    if (unreadCount == 0) onClearSystemNotices?.call();
    notifyListeners();
    return true;
  }

  /// 全部标为已读：本地一次清掉，同时尽量把服务器上的分类也标掉。
  Future<void> markAllSeen() async {
    final unread = [
      for (final item in _items)
        if (isUnread(item.id)) item.id,
    ];
    final kinds = {
      for (final item in _items)
        if (isUnread(item.id)) item.kind,
    };
    if (unread.isEmpty) return;
    _seen.addAll(unread);
    _rememberSeen(unread);
    _persist();
    onClearSystemNotices?.call();
    notifyListeners();
    if (!accounts.isLoggedIn) return;
    final repo = this.repo;
    if (repo == null) return;
    for (final kind in kinds) {
      if (kind == NoticeKind.message) continue;
      try {
        await repo.markNotificationCategoryRead(kind.entry);
      } on Object {
        // 服务器标记失败不回滚本地已读：下次拉取如果它仍是未读，会再算成新的。
      }
    }
  }

  Future<(NoticePage?, Object?)> _fetch(NoticeKind kind) async {
    final loader = _loaders?[kind];
    final repo = this.repo;
    try {
      if (loader != null) {
        return (await loader(), null);
      }
      if (repo == null) {
        return (null, StateError('通知中心没有接通知接口'));
      }
      final page = await repo.fetchNotifications(entry: kind.entry);
      return ((
        items: page.items,
        hasMore: !page.isEnd && (page.nextUrl?.isNotEmpty ?? false),
      ), null);
    } on Object catch (error) {
      return (null, error);
    }
  }

  static int _newestFirst(NoticeItem a, NoticeItem b) {
    final byTime = b.time.compareTo(a.time);
    return byTime != 0 ? byTime : a.id.compareTo(b.id);
  }

  /// 已读按最近使用排前面，超出上限就丢掉最早的。
  void _rememberSeen(Iterable<String> ids) {
    final fresh = ids.toSet();
    _seenOrder = [
      ...fresh,
      ..._seenOrder.where((id) => !fresh.contains(id)),
    ].take(maxSeen).toList();
    _seen
      ..clear()
      ..addAll(_seenOrder);
  }

  String get _stateKey => 'notice_state_$_accountId';

  void _restore() {
    if (_accountId.isEmpty) {
      _items = const [];
      _seen.clear();
      _seenOrder = const [];
      _lastCheckedAt = null;
      return;
    }
    final raw = prefs.getString(_stateKey);
    if (raw == null || raw.isEmpty) {
      _items = const [];
      _seen.clear();
      _seenOrder = const [];
      _lastCheckedAt = null;
      return;
    }
    Map<String, dynamic> state = const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        state = {for (final e in decoded.entries) e.key.toString(): e.value};
      }
    } on FormatException {
      state = const {};
    }
    final items = <NoticeItem>[];
    final rawItems = state['items'];
    if (rawItems is List) {
      for (final entry in rawItems) {
        if (entry is! Map) continue;
        final item = NoticeItem.fromJson({
          for (final e in entry.entries) e.key.toString(): e.value,
        });
        if (item != null) items.add(item);
      }
    }
    _items = List.unmodifiable(items..sort(_newestFirst));
    final rawSeen = state['seen'];
    _seenOrder = rawSeen is List
        ? [for (final id in rawSeen) id.toString()]
        : const [];
    _seen
      ..clear()
      ..addAll(_seenOrder);
    _lastCheckedAt = int.tryParse(state['at']?.toString() ?? '');
  }

  void _persist() {
    if (_accountId.isEmpty) return;
    prefs.setString(
      _stateKey,
      jsonEncode({
        'items': [for (final item in _items) item.toJson()],
        'seen': _seenOrder,
        'at': ?_lastCheckedAt,
      }),
    );
  }

  ({
    bool comment,
    bool like,
    bool follow,
    bool message,
    bool favorite,
    bool system,
    NotifyInterval interval,
  })
  _tuningOf(BifuSettings s) => (
    comment: s.notifyComments,
    like: s.notifyLikes,
    follow: s.notifyFollows,
    message: s.notifyMessages,
    favorite: s.notifyFavorites,
    system: s.notifySystem,
    interval: s.notifyInterval,
  );

  /// 设置里改了开关或频率才重排定时器；字号这类无关设置一来就重排会把定时器
  /// 一直往后推。
  void _onSettings() {
    final tuning = _tuningOf(settings);
    if (tuning == _tuning) return;
    _tuning = tuning;
    _schedule();
    _syncNativeSchedule();
    if (accounts.isLoggedIn) unawaited(refresh(announce: false));
  }

  /// 换号 / 登录 / 退出：状态按账号走，换号就整份换掉。
  void _onAccounts() {
    final identity = _identityOf();
    if (identity == _identity) return;
    _identity = identity;
    _accountId = accounts.activeAccountId ?? '';
    _items = const [];
    _seen.clear();
    _seenOrder = const [];
    _lastCheckedAt = null;
    _restore();
    _schedule();
    _syncNativeSchedule();
    notifyListeners();
    if (accounts.isLoggedIn) unawaited(refresh(announce: false));
  }

  int get effectiveBackgroundIntervalMinutes {
    if (!accounts.isLoggedIn) return 0;
    if (!settings.notifySystem) return 0;
    if (!_anyKindEnabled) return 0;
    return settings.notifyInterval.minutes;
  }

  void _syncNativeSchedule() {
    if (_disposed) return;
    final minutes = effectiveBackgroundIntervalMinutes;
    final sync =
        syncBackgroundSchedule ??
        (int m) => NativeChannels.syncNoticeCheckSchedule(intervalMinutes: m);
    unawaited(sync(minutes));
  }

  /// 账号身份：账号 id 配上登录状态，换号或退出都算一次变化。
  String _identityOf() {
    if (!accounts.isLoggedIn) return '';
    return accounts.activeAccountId ?? '';
  }

  /// 自动检查是否已经到期：关掉频率、没登录、或上一次检查还没到间隔都算没到期。
  bool get _isDue {
    if (!accounts.isLoggedIn) return false;
    final minutes = settings.notifyInterval.minutes;
    if (minutes <= 0) return false;
    final last = _lastCheckedAt;
    if (last == null) return true;
    return DateTime.now().millisecondsSinceEpoch - last >=
        Duration(minutes: minutes).inMilliseconds;
  }

  void _schedule() {
    _timer?.cancel();
    _timer = null;
    if (_disposed || !_foreground) return;
    final minutes = settings.notifyInterval.minutes;
    if (minutes <= 0) return;
    if (!accounts.isLoggedIn) return;
    if (!_anyKindEnabled) return;
    _timer = Timer(Duration(minutes: minutes), () {
      _timer = null;
      if (_disposed) return;
      unawaited(refresh().whenComplete(_schedule).catchError((Object _) {}));
    });
  }
}
