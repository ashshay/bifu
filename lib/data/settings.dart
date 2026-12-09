import 'package:flutter/foundation.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'font_scale.dart';

/// 特殊强调色值：跟随系统色相缓慢循环（Jeb_）。
const int accentHueCycle = -1;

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
  required bool blurEffects,
  required DockGlassPreset style,
  required double frost,
  required double refraction,
}) {
  if (!blurEffects) return '已关闭（需先开启液态玻璃与模糊效果）';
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
  bool monetCards = false;
  bool blurEffects = true;
  DockGlassPreset dockGlassStyle = DockGlassPreset.prism;
  double dockFrostAmount = defaultDockFrostAmount;
  double dockRefractionAmount = defaultDockRefractionAmount;
  double fontScale = 1.0;
  int fontWeightDelta = 0;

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
  CommentStyle commentStyle = CommentStyle.card;
  DoubleTapAction doubleTapAction = DoubleTapAction.voteUp;
  bool quickSwitchAccount = true;
  bool profileTabAvatar = true;
  String feedAnchor = '';

  /// 视频播放倍速（记忆上一次选择，与 hobo 播放器一致）。
  double videoSpeed = 1.0;

  /// 启动时自动检测 GitHub Releases 新版本（首页弹窗提醒）。
  bool autoCheckUpdate = true;
  String skippedUpdate = '';
  int updateCheckedAt = 0;
  String updateEtag = '';
  String updateCache = '';

  void _load() {
    darkMode = _prefs.getInt('dark_mode') ?? 0;
    accentColor = _prefs.getInt('accent_color') ?? 0;
    monetCards = _prefs.getBool('monet_cards') ?? false;
    blurEffects = _prefs.getBool('blur_effects') ?? true;
    final dockIdx =
        _prefs.getInt('dock_glass_style') ?? DockGlassPreset.prism.index;
    dockGlassStyle = DockGlassPreset
        .values[dockIdx.clamp(0, DockGlassPreset.values.length - 1)];
    dockFrostAmount = normalizeDockGlassAmount(
      _prefs.getDouble('dock_frost_amount') ?? defaultDockFrostAmount,
    );
    dockRefractionAmount = normalizeDockGlassAmount(
      _prefs.getDouble('dock_refraction_amount') ?? defaultDockRefractionAmount,
    );
    fontScale = normalizeFontScale(_prefs.getDouble('font_scale') ?? 1.0);
    fontWeightDelta = normalizeFontWeightDelta(
      _prefs.getInt('font_weight_delta') ?? 0,
    );
    fontTuning = decodeFontTuning(_prefs.getString('font_tuning'));
    tabletLayout = TabletLayout.fromIndex(_prefs.getInt('tablet_layout'));
    notifyComments = _prefs.getBool('notify_comments') ?? true;
    notifyLikes = _prefs.getBool('notify_likes') ?? true;
    notifyFollows = _prefs.getBool('notify_follows') ?? true;
    notifyMessages = _prefs.getBool('notify_messages') ?? true;
    notifyFavorites = _prefs.getBool('notify_favorites') ?? false;
    notifyBanner = _prefs.getBool('notify_banner') ?? true;
    notifySystem = _prefs.getBool('notify_system') ?? true;
    notifyInterval = NotifyInterval.fromMinutes(
      _prefs.getInt('notify_interval'),
    );
    lineHeight = (_prefs.getDouble('line_height') ?? 1.65).clamp(1.3, 2.2);
    blockSpacing = (_prefs.getDouble('block_spacing') ?? 12.0).clamp(4.0, 28.0);
    final recIdx = _prefs.getInt('recommend_mode') ?? RecommendMode.android.index;
    recommendMode =
        RecommendMode.values[recIdx.clamp(0, RecommendMode.values.length - 1)];
    guestRecommend = _prefs.getBool('guest_recommend') ?? false;
    hidePaidContent = _prefs.getBool('hide_paid_content') ?? true;
    enableQualityFilter = _prefs.getBool('enable_quality_filter') ?? true;
    reverseBlock = _prefs.getBool('reverse_block') ?? false;
    minVoteupCount = _prefs.getInt('min_voteup_count') ?? 0;
    skipReadAnswers = _prefs.getBool('skip_read_answers') ?? true;
    immersiveReading = _prefs.getBool('immersive_reading') ?? false;
    commentStyle = CommentStyle.fromKey(_prefs.getString('comment_style'));
    final dtIdx = _prefs.getInt('double_tap_action') ?? 1;
    doubleTapAction = DoubleTapAction
        .values[dtIdx.clamp(0, DoubleTapAction.values.length - 1)];
    quickSwitchAccount = _prefs.getBool('quick_switch_account') ?? true;
    profileTabAvatar = _prefs.getBool('profile_tab_avatar') ?? true;
    feedAnchor = _prefs.getString('feed_anchor') ?? '';
    videoSpeed = (_prefs.getDouble('video_speed') ?? 1.0).clamp(0.5, 3.0);
    autoCheckUpdate = _prefs.getBool('auto_check_update') ?? true;
    skippedUpdate = _prefs.getString('skipped_update') ?? '';
    updateCheckedAt = _prefs.getInt('update_checked_at') ?? 0;
    updateEtag = _prefs.getString('update_etag') ?? '';
    updateCache = _prefs.getString('update_cache') ?? '';
  }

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

  Future<void> setAccentColor(int value) async {
    accentColor = value;
    await _prefs.setInt('accent_color', value);
    notifyListeners();
  }

  Future<void> setMonetCards(bool value) async {
    monetCards = value;
    await _prefs.setBool('monet_cards', value);
    notifyListeners();
  }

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
}
