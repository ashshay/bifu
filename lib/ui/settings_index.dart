import 'package:flutter/widgets.dart';

import 'routes.dart';
import 'widgets/donation_dialog.dart';

/// 设置页搜索索引条目：支持中文标题、分组、说明、常用别名与拼音首字母匹配。
class SettingsSearchEntry {
  const SettingsSearchEntry({
    required this.title,
    required this.section,
    required this.subtitle,
    required this.keywords,
    required this.onOpen,
  });

  final String title;
  final String section;
  final String subtitle;
  final List<String> keywords;
  final void Function(BuildContext context) onOpen;

  bool matches(String rawQuery) {
    final q = rawQuery.trim().toLowerCase();
    if (q.isEmpty) return false;
    final parts = q.split(RegExp(r'\s+')).where((e) => e.isNotEmpty);
    final haystack = [
      title,
      section,
      subtitle,
      ...keywords,
    ].join(' ').toLowerCase();
    return parts.every(haystack.contains);
  }
}

/// 全部二级设置细项的中文 + 别名 + 拼音首字母索引。
///
/// 每个条目都会跳到「包含该项的二级页」，不做行级滚动定位；这样即使以后
/// 二级页内部顺序调整，搜索入口也不会失效。
const List<SettingsSearchEntry> settingsSearchIndex = [
  // ---------------------------------------------------------------------------
  // 外观与布局 → 主题与外观（UiStyleSettingsPage）
  // ---------------------------------------------------------------------------
  SettingsSearchEntry(
    title: '主题与外观',
    section: '外观与布局',
    subtitle: 'Prism 液态玻璃 / Material 3 Expressive 双风格、深浅色、纯黑、配色、圆角与动效',
    keywords: [
      'zt',
      'ys',
      'wg',
      'mdglass',
      'm3',
      'prism',
      '主题',
      '外观',
      '界面风格',
      '风格',
      '双风格',
      '液态玻璃',
    ],
    onOpen: openUiStyleSettings,
  ),
  SettingsSearchEntry(
    title: '深色模式',
    section: '主题与外观',
    subtitle: '跟随系统 / 浅色 / 深色 三态切换',
    keywords: ['sm', 'ss', 'qs', '深色', '浅色', '跟随系统', '暗黑', '夜间', '主题'],
    onOpen: openUiStyleSettings,
  ),
  SettingsSearchEntry(
    title: '主题强调色',
    section: '主题与外观',
    subtitle: '选择整套界面的主强调色；iOS 默认使用知乎蓝',
    keywords: ['zt', 'qzd', 'ys', '强调色', '主题色', '强调', '颜色', '换色'],
    onOpen: openUiStyleSettings,
  ),
  SettingsSearchEntry(
    title: '自定义调色盘',
    section: '主题与外观',
    subtitle: '自己调任意强调色并收藏成常用色板',
    keywords: ['zdy', 'tsb', 'sp', '调色盘', '色板', '收藏', '自定义颜色', '强调色'],
    onOpen: openSettingsPalette,
  ),
  SettingsSearchEntry(
    title: '配色风格',
    section: '主题与外观',
    subtitle: '鲜明 / 微染 / 柔和 / 单色；M3 另有表现力与品牌保真',
    keywords: ['ps', 'fg', '配色', '风格', '鲜明', '微染', '柔和', '单色', '保真', '表现力'],
    onOpen: openUiStyleSettings,
  ),
  SettingsSearchEntry(
    title: 'AMOLED 纯黑深色',
    section: '主题与外观',
    subtitle: '深色模式下启用纯黑背景与分层容器（Prism 与 M3 共享）',
    keywords: ['ch', 'amoled', '纯黑', '黑色', '深色', '纯黑模式'],
    onOpen: openUiStyleSettings,
  ),
  SettingsSearchEntry(
    title: '对比度档位',
    section: '主题与外观',
    subtitle: '标准 / 中等 / 高对比度，双风格共享',
    keywords: ['dbd', 'db', '对比度', '对比', '无障碍', '可读性'],
    onOpen: openUiStyleSettings,
  ),
  SettingsSearchEntry(
    title: '液态玻璃档位',
    section: '主题与外观',
    subtitle: '关闭 / 标准 / 超高，顶栏与底栏共用',
    keywords: ['yt', 'bl', '档位', '液态玻璃', '玻璃', '折射'],
    onOpen: openUiStyleSettings,
  ),
  SettingsSearchEntry(
    title: '顶栏毛玻璃模糊',
    section: '主题与外观',
    subtitle: '顶栏与玻璃面的实时模糊开关',
    keywords: ['db', 'mh', '模糊', '毛玻璃', '顶栏', '玻璃', '模糊效果'],
    onOpen: openUiStyleSettings,
  ),
  SettingsSearchEntry(
    title: '顶栏玻璃描边',
    section: '主题与外观',
    subtitle: '暗色模式下顶栏下沿的一圈亮边',
    keywords: ['db', 'mb', '描边', '顶栏', '玻璃', '边线'],
    onOpen: openUiStyleSettings,
  ),
  SettingsSearchEntry(
    title: 'M3 毛玻璃透明',
    section: '主题与外观',
    subtitle: 'M3 顶栏 / 底栏 / 弹窗 / 弹层的透明度和磨砂模糊度',
    keywords: ['m3', 'mh', '毛玻璃', '透明', '模糊', '不透明度', '预设', '玻璃', '色调'],
    onOpen: openUiStyleSettings,
  ),
  SettingsSearchEntry(
    title: '界面圆角',
    section: '主题与外观',
    subtitle: '全局圆角比例滑杆，0% 为直角',
    keywords: ['yj', 'ym', '圆角', '直角', '形状', '圆角比例'],
    onOpen: openUiStyleSettings,
  ),
  SettingsSearchEntry(
    title: '减少界面动效',
    section: '主题与外观',
    subtitle: '页面转场、底栏弹簧、刷新、横幅与液态玻璃过渡改为即时切换',
    keywords: ['jd', 'dx', '动效', '动画', '减少', '转场', '弱动画'],
    onOpen: openUiStyleSettings,
  ),

  // ---------------------------------------------------------------------------
  // 外观与布局 → 背景与头图（BackgroundSettingsPage）
  // ---------------------------------------------------------------------------
  SettingsSearchEntry(
    title: '背景与头图',
    section: '外观与布局',
    subtitle: '全局背景图、模糊度与 Monet 取色；个人页本地头图',
    keywords: [
      'bj',
      'tt',
      'mh',
      'qt',
      '背景',
      '头图',
      '壁纸',
      '封面',
      '模糊',
      '取色',
      '背景图',
    ],
    onOpen: openBackgroundSettings,
  ),
  SettingsSearchEntry(
    title: '自定义背景',
    section: '背景与头图',
    subtitle: '从相册选择整页背景图，可调模糊度与 Monet 取色',
    keywords: ['zdy', 'bj', '背景', '背景图', '壁纸', '模糊', 'monet', '取色'],
    onOpen: openBackgroundSettings,
  ),
  SettingsSearchEntry(
    title: '个人页头图',
    section: '背景与头图',
    subtitle: '为自己的主页更换本地头图，仅本机生效、不同步到知乎',
    keywords: ['gr', 'tt', '个人页', '头图', '主页', '封面', '个人主页'],
    onOpen: openBackgroundSettings,
  ),

  // ---------------------------------------------------------------------------
  // 外观与布局 → 字体与排版（FontSettingsPage）
  // ---------------------------------------------------------------------------
  SettingsSearchEntry(
    title: '字体与排版',
    section: '外观与布局',
    subtitle: '全局缩放、阅读行高与段间距、标题 / 答主名 / 正文 / 评论 / 楼中楼分类微调',
    keywords: ['zt', 'ys', '字体', '排版', '字号', '行高', '行距', '段间距', '字重', '缩放'],
    onOpen: openFontSettings,
  ),
  SettingsSearchEntry(
    title: '全局缩放',
    section: '字体与排版',
    subtitle: '整体字号缩放 85%–130%',
    keywords: ['qj', 'sf', '全局', '缩放', '字号', '整体'],
    onOpen: openFontSettings,
  ),
  SettingsSearchEntry(
    title: '正文行高',
    section: '字体与排版',
    subtitle: '1.35–2.10 行高滑杆，与排版预览联动',
    keywords: ['hg', 'hj', 'zw', '行高', '行距', '正文', '段距'],
    onOpen: openFontSettings,
  ),
  SettingsSearchEntry(
    title: '正文段间距',
    section: '字体与排版',
    subtitle: '6–24 dp 段落间距滑杆',
    keywords: ['dj', 'zw', '段间距', '段落', '间距', '正文'],
    onOpen: openFontSettings,
  ),
  SettingsSearchEntry(
    title: '分类字号微调',
    section: '字体与排版',
    subtitle: '标题 / 答主名 / 正文 / 评论 / 楼中楼 的字号与字重',
    keywords: ['fl', 'zt', 'zh', '分类', '微调', '字号', '字重', '粗细'],
    onOpen: openFontSettings,
  ),
  SettingsSearchEntry(
    title: '标题字号',
    section: '字体与排版',
    subtitle: '问题标题与信息流标题的独立字号',
    keywords: ['bt', 'zh', '标题', '字号', '问题标题'],
    onOpen: openFontSettings,
  ),
  SettingsSearchEntry(
    title: '答主名字号',
    section: '字体与排版',
    subtitle: '答主名与作者名的独立字号',
    keywords: ['dz', 'zh', '答主', '作者', '字号'],
    onOpen: openFontSettings,
  ),
  SettingsSearchEntry(
    title: '正文字号',
    section: '字体与排版',
    subtitle: '回答与文章正文的独立字号',
    keywords: ['zw', 'zh', '正文', '字号'],
    onOpen: openFontSettings,
  ),
  SettingsSearchEntry(
    title: '评论字号',
    section: '字体与排版',
    subtitle: '评论区文字的独立字号',
    keywords: ['pl', 'zh', '评论', '字号'],
    onOpen: openFontSettings,
  ),
  SettingsSearchEntry(
    title: '楼中楼字号',
    section: '字体与排版',
    subtitle: '楼中楼回复的独立字号',
    keywords: ['lzl', 'zh', '楼中楼', '字号', '回复'],
    onOpen: openFontSettings,
  ),

  // ---------------------------------------------------------------------------
  // 外观与布局 → 布局与导航（SettingsLayoutPage）
  // ---------------------------------------------------------------------------
  SettingsSearchEntry(
    title: '布局与导航',
    section: '外观与布局',
    subtitle: '平板模式、底栏样式 / 液态玻璃 / M3 底栏形态、底栏头像、滚动显隐与预测性返回',
    keywords: ['bj', 'dh', '布局', '导航', '底栏', '顶栏', '屏幕', '形态', '滚动', '头像'],
    onOpen: openSettingsLayout,
  ),
  SettingsSearchEntry(
    title: '平板模式',
    section: '布局与导航',
    subtitle: '跟随屏幕 / 总是平板 / 总是手机三态，行内开关一键钉住形态',
    keywords: ['pbms', 'pb', 'pt', 'sj', '平板', '手机', '侧栏', '双栏', '跟随屏幕'],
    onOpen: openSettingsLayout,
  ),
  SettingsSearchEntry(
    title: '底栏样式',
    section: '布局与导航',
    subtitle: 'Prism 悬浮式胶囊 / 固定式通栏',
    keywords: ['dl', 'ys', '底栏', '悬浮', '固定', '胶囊', '通栏', '导航栏'],
    onOpen: openSettingsLayout,
  ),
  SettingsSearchEntry(
    title: '底栏液态玻璃样式',
    section: '布局与导航',
    subtitle: 'Prism 磨砂 / 清透液态玻璃，磨砂与折射比例',
    keywords: ['dl', 'yt', 'bl', '液态玻璃', '磨砂', '折射', '底栏', '玻璃'],
    onOpen: openDockGlassSettings,
  ),
  SettingsSearchEntry(
    title: 'M3 底栏形态',
    section: '布局与导航',
    subtitle: 'M3 固定式通栏 / 悬浮毛玻璃胶囊',
    keywords: ['m3', 'dl', '底栏', '形态', '胶囊', '导航栏'],
    onOpen: openSettingsLayout,
  ),
  SettingsSearchEntry(
    title: '回答页底栏样式',
    section: '布局与导航',
    subtitle: '紧凑型（居中单手友好） / 宽幅型（原版整宽铺开）',
    keywords: ['hd', 'dl', 'ys', '回答', '底栏', '紧凑', '宽幅', '单手', '评论'],
    onOpen: openSettingsLayout,
  ),
  SettingsSearchEntry(
    title: '自定义底部导航栏',
    section: '布局与导航',
    subtitle: '增删、排序首页底部导航栏与平板侧栏选项（首页固定）',
    keywords: ['dl', 'dh', 'zdy', '自定义', '底栏', '导航栏', '选项', '排序', '隐藏'],
    onOpen: openNavBarSettings,
  ),
  SettingsSearchEntry(
    title: '底栏「我的」显示头像',
    section: '布局与导航',
    subtitle: '关闭后底栏「我的」显示默认图标，不显示用户头像',
    keywords: ['dl', 'tx', 'wd', 'yc', '底栏', '头像', '用户头像', '我的', '不显示', '隐藏', '图标'],
    onOpen: openSettingsLayout,
  ),
  SettingsSearchEntry(
    title: '自动隐藏顶栏',
    section: '布局与导航',
    subtitle: '向下浏览时收起顶栏，回滑或到顶时重新出现',
    keywords: ['zd', 'yc', 'db', '顶栏', '自动隐藏', '滚动', '收起'],
    onOpen: openSettingsLayout,
  ),
  SettingsSearchEntry(
    title: '自动隐藏底栏',
    section: '布局与导航',
    subtitle: '底栏跟着向下滑走，回滑或到顶时回来',
    keywords: ['zd', 'yc', 'dl', '底栏', '自动隐藏', '滚动', '收起'],
    onOpen: openSettingsLayout,
  ),
  SettingsSearchEntry(
    title: '顶栏不隐藏',
    section: '布局与导航',
    subtitle: '开启后无论怎么滚动，顶栏都常驻',
    keywords: ['db', 'bx', '顶栏', '常驻', '不隐藏', '滚动'],
    onOpen: openSettingsLayout,
  ),
  SettingsSearchEntry(
    title: '预测性返回手势',
    section: '布局与导航',
    subtitle: 'Android 14+ 边缘侧滑实时预览上一页与弹窗缩放收起',
    keywords: ['yc', 'fh', 'ss', '手势', '返回', '预测', '侧滑', 'android'],
    onOpen: openSettingsLayout,
  ),

  // ---------------------------------------------------------------------------
  // 内容与体验 → 浏览与显示（SettingsBrowsePage）
  // ---------------------------------------------------------------------------
  SettingsSearchEntry(
    title: '浏览与显示',
    section: '内容与体验',
    subtitle: '首页推荐源、游客推荐、刷新保留旧帖、回答正文样式、沉浸式阅读、跳过已读与图片加载模式',
    keywords: ['ll', 'xs', '浏览', '显示', '推荐', '图片', '阅读', '省流'],
    onOpen: openSettingsBrowse,
  ),
  SettingsSearchEntry(
    title: '首页推荐源',
    section: '浏览与显示',
    subtitle: 'Web 签名推荐 / Android 客户端推荐 / 混合推荐',
    keywords: ['sy', 'tj', '推荐', '首页', '来源', 'web', 'android', '混合'],
    onOpen: openSettingsBrowse,
  ),
  SettingsSearchEntry(
    title: '游客模式推荐（防信息茧房）',
    section: '浏览与显示',
    subtitle: '仅首页推荐不使用登录 Cookie，互动仍走当前账号',
    keywords: ['yk', 'tj', '游客', '茧房', '推荐', '匿名'],
    onOpen: openSettingsBrowse,
  ),
  SettingsSearchEntry(
    title: '刷新时保留旧帖',
    section: '浏览与显示',
    subtitle: '下拉刷新有新内容时保留未看完的旧列表',
    keywords: ['sx', 'bl', '刷新', '保留', '旧帖', '旧列表'],
    onOpen: openSettingsBrowse,
  ),
  SettingsSearchEntry(
    title: '回答正文样式',
    section: '浏览与显示',
    subtitle: '卡片 / 平铺（无卡片边界，正文直接铺在页面底色上）',
    keywords: [
      'hd',
      'zw',
      'ys',
      'pp',
      'bp',
      'kp',
      'fk',
      '回答',
      '正文',
      '样式',
      '卡片',
      '平铺',
      '扁平',
      '非卡片',
      '无卡片',
    ],
    onOpen: openSettingsBrowse,
  ),
  SettingsSearchEntry(
    title: '沉浸式阅读',
    section: '浏览与显示',
    subtitle: '隐藏回答页顶栏与底部浮动操作栏',
    keywords: ['cj', 'yd', '沉浸', '阅读', '顶栏', '全屏'],
    onOpen: openSettingsBrowse,
  ),
  SettingsSearchEntry(
    title: '切换下一回答自动跳过已读',
    section: '浏览与显示',
    subtitle: '连着读同一问题时自动跳过读过的回答',
    keywords: ['tz', 'ty', '跳过', '已读', '下一回答', '下一条'],
    onOpen: openSettingsBrowse,
  ),
  SettingsSearchEntry(
    title: '图片加载模式（省流 / 无图）',
    section: '浏览与显示',
    subtitle: '始终加载 / 仅 Wi-Fi 自动加载 / 无图省流（点击加载）',
    keywords: ['wt', 'tp', 'sl', '图片', '无图', '省流', '加载', '流量', '点击加载'],
    onOpen: openSettingsBrowse,
  ),

  // ---------------------------------------------------------------------------
  // 内容与体验 → 评论区样式（SettingsCommentPage）
  // ---------------------------------------------------------------------------
  SettingsSearchEntry(
    title: '评论区样式',
    section: '内容与体验',
    subtitle: '卡片 / 融合与线程式 / 平铺楼中楼排布，附实时预览',
    keywords: [
      'plq',
      'ys',
      'xc',
      'lzl',
      '评论',
      '样式',
      '卡片',
      '融合',
      '线程',
      '多轨',
      '楼中楼',
      '折叠',
      '平铺',
      '预览',
      '评论区',
    ],
    onOpen: openSettingsComment,
  ),

  // ---------------------------------------------------------------------------
  // 内容与体验 → 互动与习惯（SettingsInteractionPage）
  // ---------------------------------------------------------------------------
  SettingsSearchEntry(
    title: '互动与习惯',
    section: '内容与体验',
    subtitle: '正文双击操作、评论默认排序、无痕阅读与剪贴板链接检测',
    keywords: ['hd', 'xg', '互动', '习惯', '双击', '排序', '无痕', '剪贴板'],
    onOpen: openSettingsInteraction,
  ),
  SettingsSearchEntry(
    title: '正文双击操作',
    section: '互动与习惯',
    subtitle: '无操作 / 赞同当前内容 / 打开评论区',
    keywords: ['sc', 'sj', '双击', '正文', '赞同', '评论', '手势'],
    onOpen: openSettingsInteraction,
  ),
  SettingsSearchEntry(
    title: '评论默认排序',
    section: '互动与习惯',
    subtitle: '默认热度 / 最新时间',
    keywords: ['px', 'pl', '评论', '排序', '热度', '最新', '时间'],
    onOpen: openSettingsInteraction,
  ),
  SettingsSearchEntry(
    title: '无痕阅读',
    section: '互动与习惯',
    subtitle: '浏览内容不写入本地与云端历史记录',
    keywords: ['wh', 'yd', '无痕', '隐私', '历史', '不记录'],
    onOpen: openSettingsInteraction,
  ),
  SettingsSearchEntry(
    title: '剪贴板知乎链接检测',
    section: '互动与习惯',
    subtitle: '返回前台时检测剪贴板中的知乎链接并询问是否打开',
    keywords: ['jtb', 'lj', '剪贴板', '链接', '检测', '知乎', '快跳'],
    onOpen: openSettingsInteraction,
  ),

  // ---------------------------------------------------------------------------
  // 内容与体验 → 屏蔽与净化（BlocklistPage）
  // ---------------------------------------------------------------------------
  SettingsSearchEntry(
    title: '屏蔽与净化',
    section: '内容与体验',
    subtitle: '净化过滤、关键词 / 正则、屏蔽用户与屏蔽记录',
    keywords: ['pb', 'jh', '屏蔽', '净化', '过滤', '关键词', '正则', '用户', '记录', '黑名单'],
    onOpen: openBlocklist,
  ),
  SettingsSearchEntry(
    title: '屏蔽知乎盐选付费内容',
    section: '屏蔽与净化',
    subtitle: '信息流里隐藏盐选付费内容',
    keywords: ['yx', 'ff', '盐选', '付费', '屏蔽', '付费内容'],
    onOpen: openBlocklist,
  ),
  SettingsSearchEntry(
    title: '最低赞同数过滤',
    section: '屏蔽与净化',
    subtitle: '过滤赞同数低于阈值的回答 / 文章，0 表示不限制',
    keywords: ['zd', 'zt', 'gl', '赞同', '过滤', '阈值', '最低', '点赞'],
    onOpen: openBlocklist,
  ),
  SettingsSearchEntry(
    title: '反向屏蔽模式（仅看被过滤项）',
    section: '屏蔽与净化',
    subtitle: '只看本来会被屏蔽规则过滤掉的内容',
    keywords: ['fx', 'pb', '反向', '屏蔽', '仅看', '模式'],
    onOpen: openBlocklist,
  ),
  SettingsSearchEntry(
    title: '屏蔽词与正则',
    section: '屏蔽与净化',
    subtitle: '管理普通关键词与正则表达式屏蔽规则，支持导入导出',
    keywords: ['pb', 'c', 'zz', '关键词', '正则', '屏蔽词', '规则', '导入', '导出'],
    onOpen: openBlocklist,
  ),
  SettingsSearchEntry(
    title: '屏蔽用户',
    section: '屏蔽与净化',
    subtitle: '管理被屏蔽的知乎用户',
    keywords: ['pb', 'yh', '屏蔽用户', '用户', '黑名单'],
    onOpen: openBlocklist,
  ),
  SettingsSearchEntry(
    title: '屏蔽记录',
    section: '屏蔽与净化',
    subtitle: '查看本次会话被过滤的内容与原因',
    keywords: ['pb', 'jl', '屏蔽记录', '记录', '过滤记录', '统计'],
    onOpen: openBlocklist,
  ),

  // ---------------------------------------------------------------------------
  // 通知与数据 → 通知与提醒（SettingsNoticePage）
  // ---------------------------------------------------------------------------
  SettingsSearchEntry(
    title: '通知与提醒',
    section: '通知与数据',
    subtitle: '通知中心入口、评论 / 赞同 / 关注 / 消息 / 收藏开关、横幅、系统通知与自动检查',
    keywords: ['tz', 'tx', '通知', '提醒', '消息', '横幅', '自动检查', '系统通知'],
    onOpen: openSettingsNotice,
  ),
  SettingsSearchEntry(
    title: '通知中心',
    section: '通知与提醒',
    subtitle: '评论、赞同、关注、消息与收藏合成一屏',
    keywords: ['tz', 'zx', '通知中心', '未读', '消息', '通知'],
    onOpen: openNoticeCenter,
  ),
  SettingsSearchEntry(
    title: '评论通知',
    section: '通知与提醒',
    subtitle: '有人评论了你的回答、文章或想法时提醒',
    keywords: ['pl', 'tz', '评论', '通知', '评论通知'],
    onOpen: openSettingsNotice,
  ),
  SettingsSearchEntry(
    title: '赞同通知',
    section: '通知与提醒',
    subtitle: '有人赞同了你的内容时提醒',
    keywords: ['zt', 'tz', '赞同', '通知', '点赞'],
    onOpen: openSettingsNotice,
  ),
  SettingsSearchEntry(
    title: '关注通知',
    section: '通知与提醒',
    subtitle: '有人关注了你时提醒',
    keywords: ['gz', 'tz', '关注', '通知', '粉丝'],
    onOpen: openSettingsNotice,
  ),
  SettingsSearchEntry(
    title: '消息通知',
    section: '通知与提醒',
    subtitle: '私信与知乎站内消息提醒',
    keywords: ['xx', 'tz', '消息', '私信', '通知'],
    onOpen: openSettingsNotice,
  ),
  SettingsSearchEntry(
    title: '收藏通知',
    section: '通知与提醒',
    subtitle: '有人收藏了你的回答或文章时提醒',
    keywords: ['sc', 'tz', '收藏', '通知'],
    onOpen: openSettingsNotice,
  ),
  SettingsSearchEntry(
    title: '前台横幅',
    section: '通知与提醒',
    subtitle: 'App 在前台时在顶部弹一条提示',
    keywords: ['qt', 'hf', '横幅', '前台', '提示', '通知'],
    onOpen: openSettingsNotice,
  ),
  SettingsSearchEntry(
    title: '系统通知',
    section: '通知与提醒',
    subtitle: '退到后台也由系统通知栏提醒，需要允许通知权限',
    keywords: ['xt', 'tz', '系统通知', '通知栏', '权限', '后台'],
    onOpen: openSettingsNotice,
  ),
  SettingsSearchEntry(
    title: '自动检查',
    section: '通知与提醒',
    subtitle: '通知中心自动检查频率：关闭 / 5 分钟 / 15 分钟 / 30 分钟 / 每小时',
    keywords: ['zd', 'jc', '自动检查', '频率', '间隔', '通知间隔'],
    onOpen: openSettingsNotice,
  ),
  SettingsSearchEntry(
    title: '发一条测试通知',
    section: '通知与提醒',
    subtitle: '确认通知权限、渠道与图标是否正常',
    keywords: ['cs', 'tz', '测试', '通知', '发送', '测试通知'],
    onOpen: openSettingsNotice,
  ),

  // ---------------------------------------------------------------------------
  // 通知与数据 → 数据、缓存与网络（SettingsDataPage）
  // ---------------------------------------------------------------------------
  SettingsSearchEntry(
    title: '数据、缓存与网络',
    section: '通知与数据',
    subtitle: 'JSON 备份与恢复、图片缓存清理与网络诊断',
    keywords: ['sj', 'bf', 'hc', 'wl', '数据', '缓存', '网络', '备份', '恢复', '诊断'],
    onOpen: openSettingsData,
  ),
  SettingsSearchEntry(
    title: '导出配置备份（JSON）',
    section: '数据、缓存与网络',
    subtitle: '备份偏好设置、屏蔽规则与白名单（不含账号与 Cookie）',
    keywords: ['dc', 'bf', '导出', '备份', 'json', '配置备份'],
    onOpen: openSettingsData,
  ),
  SettingsSearchEntry(
    title: '从 JSON 恢复配置备份',
    section: '数据、缓存与网络',
    subtitle: '导入前可预览备份摘要，不会覆盖登录状态',
    keywords: ['hf', 'dr', 'bf', '恢复', '导入', 'json', '备份'],
    onOpen: openSettingsData,
  ),
  SettingsSearchEntry(
    title: '清除图片缓存',
    section: '数据、缓存与网络',
    subtitle: '清理磁盘与内存中的图片缓存，不影响登录状态与历史记录',
    keywords: ['qc', 'hc', '清除', '清理', '图片', '缓存'],
    onOpen: openSettingsData,
  ),
  SettingsSearchEntry(
    title: '复制网络诊断',
    section: '数据、缓存与网络',
    subtitle: '把最近几十条请求的地址、状态码与响应开头复制到剪贴板',
    keywords: ['fz', 'wl', 'zd', '复制', '网络', '诊断', '请求'],
    onOpen: openSettingsData,
  ),

  // ---------------------------------------------------------------------------
  // 系统与关于 → 应用更新（SettingsUpdatePage）
  // ---------------------------------------------------------------------------
  SettingsSearchEntry(
    title: '应用更新',
    section: '系统与关于',
    subtitle: '当前版本、检查更新、下载安装管理与 GitHub 发布页',
    keywords: ['yy', 'gx', '应用', '更新', '版本', '检查更新', '下载', '安装'],
    onOpen: openSettingsUpdate,
  ),
  SettingsSearchEntry(
    title: '自动检查更新',
    section: '应用更新',
    subtitle: '启动时检测 GitHub 新版本并在首页提醒',
    keywords: ['zd', 'jc', 'gx', '自动', '更新', '启动检查'],
    onOpen: openSettingsUpdate,
  ),
  SettingsSearchEntry(
    title: '检查更新',
    section: '应用更新',
    subtitle: 'GitHub 新版本检测；Android 支持应用内下载并安装',
    keywords: ['jc', 'gx', '检查', '更新', '下载', '安装', '新版本'],
    onOpen: openSettingsUpdate,
  ),
  SettingsSearchEntry(
    title: '安装包管理',
    section: '应用更新',
    subtitle: '继续下载、暂停、重试、取消或安装已下载的新版本安装包',
    keywords: ['az', 'gl', '安装包', '下载中', '进度', '暂停', '重试', '安装'],
    onOpen: openSettingsUpdate,
  ),
  SettingsSearchEntry(
    title: 'GitHub 发布页',
    section: '应用更新',
    subtitle: '查看最新版本说明与安装包',
    keywords: ['fb', 'github', '发布页', '版本说明', '下载', 'release'],
    onOpen: openSettingsUpdate,
  ),

  // ---------------------------------------------------------------------------
  // 系统与关于 → 关于 Bifu（AboutPage）
  // ---------------------------------------------------------------------------
  SettingsSearchEntry(
    title: '关于 Bifu',
    section: '系统与关于',
    subtitle: '版本信息、开源协议、项目主页与重温 2.0 欢迎页',
    keywords: ['gy', 'bb', '关于', '版本', '开源', '协议', 'bifu'],
    onOpen: openAbout,
  ),
  SettingsSearchEntry(
    title: '重温 2.0 欢迎页与使用指南',
    section: '关于 Bifu',
    subtitle: '再次体验 MD Glass 双风格实时对比与使用小贴士',
    keywords: ['cw', '2.0', '2', '欢迎页', '指南', '使用指南', '重温', '欢迎'],
    onOpen: openV2Onboarding,
  ),
  SettingsSearchEntry(
    title: '项目主页（GitHub Pages）',
    section: '关于 Bifu',
    subtitle: 'Bifu 的 GitHub Pages 主页',
    keywords: ['xm', 'zy', '项目主页', 'github', 'pages', '主页', '网站'],
    onOpen: openAbout,
  ),
  SettingsSearchEntry(
    title: '开源协议',
    section: '关于 Bifu',
    subtitle: 'AGPL-3.0 / PrismUI (GPL-3.0)',
    keywords: ['ky', 'xy', '开源', '协议', 'agpl', 'prismui', 'gpl', '许可'],
    onOpen: openAbout,
  ),

  // ---------------------------------------------------------------------------
  // 账号与支持
  // ---------------------------------------------------------------------------
  SettingsSearchEntry(
    title: '账号管理',
    section: '账号与支持',
    subtitle: '多账号切换、登录知乎、移动端续期与游客模式',
    keywords: ['zh', 'dl', '账号', '登录', '多账号', '切换', '游客', '续期', '退出'],
    onOpen: openAccounts,
  ),
  SettingsSearchEntry(
    title: '捐赠与支持',
    section: '系统与关于',
    subtitle: '赞赏码 · 完全自愿的赠予，感谢支持',
    keywords: ['jz', 'zc', '捐赠', '支持', '赞赏', '赞赏码', '打赏'],
    onOpen: showDonationDialog,
  ),
  SettingsSearchEntry(
    title: '软件交流群',
    section: '系统与关于',
    subtitle: 'AAAsoft深入交流 · QQ 群号 1015923440，可查看并复制群号',
    keywords: [
      'rj',
      'jlq',
      'qq',
      '软件',
      '交流群',
      '交流',
      '群号',
      '1015923440',
    ],
    onOpen: openCommunityGroup,
  ),
];

List<SettingsSearchEntry> searchSettingsIndex(String query) {
  final q = query.trim();
  if (q.isEmpty) return const [];
  return [
    for (final entry in settingsSearchIndex)
      if (entry.matches(q)) entry,
  ];
}
