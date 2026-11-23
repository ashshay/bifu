import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../data/account_store.dart';
import '../../data/login_service.dart';
import '../../data/native_channels.dart';
import '../../data/repo.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';

/// 一步到位全能登录页：
/// - 手机验证码（含图形验证码与移动端 RefreshToken 自动续期）
/// - 扫码登录（含内嵌风控安全验证 WebView，验证后保留风控 Cookie 继续扫码）
/// - 网页登录（强制先彻底清空系统 CookieManager 与 WebStorage，避免串号误登旧账号）
/// - 粘贴 Cookie / 游客模式
class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  int _mode = 0; // 0 手机验证码 / 1 扫码 / 2 网页 / 3 Cookie

  // --- 手机号登录状态 ---
  final _phoneCtrl = TextEditingController();
  final _digitsCtrl = TextEditingController();
  final _captchaCtrl = TextEditingController();
  ZhihuPhoneLoginSession? _phoneSession;
  Uint8List? _captchaBytes;
  bool _digitsSent = false;
  bool _phoneBusy = false;
  int _cooldown = 0;
  Timer? _cooldownTimer;

  // --- 二维码登录状态 ---
  ZhihuQrLoginSession? _qrSession;
  QrLoginCode? _qrCode;
  String _qrStatus = '点击或切换到此标签自动获取二维码';
  bool _qrLoading = false;
  Timer? _qrPollTimer;
  String? _qrRiskUrl;
  WebViewController? _qrRiskWebCtrl;
  final Map<String, String> _qrVerifiedCookies = {};

  // --- WebView 登录状态 ---
  WebViewController? _webController;
  bool _webPreparing = false;
  bool _webSyncing = false;
  bool _webHasClearedOnce = false;

  // --- Cookie 粘贴状态 ---
  final _cookieCtrl = TextEditingController();
  bool _cookieBusy = false;

  @override
  void dispose() {
    _phoneCtrl.dispose();
    _digitsCtrl.dispose();
    _captchaCtrl.dispose();
    _cookieCtrl.dispose();
    _cooldownTimer?.cancel();
    _qrPollTimer?.cancel();
    _phoneSession?.close();
    _qrSession?.close();
    super.dispose();
  }

  void _switchMode(int next) {
    if (_mode == next) return;
    if (next != 1) {
      _qrPollTimer?.cancel();
    }
    setState(() => _mode = next);
    if (next == 1 && _qrCode == null && !_qrLoading && _qrRiskUrl == null) {
      unawaited(_startQrLogin());
    }
    if (next == 2 && _webController == null && !_webPreparing) {
      unawaited(_initWebView());
    }
  }

  void _startCooldown() {
    _cooldownTimer?.cancel();
    setState(() => _cooldown = 60);
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_cooldown <= 1) {
        t.cancel();
        setState(() => _cooldown = 0);
      } else {
        setState(() => _cooldown--);
      }
    });
  }

  Future<void> _sendSmsDigits() async {
    if (_phoneBusy || _cooldown > 0) return;
    setState(() => _phoneBusy = true);
    try {
      _phoneSession ??= ZhihuPhoneLoginSession();
      final res = await _phoneSession!.requestDigits(_phoneCtrl.text);
      if (!mounted) return;
      if (res is PhoneCaptchaRequired) {
        setState(() {
          _captchaBytes = _decodeBase64Image(res.imageBase64);
        });
        showBifuToast(context, '请先完成图形验证码');
      } else {
        setState(() {
          _captchaBytes = null;
          _digitsSent = true;
        });
        _startCooldown();
        showBifuToast(context, '短信验证码已发送');
      }
    } on Object catch (e) {
      if (mounted) {
        showBifuToast(context, cleanError(e), level: BannerLevel.error);
      }
    } finally {
      if (mounted) setState(() => _phoneBusy = false);
    }
  }

  Future<void> _submitCaptcha() async {
    if (_phoneBusy || _phoneSession == null) return;
    setState(() => _phoneBusy = true);
    try {
      final ok = await _phoneSession!.verifyCaptcha(_captchaCtrl.text);
      if (!mounted) return;
      if (!ok) {
        final nextImg = await _phoneSession!.refreshCaptcha();
        if (mounted) {
          setState(() => _captchaBytes = _decodeBase64Image(nextImg));
          showBifuToast(context, '图形验证码不正确，已刷新', level: BannerLevel.error);
        }
        return;
      }
      _captchaCtrl.clear();
      setState(() => _captchaBytes = null);
      final res = await _phoneSession!.requestDigits(_phoneCtrl.text);
      if (!mounted) return;
      if (res is PhoneCaptchaRequired) {
        setState(() => _captchaBytes = _decodeBase64Image(res.imageBase64));
      } else {
        setState(() => _digitsSent = true);
        _startCooldown();
        showBifuToast(context, '验证通过，短信已发送');
      }
    } on Object catch (e) {
      if (mounted) {
        showBifuToast(context, cleanError(e), level: BannerLevel.error);
      }
    } finally {
      if (mounted) setState(() => _phoneBusy = false);
    }
  }

  Future<void> _signInPhone() async {
    if (_phoneBusy) return;
    setState(() => _phoneBusy = true);
    try {
      _phoneSession ??= ZhihuPhoneLoginSession();
      final session = await _phoneSession!.signIn(
        _phoneCtrl.text,
        _digitsCtrl.text,
      );
      if (!mounted) return;
      await _finishLogin(session);
    } on Object catch (e) {
      if (mounted) {
        showBifuToast(context, cleanError(e), level: BannerLevel.error);
      }
    } finally {
      if (mounted) setState(() => _phoneBusy = false);
    }
  }

  Future<void> _startQrLogin({bool preserveCookies = false}) async {
    _qrPollTimer?.cancel();
    final carryCookies = preserveCookies
        ? Map<String, String>.from(_qrVerifiedCookies)
        : <String, String>{};
    _qrSession?.close();
    setState(() {
      _qrLoading = true;
      _qrCode = null;
      _qrRiskUrl = null;
      _qrRiskWebCtrl = null;
      _qrStatus = '正在获取知乎登录二维码…';
    });
    try {
      final session = ZhihuQrLoginSession(initialCookies: carryCookies);
      _qrSession = session;
      final code = await session.fetchQrCode();
      if (!mounted) return;
      setState(() {
        _qrCode = code;
        _qrLoading = false;
        _qrStatus = '请使用知乎 App 扫描二维码登录';
      });
      _qrPollTimer = Timer.periodic(const Duration(milliseconds: 900), (
        t,
      ) async {
        if (!mounted || _mode != 1) return;
        if (DateTime.now().isAfter(code.deadline)) {
          t.cancel();
          setState(() => _qrStatus = '二维码已过期，点击刷新');
          return;
        }
        try {
          final update = await session.pollOnce(code.token);
          if (!mounted) return;
          switch (update.status) {
            case QrPollStatus.waiting:
              break;
            case QrPollStatus.scanned:
              setState(() => _qrStatus = '已扫码，请在手机上确认登录');
            case QrPollStatus.expired:
              t.cancel();
              setState(() => _qrStatus = '二维码已过期，请重新获取');
            case QrPollStatus.riskControl:
              t.cancel();
              _qrVerifiedCookies.addAll(session.cookies);
              await _openInlineQrRiskControl(
                update.riskUrl ?? 'https://www.zhihu.com/account/risk_control/',
                update.message ?? '知乎需要完成安全验证后才能继续扫码',
              );
            case QrPollStatus.confirmed:
              t.cancel();
              setState(() => _qrStatus = '扫码成功，正在校验账号…');
              await _finishLogin(
                ZhihuAccountSession(login: true, cookies: update.cookies),
              );
          }
        } on Object {
          // 网络抖动继续轮询
        }
      });
    } on QrRiskControlException catch (e) {
      if (!mounted) return;
      _qrVerifiedCookies.addAll(_qrSession?.cookies ?? const {});
      await _openInlineQrRiskControl(e.redirectUrl, e.message);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _qrLoading = false;
          _qrStatus = cleanError(e);
        });
      }
    }
  }

  /// 扫码触发 403 风控时，按原版 Zhihu++ 流程内嵌安全验证 WebView，验证后合并 Cookie 继续扫码。
  Future<void> _openInlineQrRiskControl(String url, String message) async {
    setState(() {
      _qrLoading = false;
      _qrStatus = message;
      _qrRiskUrl = url;
      _qrRiskWebCtrl = null;
    });
    await NativeChannels.clearWebViewCookies();
    if (_qrVerifiedCookies.isNotEmpty) {
      await NativeChannels.injectWebViewCookies(_qrVerifiedCookies);
    }
    if (!mounted) return;
    final ctrl = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(defaultZhihuWebUserAgent)
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (req) {
            if (req.url.startsWith('zhihu://')) {
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
          onPageFinished: (_) async {
            if (!mounted) return;
            final updated = await NativeChannels.readWebViewCookies();
            _qrVerifiedCookies.addAll(updated);
          },
        ),
      )
      ..loadRequest(Uri.parse(url));
    setState(() => _qrRiskWebCtrl = ctrl);
  }

  /// 网页登录初始化：必须先异步等待清空 Android 系统 CookieManager 与 WebStorage，
  /// 彻底杜绝切换账号时自动命中上一个账号的旧 z_c0 Cookie。
  Future<void> _initWebView() async {
    setState(() {
      _webPreparing = true;
      _webController = null;
      _webHasClearedOnce = false;
    });
    try {
      await NativeChannels.clearWebViewCookies();
      await WebViewCookieManager().clearCookies();
    } on Object {
      // ignore
    }
    if (!mounted) return;
    final ctrl = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted);
    await ctrl.clearCache();
    await ctrl.clearLocalStorage();
    if (!mounted) return;
    _webHasClearedOnce = true;

    ctrl.setNavigationDelegate(
      NavigationDelegate(
        onNavigationRequest: (req) {
          if (req.url.startsWith('zhihu://')) {
            return NavigationDecision.prevent;
          }
          return NavigationDecision.navigate;
        },
        onPageFinished: (url) async {
          if (!mounted || !_webHasClearedOnce || _webSyncing) return;
          // 仅在真正离开登录页/验证页并跳转到知乎主页后才自动提取 Cookie（对齐原版 AndroidLoginUi.kt）
          final uri = Uri.tryParse(url);
          final isLoggedInHome =
              uri != null &&
              (uri.host == 'www.zhihu.com' || uri.host == 'zhihu.com') &&
              (uri.path.isEmpty || uri.path == '/');
          if (!isLoggedInHome) return;
          final cookies = await NativeChannels.readWebViewCookies();
          if ((cookies['z_c0'] ?? '').isNotEmpty && !_webSyncing) {
            await _syncWebViewCookies();
          }
        },
      ),
    );
    await ctrl.loadRequest(Uri.parse('https://www.zhihu.com/signin?next=%2F'));
    if (!mounted) return;
    setState(() {
      _webController = ctrl;
      _webPreparing = false;
    });
  }

  Future<void> _syncWebViewCookies() async {
    if (_webSyncing) return;
    setState(() => _webSyncing = true);
    try {
      final cookies = await NativeChannels.readWebViewCookies();
      if ((cookies['z_c0'] ?? '').isEmpty) {
        if (mounted) {
          showBifuToast(
            context,
            '尚未检测到登录态（缺少 z_c0），请先在网页中完成登录',
            level: BannerLevel.error,
          );
        }
        return;
      }
      final profile = await context.read<ZhihuRepo>().verifyCookies(cookies);
      if (!mounted) return;
      await _finishLogin(
        ZhihuAccountSession(
          login: true,
          cookies: cookies,
          profile: profile,
          username: profile.name,
        ),
      );
    } on Object catch (e) {
      if (mounted) {
        showBifuToast(
          context,
          '导入失败：${cleanError(e)}',
          level: BannerLevel.error,
        );
      }
    } finally {
      if (mounted) setState(() => _webSyncing = false);
    }
  }

  Future<void> _signInCookie() async {
    if (_cookieBusy) return;
    final parsed = parseCookieAssignments(_cookieCtrl.text);
    if ((parsed['z_c0'] ?? '').isEmpty) {
      showBifuToast(context, 'Cookie 中缺少 z_c0，请检查后重试', level: BannerLevel.error);
      return;
    }
    setState(() => _cookieBusy = true);
    try {
      final repo = context.read<ZhihuRepo>();
      final profile = await repo.verifyCookies(parsed);
      if (!mounted) return;
      await _finishLogin(
        ZhihuAccountSession(
          login: true,
          cookies: parsed,
          profile: profile,
          username: profile.name,
        ),
      );
    } on Object catch (e) {
      if (mounted) {
        showBifuToast(
          context,
          '验证 Cookie 失败（当前登录状态未更改）：${cleanError(e)}',
          level: BannerLevel.error,
        );
      }
    } finally {
      if (mounted) setState(() => _cookieBusy = false);
    }
  }

  Future<void> _finishLogin(ZhihuAccountSession session) async {
    final accounts = context.read<AccountStore>();
    final repo = context.read<ZhihuRepo>();
    await accounts.upsertAndActivate(session);
    try {
      await repo.fetchSelfProfile();
    } on Object {
      // 允许后续刷新资料
    }
    // 故意不把登录 Cookie 留在系统 WebView CookieManager，避免下次切换/新增账号时自动串号。
    await NativeChannels.clearWebViewCookies();
    if (!mounted) return;
    showBifuToast(context, '欢迎回来，${accounts.session.displayName}');
    Navigator.of(context).pop(true);
  }

  Uint8List? _decodeBase64Image(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final clean = raw.contains(',') ? raw.split(',').last : raw;
      return base64.decode(clean.replaceAll(RegExp(r'\s+'), ''));
    } on Object {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return BifuPage(
      title: '登录知乎',
      body: Column(
        children: [
          SizedBox(height: pageTopInset(context)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: BifuSegmentedControl<int>(
              value: _mode,
              onChanged: _switchMode,
              segments: const [
                (0, '手机'),
                (1, '扫码'),
                (2, '网页'),
                (3, 'Cookie'),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: switch (_mode) {
              0 => _buildPhonePane(context),
              1 => _buildQrPane(context),
              2 => _buildWebPane(context),
              _ => _buildCookiePane(context),
            },
          ),
        ],
      ),
    );
  }

  Widget _buildPhonePane(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
      children: [
        BifuCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  GlyphIcon(
                    BifuGlyphs.phone,
                    size: 18,
                    color: context.colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '手机号验证码登录（支持自动续期）',
                    style: AppTextStyle.subheadline
                        .of(context)
                        .copyWith(fontWeight: FontWeight.w600),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _phoneCtrl,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(hintText: '输入 11 位中国大陆手机号'),
              ),
              const SizedBox(height: 10),
              if (_captchaBytes != null) ...[
                Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.memory(
                        _captchaBytes!,
                        height: 44,
                        fit: BoxFit.contain,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _captchaCtrl,
                        decoration: const InputDecoration(hintText: '图形验证码'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: _phoneBusy ? null : _submitCaptcha,
                      child: const Text('校验'),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
              ],
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _digitsCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(hintText: '短信验证码'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  TextButton(
                    onPressed: (_phoneBusy || _cooldown > 0)
                        ? null
                        : _sendSmsDigits,
                    child: Text(
                      _cooldown > 0
                          ? '${_cooldown}s'
                          : _digitsSent
                          ? '重新发送'
                          : '获取验证码',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _phoneBusy ? null : _signInPhone,
                child: _phoneBusy
                    ? const ActivityIndicator(size: 16)
                    : const Text('登录并保存移动端续期凭据'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Center(
          child: TextButton(
            onPressed: () {
              context.read<AccountStore>().switchToGuest();
              Navigator.of(context).pop(false);
            },
            child: const Text('暂不登录，使用游客模式浏览'),
          ),
        ),
      ],
    );
  }

  Widget _buildQrPane(BuildContext context) {
    if (_qrRiskUrl != null) {
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  _qrStatus,
                  style: AppTextStyle.caption1
                      .of(context)
                      .copyWith(color: context.colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton(
                        onPressed: () async {
                          final updated =
                              await NativeChannels.readWebViewCookies();
                          _qrVerifiedCookies.addAll(updated);
                          if (mounted) {
                            unawaited(_startQrLogin(preserveCookies: true));
                          }
                        },
                        child: const Text('完成验证后继续扫码'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: () => _switchMode(2),
                      child: const Text('改用网页登录'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            child: _qrRiskWebCtrl == null
                ? const BifuLoading(label: '正在加载知乎安全验证页面…')
                : WebViewWidget(controller: _qrRiskWebCtrl!),
          ),
        ],
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: [
        BifuCard(
          child: Column(
            children: [
              const SizedBox(height: 8),
              if (_qrLoading)
                const SizedBox(
                  height: 200,
                  child: Center(child: ActivityIndicator(size: 26)),
                )
              else if (_qrCode != null)
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFFFF),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: QrImageView(
                    data: _qrCode!.link,
                    size: 196,
                    backgroundColor: const Color(0xFFFFFFFF),
                  ),
                )
              else
                SizedBox(
                  height: 160,
                  child: Center(
                    child: GlyphIcon(
                      BifuGlyphs.qrCode,
                      size: 48,
                      color: context.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              const SizedBox(height: 14),
              Text(
                _qrStatus,
                textAlign: TextAlign.center,
                style: AppTextStyle.subheadline
                    .of(context)
                    .copyWith(color: context.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  TextButton(
                    onPressed: _qrLoading ? null : () => _startQrLogin(),
                    child: const Text('刷新二维码'),
                  ),
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: () => _switchMode(2),
                    child: const Text('改用网页登录'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildWebPane(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '已清空旧 Cookie，登录后跳转首页自动导入',
                  style: AppTextStyle.caption1
                      .of(context)
                      .copyWith(color: context.colorScheme.onSurfaceVariant),
                ),
              ),
              TextButton(
                onPressed: _webPreparing ? null : _initWebView,
                child: const Text('清空重登'),
              ),
              const SizedBox(width: 4),
              FilledButton(
                onPressed: (_webSyncing || _webPreparing)
                    ? null
                    : _syncWebViewCookies,
                child: _webSyncing
                    ? const ActivityIndicator(size: 14)
                    : const Text('读取登录态'),
              ),
            ],
          ),
        ),
        Expanded(
          child: _webPreparing || _webController == null
              ? const BifuLoading(label: '正在清理旧会话并加载登录页…')
              : WebViewWidget(controller: _webController!),
        ),
      ],
    );
  }

  Widget _buildCookiePane(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
      children: [
        BifuCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  GlyphIcon(
                    BifuGlyphs.key,
                    size: 18,
                    color: context.colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '手动粘贴浏览器 Cookie',
                    style: AppTextStyle.subheadline
                        .of(context)
                        .copyWith(fontWeight: FontWeight.w600),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                '至少需包含 z_c0 与 d_c0（格式：key1=val1; key2=val2），验证通过后自动保存。',
                style: AppTextStyle.caption1
                    .of(context)
                    .copyWith(color: context.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _cookieCtrl,
                minLines: 4,
                maxLines: 8,
                decoration: const InputDecoration(
                  hintText: 'z_c0=...; d_c0=...; _xsrf=...',
                ),
              ),
              const SizedBox(height: 14),
              FilledButton(
                onPressed: _cookieBusy ? null : _signInCookie,
                child: _cookieBusy
                    ? const ActivityIndicator(size: 16)
                    : const Text('验证并导入 Cookie'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
