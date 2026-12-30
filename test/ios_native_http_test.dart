import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:bifu/data/image_disk_cache.dart';
import 'package:bifu/data/native_http.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _FallbackRecorderAdapter implements HttpClientAdapter {
  RequestOptions? lastOptions;
  Uint8List? lastBody;
  bool closed = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    lastOptions = options;
    if (requestStream != null) {
      final builder = BytesBuilder(copy: false);
      await for (final chunk in requestStream) {
        builder.add(chunk);
      }
      lastBody = builder.takeBytes();
    }
    return ResponseBody.fromString(
      '{"ok":true}',
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {
    closed = true;
  }
}

Dio _dioWithNativeAdapter({HttpClientAdapter? fallback}) {
  return Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 25),
      sendTimeout: const Duration(seconds: 60),
      validateStatus: (_) => true,
      responseType: ResponseType.plain,
    ),
  )..httpClientAdapter = BifuNativeHttpAdapter(fallback: fallback);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = BifuNativeHttpAdapter.defaultChannel;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
    ImageDiskCache.resetForTest();
  });

  group('createBifuHttpAdapter', () {
    test('按开关选择 iOS 原生适配器或默认适配器', () {
      final iosAdapter = createBifuHttpAdapter(useIosNative: true);
      final otherAdapter = createBifuHttpAdapter(useIosNative: false);
      expect(iosAdapter, isA<BifuNativeHttpAdapter>());
      expect(otherAdapter, isNot(isA<BifuNativeHttpAdapter>()));
      iosAdapter.close(force: true);
      otherAdapter.close(force: true);
    });
  });

  group('BifuNativeHttpAdapter', () {
    test('经原生通道发送请求、透传知乎签名与 Cookie 并保留 Set-Cookie 属性', () async {
      final captured = <Map<String, dynamic>>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'request') {
          final args = Map<String, dynamic>.from(call.arguments as Map);
          captured.add(args);
          return <String, dynamic>{
            'statusCode': 200,
            'reasonPhrase': 'OK',
            'isRedirect': false,
            'redirects': <Map<String, dynamic>>[],
            'headers': <String, List<String>>{
              'content-type': ['application/json; charset=utf-8'],
              'set-cookie': [
                'd_c0="abc|123"; Domain=.zhihu.com; Path=/; Secure',
                'z_c0=2|1:0|10:token; Domain=.zhihu.com; Path=/; HttpOnly',
              ],
            },
            'body': Uint8List.fromList(utf8.encode('{"ok":1}')),
          };
        }
        return null;
      });

      final dio = _dioWithNativeAdapter();
      final response = await dio.post<String>(
        'https://www.zhihu.com/api/v4/test',
        data: '{"content":"hello"}',
        options: Options(
          headers: {
            'Cookie': 'd_c0="abc|123"; z_c0=old',
            'x-zse-93': '101_3_3.0',
            'x-zse-96': '2.0_signature',
            'Content-Type': 'application/json',
          },
        ),
      );

      expect(response.statusCode, 200);
      expect(response.data, '{"ok":1}');
      expect(response.headers['set-cookie'], hasLength(2));
      expect(
        response.headers['set-cookie']!.first,
        contains('Domain=.zhihu.com'),
      );

      final request = captured.single;
      expect(request['method'], 'POST');
      expect(request['url'], 'https://www.zhihu.com/api/v4/test');
      expect(request['timeoutMs'], 60000);
      expect(request['followRedirects'], isTrue);
      expect(request['maxRedirects'], 5);
      final headers = Map<String, dynamic>.from(request['headers'] as Map);
      expect(headers['Cookie'], 'd_c0="abc|123"; z_c0=old');
      expect(headers['x-zse-93'], '101_3_3.0');
      expect(headers['x-zse-96'], '2.0_signature');
      expect(utf8.decode(request['body'] as Uint8List), '{"content":"hello"}');
      dio.close(force: true);
    });

    test('支持二进制 PUT 流与 multipart 表单请求体', () async {
      final captured = <Map<String, dynamic>>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = Map<String, dynamic>.from(call.arguments as Map);
        captured.add(args);
        return <String, dynamic>{
          'statusCode': 200,
          'reasonPhrase': 'OK',
          'isRedirect': false,
          'redirects': <Map<String, dynamic>>[],
          'headers': <String, List<String>>{},
          'body': Uint8List.fromList(utf8.encode('{"ok":1}')),
        };
      });

      final dio = _dioWithNativeAdapter();
      final putBytes = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0]);
      final putResp = await dio.put<String>(
        'https://zhihu-pics-upload.zhimg.com/object',
        data: Stream.fromIterable([putBytes]),
        options: Options(
          headers: {'Content-Length': '${putBytes.length}'},
          contentType: 'image/jpeg',
        ),
      );
      expect(putResp.statusCode, 200);
      expect(captured.first['method'], 'PUT');
      expect(captured.first['body'], putBytes);

      final form = FormData();
      form.fields.add(const MapEntry('source', 'answer'));
      form.files.add(
        MapEntry(
          'file',
          MultipartFile.fromBytes(
            [1, 2, 3],
            filename: 'a.jpg',
            contentType: DioMediaType('image', 'jpeg'),
          ),
        ),
      );
      final postResp = await dio.post<String>(
        'https://api.zhihu.com/images',
        data: form,
      );
      expect(postResp.statusCode, 200);
      final postHeaders = Map<String, dynamic>.from(
        captured.last['headers'] as Map,
      );
      expect(
        (postHeaders['content-type'] as String).toLowerCase(),
        contains('multipart/form-data'),
      );
      final postText = latin1.decode(captured.last['body'] as Uint8List);
      expect(postText, contains('name="source"'));
      expect(postText, contains('filename="a.jpg"'));
      dio.close(force: true);
    });

    test('保留二进制响应体与重定向轨迹', () async {
      final pngBytes = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47]);
      messenger.setMockMethodCallHandler(channel, (call) async {
        return <String, dynamic>{
          'statusCode': 200,
          'reasonPhrase': 'OK',
          'isRedirect': true,
          'redirects': [
            {
              'statusCode': 302,
              'method': 'GET',
              'location': 'https://picx.zhimg.com/final.png',
            },
          ],
          'headers': <String, List<String>>{
            'content-type': ['image/png'],
            'content-length': ['4'],
          },
          'body': pngBytes,
        };
      });

      final dio = _dioWithNativeAdapter();
      final response = await dio.get<List<int>>(
        'https://pic1.zhimg.com/origin.png',
        options: Options(responseType: ResponseType.bytes),
      );

      expect(response.statusCode, 200);
      expect(response.isRedirect, isTrue);
      expect(response.redirects, hasLength(1));
      expect(
        response.redirects.first.location.toString(),
        'https://picx.zhimg.com/final.png',
      );
      expect(response.data, pngBytes);
      dio.close(force: true);
    });

    test('结构化 PlatformException 映射到对应的 DioExceptionType', () async {
      Future<DioException> runWithNativeError(String code, String msg) async {
        messenger.setMockMethodCallHandler(channel, (call) async {
          throw PlatformException(
            code: code,
            message: msg,
            details: {'domain': 'NSURLErrorDomain', 'code': -1001},
          );
        });
        final dio = _dioWithNativeAdapter();
        try {
          await dio.get<String>('https://www.zhihu.com/api/v4/test');
          fail('expected DioException for $code');
        } on DioException catch (e) {
          return e;
        } finally {
          dio.close(force: true);
        }
      }

      final timeout = await runWithNativeError(
        'timeout',
        'The request timed out.',
      );
      expect(timeout.type, DioExceptionType.connectionTimeout);
      expect(timeout.error, isA<BifuNativeHttpException>());
      expect((timeout.error! as BifuNativeHttpException).code, 'timeout');

      final dataBlocked = await runWithNativeError(
        'data_not_allowed',
        'Cellular data is turned off.',
      );
      expect(dataBlocked.type, DioExceptionType.connectionError);

      final offline = await runWithNativeError(
        'not_connected',
        'The Internet connection appears to be offline.',
      );
      expect(offline.type, DioExceptionType.connectionError);

      final dns = await runWithNativeError('dns_error', 'Cannot find host.');
      expect(dns.type, DioExceptionType.connectionError);

      final ats = await runWithNativeError('ats_blocked', 'ATS blocked');
      expect(ats.type, DioExceptionType.connectionError);

      final cert = await runWithNativeError(
        'bad_certificate',
        'Untrusted certificate',
      );
      expect(cert.type, DioExceptionType.badCertificate);

      final cancelled = await runWithNativeError('cancelled', 'cancelled');
      expect(cancelled.type, DioExceptionType.cancel);
    });

    test('CancelToken 取消时向原生通道发送同编号 cancel', () async {
      final requestStarted = Completer<int>();
      final cancelledIds = <int>[];
      final nativeCompleter = Completer<Map<String, dynamic>>();

      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = Map<String, dynamic>.from(call.arguments as Map);
        if (call.method == 'request') {
          final id = args['id'] as int;
          requestStarted.complete(id);
          return nativeCompleter.future;
        }
        if (call.method == 'cancel') {
          final id = args['id'] as int;
          cancelledIds.add(id);
          if (!nativeCompleter.isCompleted) {
            nativeCompleter.completeError(
              PlatformException(code: 'cancelled', message: 'cancelled'),
            );
          }
          return null;
        }
        return null;
      });

      final dio = _dioWithNativeAdapter();
      final token = CancelToken();
      final future = dio.get<String>(
        'https://www.zhihu.com/api/v4/test',
        cancelToken: token,
      );

      final requestId = await requestStarted.future;
      token.cancel('user aborted');

      await expectLater(
        future,
        throwsA(
          isA<DioException>().having(
            (e) => e.type,
            'type',
            DioExceptionType.cancel,
          ),
        ),
      );
      expect(cancelledIds, [requestId]);
      dio.close(force: true);
    });

    test('通道缺失（MissingPluginException）时回退默认适配器并重放请求体', () async {
      final fallback = _FallbackRecorderAdapter();
      final dio = _dioWithNativeAdapter(fallback: fallback);

      final response = await dio.post<String>(
        'https://www.zhihu.com/api/v4/test',
        data: 'hello=world',
        options: Options(
          headers: {'Content-Type': 'application/x-www-form-urlencoded'},
        ),
      );

      expect(response.data, '{"ok":true}');
      expect(
        fallback.lastOptions?.uri.toString(),
        'https://www.zhihu.com/api/v4/test',
      );
      expect(utf8.decode(fallback.lastBody ?? const []), 'hello=world');
      dio.close(force: true);
    });

    test('无请求体时优先采用较短的 receiveTimeout，不被 connect/sendTimeout 拉长', () async {
      final captured = <Map<String, dynamic>>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        captured.add(Map<String, dynamic>.from(call.arguments as Map));
        return <String, dynamic>{
          'statusCode': 200,
          'reasonPhrase': 'OK',
          'isRedirect': false,
          'redirects': <Map<String, dynamic>>[],
          'headers': <String, List<String>>{},
          'body': Uint8List.fromList(utf8.encode('{}')),
        };
      });

      final dio = _dioWithNativeAdapter();
      await dio.post<String>(
        'https://www.zhihu.com/udid',
        options: Options(
          receiveTimeout: const Duration(seconds: 6),
          sendTimeout: const Duration(seconds: 6),
        ),
      );
      await dio.get<String>('https://api.zhihu.com/topstory/recommend');

      expect(captured[0]['timeoutMs'], 6000);
      expect(captured[1]['timeoutMs'], 25000);
      dio.close(force: true);
    });

    test('无请求体且未指定 receiveTimeout 时回退到 connectTimeout', () async {
      final captured = <Map<String, dynamic>>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        captured.add(Map<String, dynamic>.from(call.arguments as Map));
        return <String, dynamic>{
          'statusCode': 200,
          'reasonPhrase': 'OK',
          'isRedirect': false,
          'redirects': <Map<String, dynamic>>[],
          'headers': <String, List<String>>{},
          'body': Uint8List.fromList(utf8.encode('{}')),
        };
      });

      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 9),
          sendTimeout: const Duration(seconds: 40),
          validateStatus: (_) => true,
          responseType: ResponseType.plain,
        ),
      )..httpClientAdapter = BifuNativeHttpAdapter();
      await dio.get<String>('https://api.zhihu.com/topstory/recommend');

      expect(captured.single['timeoutMs'], 9000);
      dio.close(force: true);
    });

    test('适配器关闭后再发请求抛出 StateError', () async {
      final fallback = _FallbackRecorderAdapter();
      final adapter = BifuNativeHttpAdapter(fallback: fallback);
      adapter.close(force: true);

      expect(fallback.closed, isTrue);
      await expectLater(
        adapter.fetch(
          RequestOptions(path: 'https://www.zhihu.com/api/v4/test'),
          null,
          null,
        ),
        throwsStateError,
      );
    });
  });

  group('iOS ImageDiskCache 原生网络路径', () {
    test('iOS 拉图走 bifu/http，附带私有域 Cookie 且 403 自动无 Referer 重试', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      ImageDiskCache.bindZhihuCookieProvider(() => {'z_c0': 'secret-cookie'});

      final requests = <Map<String, dynamic>>[];
      final fakeJpg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xD9]);
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'request');
        final args = Map<String, dynamic>.from(call.arguments as Map);
        requests.add(args);
        if (requests.length == 1) {
          return <String, dynamic>{
            'statusCode': 403,
            'reasonPhrase': 'Forbidden',
            'headers': <String, List<String>>{},
            'body': Uint8List(0),
            'isRedirect': false,
            'redirects': <Map<String, dynamic>>[],
          };
        }
        return <String, dynamic>{
          'statusCode': 200,
          'reasonPhrase': 'OK',
          'headers': <String, List<String>>{
            'content-type': ['image/jpeg'],
          },
          'body': fakeJpg,
          'isRedirect': false,
          'redirects': <Map<String, dynamic>>[],
        };
      });

      final bytes = await ImageDiskCache.load(
        'https://pic-private.zhihu.com/v2-sample.jpg',
      );
      expect(bytes, fakeJpg);
      expect(requests, hasLength(2));

      final firstHeaders = Map<String, dynamic>.from(
        requests.first['headers'] as Map,
      );
      expect(firstHeaders['referer'], 'https://www.zhihu.com/');
      expect(firstHeaders['cookie'], 'z_c0=secret-cookie');

      final secondHeaders = Map<String, dynamic>.from(
        requests.last['headers'] as Map,
      );
      expect(secondHeaders.containsKey('referer'), isFalse);
      expect(secondHeaders['cookie'], 'z_c0=secret-cookie');
    });
  });
}
