## Bifu v2.1.3

### 同步 Hobo v2.1.3 特性
- **三端统一软件交流群**：新增 `CommunityGroupPage`（`AAAsoft深入交流` / `1015923440`）、高清群头像、设置入口与搜索索引；首次启动串行弹出一次交流群提示（`community_group_prompt_seen` 不随备份迁移）
- **通用 UI 与体验**：顶栏返回键间距统一；M3 底栏与 Prism 等高（62dp）；预测性返回默认整屏边缘条带；Prism / M3 共用 `TabCrossFadeHost` 切页过渡；更新页与关于页读取真实安装包版本；问题页液态玻璃写回答 FAB；动作菜单统一单线图标
- **业务增强**：通知中心未读原地刷新；生成长图使用绝对时间、显式行布局九宫格与等宽底栏胶囊；评论/楼中楼表情面板与键盘等高；支持多轨线程式楼中楼回复

### 修复与优化
- **修复 #10（回答详情页底栏字超级小 / 短回答双底栏）**：移除 `FittedBox(fit: BoxFit.scaleDown)`，改为图标优先 + 计数排版，360dp 小屏与长数字下不缩字不溢出；正文加载/切换后首帧立即判定内嵌操作行重叠，消除短回答双底栏
- **新增「底栏「我的」显示头像」开关**：「布局与导航 → 底栏与导航」新增开关（Prism 与 M3 通用），关闭后底栏「我的」显示默认图标，并补齐设置搜索索引（已同步 TiebaFrosted 与 Hobo）
- **iOS 首次加载推荐流优化**：非首页 Tab 按需懒加载并延后自动更新检查；并行化 `main()` 与 `filter.init()`；`BifuNativeHttp` 拆分为 `apiSession` 与 `bulkSession`（保持无 Cookie/缓存隔离）并补充 `URLSessionTaskMetrics` 分段耗时日志；修复无请求体超时取最大值问题，收紧 `ensureDc0`（6s）与 iOS 图片（15s）超时；修正推荐源选择弹窗「默认」标注
- **CI 改进**：`.github/workflows/ios.yml` 默认切回 `macos-15`，支持手动触发时切换 `macos-15` / `macos-26-intel` / `macos-26` 并可选 `release_tag` 追加至指定 Release

### 其他
- 版本号升级到 **2.1.3（build 24）**，Android `versionCode` 按 ABI 编码（arm64 = **2024**，x86_64 = **4024**）
- 更新构建号守护测试，记录 `2.1.2+23` 已发布

---

**安装**：真机下载 `bifu-2.1.3-arm64.apk`；雷电等 PC 模拟器下载 `bifu-2.1.3-x86_64.apk`。安装包使用标准 debug keystore 签名，覆盖安装无需卸载；更换签名需先卸载旧包。Android `versionCode` 按 ABI 编码（arm64 = **2024**，x86_64 = **4024**），高于 2.1.2 的 2023 / 4023，不会被系统判为降级。iOS 未签名 IPA 将由 GitHub Actions 构建完成后自动追加至本 Release，需自签安装（AltStore / Sideloadly / TrollStore 等）。

**SHA-256**
- `bifu-2.1.3-arm64.apk` — `88d1f318e32769d6b7893d8e2a272ce0833297b40043f75f6667de08e4ea298e`
- `bifu-2.1.3-x86_64.apk` — `a3d9b50aee9936938fc035e7ea5f441bb1f405a62a9bc44401dd934c669ad179`
