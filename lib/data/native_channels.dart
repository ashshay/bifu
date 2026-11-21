import 'package:flutter/services.dart';

/// 与 Android MainActivity 通信的原生通道集合。
abstract final class NativeChannels {
  static const _cookieChannel = MethodChannel('bifu/cookies');
  static const _mediaChannel = MethodChannel('bifu/media');
  static const _browserChannel = MethodChannel('bifu/browser');
  static const _shareChannel = MethodChannel('bifu/share');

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
      // 非 Android 环境忽略
    }
  }

  static Future<void> clearWebViewCookies() async {
    try {
      await _cookieChannel.invokeMethod<void>('clear');
    } on Object {
      // 非 Android 环境忽略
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
}
