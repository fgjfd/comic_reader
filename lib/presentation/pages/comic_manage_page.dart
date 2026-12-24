import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/models/comic_model.dart';
import '../../core/utils/comic_manager.dart';
import '../../core/themes/theme_controller.dart';
import '../../core/themes/app_colors.dart';

/// 管理漫画页（设置 → 管理漫画）
///
/// 网格展示所有已导入的书，进入即勾选模式：
/// - 点选卡片多选，底部操作栏批量删除
/// - 全选 / 已选 N 本 / 删除
class ComicManagePage extends StatefulWidget {
  const ComicManagePage({super.key});

  @override
  State<ComicManagePage> createState() => _ComicManagePageState();
}

class _ComicManagePageState extends State<ComicManagePage> {
  final ComicManager _comicManager = ComicManager();
  final ThemeController _themeController = ThemeController();
  List<Comic> _comics = [];
  bool _loading = true;
  final Set<String> _selectedNames = {};

  @override
  void initState() {
    super.initState();
    _themeController.addListener(_onThemeChanged);
    _loadComics();
  }

  @override
  void dispose() {
    _themeController.removeListener(_onThemeChanged);
    super.dispose();
  }

  void _onThemeChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadComics() async {
    try {
      await _comicManager.loadComics();
      _comics = _comicManager.comics;
    } catch (e) {
      debugPrint('加载漫画失败: $e');
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
        });
      }
    }
  }

  void _toggleSelect(String name) {
    setState(() {
      if (!_selectedNames.remove(name)) {
        _selectedNames.add(name);
      }
    });
  }

  /// 批量删除选中的书
  Future<void> _deleteSelected() async {
    final c = _themeController.colors;
    final count = _selectedNames.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('删除确认'),
          content: Text(
            '确定要删除选中的 $count 本书吗？此操作不可撤销。',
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

    final indices = <int>[];
    for (var i = 0; i < _comicManager.comics.length; i++) {
      if (_selectedNames.contains(_comicManager.comics[i].name)) {
        indices.add(i);
      }
    }
    await _comicManager.removeComics(indices);
    await _loadComics();
    if (!mounted) return;
    setState(() {
      _selectedNames.clear();
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已删除 $count 本书', style: TextStyle(color: c.primaryText)),
        backgroundColor: c.cardBackground,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = _themeController.colors;
    return Scaffold(
      appBar: AppBar(
        title: const Text('管理漫画'),
        elevation: 0,
        backgroundColor: c.appBarBackground,
        foregroundColor: c.appBarForeground,
      ),
      body: Container(
        color: c.scaffoldBackground,
        child: _loading
            ? Center(child: CircularProgressIndicator(color: c.accent))
            : _comics.isEmpty
            ? Center(
                child: Text(
                  '还没有导入任何书',
                  style: TextStyle(color: c.secondaryText, fontSize: 16),
                ),
              )
            : GridView.builder(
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
                  final selected = _selectedNames.contains(comic.name);
                  return GestureDetector(
                    onTap: () => _toggleSelect(comic.name),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                _buildCover(comic, c),
                                // 勾选指示
                                Positioned(
                                  top: 6,
                                  right: 6,
                                  child: Icon(
                                    selected
                                        ? Icons.check_circle
                                        : Icons.radio_button_unchecked,
                                    size: 22,
                                    color: selected ? c.accent : Colors.white,
                                  ),
                                ),
                                if (selected)
                                  Container(
                                    color: c.accent.withValues(alpha: 0.18),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          comic.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: c.primaryText,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
      ),
      // 底部批量操作栏
      bottomNavigationBar: _comics.isEmpty
          ? null
          : SafeArea(
              top: false,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: c.cardBackground,
                  border: Border(top: BorderSide(color: c.divider, width: 1)),
                ),
                child: Row(
                  children: [
                    TextButton(
                      onPressed: () {
                        setState(() {
                          if (_selectedNames.length == _comics.length) {
                            _selectedNames.clear();
                          } else {
                            _selectedNames
                              ..clear()
                              ..addAll(_comics.map((e) => e.name));
                          }
                        });
                      },
                      child: Text(
                        _selectedNames.length == _comics.length ? '取消全选' : '全选',
                        style: TextStyle(color: c.accent, fontSize: 15),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        '已选 ${_selectedNames.length}',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 14, color: c.secondaryText),
                      ),
                    ),
                    TextButton(
                      onPressed: _selectedNames.isEmpty
                          ? null
                          : _deleteSelected,
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.redAccent,
                        disabledForegroundColor: c.divider,
                      ),
                      child: const Text('删除', style: TextStyle(fontSize: 15)),
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _buildCover(Comic comic, AppColorScheme c) {
    final coverPath = comic.coverImagePath;
    if (coverPath != null && coverPath.isNotEmpty) {
      final file = File(coverPath);
      if (file.existsSync()) {
        return Image.file(
          file,
          fit: BoxFit.cover,
          errorBuilder: (context, error, stackTrace) {
            return _buildPlaceholder(comic, c);
          },
        );
      }
    }
    return _buildPlaceholder(comic, c);
  }

  Widget _buildPlaceholder(Comic comic, AppColorScheme c) {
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
}
