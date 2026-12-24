// 验证漫画型 EPUB 懒加载导入（模拟 _importComicEpubRef 核心流程）
// 运行: dart run tool/analyze_epub.dart "E:\東方茨歌仙 - 話001-006.epub"
import 'dart:io';

import 'package:epub_pro/epub_pro.dart';

Future<void> main(List<String> args) async {
  final epubPath = args.isNotEmpty ? args[0] : '';
  if (epubPath.isEmpty || !File(epubPath).existsSync()) {
    print('未找到 EPUB: $epubPath');
    return;
  }
  final bytes = await File(epubPath).readAsBytes();
  print('文件: $epubPath (${(bytes.length / 1024 / 1024).toStringAsFixed(1)} MB)');

  // 懒加载：不读内容
  final bookRef = await EpubReader.openBook(bytes);
  print('书名: ${bookRef.title}');
  print('contentDirectoryPath: ${bookRef.schema?.contentDirectoryPath}');

  // 漫画型判断（与 _isComicTypeRef 相同的 meta 判断）
  final metas = bookRef.schema?.package?.metadata?.metaItems ?? [];
  bool isComic = false;
  for (final meta in metas) {
    final name = meta.name?.toLowerCase() ?? '';
    final content = meta.content?.toLowerCase() ?? '';
    if (name == 'rendition:layout' && content == 'pre-paginated') isComic = true;
    if ((name == 'fixed-layout' || name == 'fixedlayout') && content == 'true') isComic = true;
    if (name == 'book-type' && content == 'comic') isComic = true;
  }
  print('漫画型判断(meta): $isComic');

  // 分组
  final groups = <({String title, List<EpubChapterRef> pages})>[];
  for (final top in bookRef.getChapters()) {
    final pages = <EpubChapterRef>[];
    void collect(EpubChapterRef ch) {
      if (ch.subChapters.isEmpty) {
        pages.add(ch);
      } else {
        for (final s in ch.subChapters) {
          collect(s);
        }
      }
    }
    collect(top);
    if (pages.isNotEmpty) {
      groups.add((title: top.title ?? '未知', pages: pages));
    }
  }

  bool isPageTitle(String t) {
    final s = t.trim();
    if (RegExp(r'^\d+$').hasMatch(s)) return true;
    if (RegExp(r'^第\d+页?$').hasMatch(s)) return true;
    if (RegExp(r'^page\s*\d+$', caseSensitive: false).hasMatch(s)) return true;
    return false;
  }

  final multiPageGroups = groups.where((g) => g.pages.length > 1).toList();
  final contentGroups = groups.where((g) => !isPageTitle(g.title)).toList();
  final pageTitleRatio = groups.isEmpty ? 0 : (groups.length - contentGroups.length) / groups.length;
  final isFlatPages = groups.length > 5 && multiPageGroups.isEmpty && pageTitleRatio >= 0.8;
  print('平铺页码模式: $isFlatPages (多页组=${multiPageGroups.length}, 页码占比=${(pageTitleRatio * 100).toStringAsFixed(0)}%)');

  List<({String title, List<EpubChapterRef> pages})> finalGroups;
  if (isFlatPages) {
    finalGroups = [
      (
        title: '整本',
        pages: groups.expand((g) => g.pages).toList(),
      ),
    ];
  } else {
    finalGroups = groups
        .map((g) => (title: g.title, pages: g.pages))
        .toList();
  }
  print('最终章节数: ${finalGroups.length}');

  // 懒加载验证：逐页读取 HTML + 图片字节（模拟导入）
  final imageRefs = bookRef.content?.images ?? const {};
  print('图片资源数: ${imageRefs.length}');

  // 处理第 1 章（全部页）
  final firstGroup = finalGroups.first;
  int imgCount = 0;
  for (final pageRef in firstGroup.pages.take(5)) {
    final html = await pageRef.readHtmlContent();
    final srcs = RegExp(
      r'<img[^>]*src=["\x27]([^"\x27]+)["\x27]',
      caseSensitive: false,
    )
        .allMatches(html)
        .map((m) => m.group(1)!)
        .toList();
    print('  页[${pageRef.contentFileName}] img: $srcs');
    for (final src in srcs) {
      // 模拟 _lookupKey: 图片 key 通常以 contentDir 开头
      String? key;
      final contentDir = bookRef.schema?.contentDirectoryPath ?? '';
      for (final c in [src, '$contentDir/$src', src.replaceFirst('../', '')]) {
        if (imageRefs.containsKey(c)) {
          key = c;
          break;
        }
      }
      if (key != null) {
        final data = await imageRefs[key]!.readContentAsBytes();
        imgCount++;
        print('    找到图片 key=$key bytes=${data.length}');
      } else {
        print('    未找到图片 key for src=$src (contentDir=$contentDir)');
      }
    }
  }
  print('前 5 页共取图: $imgCount');

  // 封面（懒加载）
  final cover = await bookRef.readCover();
  print('封面: ${cover != null ? "${cover.width}x${cover.height}" : "无"}');
}
