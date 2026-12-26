import 'dart:io';
import 'package:flutter/material.dart';
import '../../core/models/comic_model.dart';
import '../../core/utils/bookmark_manager.dart';
import '../../core/themes/theme_controller.dart';
import '../../core/themes/app_colors.dart';

/// 书籍详情页公共布局组件
///
/// 漫画 / 电子书 / PDF 三个详情页共用：
/// - 封面 + 操作按钮卡（继续阅读 / 选择章节）
/// - 信息卡（书名、章节数等）
/// - 书签卡（自动书签 + 手动书签）
/// - 卡片统一圆角 12 + 阴影样式
class BookDetailView extends StatelessWidget {
  final Comic comic;

  /// 封面占位图标（不同书型不同：漫画=image、电子书=menu_book、PDF=pdf）
  final IconData coverPlaceholderIcon;

  /// 信息行内容（章节数等，各页自定义）
  final Widget? infoExtra;

  /// 操作按钮（继续阅读 / 选择章节）
  final List<BookAction> actions;

  /// 书签列表
  final List<Bookmark> bookmarks;

  /// 书签副标题（各书型自定义："第N章 - 图片M" / "第N章 - P%"）
  final String Function(Bookmark bookmark)? bookmarkSubtitle;

  /// 点击书签回调（定位到书签位置）
  final void Function(Bookmark bookmark)? onBookmarkTap;

  /// 删除书签回调
  final Future<void> Function(Bookmark bookmark)? onBookmarkDelete;

  /// 额外内容（追加在书签区之后）
  final List<Widget> extraSections;

  const BookDetailView({
    super.key,
    required this.comic,
    required this.coverPlaceholderIcon,
    required this.actions,
    required this.bookmarks,
    this.infoExtra,
    this.bookmarkSubtitle,
    this.onBookmarkTap,
    this.onBookmarkDelete,
    this.extraSections = const [],
  });

  @override
  Widget build(BuildContext context) {
    final c = ThemeController().colors;
    final compactActions = actions.length > 2;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16.0),
      child: Column(
        children: [
          // 封面 + 操作卡
          _buildCard(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 120, height: 180, child: _buildCoverSection(c)),
                const SizedBox(width: 16),
                Expanded(
                  child: SizedBox(
                    height: 180,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        for (final action in actions) ...[
                          _buildActionCard(c, action, compact: compactActions),
                          if (action != actions.last)
                            SizedBox(height: compactActions ? 6 : 12),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          _buildInfoSection(c),
          _buildBookmarksSection(c),
          ...extraSections,
        ],
      ),
    );
  }

  // ---------------- 卡片容器 ----------------

  Widget _buildCard({required Widget child}) {
    final c = ThemeController().colors;
    return Container(
      decoration: BoxDecoration(
        color: c.cardBackground,
        borderRadius: BorderRadius.circular(12.0),
        boxShadow: [
          BoxShadow(
            color: c.divider,
            spreadRadius: 1,
            blurRadius: 3,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      padding: const EdgeInsets.all(16.0),
      child: child,
    );
  }

  // ---------------- 封面 ----------------

  Widget _buildCoverSection(AppColorScheme c) {
    final coverPath = comic.coverImagePath;
    if (coverPath != null && coverPath.isNotEmpty) {
      final file = File(coverPath);
      if (file.existsSync()) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(8.0),
          child: Image.file(
            file,
            fit: BoxFit.cover,
            width: double.infinity,
            height: double.infinity,
            cacheWidth: 480,
            errorBuilder: (context, error, stackTrace) {
              return _buildCoverPlaceholder(c);
            },
          ),
        );
      }
    }
    return _buildCoverPlaceholder(c);
  }

  Widget _buildCoverPlaceholder(AppColorScheme c) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8.0),
        color: c.iconBackground,
        border: Border.all(color: c.divider, width: 1),
      ),
      child: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(coverPlaceholderIcon, size: 48, color: c.iconColor),
            const SizedBox(height: 8),
            Text('无封面', style: TextStyle(color: c.secondaryText, fontSize: 12)),
          ],
        ),
      ),
    );
  }

  // ---------------- 操作卡 ----------------

  Widget _buildActionCard(
    AppColorScheme c,
    BookAction action, {
    bool compact = false,
  }) {
    return GestureDetector(
      onTap: action.onTap,
      child: Container(
        padding: compact
            ? const EdgeInsets.symmetric(horizontal: 10, vertical: 6)
            : const EdgeInsets.all(12.0),
        decoration: BoxDecoration(
          color: c.iconBackground,
          borderRadius: BorderRadius.circular(8.0),
          border: Border.all(color: c.divider, width: 1),
        ),
        child: Row(
          children: [
            Container(
              width: compact ? 32 : 40,
              height: compact ? 32 : 40,
              decoration: BoxDecoration(
                color: c.cardBackground,
                borderRadius: BorderRadius.circular(compact ? 16 : 20),
              ),
              child: Center(
                child: Icon(
                  action.icon,
                  color: c.iconColor,
                  size: compact ? 18 : 20,
                ),
              ),
            ),
            SizedBox(width: compact ? 8 : 12),
            Expanded(
              child: Text(
                action.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: compact ? 14 : 16,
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
  }

  // ---------------- 信息卡 ----------------

  Widget _buildInfoSection(AppColorScheme c) {
    return _buildCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            comic.name,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: c.primaryText,
            ),
          ),
          if (infoExtra != null) ...[const SizedBox(height: 12), infoExtra!],
        ],
      ),
    );
  }

  // ---------------- 书签卡 ----------------

  Widget _buildBookmarksSection(AppColorScheme c) {
    if (bookmarks.isEmpty) return const SizedBox();
    final recentBookmark = BookmarkManager.getRecentBookmark(bookmarks);
    final manualBookmarks = BookmarkManager.getManualBookmarks(bookmarks);

    return Container(
      margin: const EdgeInsets.only(top: 16),
      decoration: BoxDecoration(
        color: c.cardBackground,
        borderRadius: BorderRadius.circular(12.0),
        boxShadow: [
          BoxShadow(
            color: c.divider,
            spreadRadius: 1,
            blurRadius: 3,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      padding: const EdgeInsets.all(16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '书签',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: c.primaryText,
            ),
          ),
          const SizedBox(height: 12),
          if (recentBookmark != null) ...[
            Text(
              '自动书签',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: c.secondaryText,
              ),
            ),
            const SizedBox(height: 8),
            _buildBookmarkItem(c, recentBookmark),
            const SizedBox(height: 16),
          ],
          if (manualBookmarks.isNotEmpty) ...[
            Text(
              '手动书签',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: c.secondaryText,
              ),
            ),
            const SizedBox(height: 8),
            ...manualBookmarks
                .map((bookmark) => _buildBookmarkItem(c, bookmark))
                .toList(),
          ],
        ],
      ),
    );
  }

  Widget _buildBookmarkItem(AppColorScheme c, Bookmark bookmark) {
    return GestureDetector(
      onTap: () => onBookmarkTap?.call(bookmark),
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: c.iconBackground,
          borderRadius: BorderRadius.circular(8.0),
          border: Border.all(color: c.divider, width: 1),
        ),
        child: Row(
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: bookmark.isAuto
                    ? c.accent.withValues(alpha: 0.2)
                    : c.iconBackground,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Center(
                child: Icon(
                  bookmark.isAuto ? Icons.history : Icons.bookmark,
                  size: 16,
                  color: bookmark.isAuto ? c.accent : c.iconColor,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    bookmark.name,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: c.primaryText,
                    ),
                  ),
                  if (bookmarkSubtitle != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      bookmarkSubtitle!(bookmark),
                      style: TextStyle(fontSize: 12, color: c.secondaryText),
                    ),
                  ],
                ],
              ),
            ),
            if (!bookmark.isAuto && onBookmarkDelete != null)
              IconButton(
                icon: Icon(Icons.delete, color: c.secondaryText, size: 20),
                onPressed: () => onBookmarkDelete!(bookmark),
                tooltip: '删除书签',
              )
            else
              Icon(Icons.chevron_right, color: c.secondaryText),
          ],
        ),
      ),
    );
  }
}

/// 操作按钮描述
class BookAction {
  final IconData icon;
  final String title;
  final VoidCallback onTap;

  const BookAction({
    required this.icon,
    required this.title,
    required this.onTap,
  });
}
