import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../widgets/common.dart';

/// 软件交流群信息：设置页入口与首次启动提示共用，三端保持同一群名、群号与头像。
const communityGroupName = 'AAAsoft深入交流';
const communityGroupNumber = '1015923440';
const communityGroupAvatarAsset = 'assets/community/group_avatar.jpg';

/// 复制群号；页面与首次启动弹窗共用，复制后给轻提示。
Future<void> copyCommunityGroupNumber(BuildContext context) async {
  try {
    await Clipboard.setData(
      const ClipboardData(text: communityGroupNumber),
    );
  } on Object {
    if (context.mounted) {
      showBifuToast(
        context,
        '复制群号失败，请长按群号手动复制',
        level: BannerLevel.warning,
      );
    }
    return;
  }
  if (!context.mounted) return;
  showBifuToast(context, '群号 $communityGroupNumber 已复制');
}

/// 软件交流群页面：展示群名、群号与复制按钮。
class CommunityGroupPage extends StatelessWidget {
  const CommunityGroupPage({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final caption = AppTextStyle.footnote
        .of(context)
        .copyWith(color: scheme.onSurfaceVariant, height: 1.5);
    return BifuPage(
      title: '软件交流群',
      leading: const BifuBackButton(),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          pageTopInset(context),
          16,
          pageBottomInset(context),
        ),
        children: [
          const SizedBox(height: 12),
          BifuCard(
            padding: const EdgeInsets.fromLTRB(20, 26, 20, 24),
            child: Column(
              children: [
                const _CommunityGroupAvatar(size: 96),
                const SizedBox(height: 16),
                Text(
                  communityGroupName,
                  textAlign: TextAlign.center,
                  style: AppTextStyle.title2
                      .of(context)
                      .copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 18),
                Text(
                  'QQ 群号',
                  style: AppTextStyle.caption1
                      .of(context)
                      .copyWith(color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: 4),
                Text(
                  communityGroupNumber,
                  textAlign: TextAlign.center,
                  style: AppTextStyle.title1.of(context).copyWith(
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.2,
                    color: scheme.primary,
                  ),
                ),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    key: const ValueKey('community-group-copy'),
                    onPressed: () => copyCommunityGroupNumber(context),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        GlyphIcon(
                          Glyphs.copy,
                          size: 18,
                          color: scheme.onPrimary,
                        ),
                        const SizedBox(width: 8),
                        const Text('复制群号'),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Text(
            '在 QQ 中搜索上方群号即可申请加入 $communityGroupName。\n'
            '群号变更会以群内公告与本页面为准。',
            textAlign: TextAlign.center,
            style: caption,
          ),
        ],
      ),
    );
  }
}

/// 更新后首次启动的交流群提示；可直接复制群号。
Future<void> showCommunityGroupDialog(BuildContext context) {
  return showFloatingDialog<void>(
    context: context,
    child: const _CommunityGroupDialog(),
  );
}

class _CommunityGroupDialog extends StatelessWidget {
  const _CommunityGroupDialog();

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return AlertDialog(
      title: '软件交流群',
      showRim: false,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('稍后'),
        ),
        TextButton(
          key: const ValueKey('community-group-dialog-copy'),
          onPressed: () async {
            await copyCommunityGroupNumber(context);
            if (context.mounted) Navigator.of(context).pop();
          },
          child: const Text('复制群号'),
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const _CommunityGroupAvatar(size: 64),
          const SizedBox(height: 12),
          Text(
            communityGroupName,
            textAlign: TextAlign.center,
            style: AppTextStyle.headline
                .of(context)
                .copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          Text(
            '群号 $communityGroupNumber',
            textAlign: TextAlign.center,
            style: AppTextStyle.title3
                .of(context)
                .copyWith(color: scheme.primary, letterSpacing: 0.6),
          ),
          const SizedBox(height: 10),
          Text(
            '欢迎加入交流群反馈问题与交流使用体验。\n点击下方按钮可复制群号，在 QQ 中搜索即可加入。',
            textAlign: TextAlign.center,
            style: AppTextStyle.footnote
                .of(context)
                .copyWith(color: scheme.onSurfaceVariant, height: 1.45),
          ),
        ],
      ),
    );
  }
}

/// 群头像：用高清圆图替换早期的人员占位图标。
class _CommunityGroupAvatar extends StatelessWidget {
  const _CommunityGroupAvatar({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return Semantics(
      image: true,
      label: '软件交流群头像',
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: scheme.primaryContainer,
          border: Border.all(
            color: scheme.outlineVariant.withValues(alpha: 0.45),
            width: 1,
          ),
        ),
        child: ClipOval(
          child: Image.asset(
            communityGroupAvatarAsset,
            key: ValueKey('community-group-avatar-${size.round()}'),
            width: size,
            height: size,
            fit: BoxFit.cover,
            filterQuality: FilterQuality.medium,
          ),
        ),
      ),
    );
  }
}
