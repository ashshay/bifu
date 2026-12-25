import 'html_ast.dart';

/// 从长文 AST 提取目录项（`h1`/`h2`/`h3`），供目录跳转抽屉使用。
List<({int blockIndex, int level, String text})> extractTocEntries(
  ParsedRichContent content,
) {
  final out = <({int blockIndex, int level, String text})>[];
  for (var i = 0; i < content.blocks.length; i++) {
    final block = content.blocks[i];
    if (block is HeadingBlock && block.text.trim().isNotEmpty) {
      out.add((
        blockIndex: i,
        level: block.level.clamp(1, 3),
        text: block.text.trim(),
      ));
    }
  }
  return out;
}

/// 将知乎长文 HTML 转换为整洁的 Markdown 文本（用于导出 / 分享）。
String htmlToMarkdown(
  String html, {
  String title = '',
  String author = '',
  String sourceUrl = '',
}) {
  final parsed = parseZhihuHtml(html);
  final buf = StringBuffer();
  if (title.trim().isNotEmpty) {
    buf.writeln('# ${title.trim()}');
    buf.writeln();
  }
  final meta = <String>[];
  if (author.trim().isNotEmpty) meta.add('作者：${author.trim()}');
  if (sourceUrl.trim().isNotEmpty) meta.add('原文：[知乎链接](${sourceUrl.trim()})');
  if (meta.isNotEmpty) {
    buf.writeln('> ${meta.join(' · ')}');
    buf.writeln();
  }
  for (final block in parsed.blocks) {
    switch (block) {
      case HeadingBlock():
        final hashes = '#' * block.level.clamp(1, 6);
        buf.writeln('$hashes ${block.text.trim()}');
        buf.writeln();
      case ParagraphBlock():
        final line = _inlinesToMarkdown(block.inlines).trim();
        if (line.isNotEmpty) {
          buf.writeln(line);
          buf.writeln();
        }
      case QuoteBlock():
        final quote = _inlinesToMarkdown(block.inlines).trim();
        for (final line in quote.split('\n')) {
          buf.writeln('> $line');
        }
        if (block.cite.trim().isNotEmpty) {
          buf.writeln('> — ${block.cite.trim()}');
        }
        buf.writeln();
      case CodeBlock():
        buf.writeln('```${block.language.trim()}');
        buf.writeln(block.code);
        buf.writeln('```');
        buf.writeln();
      case ListBlock():
        for (var i = 0; i < block.items.length; i++) {
          final prefix = block.ordered ? '${i + 1}.' : '-';
          buf.writeln('$prefix ${_inlinesToMarkdown(block.items[i]).trim()}');
        }
        buf.writeln();
      case ImageBlock():
        final target =
            block.originalUrl.isNotEmpty ? block.originalUrl : block.url;
        final alt = block.caption.trim();
        buf.writeln('![$alt]($target)');
        buf.writeln();
      case VideoBlock():
        final label = block.title.trim().isNotEmpty ? block.title.trim() : '视频';
        buf.writeln('[$label](${block.url})');
        buf.writeln();
      case LinkCardBlock():
        final label =
            block.title.trim().isNotEmpty ? block.title.trim() : block.href;
        buf.writeln('[$label](${block.href})');
        buf.writeln();
      case MathBlock():
        buf.writeln(r'$$');
        buf.writeln(block.tex.trim());
        buf.writeln(r'$$');
        buf.writeln();
      case DividerBlock():
        buf.writeln('---');
        buf.writeln();
      case TableBlock():
        if (block.rows.isNotEmpty) {
          final header = block.rows.first;
          buf.writeln('| ${header.join(' | ')} |');
          buf.writeln('| ${header.map((_) => '---').join(' | ')} |');
          for (var r = 1; r < block.rows.length; r++) {
            buf.writeln('| ${block.rows[r].join(' | ')} |');
          }
          buf.writeln();
        }
    }
  }
  return buf.toString().trimRight();
}

String _inlinesToMarkdown(List<InlineNode> inlines) {
  final buf = StringBuffer();
  for (final node in inlines) {
    switch (node) {
      case TextInline():
        var text = node.text;
        if (node.code) {
          text = '`$text`';
        } else {
          if (node.strike) text = '~~$text~~';
          if (node.bold && node.italic) {
            text = '***$text***';
          } else if (node.bold) {
            text = '**$text**';
          } else if (node.italic) {
            text = '*$text*';
          }
        }
        buf.write(text);
      case LinkInline():
        var label = node.text.trim().isEmpty ? node.href : node.text;
        if (node.bold) label = '**$label**';
        if (node.italic) label = '*$label*';
        buf.write('[$label](${node.href})');
      case MathInline():
        buf.write('\$${node.tex}\$');
    }
  }
  return buf.toString();
}
