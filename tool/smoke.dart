import 'dart:convert';
import 'dart:io';

import 'package:bifu/core/html_ast.dart';
import 'package:bifu/core/mobile_crypto.dart';
import 'package:bifu/core/zse_signer.dart';
import 'package:bifu/data/models.dart';
import 'package:dio/dio.dart';

/// 纯 Dart 真接口冒烟脚本（不依赖 Flutter 引擎）：
/// 用法：`dart run tool/smoke.dart`（可选传 `BIFU_COOKIE="z_c0=...; d_c0=..."`）。
Future<void> main() async {
  final dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 12),
      receiveTimeout: const Duration(seconds: 15),
      validateStatus: (_) => true,
      responseType: ResponseType.plain,
    ),
  );
  try {
    final rawCookie = Platform.environment['BIFU_COOKIE'] ?? '';
    final cookies = <String, String>{};
    for (final part in rawCookie.split(';')) {
      final idx = part.indexOf('=');
      if (idx > 0) {
        final k = part.substring(0, idx).trim();
        final v = part.substring(idx + 1).trim();
        if (k.isNotEmpty && v.isNotEmpty) cookies[k] = v;
      }
    }

    // 1. 预热 d_c0
    if ((cookies['d_c0'] ?? '').isEmpty) {
      final udidResp = await dio.post<String>(
        'https://www.zhihu.com/udid',
        options: Options(
          headers: {
            'User-Agent':
                'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/145.0.0.0 Safari/537.36',
            'Referer': 'https://www.zhihu.com/',
          },
        ),
      );
      for (final line in udidResp.headers[HttpHeaders.setCookieHeader] ?? const <String>[]) {
        final seg = line.split(';').first;
        final idx = seg.indexOf('=');
        if (idx > 0) {
          cookies[seg.substring(0, idx).trim()] = seg.substring(idx + 1).trim();
        }
      }
      stdout.writeln('[HTTP ${udidResp.statusCode}] /udid 预热完成, d_c0=${(cookies['d_c0'] ?? '').isNotEmpty}');
    }

    // 2. 校验加密与签名函数
    final dc0 = cookies['d_c0'] ?? 'smoke_dc0';
    const hotUrl =
        'https://www.zhihu.com/api/v3/feed/topstory/hot-lists/total?limit=10&desktop=true';
    final sig = ZseSigner.createZse96Header(url: hotUrl, dc0: dc0);
    final enc = ZhihuMessageBodyEncryptor.encrypt('client_id=test&grant_type=digits');
    stdout.writeln('[OK] x-zse-96=${sig.substring(0, 24)}... | mobileEncLen=${enc.length}');

    // 3. 知乎日报真接口测试
    final dailyResp = await dio.get<String>(
      'https://daily.zhihu.com/api/4/stories/latest',
      options: Options(
        headers: {
          'User-Agent':
              'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/145.0.0.0 Safari/537.36',
        },
      ),
    );
    if (dailyResp.statusCode == 200) {
      final dailyJson = jsonDecode(dailyResp.data ?? '{}') as Map<String, dynamic>;
      final stories = ((dailyJson['stories'] as List?) ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(ZhihuDailyStory.fromJson)
          .toList();
      stdout.writeln(
        '[HTTP 200] 知乎日报 date=${dailyJson['date']} 共 ${stories.length} 条，首条：${stories.isNotEmpty ? stories.first.title : '-'}',
      );
    } else {
      stdout.writeln('[HTTP ${dailyResp.statusCode}] 知乎日报响应');
    }

    // 4. 知乎热榜真接口测试
    final hotResp = await dio.get<String>(
      hotUrl,
      options: Options(
        headers: {
          'User-Agent':
              'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/145.0.0.0 Safari/537.36',
          'Referer': 'https://www.zhihu.com/',
          'x-requested-with': 'fetch',
          'x-zse-93': zhihuWebZse93,
          'x-zse-96': sig,
          if (cookies.isNotEmpty)
            'Cookie': cookies.entries.map((e) => '${e.key}=${e.value}').join('; '),
        },
      ),
    );
    if (hotResp.statusCode == 200) {
      final hotJson = jsonDecode(hotResp.data ?? '{}') as Map<String, dynamic>;
      final rawList = (hotJson['data'] as List?) ?? const [];
      final items = <ZhihuFeedItem>[];
      var rank = 1;
      for (final m in rawList.whereType<Map<String, dynamic>>()) {
        final item = parseZhihuFeedObject(m, rank: rank++);
        if (item != null) items.add(item);
      }
      stdout.writeln(
        '[HTTP 200] 知乎热榜共 ${items.length} 条，Top1：${items.isNotEmpty ? items.first.title : '-'}',
      );
    } else {
      stdout.writeln('[HTTP ${hotResp.statusCode}] 知乎热榜（未登录或风控拦截属正常现象）');
    }

    // 5. HTML AST 解析校验
    final ast = parseZhihuHtml('<p>Hello <b>Bifu</b> <img eeimg="1" alt="a^2+b^2=c^2" /></p>');
    stdout.writeln('[OK] HTML AST blocks=${ast.blocks.length}');
  } finally {
    dio.close();
  }
}
