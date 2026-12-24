import 'dart:io';
import 'package:flutter/foundation.dart';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';

import '../models/comic_model.dart';
import 'zip_importer.dart' show ImportProgress, ImportProgressCallback;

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

    _reportProgress(onProgress, '读取压缩包', 5, 100, '正在读取压缩包...');
    final Uint8List zipBytes = await File(resolvedZipPath).readAsBytes();
    final archive = ZipDecoder().decodeBytes(zipBytes);

    // 收集压缩包内所有 PDF 文件（按文件名自然排序保持章序：1,2,10 而非 1,10,2）
    final pdfEntries = <ArchiveFile>[];
    for (final file in archive.files) {
      if (file.isFile &&
          file.name.toLowerCase().endsWith('.pdf') &&
          !file.name.startsWith('__MACOSX')) {
        pdfEntries.add(file);
      }
    }
    pdfEntries.sort((a, b) => _naturalCompare(a.name, b.name));

    if (pdfEntries.isEmpty) {
      throw Exception('压缩包内没有找到 PDF 文件');
    }

    for (var comic in existingComics) {
      if (comic.name == comicName) {
        throw Exception('漫画 "$comicName" 已存在于书架中');
      }
    }

    // 建立应用目录结构
    final appDocDir = await getApplicationDocumentsDirectory();
    final comicDir = Directory(
      '${appDocDir.path}${Platform.pathSeparator}comics${Platform.pathSeparator}$comicName',
    );
    if (comicDir.existsSync()) {
      comicDir.deleteSync(recursive: true);
    }
    comicDir.createSync(recursive: true);

    _reportProgress(
      onProgress,
      '解析',
      10,
      100,
      '解析 ${pdfEntries.length} 个 PDF...',
    );

    final chapters = <Chapter>[];
    String? coverImagePath;

    for (var i = 0; i < pdfEntries.length; i++) {
      final entry = pdfEntries[i];
      final fileName = entry.name.split('/').last;
      final chapterDir = Directory(
        '${comicDir.path}${Platform.pathSeparator}chapters${Platform.pathSeparator}${i + 1}',
      );
      chapterDir.createSync(recursive: true);
      final outFile = File(
        '${chapterDir.path}${Platform.pathSeparator}$fileName',
      );
      outFile.writeAsBytesSync(entry.content);

      // 提取首页作为封面（取第一个 PDF 的首页）
      if (i == 0) {
        coverImagePath = await _renderCoverToFile(
          outFile.path,
          comicDir.path,
          'cover.jpg',
          onProgress,
        );
      }

      final chapterName = path.basenameWithoutExtension(fileName);
      chapters.add(Chapter(i + 1, outFile.path, const [], title: chapterName));

      _reportProgress(
        onProgress,
        '解析',
        10 + ((i + 1) / pdfEntries.length * 80).round(),
        100,
        '解析 $chapterName (${i + 1}/${pdfEntries.length})',
      );
    }

    _reportProgress(onProgress, '完成', 100, 100, '导入完成');
    return Comic(
      comicName,
      chapters,
      coverImagePath: coverImagePath,
      type: 'pdf',
    );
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
      await File(pdfPath).copy(savedPdf.path);

      final coverImagePath = await _renderCoverToFile(
        savedPdf.path,
        comicDir.path,
        'cover.jpg',
        onProgress,
      );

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
      _reportProgress(onProgress, '封面', 90, 100, '正在提取封面...');
      doc = await PdfDocument.openFile(pdfPath);
      if (doc.pages.isEmpty) return null;

      final page = doc.pages.first;
      // 按 480px 高渲染封面（够书架缩略图用，省内存）
      const double coverHeight = 480;
      final scale = coverHeight / page.height;
      final PdfImage? image = await page.render(
        fullWidth: page.width * scale,
        fullHeight: page.height * scale,
        backgroundColor: 0xFFFFFFFF,
      );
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
    } catch (e) {
      debugPrint('提取封面失败: $e');
      return null;
    } finally {
      await doc?.dispose();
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
