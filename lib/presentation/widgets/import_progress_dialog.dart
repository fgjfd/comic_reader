import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/utils/transfer_manager.dart';
import '../../core/utils/zip_importer.dart';

/// 展示导入进度对话框（可后台运行）
///
/// 弹窗监听 [controller] 的进度流实时更新进度条与消息；
/// - 用户可点"后台运行"或点击外部关闭弹窗，导入继续在后台执行，
///   之后可通过设置 → 传输进度 查看实时进度。
/// - 调用方负责在导入完成后关闭 controller 并 `Navigator.pop` 关闭弹窗。
void showImportProgressDialog(
  BuildContext context, {
  required StreamController<ImportProgress> controller,
  String title = '正在导入',
  VoidCallback? onDialogClosed,
}) {
  showDialog(
    context: context,
    // 允许点击外部关闭（转入后台继续导入）
    barrierDismissible: true,
    builder: (BuildContext context) {
      return PopScope(
        canPop: true,
        onPopInvokedWithResult: (didPop, result) {
          // 用户关闭对话框（后台运行 / 点击外部 / 返回键）→ 通知调用方
          if (didPop) onDialogClosed?.call();
        },
        child: AlertDialog(
          title: Text(title),
          content: StreamBuilder<ImportProgress>(
            stream: controller.stream,
            initialData: ImportProgress(
              stage: '准备',
              current: 0,
              total: 100,
              message: '准备导入...',
            ),
            builder: (context, snapshot) {
              final progress = snapshot.data;
              final percentage = progress?.percentage ?? 0.0;
              final message = progress?.message ?? '准备导入...';

              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  LinearProgressIndicator(
                    value: percentage,
                    backgroundColor: Colors.grey[300],
                    valueColor: const AlwaysStoppedAnimation<Color>(
                      Colors.blue,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    message,
                    style: const TextStyle(fontSize: 14),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '${(percentage * 100).toInt()}%',
                    style: const TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    '点击「后台运行」或关闭弹窗后，导入会在后台继续；\n可在「设置 → 传输进度」或再次点击「导入文件」查看',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 11,
                      color: Colors.grey,
                      height: 1.4,
                    ),
                  ),
                ],
              );
            },
          ),
          actions: [
            ListenableBuilder(
              listenable: TransferManager.instance,
              builder: (context, _) {
                final cancelled =
                    TransferManager.instance.isCancelRequested;
                return TextButton(
                  onPressed: cancelled
                      ? null
                      : () => TransferManager.instance.requestCancel(),
                  style: TextButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.error,
                  ),
                  child: Text(cancelled ? '正在停止…' : '停止导入'),
                );
              },
            ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('后台运行'),
            ),
          ],
        ),
      );
    },
  );
}
