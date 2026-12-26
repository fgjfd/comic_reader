import 'package:flutter/material.dart';

import '../../core/sources/comic_source.dart';
import '../../core/sources/source_registry.dart';
import '../../core/themes/app_colors.dart';
import '../../core/themes/theme_controller.dart';
import '../../core/utils/online_reading_manager.dart';
import '../widgets/pressable.dart';
import 'online_reading_launcher.dart';
import 'source_detail_page.dart';

/// 我的收藏：在线阅读时点击星标收藏，点击条目直接回到上次阅读位置。
class FavoritesPage extends StatefulWidget {
  const FavoritesPage({super.key});

  @override
  State<FavoritesPage> createState() => _FavoritesPageState();
}

class _FavoritesPageState extends State<FavoritesPage> {
  final ThemeController _themeController = ThemeController();
  final OnlineReadingManager _onlineManager = OnlineReadingManager.instance;

  List<OnlineReadingEntry> _favorites = const [];
  bool _loading = true;
  String? _openingKey;

  @override
  void initState() {
    super.initState();
    _themeController.addListener(_onChanged);
    _onlineManager.addListener(_onOnlineChanged);
    _refresh();
  }

  Future<void> _refresh() async {
    await _onlineManager.ensureLoaded();
    if (!mounted) return;
    setState(() {
      _favorites = _onlineManager.favoriteEntries;
      _loading = false;
    });
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  void _onOnlineChanged() {
    if (!mounted) return;
    setState(() {
      _favorites = _onlineManager.favoriteEntries;
      _loading = false;
    });
  }

  @override
  void dispose() {
    _themeController.removeListener(_onChanged);
    _onlineManager.removeListener(_onOnlineChanged);
    super.dispose();
  }

  ComicSource? _sourceFor(OnlineReadingEntry entry) {
    for (final s in SourceRegistry.all) {
      if (s.id == entry.sourceId) return s;
    }
    return null;
  }

  Future<void> _open(OnlineReadingEntry entry) async {
    if (_openingKey != null) return;
    setState(() => _openingKey = entry.key);
    try {
      await openOnlineReadingEntry(context, entry);
    } finally {
      if (mounted) setState(() => _openingKey = null);
    }
  }

  Future<void> _unfavorite(OnlineReadingEntry entry) async {
    await _onlineManager.setFavorite(entry.sourceId, entry.comicId, false);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已取消收藏'), duration: Duration(seconds: 2)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = _themeController.colors;
    return Scaffold(
      backgroundColor: c.scaffoldBackground,
      appBar: AppBar(
        title: Text('我的收藏', style: TextStyle(color: c.appBarForeground)),
        backgroundColor: c.appBarBackground,
        foregroundColor: c.appBarForeground,
        elevation: 0,
      ),
      body: _loading
          ? Center(child: CircularProgressIndicator(color: c.accent))
          : _favorites.isEmpty
          ? _buildEmpty(c)
          : ListView.separated(
              padding: const EdgeInsets.symmetric(vertical: 8),
              itemCount: _favorites.length,
              separatorBuilder: (_, _) => Divider(height: 1, color: c.divider),
              itemBuilder: (context, index) => _buildTile(_favorites[index], c),
            ),
    );
  }

  Widget _buildEmpty(AppColorScheme c) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.star_border_rounded, size: 60, color: c.iconColor),
            const SizedBox(height: 12),
            Text(
              '还没有收藏的在线漫画',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: c.primaryText,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '在线阅读时点击右上角星标即可收藏；\n收藏后点击条目可回到上次阅读位置。',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                height: 1.5,
                color: c.secondaryText,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTile(OnlineReadingEntry entry, AppColorScheme c) {
    final source = _sourceFor(entry);
    final opening = _openingKey == entry.key;
    return Pressable(
      onTap: opening ? null : () => _open(entry),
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
                    '第 ${entry.imageIndex + 1} 页 · ${_formatTime(entry.lastReadAt)}',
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
            else
              IconButton(
                tooltip: '取消收藏',
                onPressed: () => _unfavorite(entry),
                icon: Icon(Icons.star_rounded, color: const Color(0xFFF2B01E)),
              ),
          ],
        ),
      ),
    );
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
