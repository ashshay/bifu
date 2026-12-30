import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// 记录最近一次真实键盘高度，供表情面板撑到与键盘等高。
///
/// 只接受更大的高度，避免键盘弹出 / 收起动画的中间值覆盖完整高度；
/// 切到表情面板、键盘收起后，最后一次高度仍会保留。
mixin KeyboardHeightCapture<T extends StatefulWidget> on State<T> {
  double _capturedKeyboardHeight = 0;

  /// 最近一次真实键盘高度（逻辑像素），尚未捕获到键盘时为 0。
  double get capturedKeyboardHeight => _capturedKeyboardHeight;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final media = MediaQuery.maybeOf(context);
    final keyboard = media?.viewInsets.bottom ?? 0.0;
    if (keyboard > 0 && keyboard > _capturedKeyboardHeight) {
      _capturedKeyboardHeight = keyboard;
    }
  }

  /// 表情面板内容高度：与最近一次真实键盘等高；没有记录过键盘时用
  /// [fallback]。
  ///
  /// 面板总高度为 `height + bottomPadding`，所以这里先减去 [bottomPadding]，
  /// 保证含底部安全区的总高度正好等于键盘高度，切换表情时上方输入区不跳动。
  double emojiPanelHeight(double fallback, double bottomPadding) {
    if (_capturedKeyboardHeight <= 0) return fallback;
    return math.max(0.0, _capturedKeyboardHeight - bottomPadding);
  }
}
