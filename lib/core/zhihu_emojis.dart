import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// 知乎官方评论区内置表情占位符到内置资源的映射（来源：sticker-groups/1114161698310770688）。
const Map<String, String> kBundledZhihuEmojis = {
  '[感谢]': 'assets/emojis/emoji_1114211823741685761.png',
  '[哇]': 'assets/emojis/emoji_1114211823741685762.png',
  '[打招呼]': 'assets/emojis/emoji_1114211823741685763.png',
  '[握手]': 'assets/emojis/emoji_1114211823741685760.png',
  '[知乎益蜂]': 'assets/emojis/emoji_1114210829515607060.png',
  '[百分百赞]': 'assets/emojis/emoji_1114210829515607061.png',
  '[为爱发乎]': 'assets/emojis/emoji_1114210829515607062.png',
  '[脑爆]': 'assets/emojis/emoji_1114210829515607063.png',
  '[暗中学习]': 'assets/emojis/emoji_1114210829515607064.png',
  '[匿了]': 'assets/emojis/emoji_1114210829515607065.png',
  '[谢邀]': 'assets/emojis/emoji_1114210829515608064.png',
  '[赞同]': 'assets/emojis/emoji_1114210858015776768.png',
  '[蹲]': 'assets/emojis/emoji_1114210858015776769.png',
  '[爱]': 'assets/emojis/emoji_1114210882334343168.png',
  '[害羞]': 'assets/emojis/emoji_1114210935216230400.png',
  '[好奇]': 'assets/emojis/emoji_1114210960411426816.png',
  '[思考]': 'assets/emojis/emoji_1114210982725201920.png',
  '[酷]': 'assets/emojis/emoji_1114211010638270464.png',
  '[大笑]': 'assets/emojis/emoji_1114211037045587968.png',
  '[微笑]': 'assets/emojis/emoji_1114211070893678592.png',
  '[捂脸]': 'assets/emojis/emoji_1114211103915278336.png',
  '[捂嘴]': 'assets/emojis/emoji_1114211128653230080.png',
  '[飙泪笑]': 'assets/emojis/emoji_1114211186345885696.png',
  '[耶]': 'assets/emojis/emoji_1114211231329869824.png',
  '[可怜]': 'assets/emojis/emoji_1114211261969276928.png',
  '[惊喜]': 'assets/emojis/emoji_1114211280118018048.png',
  '[流泪]': 'assets/emojis/emoji_1114211302700273664.png',
  '[大哭]': 'assets/emojis/emoji_1114211322635726848.png',
  '[生气]': 'assets/emojis/emoji_1114211356022464512.png',
  '[惊讶]': 'assets/emojis/emoji_1114211381561458688.png',
  '[调皮]': 'assets/emojis/emoji_1114211405984907264.png',
  '[衰]': 'assets/emojis/emoji_1114211436292960256.png',
  '[发呆]': 'assets/emojis/emoji_1114211464109469696.png',
  '[机智]': 'assets/emojis/emoji_1114211498737704960.png',
  '[嘘]': 'assets/emojis/emoji_1114211517079498752.png',
  '[尴尬]': 'assets/emojis/emoji_1114211542618566656.png',
  '[小情绪]': 'assets/emojis/emoji_1114211564047147008.png',
  '[为难]': 'assets/emojis/emoji_1114211589208944640.png',
  '[吃瓜]': 'assets/emojis/emoji_1114211610281054208.png',
  '[语塞]': 'assets/emojis/emoji_1114211636726140928.png',
  '[看看你]': 'assets/emojis/emoji_1114211660885327872.png',
  '[撇嘴]': 'assets/emojis/emoji_1114211683261878272.png',
  '[魔性笑]': 'assets/emojis/emoji_1114211701112889344.png',
  '[潜水]': 'assets/emojis/emoji_1114211730712031232.png',
  '[口罩]': 'assets/emojis/emoji_1114211752270876672.png',
  '[开心]': 'assets/emojis/emoji_1114211774655778816.png',
  '[滑稽]': 'assets/emojis/emoji_1114211774655778817.png',
  '[笑哭]': 'assets/emojis/emoji_1114211774655778818.png',
  '[白眼]': 'assets/emojis/emoji_1114211774655778819.png',
  '[红心]': 'assets/emojis/emoji_1114211774655778820.png',
  '[柠檬]': 'assets/emojis/emoji_1114211774655778821.png',
  '[拜托]': 'assets/emojis/emoji_1114211794016788480.png',
  '[赞]': 'assets/emojis/emoji_1114211849712869376.png',
  '[发火]': 'assets/emojis/emoji_1114211873297432576.png',
  '[不抬杠]': 'assets/emojis/emoji_1114211893329457152.png',
  '[种草]': 'assets/emojis/emoji_1114211893329457153.png',
};

/// 归一化知乎图片/贴纸链接：解码常见 HTML 实体、补全协议头、强制 HTTPS（兼容 usesCleartextTraffic=false）。
String normalizeZhihuImageUrl(String raw) {
  var u = raw
      .trim()
      .replaceAll('&amp;', '&')
      .replaceAll('&#38;', '&')
      .replaceAll('&quot;', '')
      .replaceAll('"', '')
      .replaceAll("'", '');
  if (u.isEmpty) return '';
  if (u.startsWith('//')) {
    u = 'https:$u';
  } else if (u.startsWith('http://')) {
    u = 'https://${u.substring(7)}';
  }
  return u;
}

/// 评论文本分词片段（普通文本或已识别的知乎表情占位符）。
class CommentTextSegment {
  const CommentTextSegment.text(this.text)
    : assetPath = null,
      filePath = null,
      placeholder = null;

  const CommentTextSegment.emoji({
    required String this.placeholder,
    this.assetPath,
    this.filePath,
  }) : text = placeholder;

  final String text;
  final String? placeholder;
  final String? assetPath;
  final String? filePath;

  bool get isEmoji => assetPath != null || filePath != null;
}

/// 动态扩展缓存（运行期可从知乎官方贴纸组接口增量补充新上线表情，内置 56 个随时可用）。
class ZhihuEmojiCache {
  ZhihuEmojiCache._();
  static final ZhihuEmojiCache instance = ZhihuEmojiCache._();

  final Map<String, String> _dynamicFiles = {};
  bool _attemptedSync = false;
  int _version = 0;

  int get version => _version;

  /// 解析单个占位符（如 `[吃瓜]`）对应的内置 asset 或本地缓存文件。
  ({String? assetPath, String? filePath}) resolve(String placeholder) {
    final asset = kBundledZhihuEmojis[placeholder];
    if (asset != null) return (assetPath: asset, filePath: null);
    final file = _dynamicFiles[placeholder];
    if (file != null) return (assetPath: null, filePath: file);
    return (assetPath: null, filePath: null);
  }

  /// 所有可用于输入面板展示的占位符列表（去重保序）。
  List<String> get allPlaceholders => [
    ...kBundledZhihuEmojis.keys,
    for (final k in _dynamicFiles.keys)
      if (!kBundledZhihuEmojis.containsKey(k)) k,
  ];

  /// 从已下载的本地目录载入动态表情映射。
  Future<void> loadLocalCache(Directory baseDir) async {
    try {
      final mapFile = File(p.join(baseDir.path, 'emojis', 'mapping.json'));
      if (!await mapFile.exists()) return;
      final decoded = jsonDecode(await mapFile.readAsString());
      if (decoded is! Map) return;
      var loaded = false;
      for (final entry in decoded.entries) {
        final key = entry.key.toString();
        final filePath = p.join(baseDir.path, 'emojis', entry.value.toString());
        if (await File(filePath).exists()) {
          _dynamicFiles[key] = filePath;
          loaded = true;
        }
      }
      if (loaded) _version++;
    } on Object {
      // 静默兜底：内置 56 个官方表情始终可用。
    }
  }

  /// 解析知乎 sticker-groups JSON 并落盘补充内置之外的新表情。
  Future<int> ingestStickerGroupJson(
    Map<String, dynamic> json,
    Directory baseDir,
  ) async {
    final data = json['data'];
    if (data is! Map) return 0;
    final stickers = data['stickers'];
    if (stickers is! List) return 0;
    final emojiDir = Directory(p.join(baseDir.path, 'emojis'));
    if (!await emojiDir.exists()) {
      await emojiDir.create(recursive: true);
    }
    final savedMap = <String, String>{};
    var added = 0;
    for (final item in stickers.whereType<Map>()) {
      final id = (item['id'] ?? '').toString();
      final placeholder = (item['placeholder'] ?? '').toString();
      final staticUrl = (item['static_image_url'] ?? '').toString();
      if (id.isEmpty || placeholder.isEmpty) continue;
      if (kBundledZhihuEmojis.containsKey(placeholder)) continue;
      const prefix = 'data:image/png;base64,';
      if (!staticUrl.startsWith(prefix)) continue;
      final bytes = base64Decode(staticUrl.substring(prefix.length));
      final fileName = 'emoji_$id.png';
      final target = File(p.join(emojiDir.path, fileName));
      await target.writeAsBytes(bytes, flush: true);
      _dynamicFiles[placeholder] = target.path;
      savedMap[placeholder] = fileName;
      added++;
    }
    if (savedMap.isNotEmpty) {
      _version++;
      final mapFile = File(p.join(emojiDir.path, 'mapping.json'));
      await mapFile.writeAsString(jsonEncode(savedMap));
    }
    return added;
  }

  bool markSyncAttempted() {
    if (_attemptedSync) return false;
    _attemptedSync = true;
    return true;
  }
}

const int _emojiSegmentCacheLimit = 512;
final LinkedHashMap<String, List<CommentTextSegment>> _emojiSegmentCache =
    LinkedHashMap<String, List<CommentTextSegment>>();
int _emojiSegmentCacheVersion = -1;

/// 将评论纯文本按 `[表情名]` 切分为文本与表情片段（兼容未闭合或嵌套 `[`，默认带 LRU 缓存）。
List<CommentTextSegment> parseCommentTextSegments(
  String text, {
  ZhihuEmojiCache? cache,
}) {
  if (text.isEmpty) return const [];
  final useDefaultCache = cache == null;
  final resolver = cache ?? ZhihuEmojiCache.instance;
  if (useDefaultCache) {
    if (_emojiSegmentCacheVersion != resolver.version) {
      _emojiSegmentCache.clear();
      _emojiSegmentCacheVersion = resolver.version;
    }
    final hit = _emojiSegmentCache.remove(text);
    if (hit != null) {
      _emojiSegmentCache[text] = hit;
      return hit;
    }
  }
  final out = <CommentTextSegment>[];
  final textBuf = StringBuffer();
  var i = 0;

  void flushText() {
    if (textBuf.isNotEmpty) {
      out.add(CommentTextSegment.text(textBuf.toString()));
      textBuf.clear();
    }
  }

  while (i < text.length) {
    if (text.codeUnitAt(i) == 0x5B /* '[' */) {
      final close = text.indexOf(']', i + 1);
      if (close > i + 1 && close - i <= 12) {
        final nextOpen = text.indexOf('[', i + 1);
        if (nextOpen != -1 && nextOpen < close) {
          // 遇到 `[普通[吃瓜]` 这类嵌套，先输出前面片段再从新的 `[` 继续。
          textBuf.write(text.substring(i, nextOpen));
          i = nextOpen;
          continue;
        }
        final token = text.substring(i, close + 1);
        final hit = resolver.resolve(token);
        if (hit.assetPath != null || hit.filePath != null) {
          flushText();
          out.add(
            CommentTextSegment.emoji(
              placeholder: token,
              assetPath: hit.assetPath,
              filePath: hit.filePath,
            ),
          );
          i = close + 1;
          continue;
        }
      }
    }
    textBuf.writeCharCode(text.codeUnitAt(i));
    i++;
  }
  flushText();
  final frozen = List<CommentTextSegment>.unmodifiable(out);
  if (useDefaultCache) {
    if (_emojiSegmentCache.length >= _emojiSegmentCacheLimit) {
      _emojiSegmentCache.remove(_emojiSegmentCache.keys.first);
    }
    _emojiSegmentCache[text] = frozen;
  }
  return frozen;
}
