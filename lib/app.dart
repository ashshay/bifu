import 'dart:async';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import 'data/account_store.dart';
import 'data/custom_images.dart';
import 'data/filter_engine.dart';
import 'data/local_db.dart';
import 'data/monet_color.dart';
import 'data/notice_center.dart';
import 'data/repo.dart';
import 'data/settings.dart';
import 'data/update_controller.dart';
import 'platform_support.dart';
import 'ui/chrome.dart';
import 'ui/hue_cycle.dart';
import 'ui/localizations.dart';
import 'ui/predictive_back.dart';
import 'ui/scroll_activity.dart';
import 'ui/shell.dart';
import 'ui/theme.dart';
import 'ui/widgets/app_background.dart';

class _BifuScrollBehavior extends ScrollBehavior {
  const _BifuScrollBehavior();

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => child;

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      const ClampingScrollPhysics();
}

class BifuApp extends StatefulWidget {
  const BifuApp({
    super.key,
    required this.settings,
    required this.accounts,
    required this.db,
    required this.filter,
    required this.repo,
    required this.notices,
  });

  final BifuSettings settings;
  final AccountStore accounts;
  final LocalDb db;
  final FilterEngine filter;
  final ZhihuRepo repo;
  final NoticeCenter notices;

  @override
  State<BifuApp> createState() => _BifuAppState();
}

class _BifuAppState extends State<BifuApp> {
  final Map<String, ThemeData> _themes = {};
  final Map<String, ({int step, ThemeData theme})> _cycleThemes = {};

  /// 根级滚动开关：色相循环在滚动期间不跳拍。
  final ScrollActivityGate _scrollGate = ScrollActivityGate();
  late final HueCycleDriver _hue;
  Color? _monetLight;
  Color? _monetDark;

  /// 从自定义背景图取到的浅 / 深两档 Monet 种子；种子色变过就重算一次。
  ({int light, int dark})? _imageMonetSeeds;
  int _imageMonetBase = 0;
  String _seedTriedPath = '';

  /// 最近一次由路由通知上报的「框架能否自行响应返回」，供国产 ROM 边缘避让同步。
  bool _canHandlePop = false;

  @override
  void initState() {
    super.initState();
    _hue = HueCycleDriver(paused: _huePaused, recover: _scrollGate.reset);
    _hue.addListener(_onHueTick);
    widget.settings.addListener(_onSettingsChanged);
    PredictiveBack.enabled = widget.settings.predictiveBack;
    _refreshImageMonet();
    _syncHueCycle();
    _ensureBackgroundSeed();
    unawaited(_loadMonet());
  }

  /// Android 12+ 从壁纸取色（Monet）。iOS 无系统壁纸取色接口，直接保留默认知乎蓝。
  Future<void> _loadMonet() async {
    if (!bifuRuntimeIsAndroid) return;
    try {
      final seeds = await DynamicColorPlugin.getSystemSeeds();
      if (!mounted || seeds == null) return;
      systemMonetLightSeed = seeds.light;
      systemMonetDarkSeed = seeds.dark;
      setState(() {
        _monetLight = seeds.light;
        _monetDark = seeds.dark;
        _themes.clear();
        _cycleThemes.clear();
      });
    } on Object {
      // 非 Android 12+ 设备保持默认主题色
    }
  }

  @override
  void dispose() {
    PredictiveBack.enabled = true;
    widget.settings.removeListener(_onSettingsChanged);
    _hue
      ..removeListener(_onHueTick)
      ..dispose();
    widget.notices.dispose();
    super.dispose();
  }

  void _onHueTick() {
    if (mounted) setState(() {});
  }

  /// 色相跳步前要确认的两件事：应用在前台，且用户没有在滚动。
  bool _huePaused() {
    final state = WidgetsBinding.instance.lifecycleState;
    if (state != null && state != AppLifecycleState.resumed) return true;
    return _scrollGate.isScrolling;
  }

  /// 强调色选了「Jeb_」才需要按拍刷新色相，其余情况完全不重建。
  ///
  /// 从背景图取色开启时以图里的颜色为准，色相循环跟着停下。
  void _syncHueCycle() {
    if (widget.settings.accentColor == accentHueCycle &&
        !_imageMonetActive(widget.settings)) {
      _hue.start();
    } else {
      _hue.stop();
    }
  }

  void _onSettingsChanged() {
    _refreshImageMonet();
    _syncHueCycle();
    if (!widget.settings.backgroundMonet) _seedTriedPath = '';
    _ensureBackgroundSeed();
    PredictiveBack.enabled = widget.settings.predictiveBack;
    PredictiveBackCompat.sync(
      enabled: widget.settings.predictiveBack,
      canPop: _canHandlePop,
    );
  }

  bool _onNavigationNotification(NavigationNotification notification) {
    _canHandlePop = notification.canHandlePop;
    final state = WidgetsBinding.instance.lifecycleState;
    if (state != null && state != AppLifecycleState.detached) {
      unawaited(
        SystemNavigator.setFrameworkHandlesBack(notification.canHandlePop),
      );
    }
    PredictiveBackCompat.sync(
      enabled: widget.settings.predictiveBack,
      canPop: notification.canHandlePop,
    );
    return true;
  }

  /// 种子色存档变了才重新生成浅 / 深两档，避免每次设置通知都跑一遍 HCT。
  void _refreshImageMonet() {
    final settings = widget.settings;
    final base = settings.backgroundImagePath.isEmpty
        ? 0
        : settings.backgroundSeed;
    if (base == _imageMonetBase) return;
    _imageMonetBase = base;
    _imageMonetSeeds = base == 0 ? null : monetSeedsFromArgb(base);
  }

  /// 只选好背景图 / 刚打开开关时种子可能还是 0：异步从图片里取一次。
  void _ensureBackgroundSeed() {
    final settings = widget.settings;
    final path = settings.backgroundImagePath;
    if (!settings.backgroundMonet ||
        settings.backgroundSeed != 0 ||
        !storedImageExists(path) ||
        _seedTriedPath == path) {
      return;
    }
    _seedTriedPath = path;
    unawaited(() async {
      final seed = await extractMonetSeedFromFile(path);
      if (!mounted || widget.settings.backgroundImagePath != path) return;
      if (seed != 0 && widget.settings.backgroundSeed == 0) {
        widget.settings.applyBackgroundSeed(seed);
      } else if (seed == 0 && widget.settings.backgroundMonet) {
        widget.settings.markBackgroundSeedFailed();
      }
    }());
  }

  /// 背景图取色是否在生效：开关开着、图片还在本地、种子也取到了。
  bool _imageMonetActive(BifuSettings settings) =>
      settings.backgroundMonet &&
      storedImageExists(settings.backgroundImagePath) &&
      _imageMonetSeeds != null;

  ThemeData _themeFor(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final settings = widget.settings;
    final uiStyle = settings.uiStyle;
    final pureBlack = settings.pureBlack;
    final contrastLevel = settings.contrastLevel;
    final configured = settings.accentColor;
    final style = settings.activeColorStyle;
    final backdrop = storedImageExists(settings.backgroundImagePath);
    final imageMonetActive = _imageMonetActive(settings);
    if (!imageMonetActive && configured == accentHueCycle) {
      return _cycleTheme(
        brightness,
        _hue.ticks % hueCycleSteps,
        style,
        uiStyle: uiStyle,
        contrastLevel: contrastLevel.value,
        pureBlack: pureBlack,
        backdrop: backdrop,
      );
    }
    Color? exactAccent;
    int argb;
    if (imageMonetActive) {
      // 背景图 Monet 取色：直接拿图里取出的浅 / 深种子当整套配色的种子与主色。
      final seeds = _imageMonetSeeds!;
      argb = dark ? seeds.dark : seeds.light;
      exactAccent = Color(argb);
    } else {
      final monet = dark ? _monetDark : _monetLight;
      // 默认（0）时优先跟随系统壁纸取色，并且直接拿 Monet 那一档当强调色。
      argb = configured == 0 && monet != null
          ? monet.toARGB32()
          : accentArgbAt(configured, dark: dark);
      exactAccent = configured == 0 ? monet : null;
    }
    // 字号与字重由 PrismApp 的独立作用域驱动，不放进 ThemeData 缓存键，
    // 避免调节滑块时触发全屏 ThemeCrossFade 截屏过渡。
    final key =
        '${brightness.name}-${uiStyle.index}-$argb-${style.index}-${contrastLevel.index}-${pureBlack ? 1 : 0}-${backdrop ? 1 : 0}-${exactAccent?.toARGB32() ?? 0}';
    if (_themes.length > 16) _themes.clear();
    return _themes.putIfAbsent(
      key,
      () => bifuTheme(
        brightness: brightness,
        accentArgb: argb,
        style: style,
        uiStyle: uiStyle,
        contrastLevel: contrastLevel.value,
        pureBlack: pureBlack,
        exactAccent: exactAccent,
        backdrop: backdrop,
      ),
    );
  }

  /// 色相循环的 ThemeData：同一格内永远返回同一个对象。
  ThemeData _cycleTheme(
    Brightness brightness,
    int step,
    ColorStyle style, {
    UiStyle uiStyle = UiStyle.prism,
    double contrastLevel = 0.0,
    bool pureBlack = false,
    bool backdrop = false,
  }) {
    final key =
        '${brightness.name}-${uiStyle.index}-${style.index}-${contrastLevel.toStringAsFixed(1)}-${pureBlack ? 1 : 0}-${backdrop ? 1 : 0}';
    final cached = _cycleThemes[key];
    if (cached != null && cached.step == step) return cached.theme;
    final theme = bifuTheme(
      brightness: brightness,
      accentArgb: hueCycleArgb(step, dark: brightness == Brightness.dark),
      style: style,
      uiStyle: uiStyle,
      contrastLevel: contrastLevel,
      pureBlack: pureBlack,
      backdrop: backdrop,
    );
    if (_cycleThemes.length > 8) _cycleThemes.clear();
    _cycleThemes[key] = (step: step, theme: theme);
    return theme;
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        Provider<LocalDb>.value(value: widget.db),
        Provider<ZhihuRepo>.value(value: widget.repo),
        ChangeNotifierProvider<BifuSettings>.value(value: widget.settings),
        ChangeNotifierProvider<AccountStore>.value(value: widget.accounts),
        ChangeNotifierProvider<FilterEngine>.value(value: widget.filter),
        ChangeNotifierProvider<NoticeCenter>.value(value: widget.notices),
        // 应用内更新：一份下载器实例跟着整个应用走，弹窗关掉以后下载还在跑；
        // iOS 不走应用内下载安装 APK，无需扫描缓存目录。
        ChangeNotifierProvider<UpdateController>(
          create: (_) => bifuSupportsInAppInstall
              ? (UpdateController()..restore())
              : UpdateController(),
        ),
        ChangeNotifierProvider<ChromeController>(
          create: (_) => ChromeController(),
        ),
      ],
      child: Consumer<BifuSettings>(
        builder: (context, settings, _) {
          final themeMode = switch (settings.darkMode) {
            1 => ThemeMode.light,
            2 => ThemeMode.dark,
            _ => ThemeMode.system,
          };
          return AppCorners(
            scale: settings.cornerScale,
            child: PrismApp(
              title: 'Bifu',
              onNavigationNotification: _onNavigationNotification,
              debugShowCheckedModeBanner: false,
              theme: _themeFor(Brightness.light),
              darkTheme: _themeFor(Brightness.dark),
              themeMode: themeMode,
              uiStyle: settings.uiStyle,
              pureBlack: settings.pureBlack,
              contrastLevel: settings.contrastLevel,
              // 色相循环每 600ms 换一次主题：这时不能让主题过渡把上一帧截图
              // 叠在新主题上淡出——那层全屏快照正好压在滚动内容上，就是拖影。
              themeCrossFade:
                  settings.accentColor != accentHueCycle ||
                  _imageMonetActive(settings),
              textScale: settings.fontScale,
              minTextScale: fontScaleMin,
              maxTextScale: fontScaleMax,
              fontWeightDelta: settings.fontWeightDelta,
              liquidGlass: settings.isM3 ? null : settings.liquidGlassQuality,
              localizationsDelegates: BifuUiLocalizations.delegates,
              supportedLocales: const [Locale('zh', 'CN')],
              locale: const Locale('zh', 'CN'),
              builder: (context, child) {
                final size = MediaQuery.sizeOf(context);
                final reduceMotion =
                    (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ||
                    settings.reduceMotion;
                return ScrollActivityListener(
                  gate: _scrollGate,
                  child: MediaQuery(
                    data: MediaQuery.of(
                      context,
                    ).copyWith(disableAnimations: reduceMotion),
                    child: ScrollConfiguration(
                      behavior: const _BifuScrollBehavior(),
                      // 「平板模式」决定这一棵树的形态：auto 交给屏幕尺寸，tablet / phone
                      // 直接钉死。触屏的弹窗口径不变，所以手机上强制平板也不会变桌面式弹窗。
                      child: AdaptiveLayoutScope(
                        layout: switch (settings.tabletLayout) {
                          TabletLayout.auto => AdaptiveLayout.auto,
                          TabletLayout.tablet => AdaptiveLayout.tablet,
                          TabletLayout.phone => AdaptiveLayout.phone,
                        },
                        child: ViewScope(
                          size: size,
                          isMobile: true,
                          child: ValueListenableBuilder<bool>(
                            valueListenable:
                                PredictiveBackCompat.armedListenable,
                            builder: (context, armed, _) => Stack(
                              fit: StackFit.expand,
                              alignment: Alignment.topLeft,
                              children: [
                                const BifuAppBackground(),
                                PredictiveBackEdgeDetector(
                                  armed:
                                      armed &&
                                      settings.predictiveBack &&
                                      bifuIsAndroid,
                                  child: child ?? const SizedBox.shrink(),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
              home: const BifuShell(),
            ),
          );
        },
      ),
    );
  }
}
