import 'package:flutter/material.dart';
import '../../core/models/comic_model.dart';
import '../../core/utils/comic_manager.dart';
import '../../core/utils/bookmark_manager.dart';
import '../../core/themes/theme_controller.dart';
import '../widgets/book_detail_view.dart';
import '../widgets/reading_status_menu.dart';
import 'comic_view_page.dart';

/// 漫画详情页
class ComicDetailPage extends StatefulWidget {
  final Comic comic;

  const ComicDetailPage({super.key, required this.comic});

  @override
  State<ComicDetailPage> createState() => _ComicDetailPageState();
}

class _ComicDetailPageState extends State<ComicDetailPage> {
  late Comic _comic;
  final ComicManager comicManager = ComicManager();
  final BookmarkManager _bookmarkManager = BookmarkManager();
  final ThemeController _themeController = ThemeController();
  List<Bookmark> _bookmarks = [];

  @override
  void initState() {
    super.initState();
    _comic = widget.comic;
    _loadBookmarks();
    _themeController.addListener(_onThemeChanged);
  }

  @override
  void dispose() {
    _themeController.removeListener(_onThemeChanged);
    super.dispose();
  }

  void _onThemeChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadBookmarks() async {
    try {
      final bookmarks = await _bookmarkManager.loadBookmarks(_comic.name);
      _bookmarks = bookmarks;
      setState(() {});
    } catch (e) {
      debugPrint('加载书签失败: $e');
    }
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
          coverPlaceholderIcon: Icons.image,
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
              Icon(Icons.book, size: 14, color: c.secondaryText),
              const SizedBox(width: 6),
              Text(
                '共 ${_comic.originalChapterCount} 章',
                style: TextStyle(color: c.secondaryText, fontSize: 14),
              ),
              const SizedBox(width: 20),
              Icon(Icons.file_copy, size: 14, color: c.secondaryText),
              const SizedBox(width: 6),
              Text(
                '${_comic.chapters.length} 章可用',
                style: TextStyle(color: c.secondaryText, fontSize: 14),
              ),
            ],
          ),
          bookmarkSubtitle: (Bookmark b) =>
              '第 ${b.chapterNumber} 章 - 图片 ${b.imagePosition + 1}',
          onBookmarkTap: (Bookmark b) => _gotoBookmark(b),
          onBookmarkDelete: (Bookmark b) async {
            await _deleteBookmark(b);
          },
        ),
      ),
    );
  }

  void _showChapterSelector() {
    final halfHeight = MediaQuery.of(context).size.height / 2;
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
        return Container(
          height: halfHeight,
          decoration: BoxDecoration(
            color: _themeController.colors.cardBackground,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(12.0),
              topRight: Radius.circular(12.0),
            ),
          ),
          child: _ChapterGroupSelector(
            comic: _comic,
            onChapterSelected: (idx) {
              Navigator.pop(context);
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => ComicViewPage(
                    comicName: _comic.name,
                    chapterNumber: _comic.chapters[idx].number,
                    totalChapters: _comic.chapters.length,
                    comic: _comic,
                    initialChapterIndex: idx,
                    initialImagePosition: 0,
                  ),
                ),
              ).then((_) => _loadBookmarks());
            },
          ),
        );
      },
    );
  }

  Future<void> _continueReading() async {
    if (_comic.chapters.isEmpty) return;
    int chapterNumber = _comic.chapters.first.number;
    int imagePosition = 0;

    final recentBookmark = BookmarkManager.getRecentBookmark(_bookmarks);
    if (recentBookmark != null) {
      chapterNumber = recentBookmark.chapterNumber;
      imagePosition = recentBookmark.imagePosition;
    }

    int chapterIndex = 0;
    for (int i = 0; i < _comic.chapters.length; i++) {
      if (_comic.chapters[i].number == chapterNumber) {
        chapterIndex = i;
        break;
      }
    }
    chapterNumber = _comic.chapters[chapterIndex].number;

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => ComicViewPage(
          comicName: _comic.name,
          chapterNumber: chapterNumber,
          totalChapters: _comic.chapters.length,
          comic: _comic,
          initialChapterIndex: chapterIndex,
          initialImagePosition: imagePosition,
        ),
      ),
    ).then((_) => _loadBookmarks());
  }

  void _gotoBookmark(Bookmark bookmark) {
    int chapterIndex = 0;
    for (int i = 0; i < _comic.chapters.length; i++) {
      if (_comic.chapters[i].number == bookmark.chapterNumber) {
        chapterIndex = i;
        break;
      }
    }

    Navigator.pop(context);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => ComicViewPage(
          comicName: _comic.name,
          chapterNumber: bookmark.chapterNumber,
          totalChapters: _comic.chapters.length,
          comic: _comic,
          initialChapterIndex: chapterIndex,
          initialImagePosition: bookmark.imagePosition,
        ),
      ),
    ).then((_) => _loadBookmarks());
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
}

class _ChapterGroupSelector extends StatefulWidget {
  final Comic comic;
  final Function(int) onChapterSelected;

  const _ChapterGroupSelector({
    required this.comic,
    required this.onChapterSelected,
  });

  @override
  State<_ChapterGroupSelector> createState() => _ChapterGroupSelectorState();
}

class _ChapterGroupSelectorState extends State<_ChapterGroupSelector> {
  final ThemeController _themeController = ThemeController();
  int? _selectedGroupIndex;
  final int _groupSize = 50;

  @override
  void initState() {
    super.initState();
    _themeController.addListener(_onThemeChanged);
  }

  @override
  void dispose() {
    _themeController.removeListener(_onThemeChanged);
    super.dispose();
  }

  void _onThemeChanged() {
    if (mounted) setState(() {});
  }

  List<Map<String, int>> _getGroups() {
    int totalChapters = widget.comic.chapters.length;
    List<Map<String, int>> groups = [];

    for (int i = 0; i < totalChapters; i += _groupSize) {
      final endIndex = (i + _groupSize).clamp(0, totalChapters);
      // 使用真实章节号作为分组范围，适配从第 50 章开始/中间缺章的下载书
      groups.add({
        'start': widget.comic.chapters[i].number,
        'end': widget.comic.chapters[endIndex - 1].number,
        'index': i,
      });
    }

    return groups;
  }

  @override
  Widget build(BuildContext context) {
    final c = _themeController.colors;
    final groups = _getGroups();

    return Container(
      color: c.cardBackground,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(16.0),
              decoration: BoxDecoration(
                color: c.cardBackground,
                border: Border(bottom: BorderSide(color: c.divider, width: 1)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '选择章节 (${widget.comic.chapters.length} 章)',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: c.primaryText,
                    ),
                  ),
                  if (_selectedGroupIndex != null)
                    TextButton(
                      onPressed: () {
                        setState(() {
                          _selectedGroupIndex = null;
                        });
                      },
                      child: Text('返回分组', style: TextStyle(color: c.accent)),
                    ),
                  IconButton(
                    icon: Icon(Icons.close, color: c.secondaryText),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            _selectedGroupIndex == null
                ? _buildGroupList(groups)
                : _buildChapterList(_selectedGroupIndex!),
          ],
        ),
      ),
    );
  }

  Widget _buildGroupList(List<Map<String, int>> groups) {
    final c = _themeController.colors;
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        childAspectRatio: 2.0,
      ),
      itemCount: groups.length,
      itemBuilder: (context, index) {
        final group = groups[index];
        return GestureDetector(
          onTap: () {
            setState(() {
              _selectedGroupIndex = group['index']!;
            });
          },
          child: Container(
            decoration: BoxDecoration(
              color: c.accent.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8.0),
              border: Border.all(
                color: c.accent.withValues(alpha: 0.4),
                width: 1,
              ),
            ),
            child: Center(
              child: Text(
                '${group['start']}-${group['end']}',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: c.accent,
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildChapterList(int startIndex) {
    final c = _themeController.colors;
    int endIndex = (startIndex + _groupSize).clamp(
      0,
      widget.comic.chapters.length,
    );
    int itemCount = endIndex - startIndex;

    return ListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      itemCount: itemCount,
      itemBuilder: (context, index) {
        int actualIndex = startIndex + index;
        final chapter = widget.comic.chapters[actualIndex];

        return Container(
          margin: const EdgeInsets.only(bottom: 8),
          child: GestureDetector(
            onTap: () {
              widget.onChapterSelected(actualIndex);
            },
            child: Container(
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
                      // 章节名优先用文件夹名（导入时写入 title），回退「第 N 章」
                      (chapter.title != null && chapter.title!.isNotEmpty)
                          ? chapter.title!
                          : '第 ${chapter.number} 章',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        color: c.primaryText,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${chapter.images.length} 页',
                    style: TextStyle(fontSize: 13, color: c.secondaryText),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
