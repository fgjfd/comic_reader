import 'package:flutter/material.dart';

import '../../core/sources/comic_source.dart';
import '../../core/sources/manwa_source.dart';
import '../../core/themes/app_colors.dart';
import '../../core/themes/theme_controller.dart';
import '../widgets/pressable.dart';
import 'source_detail_page.dart';

/// 在线漫画源搜索页（当前接入漫蛙1）
class SourceSearchPage extends StatefulWidget {
  /// 可选源实例（默认漫蛙1）
  final ComicSource? source;

  const SourceSearchPage({super.key, this.source});

  @override
  State<SourceSearchPage> createState() => _SourceSearchPageState();
}

class _SourceSearchPageState extends State<SourceSearchPage> {
  late final ComicSource _source = widget.source ?? ManwaSource.instance;
  final ThemeController _themeController = ThemeController();
  final TextEditingController _keywordController = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  bool _searched = false;
  bool _loading = false;
  String? _error;
  String _lastKeyword = '';
  List<SourceComicSummary> _results = const [];

  @override
  void initState() {
    super.initState();
    _themeController.addListener(_onThemeChanged);
  }

  @override
  void dispose() {
    _themeController.removeListener(_onThemeChanged);
    _keywordController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onThemeChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _search([String? rawKeyword]) async {
    if (_loading) return;
    final keyword = (rawKeyword ?? _keywordController.text).trim();
    if (keyword.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请输入搜索关键词')));
      return;
    }
    _focusNode.unfocus();
    setState(() {
      _searched = true;
      _loading = true;
      _error = null;
      _lastKeyword = keyword;
    });

    try {
      final results = await _source.search(keyword);
      if (!mounted) return;
      setState(() {
        _results = results;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      final message = _errorMessage(e);
      setState(() {
        _loading = false;
        _error = message;
        _results = const [];
      });
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('搜索失败：$message')));
    }
  }

  void _openDetail(SourceComicSummary summary) {
    _focusNode.unfocus();
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SourceDetailPage(
          source: _source,
          comicId: summary.id,
          summary: summary,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = _themeController.colors;
    return Scaffold(
      backgroundColor: c.scaffoldBackground,
      appBar: AppBar(
        title: Text('在线漫画源 · 漫蛙1', style: TextStyle(color: c.appBarForeground)),
        backgroundColor: c.appBarBackground,
        foregroundColor: c.appBarForeground,
        elevation: 0,
      ),
      body: Container(
        color: c.scaffoldBackground,
        child: Column(
          children: [
            _buildSearchBar(c),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Text(
                '只读取公开页面/公开章节，不下载 VIP/付费章节，仅供个人学习与交流，请支持正版。',
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.4,
                  color: c.secondaryText,
                ),
              ),
            ),
            Expanded(child: _buildContent(c)),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchBar(AppColorScheme c) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Container(
        decoration: BoxDecoration(
          color: c.cardBackground,
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: c.divider, width: 1),
        ),
        child: TextField(
          controller: _keywordController,
          focusNode: _focusNode,
          textInputAction: TextInputAction.search,
          onSubmitted: _search,
          style: TextStyle(fontSize: 15, color: c.primaryText),
          decoration: InputDecoration(
            hintText: '搜索漫画（公开章节）',
            hintStyle: TextStyle(fontSize: 14, color: c.secondaryText),
            border: InputBorder.none,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 8,
              vertical: 14,
            ),
            prefixIcon: Icon(Icons.search, color: c.iconColor),
            suffixIcon: _loading
                ? Padding(
                    padding: const EdgeInsets.all(14),
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: c.accent,
                      ),
                    ),
                  )
                : IconButton(
                    tooltip: '搜索',
                    icon: Icon(Icons.arrow_forward_rounded, color: c.accent),
                    onPressed: _search,
                  ),
          ),
        ),
      ),
    );
  }

  Widget _buildContent(AppColorScheme c) {
    if (!_searched) {
      return _buildInitial(c);
    }
    if (_loading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: c.accent),
            const SizedBox(height: 12),
            Text('正在搜索…', style: TextStyle(color: c.secondaryText)),
          ],
        ),
      );
    }
    if (_error != null) {
      return _buildError(c, _error!);
    }
    if (_results.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.search_off_outlined, size: 48, color: c.secondaryText),
              const SizedBox(height: 12),
              Text(
                '未找到相关漫画',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: c.primaryText,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '换个关键词试试吧',
                style: TextStyle(fontSize: 13, color: c.secondaryText),
              ),
            ],
          ),
        ),
      );
    }
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 120,
        mainAxisSpacing: 14,
        crossAxisSpacing: 10,
        childAspectRatio: 0.56,
      ),
      itemCount: _results.length,
      itemBuilder: (context, index) => _buildCard(c, _results[index]),
    );
  }

  Widget _buildInitial(AppColorScheme c) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: c.iconBackground,
                borderRadius: BorderRadius.circular(36),
              ),
              child: Icon(Icons.travel_explore, size: 34, color: c.accent),
            ),
            const SizedBox(height: 16),
            Text(
              '搜索在线漫画',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: c.primaryText,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              '搜索后选择漫画下载公开章节；\nVIP/付费章节不会下载；\n仅供个人学习，请支持正版。',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                height: 1.6,
                color: c.secondaryText,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildError(AppColorScheme c, String message) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off_outlined, size: 48, color: c.secondaryText),
            const SizedBox(height: 12),
            Text(
              '搜索失败',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: c.primaryText,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: c.secondaryText),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _lastKeyword.isEmpty
                  ? null
                  : () => _search(_lastKeyword),
              icon: const Icon(Icons.refresh),
              label: const Text('重试'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCard(AppColorScheme c, SourceComicSummary item) {
    final title = item.title.trim().isEmpty ? '未命名漫画' : item.title.trim();
    final author = item.author.trim().isEmpty ? '作者未知' : item.author.trim();
    return Pressable(
      pressedScale: 0.97,
      onTap: () => _openDetail(item),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Container(
                width: double.infinity,
                color: c.iconBackground,
                child: SourceCoverImage(
                  source: _source,
                  url: item.coverUrl,
                  fit: BoxFit.cover,
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.25,
              fontWeight: FontWeight.w500,
              color: c.primaryText,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            author,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: c.secondaryText),
          ),
        ],
      ),
    );
  }

  static String _errorMessage(Object error) {
    final text = error.toString();
    if (text.startsWith('Exception: ')) {
      return text.substring('Exception: '.length);
    }
    return text;
  }
}
