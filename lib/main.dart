import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'data/account_store.dart';
import 'data/client.dart';
import 'data/filter_engine.dart';
import 'data/image_disk_cache.dart';
import 'data/local_db.dart';
import 'data/notice_center.dart';
import 'data/repo.dart';
import 'data/settings.dart';
import 'data/update.dart';
import 'platform_support.dart';
import 'ui/predictive_back.dart';

Future<void> main() async {
  final _sw = Stopwatch()..start();
  void _t(String m) => debugPrint('BIFU_T $m ${_sw.elapsedMilliseconds}ms');
  _t('main.start');
  WidgetsFlutterBinding.ensureInitialized();
  installPredictiveBackProbes();
  unawaited(PredictiveBackCompat.probe());
  // 扩容图片内存池，配合异步磁盘缓存避免高频滚动期反复解码与网络回拉。
  // iOS 的 jetsam 比 Android 更早介入，单独把上限压低到 96 MB。
  PaintingBinding.instance.imageCache
    ..maximumSize = 1500
    ..maximumSizeBytes = (bifuIsIOS ? 96 : 150) << 20;
  // 并行完成互不依赖的本地存储初始化，版本号读取不再阻塞首帧与首页推荐流启动。
  final (prefs, appDir, cacheDir, db) = await (
    SharedPreferences.getInstance(),
    getApplicationDocumentsDirectory(),
    getTemporaryDirectory(),
    LocalDb.open(),
  ).wait;
  _t('prefs+dirs+db');
  unawaited(Updater.loadInstalledVersion());
  final settings = BifuSettings(prefs);
  final filter = FilterEngine(db, settings);
  final (_, accounts, _) = await (
    ImageDiskCache.init(cacheDir),
    AccountStore.open(appDir),
    filter.init(),
  ).wait;
  _t('cache+accounts+filter');
  ImageDiskCache.bindZhihuCookieProvider(() => accounts.session.cookies);
  final client = ZhihuHttpClient(accounts);
  final repo = ZhihuRepo(
    client: client,
    accounts: accounts,
    settings: settings,
    db: db,
    filter: filter,
  );
  final notices = NoticeCenter(
    repo: repo,
    settings: settings,
    accounts: accounts,
    prefs: prefs,
  );

  _t('before runApp');
  runApp(
    BifuApp(
      settings: settings,
      accounts: accounts,
      db: db,
      filter: filter,
      repo: repo,
      notices: notices,
    ),
  );
}
