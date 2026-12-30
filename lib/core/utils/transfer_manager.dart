import 'package:flutter/foundation.dart';

/// 用户主动停止导入时抛出（不应被包装成“导入失败”）。
class ImportCancelledException implements Exception {
  const ImportCancelledException();

  @override
  String toString() => '已停止导入';
}

/// 全局传输任务管理器（导入 / 备份 / 恢复）
///
/// 单一实例，记录当前进行中的任务进度（类型 / 完成数 / 总数 / 当前文件 /
/// 当前文件内部进度），供设置页"传输进度"入口实时查看。任务在后台执行时用户可正常使用应用。
class TransferManager extends ChangeNotifier {
  TransferManager._();
  static final TransferManager instance = TransferManager._();

  String _taskType = '';
  int _done = 0;
  int _total = 0;
  double _currentFraction = 0.0;
  String _current = '';
  String _message = '';
  bool _cancelRequested = false;

  /// 是否有任务进行中
  bool get isActive => _taskType.isNotEmpty;

  /// 任务类型：'import' 导入 / 'backup' 备份 / 'restore' 恢复
  String get taskType => _taskType;

  /// 已完成文件数
  int get done => _done;

  /// 总文件数
  int get total => _total;

  /// 当前正在处理的文件名
  String get current => _current;

  /// 附加状态文本（包含当前文件的阶段/进度说明）
  String get message => _message;

  /// 当前文件的内部进度 0.0~1.0
  double get currentFraction => _currentFraction.clamp(0.0, 1.0);

  /// 是否已请求停止当前任务
  bool get isCancelRequested => _cancelRequested;

  /// 总进度 0.0~1.0：已完成文件 + 当前文件内部进度
  double get progress {
    if (_total <= 0) return 0;
    return ((_done + currentFraction) / _total).clamp(0.0, 1.0);
  }

  /// 开始一个新任务
  void begin(String type, String message) {
    _taskType = type;
    _done = 0;
    _total = 0;
    _currentFraction = 0;
    _current = '';
    _message = message;
    _cancelRequested = false;
    notifyListeners();
  }

  /// 更新文件级进度（新文件开始时自动把当前文件内部进度归零）
  void update(int done, int total, [String current = '', String? message]) {
    _done = done;
    _total = total;
    _currentFraction = 0;
    if (current.isNotEmpty) _current = current;
    if (message != null) _message = message;
    notifyListeners();
  }

  /// 更新当前文件内部进度（大文件解压/复制/解析时持续刷新总进度）
  void updateCurrentProgress(int current, int total, [String? message]) {
    _currentFraction = total > 0
        ? (current / total).clamp(0.0, 1.0).toDouble()
        : 0.0;
    if (message != null && message.isNotEmpty) _message = message;
    notifyListeners();
  }

  /// 请求停止当前任务；由导入器/解压/复制流程检查并尽快终止。
  void requestCancel() {
    if (!isActive || _cancelRequested) return;
    _cancelRequested = true;
    _message = '正在停止…';
    notifyListeners();
  }

  /// 任务结束（成功、失败或取消都调用）
  void finish() {
    _taskType = '';
    _done = 0;
    _total = 0;
    _currentFraction = 0;
    _current = '';
    _message = '';
    _cancelRequested = false;
    notifyListeners();
  }
}
