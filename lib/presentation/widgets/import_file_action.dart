import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/utils/comic_manager.dart';
import '../../core/utils/import_file_picker.dart';
import '../../core/utils/transfer_manager.dart';
import '../../core/utils/zip_importer.dart';
import 'import_progress_dialog.dart';
import 'transfer_progress_dialog.dart';

/// 选择文件并批量导入（首页空状态 / 我的页共用）
///
/// Android 上使用原生 SAF 选择器直接选择任意大小文件（支持 >3GB），
/// 选中后分块流式复制到缓存并实时上报复制/解析/解压进度；
/// 导入过程中可点击「停止导入」，停止后释放占用状态，可立即重新导入。
Future<void> pickAndImportFiles(
  BuildContext context, {
  VoidCallback? onImportStarted,
  VoidCallback? onImportEnded,
}) async {
  final comicManager = ComicManager();
  final tm = TransferManager.instance;
  if (comicManager.isImporting || tm.isActive) {
    showTransferProgressDialog(context);
    return;
  }

  List<PickedImportFile> picked;
  try {
    picked = await ImportFilePickerService.pickFiles();
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('无法打开文件选择器：$e')));
    }
    return;
  }
  if (picked.isEmpty) return;
  final files = picked
      .where((f) => ImportFilePickerService.isSupported(f.name))
      .toList();
  if (files.isEmpty) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('仅支持 ZIP / CBZ / EPUB / PDF / TXT 文件')),
      );
    }
    return;
  }

  onImportStarted?.call();

  final progressController = StreamController<ImportProgress>.broadcast();
  var dialogOpen = true;
  var importDone = false;
  showImportProgressDialog(
    context,
    controller: progressController,
    title: '正在导入文件',
    onDialogClosed: () {
      dialogOpen = false;
      if (!importDone && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已转入后台导入，可在「设置 → 传输进度」查看')),
        );
      }
    },
  );

  final copiedCachePaths = <String>[];
  void onTransferChanged() {
    // 用户请求停止时，立即终止正在进行的原生大文件复制
    if (tm.isCancelRequested) {
      unawaited(ImportFilePickerService.cancelCopy());
    }
  }

  tm.addListener(onTransferChanged);
  tm.begin('import', '准备读取文件…');
  tm.update(0, files.length, '', '准备读取文件…');

  try {
    final paths = <String>[];
    for (var i = 0; i < files.length; i++) {
      if (tm.isCancelRequested) throw const ImportCancelledException();
      final file = files[i];
      tm.update(
        i,
        files.length,
        file.name,
        '正在读取文件 (${i + 1}/${files.length}) ${file.name}',
      );
      progressController.add(
        ImportProgress(
          stage: '读取文件',
          current: i,
          total: files.length,
          message: '正在读取文件 (${i + 1}/${files.length}) ${file.name}',
        ),
      );

      if (file.path != null && file.path!.isNotEmpty) {
        paths.add(file.path!);
        tm.updateCurrentProgress(1, 1, '已读取 ${file.name}');
        continue;
      }

      ImportFilePickerService.setCopyProgressHandler((copied, total, name) {
        final totalBytes = total > 0 ? total : (file.size > 0 ? file.size : 0);
        final progressMessage = totalBytes > 0
            ? '正在读取 $name（${_formatBytes(copied)}/${_formatBytes(totalBytes)}）'
            : '正在读取 $name（${_formatBytes(copied)}）';
        progressController.add(
          ImportProgress(
            stage: '读取文件',
            current: totalBytes > 0 ? copied : 0,
            total: totalBytes > 0 ? totalBytes : 100,
            message: progressMessage,
          ),
        );
        tm.updateCurrentProgress(
          totalBytes > 0 ? copied : 0,
          totalBytes > 0 ? totalBytes : 0,
          progressMessage,
        );
      });

      final cachedPath = await ImportFilePickerService.copyContentToCache(file);
      ImportFilePickerService.setCopyProgressHandler(null);
      copiedCachePaths.add(cachedPath);
      paths.add(cachedPath);
      if (tm.isCancelRequested) throw const ImportCancelledException();
      tm.updateCurrentProgress(1, 1, '已读取 ${file.name}');
    }
    ImportFilePickerService.setCopyProgressHandler(null);
    if (tm.isCancelRequested) throw const ImportCancelledException();

    progressController.add(
      ImportProgress(
        stage: '导入',
        current: 0,
        total: 1,
        message: '文件读取完成，开始解析导入…',
      ),
    );

    final result = await comicManager.importPaths(
      paths,
      manageTransfer: false,
      onProgress: (progress) {
        progressController.add(progress);
      },
    );
    importDone = true;

    if (!context.mounted) return;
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
  } on ImportCancelledException {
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
      ).showSnackBar(const SnackBar(content: Text('已停止导入')));
    }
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
    ImportFilePickerService.setCopyProgressHandler(null);
    tm.removeListener(onTransferChanged);
    for (final path in copiedCachePaths) {
      try {
        final file = File(path);
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
    if (tm.taskType == 'import') tm.finish();
    await progressController.close();
    onImportEnded?.call();
  }
}

String _formatBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) {
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
  return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
}
