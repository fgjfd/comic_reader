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

      // 检测压缩包内是否为 PDF 漫画（全是 PDF 时按"一个 PDF 一章"导入）
      try {
        final zipBytes = await File(resolvedZipPath).readAsBytes();
        final archive = ZipDecoder().decodeBytes(zipBytes);
        final pdfCount = archive.files
            .where(
              (f) =>
                  f.isFile &&
                  f.name.toLowerCase().endsWith('.pdf') &&
                  !f.name.startsWith('__MACOSX'),
            )
            .length;
        if (pdfCount > 0) {
          final nonPdfFiles = archive.files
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
      } catch (e) {
        // archive 解析失败不影响正常 ZIP 漫画导入
        debugPrint('ZIP 内容检测失败（继续按普通漫画导入）: $e');
      }

      for (var comic in existingComics) {
        if (comic.name == comicName) {
          throw Exception('漫画 "$comicName" 已存在于书架中');
        }
      }

      Directory tempDir = Directory.systemTemp.createTempSync('comic_');

      _reportProgress(onProgress, '解压文件', 10, 100, '正在解压文件（大文件可能需要几分钟）...');

      await _extractZipWithSystemCommand(
        resolvedZipPath,
        tempDir.path,
        onProgress,
      );

      _reportProgress(onProgress, '准备目录', 30, 100, '正在准备存储目录...');

      Directory appDocDir = await getApplicationDocumentsDirectory();
      Directory comicsDir = Directory(
        '${appDocDir.path}${Platform.pathSeparator}comics',
      );
      if (!comicsDir.existsSync()) {
        comicsDir.createSync(recursive: true);
      }

      Directory comicDir = Directory(
        '${comicsDir.path}${Platform.pathSeparator}$comicName',
      );
      if (comicDir.existsSync()) {
        comicDir.deleteSync(recursive: true);
      }
      comicDir.createSync(recursive: true);

      _copyDirectories(tempDir, comicDir);

      _reportProgress(onProgress, '扫描章节', 40, 100, '正在扫描章节...');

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

      _reportProgress(onProgress, '清理临时文件', 95, 100, '正在清理临时文件...');

      tempDir.deleteSync(recursive: true);

      _reportProgress(onProgress, '完成', 100, 100, '导入完成');

      Comic comic = Comic(
        comicName,
        chapters,
        originalChapterCount: chapters.length,
        coverImagePath: coverImagePath,
      );
      return comic;
    } catch (e) {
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
        String sourceImagePath = imagePaths[i];

        int progress = 40 + (processedChapters * 50 ~/ totalChapters);
        _reportProgress(
          onProgress,
          '处理图片',
          progress.clamp(40, 90),
          100,
          '正在处理第 $chapterNumber 章图片 ($i/$totalImages)',
        );

        if (importMode == ImportMode.progressive && chapterIndex >= 10) {
          images.add(ComicImage(sourceImagePath, 1920, 1080, i));
        } else {
          var (width, height) = await _getImageDimensions(sourceImagePath);
          images.add(ComicImage(sourceImagePath, width, height, i));
        }
      }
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

  static Future<void> _extractZipWithSystemCommand(
    String zipPath,
    String targetPath,
    ImportProgressCallback? onProgress,
  ) async {
    ProcessResult result;

    if (Platform.isAndroid) {
      result = await Process.run('unzip', [
        '-o',
        zipPath,
        '-d',
        targetPath,
      ], runInShell: true);
    } else if (Platform.isWindows) {
      result = await Process.run('powershell', [
        '-Command',
        'Expand-Archive -Path "$zipPath" -DestinationPath "$targetPath" -Force',
      ], runInShell: true);
    } else {
      result = await Process.run('unzip', [
        '-o',
        zipPath,
        '-d',
        targetPath,
      ], runInShell: true);
    }

    if (result.exitCode != 0) {
      throw Exception('解压失败: ${result.stderr}');
    }

    _reportProgress(onProgress, '解压文件', 30, 100, '解压完成');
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

  static void _copyDirectories(Directory source, Directory target) {
    if (!target.existsSync()) {
      target.createSync(recursive: true);
    }

    for (var entity in source.listSync()) {
      String name = path.basename(entity.path);
      String newPath = '${target.path}${Platform.pathSeparator}$name';

      if (entity is Directory) {
        _copyDirectories(entity, Directory(newPath));
      } else if (entity is File) {
        entity.copySync(newPath);
      }
    }
  }
}
