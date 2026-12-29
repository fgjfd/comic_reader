import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../sources/source_cache.dart';
import '../sources/source_registry.dart';
import 'app_config.dart';
import 'comic_manager.dart';
import 'download_manager.dart';
import 'group_manager.dart';
import 'online_reading_manager.dart';
import 'storage_paths.dart';

/// 统一清理本应用的全部站点数据与软件数据。
class AppDataManager {
  AppDataManager._();

  static Future<void> clearAllData() async {
    final root = await StoragePaths.appRoot();
    final rootPath = p.normalize(root.path);
    final managedNames = <String>{};
    final downloadDirs = <String>{};

    // 1. 先收集自定义下载目录中由本应用创建的目录名，防止误删用户其它文件。
    for (final task in DownloadManager.instance.tasks) {
      if (task.comicDirName.trim().isNotEmpty) {
        managedNames.add(task.comicDirName.trim());
      }
      if (task.downloadDir.trim().isNotEmpty) {
        downloadDirs.add(task.downloadDir.trim());
      }
    }
    try {
      final comicsFile = File(p.join(rootPath, StoragePaths.comicsFileName));
      if (await comicsFile.exists()) {
        final decoded = jsonDecode(await comicsFile.readAsString());
        if (decoded is List) {
          for (final item in decoded) {
            if (item is! Map) continue;
            if (item['sourceId'] == null && item['sourceComicId'] == null) {
              continue;
            }
            final name = item['name']?.toString().trim() ?? '';
            if (name.isNotEmpty) managedNames.add(name);
          }
        }
      }
    } catch (_) {}
    try {
      final tasksFile = File(p.join(rootPath, StoragePaths.tasksFileName));
      if (await tasksFile.exists()) {
        final decoded = jsonDecode(await tasksFile.readAsString());
        if (decoded is List) {
          for (final item in decoded) {
            if (item is! Map) continue;
            final name = item['comicDirName']?.toString().trim() ?? '';
            if (name.isNotEmpty) managedNames.add(name);
            final dir = item['downloadDir']?.toString().trim() ?? '';
            if (dir.isNotEmpty) downloadDirs.add(dir);
          }
        }
      }
    } catch (_) {}

    final customDownloadPath = AppConfig().downloadPath;

    // 2. 停止并清空下载队列，防止清理时后台任务继续写入。
    await DownloadManager.instance.clearAllForDataClear();

    // 3. 删除统一数据目录内全部文件，以及自定义下载目录中由本应用管理的漫画目录。
    await StoragePaths.clearAllAppFiles(
      customDownloadPath: customDownloadPath,
      extraDownloadPaths: downloadDirs,
      managedDownloadNames: managedNames,
    );

    // 4. 重置内存状态。
    AppConfig().resetToDefaultsInMemory();
    ComicManager().resetAfterDataClear();
    GroupManager().resetAfterDataClear();
    OnlineReadingManager.instance.clearAllData();
    await SourceCache.clearAll();
    await SourceRegistry.reload();
  }
}
