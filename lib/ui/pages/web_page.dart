import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../data/account_store.dart';
import '../../data/native_channels.dart';
import '../../data/repo.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';

class WebPage extends StatefulWidget {
  const WebPage({super.key, required this.url, this.title = '网页'});

  final String url;
  final String title;

  @override
  State<WebPage> createState() => _WebPageState();
}

class _WebPageState extends State<WebPage> {
  late final WebViewController _controller;
  late String _title = widget.title;
  late String _currentUrl = widget.url;
  int _progress = 0;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (p) {
            if (mounted) setState(() => _progress = p);
          },
          onPageStarted: (url) {
            if (mounted) setState(() => _currentUrl = url);
          },
          onPageFinished: (url) async {
            final t = await _controller.getTitle();
            if (mounted) {
              setState(() {
                _currentUrl = url;
                if (t != null && t.trim().isNotEmpty) _title = t.trim();
              });
            }
          },
        ),
      )
      ..loadRequest(Uri.parse(widget.url));
  }

  Future<void> _openExternal() async {
    final ok = await NativeChannels.openInSystemBrowser(_currentUrl);
    if (!ok && mounted) {
      showBifuToast(context, '没有找到可用的系统浏览器', level: BannerLevel.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    return BifuPage(
      title: _title,
      actions: [
        IconButton(
          onPressed: _openExternal,
          tooltip: '用浏览器打开',
          icon: const GlyphIcon(BifuGlyphs.openExternal, size: 20),
        ),
      ],
      body: Padding(
        padding: EdgeInsets.only(top: context.appBarInset),
        child: Column(
          children: [
            if (_progress > 0 && _progress < 100)
              Container(
                height: 2,
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(
                  widthFactor: _progress / 100,
                  child: ColoredBox(color: context.colorScheme.primary),
                ),
              ),
            Expanded(child: WebViewWidget(controller: _controller)),
          ],
        ),
      ),
    );
  }
}

/// 知乎 403 风控安全验证页：注入当前会话 Cookie，完成滑块/安全验证后回写新 Cookie 并返回重试。
class RiskControlVerifyPage extends StatefulWidget {
  const RiskControlVerifyPage({super.key, required this.url});

  final String url;

  @override
  State<RiskControlVerifyPage> createState() => _RiskControlVerifyPageState();
}

class _RiskControlVerifyPageState extends State<RiskControlVerifyPage> {
  WebViewController? _controller;
  bool _syncing = false;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  Future<void> _prepare() async {
    final client = context.read<ZhihuRepo>().client;
    await NativeChannels.clearWebViewCookies();
    final snapshot = client.currentCookiesSnapshot();
    if (snapshot.isNotEmpty) {
      await NativeChannels.injectWebViewCookies(snapshot);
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
          onPageFinished: (url) async {
            if (!mounted) return;
            final updated = await NativeChannels.readWebViewCookies();
            if (updated.isNotEmpty && mounted) {
              await context.read<ZhihuRepo>().client.absorbVerifiedCookies(
                updated,
              );
            }
          },
        ),
      )
      ..loadRequest(Uri.parse(widget.url));
    setState(() => _controller = ctrl);
  }

  Future<void> _finish() async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      final updated = await NativeChannels.readWebViewCookies();
      if (mounted) {
        await context.read<ZhihuRepo>().client.absorbVerifiedCookies(updated);
      }
      if (mounted) {
        showBifuToast(context, '验证凭据已同步，正在重试');
        Navigator.of(context).pop(true);
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return BifuPage(
      title: '知乎安全验证',
      actions: [
        TextButton(
          onPressed: _syncing ? null : _finish,
          child: const Text('完成验证'),
        ),
      ],
      body: Padding(
        padding: EdgeInsets.only(top: context.appBarInset),
        child: _controller == null
            ? const BifuLoading(label: '正在准备安全验证页面…')
            : WebViewWidget(controller: _controller!),
      ),
    );
  }
}
