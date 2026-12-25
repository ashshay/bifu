import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/predictive_back.dart' as prism;
import 'package:provider/provider.dart';

import '../data/settings.dart';
import '../platform_support.dart';

/// 与 Android `MainActivity` 协作，在 ColorOS / HyperOS / OriginOS 等可能
/// 不派发 `onBackStarted` / `onBackProgressed` 的国产 ROM 上保留可退让的
/// 左右边缘拇指区手势避让：系统能给进度时由系统驱动，给不出时由应用内跟手接管。
///
/// 判据是**每次手势的真实结果**，不是一次成功后的永久标记：
/// - 连续 [nativeConfidence] 次拿到有效原生进度，才向原生撤销排除区；
/// - 连续 [fallbackConfidence] 次出现「只有提交没有进度」或「进度恒为 0」，
///   立即重新武装排除区，并把原生事件判为不可用、全部交给应用内跟手；
/// - 档位只在进程内自校准，不做永久落盘：ROM 更新或系统重置后自动回到保守档。
abstract final class PredictiveBackCompat {
  static const MethodChannel _channel = MethodChannel('bifu/predictive_back');

  /// 有效原生手势连续成功多少次后撤销排除区。
  static const int nativeConfidence = 2;

  /// 失败多少次后判定原生不可用、完全切到应用内跟手。
  static const int fallbackConfidence = 2;

  static int _nativeRun = 0;
  static int _failRun = 0;
  static bool _armed = true;
  static bool _nativeUsable = false;

  /// 与原生排除区同生共死：只有国产 ROM 且仍处于兜底档时才武装应用内边缘识别器，
  /// 避免「让出了边缘却无人接收」的死区，也避免非国产 ROM 上与系统手势争抢。
  static final ValueNotifier<bool> armedListenable = ValueNotifier<bool>(true);
  static bool _domestic = true;
  static bool _reportedNative = false;
  static bool _enabled = true;
  static bool _canPop = false;
  static (bool, bool, bool, bool)? _lastSent;

  /// 本机是否按国产 ROM 的保守策略处理（原生回传前默认保守）。
  static bool get domestic => _domestic;

  /// 原生进度是否已经拿到过有效样本。
  static bool get nativeDetected => _reportedNative;

  /// 当前是否仍武装着应用内兜底。
  static bool get fallbackArmed => _armed;

  /// 原生进度此时是否可信（可直接驱动跟手，不需要应用内模拟）。
  static bool get nativeUsable => _nativeUsable;

  static void _updateArmedNotifier() {
    armedListenable.value = _domestic && _armed;
  }

  /// 启动时向原生取 ROM 类型；真机把当前档位一并回传。
  static Future<bool> probe() async {
    if (!bifuRuntimeIsAndroid) return false;
    try {
      final raw = await _channel.invokeMapMethod<String, Object?>('probe');
      if (raw == null) return false;
      _domestic = raw['domestic'] as bool? ?? true;
      final savedUsable = raw['nativeUsable'] as bool? ?? false;
      _nativeUsable = savedUsable;
      _armed = !savedUsable;
      _updateArmedNotifier();
      return _nativeUsable;
    } on Object {
      return false;
    }
  }

  /// 把开关与「能否返回」同步给原生，由原生维护排除区。
  static void sync({required bool enabled, required bool canPop}) {
    if (!bifuIsAndroid) return;
    _enabled = enabled;
    _canPop = canPop;
    unawaited(_pushState());
  }

  /// 每次手势结束后由协调器回调，用来校准 ROM 档位。
  static void onProbe(prism.PredictiveBackProbe probe) {
    if (!bifuIsAndroid) return;
    final verdict = probe.verdict;
    if (verdict == 'IGNORED') return;

    if (verdict == 'NATIVE_OK') {
      _nativeRun++;
      _failRun = 0;
      if (!_reportedNative) {
        _reportedNative = true;
        unawaited(_invoke('nativeProgressDetected'));
      }
      if (_nativeRun >= nativeConfidence && !_nativeUsable) {
        _nativeUsable = true;
        _armed = false;
        _updateArmedNotifier();
      }
    } else {
      // COMMIT_ONLY / PROGRESS_STUCK_ZERO：系统有手势但没有可用进度。
      _failRun++;
      _nativeRun = 0;
      if (_failRun >= fallbackConfidence || _nativeUsable) {
        _nativeUsable = false;
        _armed = true;
        _updateArmedNotifier();
      }
    }
    unawaited(_pushState());
  }

  /// 收到真实非零进度时记录诊断状态并通知原生。
  static void reportNativeProgress() {
    if (!bifuIsAndroid || _reportedNative) return;
    _reportedNative = true;
    unawaited(_invoke('nativeProgressDetected'));
  }

  static Future<void> _pushState() async {
    if (!bifuRuntimeIsAndroid) return;
    final snapshot = (_enabled, _canPop, _armed, _nativeUsable);
    if (_lastSent == snapshot) return;
    _lastSent = snapshot;
    try {
      await _channel.invokeMethod<void>('setState', {
        'enabled': _enabled,
        'canPop': _canPop,
        'armed': _armed,
        'nativeUsable': _nativeUsable,
      });
    } on Object {
      _lastSent = null;
    }
  }

  static Future<void> _invoke(String method) async {
    if (!bifuRuntimeIsAndroid) return;
    try {
      await _channel.invokeMethod<void>(method);
    } on Object {
      // 测试环境或通道尚未注册时忽略。
    }
  }

  @visibleForTesting
  static void resetForTest() {
    _nativeRun = 0;
    _failRun = 0;
    _armed = true;
    _nativeUsable = false;
    _domestic = true;
    _reportedNative = false;
    _enabled = true;
    _canPop = false;
    _lastSent = null;
    armedListenable.value = true;
  }
}

/// 把协调器的手势结果接到 ROM 校准；幂等，重复调用只装一次。
void installPredictiveBackProbes() {
  if (!bifuIsAndroid) return;
  prism.PredictiveBack.onProbe = PredictiveBackCompat.onProbe;
  prism.PredictiveBack.onNativeProgress =
      PredictiveBackCompat.reportNativeProgress;
}

/// 复用 `prism_ui` 统一预测性返回宿主，并把设置开关接到协调器。
class PredictiveBackHost extends StatelessWidget {
  const PredictiveBackHost({super.key, required this.child, this.enabled});

  final Widget child;

  /// 为空时跟随设置里的「预测性返回手势」开关。
  final bool? enabled;

  @override
  Widget build(BuildContext context) {
    return prism.PredictiveBackHost(
      enabled: enabled,
      enabledResolver: (ctx) =>
          ctx.read<BifuSettings?>()?.predictiveBack ?? true,
      onNativeBackProgress: PredictiveBackCompat.reportNativeProgress,
      child: child,
    );
  }
}

/// 供测试与设置页读取当前档位。
@visibleForTesting
({bool domestic, bool armed, bool nativeUsable, bool nativeDetected})
predictiveBackCompatState() => (
  domestic: PredictiveBackCompat.domestic,
  armed: PredictiveBackCompat.fallbackArmed,
  nativeUsable: PredictiveBackCompat.nativeUsable,
  nativeDetected: PredictiveBackCompat.nativeDetected,
);
