import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/settings.dart';
import '../widgets/common.dart';
import '../widgets/glyphs.dart';

/// 自定义首页底部导航栏 / 平板侧栏选项（启用/停用、上下排序、恢复默认）。
class NavBarSettingsPage extends StatelessWidget {
  const NavBarSettingsPage({super.key});

  static Glyph glyphOf(BifuNavItem item) => switch (item) {
    BifuNavItem.home => BifuGlyphs.home,
    BifuNavItem.follow => BifuGlyphs.follow,
    BifuNavItem.discover => BifuGlyphs.explore,
    BifuNavItem.notice => BifuGlyphs.bell,
    BifuNavItem.history => BifuGlyphs.clock,
    BifuNavItem.collections => BifuGlyphs.bookmark,
    BifuNavItem.me => BifuGlyphs.person,
  };

  static String subtitleOf(BifuNavItem item) => switch (item) {
    BifuNavItem.home => '推荐、热榜与日报（固定保留）',
    BifuNavItem.follow => '关注动态、想法、问题与话题',
    BifuNavItem.discover => '热搜与全局搜索',
    BifuNavItem.notice => '评论、赞同、关注与私信通知',
    BifuNavItem.history => '本地与在线浏览历史',
    BifuNavItem.collections => '我的收藏夹列表',
    BifuNavItem.me => '个人主页与设置入口（支持长按切账号）',
  };

  void _move(BifuSettings settings, List<BifuNavItem> current, int i, int dir) {
    final nextIdx = i + dir;
    if (nextIdx < 0 || nextIdx >= current.length) return;
    HapticFeedback.selectionClick();
    final updated = List<BifuNavItem>.from(current);
    final moved = updated.removeAt(i);
    updated.insert(nextIdx, moved);
    settings.applyNavBarItems(updated);
  }

  void _remove(BifuSettings settings, List<BifuNavItem> current, int i) {
    final item = current[i];
    if (item.pinned || current.length <= minNavBarItems) return;
    HapticFeedback.selectionClick();
    final updated = List<BifuNavItem>.from(current)..removeAt(i);
    settings.applyNavBarItems(updated);
  }

  void _add(BifuSettings settings, List<BifuNavItem> current, BifuNavItem item) {
    if (current.contains(item) || current.length >= maxNavBarItems) return;
    HapticFeedback.selectionClick();
    settings.applyNavBarItems([...current, item]);
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<BifuSettings>();
    final active = settings.navBarItems;
    final available = [
      for (final item in BifuNavItem.values)
        if (!active.contains(item)) item,
    ];
    final canRemove = active.length > minNavBarItems;
    final canAdd = active.length < maxNavBarItems;
    final scheme = context.colorScheme;

    return BifuPage(
      title: '自定义底部导航栏',
      actions: [
        TextButton(
          onPressed: () {
            HapticFeedback.selectionClick();
            settings.resetNavBarItems();
            showBifuToast(context, '已恢复默认导航栏');
          },
          child: const Text('恢复默认'),
        ),
      ],
      body: ListView(
        padding: EdgeInsets.only(
          top: pageTopInset(context) + 4,
          bottom: MediaQuery.paddingOf(context).bottom + 24,
        ),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 4, 18, 6),
            child: Text(
              '已启用 ${active.length}/$maxNavBarItems 项 · 至少保留 $minNavBarItems 项，首页固定保留，调整立即生效（手机底栏与平板侧栏同步）。',
              style: AppTextStyle.caption1
                  .of(context)
                  .copyWith(color: scheme.onSurfaceVariant, height: 1.4),
            ),
          ),
          const BifuSectionTitle('已启用'),
          BifuSettingsGroup(
            children: [
              for (var i = 0; i < active.length; i++)
                ListRow(
                  key: ValueKey('nav-active-${active[i].key}'),
                  leading: GlyphIcon(glyphOf(active[i]), size: 20),
                  title: Text(active[i].label),
                  subtitle: Text(subtitleOf(active[i])),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        key: ValueKey('nav-up-${active[i].key}'),
                        tooltip: '上移',
                        onPressed: i == 0
                            ? null
                            : () => _move(settings, active, i, -1),
                        icon: const RotatedBox(
                          quarterTurns: 2,
                          child: GlyphIcon(Glyphs.chevronDown, size: 18),
                        ),
                      ),
                      IconButton(
                        key: ValueKey('nav-down-${active[i].key}'),
                        tooltip: '下移',
                        onPressed: i == active.length - 1
                            ? null
                            : () => _move(settings, active, i, 1),
                        icon: const GlyphIcon(Glyphs.chevronDown, size: 18),
                      ),
                      if (active[i].pinned)
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 6),
                          child: BifuTag(label: '固定'),
                        )
                      else
                        IconButton(
                          key: ValueKey('nav-remove-${active[i].key}'),
                          tooltip: '移除',
                          onPressed: canRemove
                              ? () => _remove(settings, active, i)
                              : null,
                          icon: GlyphIcon(
                            Glyphs.close,
                            size: 18,
                            color: canRemove
                                ? scheme.error
                                : scheme.onSurfaceVariant.withValues(alpha: 0.35),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
          if (available.isNotEmpty) ...[
            const BifuSectionTitle('可添加'),
            BifuSettingsGroup(
              children: [
                for (final item in available)
                  ListRow(
                    key: ValueKey('nav-avail-${item.key}'),
                    leading: GlyphIcon(glyphOf(item), size: 20),
                    title: Text(item.label),
                    subtitle: Text(subtitleOf(item)),
                    trailing: TextButton(
                      key: ValueKey('nav-add-${item.key}'),
                      onPressed: canAdd
                          ? () => _add(settings, active, item)
                          : null,
                      child: const Text('添加'),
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
