import 'package:flutter/foundation.dart';

/// 全局传输任务管理器（导入 / 备份 / 恢复）
///
/// 单一实例，记录当前进行中的任务进度（类型 / 完成数 / 总数 / 当前文件），
/// 供设置页"传输进度"入口实时查看。任务在后台执行时用户可正常使用应用。
class TransferManager extends ChangeNotifier {
  TransferManager._();
  static final TransferManager instance = TransferManager._();

  String _taskType = '';
  int _done = 0;
  int _total = 0;
  String _current = '';
  String _message = '';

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

  /// 附加状态文本
  String get message => _message;

  /// 进度 0.0~1.0
  double get progress => _total <= 0 ? 0 : (_done / _total).clamp(0.0, 1.0);

  /// 开始一个新任务
  void begin(String type, String message) {
    _taskType = type;
    _done = 0;
    _total = 0;
    _current = '';
    _message = message;
    notifyListeners();
  }

  /// 更新进度
  void update(int done, int total, [String current = '', String? message]) {
    _done = done;
    _total = total;
    if (current.isNotEmpty) _current = current;
    if (message != null) _message = message;
    notifyListeners();
  }

  /// 任务结束（成功或失败都调用）
  void finish() {
    _taskType = '';
    _done = 0;
    _total = 0;
    _current = '';
    _message = '';
    notifyListeners();
  }
}