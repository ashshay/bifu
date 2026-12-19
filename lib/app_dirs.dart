import 'dart:io';

import 'package:path_provider/path_provider.dart';

Directory? _cached;

/// App 私有目录（与 `main.dart` 的账号 / 缓存同一处文档目录）。
///
/// 自定义背景图与个人页头图放在这里，只存在本机，不上传也不写回知乎。
Future<Directory> appDataDir() async {
  final existing = _cached;
  if (existing != null) return existing;
  final dir = await getApplicationDocumentsDirectory();
  await dir.create(recursive: true);
  _cached = dir;
  return dir;
}
