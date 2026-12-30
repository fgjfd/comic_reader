import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:fast_gbk/fast_gbk.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import '../models/comic_model.dart';
import 'app_config.dart';
import 'transfer_manager.dart';
import 'zip_importer.dart' show ImportProgress, ImportProgressCallback;

/// TXT 文件导入器
///
/// TXT 是纯文本，不做任何 HTML 转换（避免 HtmlWidget 解析开销导致加载慢）。
/// 导入时按配置（按段落/按行）拆分为多个章节（.txt），阅读时用 Flutter 原生 Text 渲染：
/// - 支持 UTF-8 / GBK 编码（自动探测，GBK 用 fast_gbk 解码）
/// - 拆分方式与数量可在"偏好 → TXT 设置"中调节，改后可对已有 TXT 重新拆分
/// - 保留 source.txt 原文，重新拆分时读取它
/// - 生成默认封面（书名文字图），不依赖外部图片
class TxtImporter {
  /// 导入 TXT 文件，返回 [Comic]（type = 'txt'）
  static Future<Comic?> importTxt({
    required String filePath,
    required List<Comic> existingComics,
    ImportProgressCallback? onProgress,
  }) async {
    final bookName = path.basenameWithoutExtension(filePath);
    for (final comic in existingComics) {
      if (comic.name == bookName) {
        throw Exception('文件 "$bookName" 已存在于书架中');
      }
    }
    _throwIfCancelled();
    _reportProgress(onProgress, '读取文本', 0, 100, '正在读取文本文件...');

    // 分块读取并实时上报进度，同时支持中途停止
    final inputFile = File(filePath);
    final totalBytes = await inputFile.length();
    final builder = BytesBuilder(copy: false);
    var readBytes = 0;
    await for (final chunk in inputFile.openRead()) {
      _throwIfCancelled();
      builder.add(chunk);
      readBytes += chunk.length;
      if (totalBytes > 0) {
        final fraction = (readBytes / totalBytes).clamp(0.0, 1.0);
        _reportProgress(
          onProgress,
          '读取文本',
          (fraction * 25).round(),
          100,
          '正在读取文本文件 ${(fraction * 100).round()}%',
        );
      }
    }
    final bytes = builder.takeBytes();
    final text = _decodeText(bytes);
    if (text.trim().isEmpty) {
      throw Exception('文件内容为空');
    }
    _throwIfCancelled();

    // 写入应用目录
    final appDocDir = await getApplicationDocumentsDirectory();
    final comicDir = Directory(
      '${appDocDir.path}${Platform.pathSeparator}comics${Platform.pathSeparator}$bookName',
    );
    if (comicDir.existsSync()) {
      comicDir.deleteSync(recursive: true);
    }
    comicDir.createSync(recursive: true);

    // 保存原文（重新拆分章节时使用）
    final sourceFile = File(
      '${comicDir.path}${Platform.pathSeparator}source.txt',
    );
    sourceFile.writeAsStringSync(text, flush: true);

    // 按配置拆章
    final chapterList = _writeChapters(
      comicDir,
      text,
      onProgress: onProgress,
    );

    // 默认封面：生成带书名的图
    final coverPath = await _generateCover(bookName, comicDir.path);

    return Comic(
      bookName,
      chapterList,
      originalChapterCount: chapterList.length,
      coverImagePath: coverPath,
      type: 'txt',
    );
  }

  /// 重新拆分已有 TXT：按当前配置重写章节文件。
  ///
  /// 读取 comic 目录下的 source.txt 原文，按拆分方式/数量重写 chapters/，
  /// 返回新的章节列表（调用方负责更新 Comic 对象并保存）。
  /// 若 source.txt 缺失（旧版本导入），返回 null。
  static Future<List<Chapter>?> resplitChapters(Comic comic) async {
    final appDocDir = await getApplicationDocumentsDirectory();
    final comicDir = Directory(
      '${appDocDir.path}${Platform.pathSeparator}comics${Platform.pathSeparator}${comic.name}',
    );
    final sourceFile = File(
      '${comicDir.path}${Platform.pathSeparator}source.txt',
    );
    if (!sourceFile.existsSync()) return null;

    final text = sourceFile.readAsStringSync();
    if (text.trim().isEmpty) return null;

    // 清空旧章节目录
    final chaptersDir = Directory(
      '${comicDir.path}${Platform.pathSeparator}chapters',
    );
    if (chaptersDir.existsSync()) {
      chaptersDir.deleteSync(recursive: true);
    }
    chaptersDir.createSync(recursive: true);

    return _writeChapters(comicDir, text);
  }

  /// 按当前配置把文本拆章写入 chapters/，返回章节列表
  static List<Chapter> _writeChapters(
    Directory comicDir,
    String text, {
    ImportProgressCallback? onProgress,
  }) {
    final cfg = AppConfig();
    final splitByParagraph = cfg.txtSplitByParagraph;
    final perChapter = splitByParagraph
        ? cfg.txtParagraphsPerChapter
        : cfg.txtLinesPerChapter;

    final chapterTexts = splitByParagraph
        ? _splitByParagraphs(text, perChapter)
        : _splitByLines(text, perChapter);

    final chaptersDir = Directory(
      '${comicDir.path}${Platform.pathSeparator}chapters',
    );
    chaptersDir.createSync(recursive: true);

    final chapterList = <Chapter>[];
    for (var i = 0; i < chapterTexts.length; i++) {
      _throwIfCancelled();
      final txtFile = File(
        '${chaptersDir.path}${Platform.pathSeparator}${i + 1}.txt',
      );
      txtFile.writeAsStringSync(chapterTexts[i], flush: true);
      chapterList.add(
        Chapter(i + 1, txtFile.path, const [], title: '第 ${i + 1} 章'),
      );
      if (chapterTexts.isNotEmpty) {
        final fraction = (i + 1) / chapterTexts.length;
        _reportProgress(
          onProgress,
          '生成章节',
          25 + (fraction * 65).round(),
          100,
          '正在生成章节 (${i + 1}/${chapterTexts.length})',
        );
      }
    }
    return chapterList;
  }

  static void _throwIfCancelled() {
    if (TransferManager.instance.isCancelRequested) {
      throw const ImportCancelledException();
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

  /// 按段落拆章：
  /// - 段落 = 空行分隔的文本块（保留块内原文换行）
  /// - 每 [paragraphsPerChapter] 段合并为一章
  static List<String> _splitByParagraphs(
    String text,
    int paragraphsPerChapter,
  ) {
    // 先按空行切分为段落（\n\n 或 \n\s*\n），保留段落内部换行
    final paragraphs = <String>[];
    final current = StringBuffer();
    var paragraphLineCount = 0;

    void flushParagraph() {
      final content = current.toString();
      if (content.trim().isNotEmpty) {
        paragraphs.add(content);
      }
      current.clear();
      paragraphLineCount = 0;
    }

    for (final line in text.split(RegExp(r'\r\n|\r|\n'))) {
      if (line.trim().isEmpty) {
        // 空行 = 段落边界
        flushParagraph();
        continue;
      }
      if (paragraphLineCount > 0) {
        current.write('\n');
      }
      current.write(line);
      paragraphLineCount++;
    }
    flushParagraph();

    if (paragraphs.isEmpty) return [text];

    // 每 N 段一章
    final chapters = <String>[];
    for (var i = 0; i < paragraphs.length; i += paragraphsPerChapter) {
      final end = (i + paragraphsPerChapter).clamp(0, paragraphs.length);
      chapters.add(paragraphs.sublist(i, end).join('\n\n'));
    }
    return chapters;
  }

  /// 按行拆章：每 [linesPerChapter] 行一章（保留原文结构）
  static List<String> _splitByLines(String text, int linesPerChapter) {
    final lines = text.split(RegExp(r'\r\n|\r|\n'));
    final chapters = <String>[];
    for (var i = 0; i < lines.length; i += linesPerChapter) {
      final end = (i + linesPerChapter).clamp(0, lines.length);
      chapters.add(lines.sublist(i, end).join('\n'));
    }
    return chapters.where((c) => c.trim().isNotEmpty).toList();
  }

  /// 解码文本：UTF-8 优先，失败回退 GBK
  static String _decodeText(Uint8List bytes) {
    try {
      return utf8.decode(bytes);
    } catch (_) {
      try {
        return gbk.decode(bytes);
      } catch (_) {
        // 最后尝试宽松 UTF-8
        return utf8.decode(bytes, allowMalformed: true);
      }
    }
  }

  /// 生成默认封面：书名文字图（深色底 + 书名）
  static Future<String?> _generateCover(
    String title,
    String comicDirPath,
  ) async {
    try {
      const width = 600;
      const height = 900;

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      // 背景：深蓝渐变色
      final rect = Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
      final paint = Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF3A5A80), Color(0xFF1E3048)],
        ).createShader(rect);
      canvas.drawRect(rect, paint);

      // 顶部书名（大号，白色，最多两行）
      final tp = TextPainter(
        text: TextSpan(
          text: title,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 44,
            fontWeight: FontWeight.bold,
            height: 1.3,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 2,
        ellipsis: '...',
      )..layout(maxWidth: width - 80);
      tp.paint(canvas, const Offset(40, 120));

      // 中部类型标识
      final lp = TextPainter(
        text: const TextSpan(
          text: 'TXT',
          style: TextStyle(
            color: Color(0xFF9FB8D4),
            fontSize: 36,
            letterSpacing: 8,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      lp.paint(
        canvas,
        Offset((width - lp.width) / 2, height / 2 - lp.height / 2),
      );

      // 底部装饰线
      final linePaint = Paint()
        ..color = const Color(0x669FB8D4)
        ..strokeWidth = 3;
      canvas.drawLine(
        const Offset(40, height - 100),
        Offset(width - 40, height - 100),
        linePaint,
      );

      final picture = recorder.endRecording();
      final image = await picture.toImage(width, height);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (byteData == null) {
        throw Exception('封面生成失败');
      }

      final coverFile = File(
        '${comicDirPath}${Platform.pathSeparator}cover.png',
      );
      coverFile.writeAsBytesSync(byteData.buffer.asUint8List());
      return coverFile.path;
    } catch (e) {
      debugPrint('生成封面失败: $e');
      return null;
    }
  }
}
