import 'dart:io';
import '../../core/utils/cover_cache.dart';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:reorderable_grid_view/reorderable_grid_view.dart';
import 'comic_detail_page.dart';
import 'epub_detail_page.dart';
import 'pdf_detail_page.dart';
import 'custom_group_page.dart';
import 'source_search_page.dart';
import '../widgets/add_comics_sheet.dart';
import '../widgets/import_file_action.dart';
import '../widgets/pressable.dart';
import '../../core/models/comic_model.dart';
import '../../core/utils/comic_manager.dart';
import '../../core/utils/app_config.dart';
import '../../core/utils/download_manager.dart';
import '../../core/utils/group_manager.dart';
import '../../core/utils/app_navigator.dart';
import '../../core/themes/theme_controller.dart';
import '../../core/themes/app_colors.dart';
import '../../core/utils/haptics.dart';

/// 首页：直接网格展示已导入的书（漫画/电子书/PDF）
///
/// - 按导入时间正序/倒序、文件类型排序
/// - 网格列数随屏幕宽度自适应
class HomePage extends StatefulWidget {
  /// 页面滚动方向回调（正=向下滚，负=向上滚）
  final ValueChanged<double>? onScroll;

  const HomePage({super.key, this.onScroll});

  @override
  State<HomePage> createState() => _HomePageState();
}

/// 排序方式
enum _SortMode {
  timeDesc, // 默认排序（初始按导入时间倒序，可长按拖拽自定义顺序）
  type, // 按文件类型分组排序
  folders, // 文件夹分类
  shelves, // 书架分类（一层一层，每层命名放书）
}

class _HomePageState extends State<HomePage> {
  final comicManager = ComicManager();
  final ThemeController _themeController = ThemeController();
  final AppConfig _appConfig = AppConfig();
  _SortMode _sortMode = _SortMode.type;
  bool _loading = true;

  /// 自定义分组列表（自定义排序模式显示）
  List<CustomGroup> _groups = [];

  /// 书架图标大小：0=小 1=中 2=大（默认中）
  int _gridSize = 1;

  /// 每本书的导入时间缓存（用文件修改时间近似）
  final Map<String, DateTime> _importTimes = {};

  /// 每本书是否已读完（按进度计算，读完的显示「已读完」角标）
  final Map<String, bool> _finishedMap = {};

  /// 已完成的后台下载任务 id（变化时刷新书架）
  final Set<String> _completedDownloadIds = {};
  int _seenLibraryRevision = 0;

  @override
  void initState() {
    super.initState();
    // 恢复上次保存的排序方式（默认按类型）
    _sortMode =
        _SortMode.values[(_appConfig.homeSortMode.clamp(
          0,
          _SortMode.values.length - 1,
        ))];
    _gridSize = _appConfig.homeGridSize.clamp(0, 2);
    _loadComics();
    // 监听全局主题变化，切换主题时立即刷新
    _themeController.addListener(_onThemeChanged);
    _completedDownloadIds.addAll(
      DownloadManager.instance.tasks
          .where((t) => t.isCompleted)
          .map((t) => t.id),
    );
    _seenLibraryRevision = DownloadManager.instance.libraryRevision;
    DownloadManager.instance.addListener(_onDownloadChanged);
    comicManager.libraryRevision.addListener(_onLibraryChanged);
  }

  void _onLibraryChanged() {
    if (mounted) _loadComics();
  }

  @override
  void dispose() {
    _themeController.removeListener(_onThemeChanged);
    DownloadManager.instance.removeListener(_onDownloadChanged);
    comicManager.libraryRevision.removeListener(_onLibraryChanged);
    super.dispose();
  }

  void _onThemeChanged() {
    if (mounted) setState(() {});
  }

  void _onDownloadChanged() {
    final revision = DownloadManager.instance.libraryRevision;
    final libraryChanged = revision != _seenLibraryRevision;
    if (libraryChanged) {
      _seenLibraryRevision = revision;
    }
    final done = DownloadManager.instance.tasks
        .where((t) => t.isCompleted)
        .map((t) => t.id)
        .toSet();
    if (libraryChanged || done.difference(_completedDownloadIds).isNotEmpty) {
      _completedDownloadIds
        ..clear()
        ..addAll(done);
      _loadComics();
    }
  }

  Future<void> _loadComics() async {
    await comicManager.loadComics();
    // 从文件修改时间近似导入时间
    for (final comic in comicManager.comics) {
      _importTimes[comic.name] = _estimateImportTime(comic);
    }
    await Future.wait([_loadReadingProgress(), _loadGroups()]);
    if (mounted) {
      setState(() {
        _loading = false;
      });
    }
  }

  /// 加载自定义分组
  Future<void> _loadGroups() async {
    await comicManager.groupManager.loadGroups();
    _groups = List<CustomGroup>.from(comicManager.groupManager.groups);
  }

  /// 加载阅读进度：计算每本书是否读完（书卡角标）
  Future<void> _loadReadingProgress() async {
    final entries = await comicManager.loadAllReadingProgress();
    final byName = {for (final c in comicManager.comics) c.name: c};

    // 读完判定：手动状态优先，否则最后一章 + 95% 自动规则（见 ComicManager.isFinished）
    _finishedMap.clear();
    for (final entry in entries) {
      final comic = byName[entry.comicName];
      if (comic == null || comic.chapters.isEmpty) continue;
      _finishedMap[comic.name] = ComicManager.isFinished(
        comic,
        status: entry.status,
        chapter: entry.chapter,
        image: entry.image,
      );
    }
  }

  /// 估算导入时间：优先取封面/章节文件修改时间，兜底用当前时间
  DateTime _estimateImportTime(Comic comic) {
    try {
      if (comic.coverImagePath != null && comic.coverImagePath!.isNotEmpty) {
        final f = File(comic.coverImagePath!);
        if (f.existsSync()) return f.lastModifiedSync();
      }
      if (comic.chapters.isNotEmpty) {
        final f = File(comic.chapters.first.path);
        if (f.existsSync()) return f.lastModifiedSync();
      }
    } catch (e) {}
    return DateTime.now();
  }

  List<Comic> get _sortedComics {
    final comics = List<Comic>.from(comicManager.comics);
    switch (_sortMode) {
      case _SortMode.timeDesc:
        // 默认排序：用户未手动拖拽过，则按导入时间倒序（最新在前）；
        // 拖拽过后按 comics 数组顺序展示（自定义顺序已持久化）
        if (!_appConfig.homeDefaultOrderCustom) {
          comics.sort((a, b) {
            final ta = _importTimes[a.name] ?? DateTime.now();
            final tb = _importTimes[b.name] ?? DateTime.now();
            return tb.compareTo(ta);
          });
        }
        break;
      case _SortMode.type:
        // 按文件类型分组：图集(ZIP) -> 电子书(EPUB) -> 文本(TXT) -> PDF，组内按名称 ABC 排序
        int typeRank(Comic c) {
          if (c.isPdf) return 3;
          if (c.isTxt) return 2;
          if (c.isEpub) return 1;
          return 0;
        }

        comics.sort((a, b) {
          final r = typeRank(a).compareTo(typeRank(b));
          if (r != 0) return r;
          return a.name.compareTo(b.name);
        });
        break;
      case _SortMode.folders:
        // 文件夹分类：不在此排序（首页显示对应分类视图）
        break;
      case _SortMode.shelves:
        // 书架分类：不在此排序（首页显示对应分类视图）
        break;
    }
    return comics;
  }

  /// 书架图标大小设置弹层（小/中/大）
  void _showGridSizeMenu() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(12.0),
          topRight: Radius.circular(12.0),
        ),
      ),
      builder: (context) {
        final c = _themeController.colors;
        const labels = ['小', '中', '大'];
        return Container(
          decoration: BoxDecoration(
            color: c.cardBackground,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(12.0),
              topRight: Radius.circular(12.0),
            ),
          ),
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  '书架图标大小',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: c.primaryText,
                  ),
                ),
              ),
              for (var i = 0; i < 3; i++)
                InkWell(
                  onTap: () {
                    Navigator.pop(context);
                    setState(() {
                      _gridSize = i;
                    });
                    _appConfig.setHomeGridSize(i);
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 14,
                    ),
                    color: _gridSize == i
                        ? c.accent.withValues(alpha: 0.1)
                        : null,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          labels[i],
                          style: TextStyle(
                            fontSize: 16,
                            color: _gridSize == i ? c.accent : c.primaryText,
                            fontWeight: _gridSize == i
                                ? FontWeight.bold
                                : FontWeight.normal,
                          ),
                        ),
                        if (_gridSize == i)
                          Icon(Icons.check, size: 20, color: c.accent),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  /// 书架图标大小：小/中/大对应网格最大宽度（拉开梯度，差异明显）
  double get _gridMaxExtent => switch (_gridSize) {
    0 => 90, // 小：一屏更多列
    1 => 140, // 中
    _ => 220, // 大：一屏更少列
  };

  void _showSortMenu() {
    showModalBottomSheet(
      context: context,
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
          decoration: BoxDecoration(
            color: c.cardBackground,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(12.0),
              topRight: Radius.circular(12.0),
            ),
          ),
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  '排序方式',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: c.primaryText,
                  ),
                ),
              ),
              _buildSortOption(_SortMode.timeDesc, '默认排序'),
              _buildSortOption(_SortMode.type, '按文件类型'),
              _buildSortOption(_SortMode.folders, '文件夹分类'),
              _buildSortOption(_SortMode.shelves, '书架分类'),
            ],
          ),
        );
      },
    );
  }

  /// 切换排序方式并持久化（底部排序菜单与顶部快捷标签共用）
  void _setSortMode(_SortMode mode) {
    setState(() {
      _sortMode = mode;
    });
    _appConfig.setHomeSortMode(mode.index);
  }

  Widget _buildSortOption(_SortMode mode, String label) {
    final c = _themeController.colors;
    final selected = _sortMode == mode;
    return InkWell(
      onTap: () {
        Navigator.pop(context);
        _setSortMode(mode);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
        color: selected ? c.accent.withValues(alpha: 0.1) : null,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 16,
                color: selected ? c.accent : c.primaryText,
                fontWeight: selected ? FontWeight.bold : FontWeight.normal,
              ),
            ),
            if (selected) Icon(Icons.check, size: 20, color: c.accent),
          ],
        ),
      ),
    );
  }

  /// 顶部快捷排序标签栏（默认 / 类型 / 文件夹 / 书架）
  Widget _buildSortChipBar(AppColorScheme c) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      child: Row(
        children: [
          _buildSortChip(_SortMode.timeDesc, '默认', c),
          const SizedBox(width: 8),
          _buildSortChip(_SortMode.type, '类型', c),
          const SizedBox(width: 8),
          _buildSortChip(_SortMode.folders, '文件夹', c),
          const SizedBox(width: 8),
          _buildSortChip(_SortMode.shelves, '书架', c),
        ],
      ),
    );
  }

  Widget _buildSortChip(_SortMode mode, String label, AppColorScheme c) {
    final selected = _sortMode == mode;
    return Pressable(
      onTap: () => _setSortMode(mode),
      pressedScale: 0.95,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? c.accent.withValues(alpha: 0.15) : c.cardBackground,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected ? c.accent.withValues(alpha: 0.4) : c.divider,
            width: 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (selected) ...[
              Icon(Icons.check, size: 14, color: c.accent),
              const SizedBox(width: 4),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
                color: selected ? c.accent : c.primaryText,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openComic(Comic comic) {
    if (comic.isEpub) {
      AppNavigator.push(context, EpubDetailPage(comic: comic));
    } else if (comic.isPdf) {
      AppNavigator.push(context, PdfDetailPage(comic: comic));
    } else {
      AppNavigator.push(
        context,
        ComicDetailPage(comic: comic, onLibraryChanged: _loadComics),
      );
    }
  }

  /// 长按漫画弹出操作菜单（修改名称/修改封面/删除）
  Future<void> _showComicActions(Comic comic) async {
    AppHaptics.mediumImpact();
    final c = _themeController.colors;
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(12.0),
          topRight: Radius.circular(12.0),
        ),
      ),
      builder: (context) {
        return Container(
          decoration: BoxDecoration(
            color: c.cardBackground,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(12.0),
              topRight: Radius.circular(12.0),
            ),
          ),
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  comic.name,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: c.primaryText,
                  ),
                ),
              ),
              _buildActionItem(
                context,
                Icons.drive_file_rename_outline,
                '修改名称',
                'rename',
              ),
              _buildActionItem(context, Icons.image_outlined, '修改封面', 'cover'),
              _buildActionItem(
                context,
                Icons.delete_outline,
                '删除',
                'delete',
                danger: true,
              ),
            ],
          ),
        );
      },
    );
    if (!mounted) return;

    switch (action) {
      case 'rename':
        await _renameComic(comic);
        break;
      case 'cover':
        await _changeComicCover(comic);
        break;
      case 'delete':
        await _deleteComic(comic);
        break;
    }
  }

  Widget _buildActionItem(
    BuildContext context,
    IconData icon,
    String label,
    String value, {
    bool danger = false,
  }) {
    final c = _themeController.colors;
    return InkWell(
      onTap: () => Navigator.pop(context, value),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
        child: Row(
          children: [
            Icon(
              icon,
              size: 20,
              color: danger ? Colors.redAccent : c.iconColor,
            ),
            const SizedBox(width: 16),
            Text(
              label,
              style: TextStyle(
                fontSize: 16,
                color: danger ? Colors.redAccent : c.primaryText,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 修改漫画名称
  Future<void> _renameComic(Comic comic) async {
    final c = _themeController.colors;
    final controller = TextEditingController(text: comic.name);
    final newName = await showDialog<String>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('修改名称'),
          content: TextField(
            controller: controller,
            autofocus: true,
            maxLength: 50,
            style: TextStyle(color: c.primaryText),
            decoration: InputDecoration(
              hintText: '输入新的漫画名称',
              hintStyle: TextStyle(color: c.secondaryText),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, controller.text),
              child: const Text('保存'),
            ),
          ],
        );
      },
    );
    if (newName == null || !mounted) return;

    try {
      final index = comicManager.comics.indexWhere((x) => x.name == comic.name);
      if (index >= 0) {
        await comicManager.renameComic(index, newName);
        // 名称变更后刷新导入时间与最近阅读缓存
        await _loadComics();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '已改名为《$newName》',
              style: TextStyle(color: c.primaryText),
            ),
            backgroundColor: c.cardBackground,
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('修改失败: $e', style: TextStyle(color: c.primaryText)),
            backgroundColor: c.cardBackground,
          ),
        );
      }
    }
  }

  /// 修改封面：选择图片并更新
  Future<void> _changeComicCover(Comic comic) async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.image,
        allowMultiple: false,
      );
      if (result == null || result.files.isEmpty) return;
      final sourcePath = result.files.single.path;
      if (sourcePath == null || !mounted) return;

      final index = comicManager.comics.indexWhere((x) => x.name == comic.name);
      if (index < 0) return;

      await comicManager.updateComicCover(index, sourcePath);
      CoverCache.invalidate(sourcePath);
      if (!mounted) return;
      // 封面文件名为时间戳，路径变化自动绕过图片缓存，立即显示新封面
      setState(() {});
      final c = _themeController.colors;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '已更新《${comic.name}》封面',
            style: TextStyle(color: c.primaryText),
          ),
          backgroundColor: c.cardBackground,
          duration: const Duration(seconds: 2),
        ),
      );
    } catch (e) {
      if (mounted) {
        final c = _themeController.colors;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('更新封面失败: $e', style: TextStyle(color: c.primaryText)),
            backgroundColor: c.cardBackground,
          ),
        );
      }
    }
  }

  /// 长按删除漫画（单本）
  Future<void> _deleteComic(Comic comic) async {
    // 长按震动反馈
    AppHaptics.mediumImpact();
    final c = _themeController.colors;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('删除确认'),
          content: Text(
            '确定要删除《${comic.name}》吗？此操作不可撤销。',
            style: TextStyle(color: c.primaryText),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('删除', style: TextStyle(color: Colors.red)),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;

    try {
      final index = comicManager.comics.indexWhere((x) => x.name == comic.name);
      if (index >= 0) {
        await comicManager.removeComic(index);
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '已删除《${comic.name}》',
              style: TextStyle(color: c.primaryText),
            ),
            backgroundColor: c.cardBackground,
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('删除失败: $e', style: TextStyle(color: c.primaryText)),
            backgroundColor: c.cardBackground,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _themeController.colors;
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification is ScrollUpdateNotification &&
            notification.metrics.axis == Axis.vertical) {
          final delta = notification.scrollDelta ?? 0;
          if (delta.abs() >= 0.5) {
            widget.onScroll?.call(delta);
          }
        }
        return false;
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('鲸阅'),
          backgroundColor: c.appBarBackground,
          foregroundColor: c.appBarForeground,
          elevation: 0,
          actions: [
            // 在线漫画源入口：搜索并下载公开章节到本地书架
            IconButton(
              icon: Icon(Icons.travel_explore, color: c.iconColor),
              tooltip: '在线漫画源',
              onPressed: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const SourceSearchPage()),
                );
                if (!mounted) return;
                await _loadComics();
                if (mounted) setState(() {});
              },
            ),
            // 右上角统一设置菜单：排序方式 + 书架图标大小
            PopupMenuButton<String>(
              icon: Icon(Icons.tune, color: c.iconColor),
              tooltip: '排序方式与图标大小',
              color: c.cardBackground,
              // 圆润边角的弹出菜单
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              onSelected: (value) {
                switch (value) {
                  case 'sort':
                    _showSortMenu();
                    break;
                  case 'size':
                    _showGridSizeMenu();
                    break;
                }
              },
              itemBuilder: (context) => [
                PopupMenuItem(
                  value: 'sort',
                  child: Row(
                    children: [
                      Icon(Icons.sort, size: 20, color: c.iconColor),
                      const SizedBox(width: 12),
                      Text(
                        '排序方式',
                        style: TextStyle(fontSize: 15, color: c.primaryText),
                      ),
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: 'size',
                  child: Row(
                    children: [
                      Icon(Icons.grid_view, size: 20, color: c.iconColor),
                      const SizedBox(width: 12),
                      Text(
                        '书架图标大小',
                        style: TextStyle(fontSize: 15, color: c.primaryText),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
        body: Container(
          color: c.scaffoldBackground,
          child: _loading
              ? Center(child: CircularProgressIndicator(color: c.accent))
              : comicManager.comics.isEmpty
              ? _buildEmpty()
              : Column(
                  children: [
                    _buildSortChipBar(c),
                    Expanded(
                      child: _sortMode == _SortMode.folders
                          ? _buildGroupGrid()
                          : _sortMode == _SortMode.shelves
                          ? _buildBookshelfView(c)
                          : _buildBookGrid(),
                    ),
                  ],
                ),
        ),
      ),
    );
  }

  // ---------------- 文件夹分类 ----------------

  /// 文件夹分类：文件夹网格（第一格为「新建文件夹」）
  Widget _buildGroupGrid() {
    final c = _themeController.colors;
    // 仅文件夹分类（书架层是独立数据）
    final folders = _groups.where((g) => g.kind == 'folder').toList();
    // 文件夹可长按拖动交换位置（新建文件夹卡锁定在首位）
    return ReorderableGridView.builder(
      padding: const EdgeInsets.all(16),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: _gridMaxExtent,
        mainAxisSpacing: 16,
        crossAxisSpacing: 12,
        childAspectRatio: 0.62,
      ),
      itemCount: folders.length + 1,
      itemBuilder: (context, index) {
        // 第一格：新建文件夹（不可拖动）
        if (index == 0) {
          return KeyedSubtree(
            key: const ValueKey('new_folder'),
            child: _buildNewFolderCard(c),
          );
        }
        final group = folders[index - 1];
        return KeyedSubtree(
          key: ValueKey(group.id),
          child: _buildFolderCard(c, group),
        );
      },
      dragWidgetBuilderV2: DragWidgetBuilderV2(
        builder: (index, child, screenshot) {
          final g = folders[index - 1];
          return ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Container(
              width: 120,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: c.cardBackground,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.3),
                    blurRadius: 12,
                  ),
                ],
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.folder, size: 40, color: c.accent),
                  const SizedBox(height: 8),
                  Text(
                    g.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: c.primaryText),
                  ),
                ],
              ),
            ),
          );
        },
      ),
      onReorder: (oldIndex, newIndex) {
        // 长按后未移动 → 弹文件夹菜单（改名/删除）
        if (oldIndex == newIndex) {
          final gi = oldIndex - 1;
          if (gi >= 0 && gi < folders.length) {
            _showFolderActions(folders[gi]);
          }
          return;
        }
        // 新建文件夹卡锁定在首位，不可拖动（from < 0 说明起点是新建卡）
        final from = oldIndex - 1;
        final to = newIndex - 1;
        if (from < 0 || to < 0 || from >= folders.length) return;
        if (oldIndex == newIndex) return;
        // 同步更新内存并重建（避免放下后先回原位再跳新位）
        final ids = folders.map((g) => g.id).toList();
        final item = ids.removeAt(from);
        ids.insert(to.clamp(0, ids.length), item);
        final byId = {
          for (final g in comicManager.groupManager.groups) g.id: g,
        };
        comicManager.groupManager.groups
          ..clear()
          ..addAll(ids.map((id) => byId[id]).whereType<CustomGroup>());
        if (mounted) setState(() {});
        // 异步持久化（不阻塞重建）
        comicManager.groupManager.reorderGroups(ids);
      },
    );
  }

  /// 新建文件夹卡（与文件夹卡同尺寸：封面区 + 名称行 + 占位行）
  Widget _buildNewFolderCard(AppColorScheme c) {
    return Pressable(
      onTap: _showCreateGroupDialog,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: c.cardBackground,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: c.accent.withValues(alpha: 0.4),
                  width: 1.5,
                ),
              ),
              child: Center(
                child: Icon(Icons.add_box_outlined, size: 40, color: c.accent),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '新建文件夹',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: c.primaryText,
            ),
          ),
          const SizedBox(height: 15),
        ],
      ),
    );
  }

  /// 文件夹卡：文件夹图标 + 名称 + 书数量
  Widget _buildFolderCard(AppColorScheme c, CustomGroup group) {
    final byName = {for (final x in comicManager.comics) x.name: x};
    final thumbs = group.comicNames
        .map((n) => byName[n])
        .whereType<Comic>()
        .take(4)
        .toList();
    return Pressable(
      onTap: () async {
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => CustomGroupPage(group: group),
          ),
        );
        await _loadGroups();
        if (mounted) setState(() {});
      },
      // 长按交给 ReorderableGridView 拖拽；长按不动松手由 onReorder 弹菜单
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: c.cardBackground,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: c.divider, width: 1),
              ),
              child: thumbs.isEmpty
                  ? Center(
                      child: Icon(
                        Icons.folder_outlined,
                        size: 48,
                        color: c.accent,
                      ),
                    )
                  : Padding(
                      padding: const EdgeInsets.all(8),
                      child: _buildThumbLayout(thumbs, c),
                    ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            group.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: c.primaryText,
            ),
          ),
          Text(
            '${group.comicNames.length} 本',
            style: TextStyle(fontSize: 11, color: c.secondaryText),
          ),
        ],
      ),
    );
  }

  /// 缩略图布局：占满文件夹、图片间留间隙、少图时居中
  Widget _buildThumbLayout(List<Comic> thumbs, AppColorScheme c) {
    const gap = 6.0;
    if (thumbs.length == 1) {
      return Center(child: _thumbCell(thumbs[0], c));
    }
    if (thumbs.length == 2) {
      return Row(
        children: [
          Expanded(child: _thumbCell(thumbs[0], c)),
          const SizedBox(width: gap),
          Expanded(child: _thumbCell(thumbs[1], c)),
        ],
      );
    }
    if (thumbs.length == 3) {
      return Column(
        children: [
          Expanded(
            child: Row(
              children: [
                Expanded(child: _thumbCell(thumbs[0], c)),
                const SizedBox(width: gap),
                Expanded(child: _thumbCell(thumbs[1], c)),
              ],
            ),
          ),
          const SizedBox(height: gap),
          Expanded(
            child: Center(
              child: FractionallySizedBox(
                widthFactor: 0.5,
                child: _thumbCell(thumbs[2], c),
              ),
            ),
          ),
        ],
      );
    }
    return Column(
      children: [
        Expanded(
          child: Row(
            children: [
              Expanded(child: _thumbCell(thumbs[0], c)),
              const SizedBox(width: gap),
              Expanded(child: _thumbCell(thumbs[1], c)),
            ],
          ),
        ),
        const SizedBox(height: gap),
        Expanded(
          child: Row(
            children: [
              Expanded(child: _thumbCell(thumbs[2], c)),
              const SizedBox(width: gap),
              Expanded(child: _thumbCell(thumbs[3], c)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _thumbCell(Comic comic, AppColorScheme c) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: _buildThumbImage(comic, c),
    );
  }

  Widget _buildThumbImage(Comic comic, AppColorScheme c) {
    final coverPath = comic.coverImagePath;
    if (coverPath != null && coverPath.isNotEmpty) {
      final file = File(coverPath);
      if (CoverCache.exists(coverPath)) {
        return Image.file(file, fit: BoxFit.cover, cacheWidth: 160);
      }
    }
    return Container(
      color: c.iconBackground,
      child: Icon(
        comic.isPdf
            ? Icons.picture_as_pdf
            : comic.isEpub
            ? Icons.menu_book
            : Icons.image,
        size: 20,
        color: c.iconColor,
      ),
    );
  }

  /// 长按文件夹：震动 + 改名/删除菜单
  Future<void> _showFolderActions(CustomGroup group) async {
    AppHaptics.mediumImpact();
    final c = _themeController.colors;
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(12),
          topRight: Radius.circular(12),
        ),
      ),
      builder: (context) {
        return Container(
          decoration: BoxDecoration(
            color: c.cardBackground,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(12),
              topRight: Radius.circular(12),
            ),
          ),
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  group.name,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: c.primaryText,
                  ),
                ),
              ),
              InkWell(
                onTap: () => Navigator.pop(context, 'rename'),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 14,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.drive_file_rename_outline,
                        size: 20,
                        color: c.iconColor,
                      ),
                      const SizedBox(width: 16),
                      Text(
                        '重命名文件夹',
                        style: TextStyle(fontSize: 16, color: c.primaryText),
                      ),
                    ],
                  ),
                ),
              ),
              InkWell(
                onTap: () => Navigator.pop(context, 'delete'),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 14,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.delete_outline,
                        size: 20,
                        color: Colors.redAccent,
                      ),
                      const SizedBox(width: 16),
                      Text(
                        '删除文件夹',
                        style: TextStyle(fontSize: 16, color: Colors.redAccent),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
    if (!mounted) return;
    if (action == 'rename') {
      await _renameGroup(group);
    } else if (action == 'delete') {
      await _deleteGroup(group);
    }
  }

  /// 新建文件夹
  Future<void> _showCreateGroupDialog() async {
    final c = _themeController.colors;
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('新建文件夹'),
          content: TextField(
            controller: controller,
            autofocus: true,
            maxLength: 30,
            style: TextStyle(color: c.primaryText),
            decoration: InputDecoration(
              hintText: '输入文件夹名称',
              hintStyle: TextStyle(color: c.secondaryText),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, controller.text),
              child: const Text('创建'),
            ),
          ],
        );
      },
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    await comicManager.groupManager.createGroup(name.trim());
    await _loadGroups();
    if (mounted) setState(() {});
  }
  // ---------------- 书架模式（一层一层） ----------------

  /// 书架分类：从上到下显示每一层（层名 + 书排），可新建/命名多层
  ///
  /// 层与层之间：长按拖动换位，长按不动松手弹改名/删除菜单；
  /// 层内书排：横向长按拖动换序，长按不动松手弹书操作菜单。
  Widget _buildBookshelfView(AppColorScheme c) {
    // 仅书架层（文件夹分类是独立数据）
    final shelves = _groups.where((g) => g.kind == 'shelf').toList();
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.zero,
      children: [
        // 新建书架层（点击创建书架）
        _buildNewShelfBar(c),
        // 书架层列表（流式书排高度不定，层排序通过层标题菜单上移/下移）
        for (final group in shelves) _buildShelfSection(c, group),
      ],
    );
  }

  Widget _buildNewShelfBar(AppColorScheme c) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Pressable(
        onTap: _showCreateShelfDialog,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
          decoration: BoxDecoration(
            // 描边按钮框：只描边不填色
            border: Border.all(color: c.accent, width: 1.5),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            '点击创建书架',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: c.accent,
            ),
          ),
        ),
      ),
    );
  }

  /// 单层书架：层标题 + 横向书排
  Widget _buildShelfSection(AppColorScheme c, CustomGroup group) {
    final byName = {for (final x in comicManager.comics) x.name: x};
    final books = group.comicNames
        .map((n) => byName[n])
        .whereType<Comic>()
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 层标题：点击进入分类页，长按改名/删除，右侧添加
        Pressable(
          // 点击进入分类页，长按弹层操作菜单（重命名/删除/调整位置）
          onLongPress: () => _showShelfActions(group),
          onTap: () async {
            await Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => CustomGroupPage(group: group),
              ),
            );
            await _loadGroups();
            if (mounted) setState(() {});
          },
          child: Container(
            color: c.cardBackground,
            padding: const EdgeInsets.fromLTRB(16, 14, 8, 10),
            child: Row(
              children: [
                Icon(Icons.shelves, size: 18, color: c.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    group.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: c.primaryText,
                    ),
                  ),
                ),
                Text(
                  '${books.length} 本',
                  style: TextStyle(fontSize: 12, color: c.secondaryText),
                ),
                IconButton(
                  icon: Icon(
                    Icons.add_circle_outline,
                    size: 22,
                    color: c.accent,
                  ),
                  tooltip: '添加漫画',
                  onPressed: () => _showShelfAddSheet(group),
                ),
                Icon(Icons.chevron_right, size: 18, color: c.secondaryText),
              ],
            ),
          ),
        ),
        // 书排：流式换行（一排放几个，放不下自动换到下一排），长按拖动换序
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: books.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Center(
                    child: Text(
                      '这层书架还是空的，点 + 添加漫画',
                      style: TextStyle(fontSize: 12, color: c.secondaryText),
                    ),
                  ),
                )
              : LayoutBuilder(
                  builder: (context, constraints) {
                    // 每行放几个（书卡宽 92 + 间距 16），放不下自动换到下一排
                    final cols = ((constraints.maxWidth + 16) / 108)
                        .floor()
                        .clamp(1, 12);
                    return ReorderableGridView.count(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      crossAxisCount: cols,
                      mainAxisSpacing: 16,
                      crossAxisSpacing: 16,
                      childAspectRatio: 92 / 168,
                      dragWidgetBuilderV2: DragWidgetBuilderV2(
                        builder: (index, child, screenshot) {
                          final comic = books[index];
                          return _buildShelfDragFeedback(comic, c);
                        },
                      ),
                      onDragStart: (_) => _onDragStartFeedback(),
                      onReorder: (oldIndex, newIndex) {
                        // 长按后未移动，则弹书操作菜单
                        if (oldIndex == newIndex) {
                          if (oldIndex >= 0 && oldIndex < books.length) {
                            _showShelfComicActions(group, books[oldIndex]);
                          }
                          return;
                        }
                        // 与不同图片碰撞 → 轻震动
                        _onDragSwapFeedback();
                        // 同步更新内存并重建（避免放下后先回原位再跳新位）
                        final names = List<String>.from(group.comicNames);
                        final item = names.removeAt(oldIndex);
                        // 包语义：newIndex = 拖拽项占据的目标位置（非官方 ReorderableList 语义）
                        names.insert(newIndex.clamp(0, names.length), item);
                        group.comicNames
                          ..clear()
                          ..addAll(names);
                        if (mounted) setState(() {});
                        // 异步持久化（不阻塞重建）
                        comicManager.groupManager.reorderComicNames(
                          group.id,
                          names,
                        );
                      },
                      children: [
                        for (final comic in books)
                          KeyedSubtree(
                            key: ValueKey(comic.name),
                            child: _buildShelfBookCard(c, group, comic),
                          ),
                      ],
                    );
                  },
                ),
        ),
      ],
    );
  }

  /// 书架层中的书卡：封面 + 书名 + 已读完，点击打开，长按操作
  /// 固定尺寸（宽 92、高 168），供 Wrap 排满换行使用
  Widget _buildShelfBookCard(AppColorScheme c, CustomGroup group, Comic comic) {
    final finished = _finishedMap[comic.name] ?? false;
    return Pressable(
      onTap: () => _openComic(comic),
      child: SizedBox(
        width: 92,
        height: 168,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 封面
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: _buildShelfCover(comic, c),
              ),
            ),
            const SizedBox(height: 6),
            // 书名 + 已读完（书名长不影响已读完显示）
            Row(
              children: [
                Expanded(
                  child: Text(
                    comic.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: c.primaryText,
                    ),
                  ),
                ),
                if (finished) ...[
                  const SizedBox(width: 4),
                  Text(
                    '已读完',
                    style: TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w600,
                      color: c.accent,
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// 拖拽开始反馈：震动
  void _onDragStartFeedback() {
    AppHaptics.mediumImpact();
  }

  /// 拖拽碰撞反馈：与不同图片交换时的轻震动
  void _onDragSwapFeedback() {
    AppHaptics.selectionClick();
  }

  /// 默认排序网格拖拽反馈：仅显示封面图（圆角），不带动画标题文字
  Widget _buildDragCoverFeedback(Comic comic, AppColorScheme c) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: SizedBox(
        width: 100,
        height: 150,
        child: _buildShelfCover(comic, c),
      ),
    );
  }

  /// 书架层书排拖拽反馈：仅显示封面图（圆角），不带动画标题文字
  Widget _buildShelfDragFeedback(Comic comic, AppColorScheme c) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        width: 92,
        height: 168,
        child: _buildShelfCover(comic, c),
      ),
    );
  }

  Widget _buildShelfCover(Comic comic, AppColorScheme c) {
    final coverPath = comic.coverImagePath;
    if (coverPath != null && coverPath.isNotEmpty) {
      final file = File(coverPath);
      if (CoverCache.exists(coverPath)) {
        return Image.file(
          file,
          fit: BoxFit.cover,
          cacheWidth: 200,
          errorBuilder: (context, error, stackTrace) {
            return _buildShelfPlaceholder(comic, c);
          },
        );
      }
    }
    return _buildShelfPlaceholder(comic, c);
  }

  Widget _buildShelfPlaceholder(Comic comic, AppColorScheme c) {
    return Container(
      color: c.iconBackground,
      child: Center(
        child: Icon(
          comic.isPdf
              ? Icons.picture_as_pdf
              : comic.isEpub
              ? Icons.menu_book
              : Icons.image,
          size: 28,
          color: c.iconColor,
        ),
      ),
    );
  }

  /// 新建书架层（= 顶层分类）
  Future<void> _showCreateShelfDialog() async {
    final c = _themeController.colors;
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('新建书架层'),
          content: TextField(
            controller: controller,
            autofocus: true,
            maxLength: 30,
            style: TextStyle(color: c.primaryText),
            decoration: InputDecoration(
              hintText: '输入书架层名称',
              hintStyle: TextStyle(color: c.secondaryText),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, controller.text),
              child: const Text('创建'),
            ),
          ],
        );
      },
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    // 必须传 kind: 'shelf'，否则默认创建的是 folder 文件夹分类，
    // 书架分类页只显示 shelf 层，导致「创建了却看不到」
    await comicManager.groupManager.createGroup(name.trim(), kind: 'shelf');
    await _loadGroups();
    if (mounted) setState(() {});
  }

  /// 书架层添加漫画（共享弹窗）
  Future<void> _showShelfAddSheet(CustomGroup group) async {
    await showAddComicsSheet(context, group);
    if (mounted) setState(() {});
  }

  /// 长按书架层：更改名称 / 删除该层
  Future<void> _showShelfActions(CustomGroup group) async {
    AppHaptics.mediumImpact();
    final c = _themeController.colors;
    // 计算该层在书架中的位置，决定上移/下移是否可用
    final shelves = _groups.where((g) => g.kind == 'shelf').toList();
    final shelfIdx = shelves.indexWhere((g) => g.id == group.id);
    final canMoveUp = shelfIdx > 0;
    final canMoveDown = shelfIdx >= 0 && shelfIdx < shelves.length - 1;
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(12),
          topRight: Radius.circular(12),
        ),
      ),
      builder: (context) {
        return Container(
          decoration: BoxDecoration(
            color: c.cardBackground,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(12),
              topRight: Radius.circular(12),
            ),
          ),
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  group.name,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: c.primaryText,
                  ),
                ),
              ),
              InkWell(
                onTap: () => Navigator.pop(context, 'rename'),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 14,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.drive_file_rename_outline,
                        size: 20,
                        color: c.iconColor,
                      ),
                      const SizedBox(width: 16),
                      Text(
                        '更改名称',
                        style: TextStyle(fontSize: 16, color: c.primaryText),
                      ),
                    ],
                  ),
                ),
              ),
              InkWell(
                onTap: canMoveUp ? () => Navigator.pop(context, 'up') : null,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 14,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.arrow_upward,
                        size: 20,
                        color: canMoveUp ? c.primaryText : c.divider,
                      ),
                      const SizedBox(width: 16),
                      Text(
                        '上移',
                        style: TextStyle(
                          fontSize: 16,
                          color: canMoveUp ? c.primaryText : c.divider,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              InkWell(
                onTap: canMoveDown
                    ? () => Navigator.pop(context, 'down')
                    : null,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 14,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.arrow_downward,
                        size: 20,
                        color: canMoveDown ? c.primaryText : c.divider,
                      ),
                      const SizedBox(width: 16),
                      Text(
                        '下移',
                        style: TextStyle(
                          fontSize: 16,
                          color: canMoveDown ? c.primaryText : c.divider,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              InkWell(
                onTap: () => Navigator.pop(context, 'delete'),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 14,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.delete_outline,
                        size: 20,
                        color: Colors.redAccent,
                      ),
                      const SizedBox(width: 16),
                      Text(
                        '删除该层',
                        style: TextStyle(fontSize: 16, color: Colors.redAccent),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
    if (!mounted) return;
    if (action == 'rename') {
      await _renameGroup(group);
    } else if (action == 'delete') {
      await _deleteGroup(group);
    } else if (action == 'up') {
      await _moveShelf(group, -1);
    } else if (action == 'down') {
      await _moveShelf(group, 1);
    }
  }

  /// 书架层上移/下移（流式书排高度不定，用菜单替代拖拽换位）
  Future<void> _moveShelf(CustomGroup group, int delta) async {
    final shelves = _groups.where((g) => g.kind == 'shelf').toList();
    final idx = shelves.indexWhere((g) => g.id == group.id);
    if (idx < 0) return;
    final target = idx + delta;
    if (target < 0 || target >= shelves.length) return;
    final ids = shelves.map((g) => g.id).toList();
    final tmp = ids[idx];
    ids[idx] = ids[target];
    ids[target] = tmp;
    await comicManager.groupManager.reorderGroups(ids);
    await _loadGroups();
    if (mounted) setState(() {});
  }

  /// 重命名书架层
  Future<void> _renameGroup(CustomGroup group) async {
    final c = _themeController.colors;
    final controller = TextEditingController(text: group.name);
    final newName = await showDialog<String>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('重命名书架层'),
          content: TextField(
            controller: controller,
            autofocus: true,
            maxLength: 30,
            style: TextStyle(color: c.primaryText),
            decoration: InputDecoration(
              hintText: '输入书架层名称',
              hintStyle: TextStyle(color: c.secondaryText),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, controller.text),
              child: const Text('保存'),
            ),
          ],
        );
      },
    );
    if (newName == null || newName.trim().isEmpty || !mounted) return;
    await comicManager.groupManager.renameGroup(group.id, newName.trim());
    group.name = newName.trim();
    await _loadGroups();
    if (mounted) setState(() {});
  }

  /// 删除书架层（只删层，不删里面的书）
  Future<void> _deleteGroup(CustomGroup group) async {
    final c = _themeController.colors;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('删除书架层'),
          content: Text(
            '删除「${group.name}」书架层？不会删除里面的书。',
            style: TextStyle(color: c.primaryText),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('删除', style: TextStyle(color: Colors.red)),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    await comicManager.groupManager.deleteGroup(group.id);
    await _loadGroups();
    if (mounted) setState(() {});
  }

  /// 长按书架层中的书：修改名称/修改封面/移出该层
  Future<void> _showShelfComicActions(CustomGroup group, Comic comic) async {
    AppHaptics.mediumImpact();
    final c = _themeController.colors;
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(12),
          topRight: Radius.circular(12),
        ),
      ),
      builder: (context) {
        return Container(
          decoration: BoxDecoration(
            color: c.cardBackground,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(12),
              topRight: Radius.circular(12),
            ),
          ),
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  comic.name,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: c.primaryText,
                  ),
                ),
              ),
              InkWell(
                onTap: () => Navigator.pop(context, 'rename'),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 14,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.drive_file_rename_outline,
                        size: 20,
                        color: c.iconColor,
                      ),
                      const SizedBox(width: 16),
                      Text(
                        '修改名称',
                        style: TextStyle(fontSize: 16, color: c.primaryText),
                      ),
                    ],
                  ),
                ),
              ),
              InkWell(
                onTap: () => Navigator.pop(context, 'cover'),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 14,
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.image_outlined, size: 20, color: c.iconColor),
                      const SizedBox(width: 16),
                      Text(
                        '修改封面',
                        style: TextStyle(fontSize: 16, color: c.primaryText),
                      ),
                    ],
                  ),
                ),
              ),
              InkWell(
                onTap: () => Navigator.pop(context, 'remove'),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 14,
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.shelves, size: 20, color: Colors.redAccent),
                      const SizedBox(width: 16),
                      Text(
                        '移出该层',
                        style: TextStyle(fontSize: 16, color: Colors.redAccent),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
    if (!mounted) return;
    if (action == 'rename') {
      await _renameShelfComic(group, comic);
    } else if (action == 'cover') {
      await _changeShelfCover(comic);
    } else if (action == 'remove') {
      await comicManager.groupManager.removeComicFromGroup(
        group.id,
        comic.name,
      );
      await _loadGroups();
      if (mounted) setState(() {});
    }
  }

  /// 修改书架层中漫画的名称
  Future<void> _renameShelfComic(CustomGroup group, Comic comic) async {
    final c = _themeController.colors;
    final controller = TextEditingController(text: comic.name);
    final newName = await showDialog<String>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('修改名称'),
          content: TextField(
            controller: controller,
            autofocus: true,
            maxLength: 50,
            style: TextStyle(color: c.primaryText),
            decoration: InputDecoration(
              hintText: '输入新的名称',
              hintStyle: TextStyle(color: c.secondaryText),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, controller.text),
              child: const Text('保存'),
            ),
          ],
        );
      },
    );
    if (newName == null || newName.trim().isEmpty || !mounted) return;
    try {
      final index = comicManager.comics.indexWhere((x) => x.name == comic.name);
      if (index >= 0) {
        await comicManager.renameComic(index, newName.trim());
        final i = group.comicNames.indexOf(comic.name);
        if (i >= 0) group.comicNames[i] = newName.trim();
        await _loadGroups();
        if (mounted) setState(() {});
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('修改名称失败: $e', style: TextStyle(color: c.primaryText)),
            backgroundColor: c.cardBackground,
          ),
        );
      }
    }
  }

  /// 修改书架层中漫画的封面
  Future<void> _changeShelfCover(Comic comic) async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.image,
        allowMultiple: false,
      );
      if (result == null || result.files.isEmpty) return;
      final sourcePath = result.files.single.path;
      if (sourcePath == null || !mounted) return;

      final index = comicManager.comics.indexWhere((x) => x.name == comic.name);
      if (index < 0) return;
      await comicManager.updateComicCover(index, sourcePath);
      CoverCache.invalidate(sourcePath);
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) {
        final c = _themeController.colors;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('修改封面失败: $e', style: TextStyle(color: c.primaryText)),
            backgroundColor: c.cardBackground,
          ),
        );
      }
    }
  }

  /// 空状态点击导入：复用共享导入流程，完成后重新加载首页数据
  Future<void> _importFromEmpty() async {
    await pickAndImportFiles(context);
    if (!mounted) return;
    await _loadComics();
    if (mounted) setState(() {});
  }

  Widget _buildEmpty() {
    final c = _themeController.colors;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.auto_stories, size: 64, color: c.iconColor),
            const SizedBox(height: 16),
            Text(
              '还没有导入任何书',
              style: TextStyle(
                color: c.primaryText,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '支持 ZIP / CBZ / PDF / EPUB / TXT',
              textAlign: TextAlign.center,
              style: TextStyle(color: c.secondaryText, fontSize: 13),
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _importFromEmpty,
              style: FilledButton.styleFrom(
                backgroundColor: c.accent,
                padding: const EdgeInsets.symmetric(
                  horizontal: 28,
                  vertical: 14,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: const Icon(Icons.file_download, size: 20),
              label: const Text(
                '导入文件',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBookGrid() {
    final c = _themeController.colors;
    final comics = _sortedComics;
    // 默认排序模式：可长按拖拽自定义顺序
    if (_sortMode == _SortMode.timeDesc) {
      return _buildDefaultOrderGrid(comics, c);
    }
    // 按类型模式：分组显示（漫画/电子书/PDF 分开）
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [..._buildGroupedSlivers(comics, c)],
    );
  }

  /// 默认排序：可拖拽网格。
  ///
  /// 长按后移动 = 交换位置（持久化到 comics 数组顺序）；
  /// 长按后不动松手 = 弹出书操作菜单（改名/改封面/删除）。
  /// 拖拽时仅显示封面图（圆角），拖拽开始有震动与音效，交换时播放碰撞音。
  Widget _buildDefaultOrderGrid(List<Comic> comics, AppColorScheme c) {
    return Column(
      children: [
        // 标题栏
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
          child: Row(
            children: [
              Icon(Icons.collections_bookmark, size: 16, color: c.accent),
              const SizedBox(width: 6),
              Text(
                '书架 (${comics.length})',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: c.primaryText,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ReorderableGridView.builder(
            gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: _gridMaxExtent,
              mainAxisSpacing: 16,
              crossAxisSpacing: 12,
              childAspectRatio: 0.62,
            ),
            itemCount: comics.length,
            itemBuilder: (context, index) {
              final comic = comics[index];
              return _BookCard(
                key: ValueKey(comic.name),
                comic: comic,
                finished: _finishedMap[comic.name] ?? false,
                onTap: () => _openComic(comic),
              );
            },
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            physics: const AlwaysScrollableScrollPhysics(),
            dragWidgetBuilderV2: DragWidgetBuilderV2(
              builder: (index, child, screenshot) {
                final comic = comics[index];
                return _buildDragCoverFeedback(comic, c);
              },
            ),
            onDragStart: (_) => _onDragStartFeedback(),
            onReorder: (oldIndex, newIndex) {
              // 长按后未移动（起始 == 结束）→ 弹书操作菜单
              if (oldIndex == newIndex) {
                if (oldIndex >= 0 && oldIndex < comics.length) {
                  _showComicActions(comics[oldIndex]);
                }
                return;
              }
              // 与不同图片碰撞 → 轻震动
              _onDragSwapFeedback();
              // 同步更新内存并重建（避免放下后先回原位再跳新位）
              final list = List<Comic>.from(comicManager.comics);
              final item = list.removeAt(oldIndex);
              // 包语义：newIndex = 拖拽项占据的目标位置（非官方 ReorderableList 语义）
              list.insert(newIndex.clamp(0, list.length), item);
              comicManager.comics
                ..clear()
                ..addAll(list);
              if (mounted) setState(() {});
              // 异步持久化（不阻塞重建）
              comicManager.saveComics();
              _appConfig.setHomeDefaultOrderCustom(true);
            },
          ),
        ),
      ],
    );
  }

  List<Widget> _buildGroupedSlivers(List<Comic> comics, AppColorScheme c) {
    return [
      for (final group in _groupedComics(comics))
        if (group.items.isNotEmpty) ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
              child: Row(
                children: [
                  Icon(group.icon, size: 16, color: c.accent),
                  const SizedBox(width: 6),
                  Text(
                    '${group.label} (${group.items.length})',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      color: c.primaryText,
                    ),
                  ),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverGrid(
              gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: _gridMaxExtent,
                mainAxisSpacing: 16,
                crossAxisSpacing: 12,
                childAspectRatio: 0.62,
              ),
              delegate: SliverChildBuilderDelegate((context, index) {
                final comic = group.items[index];
                return _BookCard(
                  comic: comic,
                  finished: _finishedMap[comic.name] ?? false,
                  onTap: () => _openComic(comic),
                  onLongPress: () => _showComicActions(comic),
                );
              }, childCount: group.items.length),
            ),
          ),
        ],
    ];
  }

  /// 按类型分组（图集/电子书/文本/PDF 四组）
  List<_BookGroup> _groupedComics(List<Comic> comics) {
    final groups = <_BookGroup>[
      _BookGroup(label: '图集', icon: Icons.photo_library_outlined, items: []),
      _BookGroup(label: '电子书', icon: Icons.menu_book, items: []),
      _BookGroup(label: '文本', icon: Icons.article_outlined, items: []),
      _BookGroup(label: 'PDF', icon: Icons.picture_as_pdf, items: []),
    ];
    for (final comic in comics) {
      if (comic.isPdf) {
        groups[3].items.add(comic);
      } else if (comic.isTxt) {
        groups[2].items.add(comic);
      } else if (comic.isEpub) {
        groups[1].items.add(comic);
      } else {
        groups[0].items.add(comic);
      }
    }
    return groups;
  }
}

/// 分组信息
class _BookGroup {
  final String label;
  final IconData icon;
  final List<Comic> items;

  _BookGroup({required this.label, required this.icon, required this.items});
}

/// 书本卡片：封面 + 名称 + 类型角标 + 已读完标识（书名旁），支持长按删除
class _BookCard extends StatelessWidget {
  final Comic comic;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  /// 是否已读完（书名旁显示「已读完」标识）
  final bool finished;

  const _BookCard({
    super.key,
    required this.comic,
    required this.onTap,
    this.onLongPress,
    this.finished = false,
  });

  @override
  Widget build(BuildContext context) {
    final c = ThemeController().colors;
    return Pressable(
      onTap: onTap,
      onLongPress: onLongPress,
      pressedScale: 0.97,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 封面
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _buildCover(c),
                  // 类型角标
                  Positioned(top: 6, left: 6, child: _buildTypeBadge(c)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          // 书名 + 已读完标识（右下角、书名旁边）
          Row(
            children: [
              Expanded(
                child: Text(
                  comic.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: c.primaryText,
                  ),
                ),
              ),
              if (finished) ...[
                const SizedBox(width: 4),
                Text(
                  '已读完',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: c.accent,
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCover(AppColorScheme c) {
    final coverPath = comic.coverImagePath;
    if (coverPath != null && coverPath.isNotEmpty) {
      final file = File(coverPath);
      if (CoverCache.exists(coverPath)) {
        return Image.file(
          file,
          fit: BoxFit.cover,
          cacheWidth: 320,
          errorBuilder: (context, error, stackTrace) {
            return _buildPlaceholder(c);
          },
        );
      }
    }
    return _buildPlaceholder(c);
  }

  Widget _buildPlaceholder(AppColorScheme c) {
    return Container(
      color: c.iconBackground,
      child: Center(
        child: Icon(
          comic.isPdf
              ? Icons.picture_as_pdf
              : comic.isEpub
              ? Icons.menu_book
              : Icons.image,
          size: 36,
          color: c.iconColor,
        ),
      ),
    );
  }

  Widget _buildTypeBadge(AppColorScheme c) {
    String label;
    Color color;
    if (comic.isPdf) {
      label = 'PDF';
      color = Colors.redAccent;
    } else if (comic.isTxt) {
      label = 'TXT';
      color = Colors.green;
    } else if (comic.isEpub) {
      label = '电子书';
      color = c.accent;
    } else {
      label = '图集';
      color = c.secondaryText;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 9,
          color: color,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
