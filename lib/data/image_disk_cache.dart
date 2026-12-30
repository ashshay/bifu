import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

import '../core/zhihu_emojis.dart';
import '../platform_support.dart';
import 'account_store.dart';
import 'native_http.dart';

/// 轻量异步图片磁盘缓存：避免信息流回滑或切栏时把被内存 ImageCache 挤出的图片重新走网络下载。
///
/// - 复用单例 [HttpClient] 并按 URL 合并在途并发请求；
/// - 对 `zhimg.com` / `zhihu.com` 自动补齐 `Referer: https://www.zhihu.com/`，遇到 403/404 自动无 Referer 重试一次；
/// - 写盘采用临时文件原子替换 + `_generation` 代际防 `clear()` 竞态 + 写入次数/时间双节流异步 LRU 淘汰；
/// - 目录未初始化（如纯单元测试环境）时自动退化为直连拉取，兼容测试环境 [HttpOverrides]。
abstract final class ImageDiskCache {
  static Directory? _dir;
  static const _maxBytes = 64 * 1024 * 1024;
  static const _trimWriteStep = 20;
  static const _trimInterval = Duration(seconds: 60);

  static int _generation = 0;
  static int _writesSinceTrim = 0;
  static DateTime _lastTrimAt = DateTime.fromMillisecondsSinceEpoch(0);
  static bool _trimming = false;

  static final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 15)
    ..idleTimeout = const Duration(seconds: 30)
    ..maxConnectionsPerHost = 12;

  /// iOS 上图片也走 `bifu/http` 的系统 `URLSession`，与接口共用同一套网络栈。
  static Dio? _iosDio;

  static Dio _iosClient() {
    final existing = _iosDio;
    if (existing != null) return existing;
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 15),
        sendTimeout: const Duration(seconds: 15),
        followRedirects: true,
        validateStatus: (_) => true,
      ),
    );
    dio.httpClientAdapter = createBifuHttpAdapter(useIosNative: true);
    _iosDio = dio;
    return dio;
  }

  /// 同一个 URL 的在途网络请求合并，避免头像/卡片同帧重复下载。
  static final Map<String, Future<Uint8List>> _inflight = {};

  /// 刚上传完成的新图内存缓存（最多 16 张），供写回答预览态 0ms 瞬时出图。
  static final Map<String, Uint8List> _seeded = {};

  /// 可选的知乎主站 Cookie 提供器（仅发送给 `*.zhihu.com` 私有图床如 `pic-private.zhihu.com`）。
  static Map<String, String> Function()? _zhihuCookieProvider;

  static void bindZhihuCookieProvider(Map<String, String> Function() provider) {
    _zhihuCookieProvider = provider;
  }

  /// 将刚上传的本地图片字节立即写入预览缓存与异步磁盘缓存。
  static void seed(String url, Uint8List bytes) {
    if (url.isEmpty || bytes.isEmpty) return;
    final normalized = normalizeZhihuImageUrl(url);
    if (normalized.isEmpty) return;
    if (_seeded.length >= 16) {
      _seeded.remove(_seeded.keys.first);
    }
    _seeded[normalized] = bytes;
    final dir = _dir;
    if (dir != null) {
      final file = File(p.join(dir.path, _fileName(normalized)));
      _writeAsync(file, bytes, _generation);
    }
  }

  static Future<void> init(Directory cacheRoot) async {
    final dir = Directory(p.join(cacheRoot.path, 'bifu_images'));
    await dir.create(recursive: true);
    _dir = dir;
  }

  /// 清空磁盘图片缓存，并递增代际号以中止在途旧写入。
  static void clear() {
    _generation++;
    _seeded.clear();
    final dir = _dir;
    if (dir == null) return;
    unawaited(() async {
      try {
        await for (final entity in dir.list()) {
          if (entity is File) {
            try {
              await entity.delete();
            } on Object {
              // 忽略单个文件删失败。
            }
          }
        }
      } on Object {
        // 清理失败不影响主流程。
      }
    }());
  }

  @visibleForTesting
  static void resetForTest() {
    _generation++;
    _dir = null;
    _inflight.clear();
    _seeded.clear();
    _zhihuCookieProvider = null;
    _writesSinceTrim = 0;
    _trimming = false;
  }

  static String _fileName(String url) =>
      sha256.convert(utf8.encode(url)).toString();

  /// 返回已落盘的图片缓存文件（供超长图原生分块解码器按路径切片读取）。
  static Future<File?> cachedFileOf(String url) async {
    final dir = _dir;
    if (dir == null || url.trim().isEmpty) return null;
    for (final candidate in <String>{url, normalizeZhihuImageUrl(url)}) {
      if (candidate.isEmpty) continue;
      final file = File(p.join(dir.path, _fileName(candidate)));
      try {
        if (await file.exists()) return file;
      } on Object {
        // 继续尝试下一个候选地址。
      }
    }
    return null;
  }

  static Future<Uint8List> load(
    String url, {
    Map<String, String>? headers,
    StreamController<ImageChunkEvent>? chunkEvents,
  }) async {
    final seeded = _seeded[url] ?? _seeded[normalizeZhihuImageUrl(url)];
    if (seeded != null && seeded.isNotEmpty) {
      return seeded;
    }
    final dir = _dir;
    File? cacheFile;
    if (dir != null) {
      cacheFile = File(p.join(dir.path, _fileName(url)));
      try {
        if (await cacheFile.exists()) {
          final bytes = await cacheFile.readAsBytes();
          if (bytes.isNotEmpty) return bytes;
        }
      } on Object {
        // 读缓存失败继续走网络。
      }
    }
    final existing = _inflight[url];
    if (existing != null) return existing;
    final genAtStart = _generation;
    final future = _fetchWithFallback(
      url,
      headers: headers,
      chunkEvents: chunkEvents,
    );
    _inflight[url] = future;
    try {
      final bytes = await future;
      if (cacheFile != null && bytes.isNotEmpty) {
        _writeAsync(cacheFile, bytes, genAtStart);
      }
      return bytes;
    } finally {
      if (identical(_inflight[url], future)) {
        _inflight.remove(url);
      }
    }
  }

  static bool _isZhihuImageHost(String host) =>
      host == 'zhimg.com' ||
      host.endsWith('.zhimg.com') ||
      host == 'zhihu.com' ||
      host.endsWith('.zhihu.com');

  static bool _isZhihuPrivateHost(String host) =>
      host == 'zhihu.com' || host.endsWith('.zhihu.com');

  static Future<Uint8List> _fetchWithFallback(
    String url, {
    Map<String, String>? headers,
    StreamController<ImageChunkEvent>? chunkEvents,
  }) async {
    try {
      return await _fetch(
        url,
        headers: headers,
        includeReferer: true,
        chunkEvents: chunkEvents,
      );
    } on NetworkImageLoadException catch (e) {
      if (e.statusCode == HttpStatus.forbidden ||
          e.statusCode == HttpStatus.notFound) {
        return _fetch(
          url,
          headers: headers,
          includeReferer: false,
          chunkEvents: chunkEvents,
        );
      }
      rethrow;
    }
  }

  static Future<Uint8List> _fetch(
    String url, {
    Map<String, String>? headers,
    required bool includeReferer,
    StreamController<ImageChunkEvent>? chunkEvents,
  }) async {
    final uri = Uri.base.resolve(url);
    final host = uri.host.toLowerCase();
    if (bifuIsIOS) {
      final headerMap = <String, String>{};
      headers?.forEach((name, value) {
        if (!includeReferer &&
            name.toLowerCase() == HttpHeaders.refererHeader) {
          return;
        }
        headerMap[name] = value;
      });
      bool hasHeader(String lower) =>
          headerMap.keys.any((k) => k.toLowerCase() == lower);
      if (!hasHeader(HttpHeaders.userAgentHeader)) {
        headerMap[HttpHeaders.userAgentHeader] = defaultZhihuWebUserAgent;
      }
      if (includeReferer &&
          _isZhihuImageHost(host) &&
          !hasHeader(HttpHeaders.refererHeader)) {
        headerMap[HttpHeaders.refererHeader] = 'https://www.zhihu.com/';
      }
      if (_isZhihuPrivateHost(host) && !hasHeader(HttpHeaders.cookieHeader)) {
        final cookies = _zhihuCookieProvider?.call();
        if (cookies != null && cookies.isNotEmpty) {
          final cookieHeader = cookies.entries
              .where((e) => e.key.isNotEmpty && e.value.isNotEmpty)
              .map((e) => '${e.key}=${e.value}')
              .join('; ');
          if (cookieHeader.isNotEmpty) {
            headerMap[HttpHeaders.cookieHeader] = cookieHeader;
          }
        }
      }
      final response = await _iosClient().get<List<int>>(
        uri.toString(),
        options: Options(responseType: ResponseType.bytes, headers: headerMap),
      );
      final status = response.statusCode ?? 0;
      if (status != HttpStatus.ok) {
        throw NetworkImageLoadException(statusCode: status, uri: uri);
      }
      final data = response.data;
      final bytes = data == null
          ? Uint8List(0)
          : (data is Uint8List ? data : Uint8List.fromList(data));
      if (bytes.isEmpty) {
        throw StateError('NetworkImage is an empty file: $uri');
      }
      if (chunkEvents != null && !chunkEvents.isClosed) {
        chunkEvents.add(
          ImageChunkEvent(
            cumulativeBytesLoaded: bytes.length,
            expectedTotalBytes: bytes.length,
          ),
        );
      }
      return bytes;
    }
    final request = await _client.getUrl(uri);
    headers?.forEach((name, value) {
      if (!includeReferer && name.toLowerCase() == HttpHeaders.refererHeader) {
        return;
      }
      request.headers.set(name, value);
    });
    if (request.headers.value(HttpHeaders.userAgentHeader) == null) {
      request.headers.set(
        HttpHeaders.userAgentHeader,
        defaultZhihuWebUserAgent,
      );
    }
    if (includeReferer &&
        _isZhihuImageHost(host) &&
        request.headers.value(HttpHeaders.refererHeader) == null) {
      request.headers.set(HttpHeaders.refererHeader, 'https://www.zhihu.com/');
    }
    if (_isZhihuPrivateHost(host) &&
        request.headers.value(HttpHeaders.cookieHeader) == null) {
      final cookies = _zhihuCookieProvider?.call();
      if (cookies != null && cookies.isNotEmpty) {
        final cookieHeader = cookies.entries
            .where((e) => e.key.isNotEmpty && e.value.isNotEmpty)
            .map((e) => '${e.key}=${e.value}')
            .join('; ');
        if (cookieHeader.isNotEmpty) {
          request.headers.set(HttpHeaders.cookieHeader, cookieHeader);
        }
      }
    }
    final response = await request.close();
    if (response.statusCode != HttpStatus.ok) {
      await response.drain<List<int>>(<int>[]);
      throw NetworkImageLoadException(
        statusCode: response.statusCode,
        uri: uri,
      );
    }
    final bytes = await consolidateHttpClientResponseBytes(
      response,
      onBytesReceived: chunkEvents == null
          ? null
          : (cumulative, total) {
              if (!chunkEvents.isClosed) {
                chunkEvents.add(
                  ImageChunkEvent(
                    cumulativeBytesLoaded: cumulative,
                    expectedTotalBytes: total,
                  ),
                );
              }
            },
    );
    if (bytes.isEmpty) {
      throw StateError('NetworkImage is an empty file: $uri');
    }
    return bytes;
  }

  static void _writeAsync(File file, Uint8List bytes, int gen) {
    unawaited(() async {
      try {
        if (gen != _generation) return;
        final tmp = File('${file.path}.tmp');
        await tmp.writeAsBytes(bytes, flush: false);
        if (gen != _generation) {
          if (await tmp.exists()) await tmp.delete();
          return;
        }
        await tmp.rename(file.path);
        _maybeScheduleTrim();
      } on Object {
        // 写缓存失败不影响显示。
      }
    }());
  }

  static void _maybeScheduleTrim() {
    final dir = _dir;
    if (dir == null || _trimming) return;
    _writesSinceTrim++;
    final now = DateTime.now();
    if (_writesSinceTrim < _trimWriteStep &&
        now.difference(_lastTrimAt) < _trimInterval) {
      return;
    }
    _writesSinceTrim = 0;
    _lastTrimAt = now;
    _trimming = true;
    unawaited(_trimAsync(dir, _generation));
  }

  static Future<void> _trimAsync(Directory dir, int gen) async {
    try {
      final entries = <({File file, int size, DateTime modified})>[];
      var total = 0;
      await for (final entity in dir.list()) {
        if (gen != _generation) return;
        if (entity is! File) continue;
        try {
          final stat = await entity.stat();
          total += stat.size;
          entries.add((file: entity, size: stat.size, modified: stat.modified));
        } on Object {
          // 跳过已删除项。
        }
      }
      if (total <= _maxBytes || gen != _generation) return;
      entries.sort((a, b) => a.modified.compareTo(b.modified));
      for (final entry in entries) {
        if (total <= _maxBytes || gen != _generation) break;
        total -= entry.size;
        try {
          await entry.file.delete();
        } on Object {
          // 忽略。
        }
      }
    } on Object {
      // 忽略清理异常。
    } finally {
      _trimming = false;
    }
  }
}

/// 带异步磁盘缓存的网络图片提供器，可无缝配合 [ResizeImage] 下采样解码。
@immutable
class BifuNetworkImage extends ImageProvider<BifuNetworkImage> {
  const BifuNetworkImage(this.url, {this.scale = 1.0, this.headers});

  final String url;
  final double scale;
  final Map<String, String>? headers;

  @override
  Future<BifuNetworkImage> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture<BifuNetworkImage>(this);
  }

  @override
  ImageStreamCompleter loadImage(
    BifuNetworkImage key,
    ImageDecoderCallback decode,
  ) {
    final chunkEvents = StreamController<ImageChunkEvent>();
    return MultiFrameImageStreamCompleter(
      codec: _loadAsync(key, chunkEvents, decode),
      chunkEvents: chunkEvents.stream,
      scale: key.scale,
      debugLabel: key.url,
      informationCollector: () => <DiagnosticsNode>[
        DiagnosticsProperty<ImageProvider>('Image provider', this),
        DiagnosticsProperty<BifuNetworkImage>('Image key', key),
      ],
    );
  }

  Future<ui.Codec> _loadAsync(
    BifuNetworkImage key,
    StreamController<ImageChunkEvent> chunkEvents,
    ImageDecoderCallback decode,
  ) async {
    try {
      final bytes = await ImageDiskCache.load(
        key.url,
        headers: key.headers,
        chunkEvents: chunkEvents,
      );
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      return await decode(buffer);
    } catch (_) {
      scheduleMicrotask(() {
        PaintingBinding.instance.imageCache.evict(key);
      });
      rethrow;
    } finally {
      unawaited(chunkEvents.close());
    }
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is BifuNetworkImage &&
        other.url == url &&
        other.scale == scale &&
        mapEquals(other.headers, headers);
  }

  @override
  int get hashCode => Object.hash(
    url,
    scale,
    headers == null
        ? 0
        : Object.hashAll(
            headers!.entries.map((e) => Object.hash(e.key, e.value)),
          ),
  );

  @override
  String toString() =>
      '${objectRuntimeType(this, 'BifuNetworkImage')}("$url", scale: $scale)';
}
