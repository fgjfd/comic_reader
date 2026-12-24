import 'package:flutter/services.dart';

import 'app_config.dart';

/// 全局触觉反馈统一入口。
///
/// 所有震动都经过 [AppConfig.clickHapticsEnabled] 开关判断，
/// 在设置页关闭“点击震动”后全站不再触发（Pressable 也会同步生效）。
class AppHaptics {
  AppHaptics._();

  static bool get enabled => AppConfig().clickHapticsEnabled;

  static void selectionClick() {
    if (enabled) HapticFeedback.selectionClick();
  }

  static void lightImpact() {
    if (enabled) HapticFeedback.lightImpact();
  }

  static void mediumImpact() {
    if (enabled) HapticFeedback.mediumImpact();
  }
}
