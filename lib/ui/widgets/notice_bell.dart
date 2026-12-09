import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../../data/notice_center.dart';
import '../routes.dart';
import 'glyphs.dart';

/// 顶栏的通知铃铛：未读数画成右上角的小红标，点开进通知中心。
///
/// 单独抽成一个 widget，只订阅 [NoticeCenter.unreadCount]：未读数一变只重建这颗
/// 铃铛，不带着整页信息流一起重建。
class NoticeBellButton extends StatelessWidget {
  const NoticeBellButton({super.key});

  @override
  Widget build(BuildContext context) {
    return Selector<NoticeCenter, int>(
      selector: (_, center) => center.unreadCount,
      builder: (context, unread, _) => IconButton(
        onPressed: () => openNoticeCenter(context),
        tooltip: unread > 0 ? '通知中心（$unread 条未读）' : '通知中心',
        icon: Stack(
          clipBehavior: Clip.none,
          children: [
            const GlyphIcon(BifuGlyphs.bell, size: 20),
            if (unread > 0)
              Positioned(
                right: -5,
                top: -4,
                child: Container(
                  constraints: const BoxConstraints(minWidth: 15),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 1,
                  ),
                  alignment: Alignment.center,
                  decoration: ShapeDecoration(
                    color: context.colorScheme.error,
                    shape: AppShape.full,
                  ),
                  child: Text(
                    unread > 99 ? '99+' : '$unread',
                    style: AppTextStyle.caption2.of(context).copyWith(
                      color: const Color(0xFFFFFFFF),
                      height: 1.15,
                      fontWeight: FontWeightScope.resolve(
                        context,
                        FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
