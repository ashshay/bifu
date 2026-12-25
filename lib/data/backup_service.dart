import 'dart:convert';

import 'filter_engine.dart';
import 'settings.dart';
import 'update.dart';

/// 备份 JSON 格式摘要，供恢复前弹窗预览确认。
class BackupSummary {
  const BackupSummary({
    required this.schemaVersion,
    required this.appVersion,
    required this.exportedAt,
    required this.prefsCount,
    required this.blockRulesCount,
    required this.whitelistCount,
  });

  final int schemaVersion;
  final String appVersion;
  final String exportedAt;
  final int prefsCount;
  final int blockRulesCount;
  final int whitelistCount;
}

/// 本地 JSON 配置备份与恢复（显式排除账号凭证、Cookie、Token 等敏感字段）。
abstract final class BackupService {
  static const int currentSchemaVersion = 1;

  static String buildBackupJson({
    required BifuSettings settings,
    required FilterEngine filter,
  }) {
    final rulesObj = jsonDecode(filter.exportRulesJson()) as Map<String, dynamic>;
    final payload = <String, Object?>{
      'schemaVersion': currentSchemaVersion,
      'app': 'bifu',
      'appVersion': Updater.displayVersion,
      'exportedAt': DateTime.now().toIso8601String(),
      'prefs': settings.exportPrefsMap(),
      'filterRules': rulesObj,
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  static ({BackupSummary summary, Map<String, Object?> raw})? parseBackup(
    String jsonText,
  ) {
    try {
      final decoded = jsonDecode(jsonText);
      if (decoded is! Map) return null;
      final raw = decoded.cast<String, Object?>();
      final prefs = raw['prefs'] is Map ? raw['prefs'] as Map : const {};
      final rulesMap = raw['filterRules'] is Map
          ? raw['filterRules'] as Map
          : const {};
      final kwCount =
          rulesMap['keywords'] is List ? (rulesMap['keywords'] as List).length : 0;
      final uCount =
          rulesMap['users'] is List ? (rulesMap['users'] as List).length : 0;
      final tCount =
          rulesMap['topics'] is List ? (rulesMap['topics'] as List).length : 0;
      final wlKw = rulesMap['whitelist_keywords'] is List
          ? (rulesMap['whitelist_keywords'] as List).length
          : 0;
      final wlU = rulesMap['whitelist_users'] is List
          ? (rulesMap['whitelist_users'] as List).length
          : 0;
      final summary = BackupSummary(
        schemaVersion: (raw['schemaVersion'] as num?)?.toInt() ?? 1,
        appVersion: raw['appVersion']?.toString() ?? 'unknown',
        exportedAt: raw['exportedAt']?.toString() ?? '',
        prefsCount: prefs.length,
        blockRulesCount: kwCount + uCount + tCount,
        whitelistCount: wlKw + wlU,
      );
      return (summary: summary, raw: raw);
    } on Object {
      return null;
    }
  }

  static Future<({int prefsRestored, int rulesRestored})> restoreFromRaw({
    required Map<String, Object?> raw,
    required BifuSettings settings,
    required FilterEngine filter,
  }) async {
    var prefsRestored = 0;
    if (raw['prefs'] is Map) {
      final prefs = (raw['prefs'] as Map).map(
        (k, v) => MapEntry(k.toString(), v as Object?),
      );
      prefsRestored = await settings.importPrefsMap(prefs);
    }
    var rulesRestored = 0;
    if (raw['filterRules'] is Map) {
      rulesRestored = await filter.importRulesJson(
        jsonEncode(raw['filterRules']),
      );
    }
    return (prefsRestored: prefsRestored, rulesRestored: rulesRestored);
  }
}
