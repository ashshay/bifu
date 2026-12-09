import 'dart:async';
import 'dart:convert';
import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'notice_center.dart';

/// 点系统通知后的路由载荷。
///
/// 两种落点：单条通知直达它指向的站内页面（[url]），多条聚合成收件箱摘要时
/// 落到通知中心（[action] == 'center'）。
class NoticePayload {
  const NoticePayload({
    required this.action,
    this.url = '',
    this.noticeId = '',
  });

  /// 'url' | 'center'
  final String action;
  final String url;
  final String noticeId;

  bool get isUrl => action == 'url' && url.trim().isNotEmpty;

  static String encodeCenter() => jsonEncode(const {'action': 'center'});

  static String encodeUrl(NoticeItem notice) => jsonEncode({
    'action': 'url',
    'url': notice.targetUrl,
    'noticeId': notice.id,
  });

  static NoticePayload? tryParse(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final action = decoded['action']?.toString() ?? '';
      if (action.isEmpty) return null;
      return NoticePayload(
        action: action,
        url: decoded['url']?.toString() ?? '',
        noticeId: decoded['noticeId']?.toString() ?? '',
      );
    } on FormatException {
      return null;
    }
  }
}

/// 统一管理全应用的本地系统通知插件实例，避免多处 initialize 互相覆盖点击回调。
class _SystemNotificationBridge {
  /// 通知栏小图标：`res/drawable-*dpi/ic_stat_bifu.png`（白色铃铛剪影）。
  static const icon = 'ic_stat_bifu';

  final FlutterLocalNotificationsPlugin plugin = FlutterLocalNotificationsPlugin();
  final StreamController<String> _tapController =
      StreamController<String>.broadcast();
  final List<String> _queuedPayloads = [];

  bool _initialised = false;
  bool _permissionRequested = false;
  bool _granted = true;
  bool _launchConsumed = false;

  /// 只有 Android 会真正发通知；其余平台与测试环境静默降级。
  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Stream<String> get taps {
    if (_queuedPayloads.isNotEmpty) {
      final pending = List<String>.of(_queuedPayloads);
      _queuedPayloads.clear();
      scheduleMicrotask(() {
        for (final payload in pending) {
          if (!_tapController.isClosed) _tapController.add(payload);
        }
      });
    }
    return _tapController.stream;
  }

  Future<bool> ensureReady({bool requestPermission = false}) async {
    if (!supported) return false;
    if (!_initialised) {
      _initialised = true;
      try {
        await plugin.initialize(
          settings: const InitializationSettings(
            android: AndroidInitializationSettings(icon),
          ),
          onDidReceiveNotificationResponse: (response) {
            final payload = response.payload;
            if (payload == null || payload.isEmpty) return;
            if (_tapController.hasListener) {
              _tapController.add(payload);
            } else {
              _queuedPayloads.add(payload);
            }
          },
        );
      } on Object {
        _granted = false;
        return false;
      }
    }
    if (requestPermission && !_permissionRequested) {
      _permissionRequested = true;
      await this.requestPermission();
    } else if (!requestPermission) {
      try {
        final android = plugin
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >();
        _granted = await android?.areNotificationsEnabled() ?? true;
      } on Object {
        // 无活动上下文或旧版本时默认放行，交由系统过滤。
      }
    }
    return _granted;
  }

  Future<bool> requestPermission() async {
    if (!supported) return false;
    if (!_initialised) {
      await ensureReady(requestPermission: false);
    }
    try {
      final android = plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      _granted = await android?.requestNotificationsPermission() ?? true;
    } on Object {
      _granted = false;
    }
    return _granted;
  }

  Future<NoticePayload?> consumeLaunchPayload() async {
    if (!supported || _launchConsumed) return null;
    _launchConsumed = true;
    await ensureReady(requestPermission: false);
    try {
      final details = await plugin.getNotificationAppLaunchDetails();
      if (details?.didNotificationLaunchApp == true) {
        return NoticePayload.tryParse(details?.notificationResponse?.payload);
      }
    } on Object {
      // 忽略异常
    }
    return null;
  }
}

final _bridge = _SystemNotificationBridge();

/// 通知中心（评论 / 赞同 / 关注 / 消息 / 收藏）的系统通知栏播报，
/// 支持点击通知直达对应页面或通知中心。
///
/// 只在 Android 上真正发通知；其他平台与测试环境静默降级，调用方不必判断。
class NoticeSystemNotifier {
  static const channelId = 'bifu_notices';
  static const _channelName = '评论、赞同与关注';
  static const _channelDescription = '收到新评论、赞同、关注或消息时的系统通知';
  static const _notificationId = 2089;
  static const _testNotificationId = 2099;

  Stream<NoticePayload> get taps => _bridge.taps
      .map(NoticePayload.tryParse)
      .where((payload) => payload != null)
      .cast<NoticePayload>();

  Future<bool> ensureReady({bool requestPermission = false}) =>
      _bridge.ensureReady(requestPermission: requestPermission);

  Future<bool> requestPermission() => _bridge.requestPermission();

  Future<NoticePayload?> consumeLaunchPayload() =>
      _bridge.consumeLaunchPayload();

  /// 将新到的通知发到系统通知栏；单条直达它指向的页面，多条聚合成收件箱摘要
  /// 直达通知中心。
  Future<void> showNotices(
    List<NoticeItem> fresh, {
    Color? accent,
    bool requestPermission = false,
  }) async {
    if (fresh.isEmpty) return;
    final ok = await _bridge.ensureReady(requestPermission: requestPermission);
    if (!ok) return;

    final first = fresh.first;
    final String title;
    final String body;
    final String payload;
    final StyleInformation style;

    if (fresh.length == 1) {
      title = '${first.userName} ${first.action}';
      body = first.snippet;
      payload = first.targetUrl.trim().isEmpty
          ? NoticePayload.encodeCenter()
          : NoticePayload.encodeUrl(first);
      style = BigTextStyleInformation(
        body,
        contentTitle: title,
        summaryText: first.kind.label,
      );
    } else {
      title = '收到 ${fresh.length} 条新通知';
      body = '${first.userName}：${first.snippet}';
      payload = NoticePayload.encodeCenter();
      style = InboxStyleInformation(
        [
          for (final item in fresh.take(5))
            '${item.userName}（${item.kind.label}）：${item.snippet}',
        ],
        contentTitle: title,
        summaryText: '点击打开通知中心',
      );
    }

    try {
      await _bridge.plugin.show(
        id: _notificationId,
        title: title,
        body: body,
        payload: payload,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            channelId,
            _channelName,
            channelDescription: _channelDescription,
            icon: _SystemNotificationBridge.icon,
            importance: Importance.high,
            priority: Priority.high,
            color: accent,
            autoCancel: true,
            channelShowBadge: true,
            number: fresh.length,
            styleInformation: style,
          ),
        ),
      );
    } on Object {
      // 通知发送失败不影响通知中心本地状态。
    }
  }

  Future<void> cancel() async {
    if (!_SystemNotificationBridge.supported) return;
    try {
      await _bridge.plugin.cancel(id: _notificationId);
    } on Object {
      // 忽略
    }
  }

  /// 设置页「发一条测试通知」用的固定文案：确认权限、渠道与图标是否正常。
  Future<void> showTest() async {
    final ok = await _bridge.ensureReady(requestPermission: false);
    if (!ok) return;
    try {
      await _bridge.plugin.show(
        id: _testNotificationId,
        title: 'Bifu 通知测试',
        body: '能看到这条，说明系统通知权限与通知渠道都正常。',
        payload: NoticePayload.encodeCenter(),
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            channelId,
            _channelName,
            channelDescription: _channelDescription,
            icon: _SystemNotificationBridge.icon,
            importance: Importance.high,
            priority: Priority.high,
            autoCancel: true,
          ),
        ),
      );
    } on Object {
      // 同上
    }
  }
}

/// 全应用共用实例，统一插件初始化与点击分发。
final noticeNotifier = NoticeSystemNotifier();
