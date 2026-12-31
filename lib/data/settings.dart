import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'font_scale.dart';

/// 特殊强调色值：跟随系统色相缓慢循环（Jeb_）。
const int accentHueCycle = -1;

/// 自定义调色盘最多收几个颜色：满了之后新收的挤掉最早的那个。
const int maxAccentPaletteColors = 12;

/// 把调色盘整理成「不透明、去重、保序」的一串 ARGB。
///
/// 盘子里存的是候选强调色，[accentHueCycle] 和 `accentColor` 的 Monet 哨兵值（0）
/// 都不是颜色，一律丢掉；alpha 一律补成 FF，强调色本身不透明。
List<int> normalizeAccentPalette(Iterable<int> colors) {
  final seen = <int>{};
  final out = <int>[];
  for (final color in colors) {
    if (color <= 0) continue;
    final argb = color | 0xFF000000;
    if (!seen.add(argb)) continue;
    out.add(argb);
    if (out.length >= maxAccentPaletteColors) break;
  }
  return out;
}

/// 强调色预设：`0` 是跟随壁纸 Monet，[accentHueCycle] 是 Jeb_ 色相循环。
class AccentPreset {
  const AccentPreset(this.label, this.argb);

  final String label;
  final int argb;
}

const accentPresets = <AccentPreset>[
  AccentPreset('跟随壁纸（Monet）', 0),
  AccentPreset('知乎蓝', 0xFF0066FF),
  AccentPreset('Prism 蓝', 0xFF0A84FF),
  AccentPreset('翠绿', 0xFF30D158),
  AccentPreset('琥珀橙', 0xFFFF9F0A),
  AccentPreset('玫红', 0xFFFF375F),
  AccentPreset('紫罗兰', 0xFFBF5AF2),
  AccentPreset('Jeb_ 色相循环', accentHueCycle),
];

/// 底部导航栏 / 侧栏可自定义项（默认：首页 / 关注 / 发现 / 我的）。
enum BifuNavItem {
  home('home', '首页', pinned: true),
  follow('follow', '关注'),
  discover('discover', '发现'),
  notice('notice', '通知'),
  history('history', '历史'),
  collections('collections', '收藏'),
  me('me', '我的');

  const BifuNavItem(this.key, this.label, {this.pinned = false});

  final String key;
  final String label;

  /// 首页固定保留，防止用户把自己锁在主信息流之外。
  final bool pinned;

  static BifuNavItem? fromKey(String raw) {
    for (final item in values) {
      if (item.key == raw) return item;
    }
    return null;
  }
}

const int minNavBarItems = 2;
const int maxNavBarItems = 5;
const List<BifuNavItem> defaultNavBarItems = <BifuNavItem>[
  BifuNavItem.home,
  BifuNavItem.follow,
  BifuNavItem.discover,
  BifuNavItem.me,
];

/// 规范化底栏选项：去重、保留顺序、强制包含首页、限制在 [2, 5] 项。
List<BifuNavItem> normalizeNavBarItems(Iterable<BifuNavItem> raw) {
  final out = <BifuNavItem>[];
  for (final item in raw) {
    if (!out.contains(item)) out.add(item);
    if (out.length >= maxNavBarItems) break;
  }
  if (!out.contains(BifuNavItem.home)) {
    if (out.length >= maxNavBarItems) {
      out[0] = BifuNavItem.home;
    } else {
      out.insert(0, BifuNavItem.home);
    }
  }
  if (out.length < minNavBarItems) {
    for (final fallback in defaultNavBarItems) {
      if (!out.contains(fallback)) out.add(fallback);
      if (out.length >= minNavBarItems) break;
    }
  }
  return List<BifuNavItem>.unmodifiable(out);
}

List<BifuNavItem> decodeNavBarItems(List<String>? raw) {
  if (raw == null || raw.isEmpty) return defaultNavBarItems;
  final parsed = <BifuNavItem>[];
  for (final key in raw) {
    final item = BifuNavItem.fromKey(key);
    if (item != null) parsed.add(item);
  }
  if (parsed.isEmpty) return defaultNavBarItems;
  return normalizeNavBarItems(parsed);
}

/// 回答正文展示方式：圆角卡片 / 无卡片平铺。
enum AnswerBodyStyle {
  card('card', '卡片', '回答正文收在独立圆角卡片内，四周留白层次分明'),
  flat('flat', '平铺', '无卡片边界，正文直接铺在页面底色上，左右边距更紧凑');

  const AnswerBodyStyle(this.key, this.label, this.summary);

  final String key;
  final String label;
  final String summary;

  static AnswerBodyStyle fromKey(String? raw) {
    for (final item in values) {
      if (item.key == raw) return item;
    }
    return card;
  }
}

/// 回答页底部悬浮操作栏样式：紧凑型（收缩居中、评论药丸放大） / 宽幅型（修改前整宽铺开）。
enum AnswerDockLayout {
  compact('compact', '紧凑型', '悬浮胶囊收窄居中，评论按钮放大，方便单手点击'),
  wide('wide', '宽幅型', '恢复原版整宽铺开样式，赞同与右侧按钮分列两端');

  const AnswerDockLayout(this.key, this.label, this.summary);

  final String key;
  final String label;
  final String summary;

  static AnswerDockLayout fromKey(String? raw) {
    for (final item in values) {
      if (item.key == raw) return item;
    }
    return compact;
  }
}

/// 液态玻璃档位（关 / 标准 / 超高）。
enum LiquidGlassLevel { off, standard, ultra }

/// 底栏外观：悬浮药丸，或者贴底通栏。
enum DockLayout {
  floating('悬浮式'),
  fixed('固定式');

  const DockLayout(this.label);

  /// 设置页里给用户看的名字。
  final String label;
}

/// 图片加载模式（省流 / 无图支持）。
enum ImageLoadMode {
  always('always', '始终加载'),
  wifiOnly('wifi_only', '仅 Wi-Fi 自动加载'),
  manual('manual', '无图省流（点击加载）');

  const ImageLoadMode(this.key, this.label);

  final String key;
  final String label;

  static ImageLoadMode fromKey(String? raw) {
    for (final mode in ImageLoadMode.values) {
      if (mode.key == raw) return mode;
    }
    return ImageLoadMode.always;
  }
}

/// 背景图模糊度（高斯模糊 sigma）：0 为原图，30 最模糊。
const int minBackgroundBlur = 0;
const int maxBackgroundBlur = 30;
const int defaultBackgroundBlur = 12;

int normalizeBackgroundBlur(int value) =>
    value.clamp(minBackgroundBlur, maxBackgroundBlur);

/// 全局字号缩放范围与步进：85%–130%，每档 5%（共 9 段 / 10 档）。
const double fontScaleMin = 0.85;
const double fontScaleMax = 1.30;
const int fontScaleDivisions = 9;

/// 全局字体粗细偏移档位：-1（较细）~ +3（粗体），0 为默认标准粗细。
const int fontWeightDeltaMin = -1;
const int fontWeightDeltaMax = 3;

/// 将字号缩放夹在合法区间内并去掉浮点尾差（如 1.1500000000000001）。
double normalizeFontScale(double value) {
  final clamped = value.clamp(fontScaleMin, fontScaleMax).toDouble();
  return (clamped * 100).round() / 100;
}

/// 将字体粗细偏移夹在合法档位内。
int normalizeFontWeightDelta(int value) =>
    value.clamp(fontWeightDeltaMin, fontWeightDeltaMax);

/// 字号档位的易读描述。
String fontScaleLabel(double scale) {
  final pct = (normalizeFontScale(scale) * 100).round();
  if (pct <= 88) return '$pct% · 紧凑';
  if (pct <= 96) return '$pct% · 偏小';
  if (pct <= 104) return '$pct% · 标准';
  if (pct <= 116) return '$pct% · 偏大';
  return '$pct% · 特大';
}

/// 字体粗细档位标签（对应基准正文 W300–W700）。
String fontWeightLabel(int delta) => switch (normalizeFontWeightDelta(delta)) {
  -1 => '较细',
  0 => '标准',
  1 => '适中',
  2 => '偏粗',
  _ => '粗体',
};

/// 清透液态玻璃底栏默认参数（与 Android_16_Weibo 对齐：0% 磨砂 + 100% 折射）。
const double defaultDockFrostAmount = 0.0;
const double defaultDockRefractionAmount = 1.0;

/// 将底栏磨砂/折射比例规范到 `[0.0, 1.0]` 并消除浮点尾差。
double normalizeDockGlassAmount(double value) {
  if (!value.isFinite) return 0.0;
  final clamped = value.clamp(0.0, 1.0).toDouble();
  return (clamped * 100).round() / 100;
}

String dockGlassStyleLabel(DockGlassPreset style) => switch (style) {
  DockGlassPreset.prism => 'Prism 磨砂',
  DockGlassPreset.crystal => '清透液态玻璃',
};

String dockGlassSummary({
  required bool glassEnabled,
  required DockGlassPreset style,
  required double frost,
  required double refraction,
}) {
  if (!glassEnabled) return '已关闭（需先开启液态玻璃）';
  if (style == DockGlassPreset.prism) return 'Prism 磨砂';
  final frostPct = (normalizeDockGlassAmount(frost) * 100).round();
  final refractPct = (normalizeDockGlassAmount(refraction) * 100).round();
  return '清透液态 · 磨砂 $frostPct% · 折射 $refractPct%';
}

/// 推荐流模式：Web 签名 / Android 端 / 混合模式。
enum RecommendMode { web, android, mixed }

/// 双击回答区手势动作。
enum DoubleTapAction { none, voteUp, openComments }

/// 屏幕形态（与 TiebaFrosted / hobo 的「平板模式」同一套开关）。
///
/// 只换骨架：侧栏 / 内容列 / 双栏。触屏设备的弹窗与顶栏口径不变
/// （`ViewScope.isMobile` 恒为 `true`），所以「手机上强制平板」不会冒出桌面式弹窗。
enum TabletLayout {
  auto('跟随屏幕'),
  tablet('总是平板'),
  phone('总是手机');

  const TabletLayout(this.label);

  /// 设置页里给用户看的名字。
  final String label;

  static TabletLayout fromIndex(int? index) {
    final value = index ?? auto.index;
    return values[value.clamp(0, values.length - 1)];
  }
}

/// 通知中心的自动检查频率（[minutes] 为 0 表示只在打开时拉取）。
enum NotifyInterval {
  off(0, '关闭（只在下拉时拉取）'),
  five(5, '每 5 分钟'),
  fifteen(15, '每 15 分钟'),
  thirty(30, '每 30 分钟'),
  hourly(60, '每小时');

  const NotifyInterval(this.minutes, this.label);

  final int minutes;
  final String label;

  static NotifyInterval fromMinutes(int? minutes) {
    for (final value in values) {
      if (value.minutes == minutes) return value;
    }
    return fifteen;
  }
}

/// 评论区排版，与 TiebaFrosted 的「评论区样式」同一个思路：
///
/// [card] 每条评论一张圆角卡片，楼中楼预览、点赞与回复都收在卡片里；
/// [merged] 去掉卡片底，头像 + 昵称 + 正文 + 时间/赞一行到底，楼中楼收进底部圆角条。
enum CommentStyle {
  card('card', '卡片', '每条评论独立成卡片，楼中楼预览、点赞与回复都收在卡片里。'),
  merged('merged', '融合', '评论铺在页面底色上，头像、昵称、正文与时间一眼看完，楼中楼收进底部圆角条。');

  const CommentStyle(this.key, this.label, this.summary);

  final String key;
  final String label;
  final String summary;

  static CommentStyle fromKey(String? key) {
    for (final value in values) {
      if (value.key == key) return value;
    }
    return card;
  }
}

/// 应用设置（SharedPreferences + ChangeNotifier）。
class BifuSettings extends ChangeNotifier {
  BifuSettings(this._prefs) {
    _load();
  }

  final SharedPreferences _prefs;

  int darkMode = 0; // 0 跟随系统 / 1 浅色 / 2 深色
  int accentColor = 0; // 0 跟随壁纸 Monet / ARGB / -1 Jeb_
  UiStyle uiStyle = UiStyle.prism;
  bool pureBlack = false;
  M3ContrastLevel contrastLevel = M3ContrastLevel.standard;
  bool v2WelcomeShown = false;
  /// 本次更新后的软件交流群提示是否已经展示过（只弹一次）。
  bool communityGroupPromptSeen = false;
  bool predictiveBack = true;
  bool blurEffects = true;
  ColorStyle colorStyle = ColorStyle.soft;
  ColorStyle m3ColorStyle = ColorStyle.expressive;
  M3GlassMode m3GlassMode = M3GlassMode.subtle;
  double m3GlassOpacity = M3GlassConfig.defaultOpacity;
  double m3GlassBlur = M3GlassConfig.defaultBlurScale;
  M3DockLayout m3DockLayout = M3DockLayout.fixed;
  LiquidGlassLevel liquidGlass = LiquidGlassLevel.standard;

  M3GlassConfig get m3GlassConfig => M3GlassConfig(
    mode: m3GlassMode,
    opacity: m3GlassOpacity,
    blurScale: m3GlassBlur,
  );
  bool topBarGlassEdge = false;
  DockLayout dockLayout = DockLayout.floating;
  double cornerScale = 1.0;
  bool reduceMotion = false;
  bool autoHideBars = true;
  bool autoHideBottomBar = true;
  bool keepTopBar = false;
  List<int> accentPalette = const [];
  DockGlassPreset dockGlassStyle = DockGlassPreset.prism;
  double dockFrostAmount = defaultDockFrostAmount;
  double dockRefractionAmount = defaultDockRefractionAmount;
  double fontScale = 1.0;
  int fontWeightDelta = 0;

  /// 自定义背景图：图片路径只记本机私有目录，不上传、不跟账号同步。
  String backgroundImagePath = '';
  int backgroundBlur = defaultBackgroundBlur;
  bool backgroundMonet = false;

  /// 从背景图取到的种子色（ARGB）；0 表示还没取色 / 已清空。
  int backgroundSeed = 0;

  /// 这一次背景图取色是否已经失败（只影响界面提示，不落盘）。
  bool backgroundSeedFailed = false;

  /// 个人页头图：按 uid / token 记本机自定义头图路径，不写回知乎。
  Map<String, String> profileCovers = {};

  /// 屏幕形态：跟随屏幕 / 总是平板 / 总是手机。
  TabletLayout tabletLayout = TabletLayout.auto;

  /// 通知中心：哪几类要拉、要不要弹横幅、要不要发系统通知、多久检查一次。
  bool notifyComments = true;
  bool notifyLikes = true;
  bool notifyFollows = true;
  bool notifyMessages = true;
  bool notifyFavorites = false;
  bool notifyBanner = true;
  bool notifySystem = true;
  NotifyInterval notifyInterval = NotifyInterval.fifteen;

  /// 分类排版微调（标题 / 答主名 / 正文 / 评论 / 楼中楼），与 [fontScale] 相乘生效。
  Map<FontCategory, FontTuning> fontTuning = defaultFontTuning;
  double lineHeight = 1.65;
  double blockSpacing = 12.0;

  RecommendMode recommendMode = RecommendMode.android;
  bool guestRecommend = false; // 游客推荐（防信息茧房）
  bool hidePaidContent = true; // 屏蔽盐选付费内容
  bool enableQualityFilter = true;
  bool reverseBlock = false;
  int minVoteupCount = 0;
  bool skipReadAnswers = true;

  bool immersiveReading = false;
  AnswerBodyStyle answerBodyStyle = AnswerBodyStyle.card;
  CommentStyle commentStyle = CommentStyle.card;
  /// 楼中楼是否使用 Reddit 多轨线程式排布（独立于卡片 / 融合，默认开启）。
  bool commentThreaded = true;
  DoubleTapAction doubleTapAction = DoubleTapAction.voteUp;
  bool quickSwitchAccount = true;
  bool profileTabAvatar = true;
  AnswerDockLayout answerDockLayout = AnswerDockLayout.compact;
  List<BifuNavItem> navBarItems = defaultNavBarItems;
  String feedAnchor = '';

  /// 视频播放倍速（记忆上一次选择，与 hobo 播放器一致）。
  double videoSpeed = 1.0;

  /// 可选剪贴板知乎链接检测（默认关闭，尊重隐私）。
  bool clipboardLinkDetect = false;

  /// 图片省流 / 无图模式。
  ImageLoadMode imageLoadMode = ImageLoadMode.always;

  /// 下拉刷新时保留旧帖并插入「上次看到这里」分隔条。
  bool feedKeepOldOnRefresh = true;

  /// 评论默认排序：`score`（默认）或 `ts`（最新时间）。
  String commentSortDefault = 'score';

  /// 无痕阅读：不写入本地与云端浏览历史。
  bool incognitoReading = false;

  /// 启动时自动检测 GitHub Releases 新版本（首页弹窗提醒）。
  bool autoCheckUpdate = true;
  String skippedUpdate = '';
  int updateCheckedAt = 0;
  String updateEtag = '';
  String updateCache = '';

  // 旧版本可能在同一键名下存过别的类型（例如升级前遗留的 bool/string）。
  // SharedPreferences 的 getX 遇到类型不符会抛 TypeError，而这里在 runApp 之前跑，
  // 抛出去就是「卡在启动页」。统一按默认值兜底，坏键不再挡住启动。
  bool _readBool(String key, bool fallback) {
    try {
      return _prefs.getBool(key) ?? fallback;
    } on Object {
      return fallback;
    }
  }

  int _readInt(String key, int fallback) {
    try {
      return _prefs.getInt(key) ?? fallback;
    } on Object {
      return fallback;
    }
  }

  int? _readIntOrNull(String key) {
    try {
      return _prefs.getInt(key);
    } on Object {
      return null;
    }
  }

  double _readDouble(String key, double fallback) {
    try {
      return _prefs.getDouble(key) ?? fallback;
    } on Object {
      return fallback;
    }
  }

  double? _readDoubleOrNull(String key) {
    try {
      return _prefs.getDouble(key);
    } on Object {
      return null;
    }
  }

  String _readString(String key, String fallback) {
    try {
      return _prefs.getString(key) ?? fallback;
    } on Object {
      return fallback;
    }
  }

  String? _readStringOrNull(String key) {
    try {
      return _prefs.getString(key);
    } on Object {
      return null;
    }
  }

  List<String>? _readStringList(String key) {
    try {
      return _prefs.getStringList(key);
    } on Object {
      return null;
    }
  }

  void _load() {
    darkMode = _readInt('dark_mode', 0);
    accentColor = _readInt('accent_color', 0);
    uiStyle = UiStyle.fromIndex(_readIntOrNull('ui_style'));
    pureBlack = _readBool('pure_black', false);
    contrastLevel = M3ContrastLevel.fromIndex(_readIntOrNull('contrast_level'));
    v2WelcomeShown = _readBool('v2_welcome_shown', false);
    communityGroupPromptSeen = _readBool(
      'community_group_prompt_seen',
      false,
    );
    predictiveBack = _readBool('predictive_back', true);
    blurEffects = _readBool('blur_effects', true);
    final styleIdx = _readIntOrNull('color_style');
    if (styleIdx != null) {
      colorStyle =
          ColorStyle.values[styleIdx.clamp(0, ColorStyle.values.length - 1)];
    } else if (_readBool('monet_cards', false)) {
      // 旧版只有「卡片跟随壁纸取色」一个开关，读到 true 迁移成 tinted。
      colorStyle = ColorStyle.tinted;
    } else {
      colorStyle = ColorStyle.soft;
    }
    final m3StyleIdx = _readIntOrNull('m3_color_style');
    m3ColorStyle = m3StyleIdx == null
        ? ColorStyle.expressive
        : ColorStyle.values[m3StyleIdx.clamp(0, ColorStyle.values.length - 1)];
    m3GlassMode = M3GlassMode.fromIndex(_readIntOrNull('m3_glass_mode'));
    m3GlassOpacity = normalizeM3GlassOpacity(
      _readDouble('m3_glass_opacity', M3GlassConfig.defaultOpacity),
    );
    m3GlassBlur = normalizeM3GlassBlur(
      _readDouble('m3_glass_blur', M3GlassConfig.defaultBlurScale),
    );
    m3DockLayout = M3DockLayout.fromIndex(_readIntOrNull('m3_dock_layout'));
    final glassIdx = _readIntOrNull('liquid_glass');
    liquidGlass = glassIdx == null
        ? LiquidGlassLevel.standard
        : LiquidGlassLevel.values[glassIdx.clamp(
            0,
            LiquidGlassLevel.values.length - 1,
          )];
    topBarGlassEdge = _readBool('top_bar_glass_edge', false);
    final dockLayoutIdx = _readIntOrNull('dock_layout');
    dockLayout =
        dockLayoutIdx == null ||
            dockLayoutIdx < 0 ||
            dockLayoutIdx >= DockLayout.values.length
        ? DockLayout.floating
        : DockLayout.values[dockLayoutIdx];
    cornerScale = _readDouble(
      'corner_scale',
      1.0,
    ).clamp(AppCorners.minScale, AppCorners.maxScale);
    reduceMotion = _readBool('reduce_motion', false);
    autoHideBars = _readBool('auto_hide_bars', true);
    autoHideBottomBar = _readBool('auto_hide_bottom_bar', true);
    keepTopBar = _readBool('keep_top_bar', false);
    final storedPalette = _readStringList('accent_palette');
    accentPalette = storedPalette == null
        ? const []
        : normalizeAccentPalette(storedPalette.map(int.tryParse).nonNulls);
    backgroundImagePath = _readString('background_image_path', '');
    backgroundBlur = normalizeBackgroundBlur(
      _readInt('background_blur', defaultBackgroundBlur),
    );
    backgroundMonet = _readBool('background_monet', false);
    backgroundSeed = _readInt('background_seed', 0);
    final rawCovers = _readStringOrNull('profile_covers');
    if (rawCovers != null && rawCovers.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawCovers);
        if (decoded is Map) {
          profileCovers = {
            for (final entry in decoded.entries)
              if (entry.key.toString().isNotEmpty &&
                  entry.value.toString().trim().isNotEmpty)
                entry.key.toString(): entry.value.toString().trim(),
          };
        }
      } on Object {
        profileCovers = {};
      }
    }
    final dockIdx = _readInt('dock_glass_style', DockGlassPreset.prism.index);
    dockGlassStyle = DockGlassPreset
        .values[dockIdx.clamp(0, DockGlassPreset.values.length - 1)];
    dockFrostAmount = normalizeDockGlassAmount(
      _readDouble('dock_frost_amount', defaultDockFrostAmount),
    );
    dockRefractionAmount = normalizeDockGlassAmount(
      _readDouble('dock_refraction_amount', defaultDockRefractionAmount),
    );
    fontScale = normalizeFontScale(_readDouble('font_scale', 1.0));
    fontWeightDelta = normalizeFontWeightDelta(
      _readInt('font_weight_delta', 0),
    );
    fontTuning = decodeFontTuning(_readStringOrNull('font_tuning'));
    tabletLayout = TabletLayout.fromIndex(_readIntOrNull('tablet_layout'));
    notifyComments = _readBool('notify_comments', true);
    notifyLikes = _readBool('notify_likes', true);
    notifyFollows = _readBool('notify_follows', true);
    notifyMessages = _readBool('notify_messages', true);
    notifyFavorites = _readBool('notify_favorites', false);
    notifyBanner = _readBool('notify_banner', true);
    notifySystem = _readBool('notify_system', true);
    notifyInterval = NotifyInterval.fromMinutes(
      _readIntOrNull('notify_interval'),
    );
    lineHeight = _readDouble('line_height', 1.65).clamp(1.3, 2.2);
    blockSpacing = _readDouble('block_spacing', 12.0).clamp(4.0, 28.0);
    final recIdx = _readInt('recommend_mode', RecommendMode.android.index);
    recommendMode =
        RecommendMode.values[recIdx.clamp(0, RecommendMode.values.length - 1)];
    guestRecommend = _readBool('guest_recommend', false);
    hidePaidContent = _readBool('hide_paid_content', true);
    enableQualityFilter = _readBool('enable_quality_filter', true);
    reverseBlock = _readBool('reverse_block', false);
    minVoteupCount = _readInt('min_voteup_count', 0);
    skipReadAnswers = _readBool('skip_read_answers', true);
    immersiveReading = _readBool('immersive_reading', false);
    answerBodyStyle = AnswerBodyStyle.fromKey(
      _readStringOrNull('answer_body_style'),
    );
    commentStyle = CommentStyle.fromKey(_readStringOrNull('comment_style'));
    commentThreaded = _readBool('comment_threaded', true);
    final dtIdx = _readInt('double_tap_action', 1);
    doubleTapAction = DoubleTapAction
        .values[dtIdx.clamp(0, DoubleTapAction.values.length - 1)];
    quickSwitchAccount = _readBool('quick_switch_account', true);
    profileTabAvatar = _readBool('profile_tab_avatar', true);
    answerDockLayout = AnswerDockLayout.fromKey(
      _readStringOrNull('answer_dock_layout'),
    );
    navBarItems = decodeNavBarItems(_readStringList('nav_bar_items'));
    feedAnchor = _readString('feed_anchor', '');
    videoSpeed = (_readDoubleOrNull('video_speed') ?? 1.0).clamp(0.5, 3.0);
    clipboardLinkDetect = _readBool('clipboard_link_detect', false);
    imageLoadMode = ImageLoadMode.fromKey(_readStringOrNull('image_load_mode'));
    feedKeepOldOnRefresh = _readBool('feed_keep_old_on_refresh', true);
    commentSortDefault = _readString('comment_sort_default', 'score');
    incognitoReading = _readBool('incognito_reading', false);
    autoCheckUpdate = _readBool('auto_check_update', true);
    skippedUpdate = _readString('skipped_update', '');
    updateCheckedAt = _readInt('update_checked_at', 0);
    updateEtag = _readString('update_etag', '');
    updateCache = _readString('update_cache', '');
  }

  /// 回答正文是否处于无卡片平铺模式。
  bool get flatAnswerBody => answerBodyStyle == AnswerBodyStyle.flat;

  /// 当前是否处于 Material 3 Expressive 风格。
  bool get isM3 => uiStyle == UiStyle.material3;

  /// 当前激活风格对应的配色方案（Prism 与 M3 各自独立存档，切换互不串味）。
  ColorStyle get activeColorStyle => isM3 ? m3ColorStyle : colorStyle;

  /// 卡片背景是否也跟随壁纸取色（旧开关，等价于 tinted 风格）。
  bool get monetCards => colorStyle == ColorStyle.tinted;

  /// 某个用户在本机自定义的个人页头图路径；没设置过是空串。
  String profileCoverFor(String uid) =>
      uid.isEmpty ? '' : (profileCovers[uid] ?? '');

  /// 顶栏是否随滚动隐藏（「顶栏不隐藏」优先于自动隐藏）。
  bool get topBarHidesOnScroll => autoHideBars && !keepTopBar;

  /// 底栏是否随滚动隐藏；手机底栏与顶栏各自独立。
  bool get bottomBarHidesOnScroll => autoHideBottomBar;

  bool get chromeHidesOnScroll => topBarHidesOnScroll || bottomBarHidesOnScroll;

  /// 液态玻璃最终档位：模糊总开关关掉时整体退回实色。
  LiquidGlassQuality? get liquidGlassQuality => switch (liquidGlass) {
    LiquidGlassLevel.off => null,
    LiquidGlassLevel.standard =>
      blurEffects ? LiquidGlassQuality.standard : null,
    LiquidGlassLevel.ultra => blurEffects ? LiquidGlassQuality.ultra : null,
  };

  bool get glassEnabled => blurEffects && liquidGlass != LiquidGlassLevel.off;

  NavigationDockStyle get navigationDockStyle => switch (dockLayout) {
    DockLayout.floating => NavigationDockStyle.floating,
    DockLayout.fixed => NavigationDockStyle.fixed,
  };

  Future<void> setVideoSpeed(double value) async {
    videoSpeed = value.clamp(0.5, 3.0);
    await _prefs.setDouble('video_speed', videoSpeed);
    notifyListeners();
  }

  Future<void> setDarkMode(int value) async {
    darkMode = value;
    await _prefs.setInt('dark_mode', value);
    notifyListeners();
  }

  void applyDarkMode(int value) {
    final next = value.clamp(0, 2);
    if (darkMode == next) return;
    darkMode = next;
    _prefs.setInt('dark_mode', next);
    notifyListeners();
  }

  Future<void> setAccentColor(int value) async {
    accentColor = value;
    await _prefs.setInt('accent_color', value);
    notifyListeners();
  }

  void applyAccentColor(int value) {
    if (accentColor == value) return;
    accentColor = value;
    _prefs.setInt('accent_color', value);
    notifyListeners();
  }

  void applyUiStyle(UiStyle value) {
    if (uiStyle == value) return;
    uiStyle = value;
    _prefs.setInt('ui_style', value.index);
    notifyListeners();
  }

  Future<void> setUiStyle(UiStyle value) async {
    if (uiStyle == value) return;
    uiStyle = value;
    notifyListeners();
    await _prefs.setInt('ui_style', value.index);
  }

  void applyM3ColorStyle(ColorStyle value) {
    if (m3ColorStyle == value) return;
    m3ColorStyle = value;
    _prefs.setInt('m3_color_style', value.index);
    notifyListeners();
  }

  void applyM3GlassMode(M3GlassMode value) {
    if (m3GlassMode == value) return;
    m3GlassMode = value;
    _prefs.setInt('m3_glass_mode', value.indexValue);
    notifyListeners();
  }

  void applyM3GlassOpacity(double value) {
    final next = normalizeM3GlassOpacity(value);
    if ((m3GlassOpacity - next).abs() < 0.001) return;
    m3GlassOpacity = next;
    _prefs.setDouble('m3_glass_opacity', next);
    notifyListeners();
  }

  void applyM3GlassBlur(double value) {
    final next = normalizeM3GlassBlur(value);
    if ((m3GlassBlur - next).abs() < 0.001) return;
    m3GlassBlur = next;
    _prefs.setDouble('m3_glass_blur', next);
    notifyListeners();
  }

  void applyM3GlassPreset(M3GlassPreset preset) {
    final changed =
        m3GlassMode != preset.mode ||
        (m3GlassOpacity - preset.opacity).abs() >= 0.001 ||
        (m3GlassBlur - preset.blurScale).abs() >= 0.001;
    if (!changed) return;
    m3GlassMode = preset.mode;
    m3GlassOpacity = preset.opacity;
    m3GlassBlur = preset.blurScale;
    _prefs.setInt('m3_glass_mode', preset.mode.indexValue);
    _prefs.setDouble('m3_glass_opacity', preset.opacity);
    _prefs.setDouble('m3_glass_blur', preset.blurScale);
    notifyListeners();
  }

  void applyM3DockLayout(M3DockLayout value) {
    if (m3DockLayout == value) return;
    m3DockLayout = value;
    _prefs.setInt('m3_dock_layout', value.indexValue);
    notifyListeners();
  }

  void applyActiveColorStyle(ColorStyle value) {
    if (isM3) {
      applyM3ColorStyle(value);
    } else {
      applyColorStyle(value);
    }
  }

  void applyPureBlack(bool value) {
    if (pureBlack == value) return;
    pureBlack = value;
    _prefs.setBool('pure_black', value);
    notifyListeners();
  }

  void applyContrastLevel(M3ContrastLevel value) {
    if (contrastLevel == value) return;
    contrastLevel = value;
    _prefs.setInt('contrast_level', value.index);
    notifyListeners();
  }

  void applyV2WelcomeShown(bool value) {
    if (v2WelcomeShown == value) return;
    v2WelcomeShown = value;
    _prefs.setBool('v2_welcome_shown', value);
    notifyListeners();
  }

  void applyCommunityGroupPromptSeen(bool value) {
    if (communityGroupPromptSeen == value) return;
    communityGroupPromptSeen = value;
    _prefs.setBool('community_group_prompt_seen', value);
    notifyListeners();
  }

  void applyPredictiveBack(bool value) {
    if (predictiveBack == value) return;
    predictiveBack = value;
    _prefs.setBool('predictive_back', value);
    notifyListeners();
  }

  Future<void> setMonetCards(bool value) async {
    await setColorStyle(value ? ColorStyle.tinted : ColorStyle.soft);
  }

  Future<void> setColorStyle(ColorStyle value) async {
    if (colorStyle == value) return;
    colorStyle = value;
    notifyListeners();
    await _prefs.setInt('color_style', value.index);
  }

  void applyColorStyle(ColorStyle value) {
    if (colorStyle == value) return;
    colorStyle = value;
    _prefs.setInt('color_style', value.index);
    notifyListeners();
  }

  void applyLiquidGlass(LiquidGlassLevel value) {
    if (liquidGlass == value) return;
    liquidGlass = value;
    _prefs.setInt('liquid_glass', value.index);
    notifyListeners();
  }

  void applyTopBarGlassEdge(bool value) {
    if (topBarGlassEdge == value) return;
    topBarGlassEdge = value;
    _prefs.setBool('top_bar_glass_edge', value);
    notifyListeners();
  }

  void applyDockLayout(DockLayout value) {
    if (dockLayout == value) return;
    dockLayout = value;
    _prefs.setInt('dock_layout', value.index);
    notifyListeners();
  }

  void applyCornerScale(double value) {
    final next =
        (value.clamp(AppCorners.minScale, AppCorners.maxScale) * 100).round() /
        100;
    if ((cornerScale - next).abs() < 0.001) return;
    cornerScale = next;
    _prefs.setDouble('corner_scale', next);
    notifyListeners();
  }

  void applyReduceMotion(bool value) {
    if (reduceMotion == value) return;
    reduceMotion = value;
    _prefs.setBool('reduce_motion', value);
    notifyListeners();
  }

  void applyAutoHideBars(bool value) {
    if (autoHideBars == value) return;
    autoHideBars = value;
    _prefs.setBool('auto_hide_bars', value);
    notifyListeners();
  }

  void applyAutoHideBottomBar(bool value) {
    if (autoHideBottomBar == value) return;
    autoHideBottomBar = value;
    _prefs.setBool('auto_hide_bottom_bar', value);
    notifyListeners();
  }

  void applyKeepTopBar(bool value) {
    if (keepTopBar == value) return;
    keepTopBar = value;
    _prefs.setBool('keep_top_bar', value);
    notifyListeners();
  }

  /// 设定 / 清除背景图路径；换图时旧图的取色种子一并作废。
  void applyBackgroundImage(String path) {
    final next = path.trim();
    if (backgroundImagePath == next) return;
    backgroundImagePath = next;
    backgroundSeed = 0;
    backgroundSeedFailed = false;
    _prefs
      ..setString('background_image_path', next)
      ..setInt('background_seed', 0);
    notifyListeners();
  }

  void applyBackgroundBlur(int value) {
    final next = normalizeBackgroundBlur(value);
    if (backgroundBlur == next) return;
    backgroundBlur = next;
    _prefs.setInt('background_blur', next);
    notifyListeners();
  }

  void applyBackgroundMonet(bool value) {
    if (backgroundMonet == value) return;
    backgroundMonet = value;
    backgroundSeedFailed = false;
    _prefs.setBool('background_monet', value);
    notifyListeners();
  }

  /// 写入从背景图取到的种子色；传 0 清空。
  void applyBackgroundSeed(int argb) {
    final next = argb == 0 ? 0 : (argb | 0xFF000000);
    if (backgroundSeed == next && !backgroundSeedFailed) return;
    backgroundSeed = next;
    backgroundSeedFailed = false;
    _prefs.setInt('background_seed', next);
    notifyListeners();
  }

  /// 取色没有结果（图片损坏等）：界面给一句提示，不反复重试。
  void markBackgroundSeedFailed() {
    if (backgroundSeedFailed) return;
    backgroundSeedFailed = true;
    notifyListeners();
  }

  /// 设定某个 uid 的个人页头图（仅本机）；传空串等于清除。
  void applyProfileCover(String uid, String path) {
    if (uid.isEmpty) return;
    final next = path.trim();
    if (next.isEmpty) {
      clearProfileCover(uid);
      return;
    }
    if (profileCovers[uid] == next) return;
    profileCovers = {...profileCovers, uid: next};
    _prefs.setString('profile_covers', jsonEncode(profileCovers));
    notifyListeners();
  }

  void clearProfileCover(String uid) {
    if (uid.isEmpty || !profileCovers.containsKey(uid)) return;
    profileCovers = {...profileCovers}..remove(uid);
    if (profileCovers.isEmpty) {
      _prefs.remove('profile_covers');
    } else {
      _prefs.setString('profile_covers', jsonEncode(profileCovers));
    }
    notifyListeners();
  }

  void applyAccentPalette(List<int> colors) {
    final next = normalizeAccentPalette(colors);
    if (listEquals(next, accentPalette)) return;
    accentPalette = next;
    _prefs.setStringList('accent_palette', [
      for (final color in next) '$color',
    ]);
    notifyListeners();
  }

  void addAccentPaletteColor(int argb) {
    if (argb <= 0) return;
    final argb32 = argb | 0xFF000000;
    if (accentPalette.contains(argb32)) return;
    applyAccentPalette([argb32, ...accentPalette]);
  }

  void removeAccentPaletteColor(int argb) {
    final argb32 = argb | 0xFF000000;
    if (!accentPalette.contains(argb32)) return;
    applyAccentPalette([
      for (final color in accentPalette)
        if (color != argb32) color,
    ]);
  }

  void clearAccentPalette() => applyAccentPalette(const []);

  Future<void> setBlurEffects(bool value) async {
    blurEffects = value;
    await _prefs.setBool('blur_effects', value);
    notifyListeners();
  }

  NavigationDockGlassStyle get navigationDockGlassStyle =>
      dockGlassStyle == DockGlassPreset.crystal
      ? NavigationDockGlassStyle.crystal(
          frost: dockFrostAmount,
          refraction: dockRefractionAmount,
        )
      : const NavigationDockGlassStyle.prism();

  void applyDockGlassStyle(DockGlassPreset value) {
    if (dockGlassStyle == value) return;
    dockGlassStyle = value;
    _prefs.setInt('dock_glass_style', value.index);
    notifyListeners();
  }

  void applyDockFrostAmount(double value) {
    final normalized = normalizeDockGlassAmount(value);
    if ((normalized - dockFrostAmount).abs() < 0.001) return;
    dockFrostAmount = normalized;
    _prefs.setDouble('dock_frost_amount', normalized);
    notifyListeners();
  }

  void applyDockRefractionAmount(double value) {
    final normalized = normalizeDockGlassAmount(value);
    if ((normalized - dockRefractionAmount).abs() < 0.001) return;
    dockRefractionAmount = normalized;
    _prefs.setDouble('dock_refraction_amount', normalized);
    notifyListeners();
  }

  Future<void> setAnswerDockLayout(AnswerDockLayout value) async {
    if (answerDockLayout == value) return;
    answerDockLayout = value;
    notifyListeners();
    await _prefs.setString('answer_dock_layout', value.key);
  }

  void applyNavBarItems(List<BifuNavItem> items) {
    final normalized = normalizeNavBarItems(items);
    if (listEquals(normalized, navBarItems)) return;
    navBarItems = normalized;
    _prefs.setStringList('nav_bar_items', [for (final i in normalized) i.key]);
    notifyListeners();
  }

  void resetNavBarItems() => applyNavBarItems(defaultNavBarItems);

  void resetDockGlass() {
    if (dockGlassStyle == DockGlassPreset.prism &&
        (dockFrostAmount - defaultDockFrostAmount).abs() < 0.001 &&
        (dockRefractionAmount - defaultDockRefractionAmount).abs() < 0.001) {
      return;
    }
    dockGlassStyle = DockGlassPreset.prism;
    dockFrostAmount = defaultDockFrostAmount;
    dockRefractionAmount = defaultDockRefractionAmount;
    _prefs
      ..setInt('dock_glass_style', dockGlassStyle.index)
      ..setDouble('dock_frost_amount', dockFrostAmount)
      ..setDouble('dock_refraction_amount', dockRefractionAmount);
    notifyListeners();
  }

  void applyFontScale(double value) {
    final normalized = normalizeFontScale(value);
    if ((normalized - fontScale).abs() < 0.001) return;
    fontScale = normalized;
    _prefs.setDouble('font_scale', normalized);
    notifyListeners();
  }

  Future<void> setFontScale(double value) async {
    final normalized = normalizeFontScale(value);
    if ((normalized - fontScale).abs() < 0.001) return;
    fontScale = normalized;
    notifyListeners();
    await _prefs.setDouble('font_scale', normalized);
  }

  void applyFontWeightDelta(int value) {
    final normalized = normalizeFontWeightDelta(value);
    if (normalized == fontWeightDelta) return;
    fontWeightDelta = normalized;
    _prefs.setInt('font_weight_delta', normalized);
    notifyListeners();
  }

  Future<void> setFontWeightDelta(int value) async {
    final normalized = normalizeFontWeightDelta(value);
    if (normalized == fontWeightDelta) return;
    fontWeightDelta = normalized;
    notifyListeners();
    await _prefs.setInt('font_weight_delta', normalized);
  }

  FontTuning tuningOf(FontCategory category) =>
      fontTuning[category] ?? const FontTuning();

  /// 钉住屏幕形态：换的只是骨架（侧栏 / 内容列 / 双栏），不动弹窗口径。
  Future<void> applyTabletLayout(TabletLayout value) async {
    if (tabletLayout == value) return;
    tabletLayout = value;
    notifyListeners();
    await _prefs.setInt('tablet_layout', value.index);
  }

  Future<void> setNotifyComments(bool value) async {
    if (notifyComments == value) return;
    notifyComments = value;
    notifyListeners();
    await _prefs.setBool('notify_comments', value);
  }

  Future<void> setNotifyLikes(bool value) async {
    if (notifyLikes == value) return;
    notifyLikes = value;
    notifyListeners();
    await _prefs.setBool('notify_likes', value);
  }

  Future<void> setNotifyFollows(bool value) async {
    if (notifyFollows == value) return;
    notifyFollows = value;
    notifyListeners();
    await _prefs.setBool('notify_follows', value);
  }

  Future<void> setNotifyMessages(bool value) async {
    if (notifyMessages == value) return;
    notifyMessages = value;
    notifyListeners();
    await _prefs.setBool('notify_messages', value);
  }

  Future<void> setNotifyFavorites(bool value) async {
    if (notifyFavorites == value) return;
    notifyFavorites = value;
    notifyListeners();
    await _prefs.setBool('notify_favorites', value);
  }

  Future<void> setNotifyBanner(bool value) async {
    if (notifyBanner == value) return;
    notifyBanner = value;
    notifyListeners();
    await _prefs.setBool('notify_banner', value);
  }

  Future<void> setNotifySystem(bool value) async {
    if (notifySystem == value) return;
    notifySystem = value;
    notifyListeners();
    await _prefs.setBool('notify_system', value);
  }

  Future<void> setNotifyInterval(NotifyInterval value) async {
    if (notifyInterval == value) return;
    notifyInterval = value;
    notifyListeners();
    await _prefs.setInt('notify_interval', value.minutes);
  }

  Future<void> setFontTuning(FontCategory category, FontTuning tuning) async {
    if (tuningOf(category) == tuning) return;
    fontTuning = normalizeFontTuning({...fontTuning, category: tuning});
    notifyListeners();
    if (isDefaultFontTuning(fontTuning)) {
      await _prefs.remove('font_tuning');
    } else {
      await _prefs.setString('font_tuning', encodeFontTuning(fontTuning));
    }
  }

  Future<void> adjustFontTuning(
    FontCategory category, {
    int scaleSteps = 0,
    FontWeightChoice? weight,
  }) {
    final current = tuningOf(category);
    return setFontTuning(
      category,
      current.copyWith(
        scale: stepFontTuning(current.scale, scaleSteps),
        weight: weight ?? current.weight,
      ),
    );
  }

  Future<void> resetFontTuning() async {
    if (isDefaultFontTuning(fontTuning)) return;
    fontTuning = defaultFontTuning;
    notifyListeners();
    await _prefs.remove('font_tuning');
  }

  void resetTypography() {
    if ((fontScale - 1.0).abs() < 0.001 &&
        fontWeightDelta == 0 &&
        isDefaultFontTuning(fontTuning)) {
      return;
    }
    fontScale = 1.0;
    fontWeightDelta = 0;
    fontTuning = defaultFontTuning;
    _prefs
      ..setDouble('font_scale', 1.0)
      ..setInt('font_weight_delta', 0)
      ..remove('font_tuning');
    notifyListeners();
  }

  Future<void> setLineHeight(double value) async {
    lineHeight = value.clamp(1.3, 2.2);
    await _prefs.setDouble('line_height', lineHeight);
    notifyListeners();
  }

  Future<void> setBlockSpacing(double value) async {
    blockSpacing = value.clamp(4.0, 28.0);
    await _prefs.setDouble('block_spacing', blockSpacing);
    notifyListeners();
  }

  Future<void> setRecommendMode(RecommendMode value) async {
    recommendMode = value;
    await _prefs.setInt('recommend_mode', value.index);
    notifyListeners();
  }

  Future<void> setGuestRecommend(bool value) async {
    guestRecommend = value;
    await _prefs.setBool('guest_recommend', value);
    notifyListeners();
  }

  Future<void> setHidePaidContent(bool value) async {
    hidePaidContent = value;
    await _prefs.setBool('hide_paid_content', value);
    notifyListeners();
  }

  Future<void> setEnableQualityFilter(bool value) async {
    enableQualityFilter = value;
    await _prefs.setBool('enable_quality_filter', value);
    notifyListeners();
  }

  Future<void> setReverseBlock(bool value) async {
    reverseBlock = value;
    await _prefs.setBool('reverse_block', value);
    notifyListeners();
  }

  Future<void> setMinVoteupCount(int value) async {
    minVoteupCount = value.clamp(0, 10000);
    await _prefs.setInt('min_voteup_count', minVoteupCount);
    notifyListeners();
  }

  Future<void> setSkipReadAnswers(bool value) async {
    skipReadAnswers = value;
    await _prefs.setBool('skip_read_answers', value);
    notifyListeners();
  }

  Future<void> setImmersiveReading(bool value) async {
    immersiveReading = value;
    await _prefs.setBool('immersive_reading', value);
    notifyListeners();
  }

  Future<void> setAnswerBodyStyle(AnswerBodyStyle value) async {
    if (answerBodyStyle == value) return;
    answerBodyStyle = value;
    notifyListeners();
    await _prefs.setString('answer_body_style', value.key);
  }

  Future<void> setDoubleTapAction(DoubleTapAction value) async {
    doubleTapAction = value;
    await _prefs.setInt('double_tap_action', value.index);
    notifyListeners();
  }

  Future<void> setCommentStyle(CommentStyle value) async {
    if (commentStyle == value) return;
    commentStyle = value;
    notifyListeners();
    await _prefs.setString('comment_style', value.key);
  }

  Future<void> setCommentThreaded(bool value) async {
    if (commentThreaded == value) return;
    commentThreaded = value;
    notifyListeners();
    await _prefs.setBool('comment_threaded', value);
  }

  Future<void> setQuickSwitchAccount(bool value) async {
    quickSwitchAccount = value;
    await _prefs.setBool('quick_switch_account', value);
    notifyListeners();
  }

  Future<void> setProfileTabAvatar(bool value) async {
    profileTabAvatar = value;
    await _prefs.setBool('profile_tab_avatar', value);
    notifyListeners();
  }

  Future<void> setFeedAnchor(String value) async {
    feedAnchor = value;
    await _prefs.setString('feed_anchor', value);
  }

  void applyAutoCheckUpdate(bool value) {
    if (autoCheckUpdate == value) return;
    autoCheckUpdate = value;
    _prefs.setBool('auto_check_update', value);
    notifyListeners();
  }

  void applySkippedUpdate(String version) {
    final normalized = version.trim();
    if (skippedUpdate == normalized) return;
    skippedUpdate = normalized;
    _prefs.setString('skipped_update', normalized);
    notifyListeners();
  }

  void applyUpdateCheckedAt(int millis) {
    updateCheckedAt = millis;
    _prefs.setInt('update_checked_at', millis);
  }

  void applyUpdateCache(String etag, String body) {
    updateEtag = etag;
    updateCache = body;
    _prefs
      ..setString('update_etag', etag)
      ..setString('update_cache', body);
  }

  Future<void> setClipboardLinkDetect(bool value) async {
    if (clipboardLinkDetect == value) return;
    clipboardLinkDetect = value;
    notifyListeners();
    await _prefs.setBool('clipboard_link_detect', value);
  }

  Future<void> setImageLoadMode(ImageLoadMode mode) async {
    if (imageLoadMode == mode) return;
    imageLoadMode = mode;
    notifyListeners();
    await _prefs.setString('image_load_mode', mode.key);
  }

  Future<void> setFeedKeepOldOnRefresh(bool value) async {
    if (feedKeepOldOnRefresh == value) return;
    feedKeepOldOnRefresh = value;
    notifyListeners();
    await _prefs.setBool('feed_keep_old_on_refresh', value);
  }

  Future<void> setCommentSortDefault(String sort) async {
    final normalized = sort == 'ts' ? 'ts' : 'score';
    if (commentSortDefault == normalized) return;
    commentSortDefault = normalized;
    notifyListeners();
    await _prefs.setString('comment_sort_default', normalized);
  }

  Future<void> setIncognitoReading(bool value) async {
    if (incognitoReading == value) return;
    incognitoReading = value;
    notifyListeners();
    await _prefs.setBool('incognito_reading', value);
  }

  static bool _isSensitivePrefKey(String key) {
    final k = key.toLowerCase();
    return k.contains('cookie') ||
        k.contains('token') ||
        k.contains('secret') ||
        k.contains('account') ||
        k.contains('session') ||
        k.contains('credential') ||
        k.contains('password');
  }

  /// 导出非敏感偏好设置为可序列化 Map（显式排除账号、Cookie、Token 等）。
  Map<String, Object?> exportPrefsMap() {
    final out = <String, Object?>{};
    for (final key in _prefs.getKeys()) {
      if (_isSensitivePrefKey(key)) continue;
      if (key == 'update_cache' || key == 'update_etag') continue;
      // 一次性提示的已读标记跟随本机，不随备份恢复到别的设备 / 旧备份。
      if (key == 'community_group_prompt_seen') continue;
      final value = _prefs.get(key);
      if (value is bool || value is int || value is double || value is String) {
        out[key] = value;
      } else if (value is List<String>) {
        out[key] = List<String>.from(value);
      }
    }
    return out;
  }

  /// 从备份 Map 批量导入偏好设置并立即刷新内存状态（跳过敏感键）。
  Future<int> importPrefsMap(Map<String, Object?> raw) async {
    var count = 0;
    for (final entry in raw.entries) {
      final key = entry.key;
      if (_isSensitivePrefKey(key)) continue;
      if (key == 'community_group_prompt_seen') continue;
      final value = entry.value;
      if (value is bool) {
        await _prefs.setBool(key, value);
        count++;
      } else if (value is int) {
        await _prefs.setInt(key, value);
        count++;
      } else if (value is double) {
        await _prefs.setDouble(key, value);
        count++;
      } else if (value is String) {
        await _prefs.setString(key, value);
        count++;
      } else if (value is List) {
        final strings = value.map((e) => e.toString()).toList();
        await _prefs.setStringList(key, strings);
        count++;
      }
    }
    _load();
    notifyListeners();
    return count;
  }
}
