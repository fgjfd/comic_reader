import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:epub_pro/epub_pro.dart';
import 'package:fast_gbk/fast_gbk.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:xml/xml.dart';

import '../models/comic_model.dart';
import 'image_dimension_reader.dart';
import 'transfer_manager.dart';
import 'zip_importer.dart' show ImportProgress, ImportProgressCallback;

/// 章节中间数据（统一 epub_pro 解析与 GBK 兜底解析的输出）
class _ChapterData {
  final String title;
  final String href;
  final String htmlContent;

  _ChapterData({
    required this.title,
    required this.href,
    required this.htmlContent,
  });
}

/// 漫画分组：一个 NCX 顶层节点（卷/话）对应一个章节（懒加载引用版）
class _ComicGroupRef {
  final String title;
  final List<EpubChapterRef> pages;

  _ComicGroupRef({required this.title, required this.pages});
}

/// EPUB 电子书导入器
///
/// 支持两种内容类型：
/// - 文本型（绝大多数 EPUB）：HTML 章节 + 内嵌图片
/// - 漫画型（固定版式 FXL）：每章一张/多张图片，映射到现有漫画模型
///
/// 兼容 UTF-8 与 GBK 编码（GBK 通过手动解压 ZIP 兜底）。
class EpubImporter {
  /// 导入 EPUB 文件，返回 [Comic]（type = 'epub' 或 'comic'）
  ///
  /// [filePath] 为 null 时弹出文件选择器；非 null 时直接导入该文件（批量导入用）
  static Future<Comic?> importEpub(
    List<Comic> existingComics, {
    ImportProgressCallback? onProgress,
    String? filePath,
  }) async {
    _reportProgress(onProgress, '选择文件', 0, 100, '等待选择文件...');

    String? epubPath = filePath;
    if (epubPath == null) {
      FilePickerResult? result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['epub'],
        allowMultiple: false,
      );

      if (result == null || result.files.isEmpty) {
        return null;
      }
      epubPath = result.files.single.path;
    }

    final String bookName = path.basenameWithoutExtension(epubPath!);

    for (var comic in existingComics) {
      if (comic.name == bookName) {
        throw Exception('电子书 "$bookName" 已存在于书架中');
      }
    }

    _throwIfCancelled();
    _reportProgress(onProgress, '读取文件', 5, 100, '正在读取 EPUB 文件...');
    final epubFile = File(epubPath);
    final totalBytes = await epubFile.length();
    final byteBuilder = BytesBuilder(copy: false);
    var readBytes = 0;
    await for (final chunk in epubFile.openRead()) {
      _throwIfCancelled();
      byteBuilder.add(chunk);
      readBytes += chunk.length;
      if (totalBytes > 0) {
        final fraction = (readBytes / totalBytes).clamp(0.0, 1.0);
        _reportProgress(
          onProgress,
          '读取文件',
          5 + (fraction * 10).round(),
          100,
          '正在读取 EPUB 文件 ${(fraction * 100).round()}%',
        );
      }
    }
    final Uint8List bytes = byteBuilder.takeBytes();
    _throwIfCancelled();

    Directory appDocDir = await getApplicationDocumentsDirectory();
    Directory comicDir = Directory(
      '${appDocDir.path}${Platform.pathSeparator}comics${Platform.pathSeparator}$bookName',
    );
    if (comicDir.existsSync()) {
      comicDir.deleteSync(recursive: true);
    }
    comicDir.createSync(recursive: true);

    // 首选 epub_pro 懒加载解析（openBook 不加载全部内容，避免大文件内存溢出闪退）
    _reportProgress(onProgress, '解析文件', 15, 100, '正在解析 EPUB 结构...');
    EpubBookRef bookRef;
    try {
      bookRef = await EpubReader.openBook(bytes);
    } catch (e) {
      try {
        return _importWithGbkFallback(bytes, bookName, comicDir, onProgress);
      } catch (gbkError) {
        throw Exception('EPUB 解析失败: $e');
      }
    }

    final String contentDir = bookRef.schema?.contentDirectoryPath ?? '';

    // 漫画型：懒加载逐页处理，避免整本读入内存导致闪退
    if (await _isComicTypeRef(bookRef)) {
      return _importComicEpubRef(bookRef, bookName, comicDir, onProgress);
    }

    // 文本型：需要全量内容做 CSS 内联/图片重写
    _reportProgress(onProgress, '解析文件', 15, 100, '正在读取全部章节...');
    EpubBook book = await EpubReader.readBook(bytes);

    final List<EpubChapter> chapters = _flattenChapters(book.chapters);
    if (chapters.isEmpty) {
      throw Exception('EPUB 中没有可读章节');
    }

    // 文本资源（CSS / 图片），key 为相对 OPF 目录的 href
    final Map<String, String> cssFiles = {};
    book.content?.css.forEach((key, value) {
      cssFiles[key] = value.content ?? '';
    });
    final Map<String, Uint8List> imageFiles = {};
    book.content?.images.forEach((key, value) {
      if (value.content != null) {
        imageFiles[key] = Uint8List.fromList(value.content!);
      }
    });

    final List<_ChapterData> chapterData = chapters
        .map(
          (c) => _ChapterData(
            title:
                c.title ??
                path.basenameWithoutExtension(c.contentFileName ?? ''),
            href: c.contentFileName ?? '',
            htmlContent: c.htmlContent ?? '',
          ),
        )
        .toList();

    return _importTextEpub(
      book,
      chapterData,
      bookName,
      comicDir,
      contentDir,
      cssFiles,
      imageFiles,
      onProgress,
    );
  }

  /// 判断是否为漫画型（懒加载版本，仅读取少量章节内容抽样）
  static Future<bool> _isComicTypeRef(EpubBookRef bookRef) async {
    // 1. OPF 元数据中的渲染标记：
    //    - rendition:layout=pre-paginated（EPUB3 标准）
    //    - fixed-layout=true / book-type=comic（常见非标标记）
    final metas = bookRef.schema?.package?.metadata?.metaItems ?? [];
    for (final meta in metas) {
      final name = meta.name?.toLowerCase() ?? '';
      final content = meta.content?.toLowerCase() ?? '';
      if (name == 'rendition:layout' && content == 'pre-paginated') {
        return true;
      }
      if ((name == 'fixed-layout' || name == 'fixedlayout') &&
          content == 'true') {
        return true;
      }
      if (name == 'book-type' && content == 'comic') {
        return true;
      }
    }

    // 2. 启发式抽样：读取前 3 个叶子章节，若每章至少 1 张图且正文极少则为漫画
    final refs = bookRef.getChapters();
    if (refs.isEmpty) return false;

    // 展平取前 3 个叶子
    final leaves = <EpubChapterRef>[];
    void collect(List<EpubChapterRef> chs) {
      for (final c in chs) {
        if (c.subChapters.isEmpty) {
          leaves.add(c);
        } else {
          collect(c.subChapters);
        }
        if (leaves.length >= 3) return;
      }
    }

    collect(refs);
    if (leaves.isEmpty) return false;

    int imgCount = 0;
    int textLen = 0;
    for (final leaf in leaves) {
      final html = await leaf.readHtmlContent();
      imgCount += RegExp('<img', caseSensitive: false).allMatches(html).length;
      textLen += html.replaceAll(RegExp(r'<[^>]+>'), '').length;
    }
    if (imgCount < leaves.length) return false;
    return textLen / leaves.length < 200;
  }

  /// 展平章节层级（NCX 可能有卷/章多级，阅读器按平铺展示）
  static List<EpubChapter> _flattenChapters(List<EpubChapter> chapters) {
    final result = <EpubChapter>[];
    for (final c in chapters) {
      result.add(c);
      result.addAll(_flattenChapters(c.subChapters));
    }
    return result;
  }

  /// 导入文本型 EPUB
  static Future<Comic> _importTextEpub(
    EpubBook book,
    List<_ChapterData> chapters,
    String bookName,
    Directory comicDir,
    String contentDir,
    Map<String, String> cssFiles,
    Map<String, Uint8List> imageFiles,
    ImportProgressCallback? onProgress,
  ) async {
    Directory chaptersDir = Directory(
      '${comicDir.path}${Platform.pathSeparator}chapters',
    );
    chaptersDir.createSync(recursive: true);
    Directory imagesDir = Directory(
      '${comicDir.path}${Platform.pathSeparator}images',
    );
    imagesDir.createSync(recursive: true);

    // 封面
    String? coverImagePath;
    if (book.coverImage != null) {
      try {
        final coverFile = File(
          '${comicDir.path}${Platform.pathSeparator}cover.jpg',
        );
        coverFile.writeAsBytesSync(img.encodeJpg(book.coverImage!));
        coverImagePath = coverFile.path;
      } catch (e) {
        debugPrint('保存封面失败: $e');
      }
    }

    // 已写入的图片：fullRel -> 绝对路径（同一张图只写一次）
    final Map<String, String> savedImages = {};
    final List<Chapter> chapterList = [];
    final total = chapters.length;

    // 章节去重：同一 href 的章节（NCX 可能重复引用）只保留第一个，
    // 避免正文出现重复章节标题（如"第一章"出现两次）
    final seenHrefs = <String>{};
    final dedupedChapters = chapters
        .where((ch) => seenHrefs.add(ch.href))
        .toList();

    for (var i = 0; i < dedupedChapters.length; i++) {
      _throwIfCancelled();
      final ch = dedupedChapters[i];
      final html = _rewriteHtml(
        ch.htmlContent,
        contentDir: contentDir,
        chapterHref: ch.href,
        cssFiles: cssFiles,
        imageFiles: imageFiles,
        imagesDir: imagesDir,
        savedImages: savedImages,
      );

      final htmlFile = File(
        '${chaptersDir.path}${Platform.pathSeparator}${i + 1}.html',
      );
      htmlFile.writeAsStringSync(html);
      chapterList.add(Chapter(i + 1, htmlFile.path, const [], title: ch.title));

      _reportProgress(
        onProgress,
        '写入章节',
        40 + ((i + 1) / total * 50).round(),
        100,
        '正在写入章节 ${i + 1}/${total}...',
      );
    }

    return Comic(
      bookName,
      chapterList,
      coverImagePath: coverImagePath,
      type: 'epub',
    );
  }

  /// 重写 HTML：
  /// 1. 将 <link rel="stylesheet"> 内联为 <style>（fwfh 不支持外部 CSS）
  /// 2. 将 <img src> 重写为绝对 file:// 路径（fwfh 支持 file: 协议）
  /// 3. CSS 中的 text-indent（首行缩进）转为全角空格（fwfh 不支持该属性）
  static String _rewriteHtml(
    String rawHtml, {
    required String contentDir,
    required String chapterHref,
    required Map<String, String> cssFiles,
    required Map<String, Uint8List> imageFiles,
    required Directory imagesDir,
    required Map<String, String> savedImages,
  }) {
    var html = rawHtml;

    // 收集所有 CSS 内容，判断是否存在首行缩进规则
    final cssText = cssFiles.values.join('\n');
    final hasTextIndent = RegExp(
      r'text-indent\s*:\s*[1-9]',
      caseSensitive: false,
    ).hasMatch(cssText);

    // CSS 内联
    html = html.replaceAllMapped(
      RegExp(
        r'<link[^>]*rel=["\x27]stylesheet["\x27][^>]*>',
        caseSensitive: false,
      ),
      (match) {
        final tag = match.group(0)!;
        final hrefMatch = RegExp(
          r'href=["\x27]([^"\x27]+)["\x27]',
          caseSensitive: false,
        ).firstMatch(tag);
        if (hrefMatch == null) return '';
        final href = hrefMatch.group(1)!;
        final cssKey = _lookupKey(cssFiles, contentDir, chapterHref, href);
        if (cssKey == null) return '';
        return '<style>${cssFiles[cssKey]}</style>';
      },
    );

    // img src 重写为 file:// 绝对路径
    html = html.replaceAllMapped(
      RegExp(
        r'(<img[^>]*src=["\x27])([^"\x27]+)(["\x27][^>]*>)',
        caseSensitive: false,
      ),
      (match) {
        final src = match.group(2)!;
        final imgKey = _lookupKey(imageFiles, contentDir, chapterHref, src);
        if (imgKey == null) return match.group(0)!;

        String? absPath = savedImages[imgKey];
        if (absPath == null) {
          try {
            final target = File(
              '${imagesDir.path}${Platform.pathSeparator}${imgKey.replaceAll('/', Platform.pathSeparator)}',
            );
            target.parent.createSync(recursive: true);
            target.writeAsBytesSync(imageFiles[imgKey]!);
            absPath = target.path;
            savedImages[imgKey] = absPath;
          } catch (e) {
            debugPrint('保存图片失败: $e');
            return match.group(0)!;
          }
        }
        return '${match.group(1)}file:///${absPath.replaceAll('\\', '/')}${match.group(3)}';
      },
    );

    // 首行缩进：CSS 有 text-indent 时，给 <p> 内容开头插入两个全角空格，
    // 模拟 fwfh 不支持的 text-indent: 2em（仅对非空段落，且避免嵌套重复）
    if (hasTextIndent) {
      html = _applyFirstLineIndent(html);
    }

    // 提取 <body> 内容并保留 <head> 中的 <style>：
    // 避免 html/head/meta/title 等标签被渲染出来造成重复标题（如"第一章"出现两次）
    html = _extractBodyContent(html);

    return html;
  }

  /// 从完整 HTML 文档中提取正文内容。
  ///
  /// 保留 <head> 里的 <style>（CSS 内联后的样式需要生效），
  /// 丢弃 <html>/<head>/<meta>/<title> 等文档结构标签，
  /// 避免 fwfh 渲染时将标题等信息重复展示。
  static String _extractBodyContent(String html) {
    // 先收集 <head> 中的 <style> 块
    final styles = RegExp(
      r'<style[\s\S]*?</style>',
      caseSensitive: false,
    ).allMatches(html).map((m) => m.group(0)!).join('\n');

    // 提取 <body> 内容
    final bodyMatch = RegExp(
      r'<body[^>]*>([\s\S]*?)</body>',
      caseSensitive: false,
    ).firstMatch(html);

    var body = bodyMatch?.group(1) ?? html;

    // 清理残留的文档级标签（html/head/meta/title 等）
    body = body
        .replaceAll(RegExp(r'<html[^>]*>', caseSensitive: false), '')
        .replaceAll(RegExp(r'</html>', caseSensitive: false), '')
        .replaceAll(RegExp(r'<head[^>]*>', caseSensitive: false), '')
        .replaceAll(RegExp(r'</head>', caseSensitive: false), '')
        .replaceAll(RegExp(r'<meta[^>]*>', caseSensitive: false), '')
        .replaceAll(
          RegExp(r'<title[^>]*>[\s\S]*?</title>', caseSensitive: false),
          '',
        )
        .replaceAll(RegExp(r'<!DOCTYPE[^>]*>', caseSensitive: false), '')
        .replaceAll(RegExp(r'<link[^>]*>', caseSensitive: false), '')
        .trim();

    if (styles.isNotEmpty) {
      return '$styles\n$body';
    }
    return body;
  }

  /// 给每个 <p> 段落开头加两个全角空格（模拟首行缩进）
  static String _applyFirstLineIndent(String html) {
    return html.replaceAllMapped(
      RegExp(r'<p[^>]*>([^<]*)', caseSensitive: false),
      (match) {
        final tag = match.group(0)!;
        final content = match.group(1) ?? '';
        final trimmed = content.trimLeft();
        // 已有全角空格开头的段落跳过
        if (trimmed.startsWith('\u3000\u3000')) return tag;
        return tag.replaceFirst(content, '\u3000\u3000$content');
      },
    );
  }

  /// 在资源表中查找资源 key。
  /// [rel] 是 HTML 内的相对引用，基于章节文件所在目录解析，
  /// 同时尝试相对 OPF 目录、相对内容根目录等候选。
  static String? _lookupKey(
    Map<String, dynamic> map,
    String contentDir,
    String chapterHref,
    String rel,
  ) {
    if (map.isEmpty || rel.isEmpty) return null;

    // 绝对路径引用
    if (map.containsKey(rel)) return rel;

    final candidates = <String>[];
    final joined = path.posix.normalize(
      path.posix.join(path.posix.dirname(chapterHref), rel),
    );
    candidates.add(joined);
    candidates.add(rel);
    if (contentDir.isNotEmpty) {
      candidates.add(path.posix.normalize('$contentDir/$joined'));
      candidates.add(path.posix.normalize('$contentDir/$rel'));
    }
    // 去掉 query/fragment
    candidates.addAll(
      candidates.map((c) => c.split('#').first.split('?').first).toList(),
    );
    for (final c in candidates) {
      if (map.containsKey(c)) return c;
    }
    return null;
  }

  /// 导入漫画型 EPUB（FXL）。
  ///
  /// 分组策略（优先序）：
  /// 1. NCX 有层级（卷/话 -> 页）：按顶层节点分组，每组合并所有页图片为一章
  /// 2. NCX 平铺且每章仅一页（如"第001页"）：识别为无分组漫画，
  ///    合并为整本 1 个章节，连续滑动阅读
  /// 导入漫画型 EPUB（FXL），懒加载逐页处理。
  ///
  /// 与文本型不同，这里不把整本书读入内存：按需读取章节 HTML 与图片字节，
  /// 图片宽高通过读文件头获取（不解码整图），
  /// 避免大体积漫画 EPUB（几十 MB、上百页图）在导入时内存溢出闪退。
  ///
  /// 分组策略（优先序）：
  /// 1. NCX 有层级（卷/话 -> 页）：按顶层节点分组，每组合并所有页图片为一章
  /// 2. NCX 平铺且每章仅一页（如"第001页"）：识别为无分组漫画，
  ///    合并为整本 1 个章节，连续滑动阅读
  static Future<Comic> _importComicEpubRef(
    EpubBookRef bookRef,
    String bookName,
    Directory comicDir,
    ImportProgressCallback? onProgress,
  ) async {
    String? coverImagePath;
    try {
      final cover = await bookRef.readCover();
      if (cover != null) {
        final coverFile = File(
          '${comicDir.path}${Platform.pathSeparator}cover.jpg',
        );
        coverFile.writeAsBytesSync(img.encodeJpg(cover));
        coverImagePath = coverFile.path;
      }
    } catch (e) {
      debugPrint('保存封面失败: $e');
    }

    final contentDir = bookRef.schema?.contentDirectoryPath ?? '';
    final imageRefs = bookRef.content?.images ?? const {};

    // 收集分组：每个顶层 NCX 节点 = 一个候选组（不加载内容）
    final groups = <_ComicGroupRef>[];
    for (final top in bookRef.getChapters()) {
      final pages = <EpubChapterRef>[];
      _collectLeafChapterRefs(top, pages);
      if (pages.isEmpty) continue;
      groups.add(
        _ComicGroupRef(
          title:
              top.title ??
              path.basenameWithoutExtension(top.contentFileName ?? ''),
          pages: pages,
        ),
      );
    }

    if (groups.isEmpty) {
      throw Exception('EPUB 中没有可读的图片章节');
    }

    // 平铺页码模式检测：
    // - 绝大多数组为单页（每页一个 navPoint）
    // - 没有真正的"卷/话"分组（多页组）
    // - 内容组的标题为页码式（"第N页"/纯数字），允许少量封面/说明页（如 CoverPage/Notices）
    final multiPageGroups = groups.where((g) => g.pages.length > 1).toList();
    final contentGroups = groups
        .where((g) => !_isPageNumberTitle(g.title))
        .toList();
    final pageTitleRatio = groups.isEmpty
        ? 0
        : (groups.length - contentGroups.length) / groups.length;

    final isFlatPages =
        groups.length > 5 && multiPageGroups.isEmpty && pageTitleRatio >= 0.8;

    final List<_ComicGroupRef> finalGroups;
    if (isFlatPages) {
      final allPages = groups.expand((g) => g.pages).toList();
      finalGroups = [_ComicGroupRef(title: bookName, pages: allPages)];
      debugPrint('检测到平铺页码式漫画，合并为整本 1 章（${allPages.length} 页）');
    } else {
      finalGroups = groups;
    }

    final List<Chapter> chapterList = [];
    final total = finalGroups.length;
    var chapterNumber = 1;

    for (var gi = 0; gi < total; gi++) {
      _throwIfCancelled();
      final group = finalGroups[gi];
      final chapterDir = Directory(
        '${comicDir.path}${Platform.pathSeparator}chapters${Platform.pathSeparator}$chapterNumber',
      );
      chapterDir.createSync(recursive: true);

      final List<ComicImage> images = [];
      var position = 0;

      for (final pageRef in group.pages) {
        _throwIfCancelled();
        String html = '';
        try {
          html = await pageRef.readHtmlContent();
        } catch (e) {
          debugPrint('读取章节 HTML 失败: $e');
        }

        final imgSrcs = RegExp(
          r'<img[^>]*src=["\x27]([^"\x27]+)["\x27]',
          caseSensitive: false,
        ).allMatches(html).map((m) => m.group(1)!).toList();

        for (final src in imgSrcs) {
          _throwIfCancelled();
          final imgKey = _lookupKey(
            imageRefs,
            contentDir,
            pageRef.contentFileName ?? '',
            src,
          );
          if (imgKey == null) continue;

          Uint8List? bytes;
          try {
            final data = await imageRefs[imgKey]!.readContentAsBytes();
            bytes = Uint8List.fromList(data);
          } catch (e) {
            debugPrint('读取图片失败: $e');
            continue;
          }

          final ext = path.extension(imgKey);
          final imgFile = File(
            '${chapterDir.path}${Platform.pathSeparator}${position + 1}${ext.isEmpty ? '.jpg' : ext}',
          );
          imgFile.writeAsBytesSync(bytes);

          // 通过文件头读取宽高（毫秒级，不解码整图）
          int width = 1920;
          int height = 1080;
          try {
            final size = await ImageDimensionReader.read(imgFile.path);
            if (size != null) {
              width = size.width.toInt();
              height = size.height.toInt();
            }
          } catch (e) {}

          images.add(ComicImage(imgFile.path, width, height, position));
          position++;
          bytes = null; // 释放引用
        }
      }

      if (images.isNotEmpty) {
        chapterList.add(
          Chapter(chapterNumber, chapterDir.path, images, title: group.title),
        );
        chapterNumber++;
      }

      _reportProgress(
        onProgress,
        '写入章节',
        40 + ((gi + 1) / total * 50).round(),
        100,
        '正在写入章节 ${gi + 1}/${total}...',
      );
    }

    if (chapterList.isEmpty) {
      throw Exception('EPUB 中没有可读的图片章节');
    }

    return Comic(
      bookName,
      chapterList,
      coverImagePath: coverImagePath,
      type: 'comic',
    );
  }

  /// 递归收集章节引用下的所有"叶子页"（含自身若为叶子）
  static void _collectLeafChapterRefs(
    EpubChapterRef chapter,
    List<EpubChapterRef> result,
  ) {
    if (chapter.subChapters.isEmpty) {
      result.add(chapter);
      return;
    }
    for (final sub in chapter.subChapters) {
      _collectLeafChapterRefs(sub, result);
    }
  }

  /// 是否为页码式标题（"第001页"、"第1页"、"001"、"Page 1"）
  static bool _isPageNumberTitle(String title) {
    final t = title.trim();
    if (RegExp(r'^\d+$').hasMatch(t)) return true;
    if (RegExp(r'^第\d+页?$').hasMatch(t)) return true;
    if (RegExp(r'^page\s*\d+$', caseSensitive: false).hasMatch(t)) return true;
    return false;
  }

  // ---------------- GBK 兜底解析 ----------------

  /// 当 epub_pro 的 UTF-8 严格解码失败时（老 EPUB 常为 GBK/GB2312 编码），
  /// 手动解压 ZIP 并用 GBK 解码 HTML。
  static Future<Comic> _importWithGbkFallback(
    Uint8List bytes,
    String bookName,
    Directory comicDir,
    ImportProgressCallback? onProgress,
  ) async {
    final archive = ZipDecoder().decodeBytes(bytes);

    // 1. container.xml -> OPF 路径
    final containerFile = archive.findFile('META-INF/container.xml');
    if (containerFile == null) {
      throw Exception('无效的 EPUB：缺少 META-INF/container.xml');
    }
    final containerXml = XmlDocument.parse(
      _decodeAny(containerFile.readBytes()!),
    );
    final opfPath = containerXml
        .findAllElements('rootfile')
        .map((e) => e.getAttribute('full-path'))
        .firstWhere((p) => p != null && p.isNotEmpty, orElse: () => null);
    if (opfPath == null) {
      throw Exception('无效的 EPUB：container.xml 中缺少 OPF 路径');
    }

    // 2. OPF：metadata / manifest / spine
    final opfFile = archive.findFile(opfPath);
    if (opfFile == null) {
      throw Exception('无效的 EPUB：找不到 OPF 文件 $opfPath');
    }
    final opfXml = XmlDocument.parse(_decodeAny(opfFile.readBytes()!));

    String title = bookName;
    final titleEl = opfXml.findAllElements('title').firstOrNull;
    if (titleEl != null && titleEl.innerText.trim().isNotEmpty) {
      title = titleEl.innerText.trim();
    }

    final manifestItems = <String, XmlElement>{};
    final manifestHrefs = <String>{};
    for (final item in opfXml.findAllElements('item')) {
      final id = item.getAttribute('id');
      final href = item.getAttribute('href');
      if (id != null && href != null) {
        manifestItems[id] = item;
        manifestHrefs.add(href);
      }
    }

    final spineHrefs = <String>[];
    for (final itemref in opfXml.findAllElements('itemref')) {
      final idref = itemref.getAttribute('idref');
      final item = manifestItems[idref];
      if (item != null) {
        final href = item.getAttribute('href');
        if (href != null) spineHrefs.add(href);
      }
    }
    if (spineHrefs.isEmpty) {
      throw Exception('无效的 EPUB：spine 为空');
    }

    // 3. 图片资源
    final Map<String, Uint8List> imageFiles = {};
    for (final href in manifestHrefs) {
      final mediaType =
          manifestItems.values
              .where((i) => i.getAttribute('href') == href)
              .firstOrNull
              ?.getAttribute('media-type') ??
          '';
      if (!mediaType.startsWith('image/')) continue;
      final f = archive.findFile(_resolveOpfPath(opfPath, href));
      if (f != null) {
        imageFiles[href] = f.readBytes()!;
      }
    }

    // 4. NCX 目录标题
    final titlesByHref = <String, String>{};
    final ncxHref = manifestItems.values
        .where(
          (i) =>
              (i.getAttribute('media-type') ?? '') ==
              'application/x-dtbncx+xml',
        )
        .map((i) => i.getAttribute('href'))
        .firstWhere((h) => h != null, orElse: () => null);
    if (ncxHref != null) {
      final ncxFile = archive.findFile(_resolveOpfPath(opfPath, ncxHref));
      if (ncxFile != null) {
        try {
          final ncxXml = XmlDocument.parse(_decodeAny(ncxFile.readBytes()!));
          for (final navPoint in ncxXml.findAllElements('navPoint')) {
            final src = navPoint
                .findElements('content')
                .firstOrNull
                ?.getAttribute('src');
            final text = navPoint
                .findElements('text')
                .firstOrNull
                ?.innerText
                .trim();
            if (src != null && text != null && text.isNotEmpty) {
              titlesByHref[src.split('#').first] = text;
            }
          }
        } catch (e) {
          debugPrint('解析 NCX 失败: $e');
        }
      }
    }

    // 5. 组装章节数据（仅文本型兜底）
    final List<_ChapterData> chapterData = [];
    for (final href in spineHrefs) {
      final f = archive.findFile(_resolveOpfPath(opfPath, href));
      if (f == null) continue;
      final html = _decodeAny(f.readBytes()!);
      final cleanHref = href.split('#').first;
      chapterData.add(
        _ChapterData(
          title:
              titlesByHref[cleanHref] ??
              path.basenameWithoutExtension(cleanHref),
          href: cleanHref,
          htmlContent: html,
        ),
      );
    }

    final contentDir = path.posix.dirname(opfPath);

    return _importTextEpub(
      // 无封面（GBK 兜底不提取封面）
      EpubBook(title: title, chapters: const []),
      chapterData,
      title,
      comicDir,
      contentDir,
      const {},
      imageFiles,
      onProgress,
    );
  }

  static String _resolveOpfPath(String opfPath, String href) {
    return path.posix.normalize(
      path.posix.join(path.posix.dirname(opfPath), href),
    );
  }

  /// 先按 UTF-8 解码，失败则用 GBK
  static String _decodeAny(List<int> bytes) {
    try {
      return utf8.decode(bytes);
    } catch (_) {
      return gbk.decode(bytes);
    }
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
}
