import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data/account_store.dart';
import 'data/client.dart';
import 'data/filter_engine.dart';
import 'data/local_db.dart';
import 'data/notice_center.dart';
import 'data/notice_notifier.dart';
import 'data/repo.dart';
import 'data/settings.dart';

/// Android 原生 `BifuBackgroundJobService` 启动无头 FlutterEngine 时调用的后台入口。
///
/// 目前只有一类任务：`check_notices` —— 按前台同一套开关拉一次通知，把新到的推到
/// 系统通知栏。拉取、去重、文案都复用 [NoticeCenter] 与 `noticeNotifier`，后台不另
/// 写一套判断，前台回来时再用 `reloadFromStorage()` 同步这份结果。
///
/// 原生侧在任务结束（或 45 秒超时）后会销毁引擎，这里无论成败都要回报 `finish`。
@pragma('vm:entry-point')
Future<void> bifuBackgroundMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('bifu/background');
  try {
    final task = await channel.invokeMethod<String>('takeTask');
    if (task == null || task.isEmpty) return;
    if (task == _taskCheckNotices) {
      await _runBackgroundNoticeCheck();
    }
  } on Object {
    // 后台任务吞掉未捕获异常，确保总能向原生层回报 finish 释放引擎。
  } finally {
    try {
      await channel.invokeMethod<void>('finish');
    } on Object {
      // 忽略
    }
  }
}

/// 与 Kotlin 侧 `BifuScheduleManager.TASK_CHECK_NOTICES` 对齐。
const _taskCheckNotices = 'check_notices';

Future<void> _runBackgroundNoticeCheck() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  final settings = BifuSettings(prefs);
  if (!settings.notifySystem) return;

  final appDir = await getApplicationDocumentsDirectory();
  final accounts = await AccountStore.open(appDir);
  if (!accounts.isLoggedIn) return;

  final db = await LocalDb.open();
  final filter = FilterEngine(db, settings);
  final repo = ZhihuRepo(
    client: ZhihuHttpClient(accounts),
    accounts: accounts,
    settings: settings,
    db: db,
    filter: filter,
  );
  final center = NoticeCenter(
    repo: repo,
    settings: settings,
    accounts: accounts,
    prefs: prefs,
  );
  Future<void>? notifyFuture;
  center.onSystemNotify = (fresh) {
    notifyFuture = noticeNotifier.showNotices(
      fresh,
      requestPermission: false,
    );
  };
  try {
    await center.refresh(announce: true);
    if (notifyFuture != null) await notifyFuture;
  } finally {
    center.dispose();
  }
}
