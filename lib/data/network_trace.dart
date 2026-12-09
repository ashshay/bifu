import 'dart:convert';

/// 最近几十条知乎请求的痕迹，用来排查「接口到底返回了什么」。
///
/// 只留方法、地址、状态码与响应正文开头一段，不含 Cookie、Authorization 等头，
/// 复制出去不会带登录凭据。设置 → 关于 →「复制网络诊断」把它写进剪贴板。
class NetworkTrace {
  NetworkTrace._();

  static final NetworkTrace instance = NetworkTrace._();

  /// 留多少条：够看清一次操作（拉列表 + 若干补查 + 一次写请求）又不至于占内存。
  static const maxEntries = 60;

  /// 每条响应正文最多留多少个字符：够看 JSON 的一条 data 项。
  static const _bodyLimit = 900;

  final List<NetworkTraceEntry> _entries = [];

  List<NetworkTraceEntry> get entries => List.unmodifiable(_entries);

  void add({
    required String method,
    required String url,
    required int status,
    String body = '',
    String profile = '',
  }) {
    _entries.add(
      NetworkTraceEntry(
        at: DateTime.now(),
        method: method,
        url: _shortUrl(url),
        status: status,
        body: _compress(body),
        profile: profile,
      ),
    );
    if (_entries.length > maxEntries) {
      _entries.removeRange(0, _entries.length - maxEntries);
    }
  }

  void clear() => _entries.clear();

  /// 给用户复制的纯文本：一行一条，最后附上时间，方便对照。
  String dump() {
    if (_entries.isEmpty) return '（还没有记录到请求）';
    final buffer = StringBuffer()
      ..writeln('Bifu 网络诊断 ${DateTime.now().toIso8601String()}')
      ..writeln('共 ${_entries.length} 条（新的在后）');
    for (final entry in _entries) {
      buffer.writeln(
        '${entry.at.toIso8601String().substring(11, 19)} '
        '${entry.method} ${entry.status} ${entry.url}',
      );
      if (entry.body.isNotEmpty) {
        buffer.writeln('    ${entry.body}');
      }
    }
    return buffer.toString();
  }

  static String _shortUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return url.length > 160 ? url.substring(0, 160) : url;
    // 签名参数（x-zse-96 之类）不进诊断文本：它们又长又没用。
    final query = uri.queryParameters.entries
        .where((e) => !e.key.toLowerCase().startsWith('x-'))
        .map((e) => '${e.key}=${e.value}')
        .join('&');
    final path = '${uri.host}${uri.path}';
    final text = query.isEmpty ? path : '$path?$query';
    return text.length > 220 ? '${text.substring(0, 220)}…' : text;
  }

  static String _compress(String body) {
    final trimmed = body.trim();
    if (trimmed.isEmpty) return '';
    var normalized = trimmed.replaceAll(RegExp(r'\s+'), ' ');
    if (normalized.length > _bodyLimit) {
      normalized = '${normalized.substring(0, _bodyLimit)}…';
    }
    return normalized;
  }

  /// 把异常里能拿到的状态码与响应体挖出来（dio 在 4xx/5xx 时会抛异常）。
  static ({int status, String body}) describeError(Object error) {
    try {
      final dynamic dyn = error;
      final response = dyn.response;
      if (response != null) {
        final code = response.statusCode;
        final data = response.data;
        return (
          status: code is int ? code : 0,
          body: data is String ? data : jsonEncode(data ?? ''),
        );
      }
    } on Object {
      // 不是 dio 异常，或结构不符：交给下面兜底。
    }
    return (status: 0, body: '$error');
  }
}

class NetworkTraceEntry {
  const NetworkTraceEntry({
    required this.at,
    required this.method,
    required this.url,
    required this.status,
    required this.body,
    required this.profile,
  });

  final DateTime at;
  final String method;
  final String url;
  final int status;
  final String body;
  final String profile;
}
