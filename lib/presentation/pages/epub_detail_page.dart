import 'package:flutter/material.dart';
import '../../core/models/comic_model.dart';
import '../../core/utils/comic_manager.dart';
import '../../core/utils/bookmark_manager.dart';
import '../../core/themes/theme_controller.dart';
import '../widgets/book_detail_view.dart';
import '../widgets/reading_status_menu.dart';
import 'epub_view_page.dart';
import 'txt_view_page.dart';

/// 电子书详情页（样式与漫画详情页一致）
///
/// 提供：封面、书名、章节数、继续阅读、选择章节（目录弹层）、
/// 上次阅读位置、手动书签列表（点击定位）
class EpubDetailPage extends StatefulWidget {
  final Comic comic;

  const EpubDetailPage({super.key, required this.comic});

  @override
  State<EpubDetailPage> createState() => _EpubDetailPageState();
}

class _EpubDetailPageState extends State<EpubDetailPage> {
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
          coverPlaceholderIcon: Icons.menu_book,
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
              Icon(Icons.menu_book, size: 14, color: c.secondaryText),
              const SizedBox(width: 6),
              Text(
                '共 ${_comic.originalChapterCount} 章',
                style: TextStyle(color: c.secondaryText, fontSize: 14),
              ),
              const SizedBox(width: 20),
              Icon(Icons.auto_stories, size: 14, color: c.secondaryText),
              const SizedBox(width: 6),
              Text(
                '电子书',
                style: TextStyle(color: c.secondaryText, fontSize: 14),
              ),
            ],
          ),
          bookmarkSubtitle: (Bookmark b) => _comic.isTxt
              ? '第 ${b.chapterNumber} 章 - ${(b.imagePosition / 100).toStringAsFixed(2)}%'
              : '第 ${b.chapterNumber} 章 - ${b.imagePosition}%',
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
        builder: (context) => _comic.isTxt
            ? TxtViewPage(
                comic: _comic,
                initialChapterIndex: chapterIndex,
                // TXT 的 image 字段存万分比位置（0-10000）
                initialPercent: bookmark.imagePosition,
              )
            : EpubViewPage(
                comic: _comic,
                initialChapterIndex: chapterIndex,
                initialScrollPercent: bookmark.imagePosition,
              ),
      ),
    ).then((_) => _loadBookmarks());
  }

  /// 读取进度并进入阅读器
  Future<void> _openReader({
    required int chapterIndex,
    required int scrollPercent,
  }) async {
    if (!mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => _comic.isTxt
            ? TxtViewPage(
                comic: _comic,
                initialChapterIndex: chapterIndex,
                initialPercent: scrollPercent,
              )
            : EpubViewPage(
                comic: _comic,
                initialChapterIndex: chapterIndex,
                initialScrollPercent: scrollPercent,
              ),
      ),
      // 返回后刷新书签（自动书签/最近阅读即时显示）
    ).then((_) => _loadBookmarks());
  }

  Future<void> _continueReading() async {
    int chapterIndex = 0;
    int scrollPercent = 0;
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
        // image 字段对电子书存的是滚动百分比(0-100)
        scrollPercent = progress['image'] ?? 0;
      }
    } catch (e) {
      debugPrint('加载阅读进度失败: $e');
    }
    await _openReader(chapterIndex: chapterIndex, scrollPercent: scrollPercent);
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
        return _EpubChapterGroupSelector(
          comic: _comic,
          onChapterSelected: (idx) {
            Navigator.pop(context);
            _openReader(chapterIndex: idx, scrollPercent: 0);
          },
        );
      },
    );
  }
}

/// 电子书章节分组选择器（与漫画详情页一致：50 章一组，先选组再选章）
class _EpubChapterGroupSelector extends StatefulWidget {
  final Comic comic;
  final Function(int) onChapterSelected;

  const _EpubChapterGroupSelector({
    required this.comic,
    required this.onChapterSelected,
  });

  @override
  State<_EpubChapterGroupSelector> createState() =>
      _EpubChapterGroupSelectorState();
}

class _EpubChapterGroupSelectorState extends State<_EpubChapterGroupSelector> {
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
      int start = i + 1;
      int end = (i + _groupSize).clamp(0, totalChapters);
      groups.add({'start': start, 'end': end, 'index': i});
    }
    return groups;
  }

  @override
  Widget build(BuildContext context) {
    final c = _themeController.colors;
    final groups = _getGroups();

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
          Expanded(
            child: _selectedGroupIndex == null
                ? _buildGroupList(groups)
                : _buildChapterList(_selectedGroupIndex!),
          ),
        ],
      ),
    );
  }

  Widget _buildGroupList(List<Map<String, int>> groups) {
    final c = _themeController.colors;
    return GridView.builder(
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
                      chapter.title ?? '第 ${chapter.number} 章',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        color: c.primaryText,
                      ),
                    ),
                  ),
                  Text(
                    '第 ${chapter.number} 章',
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
