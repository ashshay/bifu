import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/custom_images.dart';
import '../../data/settings.dart';
import 'common.dart';

/// 个人页头图的动作菜单：选一张新图，或恢复知乎默认头图。
Future<void> chooseProfileCover(BuildContext context, String uid) async {
  if (uid.isEmpty) return;
  final settings = context.read<BifuSettings>();
  final hasCustom = storedImageExists(settings.profileCoverFor(uid));
  final picked = await showBifuChoices<int>(
    context,
    title: '个人页头图',
    actionIcons: true,
    choices: [
      BifuChoice(value: 0, label: hasCustom ? '更换头图' : '从相册选择头图'),
      if (hasCustom) const BifuChoice(value: 1, label: '恢复默认头图'),
    ],
  );
  if (picked == null || !context.mounted) return;
  switch (picked) {
    case 0:
      unawaited(pickProfileCover(context, uid));
    case 1:
      unawaited(resetProfileCover(context, uid));
  }
}

/// 从相册选头图，复制进本机私有目录并记到该 uid 名下（不写回知乎）。
Future<void> pickProfileCover(BuildContext context, String uid) async {
  if (uid.isEmpty) return;
  final settings = context.read<BifuSettings>();
  final old = settings.profileCoverFor(uid);
  final safeUid = uid.replaceAll(RegExp(r'[^0-9A-Za-z_-]'), '_');
  try {
    final path = await pickAndStoreImage(
      category: 'profile',
      name: 'cover_$safeUid',
      maxWidth: 2000,
    );
    if (path == null) return;
    if (!context.mounted) {
      unawaited(deleteStoredImage(path));
      return;
    }
    settings.applyProfileCover(uid, path);
    unawaited(deleteStoredImage(old));
    showBifuToast(context, '个人页头图已更新（仅本机生效）');
  } on Object catch (e) {
    if (context.mounted) {
      showBifuToast(context, '选择图片失败：$e', level: BannerLevel.error);
    }
  }
}

/// 清掉该 uid 的本机头图，回到知乎资料里的默认封面。
Future<void> resetProfileCover(BuildContext context, String uid) async {
  if (uid.isEmpty) return;
  final settings = context.read<BifuSettings>();
  final old = settings.profileCoverFor(uid);
  if (old.isEmpty) return;
  settings.clearProfileCover(uid);
  unawaited(deleteStoredImage(old));
  if (context.mounted) showBifuToast(context, '已恢复知乎默认头图');
}
