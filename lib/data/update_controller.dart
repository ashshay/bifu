/// 应用内更新的下载器：直接从 GitHub Release 附件拉 APK，落到 `<cache>/updates/`，
/// 支持断点续传、进度/速度展示、sha256 与包名/版本校验，最后交给系统安装器。
///
/// 与 `update.dart` 的分工：那边只管「有没有新版本、附件地址是什么」，
/// 这里只管「把那个包安全地拿到手、装上去」。整个应用共享一份实例，
/// 所以弹窗关掉以后下载继续跑，设置页里还能看到进度并继续安装。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'native_channels.dart';
import 'update.dart';

/// 下载器状态机。
enum UpdatePhase {
  /// 什么都没在跑：要么还没点下载，要么上一次已经取消。
  idle,

  /// 正在往 `<cache>/updates/` 里写字节。
  downloading,

  /// 用户主动暂停，或者切后台被系统掐了连接；`.part` 留在磁盘上。
  paused,

  /// 下完了，正在校验 sha256 / APK 结构 / 包名与版本。
  verifying,

  /// 安装包就绪，可以点「立即安装」。
  ready,

  /// 已经把 Intent 交给系统安装器。
  installing,

  /// 下载或校验失败，[UpdateController.error] 里有原因。
  failed,
}

/// 应用内更新的唯一状态持有者。
class UpdateController extends ChangeNotifier {
  UpdateController({
    Future<Directory> Function()? directoryResolver,
    Future<ApkInstallResult> Function(String path)? installer,
    Future<bool> Function()? permissionOpener,
    Future<ApkInspection?> Function(String path)? inspector,
    Future<String> Function()? currentVersion,
  }) : _resolveDirectory = directoryResolver ?? _defaultDirectory,
       _installer = installer ?? NativeChannels.installApk,
       _permissionOpener =
           permissionOpener ?? NativeChannels.openInstallPermissionSettings,
       _inspector = inspector ?? NativeChannels.inspectApk,
       _currentVersion = currentVersion ?? Updater.currentVersion;

  /// 下载限速每 180ms 刷一次界面：比逐块通知省得多，进度条也够顺。
  static const _progressInterval = Duration(milliseconds: 180);

  final Future<Directory> Function() _resolveDirectory;
  final Future<ApkInstallResult> Function(String path) _installer;
  final Future<bool> Function() _permissionOpener;
  final Future<ApkInspection?> Function(String path) _inspector;
  final Future<String> Function() _currentVersion;

  UpdateInfo? _info;
  UpdatePhase _phase = UpdatePhase.idle;
  int _received = 0;
  int _total = 0;
  double _speed = 0;
  String? _error;
  File? _package;

  /// 每次开始/取消都自增，异步回调据此判断自己是不是已经过期。
  int _runToken = 0;
  bool _pauseRequested = false;
  bool _disposed = false;
  HttpClient? _client;

  /// 正在跑的下载任务；取消时要等它退出（Windows 上打开中的文件删不掉）。
  Future<void>? _active;
  String? _selfName;
  String? _selfVersion;

  UpdateInfo? get info => _info;
  UpdatePhase get phase => _phase;
  int get received => _received;
  int get total => _total;

  /// 每秒字节数，暂停/完成后归零。
  double get speed => _speed;
  String? get error => _error;
  File? get package => _package;

  bool get isDownloading => _phase == UpdatePhase.downloading;
  bool get isPaused => _phase == UpdatePhase.paused;
  bool get isVerifying => _phase == UpdatePhase.verifying;
  bool get isReady => _phase == UpdatePhase.ready;
  bool get isInstalling => _phase == UpdatePhase.installing;
  bool get hasFailed => _phase == UpdatePhase.failed;
  bool get isBusy => isDownloading || isVerifying;

  /// 有下载器相关的状态要在设置页里露出来。
  bool get isActive => _phase != UpdatePhase.idle;

  /// 0..1；总大小未知时返回 null（进度条走不确定动画）。
  double? get progress {
    if (_phase == UpdatePhase.ready) return 1;
    if (_total <= 0) return null;
    return (_received / _total).clamp(0.0, 1.0);
  }

  String get percentLabel {
    final value = progress;
    return value == null ? '' : '${(value * 100).round()}%';
  }

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 MB';
    const mb = 1024 * 1024;
    if (bytes >= mb) {
      final value = bytes / mb;
      return '${value.toStringAsFixed(value >= 100 ? 0 : 1)} MB';
    }
    final value = bytes / 1024;
    return '${value.toStringAsFixed(0)} KB';
  }

  String get receivedLabel {
    if (_total > 0) return '${formatBytes(_received)} / ${formatBytes(_total)}';
    return formatBytes(_received);
  }

  String get speedLabel {
    if (_speed <= 0) return '';
    return '${formatBytes(_speed.round())}/s';
  }

  /// 剩余时间粗估，拿不到就用空串。
  String get remainingLabel {
    if (!isDownloading || _speed <= 0 || _total <= 0) return '';
    final left = _total - _received;
    if (left <= 0) return '';
    final seconds = (left / _speed).round();
    if (seconds <= 1) return '即将完成';
    if (seconds < 60) return '约 $seconds 秒';
    final minutes = (seconds / 60).round();
    return '约 $minutes 分钟';
  }

  /// 设置页那一行、弹窗状态栏共用的中文状态。
  String get statusText {
    switch (_phase) {
      case UpdatePhase.idle:
        return _info == null ? '未开始下载' : '待下载';
      case UpdatePhase.downloading:
        final parts = <String>[
          '正在下载 $percentLabel',
          receivedLabel,
          if (speedLabel.isNotEmpty) speedLabel,
          if (remainingLabel.isNotEmpty) remainingLabel,
        ];
        return parts.where((e) => e.isNotEmpty).join(' · ');
      case UpdatePhase.paused:
        return '已暂停 · 已下载 ${formatBytes(_received)}';
      case UpdatePhase.verifying:
        return '正在校验安装包…';
      case UpdatePhase.ready:
        return '安装包已就绪${_total > 0 ? ' · ${formatBytes(_total)}' : ''}';
      case UpdatePhase.installing:
        return '正在打开系统安装器…';
      case UpdatePhase.failed:
        return _error ?? '下载失败';
    }
  }

  /// `<cache>/updates`，与 FileProvider 暴露的路径一致。
  static Future<Directory> _defaultDirectory() async {
    final cache = await getTemporaryDirectory();
    return Directory(p.join(cache.path, Updater.downloadDirName));
  }

  Future<Directory> _directory() async {
    final dir = await _resolveDirectory();
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir;
  }

  /// 本地安装包文件名：`bifu-v1.1.0-arm64.apk`。
  static String fileNameFor(UpdateInfo info) {
    final arch = info.assetName.toLowerCase().contains('arm64')
        ? 'arm64'
        : 'universal';
    final version = info.version.replaceAll(RegExp(r'[^0-9._-]'), '_');
    return 'bifu-v$version-$arch.apk';
  }

  /// 启动时扫一遍缓存：上次下好但没装的包，直接摆成「安装包已就绪」，
  /// 不用为了装一个已经躺在本地的 APK 再下一遍。
  Future<void> restore() async {
    if (_phase != UpdatePhase.idle && _phase != UpdatePhase.failed) return;
    final Directory dir;
    try {
      dir = await _directory();
    } on Object {
      return;
    }
    final current = await _currentVersion();
    final packages = <File>[];
    for (final entity in dir.listSync()) {
      if (entity is! File) continue;
      if (!entity.path.endsWith('.apk')) continue;
      packages.add(entity);
    }
    if (packages.isEmpty) return;
    // 最新的包优先：按修改时间倒序，取第一个仍然比当前版本新的。
    packages.sort(
      (a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()),
    );
    for (final file in packages) {
      final meta = _readMeta(file);
      final version = meta?.version ?? _versionFromName(file.path);
      if (version == null) continue;
      if (Updater.compareVersions(version, current) <= 0) {
        // 已经装上去了（或比当前版本还旧），别留着占地方。
        _deleteQuietly(file);
        _deleteQuietly(File('${file.path}.json'));
        continue;
      }
      // 元数据丢了也要能装：至少从文件名认出主版本，弹窗里才有一行可点的入口。
      _info =
          meta ??
          UpdateInfo(
            version: version,
            tag: 'v$version',
            notes: '',
            assetName: p.basename(file.path),
            size: file.lengthSync(),
          );
      _package = file;
      _total = file.lengthSync();
      _received = _total;
      _phase = UpdatePhase.ready;
      _error = null;
      _notify();
      return;
    }
  }

  String? _versionFromName(String path) {
    final match = RegExp(r'bifu-v?(\d[0-9._]*)-').firstMatch(p.basename(path));
    if (match == null) return null;
    final value = match.group(1)!.replaceAll('_', '.');
    return Updater.normalizeVersion(value).isEmpty ? null : value;
  }

  UpdateInfo? _readMeta(File apk) {
    final meta = File('${apk.path}.json');
    if (!meta.existsSync()) return null;
    try {
      final decoded = jsonDecode(meta.readAsStringSync());
      if (decoded is! Map) return null;
      final version = decoded['version']?.toString() ?? '';
      if (version.isEmpty) return null;
      return UpdateInfo(
        version: version,
        tag: decoded['tag']?.toString() ?? 'v$version',
        notes: decoded['notes']?.toString() ?? '',
        name: decoded['name']?.toString() ?? '',
        pageUrl: decoded['pageUrl']?.toString() ?? '',
        downloadUrl: decoded['downloadUrl']?.toString() ?? '',
        assetName: decoded['assetName']?.toString() ?? '',
        digest: decoded['digest']?.toString() ?? '',
        size: int.tryParse(decoded['size']?.toString() ?? '') ?? 0,
      );
    } on Object {
      return null;
    }
  }

  void _writeMeta(File apk, UpdateInfo info) {
    try {
      File('${apk.path}.json').writeAsStringSync(
        jsonEncode(<String, Object?>{
          'version': info.version,
          'tag': info.tag,
          'name': info.name,
          'notes': info.notes,
          'pageUrl': info.pageUrl,
          'downloadUrl': info.downloadUrl,
          'assetName': info.assetName,
          'digest': info.digest,
          'size': info.size,
        }),
      );
    } on Object {
      // 元数据写不进去不影响安装，restore() 还能从文件名认出主版本。
    }
  }

  /// 开始（或续上）下载 [info] 对应的 APK。
  Future<void> start(UpdateInfo info) async {
    if (isBusy && _info?.downloadUrl == info.downloadUrl) return;
    if (isReady &&
        _package != null &&
        _info?.downloadUrl == info.downloadUrl &&
        _package!.existsSync()) {
      return;
    }
    final sameTarget = _info?.downloadUrl == info.downloadUrl;
    ++_runToken;
    if (!sameTarget) {
      // 换成另一个安装包：把还在跑的那条连接掐掉，别让它继续往旧文件里写。
      _client?.close(force: true);
      _client = null;
    }
    _info = info;
    _error = null;
    _phase = UpdatePhase.downloading;
    // 续传时别把进度清零，界面会先在已有字节上接着算。
    if (!sameTarget) {
      _received = 0;
      _total = info.size > 0 ? info.size : 0;
    }
    _speed = 0;
    _notify();
    final running = _download(info);
    _active = running;
    try {
      await running;
    } finally {
      if (identical(_active, running)) _active = null;
    }
  }

  /// 暂停：掐掉连接，`.part` 留盘，回来还能续。
  Future<void> pause() async {
    if (!isDownloading) return;
    _pauseRequested = true;
    final client = _client;
    _client = null;
    client?.close(force: true);
    _phase = UpdatePhase.paused;
    _speed = 0;
    _notify();
  }

  /// 继续下载（走 Range 续传）。
  Future<void> resume() async {
    final info = _info;
    if (info == null) return;
    if (!isPaused && !hasFailed) return;
    await start(info);
  }

  /// 取消：把半截文件和元数据都删掉，回到 idle。
  Future<void> cancel() async {
    ++_runToken;
    _pauseRequested = true;
    final client = _client;
    _client = null;
    client?.close(force: true);
    final running = _active;
    if (running != null) {
      // 先等下载循环收掉写入流，再删文件，免得 Windows 上句柄占用删不掉。
      try {
        await running;
      } on Object {
        // 已经被掐断的连接不需要再关心。
      }
    }
    final info = _info;
    if (info != null) {
      try {
        final dir = await _directory();
        final apk = File(p.join(dir.path, fileNameFor(info)));
        _deleteQuietly(apk);
        _deleteQuietly(File('${apk.path}.part'));
        _deleteQuietly(File('${apk.path}.json'));
      } on Object {
        // 缓存目录都拿不到时没什么可删的。
      }
    }
    _package = null;
    _received = 0;
    _total = 0;
    _speed = 0;
    _error = null;
    _phase = UpdatePhase.idle;
    _notify();
  }

  /// 交给系统安装器；需要授权时保持 ready，让界面去引导用户开「安装未知应用」。
  Future<ApkInstallResult> install() async {
    final file = _package;
    if (file == null || !file.existsSync()) {
      _error = '安装包已不存在，请重新下载';
      _phase = UpdatePhase.failed;
      _package = null;
      _notify();
      return ApkInstallResult(ApkInstallResult.missing, _error!);
    }
    final previous = _phase;
    _phase = UpdatePhase.installing;
    _notify();
    final result = await _installer(file.path);
    if (result.isStarted) {
      _phase = UpdatePhase.ready;
      _error = null;
      _notify();
      return result;
    }
    if (result.needsPermission) {
      _phase = UpdatePhase.ready;
      _error = null;
      _notify();
      return result;
    }
    _phase = previous == UpdatePhase.ready
        ? UpdatePhase.ready
        : UpdatePhase.failed;
    _error = result.message.isEmpty ? '启动系统安装器失败' : result.message;
    if (result.status == ApkInstallResult.missing) {
      _package = null;
      _phase = UpdatePhase.failed;
    } else if (result.status == ApkInstallResult.older) {
      // 系统也会拒绝降级安装，这里先把脏包删掉，省得它占着缓存反复提示。
      _deleteQuietly(file);
      _deleteQuietly(File('${file.path}.json'));
      _package = null;
      _phase = UpdatePhase.failed;
    }
    _notify();
    return result;
  }

  /// 拉起「安装未知应用」的系统授权页。
  Future<bool> openInstallPermission() => _permissionOpener();

  Future<void> _download(UpdateInfo info) async {
    final token = ++_runToken;
    _pauseRequested = false;
    _speed = 0;
    final Directory dir;
    try {
      dir = await _directory();
    } on Object {
      _fail('拿不到应用缓存目录，无法保存安装包');
      return;
    }
    if (token != _runToken) return;

    final target = File(p.join(dir.path, fileNameFor(info)));
    final part = File('${target.path}.part');
    try {
      _cleanStaleFiles(dir, keep: target);
    } on Object {
      // 删旧文件失败不影响这次下载。
    }
    var written = part.existsSync() ? part.lengthSync() : 0;
    if (written == 0) {
      _deleteQuietly(part);
    }
    _received = written;
    var total = info.size > 0 ? info.size : written;
    if (total > 0 && written >= total) {
      _total = total;
      await _finish(part, target, info, token);
      return;
    }
    _total = total;
    _notify();

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15)
      ..idleTimeout = const Duration(seconds: 30)
      ..userAgent = 'Bifu/${Updater.displayVersion} (Android)';
    // 关掉自动解压：Range 的字节偏移必须和磁盘上的字节完全对应。
    client.autoUncompress = false;
    _client = client;
    IOSink? sink;
    try {
      final request = await client.getUrl(Uri.parse(info.downloadUrl));
      request.headers.set(HttpHeaders.acceptHeader, '*/*');
      if (written > 0) {
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=$written-');
      }
      final response = await request.close();
      if (token != _runToken) {
        await response.drain<void>();
        return;
      }
      if (response.statusCode == HttpStatus.ok) {
        // 服务器忽略 Range：只能从头写。
        written = 0;
        _received = 0;
        _deleteQuietly(part);
      } else if (response.statusCode ==
          HttpStatus.requestedRangeNotSatisfiable) {
        await response.drain<void>();
        _deleteQuietly(part);
        _received = 0;
        _total = info.size > 0 ? info.size : 0;
        // 本地断点比远端还大（缓存损坏），清掉重来一次。
        unawaited(_download(info));
        return;
      } else if (response.statusCode != HttpStatus.partialContent) {
        await response.drain<void>();
        _fail(_httpMessage(response.statusCode));
        return;
      }

      final remoteLength = response.contentLength;
      if (remoteLength > 0) {
        total = written + remoteLength;
        _total = total;
      }
      _phase = UpdatePhase.downloading;
      _notify();

      sink = part.openWrite(
        mode: written > 0 ? FileMode.append : FileMode.write,
      );
      var lastNotify = DateTime.now();
      var sampleAt = DateTime.now();
      var sampleBytes = _received;
      await for (final chunk in response) {
        if (token != _runToken || _pauseRequested) break;
        sink.add(chunk);
        _received += chunk.length;
        final now = DateTime.now();
        if (now.difference(lastNotify) >= _progressInterval) {
          final elapsed = now.difference(sampleAt).inMicroseconds / 1e6;
          if (elapsed > 0.05) {
            final instant = (_received - sampleBytes) / elapsed;
            _speed = _speed <= 0 ? instant : _speed * 0.55 + instant * 0.45;
          }
          sampleAt = now;
          sampleBytes = _received;
          lastNotify = now;
          _notify();
        }
      }
      await sink.flush();
      final pending = sink;
      sink = null;
      await pending.close();
      if (token != _runToken) return;
      if (_pauseRequested) {
        _phase = UpdatePhase.paused;
        _speed = 0;
        _notify();
        return;
      }
      await _finish(part, target, info, token);
    } on Object catch (error) {
      if (token != _runToken) return;
      if (_pauseRequested) {
        if (_phase != UpdatePhase.paused) {
          _phase = UpdatePhase.paused;
          _speed = 0;
          _notify();
        }
        return;
      }
      _fail(_networkMessage(error));
    } finally {
      if (sink != null) {
        try {
          await sink.close();
        } on Object {
          // 连接已被掐断，写入流收尾失败无所谓，字节已经在磁盘上。
        }
      }
      client.close(force: true);
      if (identical(_client, client)) _client = null;
    }
  }

  /// 校验 + 落盘。任何一步不过都当脏包丢掉，绝不让它进安装器。
  Future<void> _finish(
    File part,
    File target,
    UpdateInfo info,
    int token,
  ) async {
    if (token != _runToken) return;
    _phase = UpdatePhase.verifying;
    _speed = 0;
    _notify();

    if (!part.existsSync() || part.lengthSync() == 0) {
      _fail('下载中断，安装包不完整，请重试');
      return;
    }
    if (!_looksLikeApk(part)) {
      _deleteQuietly(part);
      _fail('下载到的文件不是 APK（附件地址可能已失效），请重试');
      return;
    }

    final expected = info.sha256;
    if (expected.isNotEmpty) {
      String actual;
      try {
        actual = (await sha256.bind(part.openRead()).first).toString();
      } on Object {
        _fail('安装包读取失败，请重试');
        return;
      }
      if (token != _runToken) return;
      if (actual != expected) {
        _deleteQuietly(part);
        _fail('安装包 sha256 校验不一致，已丢弃，请重新下载');
        return;
      }
    }

    final inspection = await _inspector(part.path);
    if (token != _runToken) return;
    if (inspection != null) {
      final self = await _selfPackage();
      if (self != null) {
        if (inspection.packageName != self.packageName) {
          _deleteQuietly(part);
          _fail('安装包不是 Bifu（${inspection.packageName}），已丢弃');
          return;
        }
        final remoteVersion = inspection.versionName.isEmpty
            ? info.version
            : inspection.versionName;
        if (Updater.compareVersions(remoteVersion, self.version) < 0) {
          _deleteQuietly(part);
          _fail('安装包版本（$remoteVersion）比当前 v${self.version} 低，已丢弃');
          return;
        }
      }
    }

    try {
      _deleteQuietly(target);
      final renamed = await part.rename(target.path);
      _package = File(renamed.path);
      _writeMeta(_package!, info);
      _total = _package!.lengthSync();
      _received = _total;
      _phase = UpdatePhase.ready;
      _error = null;
      _speed = 0;
      _notify();
    } on Object catch (error) {
      _fail('保存安装包失败：$error');
    }
  }

  /// APK 是 ZIP 容器，头四个字节固定是 `PK\x03\x04`。
  bool _looksLikeApk(File file) {
    try {
      final handle = file.openSync();
      try {
        final header = handle.readSync(4);
        return header.length == 4 &&
            header[0] == 0x50 &&
            header[1] == 0x4b &&
            header[2] == 0x03 &&
            header[3] == 0x04;
      } finally {
        handle.closeSync();
      }
    } on Object {
      return false;
    }
  }

  /// 本机包名与版本，用来确认下到的包确实是 Bifu 的新版本。
  Future<({String packageName, String version})?> _selfPackage() async {
    if (_selfName != null && _selfVersion != null) {
      return (packageName: _selfName!, version: _selfVersion!);
    }
    try {
      final info = await PackageInfo.fromPlatform();
      _selfName = info.packageName;
      _selfVersion = info.version;
      return (packageName: info.packageName, version: info.version);
    } on Object {
      return null;
    }
  }

  void _cleanStaleFiles(Directory dir, {required File keep}) {
    final keepBase = p.basename(keep.path);
    for (final entity in dir.listSync()) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      if (name == keepBase || name.startsWith('$keepBase.')) continue;
      if (!name.startsWith('bifu-')) continue;
      // 别的版本留下的 .part / .apk / .json 一并清掉，避免越攒越多。
      _deleteQuietly(entity);
    }
  }

  void _deleteQuietly(File file) {
    try {
      if (file.existsSync()) file.deleteSync();
    } on Object {
      // 删不掉就当没删，下次再说。
    }
  }

  void _fail(String message) {
    _error = message;
    _phase = UpdatePhase.failed;
    _speed = 0;
    _notify();
  }

  String _httpMessage(int status) {
    return switch (status) {
      HttpStatus.notFound => '安装包地址已失效（HTTP 404），请到 GitHub 发布页下载',
      HttpStatus.forbidden => 'GitHub 拒绝了下载请求（HTTP 403），请稍后再试',
      HttpStatus.tooManyRequests => '下载请求太频繁（HTTP 429），请稍后再试',
      _ => '下载失败（HTTP $status）',
    };
  }

  String _networkMessage(Object error) {
    if (error is SocketException) {
      return '网络中断，已下载的部分已保留，点「继续」可续传';
    }
    if (error is HttpException) {
      return '下载连接异常：${error.message}';
    }
    if (error is FileSystemException) {
      return '写入安装包失败：${error.message}';
    }
    if (error is TimeoutException) {
      return '下载超时，已下载的部分已保留，点「继续」可续传';
    }
    return '下载失败：$error';
  }

  void _notify() {
    if (_disposed) return;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    ++_runToken;
    _pauseRequested = true;
    _client?.close(force: true);
    _client = null;
    super.dispose();
  }
}
