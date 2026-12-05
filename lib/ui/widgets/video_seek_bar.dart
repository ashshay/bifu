import 'package:flutter/widgets.dart';

/// 视频进度条：一条整宽的轨道 + 白色圆点，整个高度都是命中区。
///
/// 与 hobo 播放页同一条规矩：**必须自己声明横向拖动**。
/// 视频页走 prism 的 `CardPageRoute`，整页外面套着 `DragBackRouteMixin` 的
/// 横向拖拽识别器（跟手返回）——进度条只有 `onTapDown` 时手指一横向移动就没
/// 有成员接管，竞技场里只剩跟手返回，于是「拖进度条」变成「把整页往右拖」。
/// 声明 `onHorizontalDrag*` 后进度条命中更深、先进竞技场，横向拖动归它，
/// 页面不动；命中区抬到 32dp，点哪跳哪。
class BifuVideoSeekBar extends StatefulWidget {
  const BifuVideoSeekBar({
    super.key,
    required this.position,
    required this.duration,
    required this.onSeek,
    required this.onScrubChanged,
    this.trackHeight = 4,
    this.height = 32,
  });

  /// 控制器当前进度（没在拖动时按它画）。
  final Duration position;

  /// 总时长；为 0 时（还没拿到时长）不响应手势。
  final Duration duration;

  /// 按下 / 拖动中持续回调目标位置。
  final ValueChanged<Duration> onSeek;

  /// 开始拖动（true）与松手 / 取消（false），外层据此暂停控件自动隐藏。
  final ValueChanged<bool> onScrubChanged;

  final double trackHeight;
  final double height;

  @override
  State<BifuVideoSeekBar> createState() => _BifuVideoSeekBarState();
}

class _BifuVideoSeekBarState extends State<BifuVideoSeekBar> {
  /// 按住 / 拖动中的比例；非空时以它为准，不被控制器的滞后进度拉回去。
  double? _scrubRatio;

  double _ratioAt(double dx, double width) {
    if (width <= 0) return 0;
    return (dx / width).clamp(0.0, 1.0).toDouble();
  }

  Duration _target(double ratio) {
    final total = widget.duration.inMilliseconds;
    return Duration(milliseconds: (total * ratio).round());
  }

  void _start(double dx, double width) {
    if (widget.duration <= Duration.zero) return;
    final ratio = _ratioAt(dx, width);
    setState(() => _scrubRatio = ratio);
    widget.onScrubChanged(true);
    widget.onSeek(_target(ratio));
  }

  void _update(double dx, double width) {
    if (_scrubRatio == null) return;
    final ratio = _ratioAt(dx, width);
    setState(() => _scrubRatio = ratio);
    widget.onSeek(_target(ratio));
  }

  void _end() {
    if (_scrubRatio == null) return;
    widget.onSeek(_target(_scrubRatio!));
    if (mounted) setState(() => _scrubRatio = null);
    widget.onScrubChanged(false);
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.duration.inMilliseconds;
    final ratio =
        _scrubRatio ??
        (total <= 0
            ? 0.0
            : (widget.position.inMilliseconds / total)
                  .clamp(0.0, 1.0)
                  .toDouble());
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final track = widget.trackHeight;
        final trackTop = (widget.height - track) / 2;
        final thumb = _scrubRatio == null ? 10.0 : 14.0;
        final fill = (width * ratio).clamp(0.0, width).toDouble();
        final thumbLeft = (fill - thumb / 2)
            .clamp(0.0, (width - thumb).clamp(0.0, width))
            .toDouble();
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          // 横向拖动归自己，别让整页的跟手返回抢走。
          onHorizontalDragStart: (d) => _start(d.localPosition.dx, width),
          onHorizontalDragUpdate: (d) => _update(d.localPosition.dx, width),
          onHorizontalDragEnd: (_) => _end(),
          onHorizontalDragCancel: _end,
          // 轻点：按下就跳，抬起收尾，不必先移动过拖动阈值。
          onTapDown: (d) => _start(d.localPosition.dx, width),
          onTapUp: (_) => _end(),
          child: SizedBox(
            height: widget.height,
            child: Stack(
              children: [
                Positioned(
                  left: 0,
                  right: 0,
                  top: trackTop,
                  height: track,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0x4DFFFFFF),
                      borderRadius: BorderRadius.circular(track / 2),
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  top: trackTop,
                  height: track,
                  width: fill,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFFFFF),
                      borderRadius: BorderRadius.circular(track / 2),
                    ),
                  ),
                ),
                Positioned(
                  left: thumbLeft,
                  top: (widget.height - thumb) / 2,
                  width: thumb,
                  height: thumb,
                  child: const DecoratedBox(
                    decoration: BoxDecoration(
                      color: Color(0xFFFFFFFF),
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
