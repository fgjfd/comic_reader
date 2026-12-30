import 'package:flutter_test/flutter_test.dart';

import 'package:comic/core/utils/transfer_manager.dart';

void main() {
  tearDown(() => TransferManager.instance.finish());

  test('总体进度包含当前大文件内部进度，而不是只看完成文件数', () {
    final tm = TransferManager.instance;
    tm.begin('import', '开始');
    tm.update(0, 2, 'big.zip', '读取 big.zip');
    expect(tm.progress, 0);
    tm.updateCurrentProgress(50, 100, '读取 big.zip 50%');
    expect(tm.progress, closeTo(0.25, 0.0001));
    tm.update(1, 2, 'small.pdf', '导入 small.pdf');
    expect(tm.progress, closeTo(0.5, 0.0001));
    tm.updateCurrentProgress(1, 1, '导入 small.pdf 100%');
    expect(tm.progress, 1);
  });

  test('请求停止后标记取消，finish 后释放占用状态', () {
    final tm = TransferManager.instance;
    tm.begin('import', '开始');
    expect(tm.isCancelRequested, isFalse);
    tm.requestCancel();
    expect(tm.isCancelRequested, isTrue);
    expect(tm.message, contains('停止'));
    tm.finish();
    expect(tm.isActive, isFalse);
    expect(tm.isCancelRequested, isFalse);
  });
}
