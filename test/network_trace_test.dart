/// 网络诊断：只留最近若干条请求，签名参数与 Cookie 不进文本。
library;

import 'package:bifu/data/network_trace.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() => NetworkTrace.instance.clear());
  tearDown(() => NetworkTrace.instance.clear());

  test('只留最近 maxEntries 条，新的在后', () {
    for (var i = 0; i < NetworkTrace.maxEntries + 10; i++) {
      NetworkTrace.instance.add(
        method: 'GET',
        url: 'https://www.zhihu.com/api/v4/pins/$i',
        status: 200,
        body: '{"i":$i}',
      );
    }
    final entries = NetworkTrace.instance.entries;
    expect(entries, hasLength(NetworkTrace.maxEntries));
    expect(entries.last.url, contains('/pins/69'));
    expect(entries.first.url, contains('/pins/10'));
  });

  test('诊断文本去掉 x- 开头的签名参数，保留业务参数', () {
    NetworkTrace.instance.add(
      method: 'POST',
      url:
          'https://www.zhihu.com/api/v4/members/me/following-questions?offset=0&limit=20&x-zse-96=signature',
      status: 404,
      body: '{"error":{"code":403,"message":"forbidden"}}',
    );
    final dump = NetworkTrace.instance.dump();
    expect(dump, contains('offset=0'));
    expect(dump, contains('limit=20'));
    expect(dump, isNot(contains('signature')));
    expect(dump, isNot(contains('x-zse-96')));
    expect(dump, contains('"code":403'));
  });

  test('超长响应被截断，不把剪贴板撑爆', () {
    final long = 'x' * 5000;
    NetworkTrace.instance.add(
      method: 'GET',
      url: 'https://www.zhihu.com/api/v4/questions/1',
      status: 200,
      body: long,
    );
    final entry = NetworkTrace.instance.entries.single;
    expect(entry.body.length, lessThan(1200));
    expect(entry.body.endsWith('…'), isTrue);
  });

  test('空记录给出可读提示', () {
    expect(NetworkTrace.instance.dump(), contains('还没有记录'));
  });
}
