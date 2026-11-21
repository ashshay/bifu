import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'data/account_store.dart';
import 'data/client.dart';
import 'data/filter_engine.dart';
import 'data/local_db.dart';
import 'data/repo.dart';
import 'data/settings.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  final settings = BifuSettings(prefs);
  final appDir = await getApplicationDocumentsDirectory();
  final accounts = await AccountStore.open(appDir);
  final db = await LocalDb.open();
  final filter = FilterEngine(db, settings);
  await filter.init();
  final client = ZhihuHttpClient(accounts);
  final repo = ZhihuRepo(
    client: client,
    accounts: accounts,
    settings: settings,
    db: db,
    filter: filter,
  );

  runApp(
    BifuApp(
      settings: settings,
      accounts: accounts,
      db: db,
      filter: filter,
      repo: repo,
    ),
  );
}
