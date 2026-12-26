import 'dart:io';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:reorderable_grid_view/reorderable_grid_view.dart';
import '../../core/models/comic_model.dart';
import '../../core/utils/comic_manager.dart';
import '../../core/utils/group_manager.dart';
import '../../core/utils/app_navigator.dart';
import '../../core/themes/theme_controller.dart';
import '../../core/themes/app_colors.dart';
import '../widgets/add_comics_sheet.dart';
import '../pages/comic_detail_page.dart';
import '../pages/epub_detail_page.dart';
import '../pages/pdf_detail_page.dart';
import '../../core/utils/haptics.dart';

/// 自定义分组（文件夹）详情页
///
/// 展示放入该文件夹的书（封面网格）：
/// - 「添加漫画」弹窗：从全部已导入的书里勾选放入（一本可进多个文件夹）
/// - 书卡书名旁显示「已读完」标识；长按书卡：修改名称 / 修改封面 / 移出文件夹
/// - 顶栏菜单：重命名 / 删除文件夹
class CustomGroupPage extends StatefulWidget {
  final CustomGroup group;

  const CustomGroupPage({super.key, required this.group});

  @override
  State<CustomGroupPage> createState() => _CustomGroupPageState();
}

class _CustomGroupPageState extends State<CustomGroupPage> {
  final ComicManager _comicManager = ComicManager();
  final ThemeController _themeController = ThemeController();

  /// 组内书（按组内存储顺序）
  List<Comic> _comics = [];

  /// 每本书是否已读完（书名旁显示「已读完」）
  final Map<String, bool> _finishedMap = {};

  @override
  void initState() {
    super.initState();
    _refreshComics();
    _loadFinished();
  }

  /// 按组内书名从书架取书（书架里可能已被删除的书跳过）
  void _refreshComics() {
    final byName = {for (final c in _comicManager.comics) c.name: c};
    _comics = widget.group.comicNames
        .map((n) => byName[n])
        .whereType<Comic>()
        .toList();
  }

  /// 加载每本书的已读完状态
  Future<void> _loadFinished() async {
    final entries = await _comicManager.loadAllReadingProgress();
    if (!mounted) return;
    final byName = {for (final c in _comicManager.comics) c.name: c};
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
    setState(() {});
  }

  void _openComic(Comic comic) {
    if (comic.isEpub) {
      AppNavigator.push(context, EpubDetailPage(comic: comic));
    } else if (comic.isPdf) {
      AppNavigator.push(context, PdfDetailPage(comic: comic));
    } else {
      AppNavigator.push(
        context,
        ComicDetailPage(
          comic: comic,
          onLibraryChanged: () {
            if (!mounted) return;
            setState(_refreshComics);
            _loadFinished();
          },
        ),
      );
    }
  }

  // ---------------- 添加漫画 ----------------

  /// 添加漫画：底部弹窗列出全部已导入的书，勾选加入（已加入的显示选中，可取消）
  Future<void> _showAddComicsSheet() async {
    await showAddComicsSheet(context, widget.group);
    if (mounted) {
      setState(() => _refreshComics());
    }
  }

  Widget _buildThumb(Comic comic, AppColorScheme c) {
    final coverPath = comic.coverImagePath;
    if (coverPath != null && coverPath.isNotEmpty) {
      final file = File(coverPath);
      if (file.existsSync()) {
        return Image.file(file, fit: BoxFit.cover);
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
        size: 18,
        color: c.iconColor,
      ),
    );
  }

  // ---------------- 书卡操作 ----------------

  /// 长按书卡：修改名称 / 修改封面 / 移出文件夹
  Future<void> _showComicActions(Comic comic) async {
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
                      Icon(
                        Icons.folder_off_outlined,
                        size: 20,
                        color: Colors.redAccent,
                      ),
                      const SizedBox(width: 16),
                      Text(
                        '移出文件夹',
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
      await _renameComic(comic);
    } else if (action == 'cover') {
      await _changeCover(comic);
    } else if (action == 'remove') {
      await _comicManager.groupManager.removeComicFromGroup(
        widget.group.id,
        comic.name,
      );
      if (!mounted) return;
      setState(() {
        widget.group.comicNames.remove(comic.name);
        _refreshComics();
      });
    }
  }

  /// 修改漫画名称（同步更新分组中的名称）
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
      final index = _comicManager.comics.indexWhere(
        (x) => x.name == comic.name,
      );
      if (index >= 0) {
        await _comicManager.renameComic(index, newName.trim());
        // 同步本页分组对象中的名称（磁盘 groups.json 已由 renameComic 同步）
        final i = widget.group.comicNames.indexOf(comic.name);
        if (i >= 0) widget.group.comicNames[i] = newName.trim();
        if (mounted) {
          setState(() => _refreshComics());
        }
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

  /// 修改封面（时间戳文件名方案，立即生效）
  Future<void> _changeCover(Comic comic) async {
    final c = _themeController.colors;
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.image,
        allowMultiple: false,
      );
      if (result == null || result.files.isEmpty) return;
      final sourcePath = result.files.single.path;
      if (sourcePath == null || !mounted) return;

      final index = _comicManager.comics.indexWhere(
        (x) => x.name == comic.name,
      );
      if (index < 0) return;
      await _comicManager.updateComicCover(index, sourcePath);
      if (mounted) {
        setState(() => _refreshComics());
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('修改封面失败: $e', style: TextStyle(color: c.primaryText)),
            backgroundColor: c.cardBackground,
          ),
        );
      }
    }
  }

  // ---------------- 文件夹菜单 ----------------

  /// 顶栏菜单：重命名 / 删除文件夹
  Future<void> _showGroupMenu() async {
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
                        widget.group.kind == 'shelf' ? '重命名书架' : '重命名文件夹',
                        style: TextStyle(fontSize: 16, color: c.primaryText),
                      ),
                    ],
                  ),
                ),
              ),
              if (widget.group.kind == 'shelf')
                InkWell(
                  onTap: () => Navigator.pop(context, 'position'),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 14,
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.swap_vert, size: 20, color: c.accent),
                        const SizedBox(width: 16),
                        Text(
                          '调整书架位置',
                          style: TextStyle(fontSize: 16, color: c.accent),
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
                        widget.group.kind == 'shelf' ? '删除书架' : '删除文件夹',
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
      await _renameGroup();
    } else if (action == 'position') {
      await _adjustShelfPosition();
    } else if (action == 'delete') {
      await _deleteGroup();
    }
  }

  Future<void> _renameGroup() async {
    final c = _themeController.colors;
    final controller = TextEditingController(text: widget.group.name);
    final newName = await showDialog<String>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(widget.group.kind == 'shelf' ? '重命名书架' : '重命名文件夹'),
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
              child: const Text('保存'),
            ),
          ],
        );
      },
    );
    if (newName == null || newName.trim().isEmpty || !mounted) return;
    await _comicManager.groupManager.renameGroup(
      widget.group.id,
      newName.trim(),
    );
    setState(() {
      widget.group.name = newName.trim();
    });
  }

  Future<void> _deleteGroup() async {
    final c = _themeController.colors;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(widget.group.kind == 'shelf' ? '删除书架' : '删除文件夹'),
          content: Text(
            widget.group.kind == 'shelf'
                ? '删除「${widget.group.name}」书架？不会删除里面的书。'
                : '删除「${widget.group.name}」文件夹？不会删除里面的书。',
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
    await _comicManager.groupManager.deleteGroup(widget.group.id);
    if (mounted) Navigator.pop(context);
  }

  /// 调整书架位置：显示该书架在所有书架中的位置，上移/下移调序
  Future<void> _adjustShelfPosition() async {
    final c = _themeController.colors;
    final shelves = _comicManager.groupManager.shelves();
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
        return StatefulBuilder(
          builder: (context, setSheet) {
            final idx = shelves.indexWhere((g) => g.id == widget.group.id);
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
                      '书架位置：' +
                          (idx + 1).toString() +
                          ' / ' +
                          shelves.length.toString(),
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: c.primaryText,
                      ),
                    ),
                  ),
                  InkWell(
                    onTap: idx > 0 ? () => Navigator.pop(context, 'up') : null,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 14,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.arrow_upward,
                            size: 20,
                            color: idx > 0 ? c.primaryText : c.divider,
                          ),
                          const SizedBox(width: 12),
                          Text(
                            '上移一位',
                            style: TextStyle(
                              fontSize: 16,
                              color: idx > 0 ? c.primaryText : c.divider,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  InkWell(
                    onTap: idx >= 0 && idx < shelves.length - 1
                        ? () => Navigator.pop(context, 'down')
                        : null,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 14,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.arrow_downward,
                            size: 20,
                            color: idx < shelves.length - 1
                                ? c.primaryText
                                : c.divider,
                          ),
                          const SizedBox(width: 12),
                          Text(
                            '下移一位',
                            style: TextStyle(
                              fontSize: 16,
                              color: idx < shelves.length - 1
                                  ? c.primaryText
                                  : c.divider,
                            ),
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
      },
    );
    if (action == null || !mounted) return;
    final idx = shelves.indexWhere((g) => g.id == widget.group.id);
    if (idx < 0) return;
    final ids = shelves.map((g) => g.id).toList();
    if (action == 'up' && idx > 0) {
      final item = ids.removeAt(idx);
      ids.insert(idx - 1, item);
    } else if (action == 'down' && idx < ids.length - 1) {
      final item = ids.removeAt(idx);
      ids.insert(idx + 1, item);
    }
    await _comicManager.groupManager.reorderGroups(ids);
    if (mounted) setState(() {});
  }

  // ---------------- 构建 ----------------

  @override
  Widget build(BuildContext context) {
    final c = _themeController.colors;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.group.name, overflow: TextOverflow.ellipsis),
        backgroundColor: c.appBarBackground,
        foregroundColor: c.appBarForeground,
        elevation: 0,
        actions: [
          IconButton(
            icon: Icon(Icons.more_vert, color: c.iconColor),
            tooltip: '文件夹操作',
            onPressed: _showGroupMenu,
          ),
        ],
      ),
      body: Container(
        color: c.scaffoldBackground,
        child: Column(
          children: [
            Expanded(
              child: _comics.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.folder_open, size: 64, color: c.iconColor),
                          const SizedBox(height: 16),
                          Text(
                            '文件夹还是空的',
                            style: TextStyle(
                              fontSize: 16,
                              color: c.secondaryText,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            '点下方「添加漫画」放入书籍',
                            style: TextStyle(
                              fontSize: 13,
                              color: c.secondaryText,
                            ),
                          ),
                        ],
                      ),
                    )
                  : ReorderableGridView.builder(
                      padding: const EdgeInsets.all(16),
                      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                        maxCrossAxisExtent: 140,
                        mainAxisSpacing: 16,
                        crossAxisSpacing: 12,
                        childAspectRatio: 0.62,
                      ),
                      itemCount: _comics.length,
                      itemBuilder: (context, index) {
                        final comic = _comics[index];
                        final finished = _finishedMap[comic.name] ?? false;
                        return KeyedSubtree(
                          key: ValueKey(comic.name),
                          child: GestureDetector(
                            onTap: () => _openComic(comic),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(8),
                                    child: _buildThumb(comic, c),
                                  ),
                                ),
                                const SizedBox(height: 6),
                                // 书名 + 已读完（书名再长也不影响已读完显示）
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
                      },
                      dragWidgetBuilderV2: DragWidgetBuilderV2(
                        builder: (index, child, screenshot) {
                          final comic = _comics[index];
                          return ClipRRect(
                            borderRadius: BorderRadius.circular(14),
                            child: SizedBox(
                              width: 100,
                              height: 150,
                              child: _buildThumb(comic, c),
                            ),
                          );
                        },
                      ),
                      onDragStart: (_) {
                        AppHaptics.mediumImpact();
                      },
                      onReorder: (oldIndex, newIndex) {
                        // 长按后未移动 → 弹书操作菜单
                        if (oldIndex == newIndex) {
                          if (oldIndex >= 0 && oldIndex < _comics.length) {
                            _showComicActions(_comics[oldIndex]);
                          }
                          return;
                        }
                        // 与不同图片碰撞 → 轻震动
                        AppHaptics.selectionClick();
                        // 同步更新内存并重建（避免放下后先回原位再跳新位）
                        final names = List<String>.from(
                          widget.group.comicNames,
                        );
                        final item = names.removeAt(oldIndex);
                        names.insert(newIndex.clamp(0, names.length), item);
                        widget.group.comicNames
                          ..clear()
                          ..addAll(names);
                        if (mounted) {
                          setState(() => _refreshComics());
                        }
                        // 异步持久化（不阻塞重建）
                        _comicManager.groupManager.reorderComicNames(
                          widget.group.id,
                          names,
                        );
                      },
                    ),
            ),
            // 底部添加按钮
            SafeArea(
              top: false,
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: c.cardBackground,
                  border: Border(top: BorderSide(color: c.divider)),
                ),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _showAddComicsSheet,
                    icon: const Icon(Icons.add),
                    label: const Text('添加漫画'),
                    style: FilledButton.styleFrom(backgroundColor: c.accent),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
