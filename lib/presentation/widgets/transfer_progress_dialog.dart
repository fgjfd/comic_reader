import 'package:flutter/material.dart';

import '../../core/themes/theme_controller.dart';
import '../../core/utils/transfer_manager.dart';

/// 展示当前后台传输任务进度（导入任务等）。
///
/// 导入弹窗点击「后台运行」后，导入仍在后台继续；
/// 可在「我的 → 导入文件」或「设置 → 传输进度」再次打开本弹窗查看。
void showTransferProgressDialog(BuildContext context) {
  final c = ThemeController().colors;
  showDialog<void>(
    context: context,
    builder: (context) {
      return ListenableBuilder(
        listenable: TransferManager.instance,
        builder: (context, _) {
          final tm = TransferManager.instance;
          final typeName = switch (tm.taskType) {
            'import' => '导入',
            'restore' => '恢复',
            _ => '',
          };
          return AlertDialog(
            title: Text(typeName.isEmpty ? '传输进度' : '$typeName进度'),
            content: tm.isActive
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      LinearProgressIndicator(value: tm.progress),
                      const SizedBox(height: 12),
                      Text(
                        '${(tm.progress * 100).round()}%  '
                        '(${tm.done}/${tm.total})',
                        style: TextStyle(fontSize: 14, color: c.primaryText),
                      ),
                      if (tm.current.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          '正在处理：${tm.current}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            color: c.secondaryText,
                          ),
                        ),
                      ],
                      if (tm.message.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          tm.message,
                          style: TextStyle(
                            fontSize: 12,
                            color: c.secondaryText,
                          ),
                        ),
                      ],
                      if (tm.isCancelRequested) ...[
                        const SizedBox(height: 8),
                        Text(
                          '正在停止当前导入，请稍候…',
                          style: TextStyle(
                            fontSize: 12,
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ],
                    ],
                  )
                : Text('当前没有进行中的任务', style: TextStyle(color: c.secondaryText)),
            actions: [
              if (tm.isActive)
                TextButton(
                  onPressed: tm.isCancelRequested
                      ? null
                      : () => tm.requestCancel(),
                  style: TextButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.error,
                  ),
                  child: Text(tm.isCancelRequested ? '正在停止…' : '停止导入'),
                ),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('关闭'),
              ),
            ],
          );
        },
      );
    },
  );
}
