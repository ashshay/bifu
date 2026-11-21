# Bifu

**Bifu** 是基于 [Zhihu++](https://github.com/zly2006/zhihu-plus-plus) 协议、采用 FlClash [`prism_ui`](https://github.com/chen08209/prism_ui) 设计语言与 Flutter/Dart 重写的第三方知乎 Android 客户端。

- 🌐 **发布页**：<https://ashshay.github.io/bifu/>
- 📦 **下载安装包**：<https://github.com/ashshay/bifu/releases/latest>
- 📱 **包名**：`com.bifu.app` · **当前版本**：`v1.0.0`（build 1）

## 特性亮点

- **PrismUI 设计语言与跟手交互**：液态玻璃四格底栏（首页 / 关注 / 发现 / 我的）、Android 12+ Monet 壁纸取色、卡片跟随壁纸取色、深浅双色、`Jeb_` 色相循环、按压缩放回弹、跟手返回转场；复刻 Hobo 的上下栏滑动自动隐藏，双击「首页」刷新回顶，长按「我的」快捷切号。
- **一步到位全能登录与多账号**：手机验证码登录（含图形验证码自动弹窗与移动端 `refresh_token` 互斥冷却自动续期）、二维码扫码（内置风控安全验证 WebView，验证后保留风控 Cookie 继续扫码）、彻底清库不串号的网页登录、手动粘贴 Cookie 与游客防茧房模式。
- **原生 HTML AST 长文阅读**：抛弃卡顿 WebView 正文，原生解析标题、引用、代码块一键复制、表格、公式可读化与无水印原图多图画廊（支持双指缩放与保存到系统相册）；支持行高/段间距调节、双击赞同/开评论、沉浸阅读与自动跳过已读下一回答。
- **无广告与内容净化**：默认过滤广告推广与知乎盐选付费内容；内置普通关键词、正则表达式、屏蔽用户、最低赞同阈值、反向屏蔽模式、屏蔽历史日志与 JSON 一键导入导出。
- **完整社区能力**：信息流卡片直接赞同/反对/进评论、问题详情（关注与默认/时间排序）、评论区与楼中楼（底部对齐点赞动效）、五分类移动端通知中心（消息/评论/赞同/收藏/关注）、本地 SQLite（含作者头像）+ 知乎在线双浏览历史、收藏夹、个人主页折叠头、发现搜索与剪贴板知乎链接直达。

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
