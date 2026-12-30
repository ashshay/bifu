import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/settings.dart';
import '../../data/update.dart';
import '../../data/update_controller.dart';
import '../../platform_support.dart';
import '../widgets/common.dart';
import '../widgets/update_dialog.dart';

/// 应用更新：自动检查、手动检查、进行中的安装包管理与 GitHub 发布页。
class SettingsUpdatePage extends StatefulWidget {
  const SettingsUpdatePage({super.key});

  @override
  State<SettingsUpdatePage> createState() => _SettingsUpdatePageState();
}

class _SettingsUpdatePageState extends State<SettingsUpdatePage> {
  bool _checkingUpdate = false;

  String get _version => Updater.versionLabel;

  Future<void> _checkUpdate() async {
    if (_checkingUpdate) return;
    setState(() => _checkingUpdate = true);
    try {
      final settings = context.read<BifuSettings>();
      final result = await Updater.checkForUpdate(
        settings: settings,
        force: true,
      );
      if (!mounted) return;
      if (result.hasUpdate) {
        final info = result.update!;
        // 弹窗里直接走应用内下载 + 安装，不再跳浏览器。
        final action = await showUpdateDialog(
          context,
          info,
          currentVersion: result.currentVersion,
          showDontRemind: false,
          controller: context.read<UpdateController>(),
        );
        if (mounted && action.downloadStarted) {
          showBifuToast(context, 'v${info.version} 正在后台下载，上面能看到进度');
        }
        if (mounted && action.openPage) {
          await openReleasePage(context, info);
        }
      } else if (result.error != null) {
        showBifuToast(context, result.error!, level: BannerLevel.warning);
      } else {
        showBifuToast(context, '当前已是最新版本（v${result.currentVersion}）');
      }
    } finally {
      if (mounted) setState(() => _checkingUpdate = false);
    }
  }

  /// 从更新页重新打开更新弹窗：继续下载、重试或安装已经下好的包。
  Future<void> _openUpdateManager(UpdateController updater) async {
    final info = updater.info;
    if (info == null) return;
    final action = await showUpdateDialog(
      context,
      info,
      currentVersion: Updater.displayVersion,
      showDontRemind: false,
      controller: updater,
    );
    if (!mounted) return;
    if (action.downloadStarted) {
      showBifuToast(context, 'v${info.version} 正在后台下载');
    }
    if (action.openPage) {
      await openReleasePage(context, info);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<BifuSettings>();
    final updater = context.watch<UpdateController>();
    final scheme = context.colorScheme;
    return BifuPage(
      title: '应用更新',
      body: ListView(
        padding: EdgeInsets.only(
          top: pageTopInset(context) + 4,
          bottom: MediaQuery.paddingOf(context).bottom + 24,
        ),
        children: [
          const BifuSectionTitle('当前版本'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: BifuCard(
              child: Row(
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    alignment: Alignment.center,
                    decoration: ShapeDecoration(
                      color: scheme.primaryContainer,
                      shape: styleShape(context, AppCorner.lg),
                    ),
                    child: GlyphIcon(
                      SettingsGlyphs.update,
                      size: 24,
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Bifu $_version',
                          style: AppTextStyle.headline.of(context),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          'Flutter + MD Glass · 基于 Zhihu++ 协议重写',
                          style: AppTextStyle.caption1
                              .of(context)
                              .copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const BifuSectionTitle('更新'),
          BifuSettingsGroup(
            children: [
              ListRow(
                leading: const GlyphIcon(SettingsGlyphs.update, size: 20),
                title: const Text('自动检查更新'),
                subtitle: const Text('启动时检测 GitHub 新版本并在首页提醒'),
                trailing: Switch(
                  value: settings.autoCheckUpdate,
                  onChanged: settings.applyAutoCheckUpdate,
                ),
              ),
              BifuListRow(
                leading: const GlyphIcon(SettingsGlyphs.update, size: 20),
                title: const Text('检查更新'),
                subtitle: Text(
                  _checkingUpdate
                      ? '正在检查新版本…'
                      : bifuIsIOS
                      ? '当前版本 $_version · 检测 GitHub 新版本'
                      : '当前版本 $_version · 应用内下载并安装',
                ),
                trailing: _checkingUpdate
                    ? const ActivityIndicator(size: 18)
                    : const GlyphIcon(Glyphs.chevronForward, size: 16),
                onPressed: _checkUpdate,
              ),
              if (bifuSupportsInAppInstall &&
                  updater.isActive &&
                  updater.info != null)
                BifuListRow(
                  leading: const GlyphIcon(SettingsGlyphs.update, size: 20),
                  title: Text('v${updater.info!.version} 安装包'),
                  subtitle: Text(updater.statusText),
                  trailing: updater.isReady
                      ? const Text('安装')
                      : updater.isDownloading || updater.isPaused
                      ? Text(updater.percentLabel)
                      : const GlyphIcon(Glyphs.chevronForward, size: 16),
                  onPressed: () => _openUpdateManager(updater),
                ),
              BifuListRow(
                leading: const GlyphIcon(SettingsGlyphs.network, size: 20),
                title: const Text('GitHub 发布页'),
                subtitle: Text(
                  bifuIsIOS ? '前往发布页获取未签名 IPA（需自签安装）' : '查看最新版本说明与安装包',
                ),
                trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                onPressed: () => openReleasePage(context),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
