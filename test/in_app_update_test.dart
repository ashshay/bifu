import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bifu/data/native_channels.dart';
import 'package:bifu/data/update.dart';
import 'package:bifu/data/update_controller.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

/// 假 GitHub Release 附件服务器：支持 Range，可配置慢速分块，便于测断点续传。
class _AssetServer {
  _AssetServer(
    this.payload, {
    this.supportsRange = true,
    this.chunkSize = 0,
    this.chunkDelay = Duration.zero,
    this.statusCode,
    this.redirectTo,
  });

  final List<int> payload;
  final bool supportsRange;
  final int chunkSize;
  final Duration chunkDelay;
  final int? statusCode;

  /// 设置为非空时只回一个 302，模拟 GitHub 把附件跳到 CDN 的那一跳。
  final String? redirectTo;

  HttpServer? _server;
  final List<String?> rangeHeaders = [];

  String get url => 'http://127.0.0.1:${_server!.port}/bifu.apk';

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server!.listen((request) async {
      final response = request.response;
      rangeHeaders.add(request.headers.value(HttpHeaders.rangeHeader));
      if (redirectTo != null) {
        response.statusCode = HttpStatus.found;
        response.headers.set(HttpHeaders.locationHeader, redirectTo!);
        await response.close();
        return;
      }
      if (statusCode != null) {
        response.statusCode = statusCode!;
        await response.close();
        return;
      }
      final range = request.headers.value(HttpHeaders.rangeHeader);
      List<int> body = payload;
      if (supportsRange && range != null) {
        final match = RegExp(r'bytes=(\d+)-').firstMatch(range);
        final start = int.parse(match!.group(1)!);
        body = payload.sublist(start);
        response.statusCode = HttpStatus.partialContent;
        response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $start-${payload.length - 1}/${payload.length}',
        );
      }
      response.headers.contentType = ContentType.binary;
      response.headers.contentLength = body.length;
      if (chunkSize <= 0) {
        response.add(body);
      } else {
        for (var i = 0; i < body.length; i += chunkSize) {
          final end = i + chunkSize > body.length ? body.length : i + chunkSize;
          response.add(body.sublist(i, end));
          await response.flush();
          if (chunkDelay > Duration.zero)
            await Future<void>.delayed(chunkDelay);
        }
      }
      await response.close();
    });
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
  }
}

/// 一个「像 APK」的载荷：ZIP 魔数 + 随机正文（下载器只校验头四个字节）。
List<int> _apkPayload(int length) {
  final bytes = <int>[0x50, 0x4b, 0x03, 0x04];
  var seed = 7;
  for (var i = 4; i < length; i++) {
    seed = (seed * 1103515245 + 12345) & 0x7fffffff;
    bytes.add(seed & 0xff);
  }
  return bytes;
}

UpdateInfo _infoFor(
  String url,
  List<int> payload, {
  String version = '1.3.0',
  String? digest,
}) {
  return UpdateInfo(
    version: version,
    tag: 'v$version',
    notes: '- 应用内下载安装',
    pageUrl: 'https://github.com/ashshay/bifu/releases/tag/v$version',
    downloadUrl: url,
    assetName: 'bifu-$version-arm64.apk',
    digest: digest ?? 'sha256:${sha256.convert(payload)}',
    size: payload.length,
  );
}

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('bifu_update_test_');
  });

  tearDown(() async {
    if (dir.existsSync()) await dir.delete(recursive: true);
  });

  UpdateController controllerFor(
    Future<ApkInstallResult> Function(String)? install,
  ) {
    final controller = UpdateController(
      directoryResolver: () async => Directory('${dir.path}/updates'),
      installer: install ?? (_) async => const ApkInstallResult('started'),
      inspector: (_) async => null,
      permissionOpener: () async => true,
      currentVersion: () async => '1.2.0',
    );
    addTearDown(controller.dispose);
    return controller;
  }

  group('内置下载器', () {
    test('从附件地址下载完整 APK：进度推进、sha256 通过、落进 updates/', () async {
      final payload = _apkPayload(64 * 1024);
      final server = _AssetServer(payload, chunkSize: 8 * 1024);
      await server.start();
      addTearDown(server.stop);
      final controller = controllerFor(null);
      final info = _infoFor(server.url, payload);

      await controller.start(info);

      expect(controller.isReady, isTrue, reason: controller.error ?? '');
      expect(controller.error, isNull);
      expect(controller.package, isNotNull);
      final file = controller.package!;
      expect(file.existsSync(), isTrue);
      expect(file.path, contains('updates'));
      expect(file.path, endsWith('bifu-v1.3.0-arm64.apk'));
      expect(file.readAsBytesSync().toList(), payload);
      expect(controller.progress, 1);
      expect(controller.received, payload.length);
      expect(controller.total, payload.length);
      expect(server.rangeHeaders, everyElement(isNull));
      // 元数据落在旁边，下次冷启动 restore() 能直接认出来。
      expect(File('${file.path}.json').existsSync(), isTrue);
      expect(controller.statusText, contains('安装包已就绪'));
    });

    test('已有 .part 时走 Range 续传，只补剩下的字节', () async {
      final payload = _apkPayload(48 * 1024);
      final server = _AssetServer(payload);
      await server.start();
      addTearDown(server.stop);
      final controller = controllerFor(null);
      final info = _infoFor(server.url, payload);

      final updates = Directory('${dir.path}/updates')
        ..createSync(recursive: true);
      final part = File('${updates.path}/bifu-v1.3.0-arm64.apk.part');
      final already = payload.sublist(0, 10 * 1024);
      part.writeAsBytesSync(already);

      await controller.start(info);

      expect(server.rangeHeaders.single, 'bytes=${already.length}-');
      expect(controller.isReady, isTrue, reason: controller.error ?? '');
      expect(controller.package!.readAsBytesSync().toList(), payload);
      expect(part.existsSync(), isFalse);
    });

    test('附件地址 302 跳到 CDN：跟着重定向把整包下完', () async {
      final payload = _apkPayload(24 * 1024);
      final cdn = _AssetServer(payload);
      await cdn.start();
      addTearDown(cdn.stop);
      final entry = _AssetServer(const [], redirectTo: cdn.url);
      await entry.start();
      addTearDown(entry.stop);

      final controller = controllerFor(null);
      final info = _infoFor(entry.url, payload);

      await controller.start(info);

      expect(controller.isReady, isTrue, reason: controller.error ?? '');
      expect(controller.package!.readAsBytesSync().toList(), payload);
    });

    test('服务器不支持 Range：忽略断点整包重下，不会写重复字节', () async {
      final payload = _apkPayload(32 * 1024);
      final server = _AssetServer(payload, supportsRange: false);
      await server.start();
      addTearDown(server.stop);
      final controller = controllerFor(null);
      final info = _infoFor(server.url, payload);

      final updates = Directory('${dir.path}/updates')
        ..createSync(recursive: true);
      File(
        '${updates.path}/bifu-v1.3.0-arm64.apk.part',
      ).writeAsBytesSync(payload.sublist(0, 4096));

      await controller.start(info);

      expect(server.rangeHeaders.single, 'bytes=4096-');
      expect(controller.isReady, isTrue, reason: controller.error ?? '');
      expect(controller.package!.readAsBytesSync().toList(), payload);
    });

    test('sha256 对不上：丢包并失败，不留下可安装文件', () async {
      final payload = _apkPayload(16 * 1024);
      final server = _AssetServer(payload);
      await server.start();
      addTearDown(server.stop);
      final controller = controllerFor(null);
      final info = _infoFor(server.url, payload, digest: 'sha256:${'0' * 64}');

      await controller.start(info);

      expect(controller.hasFailed, isTrue);
      expect(controller.isReady, isFalse);
      expect(controller.error, contains('sha256'));
      final apk = File('${dir.path}/updates/bifu-v1.3.0-arm64.apk');
      expect(apk.existsSync(), isFalse);
      expect(File('${apk.path}.part').existsSync(), isFalse);
    });

    test('附件其实是 HTML 错误页：按非 APK 拒绝', () async {
      final payload = utf8.encode('<html>302 to login</html>');
      final server = _AssetServer(payload);
      await server.start();
      addTearDown(server.stop);
      final controller = controllerFor(null);
      final info = _infoFor(server.url, payload);

      await controller.start(info);

      expect(controller.hasFailed, isTrue);
      expect(controller.error, contains('不是 APK'));
    });

    test('HTTP 404 给出可读原因，并提示去发布页', () async {
      final controller = controllerFor(null);
      final server = _AssetServer(const [], statusCode: 404);
      await server.start();
      addTearDown(server.stop);
      final info = _infoFor(server.url, const []);

      await controller.start(info);

      expect(controller.hasFailed, isTrue);
      expect(controller.error, contains('404'));
      expect(controller.error, contains('GitHub 发布页'));
    });

    test('暂停后 resume 从断点继续，最终整包校验通过', () async {
      final payload = _apkPayload(96 * 1024);
      final server = _AssetServer(
        payload,
        chunkSize: 4 * 1024,
        chunkDelay: const Duration(milliseconds: 12),
      );
      await server.start();
      addTearDown(server.stop);
      final controller = controllerFor(null);
      final info = _infoFor(server.url, payload);

      final running = controller.start(info);
      // 等到确实收到一段数据再暂停，避免刚建连就掐断。
      for (var i = 0; i < 200 && controller.received == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await controller.pause();
      await running;
      expect(controller.isPaused, isTrue);
      final downloaded = controller.received;
      expect(downloaded, greaterThan(0));
      expect(downloaded, lessThan(payload.length));

      await controller.resume();

      expect(controller.isReady, isTrue, reason: controller.error ?? '');
      expect(controller.package!.readAsBytesSync().toList(), payload);
      expect(
        server.rangeHeaders.whereType<String>(),
        isNotEmpty,
        reason: 'resume 必须带 Range 头',
      );
    });

    test('取消下载会清掉 .part 并回到 idle', () async {
      final payload = _apkPayload(96 * 1024);
      final server = _AssetServer(
        payload,
        chunkSize: 4 * 1024,
        chunkDelay: const Duration(milliseconds: 12),
      );
      await server.start();
      addTearDown(server.stop);
      final controller = controllerFor(null);
      final info = _infoFor(server.url, payload);

      final running = controller.start(info);
      for (var i = 0; i < 200 && controller.received == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await controller.cancel();
      await running;

      expect(controller.phase, UpdatePhase.idle);
      expect(controller.package, isNull);
      final updates = Directory('${dir.path}/updates');
      final leftovers = updates.existsSync()
          ? updates.listSync().whereType<File>().toList()
          : const <File>[];
      expect(leftovers, isEmpty);
    });

    test('restore 找回上次下好没装的包，并清掉比当前版本旧的包', () async {
      final updates = Directory('${dir.path}/updates')
        ..createSync(recursive: true);
      final payload = _apkPayload(8 * 1024);
      final newer = File('${updates.path}/bifu-v1.3.0-arm64.apk')
        ..writeAsBytesSync(payload);
      File('${newer.path}.json').writeAsStringSync(
        jsonEncode({
          'version': '1.3.0',
          'tag': 'v1.3.0',
          'notes': '- 说明',
          'pageUrl': 'https://github.com/ashshay/bifu/releases/tag/v1.3.0',
          'downloadUrl': 'https://example.com/bifu-1.3.0-arm64.apk',
          'assetName': 'bifu-1.3.0-arm64.apk',
          'size': payload.length,
        }),
      );
      final older = File('${updates.path}/bifu-v1.0.0-arm64.apk')
        ..writeAsBytesSync(payload);

      final controller = controllerFor(null);
      await controller.restore();

      expect(controller.isReady, isTrue);
      expect(controller.package?.existsSync(), isTrue);
      expect(controller.package?.lengthSync(), payload.length);
      expect(controller.info?.version, '1.3.0');
      expect(controller.package?.path, endsWith('bifu-v1.3.0-arm64.apk'));
      expect(older.existsSync(), isFalse, reason: '比当前版本旧的缓存要清掉');
      expect(controller.statusText, contains('安装包已就绪'));
    });

    test('restore 时元数据丢了，也能从文件名认出主版本', () async {
      final updates = Directory('${dir.path}/updates')
        ..createSync(recursive: true);
      File(
        '${updates.path}/bifu-v1.3.0-arm64.apk',
      ).writeAsBytesSync(_apkPayload(1024));

      final controller = controllerFor(null);
      await controller.restore();

      expect(controller.isReady, isTrue);
      expect(controller.info?.version, '1.3.0');
      expect(controller.info?.canDownloadInApp, isFalse);
    });

    test('install 把包交给系统安装器；缺权限时保持 ready 等用户授权', () async {
      final updates = Directory('${dir.path}/updates')
        ..createSync(recursive: true);
      final apk = File('${updates.path}/bifu-v1.3.0-arm64.apk')
        ..writeAsBytesSync(_apkPayload(4096));
      File('${apk.path}.json').writeAsStringSync(
        jsonEncode({
          'version': '1.3.0',
          'tag': 'v1.3.0',
          'pageUrl': 'https://github.com/ashshay/bifu/releases/tag/v1.3.0',
        }),
      );

      final calls = <String>[];
      var needsPermission = true;
      final controller = controllerFor((path) async {
        calls.add(path);
        return needsPermission
            ? const ApkInstallResult(ApkInstallResult.permissionRequired)
            : const ApkInstallResult(ApkInstallResult.started);
      });
      await controller.restore();

      final denied = await controller.install();
      expect(denied.needsPermission, isTrue);
      expect(controller.isReady, isTrue, reason: '授权流程结束后还能再点安装');
      expect(calls.single, endsWith('bifu-v1.3.0-arm64.apk'));

      needsPermission = false;
      final started = await controller.install();
      expect(started.isStarted, isTrue);
      expect(controller.isReady, isTrue);
      expect(calls.length, 2);
    });

    test('安装包不在了：install 返回 missing 并把状态打回 failed', () async {
      final controller = controllerFor(null);
      final result = await controller.install();
      expect(result.status, ApkInstallResult.missing);
      expect(controller.hasFailed, isTrue);
      expect(controller.error, contains('重新下载'));
    });
  });

  group('文件名与版本', () {
    test('按版本与架构生成缓存文件名', () {
      final info = _infoFor(
        'https://example.com/a.apk',
        const [],
        version: '1.3.0',
      );
      expect(UpdateController.fileNameFor(info), 'bifu-v1.3.0-arm64.apk');
      final universal = UpdateInfo(
        version: '1.3.0',
        tag: 'v1.3.0',
        notes: '',
        assetName: 'bifu-1.3.0-x86_64.apk',
      );
      expect(
        UpdateController.fileNameFor(universal),
        'bifu-v1.3.0-universal.apk',
      );
    });
  });
}
