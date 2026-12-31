import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../../data/models.dart';
import '../../data/native_channels.dart';
import '../../data/native_http.dart';
import '../../data/repo.dart';
import '../../data/settings.dart';
import '../../platform_support.dart';
import '../routes.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';
import '../widgets/video_seek_bar.dart';

/// 播放倍速档位（记忆在设置里，退出播放器再进来还是这一档）。
const List<double> bifuVideoSpeeds = [0.75, 1.0, 1.25, 1.5, 2.0];

/// 长按倍速的目标倍率：常规档按住加速到 2.0x，已设为 2.0x 时进一步加速到 3.0x。
double longPressBoostRate(double base) => base < 2.0 ? 2.0 : 3.0;

String formatPlaybackRate(double rate) {
  final text = rate.toStringAsFixed(2);
  final trimmed = text.endsWith('0') ? text.substring(0, text.length - 1) : text;
  return '${trimmed}x';
}

/// 知乎视频原生播放页（对齐 hobo 播放器的做法）：
///
/// - `/api/v4/video/play_info` 等多条链路解析出全部清晰度档位，默认档按「1080P 及
///   以下最高」挑选，避免一上来拉 4K 把低端机卡住，更高档留在清晰度菜单里；
/// - 每档都带站内 Referer / UA / Cookie，知乎 CDN 不认裸请求；
/// - 进度条自带横向拖动声明（否则会被 `CardPageRoute` 的跟手返回抢走），命中区 32dp；
/// - 长按画面 2.0x / 3.0x 临时加速，松手恢复；倍速档位写进设置；
/// - 全屏锁横屏 + 沉浸式系统栏，返回键先退全屏；全屏时控件 4 秒自动淡出；
/// - 支持保存视频到相册，失败回退到内置网页打开。
class ZhihuVideoPage extends StatefulWidget {
  const ZhihuVideoPage({
    super.key,
    required this.videoId,
    this.title = '',
    this.coverUrl = '',
    this.contentId = 0,
    this.contentType = ZhihuItemType.answer,
    this.shareUrl = '',
  });

  final String videoId;
  final String title;
  final String coverUrl;
  final int contentId;
  final ZhihuItemType contentType;
  final String shareUrl;

  @override
  State<ZhihuVideoPage> createState() => _ZhihuVideoPageState();
}

class _ZhihuVideoPageState extends State<ZhihuVideoPage> {
  VideoPlayerController? _controller;
  ZhihuVideoPlayInfo? _info;
  ZhihuVideoQuality? _quality;
  bool _loading = true;
  bool _resolving = true;
  String? _error;

  late double _speed = 1.0;
  double? _boostRate;

  bool _fullscreen = false;
  bool _controlsVisible = true;
  bool _locked = false;
  bool _looping = false;
  bool _inPip = false;
  Timer? _hideTimer;

  // 手势 HUD 状态：亮度 / 音量 / 横滑进度
  String? _hudLabel;
  double? _hudProgress;
  Timer? _hudTimer;
  double _dragStartValue = 0;
  Duration? _scrubStartPos;
  Duration? _scrubTargetPos;
  int _verticalDragMode = 0; // 0: 无, 1: 亮度(左), 2: 音量(右)
  bool _lastKeepScreenOn = false;

  bool _saving = false;
  double _saveProgress = 0;

  Brightness _themeBrightness = Brightness.light;

  String get _title => widget.title.isNotEmpty
      ? widget.title
      : (_info?.title.isNotEmpty == true ? _info!.title : '知乎视频');

  String get _playUrl => _quality?.url ?? _info?.url ?? '';

  String get _webUrl => widget.shareUrl.isNotEmpty
      ? widget.shareUrl
      : 'https://www.zhihu.com/video/${widget.videoId}';

  @override
  void initState() {
    super.initState();
    _speed = context.read<BifuSettings>().videoSpeed;
    NativeChannels.setPipListener((inPip) {
      if (mounted) setState(() => _inPip = inPip);
    });
    unawaited(_resolve());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _themeBrightness = Theme.of(context).brightness;
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _hudTimer?.cancel();
    NativeChannels.setPipListener(null);
    unawaited(NativeChannels.setKeepScreenOn(false));
    unawaited(NativeChannels.setBrightness(-1));
    if (_fullscreen) _restoreSystemChrome();
    SystemChrome.setSystemUIOverlayStyle(
      _themeBrightness == Brightness.dark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
    );
    _controller?.removeListener(_onTick);
    _controller?.dispose();
    super.dispose();
  }

  void _restoreSystemChrome() {
    unawaited(SystemChrome.setPreferredOrientations(DeviceOrientation.values));
    unawaited(_applyImmersiveSystemUi(false));
  }

  /// Android 用沉浸式模式；iOS 只支持手动叠加层，隐藏/恢复状态栏与 Home 指示条。
  Future<void> _applyImmersiveSystemUi(bool fullscreen) {
    if (bifuIsIOS) {
      return SystemChrome.setEnabledSystemUIMode(
        SystemUiMode.manual,
        overlays: fullscreen
            ? const <SystemUiOverlay>[]
            : SystemUiOverlay.values,
      );
    }
    return SystemChrome.setEnabledSystemUIMode(
      fullscreen ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
  }

  void _onTick() {
    final playing = _controller?.value.isPlaying ?? false;
    if (playing != _lastKeepScreenOn) {
      _lastKeepScreenOn = playing;
      unawaited(NativeChannels.setKeepScreenOn(playing));
    }
    if (mounted) setState(() {});
  }

  void _showHud(String label, {double? progress, bool autoHide = false}) {
    _hudTimer?.cancel();
    setState(() {
      _hudLabel = label;
      _hudProgress = progress;
    });
    if (autoHide) {
      _hudTimer = Timer(const Duration(milliseconds: 900), () {
        if (mounted) {
          setState(() {
            _hudLabel = null;
            _hudProgress = null;
          });
        }
      });
    }
  }

  void _clearHudSoon() {
    _hudTimer?.cancel();
    _hudTimer = Timer(const Duration(milliseconds: 650), () {
      if (mounted) {
        setState(() {
          _hudLabel = null;
          _hudProgress = null;
        });
      }
    });
  }

  Future<void> _toggleLoop() async {
    final next = !_looping;
    setState(() => _looping = next);
    await _controller?.setLooping(next);
    _showHud(next ? '已开启循环播放' : '已关闭循环播放', autoHide: true);
    _bumpControls();
  }

  Future<void> _enterPip() async {
    final size = _controller?.value.size;
    final w = size != null && size.width > 0 ? size.width.round() : 16;
    final h = size != null && size.height > 0 ? size.height.round() : 9;
    final ok = await NativeChannels.enterPip(width: w, height: h);
    if (!ok && mounted) {
      showBifuToast(context, '当前设备不支持画中画模式', level: BannerLevel.warning);
    }
  }

  String _formatDurationBrief(Duration d) {
    final total = d.inSeconds.clamp(0, 86400);
    final m = (total ~/ 60).toString().padLeft(2, '0');
    final s = (total % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Future<void> _resolve() async {
    setState(() {
      _resolving = true;
      _error = null;
    });
    try {
      final info = await context.read<ZhihuRepo>().fetchVideoPlayInfo(
        videoId: widget.videoId,
        contentId: widget.contentId,
        contentType: widget.contentType,
        title: widget.title,
        coverUrl: widget.coverUrl,
      );
      if (!mounted) return;
      setState(() {
        _info = info;
        _quality = info.current;
        _resolving = false;
      });
      await _init();
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _resolving = false;
        _loading = false;
        _error = cleanError(e);
      });
    }
  }

  /// 建立控制器。切换清晰度时同样走这里：先拿新档，成功后丢弃旧实例。
  Future<bool> _init({
    Duration? startAt,
    bool play = true,
    bool allowFallback = true,
  }) async {
    final info = _info;
    if (info == null || _playUrl.isEmpty) {
      setState(() {
        _loading = false;
        _error = '该视频暂无可播放的地址';
      });
      return false;
    }
    final repo = context.read<ZhihuRepo>();
    final headers = repo.videoHeaders();

    // 候选：当前档 → 其余档位（任一档 403 / 编码不支持时自动回退）。
    final attempts = <ZhihuVideoQuality>[
      ?_quality,
      if (allowFallback)
        ...info.qualities.where((q) => q.url != _quality?.url),
    ];

    String? lastError;
    for (final attempt in attempts) {
      final controller = VideoPlayerController.networkUrl(
        Uri.parse(attempt.url),
        httpHeaders: headers,
      );
      try {
        await controller.initialize();
        if (!mounted) {
          await controller.dispose();
          return false;
        }
        final previous = _controller;
        setState(() {
          _controller = controller;
          _quality = attempt;
          _boostRate = null;
          _loading = false;
          _error = null;
        });
        await previous?.dispose();
        await controller.setPlaybackSpeed(_speed);
        await controller.setLooping(_looping);
        controller.addListener(_onTick);
        if (startAt != null && startAt > Duration.zero) {
          await controller.seekTo(startAt);
        }
        if (play) await controller.play();
        return true;
      } on Object catch (e) {
        lastError = cleanError(e);
        await controller.dispose();
        if (!mounted) return false;
      }
    }

    if (!mounted) return false;
    if (_controller != null) {
      // 切换清晰度失败：保留正在看的画面，只提示一句。
      setState(() => _loading = false);
      showBifuToast(context, '切换清晰度失败：$lastError', level: BannerLevel.error);
      return false;
    }
    setState(() {
      _loading = false;
      _error = lastError ?? '视频加载失败';
    });
    return false;
  }

  void _toggle() {
    final controller = _controller;
    if (controller == null) return;
    _endLongPressSpeed();
    setState(() {
      if (controller.value.isPlaying) {
        controller.pause();
      } else {
        controller.play();
      }
    });
    _bumpControls();
  }

  void _startLongPressSpeed() {
    final controller = _controller;
    if (controller == null || _loading) return;
    if (!controller.value.isInitialized || !controller.value.isPlaying) return;
    final target = longPressBoostRate(_speed);
    HapticFeedback.lightImpact();
    setState(() => _boostRate = target);
    unawaited(controller.setPlaybackSpeed(target));
  }

  void _endLongPressSpeed() {
    if (_boostRate == null) return;
    setState(() => _boostRate = null);
    final controller = _controller;
    if (controller != null && controller.value.isInitialized) {
      unawaited(controller.setPlaybackSpeed(_speed));
    }
  }

  void _bumpControls() {
    _hideTimer?.cancel();
    if (!_controlsVisible) setState(() => _controlsVisible = true);
    if (!_fullscreen) return;
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (!mounted || !_fullscreen) return;
      setState(() => _controlsVisible = false);
    });
  }

  void _toggleFullscreenControls() {
    if (!_fullscreen) return;
    _hideTimer?.cancel();
    setState(() => _controlsVisible = !_controlsVisible);
    if (_controlsVisible) _bumpControls();
  }

  void _onScrubChanged(bool scrubbing) {
    _hideTimer?.cancel();
    if (!scrubbing) _bumpControls();
  }

  Future<void> _setFullscreen(bool value) async {
    if (_fullscreen == value) return;
    _hideTimer?.cancel();
    setState(() {
      _fullscreen = value;
      _controlsVisible = true;
    });
    if (value) {
      // 只有横向视频才转屏：竖视频硬转成横的只会越看越小。
      final aspect = _controller?.value.aspectRatio ?? _info?.aspectRatio ?? 16 / 9;
      if (aspect > 1.05) {
        await SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
      }
      await _applyImmersiveSystemUi(true);
      if (mounted) _bumpControls();
    } else {
      await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
      await _applyImmersiveSystemUi(false);
      if (mounted) _bumpControls();
    }
  }

  Future<void> _pickQuality() async {
    final info = _info;
    if (info == null || info.qualities.length < 2) return;
    final picked = await showBifuChoices<ZhihuVideoQuality>(
      context,
      title: '清晰度',
      mediaSurface: true,
      choices: [
        for (final quality in info.qualities)
          BifuChoice(
            value: quality,
            label: quality.label,
            subtitle: quality.detail.isEmpty ? null : quality.detail,
            selected: quality.url == _quality?.url,
          ),
      ],
    );
    if (picked == null || !mounted || picked.url == _quality?.url) return;
    final position = _controller?.value.position ?? Duration.zero;
    final wasPlaying = _controller?.value.isPlaying ?? true;
    final previous = _quality;
    setState(() {
      _quality = picked;
      _loading = true;
    });
    final ok = await _init(startAt: position, play: wasPlaying);
    if (!ok && mounted) setState(() => _quality = previous);
  }

  Future<void> _pickSpeed() async {
    final picked = await showBifuChoices<double>(
      context,
      title: '播放速度',
      mediaSurface: true,
      choices: [
        for (final speed in bifuVideoSpeeds)
          BifuChoice(
            value: speed,
            label: formatPlaybackRate(speed),
            subtitle: speed == 1.0 ? '原速' : null,
            selected: speed == _speed,
          ),
      ],
    );
    if (picked == null || !mounted || picked == _speed) return;
    setState(() => _speed = picked);
    await context.read<BifuSettings>().setVideoSpeed(picked);
    await _controller?.setPlaybackSpeed(picked);
    _bumpControls();
  }

  Future<void> _save() async {
    final url = _playUrl;
    if (_saving || url.isEmpty) return;
    setState(() {
      _saving = true;
      _saveProgress = 0;
    });
    Directory? tempDir;
    File? file;
    final headers = context.read<ZhihuRepo>().videoHeaders();
    final dio = Dio()..httpClientAdapter = createBifuHttpAdapter();
    try {
      tempDir = await getTemporaryDirectory();
      final name = 'bifu_video_${DateTime.now().millisecondsSinceEpoch}.mp4';
      file = File('${tempDir.path}/$name');
      await dio.download(
        url,
        file.path,
        options: Options(headers: headers),
        onReceiveProgress: (received, total) {
          if (!mounted || total <= 0) return;
          setState(() => _saveProgress = received / total);
        },
      );
      await NativeChannels.saveVideoToGallery(file.path, name: name);
      if (mounted) showBifuToast(context, '已保存视频到相册');
    } on Object catch (e) {
      if (mounted) {
        showBifuToast(context, '保存失败：${cleanError(e)}', level: BannerLevel.error);
      }
    } finally {
      dio.close(force: true);
      try {
        if (file != null && await file.exists()) await file.delete();
      } on Object {
        // 临时文件清理失败不影响主流程
      }
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _openInWeb() async {
    final url = _webUrl;
    if (!mounted) return;
    await openWebPage(context, url, title: _title);
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final topInset = MediaQuery.paddingOf(context).top;
    // 本页是独立全屏路由，根上没有 Scaffold / PrismScaffold 提供
    // DefaultTextStyle；不显式指定的话，所有 Text 会继承 WidgetsApp 的
    // 黄色双下划线 48px 回退样式。这里给出应用排版体系里的正文样式。
    final viewerTextStyle = AppTextStyle.body
        .of(context)
        .copyWith(
          color: const Color(0xFFFFFFFF),
          decoration: TextDecoration.none,
        );
    return DefaultTextStyle(
      style: viewerTextStyle,
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        // 整页纯黑：状态栏 / 导航条图标必须用亮色，离开时在 dispose 里还原。
        value: const SystemUiOverlayStyle(
          statusBarColor: Color(0x00000000),
          statusBarIconBrightness: Brightness.light,
          statusBarBrightness: Brightness.dark,
          systemNavigationBarColor: Color(0xFF000000),
          systemNavigationBarIconBrightness: Brightness.light,
          systemNavigationBarDividerColor: Color(0x00000000),
        ),
        child: PopScope(
          // 全屏时先把返回键吃掉：第一下退全屏，第二下才关页面。
          canPop: !_fullscreen,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && _fullscreen) unawaited(_setFullscreen(false));
          },
          child: ColoredBox(
            color: const Color(0xFF000000),
            child: Stack(
              children: [
                Positioned.fill(child: _buildStage(controller)),
                if (!_inPip && !_locked)
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    child: _chrome(
                      Listener(
                        onPointerDown: (_) => _bumpControls(),
                        child: _buildTopBar(context, topInset),
                      ),
                    ),
                  ),
                if (!_inPip && _hudLabel != null)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: Center(
                        child: _GestureHudBadge(
                          label: _hudLabel!,
                          progress: _hudProgress,
                        ),
                      ),
                    ),
                  ),
                if (!_inPip && !_locked && _boostRate != null)
                  Positioned(
                    left: 0,
                    right: 0,
                    top: topInset + 58,
                    child: IgnorePointer(
                      child: Center(child: _BoostSpeedBadge(rate: _boostRate!)),
                    ),
                  ),
                if (!_inPip && controller != null)
                  Positioned(
                    left: 14,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: AnimatedOpacity(
                        opacity: (_locked || !_fullscreen || _controlsVisible)
                            ? 1
                            : 0,
                        duration: const Duration(milliseconds: 180),
                        child: IgnorePointer(
                          ignoring:
                              !_locked && _fullscreen && !_controlsVisible,
                          child: BifuGlassSurface(
                            pill: true,
                            mediaDark: true,
                            child: BifuTapSurface(
                              pill: true,
                              onPressed: () {
                                HapticFeedback.selectionClick();
                                setState(() {
                                  _locked = !_locked;
                                  _controlsVisible = !_locked;
                                });
                                if (!_locked) _bumpControls();
                              },
                              child: Padding(
                                padding: const EdgeInsets.all(10),
                                child: GlyphIcon(
                                  _locked
                                      ? BifuGlyphs.lock
                                      : BifuGlyphs.lockOpen,
                                  size: 18,
                                  color: const Color(0xFFFFFFFF),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                if (!_inPip && !_locked && controller != null)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: _chrome(
                      Listener(
                        onPointerDown: (_) => _bumpControls(),
                        child: _Controls(
                          controller: controller,
                          speed: _speed,
                          boostRate: _boostRate,
                          fullscreen: _fullscreen,
                          onPickSpeed: _pickSpeed,
                          onToggle: _toggle,
                          onToggleFullscreen: () =>
                              unawaited(_setFullscreen(!_fullscreen)),
                          onScrubChanged: _onScrubChanged,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 全屏时给顶栏 / 底栏套一层淡入淡出；非全屏原样返回。
  Widget _chrome(Widget child) {
    if (!_fullscreen) return child;
    return AnimatedOpacity(
      opacity: _controlsVisible ? 1 : 0,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      child: IgnorePointer(ignoring: !_controlsVisible, child: child),
    );
  }

  Widget _buildTopBar(BuildContext context, double topInset) {
    final info = _info;
    final padding = MediaQuery.paddingOf(context);
    return Container(
      padding: EdgeInsets.fromLTRB(
        8 + padding.left,
        topInset + 4,
        8 + padding.right,
        12,
      ),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x99000000), Color(0x00000000)],
        ),
      ),
      child: Row(
        children: [
          BifuGlassSurface(
            pill: true,
            mediaDark: true,
            tintAlpha: 0.36,
            child: IconButton(
              onPressed: () {
                if (_fullscreen) {
                  unawaited(_setFullscreen(false));
                } else {
                  Navigator.of(context).maybePop();
                }
              },
              tooltip: _fullscreen ? '退出全屏' : '返回',
              icon: const GlyphIcon(
                Glyphs.chevronBack,
                size: 24,
                color: Color(0xFFFFFFFF),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _saving
                  ? '正在下载 ${(_saveProgress * 100).round()}%'
                  : _title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.footnote.of(context).copyWith(
                fontSize: 14,
                color: const Color(0xFFFFFFFF),
              ),
            ),
          ),
          if (info != null && info.qualities.length > 1) ...[
            const SizedBox(width: 6),
            BifuGlassSurface(
              pill: true,
              mediaDark: true,
              tintAlpha: 0.36,
              child: BifuTapSurface(
                pill: true,
                onPressed: _pickQuality,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  child: Text(
                    _quality?.label ?? '清晰度',
                    style: AppTextStyle.footnote.of(context).copyWith(
                      fontSize: 13,
                      color: const Color(0xFFFFFFFF),
                    ),
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(width: 6),
          BifuGlassSurface(
            pill: true,
            mediaDark: true,
            tintAlpha: 0.36,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  onPressed: _toggleLoop,
                  tooltip: _looping ? '关闭循环' : '循环播放',
                  icon: GlyphIcon(
                    BifuGlyphs.repeat,
                    size: 19,
                    color: _looping
                        ? const Color(0xFF64B5F6)
                        : const Color(0xFFFFFFFF),
                  ),
                ),
                if (bifuRuntimeIsAndroid)
                  IconButton(
                    onPressed: _enterPip,
                    tooltip: '画中画',
                    icon: const GlyphIcon(
                      BifuGlyphs.pip,
                      size: 19,
                      color: Color(0xFFFFFFFF),
                    ),
                  ),
                IconButton(
                  onPressed: _saving ? null : _save,
                  tooltip: '保存视频到相册',
                  icon: _saving
                      ? const ActivityIndicator(
                          size: 20,
                          color: Color(0xFFFFFFFF),
                        )
                      : const GlyphIcon(
                          BifuGlyphs.download,
                          size: 20,
                          color: Color(0xFFFFFFFF),
                        ),
                ),
                IconButton(
                  onPressed: _openInWeb,
                  tooltip: '用网页打开',
                  icon: const GlyphIcon(
                    BifuGlyphs.openExternal,
                    size: 19,
                    color: Color(0xFFFFFFFF),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStage(VideoPlayerController? controller) {
    if (controller != null) {
      final value = controller.value;
      final ratio = value.aspectRatio > 0
          ? value.aspectRatio
          : (_info?.aspectRatio ?? 16 / 9);
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        // 锁定状态下屏蔽所有手势，避免误触。
        onTap: _locked
            ? null
            : (_fullscreen ? _toggleFullscreenControls : _toggle),
        onDoubleTap: _locked ? null : _toggle,
        onLongPressStart: _locked
            ? null
            : (_) {
                _bumpControls();
                _startLongPressSpeed();
              },
        onLongPressEnd: _locked ? null : (_) => _endLongPressSpeed(),
        onLongPressCancel: _locked ? null : _endLongPressSpeed,
        onVerticalDragStart: _locked
            ? null
            : (details) async {
                final width = MediaQuery.sizeOf(context).width;
                if (details.localPosition.dx < width / 2) {
                  _verticalDragMode = 1;
                  _dragStartValue = await NativeChannels.getBrightness();
                } else {
                  _verticalDragMode = 2;
                  _dragStartValue = await NativeChannels.getVolume();
                }
              },
        onVerticalDragUpdate: _locked
            ? null
            : (details) {
                if (_verticalDragMode == 0) return;
                final height = MediaQuery.sizeOf(context).height;
                final delta = -details.delta.dy / (height * 0.55);
                final next = (_dragStartValue + delta).clamp(
                  _verticalDragMode == 1 ? 0.01 : 0.0,
                  1.0,
                );
                _dragStartValue = next;
                if (_verticalDragMode == 1) {
                  unawaited(NativeChannels.setBrightness(next));
                  _showHud('亮度 ${(next * 100).round()}%', progress: next);
                } else {
                  unawaited(NativeChannels.setVolume(next));
                  _showHud('音量 ${(next * 100).round()}%', progress: next);
                }
              },
        onVerticalDragEnd: _locked
            ? null
            : (_) {
                _verticalDragMode = 0;
                _clearHudSoon();
              },
        onHorizontalDragStart: _locked
            ? null
            : (_) {
                if (!controller.value.isInitialized) return;
                _scrubStartPos = controller.value.position;
                _scrubTargetPos = _scrubStartPos;
              },
        onHorizontalDragUpdate: _locked
            ? null
            : (details) {
                final start = _scrubStartPos;
                if (start == null || !controller.value.isInitialized) return;
                final duration = controller.value.duration;
                final width = MediaQuery.sizeOf(context).width.clamp(1.0, 2000.0);
                final deltaMs = (details.delta.dx / width) * 90000;
                final curMs =
                    (_scrubTargetPos ?? start).inMilliseconds + deltaMs.round();
                final clampedMs = curMs.clamp(0, duration.inMilliseconds);
                final target = Duration(milliseconds: clampedMs);
                _scrubTargetPos = target;
                final diffSec = (target - start).inSeconds;
                final sign = diffSec >= 0 ? '+' : '';
                _showHud(
                  '${_formatDurationBrief(target)} / ${_formatDurationBrief(duration)}  ($sign${diffSec}s)',
                  progress: duration.inMilliseconds > 0
                      ? clampedMs / duration.inMilliseconds
                      : 0,
                );
              },
        onHorizontalDragEnd: _locked
            ? null
            : (_) {
                final target = _scrubTargetPos;
                _scrubStartPos = null;
                _scrubTargetPos = null;
                if (target != null && controller.value.isInitialized) {
                  unawaited(controller.seekTo(target));
                }
                _clearHudSoon();
              },
        child: Center(
          child: AspectRatio(
            aspectRatio: ratio,
            // 播放状态要跟着控制器走：换清晰度后 play() 不会触发本页重建。
            child: ValueListenableBuilder<VideoPlayerValue>(
              valueListenable: controller,
              builder: (context, value, child) => Stack(
                fit: StackFit.expand,
                children: [
                  child!,
                  if (!value.isPlaying) const Center(child: _PlayOverlay()),
                  if (_loading)
                    const Center(
                      child: ActivityIndicator(
                        size: 28,
                        color: Color(0xFFFFFFFF),
                      ),
                    ),
                ],
              ),
              child: VideoPlayer(controller),
            ),
          ),
        ),
      );
    }
    if (_resolving || _loading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ActivityIndicator(size: 28, color: Color(0xFFFFFFFF)),
            const SizedBox(height: 14),
            Text(
              _resolving ? '正在解析视频地址…' : '正在缓冲视频…',
              style: const TextStyle(color: Color(0xCCFFFFFF), fontSize: 13),
            ),
          ],
        ),
      );
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const GlyphIcon(
              BifuGlyphs.play,
              size: 40,
              color: Color(0x99FFFFFF),
            ),
            const SizedBox(height: 14),
            Text(
              _error ?? '视频加载失败',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Color(0xCCFFFFFF),
                fontSize: 14,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                FilledButton(
                  onPressed: () {
                    setState(() {
                      _loading = true;
                      _error = null;
                    });
                    unawaited(_resolve());
                  },
                  child: const Text('重试'),
                ),
                const SizedBox(width: 10),
                TextButton(
                  onPressed: _openInWeb,
                  child: const Text(
                    '用网页打开',
                    style: TextStyle(color: Color(0xFFFFFFFF)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _GestureHudBadge extends StatelessWidget {
  const _GestureHudBadge({required this.label, this.progress});

  final String label;
  final double? progress;

  @override
  Widget build(BuildContext context) {
    return BifuGlassSurface(
      borderRadius: BorderRadius.circular(14),
      mediaDark: true,
      tintAlpha: 0.56,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: const TextStyle(
                color: Color(0xFFFFFFFF),
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (progress != null) ...[
              const SizedBox(height: 8),
              SizedBox(
                width: 128,
                height: 4,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: ColoredBox(
                    color: const Color(0x44FFFFFF),
                    child: FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: progress!.clamp(0.0, 1.0),
                      child: const ColoredBox(color: Color(0xFFFFFFFF)),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _BoostSpeedBadge extends StatelessWidget {
  const _BoostSpeedBadge({required this.rate});

  final double rate;

  @override
  Widget build(BuildContext context) {
    return BifuGlassSurface(
      pill: true,
      mediaDark: true,
      tintAlpha: 0.52,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const GlyphIcon(
              BifuGlyphs.fastForward,
              size: 16,
              color: Color(0xFFFFFFFF),
            ),
            const SizedBox(width: 6),
            Text(
              '${formatPlaybackRate(rate)} 倍速播放中',
              style: AppTextStyle.caption1.of(context).copyWith(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: const Color(0xFFFFFFFF),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlayOverlay extends StatelessWidget {
  const _PlayOverlay();

  @override
  Widget build(BuildContext context) {
    return const BifuGlassSurface(
      pill: true,
      mediaDark: true,
      tintAlpha: 0.42,
      child: SizedBox(
        width: 60,
        height: 60,
        child: Center(
          child: Padding(
            padding: EdgeInsets.only(left: 4),
            child: GlyphIcon(
              BifuGlyphs.play,
              size: 26,
              color: Color(0xFFFFFFFF),
            ),
          ),
        ),
      ),
    );
  }
}

/// 底部控制条：整宽进度条 + 播放/时间/倍速/全屏。
class _Controls extends StatefulWidget {
  const _Controls({
    required this.controller,
    required this.speed,
    this.boostRate,
    required this.onPickSpeed,
    required this.onToggle,
    required this.onToggleFullscreen,
    required this.fullscreen,
    required this.onScrubChanged,
  });

  final VideoPlayerController controller;
  final double speed;
  final double? boostRate;
  final VoidCallback onPickSpeed;
  final VoidCallback onToggle;
  final VoidCallback onToggleFullscreen;
  final bool fullscreen;
  final ValueChanged<bool> onScrubChanged;

  @override
  State<_Controls> createState() => _ControlsState();
}

class _ControlsState extends State<_Controls> {
  /// 同一时刻只发一次 seekTo，后来的目标覆盖前一个：拖得快时逐帧 await 会把
  /// 解码器排队排死，表现就是「条停了、画面也停了」。
  Duration? _queuedSeek;
  bool _draining = false;

  void _seek(Duration target) {
    if (!widget.controller.value.isInitialized) return;
    _queuedSeek = target;
    if (_draining) return;
    _draining = true;
    unawaited(_drainSeeks());
  }

  Future<void> _drainSeeks() async {
    while (_queuedSeek != null) {
      if (!mounted) {
        _draining = false;
        return;
      }
      final next = _queuedSeek!;
      _queuedSeek = null;
      try {
        await widget.controller.seekTo(next);
      } on Object {
        break;
      }
    }
    _draining = false;
  }

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    return Container(
      padding: EdgeInsets.fromLTRB(
        // 进度条两端离屏幕边缘留出 16dp：Android 手势导航会把边缘起手的横向
        // 滑动判成「返回」，起点太靠边就会被系统抢走。
        16 + padding.left,
        4,
        16 + padding.right,
        padding.bottom + 10,
      ),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [Color(0xB3000000), Color(0x00000000)],
        ),
      ),
      child: ValueListenableBuilder<VideoPlayerValue>(
        valueListenable: widget.controller,
        builder: (context, value, _) {
          final duration = value.duration;
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: BifuVideoSeekBar(
                  position: value.position,
                  duration: duration,
                  onSeek: _seek,
                  onScrubChanged: widget.onScrubChanged,
                ),
              ),
              Row(
                children: [
                  _iconButton(
                    value.isPlaying ? BifuGlyphs.pause : BifuGlyphs.play,
                    value.isPlaying ? '暂停' : '播放',
                    widget.onToggle,
                  ),
                  const SizedBox(width: 2),
                  Text(
                    '${_time(value.position)} / ${_time(duration)}',
                    style: AppTextStyle.caption1.of(context).copyWith(
                      fontSize: 11.5,
                      color: const Color(0xFFFFFFFF),
                    ),
                  ),
                  const Spacer(),
                  _buildSpeedPill(),
                  const SizedBox(width: 6),
                  _iconButton(
                    widget.fullscreen
                        ? BifuGlyphs.fullscreenExit
                        : BifuGlyphs.fullscreen,
                    widget.fullscreen ? '退出全屏' : '全屏',
                    widget.onToggleFullscreen,
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildSpeedPill() {
    final boosted = widget.boostRate != null;
    return BifuGlassSurface(
      pill: true,
      mediaDark: true,
      tint: boosted ? context.colorScheme.primary : null,
      tintAlpha: boosted ? 0.72 : 0.36,
      child: BifuTapSurface(
        pill: true,
        onPressed: widget.onPickSpeed,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 46, minHeight: 30),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Center(
              widthFactor: 1,
              child: Text(
                boosted
                    ? formatPlaybackRate(widget.boostRate!)
                    : formatPlaybackRate(widget.speed),
                style: AppTextStyle.caption1.of(context).copyWith(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: const Color(0xFFFFFFFF),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _iconButton(Glyph glyph, String label, VoidCallback onTap) {
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 40,
          height: 40,
          child: Center(
            child: GlyphIcon(glyph, size: 22, color: const Color(0xFFFFFFFF)),
          ),
        ),
      ),
    );
  }

  static String _time(Duration duration) {
    final total = duration.inSeconds;
    final minutes = total ~/ 60;
    final seconds = total % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }
}
