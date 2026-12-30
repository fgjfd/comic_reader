import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'dart:ui' as ui;
import 'dart:async';
import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as path;
import '../models/comic_model.dart';
import 'app_config.dart';
import 'pdf_importer.dart';
import 'transfer_manager.dart';

typedef ImportProgressCallback = void Function(ImportProgress progress);

class ImportProgress {
  final String stage;
  final int current;
  final int total;
  final String message;

  ImportProgress({
    required this.stage,
    required this.current,
    required this.total,
    required this.message,
  });

  double get percentage => total > 0 ? current / total : 0.0;
}

class ZipImporter {
  /// 导入 ZIP 漫画。
  ///
  /// [filePath] 为 null 时弹出文件选择器；非 null 时直接导入该文件（批量导入用）
  static Future<Comic?> importZip(
    List<Comic> existingComics, {
    ImportProgressCallback? onProgress,
    String? filePath,
  }) async {
    Directory? tempDir;
    Directory? comicDir;
    try {
      _reportProgress(onProgress, '选择文件', 0, 100, '等待选择文件...');

      String? zipPath = filePath;
      if (zipPath == null) {
        FilePickerResult? result = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['zip', 'cbz'],
          allowMultiple: false,
        );

        if (result == null || result.files.isEmpty) {
          return null;
        }
        zipPath = result.files.single.path;
      }

      _reportProgress(onProgress, '读取文件', 5, 100, '正在读取压缩文件...');

      final resolvedZipPath = zipPath!;
      String comicName = path.basenameWithoutExtension(resolvedZipPath);

      _throwIfCancelled();
      // 仅读取 ZIP 中央目录判断是否纯 PDF 包，不把整个大文件读入内存
      Archive? archiveInfo;
      InputFileStream? zipInput;
      try {
        zipInput = InputFileStream(resolvedZipPath);
        archiveInfo = ZipDecoder().decodeStream(zipInput, verify: false);
      } catch (e) {
        debugPrint('ZIP 内容检测失败（继续按普通漫画导入）: $e');
      } finally {
        try {
          zipInput?.closeSync();
        } catch (_) {}
      }
      if (archiveInfo != null) {
        final pdfCount = archiveInfo.files
            .where(
              (f) =>
                  f.isFile &&
                  f.name.toLowerCase().endsWith('.pdf') &&
                  !f.name.startsWith('__MACOSX'),
            )
            .length;
        if (pdfCount > 0) {
          final nonPdfFiles = archiveInfo.files
              .where(
                (f) =>
                    f.isFile &&
                    !f.name.startsWith('__MACOSX') &&
                    !f.name.toLowerCase().endsWith('.pdf'),
              )
              .length;
          // 压缩包内全部是 PDF（或 PDF + 隐藏文件）→ 走 PDF 合并导入
          if (nonPdfFiles == 0) {
            return await PdfImporter.importPdfZip(
              existingComics,
              onProgress: onProgress,
              zipFilePath: resolvedZipPath,
            );
          }
        }
      }

      for (var comic in existingComics) {
        if (comic.name == comicName) {
          throw Exception('漫画 "$comicName" 已存在于书架中');
        }
      }

      _throwIfCancelled();
      _reportProgress(onProgress, '解压文件', 10, 100, '正在解压文件（大文件可能需要几分钟）...');
      Directory appDocDir = await getApplicationDocumentsDirectory();
      Directory comicsDir = Directory(
        '${appDocDir.path}${Platform.pathSeparator}comics',
      );
      if (!comicsDir.existsSync()) {
        comicsDir.createSync(recursive: true);
      }
      tempDir = Directory(
        '${comicsDir.path}${Platform.pathSeparator}.importing_${DateTime.now().microsecondsSinceEpoch}',
      );
      tempDir.createSync(recursive: true);
      await extractArchiveToDirectory(
        resolvedZipPath,
        tempDir,
        onProgress: onProgress,
        progressStart: 10,
        progressEnd: 30,
        totalEntries: archiveInfo?.files.length,
      );
      _throwIfCancelled();
      _reportProgress(onProgress, '准备目录', 30, 100, '正在准备存储目录...');

      final targetComicDir = Directory(
        '${comicsDir.path}${Platform.pathSeparator}$comicName',
      );
      if (targetComicDir.existsSync()) {
        targetComicDir.deleteSync(recursive: true);
      }
      tempDir.renameSync(targetComicDir.path);
      tempDir = null;
      comicDir = targetComicDir;

      _reportProgress(onProgress, '扫描章节', 35, 100, '正在扫描章节...');

      List<Chapter> chapters = [];
      String? coverImagePath;

      List<FileSystemEntity> comicEntities = comicDir.listSync();

      List<Directory> allChapterDirs = [];
      Directory? coverDir;

      for (FileSystemEntity entity in comicEntities) {
        if (entity is Directory) {
          List<Directory> foundDirs = _findAllChapterDirs(entity);
          for (Directory dir in foundDirs) {
            String folderName = path.basename(dir.path).toLowerCase();
            if (folderName == '0' ||
                folderName == 'cover' ||
                folderName == '封面') {
              coverDir = dir;
            } else {
              allChapterDirs.add(dir);
            }
          }
        }
      }

      if (coverDir != null) {
        coverImagePath = _getFirstImagePath(coverDir);
      }

      allChapterDirs.sort(
        (a, b) =>
            _firstNumberCompare(path.basename(a.path), path.basename(b.path)),
      );

      int totalChapters = allChapterDirs.length;
      int processedChapters = 0;

      for (int idx = 0; idx < allChapterDirs.length; idx++) {
        _throwIfCancelled();
        Directory chapterDir = allChapterDirs[idx];
        int chapterNumber = idx + 1;

        Chapter? chapter = await _processChapter(
          chapterDir,
          chapterNumber,
          idx,
          processedChapters,
          totalChapters,
          onProgress,
        );

        if (chapter != null && chapter.images.isNotEmpty) {
          chapters.add(chapter);

          if (coverImagePath == null && chapter.images.isNotEmpty) {
            coverImagePath = chapter.images[0].path;
          }
        }
        processedChapters++;
      }

      _throwIfCancelled();
      _reportProgress(onProgress, '完成', 100, 100, '导入完成');

      Comic comic = Comic(
        comicName,
        chapters,
        originalChapterCount: chapters.length,
        coverImagePath: coverImagePath,
      );
      return comic;
    } on ImportCancelledException {
      try {
        if (tempDir != null && tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      } catch (_) {}
      try {
        if (comicDir != null && comicDir.existsSync()) {
          comicDir.deleteSync(recursive: true);
        }
      } catch (_) {}
      rethrow;
    } catch (e) {
      try {
        if (tempDir != null && tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      } catch (_) {}
      try {
        if (comicDir != null && comicDir.existsSync()) {
          comicDir.deleteSync(recursive: true);
        }
      } catch (_) {}
      throw Exception('导入失败: $e');
    }
  }

  static String? _getFirstImagePath(Directory dir) {
    try {
      List<FileSystemEntity> entities = dir.listSync();
      List<String> imagePaths = entities
          .where((entity) => entity is File && _isImageFile(entity.path))
          .map((entity) => entity.path)
          .toList();

      if (imagePaths.isNotEmpty) {
        imagePaths.sort(
          (a, b) => _naturalCompare(
            path.basenameWithoutExtension(a),
            path.basenameWithoutExtension(b),
          ),
        );
        return imagePaths[0];
      }
    } catch (e) {}
    return null;
  }

  static List<Directory> _findAllChapterDirs(Directory dir) {
    List<Directory> result = [];

    List<FileSystemEntity> entities = dir.listSync();
    List<Directory> subDirs = entities
        .where((entity) => entity is Directory)
        .map((entity) => entity as Directory)
        .toList();

    bool hasImages = entities.any(
      (entity) => entity is File && _isImageFile(entity.path),
    );

    if (hasImages && subDirs.isEmpty) {
      result.add(dir);
    } else if (subDirs.isNotEmpty) {
      for (Directory subDir in subDirs) {
        result.addAll(_findAllChapterDirs(subDir));
      }
    }

    return result;
  }

  static Future<Chapter?> _processChapter(
    Directory sourceChapterDir,
    int chapterNumber,
    int chapterIndex,
    int processedChapters,
    int totalChapters,
    ImportProgressCallback? onProgress,
  ) async {
    List<ComicImage> images = [];

    try {
      List<FileSystemEntity> imageEntities = sourceChapterDir.listSync();

      List<String> imagePaths = imageEntities
          .where((entity) => entity is File && _isImageFile(entity.path))
          .map((entity) => entity.path)
          .toList();

      imagePaths.sort(
        (a, b) => _naturalCompare(
          path.basenameWithoutExtension(a),
          path.basenameWithoutExtension(b),
        ),
      );

      int totalImages = imagePaths.length;
      final config = AppConfig();
      final importMode = config.importMode;

      for (int i = 0; i < imagePaths.length; i++) {
        _throwIfCancelled();
        String sourceImagePath = imagePaths[i];

        final chapterFraction = totalImages > 0
            ? (processedChapters + (i / totalImages)) / totalChapters
            : processedChapters / totalChapters;
        final progress = (40 + chapterFraction * 55).round();
        _reportProgress(
          onProgress,
          '处理图片',
          progress.clamp(40, 95),
          100,
          '正在处理第 $chapterNumber 章图片 (${i + 1}/$totalImages)',
        );

        if (importMode == ImportMode.progressive && chapterIndex >= 10) {
          images.add(ComicImage(sourceImagePath, 1920, 1080, i));
        } else {
          var (width, height) = await _getImageDimensions(sourceImagePath);
          images.add(ComicImage(sourceImagePath, width, height, i));
        }
      }
    } on ImportCancelledException {
      rethrow;
    } catch (e) {
      debugPrint('处理章节失败: $e');
    }

    if (images.isEmpty) {
      return null;
    }

    return Chapter(
      chapterNumber,
      sourceChapterDir.path,
      images,
      // 章节名 = 包裹图片的文件夹名（如「第1话」「02 相遇」）
      title: path.basename(sourceChapterDir.path),
    );
  }

  static Future<(int, int)> _getImageDimensions(String imagePath) async {
    try {
      final file = File(imagePath);
      final bytes = await file.readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final image = frame.image;

      int width = image.width;
      int height = image.height;

      image.dispose();
      codec.dispose();

      return (width, height);
    } catch (e) {
      debugPrint('获取图片尺寸失败: $e');
      return (1920, 1080);
    }
  }

  static void _throwIfCancelled() {
    if (TransferManager.instance.isCancelRequested) {
      throw const ImportCancelledException();
    }
  }

  static Future<int> _countArchiveEntries(String archivePath) async {
    InputFileStream? input;
    try {
      input = InputFileStream(archivePath);
      final archive = ZipDecoder().decodeStream(input, verify: false);
      return archive.files.length;
    } catch (_) {
      return 0;
    } finally {
      try {
        input?.closeSync();
      } catch (_) {}
    }
  }

  /// 流式解压 ZIP 到目标目录（不把整个压缩包读入内存），
  /// 支持大文件进度上报与用户主动停止。
  static Future<void> extractArchiveToDirectory(
    String archivePath,
    Directory targetDir, {
    ImportProgressCallback? onProgress,
    int progressStart = 10,
    int progressEnd = 30,
    int? totalEntries,
  }) async {
    _throwIfCancelled();
    if (!targetDir.existsSync()) targetDir.createSync(recursive: true);
    final total = totalEntries != null && totalEntries > 0
        ? totalEntries
        : await _countArchiveEntries(archivePath);
    final stopwatch = Stopwatch()..start();

    void report(double fraction, String message) {
      final clamped = fraction.clamp(0.0, 1.0);
      final current = progressStart +
          ((progressEnd - progressStart) * clamped).round();
      _reportProgress(
        onProgress,
        '解压文件',
        current.clamp(progressStart, progressEnd),
        100,
        message,
      );
    }

    report(0, '正在解压文件（大文件可能需要几分钟）...');
    Process process;
    try {
      if (Platform.isWindows) {
        process = await Process.start('powershell', [
          '-NoProfile',
          '-Command',
          'Expand-Archive -LiteralPath "$archivePath" -DestinationPath "${targetDir.path}" -Force',
        ]);
      } else {
        process = await Process.start('unzip', [
          '-o',
          archivePath,
          '-d',
          targetDir.path,
        ]);
      }
    } on ProcessException catch (e) {
      throw Exception('系统解压工具不可用: ${e.message}');
    }

    var extracted = 0;
    var cancelled = false;
    final timer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (TransferManager.instance.isCancelRequested) {
        if (!cancelled) {
          cancelled = true;
          process.kill();
        }
        return;
      }
      if (cancelled) return;
      final seconds = stopwatch.elapsedMilliseconds / 1000.0;
      if (total > 0) {
        var fraction = (extracted / total).clamp(0.0, 0.95);
        // 有些平台的 unzip 不输出可统计行：超过 2 秒仍无计数时按时间平滑推进
        if (extracted == 0 && seconds > 2) {
          fraction = (1 - 1 / (1 + seconds / 30)).clamp(0.0, 0.8);
        }
        report(
          fraction.toDouble(),
          '正在解压文件 (${extracted.clamp(0, total)}/$total)，已用 ${stopwatch.elapsed.inSeconds}s',
        );
      } else {
        // 无法获得条目数时按时间平滑推进，避免看起来卡死
        final fraction = (1 - 1 / (1 + seconds / 10)).clamp(0.0, 0.9);
        report(
          fraction.toDouble(),
          '正在解压大文件… 已处理 $extracted 项，已用 ${stopwatch.elapsed.inSeconds}s',
        );
      }
    });

    try {
      final stdoutDone = process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
            if (TransferManager.instance.isCancelRequested) {
              if (!cancelled) {
                cancelled = true;
                process.kill();
              }
              return;
            }
            final lower = line.toLowerCase();
            if (lower.contains('inflating:') ||
                lower.contains('extracting:') ||
                lower.contains('creating:')) {
              extracted++;
              if (total > 0) {
                report(
                  (extracted / total).clamp(0.0, 0.95),
                  '正在解压文件 (${extracted.clamp(0, total)}/$total)，已用 ${stopwatch.elapsed.inSeconds}s',
                );
              }
            }
          })
          .asFuture<void>();
      final stderrText = await process.stderr.transform(utf8.decoder).join();
      await stdoutDone;
      final exitCode = await process.exitCode;
      if (cancelled || TransferManager.instance.isCancelRequested) {
        throw const ImportCancelledException();
      }
      if (exitCode != 0) {
        throw Exception('解压失败: $stderrText');
      }
      report(1.0, '解压完成');
    } finally {
      timer.cancel();
      stopwatch.stop();
    }
  }

  static void _reportProgress(
    ImportProgressCallback? callback,
    String stage,
    int current,
    int total,
    String message,
  ) {
    callback?.call(
      ImportProgress(
        stage: stage,
        current: current,
        total: total,
        message: message,
      ),
    );
  }

  static bool _isImageFile(String filePath) {
    String ext = path.extension(filePath).toLowerCase();
    return ['.jpg', '.jpeg', '.png', '.gif', '.webp', '.bmp'].contains(ext);
  }

  /// 章节排序比较器：正则提取文件夹名中的**第一个数字块**作为主排序键。
  ///
  /// 如「第2话」「02 相遇」「Ch.2 前篇」都提取 2 → 排在一起;
  /// 第一个数字相同（如 2 与 2.5、2 与 第2话番外）→ 回退完整自然排序兜底
  /// （保持 1_2 < 1_10 的复合编号稳定）;没有数字的文件夹排在有数字的后面。
  static int _firstNumberCompare(String a, String b) {
    final aNum = _extractFirstNumber(a);
    final bNum = _extractFirstNumber(b);
    if (aNum != null && bNum != null) {
      if (aNum != bNum) return aNum.compareTo(bNum);
      return _naturalCompare(a, b);
    }
    if (aNum != null) return -1; // a 有数字 → a 在前
    if (bNum != null) return 1; // b 有数字 → b 在前
    return _naturalCompare(a, b); // 都无数字 → 自然排序
  }

  /// 正则提取名称中第一块连续数字（「第2话」→ 2、「Ch.10」→ 10）
  static int? _extractFirstNumber(String name) {
    final match = RegExp(r'\d+').firstMatch(name);
    return match == null ? null : int.tryParse(match.group(0)!);
  }

  /// 自然排序比较器：将名称拆分为数字段与非数字段逐段比较。
  ///
  /// 支持复合编号（1_1 < 1_2 < 1_10 < 2 < 3_1）以及混合文本
  /// （chapter2 < chapter10、第3话 < 第10话）。数字段按数值比较，
  /// 非数字段按字典序比较；数字段相同时继续比较后续段。
  static int _naturalCompare(String a, String b) {
    final aLower = a.toLowerCase();
    final bLower = b.toLowerCase();

    final aParts = _splitNaturalParts(aLower);
    final bParts = _splitNaturalParts(bLower);

    final len = aParts.length > bParts.length ? aParts.length : bParts.length;
    for (int i = 0; i < len; i++) {
      if (i >= aParts.length) return -1; // a 已无更多段 → a 更短排前
      if (i >= bParts.length) return 1; // b 已无更多段 → b 更短排前

      final aPart = aParts[i];
      final bPart = bParts[i];

      final aNum = int.tryParse(aPart);
      final bNum = int.tryParse(bPart);

      if (aNum != null && bNum != null) {
        if (aNum != bNum) return aNum.compareTo(bNum);
      } else {
        final cmp = aPart.compareTo(bPart);
        if (cmp != 0) return cmp;
      }
    }
    return 0;
  }

  /// 将字符串拆分为交替的数字段与非数字段，如 "1_10话" -> ["1", "_", "10", "话"]
  static List<String> _splitNaturalParts(String name) {
    return RegExp(r'\d+|\D+').allMatches(name).map((m) => m.group(0)!).toList();
  }

}
