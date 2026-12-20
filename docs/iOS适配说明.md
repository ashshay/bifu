# Bifu iOS 适配说明

> 参照 Hobo v1.20.0 完整 iOS 方案落地（iPhone + iPad 双支持，保留 iOS 默认 Impeller）。
> 本机为 Windows，Dart 侧改动已通过 `flutter analyze` 与自动化测试；iOS 工程与 Swift 原生代码由 GitHub Actions（macOS + Xcode 26）编译并打包。**没有 iOS 真机或模拟器上的交互实测**，真机表现以安装后的实际使用反馈为准。

## 1. 做了什么

| 层 | 文件 | 说明 |
| --- | --- | --- |
| Dart 平台判定 | `lib/platform_support.dart` | 用 `defaultTargetPlatform` 判定呈现/网络策略（测试可覆盖为 iOS），用 `Platform.isAndroid/isIOS` 做原生通道门禁 |
| iOS 工程 | `ios/Runner.xcodeproj`、`ios/Runner/Info.plist`、`ios/Runner/Assets.xcassets` | 由 `flutter create --platforms=ios` 生成后配置：Bundle ID `com.bifu.app`、最低 iOS 15.0、Swift Package Manager、iPhone + iPad、竖屏与横屏、Bifu 无透明通道应用图标与品牌蓝 `#1A56DB` 启动图 |
| Cookie 桥接 | `ios/Runner/BifuWebSession.swift` | `bifu/cookies`：`read` / `inject` / `clear`，与 `MainActivity.kt` 的 CookieManager 通道同契约 |
| 原生网络 | `ios/Runner/BifuNativeHttp.swift`、`lib/data/native_http.dart` | `bifu/http`：Dio 的 `BifuNativeHttpAdapter` 走系统 `URLSession`；支持请求头透传（含 `x-zse-96` / `Cookie` / `Authorization`）、二进制与 multipart 请求体、重定向轨迹、取消、结构化错误映射、原始 `Set-Cookie` 拆分 |
| 相册保存 | `ios/Runner/BifuMediaSaver.swift` | `bifu/media`：`saveImage` / `saveVideo` 走 PhotoKit（保留原图字节与 GIF 动图） |
| 外链与深链 | `ios/Runner/BifuBrowser.swift`、`ios/Runner/SceneDelegate.swift` | `bifu/browser`（`open` / `initialLink`）与 `bifu/deeplink` EventChannel；支持冷启动与热启动 `zhihu://` 深链 |
| 系统分享 | `ios/Runner/BifuShare.swift` | `bifu/share`：`shareText` 走 `UIActivityViewController`，显式配置 iPad popover 锚点防崩溃 |
| 注册入口 | `ios/Runner/AppDelegate.swift` | 在 `didInitializeImplicitFlutterEngine` 里注册插件与上述原生通道 |
| 流水线 | `.github/workflows/ios.yml` | macOS 上运行 iOS 回归测试、构建未签名 IPA、上传 Artifact，打 `v*` tag 时追加到对应 Release |
| 回归测试 | `test/ios_native_http_test.dart`、`test/ios_update_test.dart` | 原生网络适配器、iOS 图片/更新通道与设置页/弹窗平台分支测试 |

## 2. 原生通道对照

### `bifu/cookies`（`BifuWebSession.swift`）

- 数据源与网页登录 / 风控验证 WebView 共用 `WKWebsiteDataStore.default()`。
- `read` 按 Android `cookieUrls` 同顺序读取 `https://www.zhihu.com/`、`https://zhuanlan.zhihu.com/`、`https://api.zhihu.com/` 匹配的存活 Cookie，合并为扁平 `[String: String]`（`name -> value`）；同名 Cookie 遵循「宽域在前、具体域与长路径在后」覆盖。
- `inject` 使用 `HTTPCookie(properties:)` 直接写入 `.zhihu.com`（`Path=/`），避免 `d_c0` 等含引号与竖线的 Cookie 值在 `Set-Cookie` 文本解析中被截断。
- `clear` 只清理 `zhihu.com` / `zhimg.com` 的 Cookie 与站点存储，不影响内置网页中其它域的数据。
- 所有操作在 `@MainActor` 下经 `Task` 队列串行执行，避免清空与注入并发交错。

### `bifu/http`（`BifuNativeHttp.swift` + `native_http.dart`）

- 使用 `URLSessionConfiguration.ephemeral`，禁用系统 Cookie 读写与 URL 缓存；Cookie 与 `x-zse-96` 签名完全由 Dart 请求头控制，避免多账号与游客态串号。
- 请求参数：`id`、`method`、`url`、`headers`、`body`（`Uint8List`）、`timeoutMs`、`followRedirects`、`maxRedirects`；响应：`statusCode`、`reasonPhrase`、`headers`、`body`、`isRedirect`、`redirects`；`cancel` 按 `id` 取消任务。
- `URLSession` 透明解压后修正 `content-length`；`Set-Cookie` 只在「逗号后紧跟 `token=`」处拆分，不会误切 `Expires=Wed, 21 Oct ...`。
- 覆盖范围：
  - `lib/data/client.dart` 的 `ZhihuHttpClient`（Web / Mobile / Guest 接口、`ensureDc0`、OSS `putRawBytes` 图床直传、`downloadBytes`）；
  - `lib/data/login_service.dart` 的 `ZhihuPhoneLoginSession`（含移动端 `refreshMobileToken` 续期）与 `ZhihuQrLoginSession`；
  - `lib/data/image_disk_cache.dart` 的 `BifuNetworkImage`（保留知乎 `Referer` 403/404 无 Referer 回退重试与私有图床 Cookie 注入）；
  - `lib/ui/pages/video_page.dart` 的视频下载保存；
  - `lib/data/update.dart` 的 GitHub Releases 检查（保留 6 小时缓存与 ETag / 304 逻辑）。
- 原生通道缺失（测试环境或回退）时，适配器自动回退 `IOHttpClientAdapter` 并重放请求体。

### `bifu/media`（`BifuMediaSaver.swift`）

- 首次写入弹系统「仅添加照片」授权；拒绝时回 `permission_denied`。
- `saveImage`：将原始字节作为 `.photo` 资源写入，保留 JPEG / PNG / GIF / WebP 原始格式。
- `saveVideo`：`PHAssetChangeRequest.creationRequestForAssetFromVideo` 写入 `.video` 资源，等待 `performChanges` 完成后再回调 Dart，确保临时视频在删除前已拷贝完毕。

### `bifu/browser` & `bifu/deeplink`（`BifuBrowser.swift` + `SceneDelegate.swift`）

- `open`：放行 `http(s)`、`mailto:`、`tel:` 及第三方 App 协议，拒绝 `file` / `content` / `javascript` / `data` / `blob` / `about` / `chrome` / `intent`。
- `initialLink`：消费冷启动从 `SceneDelegate.scene(_:willConnectTo:options:)` 捕获的 `zhihu://` 链接。
- `bifu/deeplink` EventChannel：将热启动 `scene(_:openURLContexts:)` 收到的 `zhihu://` 链接实时推送给 `BifuShell` 路由分发。

### `bifu/share`（`BifuShare.swift`）

- 拉起 `UIActivityViewController` 分享文本（可选带 `subject`），在 iPad 上显式锚定 `popoverPresentationController` 避免闪退。

### Android 专属通道（iOS 不实现）

- `bifu/scheduler`（Android `JobScheduler` 无头后台轮询）：Dart 侧按 `bifuRuntimeIsAndroid` 早退返回 `false`。
- `bifu/update`（Android `FileProvider` + APK 系统安装器）：iOS 不走应用内安装，更新弹窗改为跳转 GitHub 发布页。

## 3. Dart 侧平台分支

| 位置 | iOS 行为 |
| --- | --- |
| `lib/main.dart` | 图片内存缓存上限降为 96 MB（Android 保持 150 MB），降低 jetsam 风险 |
| `lib/app.dart` | 系统壁纸 Monet 取色仅在真实 Android 上调用；iOS 跳过 `UpdateController.restore()` |
| `lib/data/client.dart`、`login_service.dart` | Dio 底层切换为 `createBifuHttpAdapter()` |
| `lib/data/image_disk_cache.dart` | iOS 图片拉取走 `bifu/http`，保留 `Referer` 降级与私有图床 Cookie 逻辑 |
| `lib/data/native_channels.dart` | 新增热启动 `deepLinks` 流；`syncNoticeCheckSchedule` 在非 Android 上早退 |
| `lib/ui/shell.dart` | 监听热启动深链流，分发到 `openZhihuUrl` |
| `lib/ui/pages/video_page.dart` | 视频保存走 `createBifuHttpAdapter()`；全屏时 iOS 使用 `SystemUiMode.manual` 显隐状态栏与 Home 指示条 |
| `lib/ui/pages/settings_page.dart` | 强调色默认档显示「默认强调色（知乎蓝）」；隐藏 Android 专属的「系统通知」「发一条测试通知」行与应用内安装包进度行；更新副标题改为 iOS 口径 |
| `lib/data/update.dart` | iOS 只匹配 `.ipa` 附件（无则为空，不展示 APK 体积）；请求走 `bifu/http`；`canDownloadInApp` 返回 `false` |
| `lib/ui/widgets/update_dialog.dart` | iOS 主按钮改为「前往发布页」，提示不在应用内下载安装、未签名 IPA 需自行签名 |

## 4. 工程配置

- **Bundle ID**：主目标 `com.bifu.app`（与 Android `applicationId` 一致），测试目标 `com.bifu.app.RunnerTests`。
- **部署版本**：`IPHONEOS_DEPLOYMENT_TARGET = 15.0`。
- **设备族**：`TARGETED_DEVICE_FAMILY = "1,2"`，同时支持 iPhone 与 iPad（保留 Bifu 平板侧栏 / 双栏联动与三态开关）。
- **方向**：iPhone 竖屏 + 左右横屏（视频全屏需要），iPad 四方向。
- **渲染后端**：保留 iOS 默认 Impeller（与 Hobo 一致，未设置 `FLTEnableImpeller = false`）。
- **构建系统**：Swift Package Manager（无 Podfile），需 Xcode 26 及以上（`video_player_avfoundation 2.12` 依赖 iOS 26 SDK Swift 6.2 接口）。
- **URL Scheme**：注册 `zhihu` 自定义协议（`CFBundleURLTypes`）；`https://www.zhihu.com` Universal Link 由知乎域名托管 AASA，第三方客户端无法接管，站内链接继续在应用内解析。
- **ATS**：`NSAllowsArbitraryLoads = true`，兼容知乎外链文章与旧资源。
- **应用图标与启动图**：从 `docs/assets/icon-512.png` 裁去旧圆角抗锯齿边并合成到品牌蓝 `#1A56DB` 纯色底，生成全部 15 个 RGB 无 alpha 的 `AppIcon` 文件与 1x/2x/3x 启动图（160 / 320 / 480）。

## 5. 更新与分发

- **不在 iOS 应用内下载安装**：更新弹窗仅提示新版本并跳转 GitHub Release 页；用户从 Release 获取未签名 IPA 后自签安装（AltStore / Sideloadly / TrollStore 等）。
- CI 工作流 `.github/workflows/ios.yml`：
  - 触发：推送到 `ios` 分支、推送 `v*` tag 或手动 `workflow_dispatch`；
  - 环境：`macos-15` + 最高可用 Xcode 26 + Flutter `3.47.6`；
  - 构建：`flutter build ios --release --no-codesign` → 打包 `Bifu-<version>-unsigned.ipa` + `.sha256`，上传为 `Bifu-iOS-unsigned` Artifact（保留 30 天）；
  - tag 触发时如 Release 已存在，保留原多平台说明，仅追加 IPA 与 `.sha256` 附件。

## 6. 验证清单

### 本机（Windows）已验证

- `flutter analyze --no-pub --no-fatal-infos`：0 error / 0 warning（仅剩 18 条既有 info 提示，无新增）；
- `flutter test --no-pub test/ios_native_http_test.dart test/ios_update_test.dart`：新增 14/14 全部通过；
- `flutter test --no-pub`：全量 204/204 全部通过；
- `flutter test --no-pub test/tablet_layout_test.dart --plain-name 手机模式不变量`：4/4 全部通过。

### 需在 macOS + Xcode / iOS 真机完成

- [ ] GitHub Actions 首次编译通过并产出未签名 IPA；
- [ ] iPhone / iPad 启动进首页，检查主题、底栏液态玻璃与自定义背景在 Impeller 下的渲染；
- [ ] 手机验证码（含自动续期）、扫码（含风控安全验证）、网页登录、粘贴 Cookie 登录与多账号切换；
- [ ] 推荐流、回答、文章、评论、写回答插图直传（OSS PUT）在 Wi-Fi / 蜂窝 / 代理环境下经 `bifu/http` 正常；
- [ ] 图片查看器与知乎视频播放、横屏全屏切换、状态栏/Home 指示条显隐与恢复、保存图片与视频到相册；
- [ ] 外链跳转系统浏览器、`zhihu://` 冷/热启动深链、系统分享面板（含 iPad popover）；
- [ ] 更新检查拉取 GitHub Releases、iOS 更新弹窗跳转发布页。

## 7. 安装未签名 IPA

- **AltStore / Sideloadly**：用 Apple ID 免费证书签名，7 天有效，最多 3 个 App；
- **TrollStore**（支持的系统版本）：直接安装，无有效期限制；
- **开发者证书 + 描述文件**：重签后经 Xcode Devices 或 `ios-deploy` 安装。
