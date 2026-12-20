import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';

import '../core/mobile_crypto.dart';
import '../core/zse_signer.dart';
import 'account_store.dart';
import 'native_http.dart';

const String zhihuAndroidUserAgent =
    'com.zhihu.android/Futureve/10.61.0 Mozilla/5.0 (Linux; Android 12; sdk_gphone64_arm64 '
    'Build/SE1A.220630.001.A1; wv) AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 '
    'Chrome/57.0.1000.10 Mobile Safari/537.36';

const String zhihuPhoneLoginUserAgent =
    'com.zhihu.android/Futureve/11.4.0 Mozilla/5.0 (Linux; Android 12; Android SDK built for arm64 '
    'Build/SE1A.220621.001; wv) AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 '
    'Chrome/57.0.1000.10 Mobile Safari/537.36';

const String _mobileClientId = '8d5227e0aaaa4797a763ac64e0c3b8';
const String _mobileClientSecret = 'ecbefbf6b17e47ecb9035107866380';
const String _mobileSource = 'com.zhihu.android';
const String _cloudAppId = '1355';
const String _cloudAppSecret = 'dd49a835-56e7-4a0f-95b5-efd51ea5397f';
const String _cloudSignVersion = '2';

const String _desktopSecChUa =
    '"Not:A-Brand";v="99", "Google Chrome";v="145", "Chromium";v="145"';

/// 解析浏览器/抓包格式的 Cookie 字符串为键值表。
Map<String, String> parseCookieAssignments(String raw) {
  const skip = {
    'domain',
    'path',
    'expires',
    'max-age',
    'httponly',
    'secure',
    'samesite',
  };
  final result = <String, String>{};
  for (final part in raw.split(';')) {
    final trimmed = part.trim();
    final idx = trimmed.indexOf('=');
    if (idx <= 0) continue;
    final key = trimmed.substring(0, idx).trim();
    final val = trimmed.substring(idx + 1).trim();
    if (key.isEmpty || val.isEmpty) continue;
    if (skip.contains(key.toLowerCase())) continue;
    result[key] = val;
  }
  return result;
}

/// 从 Dio 响应头提取 Set-Cookie 键值。
Map<String, String> extractSetCookies(Headers headers) {
  final list = headers[HttpHeaders.setCookieHeader];
  if (list == null || list.isEmpty) return const {};
  final out = <String, String>{};
  for (final line in list) {
    final firstSegment = line.split(';').first.trim();
    final idx = firstSegment.indexOf('=');
    if (idx <= 0) continue;
    final k = firstSegment.substring(0, idx).trim();
    final v = firstSegment.substring(idx + 1).trim();
    if (k == 'z_c0' && v.isEmpty) continue;
    if (k.isNotEmpty && v.isNotEmpty) out[k] = v;
  }
  return out;
}

String toCookieHeader(Map<String, String> cookies) {
  return cookies.entries
      .where((e) => e.key.trim().isNotEmpty && e.value.trim().isNotEmpty)
      .map((e) => '${e.key}=${e.value}')
      .join('; ');
}

/// 短信验证码发送结果。
sealed class PhoneDigitsResult {
  const PhoneDigitsResult();
}

class PhoneDigitsSent extends PhoneDigitsResult {
  const PhoneDigitsSent();
}

class PhoneCaptchaRequired extends PhoneDigitsResult {
  const PhoneCaptchaRequired(this.imageBase64);
  final String? imageBase64;
}

/// 知乎移动端手机号登录会话（完整移植自 ZhihuPhoneLoginClient.kt）。
class ZhihuPhoneLoginSession {
  ZhihuPhoneLoginSession()
    : _dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 20),
          validateStatus: (_) => true,
          responseType: ResponseType.plain,
        ),
      ) {
    _dio.httpClientAdapter = createBifuHttpAdapter();
  }

  final Dio _dio;
  final Map<String, String> _cookies = {};
  String _authorization = 'oauth $_mobileClientId';
  String? _deviceId;
  String? _webDeviceCookie;

  static String normalizePhone(String raw) {
    final compact = raw.trim().replaceAll(' ', '').replaceAll('-', '');
    var local = compact;
    if (local.startsWith('+86')) {
      local = local.substring(3);
    } else if (local.startsWith('86') && local.length == 13) {
      local = local.substring(2);
    }
    if (local.length != 11 || !RegExp(r'^1\d{10}$').hasMatch(local)) {
      throw ArgumentError('请输入正确的中国大陆手机号');
    }
    return '+86$local';
  }

  Map<String, String> _mobileHeaders() => {
    'Accept': 'application/json',
    'User-Agent': zhihuPhoneLoginUserAgent,
    'Authorization': _authorization,
    if (_deviceId != null) 'x-udid': _deviceId!,
    'x-api-version': '3.0.93',
    'x-app-version': '11.4.0',
    'x-app-build': 'release',
    'x-app-bundleid': _mobileSource,
    'x-app-flavor': 'honor',
    'x-app-za':
        'OS=Android&Release=12&Model=Android+SDK+built+for+arm64&VersionName=11.4.0&VersionCode=40408&'
        'Product=com.zhihu.android&Width=1080&Height=2274&Installer=%E8%8D%A3%E8%80%80%E5%95%86%E5%BA%97&'
        'DeviceType=AndroidPhone&Brand=Android',
    'x-network-type': '3G',
    'x-page-id': '44',
    'x-zse-93': '101_1_1.0',
    if (_cookies.isNotEmpty) 'Cookie': toCookieHeader(_cookies),
  };

  String _encodeForm(Map<String, String> entries) {
    return entries.entries
        .map(
          (e) =>
              '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}',
        )
        .join('&');
  }

  Future<void> _ensureGuestToken() async {
    if (!_authorization.startsWith('oauth ')) return;

    if (_webDeviceCookie == null) {
      final resp = await _dio.post<String>(
        'https://www.zhihu.com/udid',
        options: Options(headers: {'User-Agent': defaultZhihuWebUserAgent}),
      );
      final received = extractSetCookies(resp.headers);
      final dc0 = received['d_c0'];
      if ((resp.statusCode ?? 500) >= 400 || dc0 == null || dc0.isEmpty) {
        throw StateError('初始化网页设备凭证失败（HTTP ${resp.statusCode}）');
      }
      _webDeviceCookie = dc0;
    }

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final ts = (nowMs ~/ 1000).toString();
    final form = _encodeForm({
      'app_build': '40408',
      'app_install_time': (nowMs - 86400000).toString(),
      'app_ticket': 'interface is empty',
      'app_version': '11.4.0',
      'bt_ck': '1',
      'bundle_id': _mobileSource,
      'cp_ct': '8',
      'cp_tp': 'arm64-v8a',
      'cp_us': '0.12',
      'd_n': 'Android SDK built for arm64',
      'fr_mem': '4096',
      'fr_st': '32768',
      'latitude': '0.0',
      'longitude': '0.0',
      'nt_st': '1',
      'ph_br': 'Android',
      'ph_md': 'Android SDK built for arm64',
      'ph_os': 'Android 12',
      'pre_install': 'InterfaceIsNull',
      'tt_mem': '8192',
      'tt_st': '65536',
      'tz_of': DateTime.now().timeZoneOffset.inSeconds.toString(),
      'zx_expired': '0',
    });
    final sig = hmacSha1Hex(
      _cloudAppSecret,
      '$_cloudAppId$_cloudSignVersion$form$ts',
    );
    final headers = _mobileHeaders()
      ..addAll({
        'x-app-id': _cloudAppId,
        'x-sign-version': _cloudSignVersion,
        'x-req-ts': ts,
        'x-req-signature': sig,
        'Content-Type': 'application/x-www-form-urlencoded',
      });
    final resp = await _dio.post<String>(
      'https://api.zhihu.com/api/account/prod/init/udid_guest',
      data: ZhihuMessageBodyEncryptor.encrypt(form),
      options: Options(headers: headers),
    );
    _cookies.addAll(extractSetCookies(resp.headers));
    if ((resp.statusCode ?? 500) >= 400) {
      throw StateError(
        _extractErrorMessage(resp.data) ?? '初始化手机号登录失败（HTTP ${resp.statusCode}）',
      );
    }
    final json = jsonDecode(resp.data ?? '{}') as Map<String, dynamic>;
    final guest = (json['guest'] as Map<String, dynamic>?) ?? const {};
    final token = (guest['access_token'] ?? '').toString();
    final udid = (json['udid'] ?? '').toString();
    if (token.isEmpty || udid.isEmpty) {
      throw StateError('服务器未返回访客凭证或设备 ID');
    }
    final guestCookies = guest['cookie'];
    if (guestCookies is Map) {
      guestCookies.forEach((k, v) {
        final s = v?.toString() ?? '';
        if (s.isNotEmpty) _cookies[k.toString()] = s;
      });
    }
    _deviceId = udid;
    final tokenType = (guest['token_type'] ?? 'bearer').toString();
    _authorization = '${tokenType.isEmpty ? 'bearer' : tokenType} $token';
  }

  Future<PhoneDigitsResult> requestDigits(String phoneNumber) async {
    final username = normalizePhone(phoneNumber);
    await _ensureGuestToken();
    final showCaptcha = await _checkCaptchaRequired();
    if (showCaptcha) {
      return PhoneCaptchaRequired(await refreshCaptcha());
    }
    return _sendDigits(username, recheckCaptcha: true);
  }

  Future<bool> _checkCaptchaRequired() async {
    final resp = await _dio.get<String>(
      'https://api.zhihu.com/captcha',
      options: Options(headers: _mobileHeaders()),
    );
    _cookies.addAll(extractSetCookies(resp.headers));
    if ((resp.statusCode ?? 500) >= 400) {
      throw StateError('检查图形验证码失败（HTTP ${resp.statusCode}）');
    }
    final map = jsonDecode(resp.data ?? '{}') as Map<String, dynamic>;
    return map['show_captcha'] == true;
  }

  Future<String?> refreshCaptcha() async {
    await _ensureGuestToken();
    final resp = await _dio.put<String>(
      'https://api.zhihu.com/captcha',
      options: Options(headers: _mobileHeaders()),
    );
    _cookies.addAll(extractSetCookies(resp.headers));
    if ((resp.statusCode ?? 500) >= 400) {
      throw StateError('获取图形验证码失败（HTTP ${resp.statusCode}）');
    }
    final map = jsonDecode(resp.data ?? '{}') as Map<String, dynamic>;
    return map['img_base64']?.toString();
  }

  Future<bool> verifyCaptcha(String input) async {
    if (input.trim().isEmpty) throw ArgumentError('图形验证码不能为空');
    await _ensureGuestToken();
    final form = _encodeForm({'input_text': input.trim()});
    final headers = _mobileHeaders()
      ..['Content-Type'] = 'application/x-www-form-urlencoded';
    final resp = await _dio.post<String>(
      'https://api.zhihu.com/captcha',
      data: ZhihuMessageBodyEncryptor.encrypt(form),
      options: Options(headers: headers),
    );
    _cookies.addAll(extractSetCookies(resp.headers));
    if ((resp.statusCode ?? 500) >= 400) {
      throw StateError(
        _extractErrorMessage(resp.data) ?? '验证图形验证码失败（HTTP ${resp.statusCode}）',
      );
    }
    final map = jsonDecode(resp.data ?? '{}') as Map<String, dynamic>;
    return map['success'] == true;
  }

  Future<PhoneDigitsResult> _sendDigits(
    String username, {
    required bool recheckCaptcha,
  }) async {
    final form = _encodeForm({
      'username': username,
      'client_id': _mobileClientId,
    });
    final headers = _mobileHeaders()
      ..['Content-Type'] = 'application/x-www-form-urlencoded';
    final resp = await _dio.post<String>(
      'https://api.zhihu.com/api/account/prod/auth/digits',
      data: ZhihuMessageBodyEncryptor.encrypt(form),
      options: Options(headers: headers),
    );
    _cookies.addAll(extractSetCookies(resp.headers));
    if ((resp.statusCode ?? 500) < 300) {
      return const PhoneDigitsSent();
    }
    final code = _extractErrorCode(resp.data);
    if (code == 120001 || code == 120002) {
      return PhoneCaptchaRequired(await refreshCaptcha());
    }
    if (code == 120005 && recheckCaptcha) {
      if (await _checkCaptchaRequired()) {
        return PhoneCaptchaRequired(await refreshCaptcha());
      }
      return _sendDigits(username, recheckCaptcha: false);
    }
    throw StateError(
      _extractErrorMessage(resp.data) ?? '发送短信验证码失败（HTTP ${resp.statusCode}）',
    );
  }

  Future<ZhihuAccountSession> signIn(String phoneNumber, String digits) async {
    final username = normalizePhone(phoneNumber);
    if (digits.trim().isEmpty) throw ArgumentError('短信验证码不能为空');
    await _ensureGuestToken();

    final ts = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final sig = hmacSha1Hex(
      _mobileClientSecret,
      'digits$_mobileClientId$_mobileSource$ts',
    );
    final form = _encodeForm({
      'client_id': _mobileClientId,
      'digits': digits.trim(),
      'grant_type': 'digits',
      'signature': sig,
      'source': _mobileSource,
      'timestamp': ts.toString(),
      'username': username,
    });
    final headers = _mobileHeaders()
      ..['Content-Type'] = 'application/x-www-form-urlencoded';
    final resp = await _dio.post<String>(
      'https://api.zhihu.com/api/account/prod/sign_in',
      data: ZhihuMessageBodyEncryptor.encrypt(form),
      options: Options(headers: headers),
    );
    return _decodeSignInResponse(resp, ts, username: username, isRefresh: false);
  }

  /// 使用已保存的移动端 refreshToken 续期（独立会话，不污染旧 Cookie）。
  static Future<ZhihuAccountSession> refreshMobileToken(
    ZhihuAccountSession current,
  ) async {
    final refreshToken = current.mobileRefreshToken?.trim() ?? '';
    if (refreshToken.isEmpty) {
      throw StateError('缺少移动端刷新凭据，请重新登录');
    }
    final session = ZhihuPhoneLoginSession();
    try {
      session._cookies.addAll(current.cookies);
      final ts = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final sig = hmacSha1Hex(
        _mobileClientSecret,
        'refresh_token$_mobileClientId$_mobileSource$ts',
      );
      final form = session._encodeForm({
        'client_id': _mobileClientId,
        'grant_type': 'refresh_token',
        'signature': sig,
        'source': _mobileSource,
        'timestamp': ts.toString(),
        'refresh_token': refreshToken,
      });
      final headers = session._mobileHeaders()
        ..['Content-Type'] = 'application/x-www-form-urlencoded';
      final resp = await session._dio.post<String>(
        'https://api.zhihu.com/api/account/prod/sign_in',
        data: ZhihuMessageBodyEncryptor.encrypt(form),
        options: Options(headers: headers),
      );
      return session._decodeSignInResponse(
        resp,
        ts,
        username: current.username,
        isRefresh: true,
      );
    } finally {
      session.close();
    }
  }

  ZhihuAccountSession _decodeSignInResponse(
    Response<String> resp,
    int ts, {
    required String username,
    required bool isRefresh,
  }) {
    _cookies.addAll(extractSetCookies(resp.headers));
    if ((resp.statusCode ?? 500) >= 400) {
      final op = isRefresh ? '刷新登录状态' : '手机号登录';
      throw StateError(
        _extractErrorMessage(resp.data) ?? '$op失败（HTTP ${resp.statusCode}）',
      );
    }
    final map = jsonDecode(resp.data ?? '{}') as Map<String, dynamic>;
    final accessToken = (map['access_token'] ?? '').toString();
    if (accessToken.isEmpty) throw StateError('服务器未返回登录凭证');
    if (isRefresh && map['verification'] != null) {
      throw StateError('需要完成知乎身份验证，请重新登录');
    }
    final tokenCookies = map['cookie'];
    if (tokenCookies is Map) {
      tokenCookies.forEach((k, v) {
        final s = v?.toString() ?? '';
        if (s.isNotEmpty) _cookies[k.toString()] = s;
      });
    }
    if ((_cookies['d_c0'] ?? '').isEmpty && _webDeviceCookie != null) {
      _cookies['d_c0'] = _webDeviceCookie!;
    }
    final refreshToken = map['refresh_token']?.toString();
    final tokenType = (map['token_type'] ?? 'bearer').toString();
    final expAt = _parseIntOrNull(map['expires_at']);
    final expIn = _parseIntOrNull(map['expires_in']);
    final expiresAt = expAt ?? (expIn != null ? ts + expIn : null);
    final uid = (map['uid'] ?? '').toString();
    if (isRefresh) {
      if ((refreshToken ?? '').isEmpty || (_cookies['z_c0'] ?? '').isEmpty) {
        throw StateError('刷新响应缺少必要登录凭据');
      }
      if (expiresAt == null || expiresAt <= ts) {
        throw StateError('刷新响应缺少有效的到期时间');
      }
    }
    return ZhihuAccountSession(
      login: true,
      username: username,
      cookies: Map<String, String>.from(_cookies),
      profile: uid.isNotEmpty ? ZhihuAccountProfile(id: uid) : null,
      mobileAccessToken: accessToken,
      mobileRefreshToken: refreshToken,
      mobileTokenType: tokenType,
      mobileTokenExpiresAt: expiresAt,
    );
  }

  static String? _extractErrorMessage(String? body) {
    if (body == null || body.isEmpty) return null;
    try {
      final root = jsonDecode(body);
      if (root is Map<String, dynamic>) {
        final err = root['error'] is Map<String, dynamic>
            ? root['error'] as Map<String, dynamic>
            : root;
        final msg = err['message']?.toString();
        if (msg != null && msg.isNotEmpty) return msg;
      }
    } on Object {
      // ignore
    }
    return null;
  }

  static int? _extractErrorCode(String? body) {
    if (body == null || body.isEmpty) return null;
    try {
      final root = jsonDecode(body);
      if (root is Map<String, dynamic>) {
        final err = root['error'] is Map<String, dynamic>
            ? root['error'] as Map<String, dynamic>
            : root;
        return int.tryParse(err['code']?.toString() ?? '');
      }
    } on Object {
      // ignore
    }
    return null;
  }

  void close() => _dio.close();
}

/// 二维码登录响应。
class QrLoginCode {
  const QrLoginCode({
    required this.token,
    required this.link,
    required this.deadline,
  });

  final String token;
  final String link;
  final DateTime deadline;
}

enum QrPollStatus { waiting, scanned, confirmed, expired, riskControl }

class QrPollUpdate {
  const QrPollUpdate(
    this.status, {
    this.cookies = const {},
    this.message,
    this.riskUrl,
  });

  final QrPollStatus status;
  final Map<String, String> cookies;
  final String? message;
  final String? riskUrl;
}

class QrRiskControlException implements Exception {
  const QrRiskControlException(this.message, this.redirectUrl);
  final String message;
  final String redirectUrl;

  @override
  String toString() => message;
}

/// 知乎二维码登录会话（移植自 Zhihu++ QrLogin.kt）。
class ZhihuQrLoginSession {
  ZhihuQrLoginSession({Map<String, String>? initialCookies})
    : _dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 12),
          receiveTimeout: const Duration(seconds: 12),
          validateStatus: (_) => true,
          responseType: ResponseType.plain,
        ),
      ) {
    _dio.httpClientAdapter = createBifuHttpAdapter();
    if (initialCookies != null) cookies.addAll(initialCookies);
  }

  final Dio _dio;
  final Map<String, String> cookies = {};

  static ({String message, String redirect}) _parseRiskControl(String? body) {
    var msg = '触发风控，请先完成安全验证后再继续扫码';
    var redirect = 'https://www.zhihu.com/account/risk_control/';
    if (body != null && body.isNotEmpty) {
      try {
        final root = jsonDecode(body);
        if (root is Map<String, dynamic>) {
          final err = root['error'] is Map<String, dynamic>
              ? root['error'] as Map<String, dynamic>
              : root;
          final m = err['message']?.toString().trim() ?? '';
          final r = err['redirect']?.toString().trim() ?? '';
          if (m.isNotEmpty) msg = m;
          if (r.isNotEmpty) redirect = r;
        }
      } on Object {
        // ignore
      }
    }
    return (message: msg, redirect: redirect);
  }

  Map<String, String> _headers(String referer, {bool polling = false}) => {
    'Accept': polling ? '*/*' : 'application/json, text/plain, */*',
    'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
    'User-Agent': defaultZhihuWebUserAgent,
    'sec-ch-ua': _desktopSecChUa,
    'sec-ch-ua-mobile': '?0',
    'sec-ch-ua-platform': '"Windows"',
    'Referer': referer,
    'Origin': 'https://www.zhihu.com',
    'x-requested-with': 'fetch',
    'content-type': 'application/json;charset=UTF-8',
    if (polling) ...{
      'sec-fetch-dest': 'empty',
      'sec-fetch-mode': 'cors',
      'sec-fetch-site': 'same-origin',
      'x-zse-93': zhihuWebZse93,
    },
    if (cookies.containsKey('_xsrf')) 'x-xsrftoken': cookies['_xsrf']!,
    if (cookies.isNotEmpty) 'Cookie': toCookieHeader(cookies),
  };

  Future<QrLoginCode> fetchQrCode() async {
    // 预热上下文：/signin + /udid + /captcha/v2
    final signin = await _dio.get<String>(
      'https://www.zhihu.com/signin?next=%2F',
      options: Options(headers: _headers('https://www.zhihu.com/')),
    );
    cookies.addAll(extractSetCookies(signin.headers));
    try {
      final udid = await _dio.post<String>(
        'https://www.zhihu.com/udid',
        data: '{}',
        options: Options(headers: _headers('https://www.zhihu.com/signin')),
      );
      cookies.addAll(extractSetCookies(udid.headers));
    } on Object {
      // ignore preheat network jitter
    }
    try {
      final cap = await _dio.get<String>(
        'https://www.zhihu.com/api/v3/oauth/captcha/v2?type=captcha_sign_in',
        options: Options(headers: _headers('https://www.zhihu.com/signin')),
      );
      cookies.addAll(extractSetCookies(cap.headers));
    } on Object {
      // ignore
    }

    final resp = await _dio.post<String>(
      'https://www.zhihu.com/api/v3/account/api/login/qrcode',
      data: '{}',
      options: Options(headers: _headers('https://www.zhihu.com/signin')),
    );
    cookies.addAll(extractSetCookies(resp.headers));
    if (resp.statusCode == 403) {
      final rc = _parseRiskControl(resp.data);
      throw QrRiskControlException(rc.message, rc.redirect);
    }
    if ((resp.statusCode ?? 500) >= 400) {
      throw StateError('获取二维码失败（HTTP ${resp.statusCode}）');
    }
    final json = jsonDecode(resp.data ?? '{}') as Map<String, dynamic>;
    final token = (json['token'] ?? json['qrcode_token'] ?? '').toString();
    final link = (json['link'] ?? '').toString();
    if (token.isEmpty || link.isEmpty) {
      throw StateError('二维码响应缺少 token 或链接');
    }
    final expiresAt = _parseIntOrNull(json['expires_at']);
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    int deadlineMs;
    if (expiresAt == null || expiresAt <= 0) {
      deadlineMs = nowMs + 120000;
    } else if (expiresAt < nowMs ~/ 1000) {
      deadlineMs = expiresAt <= 86400 ? nowMs + expiresAt * 1000 : nowMs + 120000;
    } else if (expiresAt < 10000000000) {
      deadlineMs = expiresAt * 1000;
    } else {
      deadlineMs = expiresAt;
    }
    return QrLoginCode(
      token: token,
      link: link,
      deadline: DateTime.fromMillisecondsSinceEpoch(deadlineMs),
    );
  }

  Future<QrPollUpdate> pollOnce(String token) async {
    final resp = await _dio.get<String>(
      'https://www.zhihu.com/api/v3/account/api/login/qrcode/$token/scan_info',
      options: Options(
        headers: _headers('https://www.zhihu.com/signin?next=%2F', polling: true),
      ),
    );
    cookies.addAll(extractSetCookies(resp.headers));
    if (resp.statusCode == 403) {
      final rc = _parseRiskControl(resp.data);
      return QrPollUpdate(
        QrPollStatus.riskControl,
        message: rc.message,
        riskUrl: rc.redirect,
      );
    }
    if ((resp.statusCode ?? 500) >= 400) {
      return QrPollUpdate(
        QrPollStatus.waiting,
        message: '轮询失败（HTTP ${resp.statusCode}）',
      );
    }
    final json = jsonDecode(resp.data ?? '{}') as Map<String, dynamic>;
    final rawCookie = [
      json['cookie']?.toString() ?? '',
      json['cookies']?.toString() ?? '',
    ].where((s) => s.isNotEmpty).join(';');
    if (rawCookie.isNotEmpty) cookies.addAll(parseCookieAssignments(rawCookie));
    final zc0 = json['z_c0']?.toString() ?? '';
    if (zc0.isNotEmpty) cookies['z_c0'] = zc0;

    final status = _parseIntOrNull(json['status']);
    final loginStatus = (json['login_status'] ?? '').toString().toUpperCase();
    if (status == 2 ||
        const {'EXPIRED', 'QR_CODE_EXPIRED', 'LOGIN_EXPIRED'}.contains(
          loginStatus,
        )) {
      return const QrPollUpdate(QrPollStatus.expired);
    }
    final succeeded =
        json['user_id'] != null ||
        (json['access_token']?.toString().isNotEmpty ?? false) ||
        json['success'] == true ||
        json['logged_in'] == true ||
        const {'CONFIRMED', 'LOGIN_SUCCESS', 'SUCCESS', 'OK', 'LOGGED_IN'}
            .contains(loginStatus) ||
        cookies.containsKey('z_c0');
    if (succeeded) {
      return QrPollUpdate(
        QrPollStatus.confirmed,
        cookies: Map<String, String>.from(cookies),
      );
    }
    if (status == 1) {
      return const QrPollUpdate(QrPollStatus.scanned);
    }
    return const QrPollUpdate(QrPollStatus.waiting);
  }

  void close() => _dio.close();
}

int? _parseIntOrNull(Object? v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v.trim());
  return null;
}
