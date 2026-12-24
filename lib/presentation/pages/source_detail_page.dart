import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/sources/comic_source.dart';
import '../../core/sources/source_downloader.dart';
import '../../core/themes/app_colors.dart';
import '../../core/themes/theme_controller.dart';
import 'comic_detail_page.dart';
import 'source_reader_page.dart';

/// 在线源封面加载组件：通过 [ComicSource.fetchImageBytes] 获取（并解密）图片，
/// 避免直接 `Image.network` 无法渲染 AES 加密封面。
class SourceCoverImage extends StatefulWidget {
  final ComicSource source;
  final String url;
  final BoxFit fit;
  final double? width;
  final double? height;

  const SourceCoverImage({
    super.key,
    required this.source,
    required this.url,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
  });

  @override
  State<SourceCoverImage> createState() => _SourceCoverImageState();
}

class _SourceCoverImageState extends State<SourceCoverImage> {
  static final Map<String, Uint8List> _cache = {};

  Uint8List? _bytes;
  bool _failed = false;
  int _requestId = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant SourceCoverImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url ||
        oldWidget.source.id != widget.source.id) {
      _bytes = null;
      _failed = false;
      _load();
    }
  }

  Future<void> _load() async {
    final url = widget.url.trim();
    final requestId = ++_requestId;
    if (url.isEmpty) {
      if (mounted) {
        setState(() {
          _failed = true;
        });
      }
      return;
    }

    final cacheKey = '${widget.source.id}:$url';
    final cached = _cache[cacheKey];
    if (cached != null) {
      if (mounted) {
        setState(() {
          _bytes = cached;
          _failed = false;
        });
      }
      return;
    }

    try {
      final bytes = await widget.source.fetchImageBytes(url);
      if (_cache.length > 80) _cache.clear();
      _cache[cacheKey] = bytes;
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _bytes = bytes;
        _failed = false;
      });
    } catch (_) {
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = ThemeController().colors;
    final bytes = _bytes;
    if (bytes != null) {
      return Image.memory(
        bytes,
        fit: widget.fit,
        width: widget.width,
        height: widget.height,
        gaplessPlayback: true,
        errorBuilder: (context, error, stackTrace) =>
            _buildPlaceholder(c, true),
      );
    }
    if (_failed) {
      return _buildPlaceholder(c, true);
    }
    return Container(
      width: widget.width,
      height: widget.height,
      color: c.iconBackground,
      child: Center(
        child: SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(strokeWidth: 2, color: c.accent),
        ),
      ),
    );
  }

  Widget _buildPlaceholder(AppColorScheme c, bool broken) {
    return Container(
      width: widget.width,
      height: widget.height,
      color: c.iconBackground,
      child: Center(
        child: Icon(
          broken ? Icons.image_outlined : Icons.image,
          size: 28,
          color: c.secondaryText,
        ),
      ),
    );
  }
}

/// 在线源漫画详情页：展示元数据、章节列表，并支持下载公开章节到书架。
class SourceDetailPage extends StatefulWidget {
  final ComicSource source;
  final String comicId;
  final SourceComicSummary? summary;

  const SourceDetailPage({
    super.key,
    required this.source,
    required this.comicId,
    this.summary,
  });

  @override
  State<SourceDetailPage> createState() => _SourceDetailPageState();
}

class _SourceDetailPageState extends State<SourceDetailPage> {
  final ThemeController _themeController = ThemeController();
  final ValueNotifier<String> _progressMessage = ValueNotifier('正在准备下载…');
  final ValueNotifier<String> _progressCounts = ValueNotifier('0 / 0 章');
  final ValueNotifier<double> _progressValue = ValueNotifier(0.0);

  SourceComicDetail? _detail;
  bool _loading = true;
  String? _error;
  bool _downloading = false;

  /// 已勾选的公开章节 id（仅未锁定章节可勾选）
  final Set<String> _selectedChapterIds = {};

  @override
  void initState() {
    super.initState();
    _themeController.addListener(_onThemeChanged);
    _loadDetail();
  }

  @override
  void dispose() {
    _themeController.removeListener(_onThemeChanged);
    _progressMessage.dispose();
    _progressCounts.dispose();
    _progressValue.dispose();
    super.dispose();
  }

  void _onThemeChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadDetail() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final detail = await widget.source.getDetail(widget.comicId);
      if (!mounted) return;
      setState(() {
        _detail = detail;
        _selectedChapterIds.clear();
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = _errorMessage(e);
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _themeController.colors;
    final detail = _detail;
    final title = (detail != null && detail.title.trim().isNotEmpty)
        ? detail.title.trim()
        : (widget.summary?.title.trim().isNotEmpty == true
              ? widget.summary!.title.trim()
              : '漫画详情');

    return Scaffold(
      backgroundColor: c.scaffoldBackground,
      appBar: AppBar(
        title: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: c.appBarForeground),
        ),
        backgroundColor: c.appBarBackground,
        foregroundColor: c.appBarForeground,
        elevation: 0,
      ),
      body: Container(
        color: c.scaffoldBackground,
        child: _buildBody(c, detail),
      ),
      bottomNavigationBar:
          detail != null &&
              !_loading &&
              _error == null &&
              _selectedChapterIds.isNotEmpty
          ? _buildSelectionBar(c, detail)
          : null,
    );
  }

  Widget _buildBody(AppColorScheme c, SourceComicDetail? detail) {
    if (_loading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: c.accent),
            const SizedBox(height: 12),
            Text('正在加载详情…', style: TextStyle(color: c.secondaryText)),
          ],
        ),
      );
    }
    if (_error != null) {
      return _buildError(c, _error!);
    }
    if (detail == null) {
      return _buildError(c, '暂无详情数据');
    }
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: detail.chapters.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return _buildHeader(c, detail);
        }
        return _buildChapterRow(c, detail.chapters[index - 1]);
      },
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
              '加载失败',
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
              onPressed: _loadDetail,
              icon: const Icon(Icons.refresh),
              label: const Text('重试'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(AppColorScheme c, SourceComicDetail detail) {
    final unlocked = detail.chapters.where((ch) => !ch.locked).length;
    final locked = detail.chapters.length - unlocked;
    final description = detail.description.trim();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  width: 108,
                  height: 152,
                  child: SourceCoverImage(
                    source: widget.source,
                    url: detail.coverUrl,
                    fit: BoxFit.cover,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      detail.title.trim().isEmpty
                          ? '未命名漫画'
                          : detail.title.trim(),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 19,
                        height: 1.25,
                        fontWeight: FontWeight.bold,
                        color: c.primaryText,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '作者：${detail.author.trim().isEmpty ? '未知' : detail.author.trim()}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, color: c.secondaryText),
                    ),
                    if (detail.tags.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: detail.tags.take(12).map((tag) {
                          return Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: c.accent.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: c.accent.withValues(alpha: 0.3),
                              ),
                            ),
                            child: Text(
                              tag,
                              style: TextStyle(fontSize: 11, color: c.accent),
                            ),
                          );
                        }).toList(),
                      ),
                    ],
                    const SizedBox(height: 10),
                    Text(
                      '公开章节 $unlocked · 锁定 $locked',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: c.primaryText,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (description.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text(
              description,
              style: TextStyle(
                fontSize: 13,
                height: 1.5,
                color: c.secondaryText,
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
          child: Text(
            '点击章节可在线阅读；勾选章节可批量下载。',
            style: TextStyle(fontSize: 12.5, height: 1.4, color: c.secondaryText),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _downloading || unlocked == 0
                  ? null
                  : () => _startDownload(detail),
              icon: _downloading
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.download_rounded),
              label: Text(
                _downloading ? '正在下载…' : '下载全本（$unlocked 章）',
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
        ),
        if (unlocked == 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              '该漫画暂无可下载的公开章节（VIP/付费章节不会下载）',
              style: TextStyle(fontSize: 12, color: c.secondaryText),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: Text(
            '只读取公开页面/公开章节，不下载 VIP/付费章节，仅供个人学习与交流，请支持正版。',
            style: TextStyle(fontSize: 12, height: 1.4, color: c.secondaryText),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.list_alt, size: 18, color: c.iconColor),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '章节列表（${detail.chapters.length}）',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: c.primaryText,
                      ),
                    ),
                  ),
                ],
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Text(
                    '已选 ${_selectedChapterIds.length}/$unlocked',
                    style: TextStyle(fontSize: 12, color: c.secondaryText),
                  ),
                  TextButton(
                    onPressed: _downloading || unlocked == 0
                        ? null
                        : () => _selectAllChapters(detail),
                    style: TextButton.styleFrom(
                      foregroundColor: c.accent,
                      disabledForegroundColor: c.divider,
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 32),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text('全选'),
                  ),
                  TextButton(
                    onPressed: _downloading || _selectedChapterIds.isEmpty
                        ? null
                        : _clearSelection,
                    style: TextButton.styleFrom(
                      foregroundColor: c.accent,
                      disabledForegroundColor: c.divider,
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 32),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text('清空'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildChapterRow(AppColorScheme c, SourceChapter ch) {
    final title = ch.title.trim().isEmpty ? '第 ${ch.index} 话' : ch.title.trim();
    if (ch.locked) {
      return _buildLockedChapterRow(c, ch, title);
    }
    final selected = _selectedChapterIds.contains(ch.id);
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      decoration: BoxDecoration(
        color: c.cardBackground,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: selected
              ? c.accent.withValues(alpha: 0.55)
              : c.divider.withValues(alpha: 0.6),
        ),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: _downloading ? null : () => _openReader(ch),
          onLongPress: _downloading ? null : () => _toggleChapter(ch),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 6, 10, 6),
            child: Row(
              children: [
                SizedBox(
                  width: 40,
                  height: 40,
                  child: Checkbox(
                    value: selected,
                    onChanged: _downloading
                        ? null
                        : (_) => _toggleChapter(ch),
                    activeColor: c.accent,
                    checkColor: c.scaffoldBackground,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.compact,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Container(
                  width: 30,
                  height: 30,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: c.iconBackground,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    '${ch.index}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: c.accent,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                          color: c.primaryText,
                        ),
                      ),
                      if (ch.imageCount > 0)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            '${ch.imageCount} 张图片',
                            style: TextStyle(
                              fontSize: 11,
                              color: c.secondaryText,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: c.secondaryText,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLockedChapterRow(
    AppColorScheme c,
    SourceChapter ch,
    String title,
  ) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: c.cardBackground.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.divider.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          Container(
            width: 30,
            height: 30,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: c.iconBackground,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              '${ch.index}',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: c.secondaryText,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: c.secondaryText,
                  ),
                ),
                if (ch.imageCount > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      '${ch.imageCount} 张图片',
                      style: TextStyle(fontSize: 11, color: c.secondaryText),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Icon(Icons.lock, size: 15, color: c.secondaryText),
          const SizedBox(width: 4),
          Text(
            'VIP/付费',
            style: TextStyle(fontSize: 12, color: c.secondaryText),
          ),
        ],
      ),
    );
  }

  void _toggleChapter(SourceChapter ch) {
    if (_downloading || ch.locked) return;
    setState(() {
      if (!_selectedChapterIds.remove(ch.id)) {
        _selectedChapterIds.add(ch.id);
      }
    });
  }

  void _selectAllChapters(SourceComicDetail detail) {
    if (_downloading) return;
    setState(() {
      _selectedChapterIds
        ..clear()
        ..addAll(
          detail.chapters.where((ch) => !ch.locked).map((ch) => ch.id),
        );
    });
  }

  void _clearSelection() {
    if (_downloading || _selectedChapterIds.isEmpty) return;
    setState(() {
      _selectedChapterIds.clear();
    });
  }

  void _openReader(SourceChapter chapter) {
    if (_downloading || chapter.locked) return;
    final detail = _detail;
    if (detail == null) return;
    final unlocked = detail.chapters.where((ch) => !ch.locked).toList();
    final index = unlocked.indexWhere((ch) => ch.id == chapter.id);
    if (index < 0) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SourceReaderPage(
          source: widget.source,
          detail: detail,
          chapters: unlocked,
          initialChapterIndex: index,
        ),
      ),
    );
  }

  SourceComicDetail _detailWithSelectedChapters(SourceComicDetail detail) {
    return SourceComicDetail(
      id: detail.id,
      title: detail.title,
      author: detail.author,
      coverUrl: detail.coverUrl,
      description: detail.description,
      tags: detail.tags,
      chapters: detail.chapters
          .where((ch) => ch.locked || _selectedChapterIds.contains(ch.id))
          .toList(),
    );
  }

  Widget _buildSelectionBar(AppColorScheme c, SourceComicDetail detail) {
    final selectedCount = detail.chapters
        .where((ch) => !ch.locked && _selectedChapterIds.contains(ch.id))
        .length;
    final hasSelection = selectedCount > 0;
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        decoration: BoxDecoration(
          color: c.cardBackground,
          border: Border(top: BorderSide(color: c.divider, width: 1)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                '已选 $selectedCount 章',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: c.primaryText,
                ),
              ),
            ),
            TextButton(
              onPressed: _downloading || !hasSelection
                  ? null
                  : _clearSelection,
              child: const Text('清空'),
            ),
            const SizedBox(width: 4),
            FilledButton.icon(
              onPressed: _downloading || !hasSelection
                  ? null
                  : () => _startDownload(_detailWithSelectedChapters(detail)),
              icon: _downloading
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.download_rounded, size: 18),
              label: const Text('下载所选'),
              style: FilledButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _startDownload(SourceComicDetail targetDetail) async {
    if (_downloading) return;

    final totalUnlocked = targetDetail.chapters
        .where((ch) => !ch.locked)
        .length;
    if (totalUnlocked == 0) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('没有可下载的公开章节')));
      return;
    }

    FocusScope.of(context).unfocus();
    setState(() {
      _downloading = true;
    });
    _progressMessage.value = '正在准备下载…';
    _progressCounts.value = '0 / $totalUnlocked 章';
    _progressValue.value = 0.0;

    final dialogColors = _themeController.colors;
    final rootNavigator = Navigator.of(context, rootNavigator: true);
    var dialogClosed = false;

    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) {
          return PopScope(
            canPop: false,
            child: AlertDialog(
              backgroundColor: dialogColors.cardBackground,
              title: Text(
                '下载公开章节',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  color: dialogColors.primaryText,
                ),
              ),
              content: SizedBox(
                width: 280,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ValueListenableBuilder<double>(
                      valueListenable: _progressValue,
                      builder: (context, value, _) {
                        return ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: value.clamp(0.0, 1.0).toDouble(),
                            minHeight: 6,
                            backgroundColor: dialogColors.iconBackground,
                            color: dialogColors.accent,
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 14),
                    ValueListenableBuilder<String>(
                      valueListenable: _progressCounts,
                      builder: (context, counts, _) {
                        return Text(
                          counts,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: dialogColors.primaryText,
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 6),
                    ValueListenableBuilder<String>(
                      valueListenable: _progressMessage,
                      builder: (context, message, _) {
                        return Text(
                          message,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            color: dialogColors.secondaryText,
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 10),
                    Text(
                      '仅下载公开章节，请保持应用在前台直到完成。',
                      style: TextStyle(
                        fontSize: 11,
                        color: dialogColors.secondaryText,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );

    void closeDialog() {
      if (dialogClosed) return;
      dialogClosed = true;
      if (mounted) {
        try {
          rootNavigator.pop();
        } catch (_) {}
      }
    }

    try {
      final result = await SourceDownloadService.downloadToLibrary(
        widget.source,
        targetDetail,
        onProgress: (done, total, message) {
          _progressMessage.value = message;
          _progressCounts.value = '$done / $total 章';
          _progressValue.value = total > 0
              ? (done / total).clamp(0.0, 1.0).toDouble()
              : 0.0;
        },
      );
      closeDialog();
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _selectedChapterIds.clear();
      });
      final errorPart = result.errors.isNotEmpty
          ? '，失败 ${result.errors.length} 项'
          : '';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '已下载到书架：《${result.comic.name}》'
            '（${result.downloadedChapters} 章，跳过锁定 ${result.skippedLockedChapters} 章$errorPart）',
          ),
        ),
      );
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => ComicDetailPage(comic: result.comic)),
      );
    } catch (e) {
      closeDialog();
      if (!mounted) return;
      setState(() {
        _downloading = false;
      });
      final message = _errorMessage(e);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('下载失败：$message')));
    }
  }

  static String _errorMessage(Object error) {
    final text = error.toString();
    if (text.startsWith('Exception: ')) {
      return text.substring('Exception: '.length);
    }
    return text;
  }
}
