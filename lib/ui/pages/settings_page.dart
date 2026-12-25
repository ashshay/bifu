import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/account_store.dart';
import '../../data/backup_service.dart';
import '../../data/custom_images.dart';
import '../../data/filter_engine.dart';
import '../../data/font_scale.dart';
import '../../data/image_disk_cache.dart';
import '../../data/local_db.dart';
import '../../data/models.dart';
import '../../data/native_channels.dart';
import '../../data/network_trace.dart';
import '../../data/notice_center.dart';
import '../../data/notice_notifier.dart';
import '../../data/repo.dart';
import '../../data/settings.dart';
import '../../data/update.dart';
import '../../data/update_controller.dart';
import '../../platform_support.dart';
import '../routes.dart';
import '../widgets/comment_tile.dart';
import '../widgets/common.dart';
import '../widgets/copy_dialog.dart';
import '../widgets/custom_cover_actions.dart';
import '../widgets/glyphs.dart';
import '../widgets/remote_image.dart';
import '../widgets/update_dialog.dart';

/// 设置中心：外观、阅读、信息流与屏蔽过滤、更新、多账号管理、关于。
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool _checkingUpdate = false;
  String _version = Updater.displayVersion;

  @override
  void initState() {
    super.initState();
    unawaited(_loadVersion());
  }

  Future<void> _loadVersion() async {
    final version = await Updater.currentVersion();
    if (mounted && version != _version) {
      setState(() => _version = version);
    }
  }

  String _fontSummary(BifuSettings settings) {
    String pct(FontCategory category) =>
        '${(settings.tuningOf(category).scale * 100).round()}%';
    final scalePct = (settings.fontScale * 100).round();
    if (scalePct != 100) {
      return '全局 $scalePct% · 标题 ${pct(FontCategory.title)} · '
          '正文 ${pct(FontCategory.body)} · 评论 ${pct(FontCategory.comment)}';
    }
    return '标题 ${pct(FontCategory.title)} · '
        '正文 ${pct(FontCategory.body)} · '
        '评论 ${pct(FontCategory.comment)} · '
        '楼中楼 ${pct(FontCategory.subcomment)}';
  }

  /// 「平板模式」的副标题：说清现在是什么形态、为什么。
  String _tabletSummary(BuildContext context, BifuSettings settings) {
    final tablet = context.usesNavigationRail;
    return switch (settings.tabletLayout) {
      TabletLayout.auto =>
        tablet
            ? '跟随屏幕 · 当前是平板形态（侧栏${context.canShowTwoPane ? ' + 双栏' : ''}）'
            : '跟随屏幕 · 当前是手机形态（底栏 + 单栏）',
      TabletLayout.tablet => '已强制平板：窄屏也用侧栏，宽 ≥ 720dp 才开双栏',
      TabletLayout.phone => '已强制手机：平板也用底栏 + 单栏',
    };
  }

  /// 选屏幕形态：跟随屏幕 / 总是平板 / 总是手机。
  Future<void> _pickTabletLayout(BifuSettings settings) async {
    final picked = await showBifuChoices<TabletLayout>(
      context,
      title: '平板模式',
      choices: [
        for (final option in TabletLayout.values)
          BifuChoice(
            value: option,
            label: option.label,
            subtitle: switch (option) {
              TabletLayout.auto => '按屏幕尺寸自动切换：短边 ≥ 600dp 用平板形态',
              TabletLayout.tablet => '任何屏幕都用侧栏；宽 ≥ 720dp 时再开双栏',
              TabletLayout.phone => '任何屏幕都用底栏 + 单栏，铺满整屏',
            },
            selected: option == settings.tabletLayout,
          ),
      ],
    );
    if (picked == null) return;
    await settings.applyTabletLayout(picked);
  }

  String _colorStyleLabel(ColorStyle style) => switch (style) {
    ColorStyle.vivid => '鲜明 (Vivid) · 高饱和强调色，底色保持中性',
    ColorStyle.tinted => '微染 (Tinted) · 强调色同时给卡片与页面微微染色',
    ColorStyle.soft => '柔和 (Soft) · 克制柔和色调，护眼耐看',
    ColorStyle.monochrome => '单色 (Monochrome) · 纯黑白灰极简',
    ColorStyle.expressive => '表现力 (Expressive) · M3 Expressive 动态互补色阶',
    ColorStyle.fidelity => '品牌保真 (Fidelity) · 忠实还原种子原色',
  };

  String _uiStyleSummary(BifuSettings settings) {
    final styleName = settings.isM3 ? 'Material 3 Expressive' : 'Prism 液态玻璃';
    final colorName = switch (settings.activeColorStyle) {
      ColorStyle.vivid => '鲜明',
      ColorStyle.tinted => '微染',
      ColorStyle.soft => '柔和',
      ColorStyle.monochrome => '单色',
      ColorStyle.expressive => 'Expressive',
      ColorStyle.fidelity => '品牌保真',
    };
    return '$styleName · $colorName';
  }

  String _liquidGlassLabel(LiquidGlassLevel level) => switch (level) {
    LiquidGlassLevel.off => '关闭',
    LiquidGlassLevel.standard => '标准',
    LiquidGlassLevel.ultra => '超高',
  };

  String _backgroundSummary(BifuSettings settings) {
    if (!storedImageExists(settings.backgroundImagePath)) {
      return '未设置 · 选一张图做整页背景，可调模糊与取色';
    }
    final blur = settings.backgroundBlur;
    if (!settings.backgroundMonet) return '已设置 · 模糊 $blur';
    if (settings.backgroundSeed == 0) {
      return settings.backgroundSeedFailed
          ? '已设置 · 模糊 $blur · 取色失败'
          : '已设置 · 模糊 $blur · Monet 取色中';
    }
    return '已设置 · 模糊 $blur · Monet 取色';
  }

  Future<void> _pickColorStyle(BifuSettings settings) async {
    final options = settings.isM3
        ? ColorStyle.values
        : const [
            ColorStyle.vivid,
            ColorStyle.tinted,
            ColorStyle.soft,
            ColorStyle.monochrome,
          ];
    final picked = await showBifuChoices<ColorStyle>(
      context,
      title: '配色风格',
      choices: [
        for (final style in options)
          BifuChoice(
            value: style,
            label: _colorStyleLabel(style),
            subtitle: switch (style) {
              ColorStyle.vivid => '高饱和强调色，界面底色保持中性',
              ColorStyle.tinted => '高饱和强调色，卡片与页面带主题色微染',
              ColorStyle.soft => '克制柔和色调，护眼耐看',
              ColorStyle.monochrome => '纯黑白灰极简单色',
              ColorStyle.expressive => 'M3 Expressive 默认：大胆互补色相搭配，层次更具张力',
              ColorStyle.fidelity => '忠实还原种子原色（知乎蓝等品牌色）',
            },
            selected: style == settings.activeColorStyle,
          ),
      ],
    );
    if (picked != null) settings.applyActiveColorStyle(picked);
  }

  Future<void> _pickContrastLevel(BifuSettings settings) async {
    final picked = await showBifuChoices<M3ContrastLevel>(
      context,
      title: '对比度档位',
      choices: [
        for (final level in M3ContrastLevel.values)
          BifuChoice(
            value: level,
            label: level.label,
            subtitle: switch (level) {
              M3ContrastLevel.standard => '默认均衡对比度',
              M3ContrastLevel.medium => '适度提高前景与背景层次差异',
              M3ContrastLevel.high => '最大化可读性与无障碍对比度',
            },
            selected: level == settings.contrastLevel,
          ),
      ],
    );
    if (picked != null) settings.applyContrastLevel(picked);
  }

  Future<void> _pickLiquidGlass(BifuSettings settings) async {
    final picked = await showBifuChoices<LiquidGlassLevel>(
      context,
      title: '液态玻璃档位',
      choices: [
        for (final level in LiquidGlassLevel.values)
          BifuChoice(
            value: level,
            label: switch (level) {
              LiquidGlassLevel.off => '关闭',
              LiquidGlassLevel.standard => '标准（推荐）',
              LiquidGlassLevel.ultra => '超高',
            },
            subtitle: switch (level) {
              LiquidGlassLevel.off => '最低开销，适合低端设备',
              LiquidGlassLevel.standard => '兼顾液态玻璃质感与流畅帧率',
              LiquidGlassLevel.ultra => '完整实时折射与层次模糊细节',
            },
            selected: level == settings.liquidGlass,
          ),
      ],
    );
    if (picked != null) settings.applyLiquidGlass(picked);
  }

  Future<void> _pickDockLayout(BifuSettings settings) async {
    final picked = await showBifuChoices<DockLayout>(
      context,
      title: '底栏样式',
      choices: [
        for (final layout in DockLayout.values)
          BifuChoice(
            value: layout,
            label: layout.label,
            subtitle: switch (layout) {
              DockLayout.floating => '胶囊浮在内容上，四周留白',
              DockLayout.fixed => '通栏贴底，选中格戴强调色',
            },
            selected: layout == settings.dockLayout,
          ),
      ],
    );
    if (picked != null) settings.applyDockLayout(picked);
  }

  Future<void> _checkUpdate() async {
    if (_checkingUpdate) return;
    setState(() => _checkingUpdate = true);
    try {
      final settings = context.read<BifuSettings>();
      final result = await Updater.checkForUpdate(
        settings: settings,
        force: true,
      );
      if (!mounted) return;
      if (result.hasUpdate) {
        final info = result.update!;
        // 弹窗里直接走应用内下载 + 安装，不再跳浏览器。
        final action = await showUpdateDialog(
          context,
          info,
          currentVersion: result.currentVersion,
          showDontRemind: false,
          controller: context.read<UpdateController>(),
        );
        if (mounted && action.downloadStarted) {
          showBifuToast(context, 'v${info.version} 正在后台下载，上面能看到进度');
        }
        if (mounted && action.openPage) {
          await openReleasePage(context, info);
        }
      } else if (result.error != null) {
        showBifuToast(context, result.error!, level: BannerLevel.warning);
      } else {
        showBifuToast(context, '当前已是最新版本（v${result.currentVersion}）');
      }
    } finally {
      if (mounted) setState(() => _checkingUpdate = false);
    }
  }

  /// 从设置页重新打开更新弹窗：继续下载、重试或安装已经下好的包。
  Future<void> _openUpdateManager(UpdateController updater) async {
    final info = updater.info;
    if (info == null) return;
    final action = await showUpdateDialog(
      context,
      info,
      currentVersion: _version,
      showDontRemind: false,
      controller: updater,
    );
    if (!mounted) return;
    if (action.downloadStarted) {
      showBifuToast(context, 'v${info.version} 正在后台下载');
    }
    if (action.openPage) {
      await openReleasePage(context, info);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<BifuSettings>();
    final accounts = context.watch<AccountStore>();
    final filter = context.watch<FilterEngine>();
    final notices = context.watch<NoticeCenter>();
    final updater = context.watch<UpdateController>();
    final scheme = context.colorScheme;

    final darkLabel = switch (settings.darkMode) {
      1 => '浅色',
      2 => '深色',
      _ => '跟随系统',
    };
    String accentPresetLabel(AccentPreset preset) =>
        preset.argb == 0 && bifuIsIOS ? '默认强调色（知乎蓝）' : preset.label;
    final accentLabel = accentPresetLabel(
      accentPresets.firstWhere(
        (e) => e.argb == settings.accentColor,
        orElse: () => const AccentPreset('自定义', 0),
      ),
    );
    final selfProfileId = accounts.session.profile?.id ?? '';
    final hasCustomCover =
        selfProfileId.isNotEmpty &&
        storedImageExists(settings.profileCoverFor(selfProfileId));
    final recLabel = switch (settings.recommendMode) {
      RecommendMode.web => 'Web 签名推荐',
      RecommendMode.android => 'Android 客户端推荐',
      RecommendMode.mixed => '混合推荐',
    };
    final dtLabel = switch (settings.doubleTapAction) {
      DoubleTapAction.none => '无操作',
      DoubleTapAction.voteUp => '赞同当前内容',
      DoubleTapAction.openComments => '打开评论区',
    };

    return BifuPage(
      title: '设置',
      body: ListView(
        padding: EdgeInsets.only(
          top: pageTopInset(context),
          bottom: MediaQuery.paddingOf(context).bottom + 32,
        ),
        children: [
          const BifuSectionTitle('账号'),
          BifuSettingsGroup(
            children: [
              BifuListRow(
                leading: Avatar(
                  url: accounts.session.profile?.avatarUrl ?? '',
                  size: 36,
                ),
                title: Text(accounts.session.displayName),
                subtitle: Text(
                  accounts.isLoggedIn
                      ? '已保存 ${accounts.accounts.length} 个账号${accounts.session.hasMobileRefreshCredential ? ' · 支持自动续期' : ''}'
                      : '当前为游客模式，点此登录或管理多账号',
                ),
                trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                onPressed: () => openAccounts(context),
              ),
            ],
          ),
          const BifuSectionTitle('外观与 MD Glass'),
          BifuSettingsGroup(
            children: [
              BifuListRow(
                leading: const GlyphIcon(Glyphs.sparkles, size: 20),
                title: const Text('MD Glass 界面风格'),
                subtitle: Text(_uiStyleSummary(settings)),
                trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                onPressed: () => openUiStyleSettings(context),
              ),
              BifuListRow(
                title: const Text('深色模式'),
                trailing: Text(darkLabel),
                onPressed: () async {
                  final picked = await showBifuChoices<int>(
                    context,
                    title: '深色模式',
                    choices: [
                      BifuChoice(
                        value: 0,
                        label: '跟随系统',
                        selected: settings.darkMode == 0,
                      ),
                      BifuChoice(
                        value: 1,
                        label: '浅色',
                        selected: settings.darkMode == 1,
                      ),
                      BifuChoice(
                        value: 2,
                        label: '深色',
                        selected: settings.darkMode == 2,
                      ),
                    ],
                  );
                  if (picked != null) await settings.setDarkMode(picked);
                },
              ),
              ListRow(
                leading: const GlyphIcon(BifuGlyphs.eye, size: 20),
                title: const Text('AMOLED 纯黑深色'),
                subtitle: const Text('深色模式下启用纯黑背景与分层容器（Prism 与 M3 共享）'),
                trailing: Switch(
                  value: settings.pureBlack,
                  onChanged: settings.applyPureBlack,
                ),
              ),
              BifuListRow(
                leading: const GlyphIcon(Glyphs.tune, size: 20),
                title: const Text('对比度档位'),
                subtitle: Text('当前：${settings.contrastLevel.label}（双风格共享）'),
                trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                onPressed: () => _pickContrastLevel(settings),
              ),
              BifuListRow(
                leading: const GlyphIcon(BifuGlyphs.list, size: 20),
                title: const Text('字体与字号'),
                subtitle: Text(_fontSummary(settings)),
                trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                onPressed: () => openFontSettings(context),
              ),
              BifuListRow(
                title: const Text('主题强调色'),
                trailing: Text(accentLabel),
                onPressed: () async {
                  final picked = await showBifuChoices<int>(
                    context,
                    title: '主题强调色',
                    choices: [
                      for (final p in accentPresets)
                        BifuChoice(
                          value: p.argb,
                          label: accentPresetLabel(p),
                          selected: settings.accentColor == p.argb,
                        ),
                    ],
                  );
                  if (picked != null) await settings.setAccentColor(picked);
                },
              ),
              BifuListRow(
                leading: const GlyphIcon(BifuGlyphs.palette, size: 20),
                title: const Text('自定义调色盘'),
                subtitle: Text(
                  settings.accentPalette.isEmpty
                      ? '自己调任意强调色，收藏成常用色板'
                      : '已收藏 ${settings.accentPalette.length} 色 · 点按即可换回',
                ),
                trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                onPressed: () => openSettingsPalette(context),
              ),
              BifuListRow(
                leading: const GlyphIcon(BifuGlyphs.image, size: 20),
                title: const Text('自定义背景'),
                subtitle: Text(_backgroundSummary(settings)),
                trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                onPressed: () => openBackgroundSettings(context),
              ),
              BifuListRow(
                leading: const GlyphIcon(BifuGlyphs.image, size: 20),
                title: const Text('个人页头图'),
                subtitle: Text(
                  accounts.isLoggedIn && selfProfileId.isNotEmpty
                      ? hasCustomCover
                            ? '已设置自定义头图 · 仅本机，不同步到知乎'
                            : '从相册选择 · 仅本机，不同步到知乎'
                      : '登录后可为自己的主页更换头图',
                ),
                trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                onPressed: () {
                  if (!accounts.isLoggedIn || selfProfileId.isEmpty) {
                    showBifuToast(context, '请先登录再设置个人页头图');
                    return;
                  }
                  chooseProfileCover(context, selfProfileId);
                },
              ),
              BifuListRow(
                leading: const GlyphIcon(BifuGlyphs.palette, size: 20),
                title: const Text('配色风格'),
                subtitle: Text(_colorStyleLabel(settings.activeColorStyle)),
                trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                onPressed: () => _pickColorStyle(settings),
              ),
              if (!settings.isM3) ...[
                BifuListRow(
                  leading: const GlyphIcon(BifuGlyphs.eye, size: 20),
                  title: const Text('液态玻璃档位'),
                  subtitle: Text(
                    '当前：${_liquidGlassLabel(settings.liquidGlass)}（顶栏与底栏共用）',
                  ),
                  trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                  onPressed: () => _pickLiquidGlass(settings),
                ),
                ListRow(
                  leading: const GlyphIcon(BifuGlyphs.eye, size: 20),
                  title: const Text('顶栏毛玻璃模糊'),
                  subtitle: const Text('顶栏与玻璃面的实时模糊'),
                  trailing: Switch(
                    value: settings.blurEffects,
                    onChanged: settings.setBlurEffects,
                  ),
                ),
                ListRow(
                  leading: const GlyphIcon(BifuGlyphs.eye, size: 20),
                  title: const Text('顶栏玻璃描边'),
                  subtitle: const Text('暗色模式下顶栏下沿的一圈亮边；关掉更干净，底栏胶囊不受影响'),
                  trailing: Switch(
                    value: settings.topBarGlassEdge,
                    onChanged: settings.applyTopBarGlassEdge,
                  ),
                ),
                BifuListRow(
                  title: const Text('底栏液态玻璃样式'),
                  subtitle: Text(
                    dockGlassSummary(
                      glassEnabled: settings.glassEnabled,
                      style: settings.dockGlassStyle,
                      frost: settings.dockFrostAmount,
                      refraction: settings.dockRefractionAmount,
                    ),
                  ),
                  trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                  onPressed: () => openDockGlassSettings(context),
                ),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _pickDockLayout(settings),
                  child: BifuListRow(
                    leading: const GlyphIcon(BifuGlyphs.list, size: 20),
                    title: const Text('底栏样式'),
                    subtitle: Text(
                      settings.dockLayout == DockLayout.fixed
                          ? '固定式 · 通栏贴底，选中格戴强调色'
                          : '悬浮式 · 胶囊浮在内容上，四周留白',
                    ),
                    trailing: Switch(
                      value: settings.dockLayout == DockLayout.fixed,
                      onChanged: (fixed) => settings.applyDockLayout(
                        fixed ? DockLayout.fixed : DockLayout.floating,
                      ),
                    ),
                  ),
                ),
              ],
              // 这一行要「开关也点得动、整行也能点开三选一」：`BifuListRow` 自己带
              // `onPressed` 时，里面的 `PressSurface` 会在按下时先抢走点击，尾部开关
              // 永远收不到。所以开关留给 `Switch`，整行的手势留在外面。
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _pickTabletLayout(settings),
                child: BifuListRow(
                  leading: const GlyphIcon(BifuGlyphs.tablet, size: 20),
                  title: const Text('平板模式'),
                  subtitle: Text(_tabletSummary(context, settings)),
                  trailing: Switch(
                    value: context.usesNavigationRail,
                    onChanged: (on) => settings.applyTabletLayout(
                      on ? TabletLayout.tablet : TabletLayout.phone,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const BifuSectionTitle('界面形状与动效'),
          BifuSettingsGroup(
            children: [
              ListRow(
                leading: const GlyphIcon(BifuGlyphs.explore, size: 20),
                title: const Text('界面圆角'),
                subtitle: Text(
                  settings.cornerScale <= 0.005
                      ? '直角'
                      : '${(settings.cornerScale * 100).round()}%',
                ),
                trailing: SizedBox(
                  width: 150,
                  child: Slider(
                    value: settings.cornerScale,
                    min: AppCorners.minScale,
                    max: AppCorners.maxScale,
                    divisions: 30,
                    label: '${(settings.cornerScale * 100).round()}%',
                    onChanged: settings.applyCornerScale,
                  ),
                ),
              ),
              ListRow(
                leading: const GlyphIcon(BifuGlyphs.eye, size: 20),
                title: const Text('减少界面动效'),
                subtitle: const Text(
                  '页面转场、底栏弹簧、刷新、横幅与液态玻璃过渡改为即时切换；'
                  '系统「移除动画」开启时同样生效',
                ),
                trailing: Switch(
                  value: settings.reduceMotion,
                  onChanged: settings.applyReduceMotion,
                ),
              ),
              if (bifuIsAndroid)
                ListRow(
                  leading: const GlyphIcon(Glyphs.chevronBack, size: 20),
                  title: const Text('预测性返回手势'),
                  subtitle: const Text(
                    'Android 14+ 边缘侧滑实时预览上一页与弹窗缩放收起；国产 ROM 自动协同兜底',
                  ),
                  trailing: Switch(
                    value: settings.predictiveBack,
                    onChanged: settings.applyPredictiveBack,
                  ),
                ),
            ],
          ),
          const BifuSectionTitle('阅读体验'),
          BifuSettingsGroup(
            children: [
              ListRow(
                leading: const GlyphIcon(BifuGlyphs.newspaper, size: 20),
                title: const Text('滚动时自动隐藏顶栏'),
                subtitle: const Text('向下浏览时收起顶栏，回滑或到顶时重新出现'),
                trailing: Switch(
                  value: settings.autoHideBars,
                  onChanged: settings.applyAutoHideBars,
                ),
              ),
              ListRow(
                leading: const GlyphIcon(BifuGlyphs.newspaper, size: 20),
                title: const Text('滚动时自动隐藏底栏'),
                subtitle: const Text('底栏跟着向下滑走，回滑或到顶时回来；关掉则底栏常驻'),
                trailing: Switch(
                  value: settings.autoHideBottomBar,
                  onChanged: settings.applyAutoHideBottomBar,
                ),
              ),
              ListRow(
                leading: const GlyphIcon(BifuGlyphs.newspaper, size: 20),
                title: const Text('顶栏不隐藏'),
                subtitle: const Text('开启后无论怎么滚动，顶栏都常驻（优先于自动隐藏顶栏）'),
                trailing: Switch(
                  value: settings.keepTopBar,
                  onChanged: settings.applyKeepTopBar,
                ),
              ),
              ListRow(
                title: const Text('正文行高'),
                subtitle: Text(settings.lineHeight.toStringAsFixed(2)),
                trailing: SizedBox(
                  width: 150,
                  child: Slider(
                    value: settings.lineHeight,
                    min: 1.35,
                    max: 2.1,
                    onChanged: settings.setLineHeight,
                  ),
                ),
              ),
              ListRow(
                title: const Text('正文段间距'),
                subtitle: Text('${settings.blockSpacing.round()} dp'),
                trailing: SizedBox(
                  width: 150,
                  child: Slider(
                    value: settings.blockSpacing,
                    min: 6,
                    max: 24,
                    onChanged: settings.setBlockSpacing,
                  ),
                ),
              ),
              ListRow(
                title: const Text('沉浸式阅读'),
                subtitle: const Text('隐藏回答页顶栏与底部浮动操作栏'),
                trailing: Switch(
                  value: settings.immersiveReading,
                  onChanged: settings.setImmersiveReading,
                ),
              ),
              BifuListRow(
                title: const Text('正文双击操作'),
                trailing: Text(dtLabel),
                onPressed: () async {
                  final picked = await showBifuChoices<DoubleTapAction>(
                    context,
                    title: '正文双击操作',
                    choices: [
                      BifuChoice(
                        value: DoubleTapAction.none,
                        label: '无操作',
                        selected:
                            settings.doubleTapAction == DoubleTapAction.none,
                      ),
                      BifuChoice(
                        value: DoubleTapAction.voteUp,
                        label: '赞同当前内容',
                        selected:
                            settings.doubleTapAction == DoubleTapAction.voteUp,
                      ),
                      BifuChoice(
                        value: DoubleTapAction.openComments,
                        label: '打开评论区',
                        selected:
                            settings.doubleTapAction ==
                            DoubleTapAction.openComments,
                      ),
                    ],
                  );
                  if (picked != null) await settings.setDoubleTapAction(picked);
                },
              ),
              ListRow(
                title: const Text('切换下一回答自动跳过已读'),
                trailing: Switch(
                  value: settings.skipReadAnswers,
                  onChanged: settings.setSkipReadAnswers,
                ),
              ),
            ],
          ),
          const BifuSectionTitle('评论区样式'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: BifuCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  BifuSegmentedControl<CommentStyle>(
                    value: settings.commentStyle,
                    onChanged: settings.setCommentStyle,
                    segments: const [
                      (CommentStyle.card, '卡片'),
                      (CommentStyle.merged, '融合'),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    settings.commentStyle.summary,
                    style: AppTextStyle.caption1
                        .of(context)
                        .copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
          _CommentStylePreview(style: settings.commentStyle),
          const BifuSectionTitle('信息流与内容净化'),
          BifuSettingsGroup(
            children: [
              BifuListRow(
                title: const Text('首页推荐源'),
                trailing: Text(recLabel),
                onPressed: () async {
                  final picked = await showBifuChoices<RecommendMode>(
                    context,
                    title: '首页推荐源',
                    choices: [
                      BifuChoice(
                        value: RecommendMode.web,
                        label: 'Web 签名推荐',
                        selected: settings.recommendMode == RecommendMode.web,
                      ),
                      BifuChoice(
                        value: RecommendMode.android,
                        label: 'Android 客户端推荐',
                        selected:
                            settings.recommendMode == RecommendMode.android,
                      ),
                      BifuChoice(
                        value: RecommendMode.mixed,
                        label: '混合推荐',
                        selected: settings.recommendMode == RecommendMode.mixed,
                      ),
                    ],
                  );
                  if (picked != null) await settings.setRecommendMode(picked);
                },
              ),
              ListRow(
                title: const Text('游客模式推荐（防信息茧房）'),
                subtitle: const Text('仅首页推荐不使用登录 Cookie，互动仍走当前账号'),
                trailing: Switch(
                  value: settings.guestRecommend,
                  onChanged: settings.setGuestRecommend,
                ),
              ),
              ListRow(
                title: const Text('屏蔽知乎盐选付费内容'),
                trailing: Switch(
                  value: settings.hidePaidContent,
                  onChanged: settings.setHidePaidContent,
                ),
              ),
              BifuListRow(
                title: const Text('最低赞同数过滤'),
                subtitle: Text(
                  settings.minVoteupCount == 0
                      ? '不限制'
                      : '过滤赞同少于 ${settings.minVoteupCount} 的回答/文章',
                ),
                onPressed: () async {
                  final raw = await showBifuInputDialog(
                    context,
                    title: '最低赞同数阈值',
                    initial: '${settings.minVoteupCount}',
                    hint: '输入整数，0 表示不限制',
                  );
                  if (raw == null) return;
                  final v = int.tryParse(raw);
                  if (v != null) await settings.setMinVoteupCount(v);
                },
              ),
              ListRow(
                title: const Text('反向屏蔽模式（仅看被过滤项）'),
                trailing: Switch(
                  value: settings.reverseBlock,
                  onChanged: settings.setReverseBlock,
                ),
              ),
              BifuListRow(
                title: const Text('屏蔽词、屏蔽用户与记录'),
                subtitle: Text(
                  '${filter.keywords.length} 条关键词 · ${filter.users.length} 名用户 · 本次已过滤 ${filter.sessionFilteredCount} 条',
                ),
                trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                onPressed: () => openBlocklist(context),
              ),
            ],
          ),
          const BifuSectionTitle('通知'),
          BifuSettingsGroup(
            children: [
              BifuListRow(
                leading: const GlyphIcon(BifuGlyphs.bell, size: 19),
                title: const Text('通知中心'),
                subtitle: Text(
                  notices.unreadCount > 0
                      ? '${notices.unreadCount} 条未读 · 评论、赞同、关注、消息与收藏合成一屏'
                      : '评论、赞同、关注、消息与收藏合成一屏',
                ),
                trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                onPressed: () => openNoticeCenter(context),
              ),
              ListRow(
                title: const Text('评论'),
                subtitle: const Text('有人评论了你的回答、文章或想法'),
                trailing: Switch(
                  value: settings.notifyComments,
                  onChanged: settings.setNotifyComments,
                ),
              ),
              ListRow(
                title: const Text('赞同'),
                subtitle: const Text('有人赞同了你的内容'),
                trailing: Switch(
                  value: settings.notifyLikes,
                  onChanged: settings.setNotifyLikes,
                ),
              ),
              ListRow(
                title: const Text('关注'),
                subtitle: const Text('有人关注了你'),
                trailing: Switch(
                  value: settings.notifyFollows,
                  onChanged: settings.setNotifyFollows,
                ),
              ),
              ListRow(
                title: const Text('消息'),
                subtitle: const Text('私信与知乎站内消息'),
                trailing: Switch(
                  value: settings.notifyMessages,
                  onChanged: settings.setNotifyMessages,
                ),
              ),
              ListRow(
                title: const Text('收藏'),
                subtitle: const Text('有人收藏了你的回答或文章'),
                trailing: Switch(
                  value: settings.notifyFavorites,
                  onChanged: settings.setNotifyFavorites,
                ),
              ),
              ListRow(
                title: const Text('前台横幅'),
                subtitle: const Text('App 在前台时在顶部弹一条提示'),
                trailing: Switch(
                  value: settings.notifyBanner,
                  onChanged: settings.setNotifyBanner,
                ),
              ),
              if (bifuSupportsSystemNotifications)
                ListRow(
                  title: const Text('系统通知'),
                  subtitle: const Text('退到后台也由系统通知栏提醒，需要在系统里允许通知'),
                  trailing: Switch(
                    value: settings.notifySystem,
                    onChanged: (value) async {
                      await settings.setNotifySystem(value);
                      if (!context.mounted) return;
                      if (!value) {
                        await noticeNotifier.cancel();
                        return;
                      }
                      final granted = await noticeNotifier.requestPermission();
                      if (!context.mounted) return;
                      showBifuToast(
                        context,
                        granted ? '已允许系统通知' : '系统未授权通知，可在系统设置里手动打开',
                        level: granted ? BannerLevel.info : BannerLevel.error,
                      );
                    },
                  ),
                ),
              BifuListRow(
                title: const Text('自动检查'),
                subtitle: Text(settings.notifyInterval.label),
                trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                onPressed: () async {
                  final picked = await showBifuChoices<NotifyInterval>(
                    context,
                    title: '自动检查频率',
                    choices: [
                      for (final option in NotifyInterval.values)
                        BifuChoice(
                          value: option,
                          label: option.label,
                          selected: option == settings.notifyInterval,
                        ),
                    ],
                  );
                  if (picked != null) await settings.setNotifyInterval(picked);
                },
              ),
              if (bifuSupportsSystemNotifications)
                BifuListRow(
                  leading: const GlyphIcon(BifuGlyphs.send, size: 19),
                  title: const Text('发一条测试通知'),
                  subtitle: const Text('确认通知权限、渠道与图标是否正常'),
                  onPressed: () async {
                    final granted = await noticeNotifier.requestPermission();
                    if (!granted) {
                      if (context.mounted) {
                        showBifuToast(
                          context,
                          '系统未授权通知，可在系统设置里手动打开',
                          level: BannerLevel.error,
                        );
                      }
                      return;
                    }
                    await noticeNotifier.showTest();
                    if (context.mounted) showBifuToast(context, '已发送测试通知');
                  },
                ),
            ],
          ),
          const BifuSectionTitle('存储与缓存'),
          BifuSettingsGroup(
            children: [
              BifuListRow(
                leading: const GlyphIcon(BifuGlyphs.image, size: 19),
                title: const Text('图片加载模式（省流 / 无图）'),
                subtitle: Text(settings.imageLoadMode.label),
                trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                onPressed: () async {
                  final picked = await showBifuChoices<ImageLoadMode>(
                    context,
                    title: '图片加载模式',
                    choices: [
                      for (final mode in ImageLoadMode.values)
                        BifuChoice(
                          value: mode,
                          label: mode.label,
                          selected: settings.imageLoadMode == mode,
                        ),
                    ],
                  );
                  if (picked != null) {
                    await settings.setImageLoadMode(picked);
                  }
                },
              ),
              ListRow(
                leading: const GlyphIcon(BifuGlyphs.link, size: 19),
                title: const Text('剪贴板知乎链接检测'),
                subtitle: const Text('返回前台时检测剪贴板中的知乎链接并询问是否打开（默认关闭）'),
                trailing: Switch(
                  value: settings.clipboardLinkDetect,
                  onChanged: (v) => settings.setClipboardLinkDetect(v),
                ),
              ),
              ListRow(
                leading: const GlyphIcon(BifuGlyphs.refresh, size: 19),
                title: const Text('刷新时保留旧帖'),
                subtitle: const Text('下拉刷新有新内容时保留未看完的旧列表'),
                trailing: Switch(
                  value: settings.feedKeepOldOnRefresh,
                  onChanged: (v) => settings.setFeedKeepOldOnRefresh(v),
                ),
              ),
              BifuListRow(
                leading: const GlyphIcon(BifuGlyphs.comment, size: 19),
                title: const Text('评论默认排序'),
                subtitle: Text(
                  settings.commentSortDefault == 'ts' ? '最新时间' : '默认热度',
                ),
                trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                onPressed: () async {
                  final picked = await showBifuChoices<String>(
                    context,
                    title: '评论默认排序',
                    choices: [
                      BifuChoice(
                        value: 'score',
                        label: '默认热度',
                        selected: settings.commentSortDefault != 'ts',
                      ),
                      BifuChoice(
                        value: 'ts',
                        label: '最新时间',
                        selected: settings.commentSortDefault == 'ts',
                      ),
                    ],
                  );
                  if (picked != null) {
                    await settings.setCommentSortDefault(picked);
                  }
                },
              ),
              ListRow(
                leading: const GlyphIcon(BifuGlyphs.eye, size: 19),
                title: const Text('无痕阅读'),
                subtitle: const Text('开启后浏览内容不写入本地与云端历史记录'),
                trailing: Switch(
                  value: settings.incognitoReading,
                  onChanged: (v) => settings.setIncognitoReading(v),
                ),
              ),
              BifuListRow(
                leading: const GlyphIcon(BifuGlyphs.download, size: 19),
                title: const Text('导出配置备份（JSON）'),
                subtitle: const Text('备份偏好设置、屏蔽规则与白名单（不含账号与 Cookie）'),
                onPressed: () async {
                  final filter = context.read<FilterEngine>();
                  final jsonText = BackupService.buildBackupJson(
                    settings: settings,
                    filter: filter,
                  );
                  try {
                    final saved = await NativeChannels.exportJsonViaSaf(
                      jsonText,
                      fileName:
                          'bifu_backup_${DateTime.now().millisecondsSinceEpoch}.json',
                    );
                    if (saved != null && context.mounted) {
                      showBifuToast(context, '配置备份已导出');
                    } else if (!bifuRuntimeIsAndroid && context.mounted) {
                      await showBifuCopyDialog(context, jsonText);
                    }
                  } on Object catch (e) {
                    if (context.mounted) {
                      showBifuToast(
                        context,
                        '导出失败：$e',
                        level: BannerLevel.error,
                      );
                    }
                  }
                },
              ),
              BifuListRow(
                leading: const GlyphIcon(BifuGlyphs.list, size: 19),
                title: const Text('从 JSON 恢复配置备份'),
                subtitle: const Text('导入前可预览备份摘要，不会覆盖登录状态'),
                onPressed: () async {
                  final filter = context.read<FilterEngine>();
                  try {
                    final text = await NativeChannels.importJsonViaSaf();
                    if (text == null || text.trim().isEmpty || !context.mounted) {
                      return;
                    }
                    final parsed = BackupService.parseBackup(text);
                    if (parsed == null) {
                      showBifuToast(
                        context,
                        '备份文件格式无效',
                        level: BannerLevel.error,
                      );
                      return;
                    }
                    final s = parsed.summary;
                    final ok = await showBifuConfirm(
                      context,
                      title: '确认恢复配置备份',
                      message:
                          '版本 v${s.appVersion} · 偏好设置 ${s.prefsCount} 项 · 屏蔽规则 ${s.blockRulesCount} 条 · 白名单 ${s.whitelistCount} 条',
                      confirmText: '恢复',
                    );
                    if (ok != true || !context.mounted) return;
                    final res = await BackupService.restoreFromRaw(
                      raw: parsed.raw,
                      settings: settings,
                      filter: filter,
                    );
                    if (context.mounted) {
                      showBifuToast(
                        context,
                        '已恢复偏好 ${res.prefsRestored} 项、规则 ${res.rulesRestored} 条',
                      );
                    }
                  } on Object catch (e) {
                    if (context.mounted) {
                      showBifuToast(
                        context,
                        '恢复失败：$e',
                        level: BannerLevel.error,
                      );
                    }
                  }
                },
              ),
              BifuListRow(
                leading: const GlyphIcon(BifuGlyphs.delete, size: 19),
                title: const Text('清除图片缓存'),
                subtitle: const Text('清理磁盘与内存中的图片缓存，不影响登录状态与历史记录'),
                onPressed: () {
                  ImageDiskCache.clear();
                  PaintingBinding.instance.imageCache.clear();
                  PaintingBinding.instance.imageCache.clearLiveImages();
                  showBifuToast(context, '图片缓存已清除');
                },
              ),
            ],
          ),
          const BifuSectionTitle('更新'),
          BifuSettingsGroup(
            children: [
              ListRow(
                leading: const GlyphIcon(BifuGlyphs.refresh, size: 19),
                title: const Text('自动检查更新'),
                subtitle: const Text('启动时检测 GitHub 新版本并在首页提醒'),
                trailing: Switch(
                  value: settings.autoCheckUpdate,
                  onChanged: settings.applyAutoCheckUpdate,
                ),
              ),
              BifuListRow(
                leading: const GlyphIcon(BifuGlyphs.download, size: 19),
                title: const Text('检查更新'),
                subtitle: Text(
                  _checkingUpdate
                      ? '正在检查新版本…'
                      : bifuIsIOS
                      ? '当前版本 v$_version · 检测 GitHub 新版本'
                      : '当前版本 v$_version · 应用内下载并安装',
                ),
                trailing: _checkingUpdate
                    ? const ActivityIndicator(size: 18)
                    : const GlyphIcon(Glyphs.chevronForward, size: 16),
                onPressed: _checkUpdate,
              ),
              if (bifuSupportsInAppInstall &&
                  updater.isActive &&
                  updater.info != null)
                BifuListRow(
                  leading: const GlyphIcon(BifuGlyphs.download, size: 19),
                  title: Text('v${updater.info!.version} 安装包'),
                  subtitle: Text(updater.statusText),
                  trailing: updater.isReady
                      ? const Text('安装')
                      : updater.isDownloading || updater.isPaused
                      ? Text(updater.percentLabel)
                      : const GlyphIcon(Glyphs.chevronForward, size: 16),
                  onPressed: () => _openUpdateManager(updater),
                ),
              BifuListRow(
                leading: const GlyphIcon(BifuGlyphs.openExternal, size: 19),
                title: const Text('GitHub 发布页'),
                subtitle: Text(
                  bifuIsIOS
                      ? '前往发布页获取未签名 IPA（需自签安装）'
                      : '查看最新版本说明与安装包',
                ),
                trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                onPressed: () => openReleasePage(context),
              ),
            ],
          ),
          const BifuSectionTitle('关于 Bifu'),
          BifuSettingsGroup(
            children: [
              ListRow(
                title: const Text('Bifu for Zhihu'),
                subtitle: Text(
                  'v$_version · Flutter + MD Glass · 基于 Zhihu++ 协议重写',
                ),
              ),
              BifuListRow(
                leading: const GlyphIcon(Glyphs.sparkles, size: 19),
                title: const Text('重温 2.0 欢迎页与使用指南'),
                subtitle: const Text('再次体验 MD Glass 双风格实时对比与使用小贴士'),
                trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                onPressed: () => openV2Onboarding(context),
              ),
              BifuListRow(
                title: const Text('项目主页（GitHub Pages）'),
                subtitle: const Text(Updater.homepage),
                trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                onPressed: () =>
                    openWebPage(context, Updater.homepage, title: 'Bifu 发布页'),
              ),
              const ListRow(
                title: Text('开源协议'),
                subtitle: Text('AGPL-3.0 / PrismUI (GPL-3.0)'),
              ),
              BifuListRow(
                leading: const GlyphIcon(BifuGlyphs.list, size: 19),
                title: const Text('复制网络诊断'),
                subtitle: const Text('把最近几十条请求的地址、状态码与响应开头复制到剪贴板，排查接口问题时发给开发者'),
                onPressed: () async {
                  await Clipboard.setData(
                    ClipboardData(text: NetworkTrace.instance.dump()),
                  );
                  if (context.mounted) {
                    showBifuToast(context, '网络诊断已复制到剪贴板');
                  }
                },
              ),
            ],
          ),
          const BifuSectionTitle('支持'),
          BifuSettingsGroup(
            children: [
              BifuListRow(
                leading: const GlyphIcon(BifuGlyphs.like, size: 19),
                title: const Text('捐赠'),
                subtitle: const Text('赞赏码 · 完全自愿的赠予，感谢支持'),
                trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                onPressed: () => showFloatingDialog<void>(
                  context: context,
                  child: const _DonationDialog(),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 赞赏码弹窗（TiebaFrosted 同款）：微信扫一扫即可赞赏，并注明捐赠是自愿赠予。
class _DonationDialog extends StatelessWidget {
  const _DonationDialog();

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return AlertDialog(
      title: '赞赏码',
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 240),
            child: Semantics(
              image: true,
              label: '赞赏码',
              child: ClipRRect(
                borderRadius: BorderRadius.circular(18),
                child: Image.asset(
                  'assets/donate/donate_qr.png',
                  fit: BoxFit.contain,
                  filterQuality: FilterQuality.medium,
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            '微信扫一扫，感谢支持',
            textAlign: TextAlign.center,
            style: AppTextStyle.caption1
                .of(context)
                .copyWith(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 6),
          Text(
            '赞赏完全出于自愿，属于对作者的无偿赠予，不换取任何服务或权益。',
            textAlign: TextAlign.center,
            style: AppTextStyle.caption2
                .of(context)
                .copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

/// 屏蔽管理页（关键词/正则、屏蔽用户、屏蔽话题、屏蔽记录、导入导出 JSON）。
class BlocklistPage extends StatefulWidget {
  const BlocklistPage({super.key});

  @override
  State<BlocklistPage> createState() => _BlocklistPageState();
}

class _BlocklistPageState extends State<BlocklistPage> {
  int _tab = 0; // 0 关键词 / 1 用户 / 2 记录
  List<BlockedFeedLog> _logs = [];

  @override
  void initState() {
    super.initState();
    _loadLogs();
  }

  Future<void> _loadLogs() async {
    final logs = await context.read<LocalDb>().getBlockedFeedLogs();
    if (mounted) setState(() => _logs = logs);
  }

  Future<void> _addKeyword({required bool isRegex}) async {
    final raw = await showBifuInputDialog(
      context,
      title: isRegex ? '添加正则表达式屏蔽词' : '添加屏蔽关键词',
      hint: isRegex ? r'例如：^.*推广.*$' : '输入要屏蔽的词语',
    );
    if (raw == null || raw.isEmpty || !mounted) return;
    try {
      await context.read<FilterEngine>().addKeyword(raw, isRegex: isRegex);
      if (mounted) showBifuToast(context, '已添加屏蔽规则');
    } on Object catch (e) {
      if (mounted) showBifuToast(context, '规则无效：$e', level: BannerLevel.error);
    }
  }

  Future<void> _exportRules() async {
    final json = context.read<FilterEngine>().exportRulesJson();
    await Clipboard.setData(ClipboardData(text: json));
    if (mounted) showBifuToast(context, '屏蔽规则 JSON 已复制到剪贴板');
  }

  Future<void> _importRules() async {
    final raw = await showBifuInputDialog(
      context,
      title: '导入屏蔽规则 JSON',
      hint: '粘贴导出的 JSON 内容…',
      multiline: true,
      confirmText: '导入',
    );
    if (raw == null || raw.isEmpty || !mounted) return;
    try {
      final n = await context.read<FilterEngine>().importRulesJson(raw);
      if (mounted) showBifuToast(context, '已成功导入 $n 条屏蔽规则');
    } on Object catch (e) {
      if (mounted) showBifuToast(context, '导入失败：$e', level: BannerLevel.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final filter = context.watch<FilterEngine>();

    return BifuPage(
      title: '屏蔽与净化',
      actions: [
        TextButton(onPressed: _exportRules, child: const Text('导出')),
        TextButton(onPressed: _importRules, child: const Text('导入')),
      ],
      body: Column(
        children: [
          SizedBox(height: pageTopInset(context)),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
            child: BifuSegmentedControl<int>(
              value: _tab,
              onChanged: (v) {
                setState(() => _tab = v);
                if (v == 2) _loadLogs();
              },
              segments: [
                (0, '关键词 (${filter.keywords.length})'),
                (1, '用户 (${filter.users.length})'),
                (2, '屏蔽记录 (${_logs.length})'),
              ],
            ),
          ),
          if (filter.sessionFilteredCount > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
              child: BifuCard(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '本次会话已过滤 ${filter.sessionFilteredCount} 条（白名单 ${filter.whitelistKeywords.length + filter.whitelistUsers.length} 项）',
                        style: AppTextStyle.footnote.of(context),
                      ),
                    ),
                    TextButton(
                      onPressed: filter.resetHitCounts,
                      child: const Text('清零统计'),
                    ),
                  ],
                ),
              ),
            ),
          if (_tab == 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
              child: Row(
                children: [
                  Expanded(
                    child: FilledButton(
                      onPressed: () => _addKeyword(isRegex: false),
                      child: const Text('+ 普通关键词'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextButton(
                      onPressed: () => _addKeyword(isRegex: true),
                      child: const Text('+ 正则表达式'),
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: switch (_tab) {
              0 =>
                filter.keywords.isEmpty
                    ? const BifuEmpty(
                        title: '暂无屏蔽词',
                        message: '支持普通关键词与正则表达式，可一键导入导出',
                        icon: BifuGlyphs.shield,
                      )
                    : ListView(
                        padding: const EdgeInsets.only(bottom: 32),
                        children: [
                          BifuSettingsGroup(
                            children: [
                              for (final k in filter.keywords)
                                ListRow(
                                  title: Text(k.keyword),
                                  subtitle: Text(k.isRegex ? '正则表达式' : '关键词'),
                                  trailing: IconButton(
                                    onPressed: () =>
                                        filter.removeKeyword(k.keyword),
                                    tooltip: '删除',
                                    icon: const GlyphIcon(
                                      BifuGlyphs.delete,
                                      size: 18,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
              1 =>
                filter.users.isEmpty
                    ? const BifuEmpty(title: '暂无屏蔽用户', icon: BifuGlyphs.person)
                    : ListView(
                        padding: const EdgeInsets.only(bottom: 32),
                        children: [
                          BifuSettingsGroup(
                            children: [
                              for (final u in filter.users)
                                ListRow(
                                  title: Text(u.name),
                                  subtitle: Text(u.id),
                                  trailing: IconButton(
                                    onPressed: () => filter.unblockUser(u.id),
                                    tooltip: '解除屏蔽',
                                    icon: const GlyphIcon(
                                      BifuGlyphs.delete,
                                      size: 18,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
              _ =>
                _logs.isEmpty
                    ? const BifuEmpty(title: '暂无屏蔽记录', icon: BifuGlyphs.shield)
                    : ListView.builder(
                        padding: const EdgeInsets.only(bottom: 32),
                        itemCount: _logs.length,
                        itemBuilder: (context, i) {
                          final l = _logs[i];
                          return Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 4,
                            ),
                            child: BifuCard(
                              onPressed: l.url.isNotEmpty
                                  ? () => openZhihuUrl(context, l.url)
                                  : null,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    l.title.isEmpty ? '(无标题内容)' : l.title,
                                    style: AppTextStyle.subheadline.of(
                                      context,
                                      emphasized: true,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '${l.reason} · ${formatZhihuTime(l.createdAt ~/ 1000)}',
                                    style: AppTextStyle.caption1
                                        .of(context)
                                        .copyWith(
                                          color: context
                                              .colorScheme
                                              .onSurfaceVariant,
                                        ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
            },
          ),
        ],
      ),
    );
  }
}

/// 多账号管理与移动端 RefreshToken 手动续期页。
class AccountsPage extends StatelessWidget {
  const AccountsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final accounts = context.watch<AccountStore>();
    final activeId = accounts.activeAccountId;

    return BifuPage(
      title: '账号管理',
      actions: [
        IconButton(
          onPressed: () => openLogin(context),
          tooltip: '添加账号',
          icon: const GlyphIcon(BifuGlyphs.add, size: 22),
        ),
      ],
      body: ListView(
        padding: EdgeInsets.only(
          top: pageTopInset(context),
          bottom: MediaQuery.paddingOf(context).bottom + 32,
        ),
        children: [
          if (accounts.accounts.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 72),
              child: BifuEmpty(
                title: '还没有保存的账号',
                message: '支持手机验证码、扫码、网页和 Cookie 多种登录方式',
                icon: BifuGlyphs.person,
                action: FilledButton(
                  onPressed: () => openLogin(context),
                  child: const Text('登录知乎'),
                ),
              ),
            )
          else ...[
            const BifuSectionTitle('已保存的账号（点击切换）'),
            BifuSettingsGroup(
              children: [
                for (final acc in accounts.accounts)
                  BifuListRow(
                    leading: Avatar(
                      url: acc.session.profile?.avatarUrl ?? '',
                      size: 36,
                    ),
                    title: Text(acc.session.displayName),
                    subtitle: Text(
                      acc.id == activeId
                          ? '当前活跃${acc.session.hasMobileRefreshCredential ? ' · 支持移动端续期' : ' · Cookie 会话'}'
                          : acc.id,
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (acc.id == activeId)
                          GlyphIcon(
                            Glyphs.check,
                            size: 18,
                            color: context.colorScheme.primary,
                          ),
                        IconButton(
                          onPressed: () async {
                            final ok = await showBifuConfirm(
                              context,
                              title: '移除账号「${acc.session.displayName}」？',
                              destructive: true,
                            );
                            if (ok == true) {
                              await accounts.removeAccount(acc.id);
                            }
                          },
                          tooltip: '删除账号',
                          icon: const GlyphIcon(BifuGlyphs.delete, size: 17),
                        ),
                      ],
                    ),
                    onPressed: () async {
                      await accounts.switchAccount(acc.id);
                      if (context.mounted) {
                        showBifuToast(
                          context,
                          '已切换到 ${acc.session.displayName}',
                        );
                      }
                    },
                  ),
              ],
            ),
            const BifuSectionTitle('会话操作'),
            BifuSettingsGroup(
              children: [
                BifuListRow(
                  title: const Text('立即刷新当前账号登录态（移动端续期）'),
                  subtitle: Text(
                    accounts.session.hasMobileRefreshCredential
                        ? '使用 refresh_token 轮换新凭据与 Cookie'
                        : '当前账号缺少移动端 refresh_token，需手机验证码登录获取',
                  ),
                  onPressed: () async {
                    if (!accounts.session.hasMobileRefreshCredential) {
                      showBifuToast(context, '当前账号未绑定移动端续期凭据，请使用手机验证码重新登录');
                      return;
                    }
                    final ok = await accounts.refreshCredentials(force: true);
                    if (!context.mounted) return;
                    if (ok) {
                      try {
                        await context.read<ZhihuRepo>().fetchSelfProfile();
                      } on Object {
                        // ignore
                      }
                      if (context.mounted) {
                        showBifuToast(context, '登录状态刷新成功');
                      }
                    } else {
                      showBifuToast(
                        context,
                        '刷新登录状态失败（或 60 秒冷却中），请稍后重试或重新登录',
                        level: BannerLevel.error,
                      );
                    }
                  },
                ),
                BifuListRow(
                  title: const Text('切换为游客模式'),
                  onPressed: () async {
                    await accounts.switchToGuest();
                    if (context.mounted) showBifuToast(context, '已切换为游客模式');
                  },
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// 评论区样式预览：渲染的就是评论区那个 [CommentTile]，切换后两种排法的差别立刻可见。
class _CommentStylePreview extends StatelessWidget {
  const _CommentStylePreview({required this.style});

  final CommentStyle style;

  static const _author = ZhihuAuthor(id: 'preview-author', name: '知乎用户');
  static const _comment = ZhihuComment(
    id: 'preview-comment',
    contentHtml: '生命、宇宙以及一切问题的答案。',
    plainText: '生命、宇宙以及一切问题的答案。',
    author: _author,
    voteCount: 42,
    childCount: 3,
  );

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Row(
              children: [
                Text(
                  '预览',
                  style: AppTextStyle.footnote
                      .of(context, emphasized: true)
                      .copyWith(color: scheme.onSurfaceVariant),
                ),
                const SizedBox(width: 8),
                Text(
                  style.label,
                  style: AppTextStyle.caption1
                      .of(context)
                      .copyWith(color: scheme.primary),
                ),
              ],
            ),
          ),
          CommentTile(
            comment: _comment,
            onLike: () {},
            onReply: () {},
            onAuthorTap: () {},
          ),
        ],
      ),
    );
  }
}
