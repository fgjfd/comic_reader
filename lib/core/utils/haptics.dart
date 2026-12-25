import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';

import 'app_config.dart';

enum _HapticKind { selection, light, medium }

/// 全局触觉反馈统一入口。
///
/// - 总开关与样式/强度保存在 [AppConfig]
/// - 系统默认样式走 Flutter 的 [HapticFeedback]
/// - 自定义样式通过原生 Android Vibrator 波形接口触发，可控制节奏与振幅
///   并兼容无振幅控制设备的回退
class AppHaptics {
  AppHaptics._();

  static const MethodChannel _channel = MethodChannel(
    'com.example.comic/haptics',
  );

  static bool get enabled => AppConfig().clickHapticsEnabled;
  static AppVibrationStyle get style => AppConfig().vibrationStyle;
  static int get strength => AppConfig().vibrationStrength;

  /// 设置页“测试震动”按钮：按当前保存的样式/强度触发一次。
  static Future<void> preview() => _trigger(_HapticKind.selection);

  static void selectionClick() {
    unawaited(_trigger(_HapticKind.selection));
  }

  static void lightImpact() {
    unawaited(_trigger(_HapticKind.light));
  }

  static void mediumImpact() {
    unawaited(_trigger(_HapticKind.medium));
  }

  static Future<void> _trigger(_HapticKind kind) async {
    final config = AppConfig();
    if (!config.clickHapticsEnabled) return;
    final style = config.vibrationStyle;
    if (style == AppVibrationStyle.system) {
      await _systemHaptic(kind);
      return;
    }

    final timings = _timingsFor(style);
    if (timings.isEmpty) {
      await _systemHaptic(kind);
      return;
    }
    final strength = config.vibrationStrength.clamp(1, 5);
    final strengthFactor = 0.32 + (strength - 1) * 0.17; // 0.32 ~ 1.0
    final styleFactor = switch (style) {
      AppVibrationStyle.light => 0.78,
      AppVibrationStyle.crisp => 0.88,
      AppVibrationStyle.soft => 0.58,
      AppVibrationStyle.strong => 1.0,
      AppVibrationStyle.doubleTap => 0.86,
      AppVibrationStyle.system => 1.0,
    };
    final kindFactor = switch (kind) {
      _HapticKind.selection => 1.0,
      _HapticKind.light => 0.82,
      _HapticKind.medium => 1.08,
    };
    final amplitude = math
        .max(
          1,
          math.min(
            255,
            (255 * styleFactor * strengthFactor * kindFactor).round(),
          ),
        )
        .toInt();
    final amplitudes = List<int>.generate(
      timings.length,
      (index) => index.isOdd ? amplitude : 0,
    );

    try {
      await _channel.invokeMethod<bool>('vibrate', {
        'timings': timings,
        'amplitudes': amplitudes,
      });
    } catch (_) {
      // 单元测试/桌面或其他平台没有原生实现时回退系统触感
      await _systemHaptic(kind);
    }
  }

  static List<int> _timingsFor(AppVibrationStyle style) {
    return switch (style) {
      AppVibrationStyle.light => const [0, 10],
      AppVibrationStyle.crisp => const [0, 8, 35, 10],
      AppVibrationStyle.soft => const [0, 28],
      AppVibrationStyle.strong => const [0, 26],
      AppVibrationStyle.doubleTap => const [0, 9, 58, 9],
      AppVibrationStyle.system => const [],
    };
  }

  static Future<void> _systemHaptic(_HapticKind kind) async {
    try {
      switch (kind) {
        case _HapticKind.selection:
          await HapticFeedback.selectionClick();
          break;
        case _HapticKind.light:
          await HapticFeedback.lightImpact();
          break;
        case _HapticKind.medium:
          await HapticFeedback.mediumImpact();
          break;
      }
    } catch (_) {
      // 平台不支持触感时静默忽略
    }
  }
}
