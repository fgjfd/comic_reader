import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 统一的按压反馈容器：
/// - 按下时轻微缩放（默认 0.97，120ms easeOutCubic）
/// - 点击/长按可选轻触觉反馈
///
/// 用于替代裸 GestureDetector + Container 的卡片/列表项，统一全站手感。
class Pressable extends StatefulWidget {
  final Widget child;

  /// 点击回调；为 null 时不响应点击也不缩放
  final VoidCallback? onTap;

  /// 长按回调；为 null 时不响应长按
  final VoidCallback? onLongPress;

  /// 按下时的缩放比例（默认 0.97，列表行可设 0.99）
  final double pressedScale;

  /// 是否触发触觉反馈（默认开启）
  final bool enableHaptic;

  /// 点击触觉类型（默认 selectionClick；主要操作可用 mediumImpact）
  final HapticFeedbackType hapticType;

  const Pressable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.pressedScale = 0.97,
    this.enableHaptic = true,
    this.hapticType = HapticFeedbackType.selectionClick,
  });

  @override
  State<Pressable> createState() => _PressableState();
}

enum HapticFeedbackType { selectionClick, lightImpact, mediumImpact }

class _PressableState extends State<Pressable> {
  bool _pressed = false;

  bool get _enabled => widget.onTap != null || widget.onLongPress != null;

  void _triggerHaptic(HapticFeedbackType type) {
    if (!widget.enableHaptic) return;
    switch (type) {
      case HapticFeedbackType.selectionClick:
        HapticFeedback.selectionClick();
        break;
      case HapticFeedbackType.lightImpact:
        HapticFeedback.lightImpact();
        break;
      case HapticFeedbackType.mediumImpact:
        HapticFeedback.mediumImpact();
        break;
    }
  }

  void _setPressed(bool value) {
    if (!_enabled || _pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: _enabled ? (_) => _setPressed(true) : null,
      onTapUp: _enabled ? (_) => _setPressed(false) : null,
      onTapCancel: _enabled ? () => _setPressed(false) : null,
      onTap: widget.onTap == null
          ? null
          : () {
              _setPressed(false);
              _triggerHaptic(widget.hapticType);
              widget.onTap!();
            },
      onLongPress: widget.onLongPress == null
          ? null
          : () {
              _setPressed(false);
              _triggerHaptic(HapticFeedbackType.mediumImpact);
              widget.onLongPress!();
            },
      child: AnimatedScale(
        scale: _pressed ? widget.pressedScale : 1.0,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}
