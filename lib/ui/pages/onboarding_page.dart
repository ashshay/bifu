import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/account_store.dart';
import '../../data/models.dart';
import '../../data/settings.dart';
import '../../platform_support.dart';
import '../routes.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/feed_card.dart';
import '../widgets/glyphs.dart';

/// Bifu 2.0 MD Glass 全员统一 4 屏欢迎页与首次使用指南。
class OnboardingPage extends StatelessWidget {
  const OnboardingPage({super.key, this.onCompleted, this.isModal = false});

  final VoidCallback? onCompleted;
  final bool isModal;

  void _finish(BuildContext context, BifuSettings settings) {
    settings.applyV2WelcomeShown(true);
    if (onCompleted != null) {
      onCompleted!();
    } else if (isModal) {
      Navigator.of(context).maybePop();
    }
  }

  void _skip(
    BuildContext context,
    BifuSettings settings,
    UiStyle initialStyle,
  ) {
    // 跳过时严格保持进入前的风格（新装/1.x 升级默认 Prism），永不反复弹出。
    if (!isModal && settings.uiStyle != initialStyle) {
      settings.applyUiStyle(initialStyle);
    }
    _finish(context, settings);
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<BifuSettings>();
    final accounts = context.watch<AccountStore>();
    final dark = context.isDark;
    final initialStyle = isModal ? settings.uiStyle : UiStyle.prism;

    final colorStyleOptions = settings.isM3
        ? const [
            (ColorStyle.expressive, 'Expressive'),
            (ColorStyle.fidelity, '品牌保真'),
            (ColorStyle.vivid, '鲜明'),
            (ColorStyle.tinted, '微染'),
            (ColorStyle.soft, '柔和'),
            (ColorStyle.monochrome, '单色'),
          ]
        : const [
            (ColorStyle.soft, '柔和'),
            (ColorStyle.vivid, '鲜明'),
            (ColorStyle.tinted, '微染'),
            (ColorStyle.monochrome, '单色'),
          ];

    final accentOptions = <OnboardingAccentOption>[
      for (final preset in accentPresets.take(6))
        OnboardingAccentOption(
          value: preset.argb,
          label: preset.argb == 0
              ? (bifuIsIOS ? '知乎蓝' : '壁纸取色')
              : preset.label,
          color: Color(accentArgbAt(preset.argb, dark: dark)),
          isCycle: preset.argb == accentHueCycle,
        ),
    ];

    const destinations = [
      NavigationDockDestination(glyph: BifuGlyphs.home, label: '首页'),
      NavigationDockDestination(glyph: BifuGlyphs.follow, label: '关注'),
      NavigationDockDestination(glyph: BifuGlyphs.explore, label: '发现'),
      NavigationDockDestination(glyph: BifuGlyphs.person, label: '我的'),
    ];

    return OnboardingFlow(
      appName: 'Bifu',
      appIcon: const BifuAppIcon(size: 68),
      currentStyle: settings.uiStyle,
      onStyleChanged: settings.applyUiStyle,
      darkMode: settings.darkMode,
      onDarkModeChanged: settings.applyDarkMode,
      pureBlack: settings.pureBlack,
      onPureBlackChanged: settings.applyPureBlack,
      accentColor: settings.accentColor,
      accentOptions: accentOptions,
      onAccentChanged: settings.applyAccentColor,
      colorStyle: settings.activeColorStyle,
      colorStyleOptions: colorStyleOptions,
      onColorStyleChanged: settings.applyActiveColorStyle,
      isLoggedIn: accounts.isLoggedIn,
      sampleCardBuilder: (_) => const BifuSampleFeedCard(),
      previewDestinations: destinations,
      highlights: const [
        OnboardingHighlight(
          icon: Glyphs.sparkles,
          title: 'Material 3 Expressive',
          subtitle: '动态色阶、分段圆角卡片、Tonal 赞同胶囊与弹性交互',
        ),
        OnboardingHighlight(
          icon: Glyphs.palette,
          title: 'AMOLED 纯黑与高对比',
          subtitle: '双风格皆可开启纯黑深色与无障碍对比度',
        ),
        OnboardingHighlight(
          icon: BifuGlyphs.edit,
          title: '预测性返回与高效阅读',
          subtitle: '原生预测性返回手势 + 问答写回答 FAB 与沉浸长文排版',
        ),
      ],
      tips: const [
        OnboardingTipCard(
          icon: BifuGlyphs.home,
          title: '底栏效率手势',
          description: '单击当前栏回顶，双击首页刷新，长按「我的」快速切号。',
        ),
        OnboardingTipCard(
          icon: Glyphs.tune,
          title: '排版与个性自由',
          description: '支持自定义背景图与 Monet 取色、5 分类独立字号字重、卡片/融合双评论样式与滚动自动隐藏。',
        ),
        OnboardingTipCard(
          icon: BifuGlyphs.tablet,
          title: '平板双栏 · 沉浸长文阅读 · 过滤净化',
          description: '平板/横屏自动切左侧栏 + 可拖拽双栏；支持正文行高、段间距与沉浸阅读，以及关键词/正则过滤与通知中心。',
        ),
      ],
      onSkip: () => _skip(context, settings, initialStyle),
      onFinish: () => _finish(context, settings),
      onLoginFirst: () {
        settings.applyV2WelcomeShown(true);
        if (onCompleted != null) {
          onCompleted!();
        } else if (isModal) {
          Navigator.of(context).maybePop();
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted) {
            unawaited(
              Future<void>.microtask(() {
                if (context.mounted) openLogin(context);
              }),
            );
          }
        });
      },
    );
  }
}

/// 欢迎页与「MD Glass 界面风格」子页共用的真实知乎问答样板卡片。
class BifuSampleFeedCard extends StatelessWidget {
  const BifuSampleFeedCard({super.key});

  static const ZhihuFeedItem _sampleItem = ZhihuFeedItem(
    stableKey: 'preview-md-glass-answer',
    type: ZhihuItemType.answer,
    id: 200001,
    questionId: 200000,
    title: '如何在保留经典液态玻璃质感的同时引入 Material 3 Expressive？',
    excerpt: '轻点下方风格卡，即时感受 Prism 液态玻璃与 Material 3 Expressive 在色彩阶梯、卡片圆角与赞同胶囊上的视觉差异。',
    author: ZhihuAuthor(
      id: 'preview-author',
      urlToken: 'bifu-preview',
      name: 'Bifu 设计预览',
      badgeText: 'MD Glass 2.0',
    ),
    voteupCount: 1280,
    commentCount: 64,
    voteState: VoteState.up,
  );

  @override
  Widget build(BuildContext context) {
    return ZhihuFeedCard(
      item: _sampleItem,
      onTap: () {},
      onVote: (_) {},
      onCommentTap: () {},
    );
  }
}
