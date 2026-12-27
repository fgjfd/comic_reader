import 'dart:io';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import '../../core/models/comic_model.dart';
import '../../core/sources/comic_source.dart';
import '../../core/sources/source_registry.dart';
import '../../core/utils/comic_manager.dart';
import '../../core/utils/online_reading_manager.dart';
import '../../core/services/comic_service.dart' show ReadingProgressEntry;
import '../../core/utils/app_navigator.dart';
import '../../core/themes/theme_controller.dart';
import '../../core/themes/app_colors.dart';
import 'comic_detail_page.dart';
import 'epub_detail_page.dart';
import 'online_reading_launcher.dart';
import 'pdf_detail_page.dart';
import 'source_detail_page.dart';
import '../widgets/pressable.dart';

class _HistoryRow {
  final Comic? comic;
  final OnlineReadingEntry? online;
  final DateTime time;

  const _HistoryRow({this.comic, this.online, required this.time});
}

/// 历史页：最近阅读记录
///
/// 展示所有有阅读记录的书，按最近阅读时间从上到下排列（最新在最上）。
/// 点击打开阅读器；长按弹菜单：修改名称 / 修改封面 / 删除。
class HistoryPage extends StatefulWidget {
  /// 页面滚动方向回调（正=向下滚，负=向上滚），MainScreen 据此隐藏/显示底部导航栏
  final ValueChanged<double>? onScroll;

  const HistoryPage({super.key, this.onScroll});

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  final ComicManager _comicManager = ComicManager();
  final ThemeController _themeController = ThemeController();
  final OnlineReadingManager _onlineManager = OnlineReadingManager.instance;

  List<Comic> _recent = [];
  List<OnlineReadingEntry> _onlineRecent = const [];
  bool _loading = true;
  String? _openingOnlineKey;

  /// 每本书的最近阅读时间（用于列表展示）
  final Map<String, DateTime> _lastReadMap = {};

  /// 已读完的书名集合
  final Set<String> _finishedNames = {};

  @override
  void initState() {
    super.initState();
    _themeController.addListener(_onThemeChanged);
    _onlineManager.addListener(_onOnlineChanged);
    _comicManager.libraryRevision.addListener(_onLibraryChanged);
    _load();
  }

  @override
  void dispose() {
    _themeController.removeListener(_onThemeChanged);
    _onlineManager.removeListener(_onOnlineChanged);
    _comicManager.libraryRevision.removeListener(_onLibraryChanged);
    super.dispose();
  }

  void _onThemeChanged() {
    if (mounted) setState(() {});
  }

  void _onLibraryChanged() {
    if (mounted) _load();
  }

  void _onOnlineChanged() {
    if (!mounted) return;
    setState(() {
      _onlineRecent = _onlineManager.historyEntries;
    });
  }

  Future<void> _load() async {
    await _comicManager.loadComics();
    final entries = await _comicManager.loadAllReadingProgress();
    final byName = {for (final c in _comicManager.comics) c.name: c};
    final sorted = List<ReadingProgressEntry>.from(entries)
      ..sort((a, b) {
        final ta = a.lastReadAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        final tb = b.lastReadAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        return tb.compareTo(ta);
      });

    final recent = <Comic>[];
    _lastReadMap.clear();
    _finishedNames.clear();
    for (final entry in sorted) {
      final comic = byName[entry.comicName];
      if (comic == null) continue;
      if (!recent.contains(comic)) recent.add(comic);
      _lastReadMap[entry.comicName] =
          entry.lastReadAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      if (comic.chapters.isNotEmpty &&
          ComicManager.isFinished(
            comic,
            status: entry.status,
            chapter: entry.chapter,
            image: entry.image,
          )) {
        _finishedNames.add(entry.comicName);
      }
    }

    await _onlineManager.ensureLoaded();
    if (mounted) {
      setState(() {
        _recent = recent;
        _onlineRecent = _onlineManager.historyEntries;
        _loading = false;
      });
    }
  }

  void _openComic(Comic comic) {
    if (comic.isEpub) {
      AppNavigator.push(context, EpubDetailPage(comic: comic));
    } else if (comic.isPdf) {
      AppNavigator.push(context, PdfDetailPage(comic: comic));
    } else {
      AppNavigator.push(
        context,
        ComicDetailPage(comic: comic, onLibraryChanged: _load),
      );
    }
  }

  ComicSource? _sourceFor(OnlineReadingEntry entry) {
    for (final s in SourceRegistry.all) {
      if (s.id == entry.sourceId) return s;
    }
    return null;
  }

  Future<void> _openOnline(OnlineReadingEntry entry) async {
    if (_openingOnlineKey != null) return;
    setState(() => _openingOnlineKey = entry.key);
    try {
      await openOnlineReadingEntry(context, entry);
    } finally {
      if (mounted) setState(() => _openingOnlineKey = null);
    }
  }

  Future<void> _removeOnline(OnlineReadingEntry entry) async {
    final c = _themeController.colors;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('删除阅读记录'),
          content: Text(
            '确定删除《${entry.title}》的在线阅读记录吗？',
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
    await _onlineManager.removeEntry(entry);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已删除阅读记录'), duration: Duration(seconds: 2)),
    );
  }

  // ---------------- 长按菜单：改名 / 改封面 / 删除 ----------------

  Future<void> _showComicActions(Comic comic) async {
    // 长按触觉反馈由 Pressable 触发，此处不再重复触发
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
              _actionItem(
                context,
                Icons.drive_file_rename_outline,
                '修改名称',
                'rename',
              ),
              _actionItem(context, Icons.image_outlined, '修改封面', 'cover'),
              _actionItem(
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
        await _changeCover(comic);
        break;
      case 'delete':
        await _deleteComic(comic);
        break;
    }
  }

  Widget _actionItem(
    BuildContext context,
    IconData icon,
    String label,
    String value, {
    bool danger = false,
  }) {
    final c = _themeController.colors;
    final color = danger ? Colors.redAccent : c.iconColor;
    return InkWell(
      onTap: () => Navigator.pop(context, value),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
        child: Row(
          children: [
            Icon(icon, size: 20, color: color),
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
    if (newName == null || newName.trim().isEmpty || !mounted) return;
    try {
      final index = _comicManager.comics.indexWhere(
        (x) => x.name == comic.name,
      );
      if (index >= 0) {
        await _comicManager.renameComic(index, newName.trim());
        await _load();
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
      if (mounted) await _load();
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

  Future<void> _deleteComic(Comic comic) async {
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
    final index = _comicManager.comics.indexWhere((x) => x.name == comic.name);
    if (index < 0) return;
    await _comicManager.removeComic(index);
    await _load();
  }

  // ---------------- 构建 ----------------

  Future<void> _confirmClearHistory() async {
    final c = _themeController.colors;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: c.cardBackground,
          title: const Text('清空历史记录'),
          content: Text(
            '确定清空全部历史记录吗？\n\n只清除本地/在线阅读记录和最近阅读进度，不会删除书架中的漫画、手动书签和我的收藏。',
            style: TextStyle(fontSize: 13.5, height: 1.5, color: c.primaryText),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('清空'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    await _comicManager.clearHistory();
    await _onlineManager.clearHistory();
    if (!mounted) return;
    await _load();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('历史记录已清空'), duration: Duration(seconds: 2)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = _themeController.colors;
    final rows = <_HistoryRow>[
      for (final comic in _recent)
        _HistoryRow(
          comic: comic,
          time:
              _lastReadMap[comic.name] ??
              DateTime.fromMillisecondsSinceEpoch(0),
        ),
      for (final entry in _onlineRecent)
        _HistoryRow(online: entry, time: entry.lastReadAt),
    ]..sort((a, b) => b.time.compareTo(a.time));
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification is ScrollUpdateNotification) {
          final delta = notification.scrollDelta ?? 0;
          if (delta.abs() >= 0.5) {
            widget.onScroll?.call(delta);
          }
        }
        return false;
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('历史'),
          elevation: 0,
          backgroundColor: c.appBarBackground,
          foregroundColor: c.appBarForeground,
          actions: [
            TextButton.icon(
              onPressed: rows.isEmpty || _loading ? null : _confirmClearHistory,
              icon: const Icon(Icons.delete_sweep_outlined, size: 20),
              label: const Text('清空'),
              style: TextButton.styleFrom(
                foregroundColor: c.appBarForeground,
                disabledForegroundColor: c.secondaryText.withValues(
                  alpha: 0.45,
                ),
              ),
            ),
          ],
        ),
        body: Container(
          color: c.scaffoldBackground,
          child: _loading
              ? Center(child: CircularProgressIndicator(color: c.accent))
              : rows.isEmpty
              ? ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: [
                    const SizedBox(height: 120),
                    Icon(Icons.history, size: 56, color: c.iconColor),
                    const SizedBox(height: 12),
                    Center(
                      child: Text(
                        '还没有阅读记录',
                        style: TextStyle(fontSize: 14, color: c.secondaryText),
                      ),
                    ),
                  ],
                )
              : ListView.separated(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  itemCount: rows.length,
                  separatorBuilder: (context, index) =>
                      Divider(height: 1, color: c.divider),
                  itemBuilder: (context, index) {
                    final row = rows[index];
                    final online = row.online;
                    if (online != null) {
                      return _buildOnlineHistoryTile(online, c);
                    }
                    return _buildHistoryTile(row.comic!, c);
                  },
                ),
        ),
      ),
    );
  }

  Widget _buildOnlineHistoryTile(OnlineReadingEntry entry, AppColorScheme c) {
    final source = _sourceFor(entry);
    final opening = _openingOnlineKey == entry.key;
    return Pressable(
      onTap: opening ? null : () => _openOnline(entry),
      onLongPress: () => _removeOnline(entry),
      pressedScale: 0.98,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: SizedBox(
                width: 48,
                height: 64,
                child: entry.coverUrl.trim().isEmpty || source == null
                    ? Container(
                        color: c.iconBackground,
                        child: Icon(
                          Icons.public_rounded,
                          size: 22,
                          color: c.iconColor,
                        ),
                      )
                    : SourceCoverImage(
                        source: source,
                        url: entry.coverUrl,
                        fit: BoxFit.cover,
                      ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: c.primaryText,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${entry.sourceName} · ${entry.chapterTitle}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: c.secondaryText),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '第 ${entry.imageIndex + 1} 页 · 最近阅读 ${_formatTime(entry.lastReadAt)}',
                    style: TextStyle(fontSize: 12, color: c.secondaryText),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (opening)
              SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: c.accent,
                ),
              )
            else if (entry.favorite)
              Icon(Icons.star_rounded, size: 22, color: const Color(0xFFF2B01E))
            else
              Icon(
                Icons.chevron_right_rounded,
                size: 22,
                color: c.secondaryText,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildHistoryTile(Comic comic, AppColorScheme c) {
    final lastRead = _lastReadMap[comic.name];
    final finished = _isFinished(comic);
    return Pressable(
      onTap: () => _openComic(comic),
      onLongPress: () => _showComicActions(comic),
      pressedScale: 0.98,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            // 封面缩略图
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: SizedBox(
                width: 48,
                height: 64,
                child: _buildThumb(comic, c),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    comic.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: c.primaryText,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _typeLabel(comic),
                    style: TextStyle(fontSize: 12, color: c.secondaryText),
                  ),
                  if (lastRead != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      '最近阅读 ${_formatTime(lastRead)}',
                      style: TextStyle(fontSize: 12, color: c.secondaryText),
                    ),
                  ],
                ],
              ),
            ),
            if (finished)
              Text(
                '已读完',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: c.accent,
                ),
              ),
          ],
        ),
      ),
    );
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
        size: 20,
        color: c.iconColor,
      ),
    );
  }

  bool _isFinished(Comic comic) {
    return _finishedNames.contains(comic.name);
  }

  String _typeLabel(Comic comic) {
    if (comic.isPdf) return 'PDF';
    if (comic.isTxt) return '文本';
    if (comic.isEpub) return '电子书';
    return '图集';
  }

  String _formatTime(DateTime time) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(time.year, time.month, time.day);
    final diff = today.difference(day).inDays;
    if (diff == 0) {
      final h = time.hour.toString().padLeft(2, '0');
      final m = time.minute.toString().padLeft(2, '0');
      return '今天 $h:$m';
    }
    if (diff == 1) return '昨天';
    if (diff < 7) return '$diff 天前';
    return '${time.month}月${time.day}日';
  }
}
