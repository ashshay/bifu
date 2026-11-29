# Bifu

**Bifu** 是基于 [Zhihu++](https://github.com/zly2006/zhihu-plus-plus) 协议、采用 FlClash [`prism_ui`](https://github.com/chen08209/prism_ui) 设计语言与 Flutter/Dart 重写的第三方知乎 Android 客户端。

- 🌐 **发布页**：<https://ashshay.github.io/bifu/>
- 📦 **下载安装包**：<https://github.com/ashshay/bifu/releases/latest>
- 📱 **包名**：`com.bifu.app` · **当前版本**：`v1.0.7`（build 8）

## 特性亮点

- **PrismUI 设计语言与非线性弹簧动效**：液态玻璃四格底栏（首页 / 关注 / 发现 / 我的）、Android 12+ Monet 壁纸取色、卡片跟随壁纸取色、深浅双色、`Jeb_` 色相循环、全站分段胶囊非线性物理弹簧动画（欠阻尼速度继承、果冻拉伸与边界弹性回弹）、跟手返回转场；下滑自动隐藏上下栏，双击「首页」刷新回顶，长按「我的」快捷切号。
- **一步到位全能登录与多账号**：手机验证码登录（含图形验证码自动弹窗与移动端 `refresh_token` 互斥冷却自动续期）、二维码扫码（内置风控安全验证 WebView，验证后保留风控 Cookie 继续扫码）、彻底清库不串号的网页登录、手动粘贴 Cookie 与游客防茧房模式。
- **原生 HTML AST 卡片化长文阅读**：抛弃卡顿 WebView 正文，卡片化正文配合逐帧跟手折叠问题顶栏（上滑平滑收拢进毛玻璃顶栏，阅读时自动隐藏底栏），原生解析标题、引用、代码块一键复制、表格、公式可读化与无水印原图多图画廊；支持行高/段间距调节、同问题左右滑动切回答、双击赞同/开评论与自动跳过已读。
- **无广告与内容净化**：默认过滤广告推广与知乎盐选付费内容；内置普通关键词、正则表达式、屏蔽用户、最低赞同阈值、反向屏蔽模式、屏蔽历史日志与 JSON 一键导入导出。
- **完整社区能力与卡片式楼中楼**：信息流卡片直接赞同/反对/进评论、问题详情（关注与默认/时间排序）、回答页精选前 3 条评论入口 + 全新卡片式楼中楼评论页与子回复页（独立圆角卡片、嵌套回复块、内置官方表情与动图贴纸）、**评论区样式可切**（卡片 / 融合：融合与 TiebaFrosted 同一套排版，去掉卡片底，头像 + 昵称 + 正文 + 时间/赞一行到底，楼中楼收进底部圆角条，设置页「评论区样式」带实时预览）、五分类移动端通知中心、本地 SQLite（含作者头像）+ 知乎在线双浏览历史、收藏夹、个人主页折叠头（回答/文章/想法/动态四分类）、关注页（动态/想法/问题/话题四分类）与个人主页动态、发现搜索（综合/回答/文章/用户四分类，用户条目可直接关注）与剪贴板知乎链接直达。

## 本地构建

`pubspec.yaml` 引用了本地的 `prism_ui` 与 `dynamic_color` 插件（来自 FlClash 仓库）。首次拉取后，可通过 `pubspec_overrides.yaml` 指向本机路径：

```yaml
# pubspec_overrides.yaml（已被 .gitignore 忽略）
dependency_overrides:
  prism_ui:
    path: /path/to/FlClash/plugins/prism_ui
  dynamic_color:
    path: /path/to/FlClash/plugins/dynamic_color
```

```powershell
flutter pub get
flutter analyze --no-fatal-infos
flutter test
dart run tool/smoke.dart
flutter build apk --release --target-platform android-arm64
```

## 开源许可

本项目遵循 **AGPL-3.0**（详见 [`LICENSE`](LICENSE) 与 [`THIRD-PARTY-NOTICES.md`](THIRD-PARTY-NOTICES.md)）。
