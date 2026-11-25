import 'dart:async';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import 'data/account_store.dart';
import 'data/filter_engine.dart';
import 'data/local_db.dart';
import 'data/repo.dart';
import 'data/settings.dart';
import 'ui/chrome.dart';
import 'ui/localizations.dart';
import 'ui/shell.dart';
import 'ui/theme.dart';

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
  });

  final BifuSettings settings;
  final AccountStore accounts;
  final LocalDb db;
  final FilterEngine filter;
  final ZhihuRepo repo;

  @override
  State<BifuApp> createState() => _BifuAppState();
}

class _BifuAppState extends State<BifuApp> {
  final Map<String, ThemeData> _themes = {};
  Timer? _hueTimer;
  Color? _monetLight;
  Color? _monetDark;

  @override
  void initState() {
    super.initState();
    widget.settings.addListener(_syncHueTimer);
    _syncHueTimer();
    unawaited(_loadMonet());
  }

  Future<void> _loadMonet() async {
    try {
      final seeds = await DynamicColorPlugin.getSystemSeeds();
      if (!mounted || seeds == null) return;
      setState(() {
        _monetLight = seeds.light;
        _monetDark = seeds.dark;
      });
    } on Object {
      // 非 Android 12+ 设备保持默认主题色
    }
  }

  @override
  void dispose() {
    widget.settings.removeListener(_syncHueTimer);
    _hueTimer?.cancel();
    super.dispose();
  }

  void _syncHueTimer() {
    final cycling = widget.settings.accentColor == accentHueCycle;
    if (cycling && _hueTimer == null) {
      _hueTimer = Timer.periodic(const Duration(milliseconds: 140), (_) {
        if (mounted) setState(() {});
      });
    } else if (!cycling && _hueTimer != null) {
      _hueTimer?.cancel();
      _hueTimer = null;
    }
  }

  ThemeData _themeFor(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final configured = widget.settings.accentColor;
    final monet = dark ? _monetDark : _monetLight;
    final argb = configured == 0 && monet != null
        ? monet.toARGB32()
        : accentArgbAt(configured, dark: dark);
    final theme = bifuTheme(
      brightness: brightness,
      accentArgb: argb,
      tintCards: widget.settings.monetCards && monet != null,
      exactAccent: configured == 0 ? monet : null,
    );
    final key =
        '${brightness.name}-${theme.colorScheme.primary.toARGB32()}-${widget.settings.monetCards}';
    return _themes.putIfAbsent(key, () => theme);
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
          return PrismApp(
            title: 'Bifu',
            debugShowCheckedModeBanner: false,
            theme: _themeFor(Brightness.light),
            darkTheme: _themeFor(Brightness.dark),
            themeMode: themeMode,
            textScale: settings.fontScale,
            minTextScale: fontScaleMin,
            maxTextScale: fontScaleMax,
            fontWeightDelta: settings.fontWeightDelta,
            liquidGlass: settings.blurEffects
                ? LiquidGlassQuality.standard
                : null,
            localizationsDelegates: BifuUiLocalizations.delegates,
            supportedLocales: const [Locale('zh', 'CN')],
            locale: const Locale('zh', 'CN'),
            builder: (context, child) => ScrollConfiguration(
              behavior: const _BifuScrollBehavior(),
              child: ViewScope(
                size: MediaQuery.sizeOf(context),
                isMobile: true,
                child: child ?? const SizedBox.shrink(),
              ),
            ),
            home: const BifuShell(),
          );
        },
      ),
    );
  }
}
