# Hobo v2.1.3 特性同步记录（bifu）

> 来源清单：`docs/三项目-Hobo-v2.1.3特性同步清单.md`
> 基线提交：bifu `0639fd3`（v2.1.2+23）
> 记录日期：2026-12-30

## P0 三端统一软件交流群

| 项 | 落点 |
| --- | --- |
| 群名 / 群号 / 头像常量、复制逻辑、交流群页、首次启动弹窗 | `lib/ui/pages/community_group_page.dart`（新建） |
| 高清群头像（960×960，三端同一张） | `assets/community/group_avatar.jpg`，已登记到 `pubspec.yaml` |
| 设置入口「软件交流群」（系统与关于分组） | `lib/ui/pages/settings_page.dart`，路由 `openCommunityGroup` 在 `lib/ui/routes.dart` |
| 设置搜索索引「软件交流群」，关键词含群号 / 交流群 / 软件 | `lib/ui/settings_index.dart` |
| 持久化标记 `community_group_prompt_seen`（默认 false） | `lib/data/settings.dart`：`communityGroupPromptSeen` / `applyCommunityGroupPromptSeen`；**不随备份导出或导入**，保证恢复旧备份后仍会提示 |
| 首次启动接线 | `lib/ui/shell.dart`：欢迎页结束后由 `_scheduleStartupPrompts` 串行触发——先写已读标记并弹交流群提示，关闭后再走自动更新检查，避免叠窗 |
| 测试 | `test/community_group_test.dart`（页面、头像、剪贴板、搜索、标记持久化、不随备份迁移）；`test/md_glass_style_test.dart` 首启只弹一次用例 |

产品信息三端一致：`AAAsoft深入交流` / `1015923440` / 同图头像，复制文案 `1015923440`。

## P1 通用 UI 与基础体验

| 特性 | bifu 实现 |
| --- | --- |
| 顶栏返回键间距（#34） | `prism_ui/scaffold.dart` 的 `AppBar` 恢复 `leadingWidth`；`lib/ui/widgets/common.dart` 的 `BifuAppBar` / `BifuChromeAppBar` 有 leading 时用 44dp 槽位 + 标题间距 4dp |
| M3 底栏与 Prism 等高（#45） | `prism_ui/navigation_bar.dart` 的 M3 贴底 / 悬浮栏、`m3NavigationInsetOf`、`adaptive_shell.dart` 的 FAB 抬升统一改走 `NavigationDock.heightOf(context)`；常量回落为 62dp；设置页文案改为“与液态玻璃底栏等高” |
| 预测性返回整屏条带（#33） | `prism_ui/predictive_back.dart` / `predictive_back_edge.dart` 默认 `armExtent = double.infinity`；Android `MainActivity` 按触点 Y 移动 200dp 排除窗口 |
| Prism / M3 共用切页过渡 | 新增 `lib/ui/widgets/tab_transition.dart`（`TabCrossFadeHost`），`shell.dart` 删除私有 `_TabCrossFadeHost`，两种风格都播放淡入，系统移除动画时直接切换；测试 `test/tab_transition_test.dart` |
| 更新页真实安装包版本 | `Updater` 改为启动时 `loadInstalledVersion()` 读 `PackageInfo`（`main()` 调用），`displayVersion` / `buildNumber` / `versionLabel` 由安装包决定，回退值与 `pubspec.yaml` 对齐；关于页、更新页、设置摘要统一使用 `versionLabel`；测试 `test/version_label_test.dart`、`test/version_code_test.dart` 回退值一致性 |
| 液态玻璃 FAB（#46） | `BifuGlassFab`（`lib/ui/widgets/common.dart`）：`LiquidGlass` 面板、primary 0.46、28dp 圆角、56dp 高，关闭玻璃或 M3 回退普通 FAB；问题页写回答 FAB 改为 `BifuGlassFab`，**Prism 下也显示**（与 Hobo 详情页一致） |
| 动作菜单统一图标（#44） | `actionGlyphForLabel`（`lib/ui/widgets/common.dart`）+ 新增 4 枚图标 `copyLink` / `sendDm` / `repostChain` / `archive`（`lib/ui/widgets/glyphs.dart`）；`showBifuChoices` 新增 `actionIcons` 参数，动作菜单调用点（文章更多、评论菜单、看图菜单、收藏夹、我的评论、人物页、内容操作、头图操作）开启；测试 `test/action_glyph_test.dart` |

## P2 按 bifu 业务适配

| 特性 | bifu 实现 |
| --- | --- |
| 消息未读原地刷新（#41） | `NoticeCenter.markKindSeen`；通知中心页切分类 / 刷新 / 列表原地刷新成功后，仅当前分屏且页面在前台时清该类未读（`_isForeground` + `_markIndexSeen`） |
| 长图绝对时间（#43） | 新增 `formatZhihuTimeFull`（`YYYY-MM-DD HH:mm`），长图发布 / 编辑信息不再出现“刚刚 / N分钟前” |
| 长图九宫格（#42） | `_PosterExtraImages` 改为显式 `Row + Expanded + AspectRatio(1)` 行布局，末行空位零尺寸占位，不再用 `GridView` |
| 长图底栏分宽（#49） | 底栏主题 / 多图布局两枚胶囊改为按比例 `Expanded`（10:11）等宽 |
| 表情面板与键盘等高（#36） | 新增 `KeyboardHeightCapture` mixin（`lib/ui/widgets/emoji_panel.dart`），评论页、楼中楼页、M3 回复面板接入；展开表情先 `unfocus`、收起再唤起键盘，表情按钮在展开时切换为键盘图标（新增 `BifuGlyphs.keyboard`） |

## 未同步（按清单说明）

- **评论弹窗带图布局（#35）**：bifu 的评论回复走底部输入栏 / M3 半屏回复面板，与 Hobo 的 `ReplySheet` 模型不同，未做整块半屏布局改造。
- **评论长图「图片分享」（#48）**：bifu 目前长图对象是回答 / 文章 / 想法，没有评论长图框架，单独立项。
- **发现页重设计、滚动隐藏（#37 / #50）、数据层**：需按知乎接口另立项，只保留交互模式参考。
- **逆序浏览**、**扁平信息流风格**、**正文左右边距**：bifu 无对应时间流 / 扁平开关，暂不搬运。
- **底栏未读角标**：bifu 底栏为首页 / 关注 / 发现 / 我的，没有通知 tab；未读数继续由顶栏 `NoticeBellButton` 与设置页「通知与提醒」右侧角标展示。`NavigationDockDestination.badge` 字段已在 `prism_ui` 提供，后续有 tab 可直接使用。

## 验证

- `packages/prism_ui`：`flutter test` 380 条全部通过。
- bifu：`flutter test` 328 条全部通过（含新增 `community_group_test`、`tab_transition_test`、`action_glyph_test`、`version_label_test`，以及首启交流群提示、预测性返回整屏条带、底栏高度、长图九宫格等更新用例）。
- `flutter analyze --no-fatal-infos`：无 error / warning；剩余 22 条 info 为既有代码（`use_null_aware_elements`、`prefer_const_constructors` 等），不在本次改动文件内。
- `flutter build apk --debug`：构建成功（`build/app/outputs/flutter-apk/app-debug.apk`）。
