import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 特殊强调色值：跟随系统色相缓慢循环（Jeb_）。
const int accentHueCycle = -1;

/// 推荐流模式：Web 签名 / Android 端 / 混合模式。
enum RecommendMode { web, android, mixed }

/// 双击回答区手势动作。
enum DoubleTapAction { none, voteUp, openComments }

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
  double fontScale = 1.0;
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
  DoubleTapAction doubleTapAction = DoubleTapAction.voteUp;
  bool quickSwitchAccount = true;
  bool profileTabAvatar = true;
  String feedAnchor = '';

  void _load() {
    darkMode = _prefs.getInt('dark_mode') ?? 0;
    accentColor = _prefs.getInt('accent_color') ?? 0;
    monetCards = _prefs.getBool('monet_cards') ?? false;
    blurEffects = _prefs.getBool('blur_effects') ?? true;
    fontScale = (_prefs.getDouble('font_scale') ?? 1.0).clamp(0.85, 1.3);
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
    final dtIdx = _prefs.getInt('double_tap_action') ?? 1;
    doubleTapAction = DoubleTapAction
        .values[dtIdx.clamp(0, DoubleTapAction.values.length - 1)];
    quickSwitchAccount = _prefs.getBool('quick_switch_account') ?? true;
    profileTabAvatar = _prefs.getBool('profile_tab_avatar') ?? true;
    feedAnchor = _prefs.getString('feed_anchor') ?? '';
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

  Future<void> setFontScale(double value) async {
    fontScale = value.clamp(0.85, 1.3);
    await _prefs.setDouble('font_scale', fontScale);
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
}
