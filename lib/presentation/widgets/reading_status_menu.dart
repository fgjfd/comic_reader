import 'package:flutter/material.dart';
import '../../core/models/comic_model.dart';
import '../../core/utils/comic_manager.dart';
import '../../core/themes/theme_controller.dart';

/// 阅读状态菜单（详情页右上角 ⋮）
///
/// 三个选项：
/// - 阅读完毕：手动标记已读完（主页显示「已读完」角标）
/// - 阅读中：手动标记为阅读中（永不显示已读完）
/// - 删除：删除本书
///
/// 默认阅读中；未手动标记时按自动规则（最后一章 + 95%）判定。
class ReadingStatusMenu extends StatefulWidget {
  final Comic comic;
  final Future<void> Function()? onImportSameName;

  const ReadingStatusMenu({
    super.key,
    required this.comic,
    this.onImportSameName,
  });

  @override
  State<ReadingStatusMenu> createState() => _ReadingStatusMenuState();
}

class _ReadingStatusMenuState extends State<ReadingStatusMenu> {
  final ComicManager comicManager = ComicManager();
  final ThemeController _themeController = ThemeController();

  /// 手动阅读状态：null=自动判定（默认阅读中），'finished'=阅读完毕，'reading'=阅读中
  String? _status;

  @override
  void initState() {
    super.initState();
    _loadStatus();
  }

  Future<void> _loadStatus() async {
    final s = await comicManager.loadReadingStatus(widget.comic.name);
    if (mounted) {
      setState(() {
        _status = s;
      });
    }
  }

  /// 手动标记阅读状态（阅读完毕 / 阅读中）
  Future<void> _setStatus(String status) async {
    await comicManager.setReadingStatus(widget.comic.name, status);
    if (!mounted) return;
    setState(() {
      _status = status;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          status == 'finished' ? '已标记为阅读完毕' : '已标记为阅读中',
          style: TextStyle(color: _themeController.colors.primaryText),
        ),
        backgroundColor: _themeController.colors.cardBackground,
      ),
    );
  }

  /// 删除本书
  Future<void> _deleteComic() async {
    final c = _themeController.colors;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('删除确认'),
          content: Text(
            '确定要删除《${widget.comic.name}》吗？此操作不可撤销。',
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
    final index = comicManager.comics.indexWhere(
      (x) => x.name == widget.comic.name,
    );
    if (index >= 0) {
      await comicManager.removeComic(index);
      if (mounted) Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _themeController.colors;
    return PopupMenuButton<String>(
      icon: Icon(Icons.more_vert, color: c.iconColor),
      tooltip: '阅读状态',
      color: c.cardBackground,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      onSelected: (value) {
        switch (value) {
          case 'finished':
            _setStatus('finished');
            break;
          case 'reading':
            _setStatus('reading');
            break;
          case 'import_same_name':
            widget.onImportSameName?.call();
            break;
          case 'delete':
            _deleteComic();
            break;
        }
      },
      itemBuilder: (context) => [
        PopupMenuItem(
          value: 'finished',
          child: Row(
            children: [
              Icon(
                _status == 'finished'
                    ? Icons.check_circle
                    : Icons.check_circle_outline,
                size: 20,
                color: _status == 'finished' ? c.accent : c.iconColor,
              ),
              const SizedBox(width: 12),
              Text(
                '阅读完毕',
                style: TextStyle(fontSize: 15, color: c.primaryText),
              ),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'reading',
          child: Row(
            children: [
              Icon(
                _status != 'finished'
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
                size: 20,
                color: _status != 'finished' ? c.accent : c.iconColor,
              ),
              const SizedBox(width: 12),
              Text('阅读中', style: TextStyle(fontSize: 15, color: c.primaryText)),
            ],
          ),
        ),
        if (widget.onImportSameName != null) ...[
          const PopupMenuDivider(),
          PopupMenuItem(
            value: 'import_same_name',
            child: Row(
              children: [
                Icon(Icons.merge_type_rounded, size: 20, color: c.iconColor),
                const SizedBox(width: 12),
                Text(
                  '导入同名章节',
                  style: TextStyle(fontSize: 15, color: c.primaryText),
                ),
              ],
            ),
          ),
        ],
        const PopupMenuDivider(),
        PopupMenuItem(
          value: 'delete',
          child: Row(
            children: [
              Icon(Icons.delete_outline, size: 20, color: Colors.redAccent),
              const SizedBox(width: 12),
              Text(
                '删除',
                style: TextStyle(fontSize: 15, color: Colors.redAccent),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
