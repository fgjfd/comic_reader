import 'dart:io';
import 'dart:math' as math;

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/comic_model.dart';
import 'comic_manager.dart';

/// 同名下载漫画合并计划
class ComicMergePlan {
  final Comic source;
  final List<Chapter> chaptersToImport;
  final int duplicateCount;

  const ComicMergePlan({
    required this.source,
    required this.chaptersToImport,
    required this.duplicateCount,
  });
}

/// 将不同站点下载的同名漫画章节导入到当前书架漫画。
///
/// 仅处理带下载来源信息的本地漫画，不影响本地导入书籍。
class ComicMergeService {
  ComicMergeService._();

  static Directory? _resolveComicDir(Comic comic) {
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

  static bool isDownloadedComic(Comic comic) =>
      comic.type == 'comic' &&
      (comic.sourceId?.trim().isNotEmpty ?? false) &&
      (comic.sourceComicId?.trim().isNotEmpty ?? false);

  static String _normalizeTitle(String? title) =>
      (title ?? '').replaceAll(RegExp(r'\s+'), '').toLowerCase();

  /// 提取基础书名，兼容“书名 (来源站点)”/“书名 (2)”这类另开一本的名称。
  static String baseTitle(Comic comic) {
    var name = comic.name.trim();
    final sourceName = comic.sourceName?.trim() ?? '';
    var changed = true;
    while (changed && name.isNotEmpty) {
      changed = false;
      if (sourceName.isNotEmpty) {
        final suffix = ' ($sourceName)';
        if (name.endsWith(suffix)) {
          name = name.substring(0, name.length - suffix.length).trim();
          changed = true;
          continue;
        }
      }
      final numbered = RegExp(r'\s*\(\d+\)\s*$').firstMatch(name);
      if (numbered != null) {
        name = name.substring(0, numbered.start).trim();
        changed = true;
      }
    }
    return name.replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
  }

  static bool _isSameComic(Comic a, Comic b) =>
      identical(a, b) ||
      (a.name == b.name &&
          a.sourceId == b.sourceId &&
          a.sourceComicId == b.sourceComicId);

  /// 查找当前书架中其他同名下载漫画（排除本地导入漫画和当前书自身）。
  static List<Comic> findCandidateComics(Comic target) {
    if (!isDownloadedComic(target)) return const [];
    final targetBase = baseTitle(target);
    if (targetBase.isEmpty) return const [];
    final out = <Comic>[];
    for (final comic in ComicManager().comics) {
      if (!isDownloadedComic(comic)) continue;
      if (_isSameComic(comic, target)) continue;
      if (baseTitle(comic) == targetBase) out.add(comic);
    }
    return out;
  }

  /// 计算需要导入的章节：相同章节 ID / 相同章节号 / 相同标题视为重复并跳过。
  static ComicMergePlan buildPlan(Comic target, Comic source) {
    final existingIds = <String>{};
    final existingNumbers = <int>{};
    final existingTitles = <String>{};
    for (final chapter in target.chapters) {
      final id = chapter.sourceChapterId;
      if (id != null && id.isNotEmpty) existingIds.add(id);
      existingNumbers.add(chapter.number);
      final title = _normalizeTitle(chapter.title);
      if (title.isNotEmpty) existingTitles.add(title);
    }

    final toImport = <Chapter>[];
    for (final chapter in source.chapters) {
      final id = chapter.sourceChapterId;
      final title = _normalizeTitle(chapter.title);
      final duplicate =
          (id != null && id.isNotEmpty && existingIds.contains(id)) ||
          existingNumbers.contains(chapter.number) ||
          (title.isNotEmpty && existingTitles.contains(title));
      if (duplicate) continue;
      toImport.add(chapter);
      if (id != null && id.isNotEmpty) existingIds.add(id);
      existingNumbers.add(chapter.number);
      if (title.isNotEmpty) existingTitles.add(title);
    }

    return ComicMergePlan(
      source: source,
      chaptersToImport: toImport,
      duplicateCount: source.chapters.length - toImport.length,
    );
  }

  static int _compareChapters(Chapter a, Chapter b) {
    final byNumber = a.number.compareTo(b.number);
    if (byNumber != 0) return byNumber;
    final byTitle = (a.title ?? '').compareTo(b.title ?? '');
    if (byTitle != 0) return byTitle;
    return a.path.compareTo(b.path);
  }

  static String _replacePathPrefix(
    String path,
    String oldPrefix,
    String newPrefix,
  ) {
    if (path.startsWith(oldPrefix)) {
      return newPrefix + path.substring(oldPrefix.length);
    }
    return path;
  }

  /// 将 [source] 中当前漫画缺失的章节移动到 [target] 并删除源漫画。
  static Future<Comic> mergeInto({
    required Comic target,
    required Comic source,
  }) async {
    final manager = ComicManager();
    await manager.loadComics();
    final targetIndex = manager.comics.indexWhere(
      (c) => _isSameComic(c, target),
    );
    final sourceIndex = manager.comics.indexWhere(
      (c) => _isSameComic(c, source),
    );
    if (targetIndex < 0 || sourceIndex < 0 || targetIndex == sourceIndex) {
      throw Exception('未找到可合并的漫画');
    }
    final actualTarget = manager.comics[targetIndex];
    final actualSource = manager.comics[sourceIndex];
    final plan = buildPlan(actualTarget, actualSource);
    if (plan.chaptersToImport.isEmpty) {
      throw Exception('没有需要导入的新章节');
    }

    final docs = await getApplicationDocumentsDirectory();
    final targetDir =
        _resolveComicDir(actualTarget) ??
        Directory(p.join(docs.path, 'comics', actualTarget.name));
    final sourceRoot =
        _resolveComicDir(actualSource)?.parent ??
        Directory(p.join(docs.path, 'comics'));
    final targetChaptersDir = Directory(p.join(targetDir.path, 'chapters'));
    if (!await targetChaptersDir.exists()) {
      await targetChaptersDir.create(recursive: true);
    }

    final moved = <({Directory from, Directory to})>[];
    final imported = <Chapter>[];
    try {
      for (final chapter in plan.chaptersToImport) {
        final srcDir = Directory(chapter.path);
        if (!await srcDir.exists()) {
          throw Exception('章节文件不存在：${chapter.title ?? chapter.number}');
        }
        final originalName = p.basename(srcDir.path);
        var destName = originalName;
        var destDir = Directory(p.join(targetChaptersDir.path, destName));
        var suffix = 2;
        while (await destDir.exists()) {
          destName = '${originalName}_$suffix';
          destDir = Directory(p.join(targetChaptersDir.path, destName));
          suffix++;
        }
        await srcDir.rename(destDir.path);
        moved.add((from: srcDir, to: destDir));
        final newImages = chapter.images
            .map(
              (img) => ComicImage(
                _replacePathPrefix(img.path, srcDir.path, destDir.path),
                img.originalWidth,
                img.originalHeight,
                img.positionInChapter,
              ),
            )
            .toList();
        imported.add(
          Chapter(
            chapter.number,
            destDir.path,
            newImages,
            title: chapter.title,
            sourceChapterId: chapter.sourceChapterId,
          ),
        );
      }
      if (imported.isEmpty) throw Exception('没有可导入的章节文件');

      final allChapters = <Chapter>[...actualTarget.chapters, ...imported]
        ..sort(_compareChapters);
      final maxOriginal = math.max(
        math.max(
          actualTarget.originalChapterCount,
          actualSource.originalChapterCount,
        ),
        allChapters.length,
      );
      final merged = Comic(
        actualTarget.name,
        allChapters,
        originalChapterCount: maxOriginal,
        coverImagePath:
            actualTarget.coverImagePath ??
            (allChapters.isNotEmpty && allChapters.first.images.isNotEmpty
                ? allChapters.first.images.first.path
                : null),
        type: 'comic',
        sourceId: actualTarget.sourceId,
        sourceComicId: actualTarget.sourceComicId,
        sourceName: actualTarget.sourceName,
      );

      final currentTargetIndex = manager.comics.indexWhere(
        (c) => _isSameComic(c, actualTarget),
      );
      manager.comics[currentTargetIndex] = merged;
      final currentSourceIndex = manager.comics.indexWhere(
        (c) => _isSameComic(c, actualSource),
      );
      await manager.removeComic(currentSourceIndex);
      if (actualSource.name != actualTarget.name) {
        try {
          final sourceDir = _resolveComicDir(actualSource);
          final fallback = Directory(p.join(sourceRoot.path, actualSource.name));
          final dir = sourceDir ?? fallback;
          if (await dir.exists()) await dir.delete(recursive: true);
        } catch (_) {}
      }
      return merged;
    } catch (e) {
      for (final item in moved.reversed) {
        try {
          if (await item.to.exists() && !await item.from.exists()) {
            await item.to.rename(item.from.path);
          }
        } catch (_) {}
      }
      rethrow;
    }
  }
}
