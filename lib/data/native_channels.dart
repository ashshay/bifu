import 'package:flutter/services.dart';

import '../platform_support.dart';

/// 交给系统安装器的结果。
///
/// - `started`：安装器已经拉起来了，界面上不用再做别的；
/// - `permission_required`：用户还没允许 Bifu 安装未知应用，调用方应当引导去系统设置；
/// - `missing`：安装包不在了（被系统清缓存或用户删掉），要重新下载；
/// - `older`：包里的版本不比当前新，装上去只会降级，直接拦掉；
/// - `failed`：没有安装器、安装包损坏等，走兜底提示。
class ApkInstallResult {
  const ApkInstallResult(this.status, [this.message = '']);

  static const started = 'started';
  static const permissionRequired = 'permission_required';
  static const missing = 'missing';
  static const older = 'older';
  static const failed = 'failed';

  final String status;
  final String message;

  bool get isStarted => status == started;
  bool get needsPermission => status == permissionRequired;
}

/// 安装包里的版本信息（由系统 PackageManager 解析，用来确认下到的是 Bifu 的新版本）。
class ApkInspection {
  const ApkInspection({
    required this.packageName,
    required this.versionName,
    required this.versionCode,
  });

  final String packageName;
  final String versionName;
  final int versionCode;
}

/// 与 Android `MainActivity.kt` 与 iOS `AppDelegate.swift` 通信的原生通道集合。
abstract final class NativeChannels {
  static const _cookieChannel = MethodChannel('bifu/cookies');
  static const _mediaChannel = MethodChannel('bifu/media');
  static const _browserChannel = MethodChannel('bifu/browser');
  static const _deepLinkChannel = EventChannel('bifu/deeplink');
  static const _shareChannel = MethodChannel('bifu/share');
  static const _schedulerChannel = MethodChannel('bifu/scheduler');
  static const _updateChannel = MethodChannel('bifu/update');
  static const _playerChannel = MethodChannel('bifu/player');
  static const _networkChannel = MethodChannel('bifu/network');
  static const _backupChannel = MethodChannel('bifu/backup');

  /// 热启动深链事件流（iOS `SceneDelegate` 收到 `zhihu://` 链接时推送；Android / 测试无该通道时静默为空）。
  static Stream<String> get deepLinks {
    if (!bifuHasMobileNativeChannels) return const Stream<String>.empty();
    return _deepLinkChannel
        .receiveBroadcastStream()
        .where((event) => event is String && event.trim().isNotEmpty)
        .cast<String>()
        .handleError((Object _) {});
  }

  /// 同步 Android 原生后台周期通知检查（`intervalMinutes <= 0` 时取消）。
  ///
  /// 仅 Android 具备 `JobScheduler` 无头后台引擎；iOS 与桌面环境直接返回 false。
  static Future<bool> syncNoticeCheckSchedule({
    required int intervalMinutes,
  }) async {
    if (!bifuRuntimeIsAndroid) return false;
    try {
      return await _schedulerChannel.invokeMethod<bool>('syncNoticeCheck', {
            'intervalMinutes': intervalMinutes,
          }) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  static Future<Map<String, String>> readWebViewCookies() async {
    try {
      final result = await _cookieChannel.invokeMapMethod<String, String>(
        'read',
      );
      return result ?? const {};
    } on Object {
      return const {};
    }
  }

  static Future<void> injectWebViewCookies(Map<String, String> cookies) async {
    try {
      await _cookieChannel.invokeMethod<void>('inject', {'cookies': cookies});
    } on Object {
      // 无原生 WebView 通道环境忽略
    }
  }

  static Future<void> clearWebViewCookies() async {
    try {
      await _cookieChannel.invokeMethod<void>('clear');
    } on Object {
      // 无原生 WebView 通道环境忽略
    }
  }

  static Future<String> saveImageToGallery(
    Uint8List bytes, {
    String? name,
  }) async {
    final uri = await _mediaChannel.invokeMethod<String>('saveImage', {
      'bytes': bytes,
      if (name != null) 'name': name,
    });
    return uri ?? '';
  }

  static Future<String> saveVideoToGallery(
    String path, {
    String? name,
    String mime = 'video/mp4',
  }) async {
    final uri = await _mediaChannel.invokeMethod<String>('saveVideo', {
      'path': path,
      if (name != null) 'name': name,
      'mime': mime,
    });
    return uri ?? '';
  }

  static Future<bool> openInSystemBrowser(String url) async {
    try {
      return await _browserChannel.invokeMethod<bool>('open', {'url': url}) ??
          false;
    } on Object {
      return false;
    }
  }

  static Future<String?> consumeInitialDeepLink() async {
    try {
      return await _browserChannel.invokeMethod<String>('initialLink');
    } on Object {
      return null;
    }
  }

  static Future<bool> shareText(String text, {String? subject}) async {
    try {
      return await _shareChannel.invokeMethod<bool>('shareText', {
            'text': text,
            if (subject != null) 'subject': subject,
          }) ??
          false;
    } on Object {
      return false;
    }
  }

  static Future<bool> shareImage(Uint8List bytes, {String? name}) async {
    try {
      return await _shareChannel.invokeMethod<bool>('shareImage', {
            'bytes': bytes,
            if (name != null) 'name': name,
          }) ??
          false;
    } on Object {
      return false;
    }
  }

  static Future<void> setKeepScreenOn(bool on) async {
    if (!bifuRuntimeIsAndroid) return;
    try {
      await _playerChannel.invokeMethod<bool>('setKeepScreenOn', {'on': on});
    } on Object {
      // 忽略
    }
  }

  static Future<double> getBrightness() async {
    if (!bifuRuntimeIsAndroid) return 0.5;
    try {
      return await _playerChannel.invokeMethod<double>('getBrightness') ?? 0.5;
    } on Object {
      return 0.5;
    }
  }

  static Future<void> setBrightness(double value) async {
    if (!bifuRuntimeIsAndroid) return;
    try {
      await _playerChannel.invokeMethod<bool>('setBrightness', {
        'value': value,
      });
    } on Object {
      // 忽略
    }
  }

  static Future<double> getVolume() async {
    if (!bifuRuntimeIsAndroid) return 0.5;
    try {
      return await _playerChannel.invokeMethod<double>('getVolume') ?? 0.5;
    } on Object {
      return 0.5;
    }
  }

  static Future<void> setVolume(double value) async {
    if (!bifuRuntimeIsAndroid) return;
    try {
      await _playerChannel.invokeMethod<bool>('setVolume', {'value': value});
    } on Object {
      // 忽略
    }
  }

  static Future<bool> enterPip({int width = 16, int height = 9}) async {
    if (!bifuRuntimeIsAndroid) return false;
    try {
      return await _playerChannel.invokeMethod<bool>('enterPip', {
            'width': width,
            'height': height,
          }) ??
          false;
    } on Object {
      return false;
    }
  }

  static void setPipListener(void Function(bool inPip)? listener) {
    if (!bifuRuntimeIsAndroid) return;
    if (listener == null) {
      _playerChannel.setMethodCallHandler(null);
      return;
    }
    _playerChannel.setMethodCallHandler((call) async {
      if (call.method == 'onPipChanged') {
        listener(call.arguments == true);
      }
    });
  }

  static Future<bool> isNetworkMetered() async {
    if (!bifuRuntimeIsAndroid) return false;
    try {
      return await _networkChannel.invokeMethod<bool>('isMetered') ?? false;
    } on Object {
      return false;
    }
  }

  static Future<String?> exportJsonViaSaf(
    String content, {
    String fileName = 'bifu_backup.json',
  }) async {
    if (!bifuRuntimeIsAndroid) return null;
    return _backupChannel.invokeMethod<String>('exportJson', {
      'content': content,
      'fileName': fileName,
    });
  }

  static Future<String?> importJsonViaSaf() async {
    if (!bifuRuntimeIsAndroid) return null;
    return _backupChannel.invokeMethod<String>('importJson');
  }

  /// 把已经下好的 APK 交给系统安装器。
  ///
  /// 非 Android 环境（桌面调试、单元测试）没有这个通道，返回 `failed`，
  /// 调用方据此退回「打开 GitHub 发布页」。
  static Future<ApkInstallResult> installApk(String path) async {
    try {
      final result = await _updateChannel.invokeMapMethod<String, Object?>(
        'install',
        {'path': path},
      );
      if (result == null) {
        return const ApkInstallResult(ApkInstallResult.failed, '安装器没有响应');
      }
      return ApkInstallResult(
        result['status']?.toString() ?? ApkInstallResult.failed,
        result['message']?.toString() ?? '',
      );
    } on MissingPluginException {
      return const ApkInstallResult(ApkInstallResult.failed, '当前平台不支持应用内安装');
    } on PlatformException catch (error) {
      return ApkInstallResult(
        ApkInstallResult.failed,
        error.message ?? '启动系统安装器失败',
      );
    }
  }

  /// 是否已经允许 Bifu 安装未知来源应用（Android 8.0 以下恒为 true）。
  static Future<bool> canInstallPackages() async {
    try {
      return await _updateChannel.invokeMethod<bool>('canInstall') ?? false;
    } on Object {
      return false;
    }
  }

  /// 打开「安装未知应用」授权页，返回是否成功拉起系统设置。
  static Future<bool> openInstallPermissionSettings() async {
    try {
      return await _updateChannel.invokeMethod<bool>('openInstallSettings') ??
          false;
    } on Object {
      return false;
    }
  }

  /// 返回设备支持的 ABI 列表（按系统偏好排序，如 `["arm64-v8a", "armeabi-v7a"]`）。
  static Future<List<String>> supportedAbis() async {
    if (!bifuRuntimeIsAndroid) return const [];
    try {
      final result = await _updateChannel.invokeListMethod<String>(
        'supportedAbis',
      );
      return result ?? const [];
    } on Object {
      return const [];
    }
  }

  /// 解析安装包的基本信息；解析失败（文件不是 APK / 被截断）时返回 null。
  static Future<ApkInspection?> inspectApk(String path) async {
    try {
      final result = await _updateChannel.invokeMapMethod<String, Object?>(
        'inspect',
        {'path': path},
      );
      if (result == null) return null;
      final packageName = result['packageName']?.toString() ?? '';
      if (packageName.isEmpty) return null;
      return ApkInspection(
        packageName: packageName,
        versionName: result['versionName']?.toString() ?? '',
        versionCode: int.tryParse(result['versionCode']?.toString() ?? '') ?? 0,
      );
    } on Object {
      return null;
    }
  }
}
