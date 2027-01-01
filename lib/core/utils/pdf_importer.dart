import 'dart:io';
import 'package:flutter/foundation.dart';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';

import '../models/comic_model.dart';
import 'transfer_manager.dart';
import 'zip_importer.dart' show ImportProgress, ImportProgressCallback, ZipImporter;

/// PDF 漫画导入器
///
/// 支持两种导入模式：
/// 1. 直接选择多个 PDF：每个 PDF 视为一部独立漫画（一个章节 = 该 PDF）
/// 2. 选择一个包含多个 PDF 的 ZIP：视为一部漫画，每个 PDF 为一章
///
/// 采用"实时渲染"方案：PDF 文件复制到应用目录持久化，
/// 阅读器用 pdfrx 按需渲染页面，不提前转成图片。
class PdfImporter {
  /// 直接从文件选择器导入（支持多选 PDF），每个 PDF 生成一个 [Comic]
  ///
  /// [filePaths] 非空时直接导入指定文件（批量导入用，不再弹选择器）
  static Future<List<Comic>> importPdfFiles(
    List<Comic> existingComics, {
    ImportProgressCallback? onProgress,
    List<String>? filePaths,
  }) async {
    List<String> paths = filePaths ?? [];

    if (paths.isEmpty) {
      _reportProgress(onProgress, '选择文件', 0, 100, '等待选择 PDF 文件...');

      FilePickerResult? result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf'],
        allowMultiple: true,
      );

      if (result == null || result.files.isEmpty) {
        return [];
      }

      paths = result.files.map((f) => f.path).whereType<String>().toList();
    }

    return _importPdfPathList(paths, existingComics, onProgress);
  }

  /// 从 ZIP 压缩包导入：ZIP 内所有 PDF 合并为一部漫画（每个 PDF 一章）
  static Future<Comic?> importPdfZip(
    List<Comic> existingComics, {
    ImportProgressCallback? onProgress,
    String? zipFilePath,
  }) async {
    _reportProgress(onProgress, '选择文件', 0, 100, '等待选择压缩包...');

    String? zipPath = zipFilePath;
    if (zipPath == null) {
      FilePickerResult? result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['zip'],
        allowMultiple: false,
      );

      if (result == null || result.files.isEmpty) {
        return null;
      }
      zipPath = result.files.single.path;
    }

    final resolvedZipPath = zipPath!;
    final String comicName = path.basenameWithoutExtension(resolvedZipPath);

    for (var comic in existingComics) {
      if (comic.name == comicName) {
        throw Exception('漫画 "$comicName" 已存在于书架中');
      }
    }
    _throwIfCancelled();

    final appDocDir = await getApplicationDocumentsDirectory();
    final comicsDir = Directory(
      '${appDocDir.path}${Platform.pathSeparator}comics',
    );
    if (!comicsDir.existsSync()) comicsDir.createSync(recursive: true);
    final tempDir = Directory(
      '${comicsDir.path}${Platform.pathSeparator}.pdfzip_${DateTime.now().microsecondsSinceEpoch}',
    );
    tempDir.createSync(recursive: true);
    Directory? comicDir;

    try {
      _reportProgress(onProgress, '解压压缩包', 5, 100, '正在解压压缩包...');
      await ZipImporter.extractArchiveToDirectory(
        resolvedZipPath,
        tempDir,
        onProgress: onProgress,
        progressStart: 5,
        progressEnd: 30,
      );
      _throwIfCancelled();

      // 收集压缩包内所有 PDF 文件（按文件名自然排序保持章序：1,2,10 而非 1,10,2）
      final pdfFiles = <File>[];
      for (final entity in tempDir.listSync(recursive: true)) {
        if (entity is! File) continue;
        final name = path.basename(entity.path);
        if (name.startsWith('__MACOSX') || name.startsWith('._')) continue;
        if (path.extension(entity.path).toLowerCase() == '.pdf') {
          pdfFiles.add(entity);
        }
      }
      pdfFiles.sort(
        (a, b) => _naturalCompare(
          path.basename(a.path).toLowerCase(),
          path.basename(b.path).toLowerCase(),
        ),
      );
      if (pdfFiles.isEmpty) {
        throw Exception('压缩包内没有找到 PDF 文件');
      }

      final createdComicDir = Directory(
        '${comicsDir.path}${Platform.pathSeparator}$comicName',
      );
      if (createdComicDir.existsSync()) {
        createdComicDir.deleteSync(recursive: true);
      }
      createdComicDir.createSync(recursive: true);
      comicDir = createdComicDir;

      _reportProgress(
        onProgress,
        '解析',
        30,
        100,
        '解析 ${pdfFiles.length} 个 PDF...',
      );

      final chapters = <Chapter>[];
      String? coverImagePath;

      for (var i = 0; i < pdfFiles.length; i++) {
        _throwIfCancelled();
        final pdfFile = pdfFiles[i];
        final fileName = path.basename(pdfFile.path);
        final chapterDir = Directory(
          '${createdComicDir.path}${Platform.pathSeparator}chapters${Platform.pathSeparator}${i + 1}',
        );
        chapterDir.createSync(recursive: true);
        final outFile = File(
          '${chapterDir.path}${Platform.pathSeparator}$fileName',
        );
        try {
          await pdfFile.rename(outFile.path);
        } catch (_) {
          await _copyFileWithProgress(pdfFile, outFile);
        }
        _throwIfCancelled();

        // 提取首页作为封面（取第一个 PDF 的首页）
        if (i == 0) {
          coverImagePath = await _renderCoverToFile(
            outFile.path,
            createdComicDir.path,
            'cover.jpg',
            onProgress,
          );
        }

        final chapterName = path.basenameWithoutExtension(fileName);
        chapters.add(
          Chapter(i + 1, outFile.path, const [], title: chapterName),
        );

        _reportProgress(
          onProgress,
          '解析',
          30 + ((i + 1) / pdfFiles.length * 65).round(),
          100,
          '解析 $chapterName (${i + 1}/${pdfFiles.length})',
        );
      }

      _reportProgress(onProgress, '完成', 100, 100, '导入完成');
      return Comic(
        comicName,
        chapters,
        coverImagePath: coverImagePath,
        type: 'pdf',
      );
    } on ImportCancelledException {
      try {
        if (comicDir != null && comicDir.existsSync()) {
          comicDir.deleteSync(recursive: true);
        }
      } catch (_) {}
      rethrow;
    } catch (_) {
      try {
        if (comicDir != null && comicDir.existsSync()) {
          comicDir.deleteSync(recursive: true);
        }
      } catch (_) {}
      rethrow;
    } finally {
      try {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      } catch (_) {}
    }
  }

  /// 导入一组 PDF 路径，每个 PDF 生成一个独立漫画
  static Future<List<Comic>> _importPdfPathList(
    List<String> pdfPaths,
    List<Comic> existingComics,
    ImportProgressCallback? onProgress,
  ) async {
    final comics = <Comic>[];
    final existingNames = existingComics.map((c) => c.name).toSet();
    final appDocDir = await getApplicationDocumentsDirectory();
    final comicsBaseDir = Directory(
      '${appDocDir.path}${Platform.pathSeparator}comics',
    );
    if (!comicsBaseDir.existsSync()) {
      comicsBaseDir.createSync(recursive: true);
    }

    for (var i = 0; i < pdfPaths.length; i++) {
      _throwIfCancelled();
      final pdfPath = pdfPaths[i];
      final comicName = path.basenameWithoutExtension(pdfPath);

      _reportProgress(
        onProgress,
        '解析',
        (i / pdfPaths.length * 80).round(),
        100,
        '解析 $comicName (${i + 1}/${pdfPaths.length})',
      );

      if (existingNames.contains(comicName)) {
        _reportProgress(
          onProgress,
          '跳过',
          (i / pdfPaths.length * 80).round(),
          100,
          '已存在，跳过 $comicName',
        );
        continue;
      }

      // 复制 PDF 到应用目录（file_picker 路径在 Android 上是缓存，重启会失效）
      final comicDir = Directory(
        '${comicsBaseDir.path}${Platform.pathSeparator}$comicName',
      );
      if (comicDir.existsSync()) {
        comicDir.deleteSync(recursive: true);
      }
      comicDir.createSync(recursive: true);
      final savedPdf = File(
        '${comicDir.path}${Platform.pathSeparator}$comicName.pdf',
      );
      try {
        // 原生 SAF 缓存文件与书架目录同在应用数据盘，直接 rename 即可：
        // 避免 2GB+ PDF 导入时再复制一份（节省一半空间与大量 IO 时间）。
        var movedFromCache = false;
        if (_isImportCachePath(pdfPath)) {
          try {
            final source = File(pdfPath);
            if (await source.exists()) {
              await source.rename(savedPdf.path);
              movedFromCache = true;
              final overall = (i + 1) / pdfPaths.length * 80;
              _reportProgress(
                onProgress,
                '复制',
                overall.round().clamp(0, 100),
                100,
                '正在导入 $comicName...',
              );
            }
          } catch (e) {
            debugPrint('移动导入缓存失败，回退复制: $e');
            movedFromCache = false;
          }
        }
        if (!movedFromCache) {
          await _copyFileWithProgress(
            File(pdfPath),
            savedPdf,
            onProgressBytes: (copied, total) {
              final fileFraction = total > 0
                  ? (copied / total).clamp(0.0, 1.0)
                  : 0.0;
              final overall = (i + fileFraction) / pdfPaths.length * 80;
              _reportProgress(
                onProgress,
                '复制',
                overall.round().clamp(0, 100),
                100,
                total > 0
                    ? '正在复制 $comicName（${(fileFraction * 100).round()}%）'
                    : '正在复制 $comicName...',
              );
            },
          );
        }
      } on ImportCancelledException {
        try {
          if (comicDir.existsSync()) comicDir.deleteSync(recursive: true);
        } catch (_) {}
        rethrow;
      }
      _throwIfCancelled();

      final coverImagePath = await _renderCoverToFile(
        savedPdf.path,
        comicDir.path,
        'cover.jpg',
        onProgress,
      );

      _throwIfCancelled();
      comics.add(
        Comic(
          comicName,
          [Chapter(1, savedPdf.path, const [], title: comicName)],
          coverImagePath: coverImagePath,
          type: 'pdf',
        ),
      );
    }

    _reportProgress(onProgress, '完成', 100, 100, '导入完成');
    return comics;
  }

  /// 渲染 PDF 第一页为封面（JPEG），写入 [targetDir]/[fileName]
  static Future<String?> _renderCoverToFile(
    String pdfPath,
    String targetDir,
    String fileName,
    ImportProgressCallback? onProgress,
  ) async {
    PdfDocument? doc;
    try {
      _throwIfCancelled();
      _reportProgress(onProgress, '渲染', 90, 100, '正在读取封面...');
      doc = await PdfDocument.openFile(pdfPath, useProgressiveLoading: true);
      _throwIfCancelled();
      if (doc.pages.isEmpty) return null;

      final page = doc.pages.first;
      // 按 480px 高度渲染封面（清晰度够用于书架缩略图，省内存）
      const double coverHeight = 480;
      final scale = coverHeight / page.height;
      final PdfImage? image = await page.render(
        fullWidth: page.width * scale,
        fullHeight: page.height * scale,
        backgroundColor: 0xFFFFFFFF,
      );
      _throwIfCancelled();
      if (image == null) return null;

      try {
        final img.Image cover = img.Image.fromBytes(
          width: image.width,
          height: image.height,
          bytes: image.pixels.buffer,
          numChannels: 4,
          order: img.ChannelOrder.bgra,
        );
        final coverFile = File('$targetDir${Platform.pathSeparator}$fileName');
        coverFile.parent.createSync(recursive: true);
        coverFile.writeAsBytesSync(img.encodeJpg(cover, quality: 85));
        return coverFile.path;
      } finally {
        image.dispose();
      }
    } on ImportCancelledException {
      rethrow;
    } catch (e) {
      debugPrint('获取封面失败: $e');
      return null;
    } finally {
      await doc?.dispose();
    }
  }

  /// 原生 SAF 选择器复制到应用 cache/import_cache 下的临时文件。
  static bool _isImportCachePath(String filePath) {
    final normalized = filePath.replaceAll('\\', '/');
    return normalized.contains('/cache/import_cache/');
  }

  static void _throwIfCancelled() {
    if (TransferManager.instance.isCancelRequested) {
      throw const ImportCancelledException();
    }
  }

  /// 分块流式复制文件，支持进度回调与用户停止（用于大文件）。
  static Future<void> _copyFileWithProgress(
    File source,
    File target, {
    void Function(int copied, int total)? onProgressBytes,
  }) async {
    final total = await source.length();
    final input = await source.open();
    final output = await target.open(mode: FileMode.write);
    var copied = 0;
    final buffer = Uint8List(256 * 1024);
    try {
      while (true) {
        _throwIfCancelled();
        final read = await input.readInto(buffer);
        if (read <= 0) break;
        await output.writeFrom(buffer, 0, read);
        copied += read;
        onProgressBytes?.call(copied, total);
      }
      await output.flush();
    } finally {
      await input.close();
      await output.close();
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
