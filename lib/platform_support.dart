import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';

/// 当前 Flutter 目标平台是否是 Android（测试可用 `debugDefaultTargetPlatformOverride` 覆盖）。
bool get bifuIsAndroid =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// 当前 Flutter 目标平台是否是 iOS / iPadOS。
///
/// 用 `defaultTargetPlatform` 而不是 `Platform.isIOS`，这样 widget / unit 测试可以
/// 通过 `debugDefaultTargetPlatformOverride` 覆盖成 iOS 来验证平台分支；真机上两者一致。
bool get bifuIsIOS => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

/// 真实运行时是否 iOS（仅用于原生 MethodChannel 门禁，host 单测上保持 false）。
bool get bifuRuntimeIsIOS => !kIsWeb && Platform.isIOS;

/// 真实运行时是否 Android（仅用于原生 MethodChannel 门禁）。
bool get bifuRuntimeIsAndroid => !kIsWeb && Platform.isAndroid;

/// 是否支持移动端原生通道（`bifu/cookies`、`bifu/media`、`bifu/browser`、`bifu/share`）。
bool get bifuHasMobileNativeChannels =>
    bifuRuntimeIsAndroid || bifuRuntimeIsIOS;

/// 系统壁纸 Monet 取色只来自 Android 12+ 的 `dynamic_color` 插件。
bool get bifuSupportsSystemWallpaperMonet => !bifuIsIOS;

/// 应用内下载 APK 并调用系统安装器仅 Android 支持；iOS 走 GitHub Release 跳转自签。
bool get bifuSupportsInAppInstall => !bifuIsIOS;

/// Android 通知栏推送与原生 JobScheduler 后台轮询仅 Android 启用；
/// iOS 保留通知中心与前台横幅，不注册锁屏/后台推送。
bool get bifuSupportsSystemNotifications =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
