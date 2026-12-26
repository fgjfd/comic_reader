import 'package:flutter/material.dart';

import '../../core/sources/comic_source.dart';
import '../../core/sources/source_registry.dart';
import '../../core/sources/source_utils.dart';
import '../../core/utils/online_reading_manager.dart';
import 'source_reader_page.dart';

/// 按在线历史/收藏记录打开在线阅读器（重新获取详情，定位到上次章节与图片）。
Future<void> openOnlineReadingEntry(
  BuildContext context,
  OnlineReadingEntry entry,
) async {
  ComicSource? source;
  for (final s in SourceRegistry.all) {
    if (s.id == entry.sourceId) {
      source = s;
      break;
    }
  }
  if (source == null) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('站点源「${entry.sourceName}」已不存在或脚本已移除')),
    );
    return;
  }
  try {
    final detail = await source.getDetail(entry.comicId);
    final chapters = detail.chapters.where((c) => !c.locked).toList();
    if (chapters.isEmpty) {
      throw const SourceException('该漫画暂无可阅读的公开章节');
    }
    var index = chapters.indexWhere((c) => c.id == entry.chapterId);
    if (index < 0) {
      index = entry.chapterIndex.clamp(0, chapters.length - 1);
    }
    if (!context.mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SourceReaderPage(
          source: source!,
          detail: detail,
          chapters: chapters,
          initialChapterIndex: index,
          initialImageIndex: entry.imageIndex,
          initialScrollProgress: entry.scrollProgress,
        ),
      ),
    );
  } catch (e) {
    if (!context.mounted) return;
    final message = e.toString().replaceFirst('Exception: ', '');
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('打开在线阅读失败：$message')));
  }
}
