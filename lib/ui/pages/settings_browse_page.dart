import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/settings.dart';
import '../widgets/common.dart';

/// 浏览与显示：首页推荐源、游客推荐、刷新策略、沉浸式阅读、跳过已读与图片加载模式。
class SettingsBrowsePage extends StatelessWidget {
  const SettingsBrowsePage({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<BifuSettings>();
    return BifuPage(
      title: '浏览与显示',
      body: ListView(
        padding: EdgeInsets.only(
          top: pageTopInset(context) + 4,
          bottom: MediaQuery.paddingOf(context).bottom + 24,
        ),
        children: [
          const BifuSectionTitle('首页信息流'),
          BifuSettingsGroup(
            children: [
              BifuListRow(
                leading: const GlyphIcon(SettingsGlyphs.reading, size: 20),
                title: const Text('首页推荐源'),
                trailing: Text(_recommendLabel(settings.recommendMode)),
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
                leading: const GlyphIcon(SettingsGlyphs.incognito, size: 20),
                title: const Text('游客模式推荐（防信息茧房）'),
                subtitle: const Text('仅首页推荐不使用登录 Cookie，互动仍走当前账号'),
                trailing: Switch(
                  value: settings.guestRecommend,
                  onChanged: settings.setGuestRecommend,
                ),
              ),
              ListRow(
                leading: const GlyphIcon(SettingsGlyphs.update, size: 20),
                title: const Text('刷新时保留旧帖'),
                subtitle: const Text('下拉刷新有新内容时保留未看完的旧列表'),
                trailing: Switch(
                  value: settings.feedKeepOldOnRefresh,
                  onChanged: (v) => settings.setFeedKeepOldOnRefresh(v),
                ),
              ),
            ],
          ),
          const BifuSectionTitle('阅读显示'),
          BifuSettingsGroup(
            children: [
              BifuListRow(
                key: const ValueKey('settings-answer-body-style'),
                leading: const GlyphIcon(SettingsGlyphs.reading, size: 20),
                title: const Text('回答正文样式'),
                subtitle: Text(
                  '当前：${settings.answerBodyStyle.label} · ${settings.answerBodyStyle.summary}',
                ),
                trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                onPressed: () async {
                  final picked = await showBifuChoices<AnswerBodyStyle>(
                    context,
                    title: '回答正文样式',
                    choices: [
                      for (final style in AnswerBodyStyle.values)
                        BifuChoice(
                          value: style,
                          label: style.label,
                          subtitle: style.summary,
                          selected: settings.answerBodyStyle == style,
                        ),
                    ],
                  );
                  if (picked != null) {
                    await settings.setAnswerBodyStyle(picked);
                  }
                },
              ),
              ListRow(
                leading: const GlyphIcon(SettingsGlyphs.reading, size: 20),
                title: const Text('沉浸式阅读'),
                subtitle: const Text('隐藏回答页顶栏与底部浮动操作栏'),
                trailing: Switch(
                  value: settings.immersiveReading,
                  onChanged: (v) => settings.setImmersiveReading(v),
                ),
              ),
              ListRow(
                leading: const GlyphIcon(SettingsGlyphs.reading, size: 20),
                title: const Text('切换下一回答自动跳过已读'),
                subtitle: const Text('连着读同一问题时自动跳过读过的回答'),
                trailing: Switch(
                  value: settings.skipReadAnswers,
                  onChanged: (v) => settings.setSkipReadAnswers(v),
                ),
              ),
              BifuListRow(
                leading: const GlyphIcon(SettingsGlyphs.mediaSaver, size: 20),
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
            ],
          ),
        ],
      ),
    );
  }
}

String _recommendLabel(RecommendMode mode) => switch (mode) {
  RecommendMode.web => 'Web 签名推荐',
  RecommendMode.android => 'Android 客户端推荐',
  RecommendMode.mixed => '混合推荐',
};
