import 'dart:async';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import '../../core/utils/transfer_manager.dart';
import '../../core/utils/zip_importer.dart';
import '../../core/utils/comic_manager.dart';
import 'import_progress_dialog.dart';
import 'transfer_progress_dialog.dart';

/// 选择文件并批量导入（首页空状态 / 我的页共用）
///
/// 支持 ZIP / CBZ / EPUB / PDF / TXT 多选导入，展示进度弹窗；
/// 弹窗可点击「后台运行」或关闭，导入继续在后台执行，之后可再次点击
/// 「导入文件」或到设置 → 传输进度查看实时进度。
///
/// - [onImportStarted] 在选中文件、真正开始导入时调用
/// - [onImportEnded] 在导入流程结束（成功或异常）时调用
Future<void> pickAndImportFiles(
  BuildContext context, {
  VoidCallback? onImportStarted,
  VoidCallback? onImportEnded,
}) async {
  final comicManager = ComicManager();
  if (comicManager.isImporting || TransferManager.instance.isActive) {
    showTransferProgressDialog(context);
    return;
  }

  FilePickerResult? picked;
  try {
    picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['zip', 'cbz', 'epub', 'pdf', 'txt'],
      allowMultiple: true,
    );
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('无法打开文件选择器：$e')));
    }
    return;
  }
  if (picked == null || picked.files.isEmpty) return;

  final files = picked.files
      .map((f) => f.path)
      .where((p) => p != null)
      .cast<String>()
      .toList();
  if (files.isEmpty || !context.mounted) return;

  onImportStarted?.call();

  final progressController = StreamController<ImportProgress>.broadcast();
  // 记录进度对话框是否还开着（后台运行/外部关闭后为 false）
  var dialogOpen = true;
  var importDone = false;
  showImportProgressDialog(
    context,
    controller: progressController,
    title: '正在导入文件',
    onDialogClosed: () {
      dialogOpen = false;
      // 用户主动关闭（后台运行）：提示任务仍在后台继续
      if (!importDone && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已转入后台导入，可在「设置 → 传输进度」查看')),
        );
      }
    },
  );

  try {
    final result = await comicManager.importPaths(
      files,
      onProgress: (progress) {
        progressController.add(progress);
      },
    );
    importDone = true;

    if (!context.mounted) return;

    // 只在进度对话框还开着时关闭它，避免误关当前页面
    if (dialogOpen) {
      if (Navigator.of(context, rootNavigator: true).canPop()) {
        Navigator.of(context, rootNavigator: true).pop();
      }
      dialogOpen = false;
    }

    final msg = result.errors.isEmpty
        ? '成功导入 ${result.success} 个文件'
        : '成功导入 ${result.success} 个，失败 ${result.errors.length} 个\n${result.errors.join('\n')}';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg, maxLines: 5),
        duration: const Duration(seconds: 4),
      ),
    );
  } catch (e) {
    importDone = true;
    if (context.mounted) {
      if (dialogOpen) {
        if (Navigator.of(context, rootNavigator: true).canPop()) {
          Navigator.of(context, rootNavigator: true).pop();
        }
        dialogOpen = false;
      }
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('导入失败：$e')));
    }
  } finally {
    await progressController.close();
    onImportEnded?.call();
  }
}
