import 'dart:io';

/// 封面文件存在性缓存
///
/// 书架/网格 build 中会反复检查封面文件是否存在（每张卡片每次重建都
/// existsSync 一次，属于阻塞式磁盘 IO）。这里按路径缓存结果，
/// 同一封面只检查一次；封面更换/删除时调用 [invalidate] 失效。
class CoverCache {
  CoverCache._();

  static final Map<String, bool> _exists = {};

  /// 检查封面文件是否存在（带缓存）
  static bool exists(String path) {
    return _exists.putIfAbsent(path, () => File(path).existsSync());
  }

  /// 封面被更换/删除时失效单个路径
  static void invalidate(String path) => _exists.remove(path);

  /// 全部失效（批量删书等场景）
  static void invalidateAll() => _exists.clear();
}
