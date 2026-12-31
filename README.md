<div align="center">

<img src="docs/assets/icon-192.png" width="88" height="88" alt="Bifu Logo" />

# Bifu

**一款清爽、无广告、手感顺滑的开源知乎客户端（手机 & 平板双适配）**

基于 [Zhihu++](https://github.com/zly2006/zhihu-plus-plus) 协议，采用 FlClash [`prism_ui`](https://github.com/chen08209/prism_ui) 液态玻璃设计语言与 Flutter / Dart 重写。<br/>
默认过滤广告与盐选付费内容，所有账号凭据仅保存在你自己的设备本地，无遥测、无中转。

[🌐 项目主页](https://ashshay.github.io/bifu/) · [📦 下载最新版 v2.1.4](https://github.com/ashshay/bifu/releases/latest) · [⚖️ AGPL-3.0](LICENSE)

</div>

---

## 为什么做 Bifu？

官方客户端广告穿插、盐选占屏、WebView 正文发沉，到了平板或折叠屏上又只是把手机界面强行拉宽，读起来费劲。Bifu 用纯 Dart 移植核心签名与加密链路，围绕**「手机上跟手清爽、平板上真正好用」**重新做了一套原生阅读体验。

---

## 平板与手机双形态适配

Bifu 不是简单放大字号或拉伸卡片，而是围绕窗口尺寸设计了**手机底栏单栏、窄平板侧栏居中列、大屏侧栏 + 双栏联动**三套完整骨架，横竖屏切换、折叠屏展开与系统分屏都能连续重排不重建页面。

| 设备形态 | 触发条件 | 导航骨架 | 主体与详情排布 | 特色交互 |
| --- | --- | --- | --- | --- |
| **手机（竖屏 / 横屏）** | 短边 `< 600dp` | 底部液态玻璃悬浮四格底栏 | 内容区铺满全屏，详情整页跟手推入 | 下滑隐栏、同问题左右滑切回答、底部互动栏融入卡片 |
| **8" 窄平板 / 竖屏平板** | 短边 `≥ 600dp` 且 宽 `< 720dp` | 左侧边导航栏（48dp / 220dp） | 不硬凑双栏，正文与页面居中限宽（680–840dp） | 单手/双手握持均保持舒适行宽，不拉成横条 |
| **10"+ 平板 / 展开折叠屏** | 短边 `≥ 600dp` 且 宽 `≥ 720dp` | 左侧边导航栏（48dp / 220dp） | **左列表 + 右详情双栏联动** | 分割线可拖拽调宽、右栏嵌套下钻、返回键三段接力 |

### 大屏平板体验：真正为宽屏设计的阅读流

- **左列表 + 右详情双栏联动**：左侧固定推荐流、热榜、日报、关注或搜索列表（默认 380dp，范围 320–460dp 且不超过半屏），点击回答、文章、问题、评论、楼中楼、用户主页、话题或收藏夹，全部在右栏就地展开；中间分割线支持**手指拖拽调整左右比例，双击复位**。
- **右栏独立嵌套栈 + 返回键三段接力**：在右栏看完回答后，继续点开全部评论、楼中楼子回复或答主主页，都在右栏独立栈内顺畅下钻，完全不遮挡左侧列表。按系统返回键按**「退出右栏下钻页 → 清空右栏回到占位 → 交回主壳」**三段接力回退。
- **可展开侧边导航栏**：默认 `48dp` 精简图标态，点左上角按钮一键展开为 `220dp` 完整文字态（首页 / 关注 / 发现 / 我的，并支持直接展示个人头像）；与手机底栏共用同一套快捷手势——**双击「首页」刷新回顶，长按「我的」快速切号**。
- **大屏细节克制不溢出**：设置页等推入页自动收进 `680–840dp` 居中内容列，不把开关拉到屏幕两端；回答页底部悬浮互动药丸居中限宽 `460dp`；正文单图封顶 `720dp` 居中防竖图撑爆整屏；评论区表情面板按实际宽度动态排布 7–14 列；**看图画廊与原生视频页**自动退出限宽，保持整屏沉浸。
- **应用内「平板模式」三态开关**：在「设置 → 外观与 PrismUI → 平板模式」里，可在 **跟随屏幕 / 总是平板 / 总是手机** 之间一键热切换，无需重启应用——平板上想看单栏铺满、或手机横屏想尝鲜侧栏双栏都能随手定住。

### 手机形态体验：原汁原味不打折

- **液态玻璃悬浮底栏 & 全屏滑隐**：四格药丸悬浮于内容之上，提供 Prism 磨砂与清透液态玻璃（含纯透强折射 / 轻雾清透 / 柔雾玻璃预设及磨砂/折射双滑块实时预览）；下滑阅读时自动收起顶栏与底栏，上滑即刻浮出。
- **单手顺手交互**：手机端绝不在横屏强开挤人的双栏；回答页支持**同问题左右滑动切换上/下一篇**（第一篇右滑无缝交还跟手返回），滚动到正文底部时，悬浮互动栏平滑淡出并**融入正文卡片内嵌操作行**。
- **不变量回归守护**：仓库内置 24 项多尺寸布局回归测试（覆盖 `1280×800`、`800×1280`、`1097×617`、`412×915`、`915×412` 五档画布），确保平板改造绝不带跑手机形态的任一细节。

---

## 界面预览

### 平板模式（1920×1080 侧栏与双栏联动）

<table>
  <tr>
    <td width="50%">
      <img src="docs/assets/shot-tablet-feed.jpg" alt="平板双栏：推荐流与卡片化回答正文" /><br/>
      <sub><b>推荐流 + 回答正文双栏</b>：左刷流右读长文，底部居中互动药丸，分割线可拖拽</sub>
    </td>
    <td width="50%">
      <img src="docs/assets/shot-tablet-comments.jpg" alt="平板双栏：右栏独立下钻楼中楼评论" /><br/>
      <sub><b>右栏嵌套下钻：评论与楼中楼</b>：列表停在左侧，右栏直接追评论与作者回复</sub>
    </td>
  </tr>
  <tr>
    <td width="50%">
      <img src="docs/assets/shot-tablet-rail.jpg" alt="平板模式：展开侧边导航栏与深色热榜问题双栏" /><br/>
      <sub><b>可展开侧边栏（深色）</b>：48dp 图标态 / 220dp 文字态一键切换，热榜与问题同屏联动</sub>
    </td>
    <td width="50%">
      <img src="docs/assets/shot-tablet-mode.jpg" alt="平板模式：设置页居中限宽与平板模式三态开关" /><br/>
      <sub><b>居中限宽 & 平板模式三态开关</b>：设置页自动居中不拉宽，跟随屏幕 / 总是平板 / 总是手机即时热切</sub>
    </td>
  </tr>
</table>

### 手机模式（1080×2400 液态玻璃悬浮底栏）

<table>
  <tr>
    <td width="33%" align="center">
      <img src="docs/assets/shot-feed.webp" alt="手机端：首页推荐流与液态玻璃底栏" /><br/>
      <sub><b>首页推荐</b> · 液态玻璃底栏、卡片赞踩与已净化计数</sub>
    </td>
    <td width="33%" align="center">
      <img src="docs/assets/shot-detail.webp" alt="手机端：原生 AST 卡片化长文阅读" /><br/>
      <sub><b>长文阅读</b> · 卡片正文、折叠顶栏与左滑下一篇</sub>
    </td>
    <td width="33%" align="center">
      <img src="docs/assets/shot-comments.webp" alt="手机端：卡片式楼中楼评论" /><br/>
      <sub><b>评论与楼中楼</b> · 独立圆角卡片与官方表情</sub>
    </td>
  </tr>
  <tr>
    <td width="33%" align="center">
      <img src="docs/assets/shot-daily.webp" alt="手机端：知乎日报深色模式" /><br/>
      <sub><b>知乎日报（深色）</b> · 深色主题与暗色液态玻璃底栏</sub>
    </td>
    <td width="33%" align="center">
      <img src="docs/assets/shot-notifications.webp" alt="手机端：五分类消息通知" /><br/>
      <sub><b>消息通知</b> · 消息 / 评论 / 赞同 / 收藏 / 关注五分类</sub>
    </td>
    <td width="33%" align="center">
      <img src="docs/assets/shot-login.webp" alt="手机端：一步到位全能登录" /><br/>
      <sub><b>全能登录</b> · 手机验证码续期 / 扫码 / 网页 / Cookie</sub>
    </td>
  </tr>
</table>

---

## 更多好用特性

- **🫧 PrismUI 视觉与高刷流畅度**
  支持 Android 12+ Monet 壁纸动态取色、卡片跟随壁纸取色、深浅双色、`Jeb_` 色相循环与全站非线性物理弹簧胶囊；**字体与字号**支持全局缩放叠加「标题 / 答主名 / 正文 / 评论 / 楼中楼」五类独立字号与五档字重实时预览；Release 启用硬件 Vulkan Impeller 渲染、64MB 异步磁盘图缓存与后台 Isolate 解析。

- **🎨 外观自定义、自定义背景与本地头图**
  设置 → 外观与 PrismUI 新增**配色风格**（鲜明 / 微染 / 柔和 / 单色）、**液态玻璃三档**（关闭 / 标准 / 超高）、顶栏玻璃描边、**底栏悬浮 / 固定**、**全局圆角 0–150%**、减少界面动效、滚动隐藏顶栏 / 底栏拆分与顶栏常驻，以及**自定义调色盘**（色相 / 饱和度 / 明度滑杆 + 十六进制 + 收藏最多 12 色）。**自定义背景**支持从相册选图（复制到应用私有目录、仅本机）、0–30 模糊度实时预览与**从背景图 Monet 取色**（浅 / 深种子自动生成整套配色）；**个人页本地头图**可在自己的主页点封面、设置页或「更多」菜单更换 / 恢复默认，按账号存本机、不写回知乎。单击已选中的底栏「首页」可平滑回顶，底栏与侧栏共用。

- **📖 原生 HTML AST 长文阅读、视频与写回答**
  抛弃卡顿 WebView，原生解析标题、引用、代码块一键复制、表格、公式可读化与无水印原图多图画廊；支持行高/段间距调节、长按正文/评论自由框选复制、双击赞同或开评论、自动跳过已读；内置**知乎视频原生播放页**（清晰度切换、长按 2x/3x 倍速、全屏锁横屏、保存到相册）与问题页**原生写回答 / 编辑回答**（Markdown 实时预览 + 相册插图直传）。

- **🛡️ 无广告与深度内容净化**
  默认过滤广告推广与知乎盐选付费内容；支持普通关键词、正则表达式、屏蔽用户、最低赞同阈值、反向屏蔽模式、屏蔽历史日志与 JSON 一键导入导出。

- **💬 完整社区能力、评论双样式与通知中心**
  - **评论区双排版**：支持「卡片」（独立圆角卡片）与「融合」（无底卡片、高密度清爽排版，楼中楼收进底部圆角条）两种样式实时预览切换。
  - **跨类通知中心 & 系统推送**：评论 / 赞同 / 关注 / 消息 / 收藏合成一条可左右滑的时间线，首页铃铛未读红标，支持前台顶部横幅、Android 通知栏推送（点通知直达内容并锚定评论）与后台定期检查。
  - **我的赞同 & 我的评论**：个人主页新增两处入口，按回答/文章回顾点过赞的内容，按时间倒序连同所在内容一起翻看自己发过的评论，点一下直达评论区并高亮定位。
  - 另含本地 SQLite + 在线双浏览历史、收藏夹多选管理与编辑、个人主页折叠头与动态时间线、关注四栏（动态/想法/问题/话题）、发现搜索四栏与剪贴板知乎链接直达。

- **🔑 一步到位全能登录与多账号**
  支持手机验证码（含图形验证码与移动端 `refresh_token` 自动续期）、二维码扫码（内置风控安全验证 WebView）、彻底清库不串号的网页登录、手动粘贴 Cookie 与游客防茧房模式。

- **⬇️ 应用内更新（内置下载器）**
  冷启动静默比对 GitHub Releases（ETag 条件请求 + 6 小时节流），有新版在首页弹窗；内置下载器直接拉取 APK，支持**断点续传**、进度/速度/剩余时间实时可见，下载完成经过 **ZIP 魔数 → sha256 → 包名 → 版本** 四道校验后直交系统安装器，全程不跳浏览器；关掉弹窗仍可在后台续下，下完横幅一键安装。

---

## 快速安装

前往 [GitHub Releases](https://github.com/ashshay/bifu/releases/latest) 下载最新版安装包（当前版本 `v2.1.4`，build 25）：

- **真机手机 / 平板（推荐）**：`bifu-2.1.4-arm64.apk`（约 23.3 MB，`arm64-v8a`，绝大多数近年的安卓手机与平板选此包）
- **模拟器 / x86_64 设备**：`bifu-2.1.4-x86_64.apk`（约 24.8 MB）
- **系统要求**：Android 7.0（API 24）及以上，包名 `com.bifu.app`，可与官方知乎客户端并存。
- **签名说明**：Release 包当前使用标准 debug keystore 签名，便于本地自编译直接覆盖安装；若自行正式分发请更换自己的 keystore。

```powershell
# 也可通过 adb 覆盖安装
adb install -r bifu-2.1.4-arm64.apk
```

---

## 给开发者：项目结构与本地构建

<details>
<summary>展开查看源码目录、构建与平板回归测试命令</summary>

### 架构概览

```text
lib/
├── main.dart              应用入口、磁盘/内存图片缓存与依赖装配
├── app.dart               PrismApp / AdaptiveLayoutScope / Monet 动态取色 / 深浅主题
├── background.dart        Android 后台定期通知检查入口
├── core/                  纯 Dart 协议与解析核心（x-zse-96 签名、表单加密、HTML AST、Markdown 编辑器、链接与表情）
├── data/                  网络层、登录与续期、多账号、SQLite 本地历史、净化引擎、通知中心、应用内更新下载器
└── ui/
    ├── shell.dart         手机液态玻璃底栏 / 平板侧边栏 + TwoPaneScaffold 双栏主壳与三段返回
    ├── nav.dart           pushPage（平板居中限宽）与 openDetail（双栏右栏路由收口）
    ├── routes.dart        全页面路由分流（进右栏 / 整页居中 / 全屏沉浸）与知乎深链分发
    ├── chrome.dart        手机顶/底栏滚动自动隐藏控制器
    ├── pages/             首页 / 关注 / 发现 / 个人页 + 回答 / 问题 / 评论 / 视频 / 写作 / 通知 / 足迹 / 设置等页面
    └── widgets/           信息流卡片、原生富文本、折叠头、评论楼中楼、非线性弹簧胶囊、更新弹窗等组件
packages/
├── prism_ui/              内联液态玻璃与自适应组件库（adaptive / adaptive_shell / two_pane / detail_pane）
└── dynamic_color/         内联 Android 12+ Monet 壁纸取色插件
```

### 本地构建与验证

`prism_ui`（GPL-3.0）与 `dynamic_color`（Apache-2.0）已直接内联在仓库 `packages/` 下，`pubspec.yaml` 使用相对路径引用，`git clone` 后无需外部本地检出即可构建：

```powershell
# 需要 Flutter SDK 与 JDK 17
flutter pub get
flutter analyze --no-fatal-infos
flutter test

# 单独运行平板与手机双形态布局回归测试（24 条用例，覆盖 5 档画布尺寸）
flutter test test\tablet_layout_test.dart
flutter test test\tablet_layout_test.dart --plain-name 手机模式不变量

# 纯 Dart 真接口冒烟
dart run tool/smoke.dart

# 构建安装包
# 发版时 versionCode 需按 ABI 编码：arm64 = 2000 + build 号，x86_64 = 4000 + build 号
# （例如 build 25 → arm64 2025 / x86_64 4025），否则会低于上一版被 Android 判为降级。
flutter build apk --release --target-platform android-arm64 --build-number 2025
flutter build apk --release --target-platform android-x64 --build-number 4025
```

### 构建约束

- `android/app/build.gradle.kts` 将 `compileSdk` 固定为 **37**（`flutter_local_notifications` 23 的 AAR 要求）。
- 已开启 `isCoreLibraryDesugaringEnabled` 并引入 `desugar_jdk_libs` 以支持 `java.time`。
- Release / Profile 默认启用 Vulkan Impeller 渲染，仅 Debug 保留 Skia 以兼容旧驱动模拟器。

</details>

---

## 开源许可与致谢

- 本项目遵循 **AGPL-3.0** 开源协议（详见 [`LICENSE`](LICENSE) 与 [`THIRD-PARTY-NOTICES.md`](THIRD-PARTY-NOTICES.md)）。
- 协议参考自 [Zhihu++](https://github.com/zly2006/zhihu-plus-plus)，界面与动效体系基于 [FlClash `prism_ui`](https://github.com/chen08209/prism_ui)。
