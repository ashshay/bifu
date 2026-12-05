import 'dart:collection';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import 'zhihu_emojis.dart';

final RegExp _langClassRe = RegExp(r'language-([a-zA-Z0-9_+-]+)');
final RegExp _whitespaceRe = RegExp(r'\s+');
final RegExp _collapseSpacesRe = RegExp(r'[\r\n\t]+');
final RegExp _zhimgImageExtRe = RegExp(
  r'\.(png|jpe?g|gif|webp)(\?|$)',
  caseSensitive: false,
);
final RegExp _multiNewlineRe = RegExp(r'\n{3,}');
final RegExp _videoIdRe = RegExp(r'/video/(\d+)');

const int _richHtmlCacheLimit = 256;
const int _stripHtmlCacheLimit = 512;
const int _commentHtmlCacheLimit = 512;

final LinkedHashMap<String, ParsedRichContent> _richHtmlCache =
    LinkedHashMap<String, ParsedRichContent>();
final LinkedHashMap<String, String> _stripHtmlCache =
    LinkedHashMap<String, String>();
final LinkedHashMap<String, ParsedCommentContent> _commentHtmlCache =
    LinkedHashMap<String, ParsedCommentContent>();

V _lruGetOrPut<V>(
  LinkedHashMap<String, V> cache,
  int limit,
  String key,
  V Function() build,
) {
  final hit = cache.remove(key);
  if (hit != null) {
    cache[key] = hit;
    return hit;
  }
  final created = build();
  if (cache.length >= limit) {
    cache.remove(cache.keys.first);
  }
  cache[key] = created;
  return created;
}

/// 知乎长文 HTML 的行内节点。
sealed class InlineNode {
  const InlineNode();
}

class TextInline extends InlineNode {
  const TextInline(
    this.text, {
    this.bold = false,
    this.italic = false,
    this.code = false,
    this.strike = false,
    this.sup = false,
    this.highlight = false,
  });

  final String text;
  final bool bold;
  final bool italic;
  final bool code;
  final bool strike;
  final bool sup;
  final bool highlight;
}

class LinkInline extends InlineNode {
  const LinkInline({
    required this.text,
    required this.href,
    this.bold = false,
    this.italic = false,
  });

  final String text;
  final String href;
  final bool bold;
  final bool italic;
}

class MathInline extends InlineNode {
  const MathInline(this.tex);
  final String tex;
}

/// 知乎长文 HTML 的块级节点。
sealed class ContentBlock {
  const ContentBlock();
}

class ParagraphBlock extends ContentBlock {
  const ParagraphBlock(this.inlines, {this.paragraphId = ''});
  final List<InlineNode> inlines;
  final String paragraphId;
}

class HeadingBlock extends ContentBlock {
  const HeadingBlock({required this.level, required this.text});
  final int level;
  final String text;
}

class QuoteBlock extends ContentBlock {
  const QuoteBlock(this.inlines, {this.cite = ''});
  final List<InlineNode> inlines;

  /// 被引用内容的地址（想法引用回答/文章/想法时给出），为空表示纯排版引用块。
  final String cite;
}

class CodeBlock extends ContentBlock {
  const CodeBlock({required this.code, this.language = ''});
  final String code;
  final String language;
}

class ListBlock extends ContentBlock {
  const ListBlock({required this.ordered, required this.items});
  final bool ordered;
  final List<List<InlineNode>> items;
}

class ImageBlock extends ContentBlock {
  const ImageBlock({
    required this.url,
    required this.originalUrl,
    this.width,
    this.height,
    this.caption = '',
  });

  final String url;
  final String originalUrl;
  final int? width;
  final int? height;
  final String caption;

  double? get aspectRatio =>
      (width != null && height != null && width! > 0 && height! > 0)
      ? width! / height!
      : null;
}

class VideoBlock extends ContentBlock {
  const VideoBlock({
    required this.title,
    required this.url,
    this.videoId = '',
    this.coverUrl = '',
  });

  final String title;
  final String url;
  final String videoId;
  final String coverUrl;
}

class LinkCardBlock extends ContentBlock {
  const LinkCardBlock({required this.title, required this.href});
  final String title;
  final String href;
}

class MathBlock extends ContentBlock {
  const MathBlock(this.tex);
  final String tex;
}

class DividerBlock extends ContentBlock {
  const DividerBlock();
}

class TableBlock extends ContentBlock {
  const TableBlock(this.rows);
  final List<List<String>> rows;
}

/// 解析结果：块列表 + 文内全部无水印原图地址（供图片画廊滑动）。
class ParsedRichContent {
  const ParsedRichContent({required this.blocks, required this.imageUrls});

  final List<ContentBlock> blocks;
  final List<String> imageUrls;
}

/// 将知乎回答/文章/问题 HTML 解析为结构化 AST，便于原生 Sliver 高性能渲染（带 LRU 缓存）。
ParsedRichContent parseZhihuHtml(String html) {
  if (html.trim().isEmpty) {
    return const ParsedRichContent(blocks: [], imageUrls: []);
  }
  return _lruGetOrPut(_richHtmlCache, _richHtmlCacheLimit, html, () {
    return _parseZhihuHtmlUncached(html);
  });
}

ParsedRichContent _parseZhihuHtmlUncached(String html) {
  final fragment = html_parser.parseFragment(html);
  final blocks = <ContentBlock>[];
  final images = <String>[];

  void collectBlocks(List<dom.Node> nodes) {
    final looseInlines = <InlineNode>[];

    void flushLoose() {
      final cleaned = _trimInlines(looseInlines);
      if (cleaned.isNotEmpty) {
        blocks.add(ParagraphBlock(cleaned));
      }
      looseInlines.clear();
    }

    for (final node in nodes) {
      if (node is dom.Text) {
        final text = _collapseSpaces(node.text);
        if (text.trim().isNotEmpty) {
          looseInlines.add(TextInline(text));
        }
        continue;
      }
      if (node is! dom.Element) continue;
      final tag = node.localName?.toLowerCase() ?? '';
      if (tag == 'noscript' || tag == 'script' || tag == 'style') continue;

      if (tag == 'p') {
        flushLoose();
        // 单独只包含一个块级公式或图片的 <p> 直接提升为块。
        final soleImg = _soleElementChild(node, 'img');
        if (soleImg != null) {
          final mathTex = _extractMathTex(soleImg);
          if (mathTex != null) {
            blocks.add(MathBlock(mathTex));
            continue;
          }
          final img = _extractImage(soleImg);
          if (img != null) {
            images.add(img.originalUrl);
            blocks.add(img);
            continue;
          }
        }
        final soleSpanMath = _soleMathSpan(node);
        if (soleSpanMath != null) {
          blocks.add(MathBlock(soleSpanMath));
          continue;
        }
        // 处理段落中夹杂的图片
        final inlines = <InlineNode>[];
        _collectInlinesWithBlockImages(
          node.nodes,
          inlines,
          onBlockImage: (img) {
            final flushed = _trimInlines(inlines);
            if (flushed.isNotEmpty) {
              blocks.add(
                ParagraphBlock(
                  flushed,
                  paragraphId: node.attributes['data-pid'] ?? '',
                ),
              );
              inlines.clear();
            }
            images.add(img.originalUrl);
            blocks.add(img);
          },
        );
        final flushed = _trimInlines(inlines);
        if (flushed.isNotEmpty) {
          blocks.add(
            ParagraphBlock(
              flushed,
              paragraphId: node.attributes['data-pid'] ?? '',
            ),
          );
        }
        continue;
      }

      if (tag == 'h1' || tag == 'h2' || tag == 'h3' || tag == 'h4') {
        flushLoose();
        final text = node.text.trim();
        if (text.isNotEmpty) {
          blocks.add(HeadingBlock(level: int.parse(tag[1]), text: text));
        }
        continue;
      }

      if (tag == 'blockquote') {
        flushLoose();
        final inlines = <InlineNode>[];
        _collectInlines(node.nodes, inlines);
        final cleaned = _trimInlines(inlines);
        // 想法引用回答/文章/想法时，被引用内容的地址在 cite 里；丢掉它就再也打不开原文。
        final cite = _unwrapZhihuRedirect(
          (node.attributes['cite'] ?? '').trim(),
        );
        if (cleaned.isNotEmpty) blocks.add(QuoteBlock(cleaned, cite: cite));
        continue;
      }

      if (tag == 'pre') {
        flushLoose();
        final codeEl = node.querySelector('code');
        final langClass = codeEl?.className ?? node.className;
        final langMatch = _langClassRe.firstMatch(langClass);
        final code = (codeEl?.text ?? node.text).trimRight();
        if (code.isNotEmpty) {
          blocks.add(CodeBlock(code: code, language: langMatch?.group(1) ?? ''));
        }
        continue;
      }

      if (tag == 'ul' || tag == 'ol') {
        flushLoose();
        final items = <List<InlineNode>>[];
        for (final li in node.children.where((c) => c.localName == 'li')) {
          final inlines = <InlineNode>[];
          _collectInlines(li.nodes, inlines);
          final cleaned = _trimInlines(inlines);
          if (cleaned.isNotEmpty) items.add(cleaned);
        }
        if (items.isNotEmpty) {
          blocks.add(ListBlock(ordered: tag == 'ol', items: items));
        }
        continue;
      }

      if (tag == 'figure') {
        flushLoose();
        final imgEl = node.querySelector('img');
        final caption = node.querySelector('figcaption')?.text.trim() ?? '';
        if (imgEl != null) {
          final img = _extractImage(imgEl, caption: caption);
          if (img != null) {
            images.add(img.originalUrl);
            blocks.add(img);
          }
        }
        continue;
      }

      if (tag == 'img') {
        final mathTex = _extractMathTex(node);
        if (mathTex != null) {
          looseInlines.add(MathInline(mathTex));
          continue;
        }
        flushLoose();
        final img = _extractImage(node);
        if (img != null) {
          images.add(img.originalUrl);
          blocks.add(img);
        }
        continue;
      }

      if (tag == 'hr') {
        flushLoose();
        blocks.add(const DividerBlock());
        continue;
      }

      if (tag == 'table') {
        flushLoose();
        final rows = <List<String>>[];
        for (final tr in node.querySelectorAll('tr')) {
          final cells = tr.children
              .where((c) => c.localName == 'td' || c.localName == 'th')
              .map((c) => c.text.trim())
              .toList();
          if (cells.isNotEmpty) rows.add(cells);
        }
        if (rows.isNotEmpty) blocks.add(TableBlock(rows));
        continue;
      }

      // 知乎视频的另外两种写法：<iframe src=".../video/{id}"> 与携带
      // data-video-id / data-lens-id 的播放器容器（视频回答、想法视频）。
      if (tag == 'iframe') {
        flushLoose();
        final src = _unwrapZhihuRedirect(
          (node.attributes['src'] ?? '').trim(),
        );
        final vid =
            node.attributes['data-video-id'] ??
            node.attributes['data-lens-id'] ??
            '';
        final videoId = vid.trim().isNotEmpty
            ? vid.trim()
            : (_videoIdRe.firstMatch(src)?.group(1) ?? '');
        if (videoId.isNotEmpty) {
          blocks.add(
            VideoBlock(
              title: (node.attributes['data-title'] ?? '知乎视频').trim(),
              url: src,
              videoId: videoId,
              coverUrl: (node.attributes['data-poster'] ?? '').trim(),
            ),
          );
        }
        continue;
      }

      if (tag == 'div' || tag == 'section' || tag == 'article') {
        final deepVideoId =
            node.attributes['data-video-id'] ??
            node.attributes['data-lens-id'] ??
            '';
        if (deepVideoId.trim().isNotEmpty) {
          flushLoose();
          blocks.add(
            VideoBlock(
              title:
                  (node.attributes['data-title'] ??
                          node.querySelector('.video-box-title')?.text.trim() ??
                          '知乎视频')
                      .trim(),
              url:
                  (node.attributes['data-url'] ??
                          node.attributes['data-href'] ??
                          '')
                      .trim(),
              videoId: deepVideoId.trim(),
              coverUrl: (node.attributes['data-poster'] ?? '').trim(),
            ),
          );
          continue;
        }
      }

      if (tag == 'a') {
        final cls = node.className;
        var href = _unwrapZhihuRedirect(node.attributes['href'] ?? '');
        // 想法里引用文章/回答/想法的卡片（`a.link-box`）把真实地址放在 data-icon-name，
        // href 只是图标名（如 `zhicon_icon_24_paper_plain_text`），按 href 跳转会打开空白。
        if (cls.contains('link-box') || href.startsWith('zhicon_')) {
          final real =
              (node.attributes['data-icon-name'] ??
                      node.attributes['data-original-url'] ??
                      '')
                  .trim();
          if (real.startsWith('http')) {
            href = _unwrapZhihuRedirect(real);
          }
        }
        if (cls.contains('video-box')) {
          flushLoose();
          final title =
              node.querySelector('.video-box-title')?.text.trim() ??
              node.attributes['data-name']?.trim() ??
              '查看知乎视频';
          final cover = node.attributes['data-poster'] ?? '';
          final vid = node.attributes['data-lens-id'] ?? '';
          blocks.add(
            VideoBlock(title: title, url: href, videoId: vid, coverUrl: cover),
          );
          continue;
        }
        if (cls.contains('link-card') || cls.contains('link-box')) {
          flushLoose();
          final title =
              (node.attributes['data-text'] ??
                      node.querySelector('span.content')?.text ??
                      node.querySelector('span.title')?.text ??
                      node.text)
                  .trim();
          blocks.add(
            LinkCardBlock(
              title: title.isEmpty ? href : title,
              href: href,
            ),
          );
          continue;
        }
        final text = node.text.trim();
        if (text.isNotEmpty) {
          looseInlines.add(LinkInline(text: text, href: href));
        }
        continue;
      }

      if (tag == 'div' || tag == 'section' || tag == 'article') {
        flushLoose();
        collectBlocks(node.nodes);
        continue;
      }

      _collectInlines([node], looseInlines);
    }

    flushLoose();
  }

  collectBlocks(fragment.nodes);
  return ParsedRichContent(
    blocks: List<ContentBlock>.unmodifiable(blocks),
    imageUrls: List<String>.unmodifiable(images),
  );
}

/// 纯文本提取（用于列表摘要与关键词过滤，带 LRU 缓存）。
String stripHtmlText(String html) {
  if (html.isEmpty) return '';
  if (!html.contains('<') && !html.contains('&')) return html.trim();
  return _lruGetOrPut(_stripHtmlCache, _stripHtmlCacheLimit, html, () {
    final doc = html_parser.parseFragment(html);
    return doc.text?.replaceAll(_whitespaceRe, ' ').trim() ?? '';
  });
}

dom.Element? _soleElementChild(dom.Element parent, String tagName) {
  dom.Element? found;
  for (final n in parent.nodes) {
    if (n is dom.Text && n.text.trim().isEmpty) continue;
    if (n is dom.Element && n.localName?.toLowerCase() == tagName) {
      if (found != null) return null;
      found = n;
    } else {
      return null;
    }
  }
  return found;
}

String? _soleMathSpan(dom.Element parent) {
  final span = _soleElementChild(parent, 'span');
  if (span == null) return null;
  if (span.classes.contains('ztext-math')) {
    final tex = span.attributes['data-tex'] ?? span.text;
    return tex.trim().isEmpty ? null : tex.trim();
  }
  return null;
}

String? _extractMathTex(dom.Element img) {
  if (img.attributes['eeimg'] == '1' ||
      img.classes.contains('ztext-math') ||
      (img.attributes['src'] ?? '').contains('www.zhihu.com/equation')) {
    final alt = img.attributes['alt'] ?? img.attributes['data-formula'] ?? '';
    if (alt.trim().isNotEmpty) return alt.trim();
  }
  return null;
}

ImageBlock? _extractImage(dom.Element img, {String caption = ''}) {
  if (img.classes.contains('avatar') || img.classes.contains('icon')) {
    return null;
  }
  final original =
      img.attributes['data-original'] ??
      img.attributes['data-actualsrc'] ??
      img.attributes['src'] ??
      '';
  final display =
      img.attributes['data-actualsrc'] ??
      img.attributes['data-original'] ??
      img.attributes['src'] ??
      '';
  if (display.isEmpty || display.startsWith('data:image/svg')) return null;
  final w = int.tryParse(
    img.attributes['data-rawwidth'] ?? img.attributes['width'] ?? '',
  );
  final h = int.tryParse(
    img.attributes['data-rawheight'] ?? img.attributes['height'] ?? '',
  );
  return ImageBlock(
    url: _normalizeImageUrl(display),
    originalUrl: _normalizeImageUrl(original.isEmpty ? display : original),
    width: w,
    height: h,
    caption: caption,
  );
}

String _normalizeImageUrl(String url) {
  var u = url.trim();
  if (u.startsWith('//')) u = 'https:$u';
  return u;
}

String _unwrapZhihuRedirect(String href) {
  final uri = Uri.tryParse(href);
  if (uri != null && uri.host.toLowerCase() == 'link.zhihu.com') {
    final target = uri.queryParameters['target'];
    if (target != null && target.isNotEmpty) return target;
  }
  return href;
}

void _collectInlinesWithBlockImages(
  List<dom.Node> nodes,
  List<InlineNode> out, {
  required void Function(ImageBlock) onBlockImage,
  bool bold = false,
  bool italic = false,
  bool code = false,
  bool strike = false,
  bool sup = false,
}) {
  for (final node in nodes) {
    if (node is dom.Element && node.localName?.toLowerCase() == 'img') {
      final tex = _extractMathTex(node);
      if (tex != null) {
        out.add(MathInline(tex));
        continue;
      }
      final img = _extractImage(node);
      if (img != null) {
        onBlockImage(img);
        continue;
      }
    }
    _collectInlines(
      [node],
      out,
      bold: bold,
      italic: italic,
      code: code,
      strike: strike,
      sup: sup,
    );
  }
}

void _collectInlines(
  List<dom.Node> nodes,
  List<InlineNode> out, {
  bool bold = false,
  bool italic = false,
  bool code = false,
  bool strike = false,
  bool sup = false,
}) {
  for (final node in nodes) {
    if (node is dom.Text) {
      final text = _collapseSpaces(node.text);
      if (text.isNotEmpty) {
        out.add(
          TextInline(
            text,
            bold: bold,
            italic: italic,
            code: code,
            strike: strike,
            sup: sup,
          ),
        );
      }
      continue;
    }
    if (node is! dom.Element) continue;
    final tag = node.localName?.toLowerCase() ?? '';
    if (tag == 'br') {
      out.add(const TextInline('\n'));
      continue;
    }
    if (tag == 'img') {
      final tex = _extractMathTex(node);
      if (tex != null) out.add(MathInline(tex));
      continue;
    }
    if (tag == 'span' && node.classes.contains('ztext-math')) {
      final tex = (node.attributes['data-tex'] ?? node.text).trim();
      if (tex.isNotEmpty) out.add(MathInline(tex));
      continue;
    }
    if (tag == 'a') {
      final href = _unwrapZhihuRedirect(node.attributes['href'] ?? '');
      final text = node.text.trim();
      if (text.isNotEmpty) {
        out.add(LinkInline(text: text, href: href, bold: bold, italic: italic));
      }
      continue;
    }
    _collectInlines(
      node.nodes,
      out,
      bold: bold || tag == 'b' || tag == 'strong',
      italic: italic || tag == 'i' || tag == 'em',
      code: code || tag == 'code',
      strike: strike || tag == 'del' || tag == 's',
      sup: sup || tag == 'sup',
    );
  }
}

String _collapseSpaces(String input) =>
    input.replaceAll(_collapseSpacesRe, ' ');

List<InlineNode> _trimInlines(List<InlineNode> raw) {
  final list = List<InlineNode>.from(raw);
  while (list.isNotEmpty &&
      list.first is TextInline &&
      (list.first as TextInline).text.trim().isEmpty) {
    list.removeAt(0);
  }
  while (list.isNotEmpty &&
      list.last is TextInline &&
      (list.last as TextInline).text.trim().isEmpty) {
    list.removeLast();
  }
  return list;
}

/// 评论区附带的图片 / 动图 / 贴纸表情包。
class ParsedCommentMedia {
  const ParsedCommentMedia({
    required this.url,
    this.isSticker = false,
    this.width = 0,
    this.height = 0,
  });

  final String url;
  final bool isSticker;
  final int width;
  final int height;
}

/// 评论 HTML 解析结果：移除图片/贴纸占位链接后的干净正文 + 已解码归一化的媒体列表。
class ParsedCommentContent {
  const ParsedCommentContent({required this.text, required this.media});

  final String text;
  final List<ParsedCommentMedia> media;

  List<String> get urls => [for (final m in media) m.url];
}

/// 解析知乎 comment_v5 评论 HTML（带 LRU 缓存）：
/// - 提取 `a.comment_sticker` / `a.comment_gif` / `a.comment_img` 及 `<img>`（自动解码 `&amp;` 并升级 `https://`）；
/// - 剔除图片/贴纸占位链接文案（如“查看图片”/“[表情]”），保留 `<br>` 与 `<p>` 换行以及 `[吃瓜]` 等内置表情占位符。
ParsedCommentContent parseZhihuCommentHtml(String rawHtml) {
  if (rawHtml.trim().isEmpty) {
    return const ParsedCommentContent(text: '', media: []);
  }
  return _lruGetOrPut(_commentHtmlCache, _commentHtmlCacheLimit, rawHtml, () {
    return _parseZhihuCommentHtmlUncached(rawHtml);
  });
}

ParsedCommentContent _parseZhihuCommentHtmlUncached(String rawHtml) {
  final frag = html_parser.parseFragment(rawHtml);
  final media = <ParsedCommentMedia>[];
  final seen = <String>{};

  void addMedia(
    String rawUrl, {
    required bool isSticker,
    int width = 0,
    int height = 0,
  }) {
    final normalized = normalizeZhihuImageUrl(rawUrl);
    if (normalized.isEmpty ||
        normalized.startsWith('data:image/svg') ||
        !normalized.startsWith('https://')) {
      return;
    }
    if (seen.add(normalized)) {
      media.add(
        ParsedCommentMedia(
          url: normalized,
          isSticker: isSticker,
          width: width,
          height: height,
        ),
      );
    }
  }

  int attrInt(dom.Element el, String key) {
    final raw = el.attributes[key]?.trim() ?? '';
    return int.tryParse(raw) ?? double.tryParse(raw)?.round() ?? 0;
  }

  String pickMediaUrl(dom.Element el) {
    for (final key in const [
      'data-original',
      'data-actualsrc',
      'data-rawheight-src',
      'data-src',
      'href',
      'src',
    ]) {
      final v = (el.attributes[key] ?? '').trim();
      if (v.isNotEmpty && !v.startsWith('data:image/svg')) return v;
    }
    final nestedImg = el.querySelector('img');
    if (nestedImg != null) {
      for (final key in const ['data-original', 'data-actualsrc', 'src']) {
        final v = (nestedImg.attributes[key] ?? '').trim();
        if (v.isNotEmpty && !v.startsWith('data:image/svg')) return v;
      }
    }
    return '';
  }

  final toRemove = <dom.Element>[];

  for (final a in frag.querySelectorAll('a')) {
    final cls = a.className.toLowerCase();
    final isStickerLink =
        cls.contains('comment_sticker') ||
        cls.contains('comment_gif') ||
        cls.contains('sticker');
    final isImgLink = isStickerLink || cls.contains('comment_img');
    final href = pickMediaUrl(a);
    final looksLikeZhimgImage =
        href.contains('zhimg.com/') && _zhimgImageExtRe.hasMatch(href);

    if (isImgLink || looksLikeZhimgImage) {
      final isGifOrSticker =
          isStickerLink ||
          href.toLowerCase().contains('.gif') ||
          href.toLowerCase().contains('sticker');
      addMedia(
        href,
        isSticker: isGifOrSticker,
        width: attrInt(a, 'data-width'),
        height: attrInt(a, 'data-height'),
      );
      toRemove.add(a);
    }
  }

  for (final img in frag.querySelectorAll('img')) {
    if (toRemove.any((parent) => _isDescendantOf(img, parent))) continue;
    final cls = img.className.toLowerCase();
    final url = pickMediaUrl(img);
    final isSticker =
        cls.contains('sticker') ||
        cls.contains('emoji') ||
        cls.contains('gif') ||
        url.toLowerCase().contains('.gif') ||
        url.toLowerCase().contains('sticker');
    addMedia(
      url,
      isSticker: isSticker,
      width: attrInt(img, 'data-rawwidth') > 0
          ? attrInt(img, 'data-rawwidth')
          : attrInt(img, 'width'),
      height: attrInt(img, 'data-rawheight') > 0
          ? attrInt(img, 'data-rawheight')
          : attrInt(img, 'height'),
    );
    toRemove.add(img);
  }

  for (final el in toRemove) {
    el.remove();
  }

  final buf = StringBuffer();
  void walk(List<dom.Node> nodes) {
    for (final node in nodes) {
      if (node is dom.Text) {
        buf.write(node.text);
      } else if (node is dom.Element) {
        final tag = node.localName?.toLowerCase() ?? '';
        if (tag == 'br') {
          buf.write('\n');
        } else if (tag == 'p' || tag == 'div') {
          if (buf.isNotEmpty && !buf.toString().endsWith('\n')) {
            buf.write('\n');
          }
          walk(node.nodes);
          if (buf.isNotEmpty && !buf.toString().endsWith('\n')) {
            buf.write('\n');
          }
        } else {
          walk(node.nodes);
        }
      }
    }
  }

  walk(frag.nodes);
  final clean = buf
      .toString()
      .replaceAll('\u00A0', ' ')
      .replaceAll(_multiNewlineRe, '\n\n')
      .trim();
  return ParsedCommentContent(
    text: clean,
    media: List<ParsedCommentMedia>.unmodifiable(media),
  );
}

bool _isDescendantOf(dom.Node child, dom.Element ancestor) {
  var cur = child.parent;
  while (cur != null) {
    if (identical(cur, ancestor)) return true;
    cur = cur.parent;
  }
  return false;
}
