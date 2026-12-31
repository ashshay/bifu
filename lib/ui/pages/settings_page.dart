import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/account_store.dart';
import '../../data/custom_images.dart';
import '../../data/filter_engine.dart';
import '../../data/font_scale.dart';
import '../../data/notice_center.dart';
import '../../data/settings.dart';
import '../../data/update.dart';
import '../../data/update_controller.dart';
import '../routes.dart';
import '../settings_index.dart';
import '../widgets/common.dart';
import '../widgets/donation_dialog.dart';
import '../widgets/remote_image.dart';
import 'community_group_page.dart'
    show communityGroupName, communityGroupNumber;

/// 设置总入口页：顶部账号卡 + 四组语义入口 + 关键词 / 拼音首字母搜索直达。
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final TextEditingController _search = TextEditingController();
  bool _searching = false;
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _closeSearch() {
    _search.clear();
    setState(() {
      _searching = false;
      _query = '';
    });
  }

  List<Widget> _buildSearchResults(BuildContext context, ColorScheme scheme) {
    final hits = searchSettingsIndex(_query);
    if (_query.trim().isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 28),
          child: Text(
            '支持中文、别名或拼音首字母搜索，如「行高 / hj」「平板 / pbms」「无图 / wt」「备份 / bf」「更新 / gx」。',
            style: AppTextStyle.footnote
                .of(context)
                .copyWith(color: scheme.onSurfaceVariant),
          ),
        ),
      ];
    }
    if (hits.isEmpty) {
      return const [
        Padding(
          padding: EdgeInsets.symmetric(vertical: 42),
          child: BifuEmpty(
            title: '没有匹配的设置项',
            message: '换个关键词或拼音首字母试试',
            icon: SettingsGlyphs.settings,
          ),
        ),
      ];
    }
    return [
      BifuSectionTitle('匹配结果（${hits.length} 项）'),
      BifuSettingsGroup(
        children: [
          for (final entry in hits)
            BifuListRow(
              leading: BifuTag(label: entry.section),
              title: Text(entry.title),
              subtitle: Text(
                entry.subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
              onPressed: () => entry.onOpen(context),
            ),
        ],
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<BifuSettings>();
    final accounts = context.watch<AccountStore>();
    final filter = context.watch<FilterEngine>();
    final notices = context.watch<NoticeCenter>();
    final updater = context.watch<UpdateController>();
    final scheme = context.colorScheme;

    final searchActions = _searching
        ? [TextButton(onPressed: _closeSearch, child: const Text('取消'))]
        : [
            IconButton(
              key: const ValueKey('settings-search-button'),
              onPressed: () => setState(() => _searching = true),
              tooltip: '搜索设置',
              icon: const GlyphIcon(Glyphs.search, size: 20),
            ),
          ];

    final bodyChildren = _searching
        ? _buildSearchResults(context, scheme)
        : <Widget>[
            _SettingsAccountCard(accounts: accounts),
            const SizedBox(height: 4),
            const BifuSectionTitle('外观与布局'),
            BifuSettingsGroup(
              children: [
                BifuListRow(
                  leading: const GlyphIcon(SettingsGlyphs.appearance, size: 20),
                  title: const Text('主题与外观'),
                  subtitle: Text(_themeSummary(settings)),
                  trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                  onPressed: () => openUiStyleSettings(context),
                ),
                BifuListRow(
                  leading: const GlyphIcon(SettingsGlyphs.wallpaper, size: 20),
                  title: const Text('背景与头图'),
                  subtitle: Text(_backgroundSummary(settings)),
                  trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                  onPressed: () => openBackgroundSettings(context),
                ),
                BifuListRow(
                  leading: const GlyphIcon(SettingsGlyphs.typography, size: 20),
                  title: const Text('字体与排版'),
                  subtitle: Text(_fontSummary(settings)),
                  trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                  onPressed: () => openFontSettings(context),
                ),
                BifuListRow(
                  leading: const GlyphIcon(SettingsGlyphs.layout, size: 20),
                  title: const Text('布局与导航'),
                  subtitle: Text(_layoutSummary(settings)),
                  trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                  onPressed: () => openSettingsLayout(context),
                ),
              ],
            ),
            const BifuSectionTitle('内容与体验'),
            BifuSettingsGroup(
              children: [
                BifuListRow(
                  leading: const GlyphIcon(SettingsGlyphs.reading, size: 20),
                  title: const Text('浏览与显示'),
                  subtitle: Text(_browseSummary(settings)),
                  trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                  onPressed: () => openSettingsBrowse(context),
                ),
                BifuListRow(
                  leading: const GlyphIcon(
                    SettingsGlyphs.commentStyle,
                    size: 20,
                  ),
                  title: const Text('评论区样式'),
                  subtitle: Text(_commentSummary(settings)),
                  trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                  onPressed: () => openSettingsComment(context),
                ),
                BifuListRow(
                  leading: const GlyphIcon(
                    SettingsGlyphs.interaction,
                    size: 20,
                  ),
                  title: const Text('互动与习惯'),
                  subtitle: Text(_interactionSummary(settings)),
                  trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                  onPressed: () => openSettingsInteraction(context),
                ),
                BifuListRow(
                  leading: const GlyphIcon(SettingsGlyphs.shield, size: 20),
                  title: const Text('屏蔽与净化'),
                  subtitle: Text(
                    '${filter.keywords.length} 条关键词 · ${filter.users.length} 名用户 · 本次已过滤 ${filter.sessionFilteredCount} 条',
                  ),
                  trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                  onPressed: () => openBlocklist(context),
                ),
              ],
            ),
            const BifuSectionTitle('通知与数据'),
            BifuSettingsGroup(
              children: [
                BifuListRow(
                  leading: const GlyphIcon(
                    SettingsGlyphs.notification,
                    size: 20,
                  ),
                  title: const Text('通知与提醒'),
                  subtitle: Text(_noticeSummary(notices, settings)),
                  trailing: notices.unreadCount > 0
                      ? BifuTag(
                          label: '${notices.unreadCount}',
                          color: scheme.error,
                        )
                      : const GlyphIcon(Glyphs.chevronForward, size: 16),
                  onPressed: () => openSettingsNotice(context),
                ),
                BifuListRow(
                  leading: const GlyphIcon(SettingsGlyphs.storage, size: 20),
                  title: const Text('数据、缓存与网络'),
                  subtitle: const Text('备份与恢复 · 图片缓存清理 · 网络诊断'),
                  trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                  onPressed: () => openSettingsData(context),
                ),
              ],
            ),
            const BifuSectionTitle('系统与关于'),
            BifuSettingsGroup(
              children: [
                BifuListRow(
                  leading: const GlyphIcon(SettingsGlyphs.update, size: 20),
                  title: const Text('应用更新'),
                  subtitle: Text(_updateSummary(updater)),
                  trailing: updater.isActive
                      ? BifuTag(label: '新', color: scheme.error)
                      : const GlyphIcon(Glyphs.chevronForward, size: 16),
                  onPressed: () => openSettingsUpdate(context),
                ),
                BifuListRow(
                  leading: const GlyphIcon(SettingsGlyphs.about, size: 20),
                  title: const Text('关于 Bifu'),
                  subtitle: const Text('版本与开源协议 · 项目主页 · 重温 2.0 欢迎页'),
                  trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                  onPressed: () => openAbout(context),
                ),
                BifuListRow(
                  leading: const GlyphIcon(SettingsGlyphs.support, size: 20),
                  title: const Text('捐赠与支持'),
                  subtitle: const Text('赞赏码 · 自愿赠予，感谢支持'),
                  trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                  onPressed: () => showDonationDialog(context),
                ),
                BifuListRow(
                  leading: const GlyphIcon(ActionGlyphs.people, size: 20),
                  title: const Text('软件交流群'),
                  subtitle: const Text(
                    '$communityGroupName · 群号 $communityGroupNumber · 点击查看与复制',
                  ),
                  trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                  onPressed: () => openCommunityGroup(context),
                ),
              ],
            ),
          ];

    return BifuPage(
      title: '设置',
      actions: searchActions,
      body: _searching
          ? Column(
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    14,
                    pageTopInset(context),
                    14,
                    8,
                  ),
                  child: SearchField(
                    controller: _search,
                    autofocus: true,
                    hintText: '搜索设置项 / 拼音首字母',
                    onChanged: (v) => setState(() => _query = v),
                    onSubmitted: () => setState(() => _query = _search.text),
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.only(
                      top: 4,
                      bottom: MediaQuery.paddingOf(context).bottom + 24,
                    ),
                    children: bodyChildren,
                  ),
                ),
              ],
            )
          : ListView(
              padding: EdgeInsets.only(
                top: pageTopInset(context) + 4,
                bottom: MediaQuery.paddingOf(context).bottom + 24,
              ),
              children: bodyChildren,
            ),
    );
  }
}

class _SettingsAccountCard extends StatelessWidget {
  const _SettingsAccountCard({required this.accounts});

  final AccountStore accounts;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final profile = accounts.session.profile;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: BifuCard(
        padding: EdgeInsets.zero,
        onPressed: () => openAccounts(context),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              if (accounts.isLoggedIn)
                Avatar(url: profile?.avatarUrl ?? '', size: 48)
              else
                Container(
                  width: 48,
                  height: 48,
                  alignment: Alignment.center,
                  decoration: ShapeDecoration(
                    color: scheme.primaryContainer,
                    shape: styleShape(context, AppCorner.lg),
                  ),
                  child: GlyphIcon(
                    SettingsGlyphs.account,
                    size: 25,
                    color: scheme.onPrimaryContainer,
                  ),
                ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      accounts.isLoggedIn
                          ? accounts.session.displayName
                          : '登录知乎账号',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.headline.of(context),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      accounts.isLoggedIn
                          ? '已保存 ${accounts.accounts.length} 个账号${accounts.session.hasMobileRefreshCredential ? ' · 支持自动续期' : ''}'
                          : '当前为游客模式，点此登录或管理多账号',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.caption1
                          .of(context)
                          .copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              GlyphIcon(
                Glyphs.chevronForward,
                size: 16,
                color: scheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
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

String _themeSummary(BifuSettings settings) {
  final styleName = settings.isM3 ? 'Material 3 Expressive' : 'Prism 液态玻璃';
  final darkName = switch (settings.darkMode) {
    1 => '浅色',
    2 => '深色',
    _ => '跟随系统',
  };
  final colorName = switch (settings.activeColorStyle) {
    ColorStyle.vivid => '鲜明',
    ColorStyle.tinted => '微染',
    ColorStyle.soft => '柔和',
    ColorStyle.monochrome => '单色',
    ColorStyle.expressive => 'Expressive',
    ColorStyle.fidelity => '品牌保真',
  };
  return '$styleName · $darkName · $colorName · 圆角 ${(settings.cornerScale * 100).round()}%';
}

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

String _layoutSummary(BifuSettings settings) {
  final tablet = switch (settings.tabletLayout) {
    TabletLayout.auto => '跟随屏幕',
    TabletLayout.tablet => '总是平板',
    TabletLayout.phone => '总是手机',
  };
  final dock = settings.isM3
      ? 'M3 ${settings.m3DockLayout.label}'
      : settings.dockLayout.label;
  return '$tablet · $dock · ${settings.topBarHidesOnScroll ? '顶栏自动隐藏' : '顶栏常驻'}';
}

String _browseSummary(BifuSettings settings) {
  final recommend = switch (settings.recommendMode) {
    RecommendMode.web => 'Web 签名推荐',
    RecommendMode.android => 'Android 客户端推荐',
    RecommendMode.mixed => '混合推荐',
  };
  return '$recommend · 正文${settings.answerBodyStyle.label} · '
      '${settings.imageLoadMode.label}'
      '${settings.immersiveReading ? ' · 沉浸式阅读' : ''}';
}

String _commentSummary(BifuSettings settings) =>
    '${settings.commentStyle.label} · '
    '${settings.commentThreaded ? '线程楼中楼' : '平铺楼中楼'} · 点击切换并实时预览';

String _interactionSummary(BifuSettings settings) {
  final sort = settings.commentSortDefault == 'ts' ? '最新' : '热度';
  final doubleTap = switch (settings.doubleTapAction) {
    DoubleTapAction.none => '无操作',
    DoubleTapAction.voteUp => '赞同',
    DoubleTapAction.openComments => '看评论',
  };
  return '双击$doubleTap · 评论$sort排序${settings.incognitoReading ? ' · 无痕阅读' : ''}';
}

String _noticeSummary(NoticeCenter center, BifuSettings settings) {
  final enabled = <String>[
    if (settings.notifyComments) '评论',
    if (settings.notifyLikes) '赞同',
    if (settings.notifyFollows) '关注',
    if (settings.notifyMessages) '消息',
    if (settings.notifyFavorites) '收藏',
  ];
  final unread = center.unreadCount;
  final prefix = unread > 0 ? '$unread 条未读 · ' : '';
  final kinds = enabled.isEmpty ? '提醒已全部关闭' : enabled.join(' / ');
  return '$prefix$kinds · ${settings.notifyInterval.label}';
}

String _updateSummary(UpdateController updater) {
  if (updater.isActive) return updater.statusText;
  return '${Updater.versionLabel} · 检查更新与安装包管理';
}
