import 'package:flutter/material.dart';

/// 统一导航辅助
///
/// 解决已知问题：在路由过渡动画（push/pop）进行中立即 push 新路由，
/// 新路由的触摸/点击会被正在过渡的旧路由吞掉（表现为"第一次点击无效，
/// 再点一次才行"）。
class AppNavigator {
  /// 正在等待过渡的标记（防止等待期间重复点击连 push 两次）
  static bool _pushing = false;

  /// push 新页面：先等待当前路由过渡动画结束，再执行 push
  static Future<void> push(BuildContext context, Widget page) async {
    if (_pushing) return;
    _pushing = true;
    try {
      // 若当前路由仍在过渡中（push/pop 动画未结束），最多等待 600ms
      for (var i = 0; i < 12; i++) {
        final route = ModalRoute.of(context);
        final status = route?.animation?.status;
        if (status != AnimationStatus.forward &&
            status != AnimationStatus.reverse) {
          break;
        }
        await Future.delayed(const Duration(milliseconds: 50));
      }
      if (!context.mounted) return;
      Navigator.push(context, MaterialPageRoute(builder: (context) => page));
    } finally {
      _pushing = false;
    }
  }
}
