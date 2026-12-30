import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import '../core/zse_signer.dart';
import 'account_store.dart';
import 'login_service.dart';
import 'native_http.dart';
import 'network_trace.dart';

enum ZhihuRequestProfile { web, mobile, guestWeb }

/// 统一知乎 HTTP 客户端：
/// - Web Profile：自动附带 x-zse-93 / x-zse-96 签名与 d_c0 预热
/// - Mobile Profile：附带 Android 请求头与 Bearer Token
/// - GuestWeb Profile：独立无登录 Cookie，用于防信息茧房游客推荐
/// - 401 自动恢复：仅 GET 命中 ERR_LOGIN_TICKET_EXPIRED / ERR_TICKET_NOT_EXIST 时触发续期并重试一次
class ZhihuHttpClient {
  ZhihuHttpClient(this._accounts)
    : _dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 25),
          validateStatus: (_) => true,
          responseType: ResponseType.plain,
        ),
      ) {
    _dio.httpClientAdapter = createBifuHttpAdapter();
    _accounts.bindRefreshExecutor(ZhihuPhoneLoginSession.refreshMobileToken);
  }

  final AccountStore _accounts;
  final Dio _dio;
  final Map<String, String> _guestCookies = {};
  Future<void>? _udidFlight;

  /// 将用户在安全验证 WebView 中拿到的风控 Cookie 合并回当前会话或游客会话。
  Future<void> absorbVerifiedCookies(Map<String, String> verified) async {
    if (verified.isEmpty) return;
    _guestCookies.addAll(verified);
    if (_accounts.isLoggedIn) {
      await _accounts.mergeCookies(verified);
    }
  }

  /// 获取当前应注入安全验证 WebView 的 Cookie 快照。
  Map<String, String> currentCookiesSnapshot() {
    if (_accounts.isLoggedIn) {
      return Map<String, String>.from(_accounts.session.cookies);
    }
    return Map<String, String>.from(_guestCookies);
  }

  static const Map<String, String> _mobileHeaders = {
    'x-api-version': '3.1.8',
    'x-app-version': '10.61.0',
    'x-app-za':
        'OS=Android&Release=12&Model=sdk_gphone64_arm64&VersionName=10.61.0&VersionCode=26107&Product=com.zhihu.android&Width=1440&Height=2952&Installer=%E7%81%B0%E5%BA%A6&DeviceType=AndroidPhone&Brand=google',
  };

  Map<String, String> _cookiesFor(ZhihuRequestProfile profile) {
    if (profile == ZhihuRequestProfile.guestWeb) {
      return _guestCookies;
    }
    final session = _accounts.session;
    if (!session.login) return _guestCookies;
    return session.cookies;
  }

  Future<void> ensureDc0({ZhihuRequestProfile profile = ZhihuRequestProfile.web}) async {
    final map = _cookiesFor(profile);
    if ((map['d_c0'] ?? '').isNotEmpty) return;
    if (_udidFlight != null) {
      await _udidFlight;
      return;
    }
    final completer = Completer<void>();
    _udidFlight = completer.future;
    try {
      final resp = await _dio.post<String>(
        'https://www.zhihu.com/udid',
        options: Options(
          sendTimeout: const Duration(seconds: 6),
          receiveTimeout: const Duration(seconds: 6),
          headers: {
            'User-Agent': defaultZhihuWebUserAgent,
            'Referer': 'https://www.zhihu.com/',
          },
        ),
      );
      final received = extractSetCookies(resp.headers);
      if (received.isNotEmpty) {
        _guestCookies.addAll(received);
        if (_accounts.isLoggedIn && profile != ZhihuRequestProfile.guestWeb) {
          await _accounts.mergeCookies(received);
        }
      }
    } on Object {
      // 预热失败时放行后续请求以暴露真实错误
    } finally {
      completer.complete();
      _udidFlight = null;
    }
  }

  Future<Response<String>> request(
    String method,
    String url, {
    ZhihuRequestProfile profile = ZhihuRequestProfile.web,
    Object? data,
    Map<String, String>? extraHeaders,
    String? contentType,
    bool allowRefreshRetry = true,
  }) async {
    if (profile == ZhihuRequestProfile.web ||
        profile == ZhihuRequestProfile.guestWeb) {
      await ensureDc0(profile: profile);
    }

    final accountIdAtStart = _accounts.activeAccountId;
    final headers = _buildHeaders(
      method: method,
      url: url,
      profile: profile,
      data: data,
      extraHeaders: extraHeaders,
      contentType: contentType,
    );

    final Response<String> resp;
    try {
      resp = await _dio.request<String>(
        url,
        data: data,
        options: Options(
          method: method,
          headers: headers,
          contentType: contentType,
        ),
      );
    } on Object catch (error) {
      // 4xx/5xx 在 dio 里是异常：这里的响应体才是排查「404 是谁返回的」的关键。
      final described = NetworkTrace.describeError(error);
      NetworkTrace.instance.add(
        method: method,
        url: url,
        status: described.status,
        body: described.body,
        profile: profile.name,
      );
      rethrow;
    }
    NetworkTrace.instance.add(
      method: method,
      url: url,
      status: resp.statusCode ?? 0,
      body: resp.data ?? '',
      profile: profile.name,
    );

    final received = extractSetCookies(resp.headers);
    if (received.isNotEmpty) {
      if (profile == ZhihuRequestProfile.guestWeb || !_accounts.isLoggedIn) {
        _guestCookies.addAll(received);
      } else {
        // 内存 Cookie 同步更新，磁盘落盘走 AccountStore 串行异步队列，不阻塞当前响应返回。
        unawaited(_accounts.mergeCookies(received, accountId: accountIdAtStart));
      }
    }

    // 仅 GET 且命中明确登录票据失效错误时尝试一次移动端续期重试。
    if (allowRefreshRetry &&
        method.toUpperCase() == 'GET' &&
        profile != ZhihuRequestProfile.guestWeb &&
        resp.statusCode == 401 &&
        _isExpiredTicket401(resp.data)) {
      final refreshed = await _accounts.refreshCredentials(
        accountId: accountIdAtStart,
        force: true,
      );
      if (refreshed) {
        return request(
          method,
          url,
          profile: profile,
          data: data,
          extraHeaders: extraHeaders,
          contentType: contentType,
          allowRefreshRetry: false,
        );
      }
    }
    return resp;
  }

  Future<Response<String>> get(
    String url, {
    ZhihuRequestProfile profile = ZhihuRequestProfile.web,
    Map<String, String>? extraHeaders,
  }) => request('GET', url, profile: profile, extraHeaders: extraHeaders);

  Future<Response<String>> post(
    String url, {
    ZhihuRequestProfile profile = ZhihuRequestProfile.web,
    Object? data,
    Map<String, String>? extraHeaders,
    String? contentType,
  }) => request(
    'POST',
    url,
    profile: profile,
    data: data,
    extraHeaders: extraHeaders,
    contentType: contentType,
  );

  Future<Response<String>> delete(
    String url, {
    ZhihuRequestProfile profile = ZhihuRequestProfile.web,
    Map<String, String>? extraHeaders,
  }) => request('DELETE', url, profile: profile, extraHeaders: extraHeaders);

  Future<Response<String>> put(
    String url, {
    ZhihuRequestProfile profile = ZhihuRequestProfile.web,
    Object? data,
    Map<String, String>? extraHeaders,
    String? contentType,
  }) => request(
    'PUT',
    url,
    profile: profile,
    data: data,
    extraHeaders: extraHeaders,
    contentType: contentType,
  );

  /// 向外部对象存储（如知乎 OSS 图床）直发二进制 PUT，不附带知乎 Cookie 与签名头。
  Future<Response<String>> putRawBytes(
    String url, {
    required List<int> bytes,
    required Map<String, String> headers,
    required String contentType,
  }) => _dio.put<String>(
    url,
    data: Stream.fromIterable([bytes]),
    options: Options(
      headers: {
        ...headers,
        'Content-Length': bytes.length.toString(),
      },
      contentType: contentType,
    ),
  );

  Future<List<int>> downloadBytes(String url) async {
    final resp = await _dio.get<List<int>>(
      url,
      options: Options(
        responseType: ResponseType.bytes,
        headers: {
          'User-Agent': defaultZhihuWebUserAgent,
          'Referer': 'https://www.zhihu.com/',
        },
      ),
    );
    return resp.data ?? const [];
  }

  Map<String, String> _buildHeaders({
    required String method,
    required String url,
    required ZhihuRequestProfile profile,
    Object? data,
    Map<String, String>? extraHeaders,
    String? contentType,
  }) {
    final cookies = _cookiesFor(profile);
    final headers = <String, String>{
      'Accept': 'application/json, text/plain, */*',
      'Accept-Language': 'zh-CN,zh;q=0.9',
    };

    if (profile == ZhihuRequestProfile.mobile) {
      headers['User-Agent'] = zhihuAndroidUserAgent;
      headers.addAll(_mobileHeaders);
      final s = _accounts.session;
      if (s.login && (s.mobileAccessToken ?? '').isNotEmpty) {
        final type = (s.mobileTokenType ?? 'Bearer');
        headers['Authorization'] = '$type ${s.mobileAccessToken}';
      }
    } else {
      headers['User-Agent'] = _accounts.session.userAgent;
      headers['Referer'] = 'https://www.zhihu.com/';
      if (method.toUpperCase() != 'GET' && method.toUpperCase() != 'HEAD') {
        headers['Origin'] = 'https://www.zhihu.com';
      }
      headers['x-requested-with'] = 'fetch';
      final dc0 = cookies['d_c0'] ?? '';
      if (dc0.isNotEmpty) {
        String? bodyStr;
        if (contentType != null &&
            contentType.toLowerCase().contains('application/json') &&
            data != null) {
          bodyStr = data is String ? data : jsonEncode(data);
        }
        headers['x-zse-93'] = zhihuWebZse93;
        headers['x-zse-96'] = ZseSigner.createZse96Header(
          url: url,
          dc0: dc0,
          body: bodyStr,
        );
      }
      if ((cookies['_xsrf'] ?? '').isNotEmpty) {
        headers['x-xsrftoken'] = cookies['_xsrf']!;
      }
    }

    if (cookies.isNotEmpty) {
      headers['Cookie'] = toCookieHeader(cookies);
    }
    if (extraHeaders != null) headers.addAll(extraHeaders);
    return headers;
  }

  bool _isExpiredTicket401(String? body) {
    if (body == null || body.isEmpty) return false;
    try {
      final root = jsonDecode(body);
      if (root is Map<String, dynamic>) {
        final err = root['error'] is Map<String, dynamic>
            ? root['error'] as Map<String, dynamic>
            : root;
        final code = int.tryParse(err['code']?.toString() ?? '');
        final msg = (err['message'] ?? err['name'] ?? '').toString();
        return code == 100 &&
            (msg.contains('ERR_LOGIN_TICKET_EXPIRED') ||
                msg.contains('ERR_TICKET_NOT_EXIST'));
      }
    } on Object {
      // ignore
    }
    return false;
  }

  /// 图片加载所需请求头。
  Map<String, String> imageHeaders() => {
    'User-Agent': defaultZhihuWebUserAgent,
    'Referer': 'https://www.zhihu.com/',
  };

  void close() => _dio.close();
}
