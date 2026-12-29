import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'app_config.dart';

/// 应用统一存储路径。
///
/// 所有应用元数据（书库、设置、阅读进度、书签、导入的站点脚本等）
/// 统一放在应用文档根目录；漫画默认下载在 `<根目录>/comics`。
/// 用户可在设置中把之后的漫画下载改到其他文件夹。
class StoragePaths {
  StoragePaths._();

  static const String comicsDirName = 'comics';
  static const String configFileName = 'app_config.json';
  static const String tasksFileName = 'download_tasks.json';
  static const String comicsFileName = 'comics.json';

  static const MethodChannel _storageChannel = MethodChannel(
    'com.example.comic/storage',
  );

  /// Android 11+ 选择共享存储目录需要「所有文件访问权限」；其它平台直接视为已授权。
  static Future<bool> hasManageStoragePermission() async {
    try {
      return await _storageChannel.invokeMethod<bool>('hasManageStorage') ?? true;
    } catch (_) {
      return true;
    }
  }

  /// 打开系统授权页；返回 true 表示已授权，false 表示已跳转授权页（需用户返回后重试）。
  static Future<bool> requestManageStoragePermission() async {
    try {
      return await _storageChannel.invokeMethod<bool>('requestManageStorage') ??
          true;
    } catch (_) {
      return true;
    }
  }

  static Future<Directory> appRoot() async {
    final dir = await getApplicationDocumentsDirectory();
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  static Future<String> appRootPath() async => (await appRoot()).path;

  static Future<Directory> defaultDownloadDir() async {
    final root = await appRoot();
    return Directory(p.join(root.path, comicsDirName));
  }

  static Future<String> defaultDownloadPath() async =>
      (await defaultDownloadDir()).path;

  /// 当前生效的漫画下载目录；未自定义时就是默认目录。
  static Future<Directory> downloadDir({bool create = true}) async {
    final custom = AppConfig().downloadPath?.trim() ?? '';
    final dir = custom.isNotEmpty
        ? Directory(custom)
        : await defaultDownloadDir();
    if (create && !await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  static Future<String> currentDownloadPath() async =>
      p.normalize((await downloadDir(create: false)).path);

  static Future<String> normalize(String path) async =>
      p.normalize(path.trim());

  /// 校验用户选择的自定义下载目录，返回 null 表示可用。
  static Future<String?> validateDownloadDir(String path) async {
    final trimmed = path.trim();
    if (trimmed.isEmpty) return '目录路径不能为空';
    final rootPath = p.normalize(await appRootPath());
    final normalized = p.normalize(trimmed);
    if (normalized == rootPath) {
      return '请不要选择应用数据根目录本身，请选择其子文件夹或其他文件夹';
    }
    try {
      final dir = Directory(normalized);
      if (!await dir.exists()) await dir.create(recursive: true);
      final probe = File(
        p.join(
          normalized,
          '.jingyue_write_test_${DateTime.now().microsecondsSinceEpoch}',
        ),
      );
      await probe.writeAsString('ok', flush: true);
      if (await probe.exists()) await probe.delete();
      return null;
    } catch (e) {
      return '目录不可写：$e';
    }
  }

  static Future<void> clearDirectoryContents(Directory dir) async {
    if (!await dir.exists()) return;
    await for (final entity in dir.list(followLinks: false)) {
      try {
        await entity.delete(recursive: true);
      } catch (_) {}
    }
  }

  /// 清空 {root} 下所有应用文件以及自定义下载目录中由本应用管理的漫画目录。
  ///
  /// 仅删除 [managedDownloadNames] 中列出的目录，避免用户选择公共下载目录时误删其他文件。
  static Future<void> clearAllAppFiles({
    String? customDownloadPath,
    Iterable<String> extraDownloadPaths = const [],
    Set<String> managedDownloadNames = const {},
  }) async {
    final root = await appRoot();
    final rootPath = p.normalize(root.path);
    final defaultComics = p.normalize(p.join(rootPath, comicsDirName));
    final candidateDirs = <String>{
      if (customDownloadPath != null && customDownloadPath.trim().isNotEmpty)
        p.normalize(customDownloadPath.trim()),
      for (final path in extraDownloadPaths)
        if (path.trim().isNotEmpty) p.normalize(path.trim()),
    };
    for (final dirPath in candidateDirs) {
      if (dirPath == rootPath || dirPath == defaultComics) continue;
      if (p.isWithin(rootPath, dirPath)) continue;
      final customDir = Directory(dirPath);
      if (!await customDir.exists()) continue;
      for (final name in managedDownloadNames) {
        if (name.isEmpty) continue;
        final target = Directory(p.join(customDir.path, name));
        if (await target.exists()) {
          try {
            await target.delete(recursive: true);
          } catch (_) {}
        }
      }
    }
    await clearDirectoryContents(root);
  }
}
