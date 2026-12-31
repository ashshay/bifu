import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/settings.dart';
import '../../platform_support.dart';
import '../routes.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';

/// 布局与导航：屏幕形态、底栏样式、滚动显隐与预测性返回。
class SettingsLayoutPage extends StatelessWidget {
  const SettingsLayoutPage({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<BifuSettings>();
    final isM3 = settings.isM3;
    return BifuPage(
      title: '布局与导航',
      body: ListView(
        padding: EdgeInsets.only(
          top: pageTopInset(context) + 4,
          bottom: MediaQuery.paddingOf(context).bottom + 24,
        ),
        children: [
          const BifuSectionTitle('屏幕形态'),
          BifuSettingsGroup(
            children: [
              // 这一行要「开关也点得动、整行也能点开三选一」：`BifuListRow` 自己带
              // `onPressed` 时，里面的 `PressSurface` 会在按下时先抢走点击，尾部开关
              // 永远收不到。所以开关留给 `Switch`，整行的手势留在外面。
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _pickTabletLayout(context, settings),
                child: BifuListRow(
                  leading: const GlyphIcon(SettingsGlyphs.tablet, size: 20),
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
          const BifuSectionTitle('底栏与导航'),
          BifuSettingsGroup(
            children: [
              if (isM3)
                BifuListRow(
                  leading: const GlyphIcon(SettingsGlyphs.dock, size: 20),
                  title: const Text('M3 底栏形态'),
                  subtitle: Text(
                    '当前：${settings.m3DockLayout.label}（Prism 底栏与液态玻璃参数已保留）',
                  ),
                  trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                  onPressed: () => _pickM3DockLayout(context, settings),
                )
              else ...[
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _pickDockLayout(context, settings),
                  child: BifuListRow(
                    leading: const GlyphIcon(SettingsGlyphs.dock, size: 20),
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
                BifuListRow(
                  leading: const GlyphIcon(SettingsGlyphs.glass, size: 20),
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
              ],
              BifuListRow(
                key: const ValueKey('settings-answer-dock-layout'),
                leading: const GlyphIcon(SettingsGlyphs.dock, size: 20),
                title: const Text('回答页底栏样式'),
                subtitle: Text(
                  '当前：${settings.answerDockLayout.label} · ${settings.answerDockLayout.summary}',
                ),
                trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                onPressed: () => _pickAnswerDockLayout(context, settings),
              ),
              BifuListRow(
                key: const ValueKey('settings-custom-nav-bar'),
                leading: const GlyphIcon(SettingsGlyphs.layout, size: 20),
                title: const Text('自定义底部导航栏'),
                subtitle: Text(
                  settings.navBarItems.map((e) => e.label).join(' · '),
                ),
                trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                onPressed: () => openNavBarSettings(context),
              ),
              ListRow(
                leading: const GlyphIcon(BifuGlyphs.person, size: 20),
                title: const Text('底栏「我的」显示头像'),
                subtitle: const Text('关闭后底栏「我的」显示默认图标，不显示用户头像'),
                trailing: Switch(
                  value: settings.profileTabAvatar,
                  onChanged: settings.setProfileTabAvatar,
                ),
              ),
            ],
          ),
          const BifuSectionTitle('滚动显隐'),
          BifuSettingsGroup(
            children: [
              ListRow(
                leading: const GlyphIcon(SettingsGlyphs.layout, size: 20),
                title: const Text('滚动时自动隐藏顶栏'),
                subtitle: const Text('向下浏览时收起顶栏，回滑或到顶时重新出现'),
                trailing: Switch(
                  value: settings.autoHideBars,
                  onChanged: settings.applyAutoHideBars,
                ),
              ),
              ListRow(
                leading: const GlyphIcon(SettingsGlyphs.dock, size: 20),
                title: const Text('滚动时自动隐藏底栏'),
                subtitle: const Text('底栏跟着向下滑走，回滑或到顶时回来；关掉则底栏常驻'),
                trailing: Switch(
                  value: settings.autoHideBottomBar,
                  onChanged: settings.applyAutoHideBottomBar,
                ),
              ),
              ListRow(
                leading: const GlyphIcon(SettingsGlyphs.layout, size: 20),
                title: const Text('顶栏不隐藏'),
                subtitle: const Text('开启后无论怎么滚动，顶栏都常驻（优先于自动隐藏顶栏）'),
                trailing: Switch(
                  value: settings.keepTopBar,
                  onChanged: settings.applyKeepTopBar,
                ),
              ),
            ],
          ),
          if (bifuIsAndroid) ...[
            const BifuSectionTitle('手势'),
            BifuSettingsGroup(
              children: [
                ListRow(
                  leading: const GlyphIcon(
                    SettingsGlyphs.gestureBack,
                    size: 20,
                  ),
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
          ],
        ],
      ),
    );
  }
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
Future<void> _pickTabletLayout(
  BuildContext context,
  BifuSettings settings,
) async {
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

Future<void> _pickM3DockLayout(
  BuildContext context,
  BifuSettings settings,
) async {
  final picked = await showBifuChoices<M3DockLayout>(
    context,
    title: 'M3 底栏形态',
    choices: [
      for (final layout in M3DockLayout.values)
        BifuChoice(
          value: layout,
          label: layout.label,
          subtitle: layout == M3DockLayout.fixed
              ? '默认：与液态玻璃底栏等高，贴底通栏毛玻璃，随字号增高'
              : '与液态玻璃底栏等高的悬浮毛玻璃胶囊（等宽居中对齐，随字号增高）',
          selected: settings.m3DockLayout == layout,
        ),
    ],
  );
  if (picked != null) settings.applyM3DockLayout(picked);
}

Future<void> _pickAnswerDockLayout(
  BuildContext context,
  BifuSettings settings,
) async {
  final picked = await showBifuChoices<AnswerDockLayout>(
    context,
    title: '回答页底栏样式',
    choices: [
      for (final layout in AnswerDockLayout.values)
        BifuChoice(
          value: layout,
          label: layout.label,
          subtitle: layout.summary,
          selected: layout == settings.answerDockLayout,
        ),
    ],
  );
  if (picked != null) await settings.setAnswerDockLayout(picked);
}

Future<void> _pickDockLayout(
  BuildContext context,
  BifuSettings settings,
) async {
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
