import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../models/comic_model.dart';
import '../services/comic_service.dart';
import 'zip_importer.dart';
import 'epub_importer.dart';
import 'pdf_importer.dart';
import 'txt_importer.dart';
import 'app_config.dart';
import 'transfer_manager.dart';
import 'bookmark_manager.dart';
import 'group_manager.dart';
import 'online_reading_manager.dart';

/// 批量导入结果统计
class BatchImportResult {
  int success = 0;
  final List<String> errors = [];

  bool get hasErrors => errors.isNotEmpty;
}

class ComicManager {
  static final ComicManager _instance = ComicManager._internal();
  List<Comic> comics = [];
  bool isLoading = false;
  bool isImporting = false;
  final BookmarkManager bookmarkManager = BookmarkManager();
  final GroupManager groupManager = GroupManager();

  /// 书架内容变更通知（删除/合并/阅读进度变化等），供历史页、主页等刷新。
  final ValueNotifier<int> libraryRevision = ValueNotifier<int>(0);

  void _notifyLibraryChanged() {
    libraryRevision.value++;
  }

  /// 是否已从磁盘加载过漫画列表。
  /// 漫画的增删改都会直接修改内存中的 [comics] 并写盘，
  /// 因此首次加载后内存列表即为最新数据，无需每次打开书架都重读整个 comics.json。
  bool _loadedFromDisk = false;

  factory ComicManager() {
    return _instance;
  }

  ComicManager._internal();

  Future<List<Comic>> loadComics({bool forceRefresh = false}) async {
    if (!forceRefresh && _loadedFromDisk) {
      return comics;
    }

    isLoading = true;
    try {
      comics = await ComicService.loadComics();
      _loadedFromDisk = true;
    } catch (e) {
      debugPrint('加载漫画失败: $e');
      comics = [];
    } finally {
      isLoading = false;
    }
    return comics;
  }

  Future<void> saveComics() async {
    try {
      await ComicService.saveComics(comics);
    } catch (e) {
      debugPrint('保存漫画失败: $e');
    }
  }

  Future<void> addComic(Comic comic) async {
    try {
      comics.add(comic);
      await saveComics();
      _notifyLibraryChanged();
    } catch (e) {
      debugPrint('添加漫画失败: $e');
    }
  }

  /// 查找由在线源下载生成的漫画（本地导入的漫画没有 sourceId，不会匹配）。
  Future<Comic?> findDownloadedComic({
    required String sourceId,
    required String comicId,
  }) async {
    await loadComics();
    if (sourceId.isEmpty || comicId.isEmpty) return null;
    for (final comic in comics) {
      if (comic.type == 'comic' &&
          comic.sourceId == sourceId &&
          comic.sourceComicId == comicId) {
        return comic;
      }
    }
    return null;
  }

  /// 按已保存书名查找下载漫画（仅匹配带下载来源信息的书，不影响本地导入漫画）。
  Future<Comic?> findSameNameDownloadedComic(String title) async {
    await loadComics();
    final normalized = title.trim();
    if (normalized.isEmpty) return null;
    for (final comic in comics) {
      if (comic.type == 'comic' &&
          comic.sourceId != null &&
          comic.sourceComicId != null &&
          comic.name.trim() == normalized) {
        return comic;
      }
    }
    return null;
  }

  /// 仅更新内存中的下载漫画（不立即写盘）；下载器随后按需保存。
  Future<int> upsertDownloadedComic(Comic comic, {String? existingName}) async {
    await loadComics();
    final index = comics.indexWhere(
      (c) =>
          c.type == 'comic' &&
          comic.sourceId != null &&
          comic.sourceComicId != null &&
          ((c.sourceId == comic.sourceId &&
                  c.sourceComicId == comic.sourceComicId) ||
              (existingName != null &&
                  c.name == existingName &&
                  c.sourceId != null &&
                  c.sourceComicId != null)),
    );
    if (index >= 0) {
      comics[index] = comic;
      return index;
    }
    comics.add(comic);
    return comics.length - 1;
  }

  Future<void> saveComic(Comic comic) async {
    try {
      comics.add(comic);
      await saveComics();
      _notifyLibraryChanged();
    } catch (e) {
      debugPrint('保存漫画失败: $e');
    }
  }

  Future<void> removeComic(int index) async {
    if (index < 0 || index >= comics.length) return;
    final removed = comics[index];
    try {
      final comicName = removed.name;
      await ComicService.deleteComic(comics, index);
      await saveComics();
      await bookmarkManager.deleteComicBookmarks(comicName);
      // 与批量删除行为一致：从所有自定义分组中移除引用（防止悬空）
      await groupManager.removeComicsFromAllGroups([comicName]);
      // 同步删除在线阅读历史/收藏中对应的记录
      await OnlineReadingManager.instance.removeForComic(
        sourceId: removed.sourceId,
        comicId: removed.sourceComicId,
        title: removed.name,
      );
    } catch (e) {
      debugPrint('删除漫画失败: $e');
    } finally {
      _notifyLibraryChanged();
    }
  }

  /// 批量删除漫画（管理模式多选删除用）
  ///
  /// [indices] 为要删除的书在 [comics] 中的索引，可乱序；
  /// 删除后统一写盘一次，并清理书签与自定义分组引用。
  /// 判断一本书是否已读完（手动状态优先，否则按自动 95% 规则）
  ///
  /// - status == 'finished' → 已读完；status == 'reading' → 阅读中（永不显示）
  /// - 未手动标记：最后一章且进度 ≥95%（图集 95% 位置 / PDF·EPUB ≥95 / TXT ≥9500）
  static bool isFinished(
    Comic comic, {
    String? status,
    required int chapter,
    required int image,
  }) {
    if (comic.chapters.isEmpty) return false;
    final last = comic.chapters.last;
    if (status == 'finished') return true;
    if (status == 'reading') return false;
    if (chapter < last.number) return false;
    if (comic.isTxt) return image >= 9500;
    if (comic.isPdf || comic.isEpub) return image >= 95;
    return last.images.isNotEmpty &&
        image >= ((last.images.length - 1) * 0.95).floor();
  }

  /// 手动设置阅读状态：'finished' = 阅读完毕，'reading' = 阅读中
  Future<void> setReadingStatus(String comicName, String status) async {
    try {
      await ComicService.saveReadingStatus(comicName, status);
      _notifyLibraryChanged();
    } catch (e) {
      debugPrint('设置阅读状态失败: $e');
    }
  }

  /// 读取手动阅读状态（null = 未手动标记，按自动规则判定）
  Future<String?> loadReadingStatus(String comicName) async {
    return ComicService.loadReadingStatus(comicName);
  }

  Future<void> removeComics(List<int> indices) async {
    if (indices.isEmpty) return;
    // 从大到小删除，避免索引漂移
    final sorted = List<int>.from(indices)..sort((a, b) => b.compareTo(a));
    final names = <String>[];
    final removedComics = <Comic>[];
    try {
      for (final i in sorted) {
        if (i >= 0 && i < comics.length) {
          names.add(comics[i].name);
          removedComics.add(comics[i]);
          comics.removeAt(i);
        }
      }
      if (names.isEmpty) return;
      await saveComics();
      for (final name in names) {
        await bookmarkManager.deleteComicBookmarks(name);
      }
      await groupManager.removeComicsFromAllGroups(names);
      for (final comic in removedComics) {
        await OnlineReadingManager.instance.removeForComic(
          sourceId: comic.sourceId,
          comicId: comic.sourceComicId,
          title: comic.name,
        );
      }
    } catch (e) {
      debugPrint('批量删除漫画失败: $e');
    } finally {
      _notifyLibraryChanged();
    }
  }

  Future<Comic> removeChapter(int comicIndex, int chapterIndex) async {
    if (comicIndex >= 0 && comicIndex < comics.length) {
      try {
        Comic comic = comics[comicIndex];
        int deletedChapterNumber = comic.chapters[chapterIndex].number;

        Comic updatedComic = await ComicService.deleteChapter(
          comics,
          comicIndex,
          chapterIndex,
        );
        comics[comicIndex] = updatedComic;
        await saveComics();

        await _updateBookmarksAfterChapterDelete(
          comic.name,
          deletedChapterNumber,
          updatedComic,
        );
        _notifyLibraryChanged();

        return updatedComic;
      } catch (e) {
        debugPrint('删除章节失败: $e');
        return comics[comicIndex];
      }
    }
    return comics[comicIndex];
  }

  Future<void> _updateBookmarksAfterChapterDelete(
    String comicName,
    int deletedChapterNumber,
    Comic updatedComic,
  ) async {
    try {
      List<Bookmark> bookmarks = await bookmarkManager.loadBookmarks(comicName);
      List<Bookmark> updatedBookmarks = [];

      for (var bookmark in bookmarks) {
        if (bookmark.chapterNumber == deletedChapterNumber) {
          if (updatedComic.chapters.isNotEmpty) {
            int newChapterNumber = updatedComic.chapters.first.number;
            int newImagePosition = 0;

            updatedBookmarks.add(
              Bookmark(
                chapterNumber: newChapterNumber,
                imagePosition: newImagePosition,
                name: bookmark.isAuto
                    ? '最近阅读: 第 $newChapterNumber 章 - 图片 1'
                    : bookmark.name,
                createdAt: bookmark.createdAt,
                isAuto: bookmark.isAuto,
              ),
            );
          }
        } else {
          updatedBookmarks.add(bookmark);
        }
      }

      await bookmarkManager.deleteComicBookmarks(comicName);
      for (var bookmark in updatedBookmarks) {
        await bookmarkManager.saveBookmark(comicName, bookmark);
      }
    } catch (e) {
      debugPrint('更新书签失败: $e');
    }
  }

  Future<void> saveReadingProgress(
    String comicName,
    int chapterNumber,
    int imageIndex, {
    double imageOffset = 0.0,
    int? pageIndex,
  }) async {
    try {
      await ComicService.saveReadingProgress(
        comicName,
        chapterNumber,
        imageIndex,
        imageOffset: imageOffset,
        pageIndex: pageIndex,
      );
      _notifyLibraryChanged();
    } catch (e) {
      debugPrint('保存阅读进度失败: $e');
    }
  }

  /// 一键清空本地阅读历史（进度 + 自动书签；保留书架漫画与手动书签）
  Future<void> clearHistory() async {
    await ComicService.clearAllReadingProgress();
    await bookmarkManager.clearAutoBookmarks();
    _notifyLibraryChanged();
  }

  Future<Map<String, dynamic>?> loadReadingProgress(String comicName) async {
    try {
      return await ComicService.loadReadingProgress(comicName);
    } catch (e) {
      debugPrint('加载阅读进度失败: $e');
      return null;
    }
  }

  /// 加载全部阅读进度（含最近阅读时间），用于主页"最近阅读"栏
  Future<List<ReadingProgressEntry>> loadAllReadingProgress() async {
    try {
      return await ComicService.loadAllReadingProgress();
    } catch (e) {
      debugPrint('加载全部阅读进度失败: $e');
      return [];
    }
  }

  /// 修改漫画名称：重命名磁盘目录、章节/图片路径、阅读进度 key 与书签文件
  Future<void> renameComic(int index, String newName) async {
    if (index < 0 || index >= comics.length) return;
    final oldName = comics[index].name;
    final trimmed = newName.trim();
    if (trimmed.isEmpty || trimmed == oldName) return;

    // 检查新名称是否与现有漫画冲突
    final conflict = comics.any(
      (c) => c.name == trimmed && !identical(c, comics[index]),
    );
    if (conflict) {
      throw Exception('已有同名漫画: $trimmed');
    }

    try {
      // 1. 重命名磁盘目录（默认 comics/<name>/，自定义下载目录同样按实际所在目录处理）
      final appDir = await getApplicationDocumentsDirectory();
      final comicsDir = Directory(
        '${appDir.path}${Platform.pathSeparator}comics',
      );
      final resolvedDir = _resolveComicDir(comics[index]);
      final oldDir =
          resolvedDir ??
          Directory('${comicsDir.path}${Platform.pathSeparator}$oldName');
      final newDir = Directory(
        '${oldDir.parent.path}${Platform.pathSeparator}$trimmed',
      );
      if (oldDir.existsSync() && !newDir.existsSync()) {
        await oldDir.rename(newDir.path);
      }

      // 2. 更新内存中的章节/图片路径与封面路径
      final oldPrefix = oldDir.path;
      final newPrefix = newDir.path;
      final Comic oldComic = comics[index];
      final List<Chapter> newChapters = oldComic.chapters.map((ch) {
        return Chapter(
          ch.number,
          _replacePathPrefix(ch.path, oldPrefix, newPrefix),
          ch.images
              .map(
                (img) => ComicImage(
                  _replacePathPrefix(img.path, oldPrefix, newPrefix),
                  img.originalWidth,
                  img.originalHeight,
                  img.positionInChapter,
                ),
              )
              .toList(),
          title: ch.title,
          sourceChapterId: ch.sourceChapterId,
        );
      }).toList();

      final Comic newComic = Comic(
        trimmed,
        newChapters,
        originalChapterCount: oldComic.originalChapterCount,
        coverImagePath: oldComic.coverImagePath != null
            ? _replacePathPrefix(oldComic.coverImagePath!, oldPrefix, newPrefix)
            : null,
        type: oldComic.type,
        sourceId: oldComic.sourceId,
        sourceComicId: oldComic.sourceComicId,
        sourceName: oldComic.sourceName,
      );
      comics[index] = newComic;
      await saveComics();

      // 3. 迁移阅读进度与书签
      await ComicService.renameProgressKey(oldName, trimmed);
      await bookmarkManager.renameComicBookmarks(oldName, trimmed);
      // 4. 同步自定义分组中的名称
      await groupManager.renameComicInGroups(oldName, trimmed);
      _notifyLibraryChanged();
    } catch (e) {
      debugPrint('重命名漫画失败: $e');
      throw Exception('重命名失败: $e');
    }
  }

  /// 根据漫画章节/封面路径反推出其所在漫画目录（兼容自定义下载目录）。
  Directory? _resolveComicDir(Comic comic) {
    final rawPaths = <String>[
      if (comic.coverImagePath?.isNotEmpty == true) comic.coverImagePath!,
      for (final chapter in comic.chapters) ...[
        if (chapter.path.isNotEmpty) chapter.path,
        for (final image in chapter.images)
          if (image.path.isNotEmpty) image.path,
      ],
    ];
    final sep = Platform.pathSeparator;
    final marker = '${sep}chapters$sep';
    for (final raw in rawPaths) {
      final normalized = p.normalize(raw);
      final index = normalized.indexOf(marker);
      if (index > 0) {
        final dir = Directory(normalized.substring(0, index));
        if (dir.existsSync()) return dir;
      }
      if (normalized.endsWith('${sep}chapters')) {
        final dir = Directory(
          normalized.substring(0, normalized.length - '${sep}chapters'.length),
        );
        if (dir.existsSync()) return dir;
      }
    }
    return null;
  }

  /// 替换路径前缀（用于目录重命名后同步章节/图片/封面路径）
  String _replacePathPrefix(String path, String oldPrefix, String newPrefix) {
    if (path.startsWith(oldPrefix)) {
      return newPrefix + path.substring(oldPrefix.length);
    }
    return path;
  }

  /// 修改漫画封面：将用户选择的图片复制到应用漫画目录并更新记录
  Future<void> updateComicCover(int index, String sourcePath) async {
    if (index < 0 || index >= comics.length) return;
    final Comic comic = comics[index];
    try {
      final appDir = await getApplicationDocumentsDirectory();
      final comicDir =
          _resolveComicDir(comic) ??
          Directory(
            '${appDir.path}${Platform.pathSeparator}comics${Platform.pathSeparator}${comic.name}',
          );
      if (!comicDir.existsSync()) {
        comicDir.createSync(recursive: true);
      }

      // 复制为带时间戳的文件名：路径每次变化，Flutter 图片缓存
      // （FileImage/ResizeImage）key 随之变化，更新后立即显示新封面，
      // 无需手动刷新或驱逐缓存
      final ext = sourcePath.contains('.')
          ? sourcePath.substring(sourcePath.lastIndexOf('.') + 1).toLowerCase()
          : 'jpg';
      final targetPath =
          '${comicDir.path}${Platform.pathSeparator}cover_${DateTime.now().millisecondsSinceEpoch}.$ext';
      final sourceFile = File(sourcePath);
      if (!sourceFile.existsSync()) {
        throw Exception('图片文件不存在');
      }
      await sourceFile.copy(targetPath);

      // 清理旧的封面文件（cover.* 或 cover_*），避免残留
      try {
        if (comic.coverImagePath != null &&
            comic.coverImagePath!.startsWith(comicDir.path) &&
            comic.coverImagePath! != targetPath) {
          final old = File(comic.coverImagePath!);
          if (old.existsSync()) {
            old.deleteSync();
          }
        }
      } catch (e) {
        debugPrint('清理旧封面失败: $e');
      }

      final Comic newComic = Comic(
        comic.name,
        comic.chapters,
        originalChapterCount: comic.originalChapterCount,
        coverImagePath: targetPath,
        type: comic.type,
        sourceId: comic.sourceId,
        sourceComicId: comic.sourceComicId,
        sourceName: comic.sourceName,
      );
      comics[index] = newComic;
      await saveComics();
      _notifyLibraryChanged();
    } catch (e) {
      debugPrint('更新封面失败: $e');
      throw Exception('更新封面失败: $e');
    }
  }

  Future<Comic?> importZip() async {
    if (isImporting) return null;
    isImporting = true;
    try {
      Comic? newComic = await ZipImporter.importZip(comics);
      if (newComic != null) {
        await addComic(newComic);
      }
      return newComic;
    } catch (e) {
      debugPrint('导入压缩包失败: $e');
      throw e;
    } finally {
      isImporting = false;
    }
  }

  /// 导入 EPUB 电子书（文本型 -> type=epub；漫画型 -> type=comic）
  Future<Comic?> importEpub() async {
    if (isImporting) return null;
    isImporting = true;
    try {
      Comic? newComic = await EpubImporter.importEpub(comics);
      if (newComic != null) {
        await addComic(newComic);
      }
      return newComic;
    } catch (e) {
      debugPrint('导入电子书失败: $e');
      throw e;
    } finally {
      isImporting = false;
    }
  }

  /// 批量导入一组文件路径（PDF 单独成批，其余类型并发导入）
  ///
  /// 文件选择器（多选）与文件浏览页（勾选导入）共用：
  /// - PDF 文件每个生成一部独立漫画
  /// - ZIP/CBZ/EPUB/TXT 按类型逐个导入
  /// - 同名已存在的漫画会自动跳过或报错，计入 [BatchImportResult.errors]
  Future<BatchImportResult> importPaths(
    List<String> paths, {
    ImportProgressCallback? onProgress,
    bool manageTransfer = true,
  }) async {
    final result = BatchImportResult();
    if (paths.isEmpty) return result;
    if (isImporting) {
      result.errors.add('已有导入任务正在进行中');
      return result;
    }
    isImporting = true;
    final tm = TransferManager.instance;
    final totalCount = paths.length;
    var completedCount = 0;
    if (manageTransfer) {
      tm.begin('import', '正在导入文件…');
      tm.update(0, totalCount, '', '准备导入…');
    }
    void handleProgress(ImportProgress progress) {
      onProgress?.call(progress);
      if (tm.isActive) {
        tm.updateCurrentProgress(
          progress.current,
          progress.total,
          progress.message,
        );
      }
    }

    try {
      // PDF 文件单独一批处理：多个 PDF 每个生成独立漫画
      final pdfFiles = paths
          .where((f) => f.toLowerCase().endsWith('.pdf'))
          .toList();
      if (pdfFiles.isNotEmpty) {
        if (tm.isCancelRequested) throw const ImportCancelledException();
        onProgress?.call(
          ImportProgress(
            stage: '导入',
            current: 0,
            total: 1,
            message: '正在导入 ${pdfFiles.length} 个 PDF...',
          ),
        );
        tm.update(completedCount, totalCount, '', '正在导入 PDF…');
        try {
          final newComics = await PdfImporter.importPdfFiles(
            comics,
            onProgress: handleProgress,
            filePaths: pdfFiles,
          );
          for (final c in newComics) {
            await saveComic(c);
            result.success++;
          }
        } on ImportCancelledException {
          rethrow;
        } catch (e) {
          result.errors.add('PDF: $e');
        }
        completedCount += pdfFiles.length;
        if (!tm.isCancelRequested) {
          tm.update(completedCount, totalCount, '', 'PDF 处理完成');
        }
      }

      // 其余文件（zip/cbz/epub/txt）并发导入：
      // 解压 + 图片尺寸读取是 CPU/IO 密集且相互独立，可并行加速；
      // 但无限制并行会让磁盘/CPU 饱和反而更慢，并发数可在设置中调节。
      // 保存到书架在导入完成后统一串行执行，避免并发写 comics.json。
      final others = paths
          .where((f) => !f.toLowerCase().endsWith('.pdf'))
          .toList();

      final maxConcurrent = AppConfig().importThreads.clamp(1, 8);
      var nextIndex = 0;
      final importedComics = <Comic>[];

      Future<void> worker() async {
        while (true) {
          if (tm.isCancelRequested) throw const ImportCancelledException();
          final i = nextIndex++;
          if (i >= others.length) return;
          final filePath = others[i];
          final ext = filePath.split('.').last.toLowerCase();
          final fileName = filePath.split(Platform.pathSeparator).last;

          onProgress?.call(
            ImportProgress(
              stage: '导入',
              current: completedCount,
              total: totalCount,
              message: '正在导入 (${completedCount + 1}/$totalCount) $fileName',
            ),
          );
          tm.update(
            completedCount,
            totalCount,
            fileName,
            '正在导入 (${completedCount + 1}/$totalCount)',
          );

          try {
            if (tm.isCancelRequested) throw const ImportCancelledException();
            // 已导入/正在导入的书都视为已存在，避免并发下同名重复导入
            final existing = List<Comic>.from(comics)..addAll(importedComics);
            Comic? newComic;
            if (ext == 'epub') {
              newComic = await EpubImporter.importEpub(
                existing,
                onProgress: handleProgress,
                filePath: filePath,
              );
            } else if (ext == 'txt') {
              newComic = await TxtImporter.importTxt(
                filePath: filePath,
                existingComics: existing,
                onProgress: handleProgress,
              );
            } else {
              newComic = await ZipImporter.importZip(
                existing,
                onProgress: handleProgress,
                filePath: filePath,
              );
            }
            if (tm.isCancelRequested) throw const ImportCancelledException();

            if (newComic != null) {
              importedComics.add(newComic);
              result.success++;
            }
          } on ImportCancelledException {
            rethrow;
          } catch (e) {
            result.errors.add('$fileName: $e');
          } finally {
            completedCount++;
            if (tm.isActive && !tm.isCancelRequested) {
              tm.update(
                completedCount,
                totalCount,
                fileName,
                '已完成 $completedCount/$totalCount',
              );
            }
          }
        }
      }

      // 启动并发 worker；用户停止时尽快结束所有 worker 并抛出取消异常
      try {
        await Future.wait(List.generate(maxConcurrent, (_) => worker()));
      } on ImportCancelledException {
        rethrow;
      }
      if (tm.isCancelRequested) throw const ImportCancelledException();

      // 全部导入完成后统一保存到书架（串行写盘）
      for (final c in importedComics) {
        await saveComic(c);
      }
      return result;
    } finally {
      if (manageTransfer) tm.finish();
      isImporting = false;
    }
  }

  Future<Directory> getAppDirectory() async {
    return await getApplicationDocumentsDirectory();
  }

  Future<void> clearCache() async {
    try {
      final appDir = await getApplicationDocumentsDirectory();
      final comicsDir = Directory(
        '${appDir.path}${Platform.pathSeparator}comics',
      );
      if (comicsDir.existsSync()) {
        comicsDir.deleteSync(recursive: true);
        comicsDir.createSync(recursive: true);
      }
      comics = [];
      await saveComics();
    } catch (e) {
      debugPrint('清理缓存失败: $e');
      throw e;
    }
  }

  Future<void> clearAllData() async {
    try {
      await clearCache();
      await bookmarkManager.clearAllBookmarks();
    } catch (e) {
      debugPrint('清除所有数据失败: $e');
      throw e;
    }
  }

  /// 统一清理数据后重置内存书架状态。
  void resetAfterDataClear() {
    comics = [];
    _loadedFromDisk = true;
    isLoading = false;
    isImporting = false;
    _notifyLibraryChanged();
  }
}
