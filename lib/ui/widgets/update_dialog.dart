import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/native_channels.dart';
import '../../data/update.dart';
import '../../data/update_controller.dart';
import '../../platform_support.dart';
import '../routes.dart';
import 'common.dart';

/// 更新提示弹窗的返回结果。
class UpdateDialogResult {
  const UpdateDialogResult({
    required this.update,
    required this.dontRemind,
    this.downloadStarted = false,
    this.openPage = false,
  });

  /// 用户点了主按钮（下载 / 继续 / 安装），或者下载已经在后台跑着。
  final bool update;

  /// 用户勾选了「此版本不再提醒」。
  final bool dontRemind;

  /// 这次点的是「下载」而不是「安装」：关掉弹窗后下载仍在后台继续。
  final bool downloadStarted;

  /// 用户要去 GitHub 发布页：由调用方在弹窗关掉之后再打开，别在弹窗里推路由。
  final bool openPage;
}

/// 跳转到 GitHub 最新 Release 页面：优先调系统浏览器，找不到浏览器时回退到内置网页。
Future<void> openReleasePage(BuildContext context, [UpdateInfo? info]) async {
  final target = info?.targetReleaseUrl ?? Updater.latestReleasePage;
  final opened = await NativeChannels.openInSystemBrowser(target);
  if (!opened && context.mounted) {
    await openWebPage(context, target, title: 'Bifu 更新');
  }
}

/// 发现新版本时的提示弹窗。
///
/// 三条路都用同一份 [UpdateController]：点「下载并安装」由内置下载器直接拉 GitHub 附件，
/// 进度、暂停/继续、校验都在弹窗里就地完成；关掉弹窗下载继续跑（设置页还能看到），
/// 下载完自动把包交给系统安装器。没有安装包附件或下载失败时，可以退回 Release 页。
Future<UpdateDialogResult> showUpdateDialog(
  BuildContext context,
  UpdateInfo info, {
  String currentVersion = '',
  bool showDontRemind = true,
  UpdateController? controller,
  bool autoInstall = true,
}) async {
  var dontRemind = false;
  final updateController =
      controller ?? (bifuIsIOS ? null : context.read<UpdateController>());
  final result = await showFloatingDialog<UpdateDialogResult>(
    context: context,
    child: _UpdateDialog(
      info: info,
      currentVersion: currentVersion,
      showDontRemind: showDontRemind,
      controller: updateController,
      autoInstall: autoInstall,
      onDontRemindChanged: (value) => dontRemind = value,
    ),
  );
  // 点背景蒙层或按返回键关闭弹窗时（result == null），依然保留用户勾选的「不再提醒」，
  // 同时也把「下载还在后台跑」这个事实带回去。
  return result ??
      UpdateDialogResult(
        update:
            updateController != null &&
            (updateController.isBusy || updateController.isReady),
        dontRemind: dontRemind,
        downloadStarted: updateController?.isBusy ?? false,
      );
}

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog({
    required this.info,
    required this.currentVersion,
    required this.showDontRemind,
    required this.controller,
    required this.autoInstall,
    required this.onDontRemindChanged,
  });

  final UpdateInfo info;
  final String currentVersion;
  final bool showDontRemind;
  final UpdateController? controller;
  final bool autoInstall;
  final ValueChanged<bool> onDontRemindChanged;

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog>
    with WidgetsBindingObserver {
  bool _dontRemind = false;

  /// 下载完成后自动拉起安装器：只有「用户在这个弹窗里点了下载 / 继续」才置位，
  /// 打开弹窗时包已经在本地的情况仍然要用户自己确认一次。
  bool _awaitingReady = false;

  /// 已经因为「安装未知应用」权限去过系统设置，回前台后自动重试一次。
  bool _retryInstallOnResume = false;

  UpdateController? get _controller => widget.controller;

  /// 弹窗里的进度只反映同一个安装包，别把别的版本的状态混进来。
  bool get _sameTarget =>
      !bifuIsIOS && _controller?.info?.downloadUrl == widget.info.downloadUrl;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller?.addListener(_onControllerChanged);
    _awaitingReady = (_controller?.isBusy ?? false) && _sameTarget;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller?.removeListener(_onControllerChanged);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    if (!_retryInstallOnResume) return;
    _retryInstallOnResume = false;
    unawaited(_install());
  }

  void _onControllerChanged() {
    if (!mounted) return;
    final controller = _controller;
    if (controller != null &&
        _sameTarget &&
        controller.isReady &&
        _awaitingReady &&
        widget.autoInstall) {
      _awaitingReady = false;
      unawaited(_install());
    }
    setState(() {});
  }

  void _toggleDontRemind() {
    final next = !_dontRemind;
    setState(() => _dontRemind = next);
    widget.onDontRemindChanged(next);
  }

  Future<void> _download() async {
    final controller = _controller;
    if (controller == null) return;
    _awaitingReady = true;
    await controller.start(widget.info);
    if (!mounted) return;
    if (controller.hasFailed) {
      showBifuToast(
        context,
        controller.error ?? '下载失败',
        level: BannerLevel.error,
      );
    }
  }

  Future<void> _install() async {
    final controller = _controller;
    if (controller == null) return;
    final result = await controller.install();
    if (!mounted) return;
    if (result.isStarted) {
      showBifuToast(context, '已打开系统安装器，按提示完成安装');
      Navigator.of(context).pop(
        UpdateDialogResult(
          update: true,
          dontRemind: _dontRemind,
          downloadStarted: false,
        ),
      );
      return;
    }
    if (result.needsPermission) {
      _retryInstallOnResume = true;
      final opened = await controller.openInstallPermission();
      if (!mounted) return;
      showBifuToast(
        context,
        opened
            ? '已打开系统设置：允许 Bifu 安装未知应用后返回，会自动继续安装'
            : '请在系统设置里允许 Bifu 安装未知应用，再回来点「立即安装」',
        level: BannerLevel.warning,
      );
      return;
    }
    showBifuToast(
      context,
      result.message.isEmpty ? '启动系统安装器失败' : result.message,
      level: BannerLevel.error,
    );
  }

  void _close({required bool update, bool openPage = false}) {
    Navigator.of(context).pop(
      UpdateDialogResult(
        update: update,
        dontRemind: _dontRemind,
        downloadStarted: !bifuIsIOS && (_controller?.isBusy ?? false),
        openPage: openPage,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final notes = Updater.plainReleaseNotes(widget.info.notes);
    final ios = bifuIsIOS;
    final meta = [
      if (widget.currentVersion.isNotEmpty) '当前版本 v${widget.currentVersion}',
      if (widget.info.sizeLabel.isNotEmpty)
        '${ios ? 'IPA' : '安装包'} ${widget.info.sizeLabel}',
      if (!ios && widget.info.sha256.isNotEmpty) 'sha256 校验',
    ].join(' · ');
    final controller = _controller;
    final phase = _sameTarget && controller != null
        ? controller.phase
        : UpdatePhase.idle;
    final tracked = _sameTarget && controller != null && controller.isActive;

    return AlertDialog(
      title: '发现新版本 v${widget.info.version}',
      actions: _actionsFor(phase),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 240, maxWidth: 320),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (meta.isNotEmpty)
              Text(
                meta,
                style: AppTextStyle.caption1
                    .of(context)
                    .copyWith(color: scheme.onSurfaceVariant),
              ),
            const SizedBox(height: 10),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: tracked ? 140 : 200),
              child: SingleChildScrollView(
                child: Text(
                  notes.isNotEmpty
                      ? notes
                      : ios
                      ? '已发布新版本，请前往 GitHub 发布页查看更新说明与 iOS 安装方式。'
                      : '已发布新版本，下载后可直接在应用内完成安装。',
                  style: AppTextStyle.footnote
                      .of(context)
                      .copyWith(color: scheme.onSurface, height: 1.45),
                ),
              ),
            ),
            if (tracked) ...[
              const SizedBox(height: 14),
              _ProgressBlock(controller: controller, phase: phase),
            ],
            if (ios) ...[
              const SizedBox(height: 10),
              Text(
                'iOS 版不在应用内下载安装；未签名 IPA 需自行签名安装。',
                style: AppTextStyle.caption1
                    .of(context)
                    .copyWith(color: scheme.onSurfaceVariant, height: 1.4),
              ),
            ] else if (!widget.info.canDownloadInApp) ...[
              const SizedBox(height: 10),
              Text(
                '这个版本没有提供 APK 附件，只能到 GitHub 发布页下载。',
                style: AppTextStyle.caption1
                    .of(context)
                    .copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
            if (widget.showDontRemind) ...[
              const SizedBox(height: 12),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _toggleDontRemind,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Checkbox(
                        value: _dontRemind,
                        onChanged: (_) => _toggleDontRemind(),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '此版本不再提醒',
                        style: AppTextStyle.footnote
                            .of(context)
                            .copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _actionsFor(UpdatePhase phase) {
    if (bifuIsIOS) {
      return [
        TextButton(
          onPressed: () => _close(update: false),
          child: const Text('稍后'),
        ),
        TextButton(
          onPressed: () => _close(update: true, openPage: true),
          child: const Text('前往发布页'),
        ),
      ];
    }
    final later = TextButton(
      onPressed: () => _close(update: _controller?.isBusy ?? false),
      child: const Text('稍后'),
    );
    final hide = TextButton(
      onPressed: () => _close(update: true),
      child: const Text('后台下载'),
    );
    switch (phase) {
      case UpdatePhase.idle:
        return [
          later,
          TextButton(
            onPressed: widget.info.canDownloadInApp
                ? _download
                : () => _close(update: false, openPage: true),
            child: Text(widget.info.canDownloadInApp ? '下载并安装' : '去 GitHub 下载'),
          ),
        ];
      case UpdatePhase.downloading:
        return [
          hide,
          TextButton(
            onPressed: () {
              final controller = _controller;
              if (controller != null) unawaited(controller.pause());
            },
            child: const Text('暂停'),
          ),
        ];
      case UpdatePhase.paused:
        return [
          TextButton(
            onPressed: () {
              final controller = _controller;
              if (controller != null) unawaited(controller.cancel());
            },
            child: const Text('取消下载'),
          ),
          TextButton(onPressed: _download, child: const Text('继续')),
        ];
      case UpdatePhase.verifying:
        return [hide];
      case UpdatePhase.ready:
        return [
          later,
          TextButton(onPressed: _install, child: const Text('立即安装')),
        ];
      case UpdatePhase.installing:
        return [
          TextButton(
            onPressed: () => _close(update: true),
            child: const Text('完成'),
          ),
        ];
      case UpdatePhase.failed:
        return [
          TextButton(
            onPressed: () => _close(update: false, openPage: true),
            child: const Text('去发布页'),
          ),
          TextButton(onPressed: _download, child: const Text('重试')),
        ];
    }
  }
}

/// 弹窗里的进度条 + 状态 + 失败提示。
class _ProgressBlock extends StatelessWidget {
  const _ProgressBlock({required this.controller, required this.phase});

  final UpdateController controller;
  final UpdatePhase phase;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final failed = phase == UpdatePhase.failed;
    final indeterminate =
        phase == UpdatePhase.verifying || phase == UpdatePhase.installing;
    final value = indeterminate ? null : controller.progress;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LinearProgressIndicator(
          value: value,
          minHeight: 5,
          backgroundColor: scheme.secondaryContainer,
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Text(
                controller.statusText,
                style: AppTextStyle.caption1
                    .of(context)
                    .copyWith(
                      color: failed ? scheme.error : scheme.onSurfaceVariant,
                    ),
              ),
            ),
            if (phase == UpdatePhase.downloading || phase == UpdatePhase.paused)
              Text(
                controller.percentLabel,
                style: AppTextStyle.caption1
                    .of(context)
                    .copyWith(color: scheme.onSurfaceVariant),
              ),
          ],
        ),
        if (failed) ...[
          const SizedBox(height: 6),
          Text(
            '可以点「重试」续传，或者到 GitHub 发布页手动下载。',
            style: AppTextStyle.caption1
                .of(context)
                .copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ],
    );
  }
}
