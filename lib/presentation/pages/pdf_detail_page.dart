import 'package:flutter/material.dart';
import '../../core/models/comic_model.dart';
import '../../core/utils/comic_manager.dart';
import '../../core/utils/bookmark_manager.dart';
import '../../core/themes/theme_controller.dart';
import '../widgets/book_detail_view.dart';
import '../widgets/reading_status_menu.dart';
import 'pdf_view_page.dart';

/// PDF 漫画详情页（与电子书详情页交互一致）
///
/// 提供：封面、书名、章节数、继续阅读、选择章节（目录弹层）、
/// 上次阅读位置、手动书签列表（点击定位）
class PdfDetailPage extends StatefulWidget {
  final Comic comic;

  const PdfDetailPage({super.key, required this.comic});

  @override
  State<PdfDetailPage> createState() => _PdfDetailPageState();
}

class _PdfDetailPageState extends State<PdfDetailPage> {
  late Comic _comic;
  final ComicManager comicManager = ComicManager();
  final ThemeController _themeController = ThemeController();
  final BookmarkManager _bookmarkManager = BookmarkManager();
  List<Bookmark> _bookmarks = [];

  @override
  void initState() {
    super.initState();
    _comic = widget.comic;
    _themeController.addListener(_onThemeChanged);
    _loadBookmarks();
  }

  Future<void> _loadBookmarks() async {
    try {
      final bookmarks = await _bookmarkManager.loadBookmarks(_comic.name);
      if (mounted) {
        setState(() {
          _bookmarks = bookmarks;
        });
      }
    } catch (e) {
      debugPrint('加载书签失败: $e');
    }
  }

  @override
  void dispose() {
    _themeController.removeListener(_onThemeChanged);
    super.dispose();
  }

  void _onThemeChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final c = _themeController.colors;
    return Scaffold(
      appBar: AppBar(
        title: Text(_comic.name, style: TextStyle(color: c.appBarForeground)),
        elevation: 0,
        backgroundColor: c.appBarBackground,
        foregroundColor: c.appBarForeground,
        shadowColor: Colors.transparent,
        actions: [
          // 阅读状态菜单：阅读完毕 / 阅读中 / 删除本书
          ReadingStatusMenu(comic: _comic),
        ],
      ),
      body: Container(
        color: c.scaffoldBackground,
        child: BookDetailView(
          comic: _comic,
          coverPlaceholderIcon: Icons.picture_as_pdf,
          actions: [
            BookAction(
              icon: Icons.history,
              title: '继续阅读',
              onTap: _continueReading,
            ),
            BookAction(
              icon: Icons.play_arrow,
              title: '选择章节',
              onTap: _showChapterSelector,
            ),
          ],
          bookmarks: _bookmarks,
          infoExtra: Row(
            children: [
              Icon(Icons.picture_as_pdf, size: 14, color: c.secondaryText),
              const SizedBox(width: 6),
              Text(
                '共 ${_comic.originalChapterCount} 个 PDF',
                style: TextStyle(color: c.secondaryText, fontSize: 14),
              ),
              const SizedBox(width: 20),
              Icon(Icons.auto_stories, size: 14, color: c.secondaryText),
              const SizedBox(width: 6),
              Text(
                'PDF 漫画',
                style: TextStyle(color: c.secondaryText, fontSize: 14),
              ),
            ],
          ),
          bookmarkSubtitle: (Bookmark b) {
            if (b.pageIndex != null) {
              return '第 ${b.chapterNumber} 章 - 第 ${b.pageIndex! + 1} 页 · ${(b.imageOffset * 100).round()}%';
            }
            final fraction = b.imageOffset > 0
                ? b.imageOffset
                : b.imagePosition / 100.0;
            return '第 ${b.chapterNumber} 章 - ${(fraction * 100).toStringAsFixed(1)}%';
          },
          onBookmarkTap: (Bookmark b) => _gotoBookmark(b),
          onBookmarkDelete: (Bookmark b) async {
            await _deleteBookmark(b);
          },
        ),
      ),
    );
  }

  Future<void> _deleteBookmark(Bookmark bookmark) async {
    try {
      await _bookmarkManager.deleteBookmark(_comic.name, bookmark);
      _loadBookmarks();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('书签已删除')));
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('删除失败: $e')));
    }
  }

  /// 从书签进入阅读器（定位到书签章节）
  void _gotoBookmark(Bookmark bookmark) {
    int chapterIndex = 0;
    for (var i = 0; i < _comic.chapters.length; i++) {
      if (_comic.chapters[i].number == bookmark.chapterNumber) {
        chapterIndex = i;
        break;
      }
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => PdfViewPage(
          comic: _comic,
          initialChapterIndex: chapterIndex,
          initialScrollPercent: bookmark.imagePosition,
          initialScrollFraction: bookmark.imageOffset > 0
              ? bookmark.imageOffset
              : bookmark.imagePosition / 100.0,
          initialPageIndex: bookmark.pageIndex,
          initialPageOffset: bookmark.imageOffset,
        ),
      ),
    ).then((_) => _loadBookmarks());
  }

  /// 读取进度并进入阅读器
  Future<void> _openReader(
    int chapterIndex, {
    int scrollPercent = 0,
    double? scrollFraction,
    int? pageIndex,
    double pageOffset = 0.0,
  }) async {
    if (!mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => PdfViewPage(
          comic: _comic,
          initialChapterIndex: chapterIndex,
          initialScrollPercent: scrollPercent,
          initialScrollFraction: scrollFraction ?? -1.0,
          initialPageIndex: pageIndex,
          initialPageOffset: pageOffset,
        ),
      ),
    );
  }

  Future<void> _continueReading() async {
    int chapterIndex = 0;
    int scrollPercent = 0;
    double? scrollFraction;
    int? pageIndex;
    double pageOffset = 0.0;
    try {
      final progress = await comicManager.loadReadingProgress(_comic.name);
      if (progress != null) {
        final chapterNumber = progress['chapter'];
        for (var i = 0; i < _comic.chapters.length; i++) {
          if (_comic.chapters[i].number == chapterNumber) {
            chapterIndex = i;
            break;
          }
        }
        // image 字段对 PDF 存的是滚动百分比(0-100)
        scrollPercent = progress['image'] ?? 0;
        final rawPage = progress['pageIndex'];
        if (rawPage is num) {
          pageIndex = rawPage.toInt();
        }
        final rawOffset = progress['imageOffset'];
        if (rawOffset is num) {
          pageOffset = rawOffset.toDouble().clamp(0.0, 1.0);
          if (rawOffset > 0) {
            scrollFraction = pageOffset;
          }
        }
      }
    } catch (e) {
      debugPrint('加载阅读进度失败: $e');
    }
    await _openReader(
      chapterIndex,
      scrollPercent: scrollPercent,
      scrollFraction: scrollFraction,
      pageIndex: pageIndex,
      pageOffset: pageOffset,
    );
  }

  void _showChapterSelector() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(12.0),
          topRight: Radius.circular(12.0),
        ),
      ),
      builder: (context) {
        final c = _themeController.colors;
        return Container(
          height: MediaQuery.of(context).size.height * 0.7,
          decoration: BoxDecoration(
            color: c.cardBackground,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(12.0),
              topRight: Radius.circular(12.0),
            ),
          ),
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.all(16.0),
                decoration: BoxDecoration(
                  color: c.cardBackground,
                  border: Border(
                    bottom: BorderSide(color: c.divider, width: 1),
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '选择章节 (${_comic.chapters.length})',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: c.primaryText,
                      ),
                    ),
                    IconButton(
                      icon: Icon(Icons.close, color: c.secondaryText),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: _comic.chapters.length,
                  itemBuilder: (context, index) {
                    final chapter = _comic.chapters[index];
                    return GestureDetector(
                      onTap: () {
                        Navigator.pop(context);
                        _openReader(index);
                      },
                      child: Container(
                        margin: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 4,
                        ),
                        padding: const EdgeInsets.all(14.0),
                        decoration: BoxDecoration(
                          color: c.iconBackground,
                          borderRadius: BorderRadius.circular(8.0),
                          border: Border.all(color: c.divider, width: 1),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                '第 ${chapter.number} 章 · ${chapter.title ?? ''}'
                                    .replaceAll(RegExp(r'\s*·\s*$'), ''),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w500,
                                  color: c.primaryText,
                                ),
                              ),
                            ),
                            Icon(Icons.chevron_right, color: c.secondaryText),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
