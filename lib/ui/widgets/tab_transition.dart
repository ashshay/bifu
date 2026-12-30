import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

/// 保留 [IndexedStack] 的页面状态，切换底部页签时播放一次轻量 Fade-Through。
///
/// Prism 与 M3 共用：Prism 的底栏镜片负责选中迁移，这里补页内容转场，
/// 两种风格下点底栏切页都有过渡；系统「移除动画」时直接切页。
class TabCrossFadeHost extends StatefulWidget {
  const TabCrossFadeHost({
    super.key,
    required this.index,
    required this.children,
  });

  final int index;
  final List<Widget> children;

  @override
  State<TabCrossFadeHost> createState() => _TabCrossFadeHostState();
}

class _TabCrossFadeHostState extends State<TabCrossFadeHost>
    with SingleTickerProviderStateMixin {
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: M3Motion.fadeThroughDuration,
    value: 1,
  );

  @override
  void didUpdateWidget(covariant TabCrossFadeHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index && !context.disableAnimations) {
      _fade.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final stack = IndexedStack(index: widget.index, children: widget.children);
    if (context.disableAnimations) return stack;
    return FadeTransition(
      opacity: CurvedAnimation(
        parent: _fade,
        curve: Easing.emphasizedDecelerate,
      ),
      child: stack,
    );
  }
}
