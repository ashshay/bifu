import 'package:bifu/ui/widgets/common.dart';
import 'package:bifu/ui/widgets/glyphs.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/icons/icons.dart';

void main() {
  test('动作菜单按文案语义映射单线图标，具体规则优先于通用词', () {
    expect(actionGlyphForLabel('复制链接'), BifuGlyphs.copyLink);
    expect(actionGlyphForLabel('复制评论内容'), Glyphs.copy);
    expect(actionGlyphForLabel('私信作者'), BifuGlyphs.sendDm);
    expect(actionGlyphForLabel('转发链'), BifuGlyphs.repostChain);
    expect(actionGlyphForLabel('归档到本地'), BifuGlyphs.archive);
    expect(actionGlyphForLabel('生成长图'), ActionGlyphs.longImage);
    expect(actionGlyphForLabel('分享图片'), BifuGlyphs.image);
    expect(actionGlyphForLabel('删除评论'), BifuGlyphs.delete);
    expect(actionGlyphForLabel('回复这条评论'), BifuGlyphs.comment);
    expect(actionGlyphForLabel('取消收藏'), ActionGlyphs.bookmarkOutline);
    expect(actionGlyphForLabel('屏蔽用户'), ActionGlyphs.block);
    expect(actionGlyphForLabel('在系统浏览器打开'), BifuGlyphs.openExternal);
    expect(actionGlyphForLabel('未知动作'), ActionGlyphs.moreHorizontal);
  });
}
