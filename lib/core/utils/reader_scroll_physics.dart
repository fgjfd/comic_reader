import 'package:flutter/widgets.dart';
import 'app_config.dart';

/// 按当前设置构建阅读器滚动 physics（速度/惯性/摩擦均来自"手势灵敏度"配置）
ReaderScrollPhysics defaultReaderPhysics() {
  final cfg = AppConfig();
  return ReaderScrollPhysics(
    speedRatio: cfg.scrollSpeedRatio,
    flingMultiplier: cfg.scrollFlingMultiplier,
    friction: cfg.scrollFriction,
  );
}

/// 阅读器自定义滚动物理
///
///  - [speedRatio]：手指位移 → 内容位移倍率（滚动速度滑块，0.4~2.0）
///  - [flingMultiplier]：松手惯性初速倍率（默认 0.85，越小越快停住）
///  - [friction]：Android 风格摩擦系数（默认 0.020，越大停止越快）
///
/// 默认值参考主流漫画阅读器（Mihon/Tachiyomi、Kotatsu 的 Webtoon 阅读）：
/// 跟手滚动、松手后短距离顺滑减速，不做无限漂移。
/// 依据 Flutter ScrollPhysics 调用链实现：
///  拖拽 → applyPhysicsToUserOffset（灵敏度）
///  松手 → createBallisticSimulation（惯性曲线）
class ReaderScrollPhysics extends ScrollPhysics {
  const ReaderScrollPhysics({
    super.parent,
    this.speedRatio = 1.0,
    this.flingMultiplier = 0.85,
    this.friction = 0.020,
  });

  /// 限制单次甩动的最大初速度，避免用力一划飞出去很远
  static const double maxReaderFlingVelocity = 5200.0;

  final double speedRatio;
  final double flingMultiplier;
  final double friction;

  /// 必须 override：否则 Scrollable 会把本 physics 换成基类实例（自定义全部失效）
  @override
  ReaderScrollPhysics applyTo(ScrollPhysics? ancestor) {
    return ReaderScrollPhysics(
      parent: buildParent(ancestor),
      speedRatio: speedRatio,
      flingMultiplier: flingMultiplier,
      friction: friction,
    );
  }

  /// ① 灵敏度：界内放大/缩小位移；overscroll 原样交给 parent，避免放大回弹幅度
  @override
  double applyPhysicsToUserOffset(ScrollMetrics position, double offset) {
    if (!position.outOfRange) {
      return super.applyPhysicsToUserOffset(position, offset * speedRatio);
    }
    return super.applyPhysicsToUserOffset(position, offset);
  }

  /// ② 惯性模拟：界内用摩擦滑行（曲线由 friction 控制），界外交给 parent 回弹
  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    final Tolerance tolerance = toleranceFor(position);
    if (velocity.abs() < tolerance.velocity) {
      return null;
    }
    final double v = (velocity * flingMultiplier).clamp(
      -maxReaderFlingVelocity,
      maxReaderFlingVelocity,
    );
    if (position.outOfRange) {
      return super.createBallisticSimulation(position, v);
    }
    return ClampingScrollSimulation(
      position: position.pixels,
      velocity: v,
      friction: friction,
      tolerance: tolerance,
    );
  }
}
