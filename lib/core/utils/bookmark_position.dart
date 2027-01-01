/// 图片阅读器书签位置计算工具。
///
/// 以“视口中心点落在图片内的归一化位置”为锚点（0.0 图片顶部 ~ 1.0 图片底部）：
/// - 长图（span > 1）和普通短图（span <= 1）统一使用同一锚点，不会在图片刚进入
///   视口、顶部尚未对齐时产生位置跳变；
/// - 不保存固定像素值，屏幕尺寸变化后仍能回到同一内容位置。
/// 参考 Kotatsu（page + scroll 书签）、Moku（长条模式精确页+滚动位置）和
/// Mihon #4472（保存页内滚动比例）的设计思路。
library;

/// 根据 ScrollablePositionedList 的 ItemPosition 计算视口中心点在图片内的位置。
///
/// itemLeadingEdge/itemTrailingEdge 为相对视口高度的比例，span = trailing - leading
/// 即图片高度 / 视口高度；0.5 为视口中心线。
double bookmarkImageOffsetFromEdges(
  double itemLeadingEdge,
  double itemTrailingEdge,
) {
  final span = itemTrailingEdge - itemLeadingEdge;
  if (span <= 0.0) return 0.0;
  final value = (0.5 - itemLeadingEdge) / span;
  if (!value.isFinite) return 0.0;
  return value.clamp(0.0, 1.0).toDouble();
}

/// 恢复到指定图片内位置时，应传递给 ItemScrollController.jumpTo 的 alignment。
///
/// alignment >= 0 时可直接跳转；若结果为负，说明需要把图片顶部对齐视口顶部后
/// 再向下滚动（使用 [bookmarkRestoreDelta]）。
double bookmarkRestoreLeading({
  required double offset,
  required double itemLeadingEdge,
  required double itemTrailingEdge,
}) {
  final span = itemTrailingEdge - itemLeadingEdge;
  if (span <= 0.0) return 0.0;
  return 0.5 - offset.clamp(0.0, 1.0).toDouble() * span;
}

/// 计算在“图片顶部已对齐视口顶部”基础上恢复到目标位置需要滚动的像素数。
double bookmarkRestoreDelta({
  required double offset,
  required double itemLeadingEdge,
  required double itemTrailingEdge,
  required double viewportDimension,
}) {
  final leading = bookmarkRestoreLeading(
    offset: offset,
    itemLeadingEdge: itemLeadingEdge,
    itemTrailingEdge: itemTrailingEdge,
  );
  if (leading >= 0.0 || viewportDimension <= 0) return 0.0;
  return -leading * viewportDimension;
}
