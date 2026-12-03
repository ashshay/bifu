import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

/// 知乎回答发布接口使用的默认 include 字段（与 Zhihu++ 保持一致）。
const String defaultZhihuPublishInclude =
    'is_visible,paid_info,paid_info_content,has_column,admin_closed_comment,'
    'reward_info,annotation_action,annotation_detail,collapse_reason,is_normal,'
    'is_sticky,collapsed_by,suggest_edit,comment_count,thanks_count,'
    'favlists_count,can_comment,content,editable_content,voteup_count,'
    'reshipment_settings,comment_permission,created_time,updated_time,'
    'review_info,relevant_info,question,excerpt,attachment,content_source,'
    'is_labeled,endorsements,reaction_instruction,ip_info,'
    'relationship.is_authorized,voting,is_thanked,is_author,is_nothelp,'
    'is_favorited;author.vip_info,kvip_info,badge[*].topics;'
    'settings.table_of_contents.enabled';

const String zhihuOssUserAgent =
    'aliyun-sdk-js/6.8.0 Chrome 99.0.4844.84 on Windows 10 64-bit';

final RegExp _headingRe = RegExp(r'^(#{1,6})\s+(.*)$');
final RegExp _ulRe = RegExp(r'^[-*+]\s+(.*)$');
final RegExp _olRe = RegExp(r'^\d+\.\s+(.*)$');
final RegExp _hrRe = RegExp(r'^(?:-{3,}|\*{3,}|_{3,})$');
final RegExp _fenceStartRe = RegExp(r'^```([^\s`]*)');
final RegExp _inlineTokenRe = RegExp(
  r'`([^`]+)`'
  r'|\$([^\$\n]+)\$'
  r'|!\[([^\]]*)\]\(([^\s)]+)(?:\s+"([^"]*)")?\)'
  r'|\[([^\]]+)\]\(([^)\s]+)\)'
  r'|\*\*([^*]+)\*\*'
  r'|~~([^~]+)~~'
  r'|\*([^*]+)\*',
);

String _escapeHtmlText(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;');

String _escapeHtmlAttr(String value) =>
    _escapeHtmlText(value).replaceAll('"', '&quot;');

({int? width, int? height, String? watermark, String? watermarkSrc})?
_parseZhimgMeta(String title) {
  final trimmed = title.trim();
  if (!trimmed.startsWith('zhimg:')) return null;
  final payload = trimmed.substring(6).trim();
  if (payload.isEmpty) return null;
  int? w;
  int? h;
  String? wm;
  String? wmSrc;
  for (final seg in payload.split(';')) {
    final idx = seg.indexOf('=');
    if (idx <= 0) continue;
    final k = seg.substring(0, idx).trim();
    final v = seg.substring(idx + 1).trim();
    if (v.isEmpty) continue;
    switch (k) {
      case 'w':
        w = int.tryParse(v);
      case 'h':
        h = int.tryParse(v);
      case 'wm':
        wm = v == '1'
            ? 'original'
            : v == '0'
            ? 'none'
            : v;
      case 'wmsrc':
        wmSrc = v;
    }
  }
  return (width: w, height: h, watermark: wm, watermarkSrc: wmSrc);
}

String _renderInlineMarkdown(String text) {
  final buf = StringBuffer();
  var last = 0;
  for (final m in _inlineTokenRe.allMatches(text)) {
    if (m.start > last) {
      buf.write(_escapeHtmlText(text.substring(last, m.start)));
    }
    if (m.group(1) != null) {
      buf.write('<code>${_escapeHtmlText(m.group(1)!)}</code>');
    } else if (m.group(2) != null) {
      final tex = m.group(2)!.trim();
      final encoded = Uri.encodeQueryComponent(tex).replaceAll('+', '%20');
      buf.write(
        '<img eeimg="1" src="//www.zhihu.com/equation?tex=$encoded" '
        'alt="${_escapeHtmlAttr(tex)}" />',
      );
    } else if (m.group(4) != null) {
      final alt = m.group(3) ?? '';
      final url = m.group(4)!;
      final title = m.group(5) ?? '';
      buf.write(_renderImageTag(url: url, alt: alt, title: title));
    } else if (m.group(6) != null && m.group(7) != null) {
      buf.write(
        '<a href="${_escapeHtmlAttr(m.group(7)!)}">'
        '${_escapeHtmlText(m.group(6)!)}</a>',
      );
    } else if (m.group(8) != null) {
      buf.write('<b>${_renderInlineMarkdown(m.group(8)!)}</b>');
    } else if (m.group(9) != null) {
      buf.write('<del>${_renderInlineMarkdown(m.group(9)!)}</del>');
    } else if (m.group(10) != null) {
      buf.write('<i>${_renderInlineMarkdown(m.group(10)!)}</i>');
    }
    last = m.end;
  }
  if (last < text.length) {
    buf.write(_escapeHtmlText(text.substring(last)));
  }
  return buf.toString();
}

String _renderImageTag({
  required String url,
  String alt = '',
  String title = '',
}) {
  final buf = StringBuffer('<img src="${_escapeHtmlAttr(url)}"');
  if (alt.trim().isNotEmpty) {
    buf.write(' alt="${_escapeHtmlAttr(alt.trim())}"');
  }
  final meta = _parseZhimgMeta(title);
  if (meta != null) {
    if (meta.width != null && meta.width! > 0) {
      buf.write(' data-rawwidth="${meta.width}"');
    }
    if (meta.height != null && meta.height! > 0) {
      buf.write(' data-rawheight="${meta.height}"');
    }
    if (meta.watermark != null) {
      buf.write(' data-watermark="${_escapeHtmlAttr(meta.watermark!)}"');
    }
    if (meta.watermarkSrc != null) {
      buf.write(' data-watermark-src="${_escapeHtmlAttr(meta.watermarkSrc!)}"');
    }
  } else if (title.trim().isNotEmpty) {
    buf.write(' data-caption="${_escapeHtmlAttr(title.trim())}"');
  }
  buf.write(' />');
  return buf.toString();
}

/// 将 Markdown 源文本编译为知乎草稿/发布接口可接受的 HTML 片段。
///
/// 标题层级归一化与 Zhihu++ 一致：最高级输出 `<h2>`，次高级输出 `<h3>`，其余输出加粗段落。
String compileMarkdownToZhihuHtml(String markdown) {
  final normalized = markdown.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final lines = normalized.split('\n');

  // 预扫描文档中的标题层级（跳过代码块）以做知乎规范归一化。
  final usedHeadingLevels = <int>{};
  var inFenceScan = false;
  for (final raw in lines) {
    final trimmed = raw.trim();
    if (trimmed.startsWith('```')) {
      inFenceScan = !inFenceScan;
      continue;
    }
    if (inFenceScan) continue;
    final hm = _headingRe.firstMatch(trimmed);
    if (hm != null) usedHeadingLevels.add(hm.group(1)!.length);
  }
  final sortedLevels = usedHeadingLevels.toList()..sort();
  final topHeading = sortedLevels.isNotEmpty ? sortedLevels[0] : null;
  final secondHeading = sortedLevels.length > 1 ? sortedLevels[1] : null;

  final out = StringBuffer();
  var i = 0;
  while (i < lines.length) {
    final raw = lines[i];
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      i++;
      continue;
    }

    // Fenced code block
    final fence = _fenceStartRe.firstMatch(trimmed);
    if (fence != null) {
      final lang = (fence.group(1) ?? '').trim();
      i++;
      final codeLines = <String>[];
      while (i < lines.length && !lines[i].trim().startsWith('```')) {
        codeLines.add(lines[i]);
        i++;
      }
      if (i < lines.length) i++;
      final code = codeLines.join('\n');
      if (lang.isNotEmpty) {
        out.write('<pre lang="${_escapeHtmlAttr(lang)}">');
      } else {
        out.write('<pre>');
      }
      out.write(_escapeHtmlText(code));
      out.write('</pre>');
      continue;
    }

    // Block LaTeX math: $$ ... $$
    if (trimmed.startsWith(r'$$')) {
      String tex;
      if (trimmed.length > 4 && trimmed.endsWith(r'$$')) {
        tex = trimmed.substring(2, trimmed.length - 2).trim();
        i++;
      } else {
        i++;
        final mathLines = <String>[];
        while (i < lines.length && !lines[i].trim().startsWith(r'$$')) {
          mathLines.add(lines[i]);
          i++;
        }
        if (i < lines.length) i++;
        tex = mathLines.join('\n').trim();
      }
      final encoded = Uri.encodeQueryComponent(tex).replaceAll('+', '%20');
      final alt = _escapeHtmlAttr(tex.replaceAll(RegExp(r'[\r\n]+'), ' '));
      out.write(
        '<p><img eeimg="2" src="//www.zhihu.com/equation?tex=$encoded" '
        'alt="$alt" /></p>',
      );
      continue;
    }

    // Horizontal rule
    if (_hrRe.hasMatch(trimmed)) {
      out.write('<hr>');
      i++;
      continue;
    }

    // Heading
    final hm = _headingRe.firstMatch(trimmed);
    if (hm != null) {
      final level = hm.group(1)!.length;
      final inner = _renderInlineMarkdown(hm.group(2)!.trim());
      if (topHeading != null && level == topHeading) {
        out.write('<h2>$inner</h2>');
      } else if (secondHeading != null && level == secondHeading) {
        out.write('<h3>$inner</h3>');
      } else {
        out.write('<p><strong>$inner</strong></p>');
      }
      i++;
      continue;
    }

    // Blockquote
    if (trimmed.startsWith('>')) {
      final quoteLines = <String>[];
      while (i < lines.length && lines[i].trim().startsWith('>')) {
        var q = lines[i].trim().substring(1);
        if (q.startsWith(' ')) q = q.substring(1);
        quoteLines.add(q);
        i++;
      }
      out.write('<blockquote><p>');
      out.write(
        quoteLines.map((l) => _renderInlineMarkdown(l.trim())).join('<br>'),
      );
      out.write('</p></blockquote>');
      continue;
    }

    // Unordered list
    if (_ulRe.hasMatch(trimmed)) {
      out.write('<ul>');
      while (i < lines.length) {
        final m = _ulRe.firstMatch(lines[i].trim());
        if (m == null) break;
        out.write('<li>${_renderInlineMarkdown(m.group(1)!.trim())}</li>');
        i++;
      }
      out.write('</ul>');
      continue;
    }

    // Ordered list
    if (_olRe.hasMatch(trimmed)) {
      out.write('<ol>');
      while (i < lines.length) {
        final m = _olRe.firstMatch(lines[i].trim());
        if (m == null) break;
        out.write('<li>${_renderInlineMarkdown(m.group(1)!.trim())}</li>');
        i++;
      }
      out.write('</ol>');
      continue;
    }

    // Paragraph (collect consecutive non-block lines)
    final paraLines = <String>[];
    while (i < lines.length) {
      final cur = lines[i].trim();
      if (cur.isEmpty ||
          _fenceStartRe.hasMatch(cur) ||
          cur.startsWith(r'$$') ||
          _hrRe.hasMatch(cur) ||
          _headingRe.hasMatch(cur) ||
          cur.startsWith('>') ||
          _ulRe.hasMatch(cur) ||
          _olRe.hasMatch(cur)) {
        break;
      }
      paraLines.add(cur);
      i++;
    }
    if (paraLines.isNotEmpty) {
      out.write('<p>');
      out.write(paraLines.map(_renderInlineMarkdown).join('<br>'));
      out.write('</p>');
    }
  }

  return out.toString();
}

/// 将知乎回答已有 HTML 转换为便于编辑的 Markdown 文本（用于编辑已有回答）。
String zhihuHtmlToEditableMarkdown(String html) {
  if (html.trim().isEmpty) return '';
  final frag = html_parser.parseFragment(html);
  final blocks = <String>[];

  String inlineOf(List<dom.Node> nodes) {
    final buf = StringBuffer();
    for (final node in nodes) {
      if (node is dom.Text) {
        buf.write(node.text);
        continue;
      }
      if (node is! dom.Element) continue;
      final tag = node.localName?.toLowerCase() ?? '';
      switch (tag) {
        case 'br':
          buf.write('\n');
        case 'b':
        case 'strong':
          final inner = inlineOf(node.nodes);
          if (inner.isNotEmpty) buf.write('**$inner**');
        case 'i':
        case 'em':
          final inner = inlineOf(node.nodes);
          if (inner.isNotEmpty) buf.write('*$inner*');
        case 'del':
        case 's':
          final inner = inlineOf(node.nodes);
          if (inner.isNotEmpty) buf.write('~~$inner~~');
        case 'code':
          buf.write('`${node.text}`');
        case 'a':
          final href = (node.attributes['href'] ?? '').trim();
          final text = inlineOf(node.nodes).trim();
          if (href.isNotEmpty && text.isNotEmpty) {
            buf.write('[$text]($href)');
          } else {
            buf.write(text.isNotEmpty ? text : href);
          }
        case 'img':
          final eeimg = node.attributes['eeimg'];
          final alt = (node.attributes['alt'] ?? '').trim();
          if (eeimg == '1' ||
              eeimg == '2' ||
              (node.attributes['src'] ?? '').contains('zhihu.com/equation')) {
            if (alt.isNotEmpty) {
              buf.write(eeimg == '2' ? '\$\$\n$alt\n\$\$' : '\$$alt\$');
            }
          } else {
            final src =
                (node.attributes['data-original'] ??
                        node.attributes['data-actualsrc'] ??
                        node.attributes['src'] ??
                        '')
                    .trim();
            if (src.isNotEmpty && !src.startsWith('data:image/svg')) {
              final w = node.attributes['data-rawwidth'];
              final h = node.attributes['data-rawheight'];
              final metaParts = <String>[
                if (w != null && w.isNotEmpty) 'w=$w',
                if (h != null && h.isNotEmpty) 'h=$h',
              ];
              final titlePart = metaParts.isNotEmpty
                  ? ' "zhimg:${metaParts.join(';')}"'
                  : '';
              buf.write('![$alt]($src$titlePart)');
            }
          }
        default:
          buf.write(inlineOf(node.nodes));
      }
    }
    return buf.toString();
  }

  void walkBlocks(List<dom.Node> nodes) {
    for (final node in nodes) {
      if (node is dom.Text) {
        final t = node.text.trim();
        if (t.isNotEmpty) blocks.add(t);
        continue;
      }
      if (node is! dom.Element) continue;
      final tag = node.localName?.toLowerCase() ?? '';
      if (tag == 'noscript' || tag == 'script' || tag == 'style') continue;
      switch (tag) {
        case 'h1':
        case 'h2':
        case 'h3':
        case 'h4':
          final level = int.parse(tag[1]);
          final text = inlineOf(node.nodes).trim();
          if (text.isNotEmpty) blocks.add('${'#' * level} $text');
        case 'p':
          final text = inlineOf(node.nodes).trim();
          if (text.isNotEmpty) blocks.add(text);
        case 'blockquote':
          final text = inlineOf(node.nodes).trim();
          if (text.isNotEmpty) {
            blocks.add(text.split('\n').map((l) => '> $l').join('\n'));
          }
        case 'pre':
          final codeEl = node.querySelector('code');
          final lang = (node.attributes['lang'] ?? '').trim();
          final code = (codeEl?.text ?? node.text).trimRight();
          blocks.add('```$lang\n$code\n```');
        case 'ul':
          final lines = <String>[];
          for (final li in node.children.where((e) => e.localName == 'li')) {
            final t = inlineOf(li.nodes).trim();
            if (t.isNotEmpty) lines.add('- $t');
          }
          if (lines.isNotEmpty) blocks.add(lines.join('\n'));
        case 'ol':
          final lines = <String>[];
          var idx = 1;
          for (final li in node.children.where((e) => e.localName == 'li')) {
            final t = inlineOf(li.nodes).trim();
            if (t.isNotEmpty) lines.add('${idx++}. $t');
          }
          if (lines.isNotEmpty) blocks.add(lines.join('\n'));
        case 'figure':
          final img = node.querySelector('img');
          if (img != null) {
            final md = inlineOf([img]).trim();
            if (md.isNotEmpty) blocks.add(md);
          }
        case 'hr':
          blocks.add('---');
        case 'div':
        case 'section':
        case 'article':
          walkBlocks(node.nodes);
        default:
          final text = inlineOf([node]).trim();
          if (text.isNotEmpty) blocks.add(text);
      }
    }
  }

  walkBlocks(frag.nodes);
  return blocks.join('\n\n').trim();
}

/// 构造知乎 `/api/v4/questions/{qid}/draft` 草稿保存请求体。
Map<String, dynamic> buildAnswerDraftPayload({
  required String contentHtml,
  bool tocEnabled = false,
  String commentPermission = 'all',
  String reshipmentSettings = 'allowed',
}) => {
  'content': contentHtml,
  'draft_type': 'normal',
  'delta_time': 30,
  'settings': {
    'reshipment_settings': reshipmentSettings,
    'comment_permission': commentPermission,
    'can_reward': false,
    'tagline': '',
    'disclaimer_status': 'close',
    'disclaimer_type': 'none',
    'commercial_report_info': {'is_report': true},
    'push_activity': false,
    'table_of_contents_enabled': tocEnabled,
    'thank_inviter_status': 'close',
    'thank_inviter': '',
  },
};

/// 构造知乎 `/api/v4/content/publish` 发布回答请求体（严格对齐 Zhihu++ 契约）。
Map<String, dynamic> buildPublishAnswerPayload({
  required int questionId,
  required String contentHtml,
  int? existingAnswerId,
  bool tocEnabled = false,
  String commentPermission = 'all',
  String reshipmentSettings = 'allowed',
  String? traceId,
}) {
  final pcBusinessParams = jsonEncode({
    'reshipment_settings': reshipmentSettings,
    'comment_permission': commentPermission,
    'reward_setting': {'can_reward': false},
    'disclaimer_status': 'close',
    'disclaimer_type': 'none',
    'commercial_report_info': {'is_report': false},
    'commercial_zhitask_bind_info': null,
    'is_report': false,
    'table_of_contents_enabled': tocEnabled,
    'thank_inviter_status': 'close',
    'thank_inviter': '',
  });
  return {
    'action': 'answer',
    'data': {
      'publish': {'traceId': traceId ?? newZhihuPublishTraceId()},
      'hybridInfo': const <String, dynamic>{},
      'draft': {
        'disabled': 1,
        'isPublished': existingAnswerId != null && existingAnswerId > 0,
        if (existingAnswerId != null && existingAnswerId > 0)
          'contentId': '$existingAnswerId',
      },
      'extra_info': {
        'question_id': '$questionId',
        'publisher': 'pc',
        'include': defaultZhihuPublishInclude,
        'pc_business_params': pcBusinessParams,
      },
      'hybrid': {'html': contentHtml},
      'reprint': {'reshipment_settings': reshipmentSettings},
      'commentsPermission': {'comment_permission': commentPermission},
      'appreciate': {'can_reward': false},
      'publishSwitch': {'draft_type': 'normal'},
      'creationStatement': {
        'disclaimer_status': 'close',
        'disclaimer_type': 'none',
      },
      'commercialReportInfo': {'isReport': 0},
      'toFollower': const <String, dynamic>{},
      'contentsTables': {'table_of_contents_enabled': tocEnabled},
      'thanksInvitation': {
        'thank_inviter_status': 'close',
        'thank_inviter': '',
      },
    },
  };
}

/// 生成知乎发布追踪 ID：`<epochMillis>,<uuid-v4>`。
String newZhihuPublishTraceId({math.Random? random}) {
  final rng = random ?? math.Random.secure();
  final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  const hex = '0123456789abcdef';
  final sb = StringBuffer();
  for (var i = 0; i < 16; i++) {
    if (i == 4 || i == 6 || i == 8 || i == 10) sb.write('-');
    final b = bytes[i];
    sb.write(hex[b >> 4]);
    sb.write(hex[b & 0x0f]);
  }
  return '${DateTime.now().millisecondsSinceEpoch},$sb';
}

/// 解析 `/api/v4/content/publish` 双层 JSON 响应中的回答 ID。
int? parsePublishAnswerId(Object? rawResult) {
  if (rawResult == null) return null;
  Map<String, dynamic>? inner;
  if (rawResult is String && rawResult.trim().isNotEmpty) {
    try {
      final decoded = jsonDecode(rawResult);
      if (decoded is Map<String, dynamic>) inner = decoded;
    } on Object {
      return null;
    }
  } else if (rawResult is Map<String, dynamic>) {
    inner = rawResult;
  }
  if (inner == null) return null;
  final pub = inner['publish'];
  final rawId = (pub is Map ? pub['id'] : null) ?? inner['id'];
  if (rawId is int) return rawId > 0 ? rawId : null;
  if (rawId is num) return rawId.toInt() > 0 ? rawId.toInt() : null;
  final parsed = int.tryParse(rawId?.toString().trim() ?? '');
  return parsed != null && parsed > 0 ? parsed : null;
}

/// 构造阿里云 OSS 单次 PUT 上传的 HMAC-SHA1 Authorization 签名。
String buildZhihuOssPutAuth({
  required String accessId,
  required String accessKey,
  required String securityToken,
  required String mimeType,
  required String rfc1123Date,
  required String imageHash,
}) {
  final stringToSign =
      'PUT\n\n$mimeType\n$rfc1123Date\n'
      'x-oss-date:$rfc1123Date\n'
      'x-oss-security-token:$securityToken\n'
      'x-oss-user-agent:$zhihuOssUserAgent\n'
      '/zhihu-pics/v2-$imageHash';
  final hmac = Hmac(sha1, utf8.encode(accessKey));
  final sig = base64Encode(hmac.convert(utf8.encode(stringToSign)).bytes);
  return 'OSS $accessId:$sig';
}

/// RFC1123 GMT 时间字符串（供知乎 OSS `x-oss-date` 使用）。
String formatRfc1123Gmt(DateTime utc) {
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  String two(int n) => n < 10 ? '0$n' : '$n';
  final d = utc.toUtc();
  return '${days[d.weekday - 1]}, ${two(d.day)} ${months[d.month - 1]} '
      '${d.year} ${two(d.hour)}:${two(d.minute)}:${two(d.second)} GMT';
}

/// 轻量解析 PNG / JPEG / GIF / WebP 原始宽高（零外部依赖）。
({int width, int height}) decodeImageDimensions(Uint8List bytes) {
  if (bytes.length >= 24 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47) {
    final w =
        (bytes[16] << 24) | (bytes[17] << 16) | (bytes[18] << 8) | bytes[19];
    final h =
        (bytes[20] << 24) | (bytes[21] << 16) | (bytes[22] << 8) | bytes[23];
    return (width: w, height: h);
  }
  if (bytes.length >= 10 &&
      bytes[0] == 0x47 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46) {
    final w = bytes[6] | (bytes[7] << 8);
    final h = bytes[8] | (bytes[9] << 8);
    return (width: w, height: h);
  }
  if (bytes.length >= 4 && bytes[0] == 0xFF && bytes[1] == 0xD8) {
    var offset = 2;
    while (offset + 3 < bytes.length) {
      if (bytes[offset] != 0xFF) {
        offset++;
        continue;
      }
      while (offset < bytes.length && bytes[offset] == 0xFF) {
        offset++;
      }
      if (offset >= bytes.length) break;
      final marker = bytes[offset++];
      if (marker == 0xD9 || marker == 0xDA) break;
      if (marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7)) continue;
      if (offset + 1 >= bytes.length) break;
      final segLen = (bytes[offset] << 8) | bytes[offset + 1];
      if (segLen < 2 || offset + segLen > bytes.length) break;
      if (marker >= 0xC0 &&
          marker <= 0xCF &&
          marker != 0xC4 &&
          marker != 0xC8 &&
          marker != 0xCC) {
        if (offset + 6 < bytes.length) {
          final h = (bytes[offset + 3] << 8) | bytes[offset + 4];
          final w = (bytes[offset + 5] << 8) | bytes[offset + 6];
          return (width: w, height: h);
        }
        break;
      }
      offset += segLen;
    }
  }
  return (width: 0, height: 0);
}
