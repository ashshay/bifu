import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/services.dart';

import '../platform_support.dart';

/// iOS 原生 `URLSession` 通道返回的结构化网络异常。
class BifuNativeHttpException implements Exception {
  const BifuNativeHttpException({
    required this.code,
    required this.message,
    this.host = '',
    this.osErrorCode,
  });

  final String code;
  final String message;
  final String host;
  final int? osErrorCode;

  @override
  String toString() {
    final detail = osErrorCode == null ? code : '$code($osErrorCode)';
    if (host.isEmpty) return 'BifuNativeHttpException[$detail]: $message';
    return 'BifuNativeHttpException[$detail, $host]: $message';
  }
}

/// 为 Dio 选择底层传输适配器。
///
/// iOS 走系统 `URLSession`（`bifu/http` 通道），与 `WKWebView` 共用系统网络栈，
/// 这样系统代理/PAC、国行无线数据授权、IPv6/NAT64 与系统证书库都能正常生效；
/// 其他平台保持 `IOHttpClientAdapter`。
HttpClientAdapter createBifuHttpAdapter({
  bool? useIosNative,
  MethodChannel? channel,
  HttpClientAdapter? fallback,
}) {
  final ios = useIosNative ?? bifuRuntimeIsIOS;
  if (ios) {
    return BifuNativeHttpAdapter(channel: channel, fallback: fallback);
  }
  return fallback ?? IOHttpClientAdapter();
}

/// 基于 iOS 原生 `URLSession`（`bifu/http` MethodChannel）的 Dio 适配器。
///
/// 与 `BifuNativeHttp.swift` 的契约：
/// - `request`：参数 `id / method / url / headers / body / timeoutMs /
///   followRedirects / maxRedirects`，返回 `statusCode / headers / body /
///   reasonPhrase / isRedirect / redirects`；
/// - `cancel`：参数 `id`，取消同编号的原生任务。
class BifuNativeHttpAdapter implements HttpClientAdapter {
  BifuNativeHttpAdapter({MethodChannel? channel, this.fallback})
    : _channel = channel ?? defaultChannel;

  static const MethodChannel defaultChannel = MethodChannel('bifu/http');
  static const Duration _defaultTimeout = Duration(seconds: 30);
  static const Duration _channelSafetyGrace = Duration(seconds: 5);

  final MethodChannel _channel;
  HttpClientAdapter? fallback;
  int _nextRequestId = 1;
  bool _closed = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (_closed) {
      throw StateError(
        "Can't establish connection after the adapter was closed.",
      );
    }

    final bodyBytes = await _collectRequestBody(options, requestStream);
    final requestId = _nextRequestId++;
    final nativeTimeout = _resolveNativeTimeout(
      options,
      hasBody: bodyBytes != null && bodyBytes.isNotEmpty,
    );
    final headers = _serializeHeaders(options.headers);

    var completed = false;
    var cancelled = false;
    if (cancelFuture != null) {
      unawaited(
        cancelFuture.whenComplete(() {
          cancelled = true;
          if (!completed) {
            unawaited(_cancelNative(requestId));
          }
        }),
      );
    }

    if (cancelled) {
      throw DioException.requestCancelled(
        requestOptions: options,
        reason: 'Request cancelled before dispatch',
      );
    }

    try {
      final raw = await _channel
          .invokeMapMethod<String, dynamic>('request', {
            'id': requestId,
            'method': options.method,
            'url': options.uri.toString(),
            'headers': headers,
            if (bodyBytes != null && bodyBytes.isNotEmpty) 'body': bodyBytes,
            'timeoutMs': nativeTimeout.inMilliseconds,
            'followRedirects': options.followRedirects,
            'maxRedirects': options.maxRedirects,
          })
          .timeout(
            nativeTimeout + _channelSafetyGrace,
            onTimeout: () {
              unawaited(_cancelNative(requestId));
              throw DioException.connectionTimeout(
                timeout: options.connectTimeout ?? nativeTimeout,
                requestOptions: options,
                error: BifuNativeHttpException(
                  code: 'timeout',
                  message: 'iOS 原生网络请求超时',
                  host: options.uri.host,
                ),
              );
            },
          );
      completed = true;

      if (raw == null) {
        throw DioException.connectionError(
          requestOptions: options,
          reason: 'iOS 原生网络层返回空结果',
          error: BifuNativeHttpException(
            code: 'connection_error',
            message: 'iOS 原生网络层返回空结果',
            host: options.uri.host,
          ),
        );
      }

      return _buildResponseBody(raw);
    } on MissingPluginException {
      completed = true;
      final adapter = fallback ??= IOHttpClientAdapter();
      final replayStream = bodyBytes == null
          ? null
          : Stream<Uint8List>.value(bodyBytes);
      return adapter.fetch(options, replayStream, cancelFuture);
    } on PlatformException catch (e) {
      completed = true;
      throw _mapPlatformException(e, options, nativeTimeout);
    } finally {
      completed = true;
    }
  }

  @override
  void close({bool force = false}) {
    _closed = true;
    fallback?.close(force: force);
  }

  Future<void> _cancelNative(int requestId) async {
    try {
      await _channel.invokeMethod<void>('cancel', {'id': requestId});
    } on Object {
      // 取消与完成竞态、通道已关闭时忽略。
    }
  }

  static Future<Uint8List?> _collectRequestBody(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
  ) async {
    if (requestStream == null) return null;
    final builder = BytesBuilder(copy: false);
    Future<void> drain() async {
      await for (final chunk in requestStream) {
        builder.add(chunk);
      }
    }

    final sendTimeout = options.sendTimeout;
    if (sendTimeout != null && sendTimeout > Duration.zero) {
      await drain().timeout(
        sendTimeout,
        onTimeout: () {
          throw DioException.sendTimeout(
            timeout: sendTimeout,
            requestOptions: options,
          );
        },
      );
    } else {
      await drain();
    }
    return builder.takeBytes();
  }

  /// 计算传递给 `URLRequest.timeoutInterval` 的超时：
  /// - 无请求体（GET / HEAD / 空 POST 如 `/udid`）：优先采用调用方显式指定的 `receiveTimeout`，
  ///   避免被更大的 `connectTimeout` / `sendTimeout` 拉长等待；
  /// - 有请求体：取 `connectTimeout` / `receiveTimeout` / `sendTimeout` 中的较大值，
  ///   确保上传场景不被较短的连接或接收超时提前打断。
  static Duration _resolveNativeTimeout(
    RequestOptions options, {
    bool hasBody = false,
  }) {
    final connect = options.connectTimeout;
    final receive = options.receiveTimeout;
    final send = options.sendTimeout;
    if (!hasBody) {
      if (receive != null && receive > Duration.zero) return receive;
      if (connect != null && connect > Duration.zero) return connect;
      return _defaultTimeout;
    }
    final candidates = <Duration>[
      if (connect != null && connect > Duration.zero) connect,
      if (receive != null && receive > Duration.zero) receive,
      if (send != null && send > Duration.zero) send,
    ];
    if (candidates.isEmpty) return _defaultTimeout;
    candidates.sort();
    return candidates.last;
  }

  static Map<String, Object> _serializeHeaders(Map<String, dynamic> raw) {
    final out = <String, Object>{};
    raw.forEach((key, value) {
      if (value == null) return;
      if (value is List) {
        final list = <String>[
          for (final item in value)
            if (item != null) item.toString(),
        ];
        if (list.isNotEmpty) out[key] = list;
      } else {
        out[key] = value.toString();
      }
    });
    return out;
  }

  static ResponseBody _buildResponseBody(Map<String, dynamic> raw) {
    final statusCode = (raw['statusCode'] as num?)?.toInt() ?? 0;
    final reasonPhrase = raw['reasonPhrase'] as String?;
    final isRedirect = raw['isRedirect'] as bool? ?? false;
    final body = _asBytes(raw['body']);
    final headers = _parseHeaders(raw['headers']);
    final redirects = _parseRedirects(raw['redirects']);

    return ResponseBody(
      Stream<Uint8List>.value(body),
      statusCode,
      statusMessage: reasonPhrase,
      isRedirect: isRedirect,
      redirects: redirects,
      headers: headers,
    );
  }

  static Uint8List _asBytes(Object? raw) {
    if (raw is Uint8List) return raw;
    if (raw is List<int>) return Uint8List.fromList(raw);
    if (raw is List) {
      return Uint8List.fromList([
        for (final item in raw)
          if (item is num) item.toInt(),
      ]);
    }
    return Uint8List(0);
  }

  static Map<String, List<String>> _parseHeaders(Object? raw) {
    if (raw is! Map) return {};
    final headers = <String, List<String>>{};
    raw.forEach((key, value) {
      final k = key.toString().toLowerCase();
      if (value is List) {
        headers[k] = [
          for (final item in value)
            if (item != null) item.toString(),
        ];
      } else if (value != null) {
        headers[k] = [value.toString()];
      }
    });
    return headers;
  }

  static List<RedirectRecord> _parseRedirects(Object? raw) {
    if (raw is! List) return const [];
    final out = <RedirectRecord>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final statusCode = (item['statusCode'] as num?)?.toInt() ?? 302;
      final method = item['method']?.toString() ?? 'GET';
      final locationStr = item['location']?.toString() ?? '';
      final uri = Uri.tryParse(locationStr);
      if (uri == null) continue;
      out.add(RedirectRecord(statusCode, method, uri));
    }
    return out;
  }

  static DioException _mapPlatformException(
    PlatformException e,
    RequestOptions options,
    Duration nativeTimeout,
  ) {
    final host = options.uri.host;
    final message = (e.message != null && e.message!.trim().isNotEmpty)
        ? e.message!.trim()
        : e.code;
    int? osErrorCode;
    final details = e.details;
    if (details is Map) {
      final rawCode = details['code'];
      if (rawCode is num) osErrorCode = rawCode.toInt();
    }
    final nativeError = BifuNativeHttpException(
      code: e.code,
      message: message,
      host: host,
      osErrorCode: osErrorCode,
    );

    return switch (e.code) {
      'timeout' => DioException.connectionTimeout(
        timeout: options.connectTimeout ?? nativeTimeout,
        requestOptions: options,
        error: nativeError,
      ),
      'cancelled' => DioException.requestCancelled(
        requestOptions: options,
        reason: nativeError,
      ),
      'bad_certificate' => DioException.badCertificate(
        requestOptions: options,
        error: nativeError,
      ),
      _ => DioException.connectionError(
        requestOptions: options,
        reason: message,
        error: nativeError,
      ),
    };
  }
}
