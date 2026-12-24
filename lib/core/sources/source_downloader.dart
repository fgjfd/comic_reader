import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/comic_model.dart';
import '../utils/comic_manager.dart';
import '../utils/image_dimension_reader.dart';
import 'comic_source.dart';

/// 在线源下载到本地书架的统计结果
class SourceDownloadResult {
  /// 已写入书架并保存到 comics.json 的漫画
  final Comic comic;

  /// 实际成功下载的章节数（仅包含至少 1 张图片的章节）
  final int downloadedChapters;

  /// 因 VIP/付费而跳过的章节数
  final int skippedLockedChapters;

  /// 下载过程中的非致命错误说明（章节/图片失败等）
  final List<String> errors;

  const SourceDownloadResult({
    required this.comic,
    required this.downloadedChapters,
    required this.skippedLockedChapters,
    required this.errors,
  });
}

/// 在线漫画下载服务：将源站公开章节下载为本地漫画并加入书架。
///
/// 目录结构与现有导入器一致：`<appDocuments>/comics/<safeComicName>/...`。
/// 只下载 `locked == false` 的公开章节，VIP/付费章节会被跳过并计数。
class SourceDownloadService {
  static const int _maxImageConcurrency = 3;
  static const int _maxImageAttempts = 3; // 首次 + 重试 2 次

  static Future<SourceDownloadResult> downloadToLibrary(
    ComicSource source,
    SourceComicDetail detail, {
    required void Function(int done, int total, String message) onProgress,
  }) async {
    final manager = ComicManager();
    // 确保已加载现有书架名称，避免同名覆盖（已加载时为内存缓存直接返回）
    try {
      await manager.loadComics();
    } catch (e) {
      debugPrint('加载书架列表失败，继续下载: $e');
    }

    final appDir = await getApplicationDocumentsDirectory();
    final comicsDir = Directory(p.join(appDir.path, 'comics'));
    if (!comicsDir.existsSync()) {
      await comicsDir.create(recursive: true);
    }

    final existingNames = manager.comics.map((c) => c.name).toSet();
    final baseName = _sanitizeComicName(detail.title);
    final comicName = _chooseUniqueName(baseName, existingNames, comicsDir);
    final comicDir = Directory(p.join(comicsDir.path, comicName));
    await comicDir.create(recursive: true);

    final unlocked = detail.chapters.where((c) => !c.locked).toList();
    final skippedLockedChapters = detail.chapters.length - unlocked.length;
    final totalForProgress = unlocked.isEmpty ? 1 : unlocked.length;
    final errors = <String>[];

    void report(int done, String message) {
      try {
        onProgress(done, totalForProgress, message);
      } catch (e) {
        debugPrint('进度回调异常: $e');
      }
    }

    try {
      report(0, '正在准备下载…');

      // 1. 下载封面（失败不致命，回退到首张章节图片）
      String? coverPath;
      if (detail.coverUrl.trim().isNotEmpty) {
        report(0, '正在下载封面…');
        try {
          final bytes = await source.fetchImageBytes(detail.coverUrl);
          final ext = _extensionForBytes(bytes);
          final coverFile = File(p.join(comicDir.path, 'cover.$ext'));
          await coverFile.writeAsBytes(bytes, flush: true);
          coverPath = coverFile.path;
        } catch (e) {
          debugPrint('封面下载失败，将使用首张章节图片: $e');
        }
      }

      // 2. 逐章下载公开章节
      final chapters = <Chapter>[];
      String? firstImagePath;
      var done = 0;
      var chapterNumber = 1;

      for (final ch in unlocked) {
        final title = ch.title.trim().isEmpty
            ? '第 $chapterNumber 话'
            : ch.title.trim();
        report(done, '正在下载章节：$title');

        final chapterDir = Directory(
          p.join(
            comicDir.path,
            'chapters',
            chapterNumber.toString().padLeft(3, '0'),
          ),
        );

        var comicImages = <ComicImage>[];
        try {
          final images = await source.getChapterImages(ch.id);
          if (images.isEmpty) {
            errors.add('《$title》没有可用图片，已跳过');
          } else {
            await chapterDir.create(recursive: true);
            final saved = await _downloadChapterImages(
              source: source,
              images: images,
              chapterDir: chapterDir,
            );
            final successCount = saved.whereType<_DownloadedPage>().length;
            final failedCount = images.length - successCount;

            if (successCount == 0 || failedCount > successCount) {
              // 全部失败或失败图片超过成功图片：视为该章节不可用
              errors.add('《$title》失败图片过多，已跳过');
            } else {
              if (failedCount > 0) {
                errors.add('《$title》有 $failedCount 张图片下载失败');
              }
              var position = 0;
              for (final page in saved) {
                if (page == null) continue;
                comicImages.add(
                  ComicImage(page.path, page.width, page.height, position),
                );
                firstImagePath ??= page.path;
                position++;
              }
            }
          }
        } catch (e) {
          errors.add('《$title》: ${_errorMessage(e)}');
          comicImages = [];
        }

        if (comicImages.isNotEmpty) {
          chapters.add(
            Chapter(chapterNumber, chapterDir.path, comicImages, title: title),
          );
          chapterNumber++;
        } else {
          // 清理失败章节目录
          try {
            if (chapterDir.existsSync()) {
              await chapterDir.delete(recursive: true);
            }
          } catch (_) {}
        }

        done++;
        report(done, '已完成：$title');
      }

      // 3. 没有任何成功章节：清理并报错
      if (chapters.isEmpty) {
        throw Exception('没有可下载的公开章节');
      }

      // 4. 写入书架
      final comic = Comic(
        comicName,
        chapters,
        originalChapterCount: chapters.length,
        coverImagePath: coverPath ?? firstImagePath,
        type: 'comic',
      );
      await manager.addComic(comic);
      return SourceDownloadResult(
        comic: comic,
        downloadedChapters: chapters.length,
        skippedLockedChapters: skippedLockedChapters,
        errors: errors,
      );
    } catch (e) {
      // 下载/保存失败时清理本次创建的部分目录
      try {
        if (comicDir.existsSync()) {
          await comicDir.delete(recursive: true);
        }
      } catch (_) {}
      rethrow;
    }
  }

  /// 以有限并发下载章节图片，结果按原索引顺序返回（失败位置为 null）
  static Future<List<_DownloadedPage?>> _downloadChapterImages({
    required ComicSource source,
    required List<SourceImage> images,
    required Directory chapterDir,
  }) async {
    final results = List<_DownloadedPage?>.filled(images.length, null);
    var nextIndex = 0;

    Future<void> worker() async {
      while (true) {
        final i = nextIndex++;
        if (i >= images.length) return;
        final img = images[i];
        final fileBase = (i + 1).toString().padLeft(3, '0');

        for (var attempt = 0; attempt < _maxImageAttempts; attempt++) {
          try {
            final bytes = await source.fetchImageBytes(img.url);
            final ext = _extensionForBytes(bytes);
            final file = File(p.join(chapterDir.path, '$fileBase.$ext'));
            await file.writeAsBytes(bytes, flush: true);

            var width = img.width;
            var height = img.height;
            if (width <= 0 || height <= 0) {
              final size = await ImageDimensionReader.read(file.path);
              if (size != null && size.width > 0 && size.height > 0) {
                width = size.width.round();
                height = size.height.round();
              } else {
                width = 1920;
                height = 1080;
              }
            }
            results[i] = _DownloadedPage(
              path: file.path,
              width: width,
              height: height,
            );
            break;
          } catch (e) {
            if (attempt >= _maxImageAttempts - 1) {
              debugPrint('图片下载失败 (${img.url}): $e');
            } else {
              await Future<void>.delayed(
                Duration(milliseconds: 250 * (attempt + 1)),
              );
            }
          }
        }
      }
    }

    final workerCount = images.length < _maxImageConcurrency
        ? images.length
        : _maxImageConcurrency;
    await Future.wait(List.generate(workerCount, (_) => worker()));
    return results;
  }

  /// 清理漫画名称：去除路径分隔符/非法字符/控制字符，空则回退「漫画」
  static String _sanitizeComicName(String raw) {
    var name = raw.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F\x7F]'), '').trim();
    name = name.replaceAll(RegExp(r'[. ]+$'), '');
    if (name.isEmpty) return '漫画';
    return name;
  }

  /// 选择唯一名称：原名 → `原名 (漫蛙)` → `原名 (2)` → `原名 (3)`...
  static String _chooseUniqueName(
    String baseName,
    Set<String> existingNames,
    Directory comicsDir,
  ) {
    bool isUnique(String name) {
      if (existingNames.contains(name)) return false;
      return !Directory(p.join(comicsDir.path, name)).existsSync();
    }

    if (isUnique(baseName)) return baseName;

    final fallback = '$baseName (漫蛙)';
    if (isUnique(fallback)) return fallback;

    for (var i = 2; i < 100000; i++) {
      final candidate = '$baseName ($i)';
      if (isUnique(candidate)) return candidate;
    }
    return '$baseName (${DateTime.now().millisecondsSinceEpoch})';
  }

  /// 根据图片字节魔数推断扩展名（解密后可能是 WebP/JPEG/PNG）
  static String _extensionForBytes(Uint8List bytes) {
    // JPEG: FF D8 FF
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return 'jpg';
    }
    // PNG: 89 50 4E 47
    if (bytes.length >= 4 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'png';
    }
    // WebP: RIFF....WEBP
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'webp';
    }
    // GIF: GIF8
    if (bytes.length >= 4 &&
        bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x38) {
      return 'gif';
    }
    return 'jpg';
  }

  static String _errorMessage(Object error) {
    final text = error.toString();
    if (text.startsWith('Exception: ')) {
      return text.substring('Exception: '.length);
    }
    return text;
  }
}

class _DownloadedPage {
  final String path;
  final int width;
  final int height;

  const _DownloadedPage({
    required this.path,
    required this.width,
    required this.height,
  });
}
