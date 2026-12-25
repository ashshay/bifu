import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart' hide PredictiveBackHost;

import 'predictive_back.dart';

/// 统一的页面推入方式：Prism 走卡片转场，M3 走 Shared Axis X，统一接入预测性返回。
///
/// [capped] 为真时把推入页也收进居中的内容列：平板上的二级页在根 Navigator
/// 上，不在主壳的内容列里，不在这里收口就只剩四个主格是窄的、详情页仍满宽。
/// 手机形态 [ContentColumn] 不生效（`contentMaxWidth` 是无穷大），逐像素不变。
/// 沉浸式页面（视频播放、看图）传 `false` 保持整页。
Future<T?> pushPage<T>(
  BuildContext context,
  Widget page, {
  bool dragBack = true,
  bool capped = true,
}) {
  final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  Widget wrapPage(BuildContext routeContext) {
    final host = PredictiveBackHost(child: page);
    if (!capped) return host;
    final scaffold = Theme.of(routeContext).scaffoldBackgroundColor;
    return ContentColumn(
      // 背景图模式下主题的半透明表面已经叠在背景之上，内容列再铺一层
      // 同色底会把背景图挡掉一大半；普通模式保持原来的页面底色。
      backgroundColor: scaffold.a < 1 ? const Color(0x00000000) : scaffold,
      child: host,
    );
  }

  if (context.isM3) {
    return Navigator.of(context).push<T>(
      SharedAxisPageRoute<T>(
        builder: wrapPage,
        dragBackEnabled: dragBack,
        reduceMotion: reduceMotion,
      ),
    );
  }
  return Navigator.of(context).push<T>(
    CardPageRoute<T>(
      builder: wrapPage,
      dragBackEnabled: dragBack,
      reduceMotion: reduceMotion,
    ),
  );
}

/// 详情类页面：宽屏写进右栏，窄屏与改造前一样整页推入。
///
/// 已经在右栏里时一律推入右栏自己的 Navigator，这样「回答 → 评论 → 用户主页」
/// 的下钻留在右半边，不会盖住左边的列表。
///
/// [selection] 给列表用来标记当前选中的是哪一项（见 `DetailPaneScope`）。
Future<T?> openDetail<T>(
  BuildContext context,
  Widget page, {
  Object? selection,
  bool dragBack = true,
}) {
  final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  final pane = DetailPaneScope.maybeOf(context);
  if (pane == null) {
    return pushPage<T>(context, page, dragBack: dragBack);
  }
  if (pane.owns(context)) {
    return Navigator.of(context).push<T>(
      context.isM3
          ? SharedAxisPageRoute<T>(
              builder: (_) => PredictiveBackHost(child: page),
              dragBackEnabled: dragBack,
              reduceMotion: reduceMotion,
            )
          : CardPageRoute<T>(
              builder: (_) => PredictiveBackHost(child: page),
              dragBackEnabled: dragBack,
              reduceMotion: reduceMotion,
            ),
    );
  }
  if (context.canShowTwoPane) {
    pane.show((_) => page, selection: selection);
    return Future<T?>.value();
  }
  return pushPage<T>(context, page, dragBack: dragBack);
}

Future<T?> openDialog<T>(BuildContext context, Widget child) =>
    showFloatingDialog<T>(context: context, child: child);
