import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/sources/comic_source.dart';
import '../../core/sources/source_cache.dart';
import '../../core/themes/app_colors.dart';
import '../../core/themes/theme_controller.dart';
import '../../core/utils/app_config.dart';
import '../../core/utils/comic_image_filter.dart';
import '../../core/utils/haptics.dart';
import '../../core/utils/reader_scroll_physics.dart';

/// 在线漫画阅读页：按章读取图片并通过 [SourceCache] 磁盘缓存显示。
///
/// 仅用于在线阅读公开章节，不写入本地书架。
class SourceReaderPage extends StatefulWidget {
  final ComicSource source;
  final SourceComicDetail detail;

  /// 可阅读的公开章节（按原顺序）
  final List<SourceChapter> chapters;
  final int initialChapterIndex;

  const SourceReaderPage({
    super.key,
    required this.source,
    required this.detail,
    required this.chapters,
    required this.initialChapterIndex,
  });

  @override
  State<SourceReaderPage> createState() => _SourceReaderPageState();
}

class _SourceReaderPageState extends State<SourceReaderPage> {
  final ThemeController _themeController = ThemeController();
  final ScrollController _scrollController = ScrollController();

  int _chapterIndex = 0;
  bool _loading = true;
  String? _error;
  List<SourceImage> _images = const [];
  int _loadRequestId = 0;

  /// 滚动时仅更新这些通知器，避免 setState 重建 ListView 打断连续滑动
  final ValueNotifier<bool> _barsVisible = ValueNotifier<bool>(true);
  final ValueNotifier<double> _scrollProgress = ValueNotifier<double>(0.0);

  @override
  void initState() {
    super.initState();
    _themeController.addListener(_onThemeChanged);
    if (widget.chapters.isNotEmpty) {
      final initial = widget.initialChapterIndex.clamp(
        0,
        widget.chapters.length - 1,
      );
      _loadChapter(initial, initial: true);
    } else {
      _loading = false;
      _error = '暂无可阅读章节';
    }
  }

  @override
  void dispose() {
    _themeController.removeListener(_onThemeChanged);
    _scrollController.dispose();
    _barsVisible.dispose();
    _scrollProgress.dispose();
    super.dispose();
  }

  void _onThemeChanged() {
    if (mounted) setState(() {});
  }

  SourceChapter? get _currentChapter {
    if (_chapterIndex < 0 || _chapterIndex >= widget.chapters.length) {
      return null;
    }
    return widget.chapters[_chapterIndex];
  }

  String get _chapterId => _currentChapter?.id ?? '';

  String _chapterTitle(SourceChapter? chapter) {
    if (chapter == null) return '';
    final title = chapter.title.trim();
    return title.isEmpty ? '第 ${chapter.index} 话' : title;
  }

  Future<void> _loadChapter(int index, {bool initial = false}) async {
    if (widget.chapters.isEmpty) return;
    if (index < 0 || index >= widget.chapters.length) return;

    final requestId = ++_loadRequestId;
    final chapter = widget.chapters[index];

    void applyStart() {
      _chapterIndex = index;
      _loading = true;
      _error = null;
      _images = const [];
    }

    _barsVisible.value = true;
    _scrollProgress.value = 0;
    if (initial) {
      applyStart();
    } else {
      setState(applyStart);
    }

    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }

    try {
      final images = await widget.source.getChapterImages(chapter.id);
      if (!mounted || requestId != _loadRequestId) return;
      setState(() {
        _images = images;
        _loading = false;
        _error = images.isEmpty ? '该章节没有可显示的图片' : null;
      });
      if (images.isNotEmpty) {
        unawaited(_prefetchFirstPages(chapter.id, images));
      }
    } catch (e) {
      if (!mounted || requestId != _loadRequestId) return;
      setState(() {
        _images = const [];
        _loading = false;
        _error = _errorMessage(e);
      });
    }
  }

  /// 后台预取本章前 3 页到磁盘缓存，失败时忽略（页面显示时会再次尝试）。
  Future<void> _prefetchFirstPages(
    String chapterId,
    List<SourceImage> images,
  ) async {
    final count = images.length < 3 ? images.length : 3;
    for (var i = 0; i < count; i++) {
      if (!mounted) return;
      try {
        await SourceCache.fetchPage(
          widget.source,
          widget.detail.id,
          chapterId,
          i,
          images[i],
        );
      } catch (_) {
        // 预取失败不影响阅读
      }
    }
  }

  void _retryChapter() {
    _loadChapter(_chapterIndex);
  }

  void _toggleBars() {
    if (!mounted) return;
    AppHaptics.selectionClick();
    _barsVisible.value = !_barsVisible.value;
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (notification.metrics.hasContentDimensions) {
      final max = notification.metrics.maxScrollExtent;
      final value = max > 0 ? (notification.metrics.pixels / max) : 0.0;
      final clamped = value.clamp(0.0, 1.0).toDouble();
      if ((clamped - _scrollProgress.value).abs() > 0.006 ||
          clamped == 0 ||
          clamped == 1) {
        _scrollProgress.value = clamped;
      }
    }
    // 跟随主流阅读器（Mihon/Tachiyomi）：手指滚动时自动收起工具栏，点击画面恢复
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null &&
        _barsVisible.value) {
      _barsVisible.value = false;
    }
    return false;
  }

  Future<void> _showChapterSheet() async {
    if (widget.chapters.isEmpty) return;
    final c = _themeController.colors;
    final selected = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        final screenHeight = MediaQuery.of(sheetContext).size.height;
        final bottomInset = MediaQuery.of(sheetContext).padding.bottom;
        final contentHeight = 104.0 + widget.chapters.length * 66.0 + bottomInset;
        final sheetHeight = contentHeight.clamp(240.0, screenHeight * 0.72);
        return SafeArea(
          top: false,
          child: Container(
            height: sheetHeight,
            decoration: BoxDecoration(
              color: c.cardBackground,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(24),
              ),
            ),
            child: Column(
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: c.divider,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 12, 10, 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '章节列表（${widget.chapters.length}）',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: c.primaryText,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              widget.detail.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, color: c.secondaryText),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: '关闭',
                        onPressed: () => Navigator.of(sheetContext).pop(),
                        icon: Icon(Icons.close_rounded, color: c.secondaryText),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: c.divider.withValues(alpha: 0.5)),
                Expanded(
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
                    itemCount: widget.chapters.length,
                    itemBuilder: (context, index) {
                      final ch = widget.chapters[index];
                      final current = index == _chapterIndex;
                      final title = _chapterTitle(ch);
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Material(
                          color: current
                              ? c.accent.withValues(alpha: 0.12)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(12),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: ch.locked
                                ? null
                                : () => Navigator.of(sheetContext).pop(index),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 11,
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    width: 30,
                                    height: 30,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: current
                                          ? c.accent
                                          : c.iconBackground,
                                      borderRadius: BorderRadius.circular(9),
                                    ),
                                    child: Text(
                                      '${index + 1}',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: current
                                            ? c.scaffoldBackground
                                            : c.accent,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: current
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                        color: c.primaryText,
                                      ),
                                    ),
                                  ),
                                  if (ch.locked)
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(Icons.lock_rounded,
                                            size: 14, color: c.secondaryText),
                                        const SizedBox(width: 3),
                                        Text(
                                          '锁定',
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            color: c.secondaryText,
                                          ),
                                        ),
                                      ],
                                    )
                                  else if (current)
                                    Icon(Icons.play_arrow_rounded,
                                        size: 18, color: c.accent),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (selected != null && mounted && selected != _chapterIndex) {
      _loadChapter(selected);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _themeController.colors;
    return Scaffold(
      backgroundColor: c.comicReaderBackground,
      body: Stack(
        children: [
          Positioned.fill(
            child: NotificationListener<ScrollNotification>(
              onNotification: _handleScrollNotification,
              child: _buildContent(c),
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: _buildTopBar(c),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: _buildBottomBar(c),
          ),
        ],
      ),
    );
  }

  Widget _buildContent(AppColorScheme c) {
    if (_loading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: c.accent),
            const SizedBox(height: 12),
            Text(
              '正在加载章节…',
              style: TextStyle(fontSize: 13, color: c.secondaryText),
            ),
          ],
        ),
      );
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.image_not_supported_outlined,
                size: 48,
                color: c.secondaryText,
              ),
              const SizedBox(height: 12),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, color: c.primaryText),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _retryChapter,
                icon: const Icon(Icons.refresh),
                label: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: _toggleBars,
      child: ListView.builder(
        controller: _scrollController,
        physics: defaultReaderPhysics(),
        padding: EdgeInsets.zero,
        cacheExtent: 1200,
        itemCount: _images.length,
        itemBuilder: (context, index) => _buildPageItem(index),
      ),
    );
  }

  Widget _buildPageItem(int index) {
    final image = _images[index];
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final rawHeight = image.width > 0 && image.height > 0
            ? width * image.height / image.width
            : width * 1.45;
        final dpr = MediaQuery.devicePixelRatioOf(context);
        final height = (rawHeight * dpr).ceilToDouble() / dpr;
        return SizedBox(
          width: width,
          height: height,
          child: _OnlinePageImage(
            key: ValueKey(
              '${widget.source.id}|${widget.detail.id}|$_chapterId|$index|${image.url}',
            ),
            source: widget.source,
            comicId: widget.detail.id,
            chapterId: _chapterId,
            index: index,
            image: image,
            width: width,
            height: height,
          ),
        );
      },
    );
  }

  Widget _buildTopBar(AppColorScheme c) {
    final docTitle = widget.detail.title.trim().isEmpty
        ? '在线漫画'
        : widget.detail.title.trim();
    final chapterTitle = _chapterTitle(_currentChapter);
    return ValueListenableBuilder<bool>(
      valueListenable: _barsVisible,
      builder: (context, visible, _) =>
          _topBarFor(c, docTitle, chapterTitle, visible),
    );
  }

  Widget _topBarFor(
    AppColorScheme c,
    String docTitle,
    String chapterTitle,
    bool visible,
  ) {
    return AnimatedSlide(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      offset: visible ? Offset.zero : const Offset(0, -1.1),
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 180),
        opacity: visible ? 1 : 0,
        child: IgnorePointer(
          ignoring: !visible,
          child: Material(
            color: c.comicReaderTopBar.withValues(alpha: 0.96),
            elevation: 0,
            child: SafeArea(
              bottom: false,
              child: Container(
                height: 58,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      color: c.divider.withValues(alpha: 0.35),
                      width: 0.6,
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: '返回',
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: Icon(
                        Icons.arrow_back_rounded,
                        color: c.appBarForeground,
                      ),
                    ),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            docTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                              color: c.appBarForeground,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            chapterTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: c.secondaryText,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: c.iconBackground,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          _loading ? '加载中' : '${_images.length} 页',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: c.secondaryText,
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '章节列表',
                      onPressed: _showChapterSheet,
                      icon: Icon(
                        Icons.format_list_bulleted_rounded,
                        color: c.appBarForeground,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBottomBar(AppColorScheme c) {
    final isFirst = _chapterIndex <= 0;
    final isLast = _chapterIndex >= widget.chapters.length - 1;
    final centerText = _loading
        ? '加载中…'
        : '第 ${_chapterIndex + 1}/${widget.chapters.length} 章 · ${_images.length} 页';
    return ValueListenableBuilder<bool>(
      valueListenable: _barsVisible,
      builder: (context, visible, _) => ValueListenableBuilder<double>(
        valueListenable: _scrollProgress,
        builder: (context, progress, _) =>
            _bottomBarFor(c, isFirst, isLast, centerText, visible, progress),
      ),
    );
  }

  Widget _bottomBarFor(
    AppColorScheme c,
    bool isFirst,
    bool isLast,
    String centerText,
    bool visible,
    double progress,
  ) {
    final percent = (progress * 100).clamp(0, 100).round();
    return AnimatedSlide(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      offset: visible ? Offset.zero : const Offset(0, 1.1),
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 180),
        opacity: visible ? 1 : 0,
        child: IgnorePointer(
          ignoring: !visible,
          child: Material(
            color: c.cardBackground.withValues(alpha: 0.97),
            elevation: 6,
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  LinearProgressIndicator(
                    value: progress.clamp(0.0, 1.0),
                    minHeight: 2.5,
                    backgroundColor: c.iconBackground,
                    color: c.accent,
                  ),
                  SizedBox(
                    height: 56,
                    child: Row(
                      children: [
                        Expanded(
                          child: TextButton.icon(
                            onPressed: isFirst
                                ? null
                                : () {
                                    AppHaptics.selectionClick();
                                    _loadChapter(_chapterIndex - 1);
                                  },
                            icon: const Icon(Icons.chevron_left_rounded, size: 22),
                            label: const Text('上一章'),
                            style: TextButton.styleFrom(
                              foregroundColor: c.accent,
                              disabledForegroundColor: c.divider,
                              textStyle: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                        Flexible(
                          child: TextButton(
                            onPressed: _showChapterSheet,
                            style: TextButton.styleFrom(
                              foregroundColor: c.primaryText,
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Flexible(
                                      child: Text(
                                        centerText,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                          color: c.primaryText,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 2),
                                    Icon(
                                      Icons.expand_less_rounded,
                                      size: 16,
                                      color: c.secondaryText,
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 1),
                                Text(
                                  '阅读进度 $percent%',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: c.secondaryText,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        Expanded(
                          child: TextButton.icon(
                            onPressed: isLast
                                ? null
                                : () {
                                    AppHaptics.selectionClick();
                                    _loadChapter(_chapterIndex + 1);
                                  },
                            iconAlignment: IconAlignment.end,
                            icon: const Icon(Icons.chevron_right_rounded, size: 22),
                            label: const Text('下一章'),
                            style: TextButton.styleFrom(
                              foregroundColor: c.accent,
                              disabledForegroundColor: c.divider,
                              textStyle: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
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

/// 单页在线图片：命中 [SourceCache] 磁盘缓存时直接读取，否则拉取并解密写入缓存。
class _OnlinePageImage extends StatefulWidget {
  final ComicSource source;
  final String comicId;
  final String chapterId;
  final int index;
  final SourceImage image;
  final double width;
  final double height;

  const _OnlinePageImage({
    super.key,
    required this.source,
    required this.comicId,
    required this.chapterId,
    required this.index,
    required this.image,
    required this.width,
    required this.height,
  });

  @override
  State<_OnlinePageImage> createState() => _OnlinePageImageState();
}

class _OnlinePageImageState extends State<_OnlinePageImage> {
  File? _file;
  bool _loading = true;
  bool _failed = false;
  int _requestId = 0;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(covariant _OnlinePageImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source.id != widget.source.id ||
        oldWidget.comicId != widget.comicId ||
        oldWidget.chapterId != widget.chapterId ||
        oldWidget.index != widget.index ||
        oldWidget.image.url != widget.image.url) {
      _loading = true;
      _failed = false;
      _file = null;
      _resolve();
    }
  }

  Future<void> _resolve() async {
    final requestId = ++_requestId;
    final sourceId = widget.source.id;
    final comicId = widget.comicId;
    final chapterId = widget.chapterId;
    final index = widget.index;
    try {
      File? file = await SourceCache.find(
        sourceId,
        comicId,
        chapterId,
        index,
      );
      file ??= await SourceCache.fetchPage(
        widget.source,
        comicId,
        chapterId,
        index,
        widget.image,
      );
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _file = file;
        _loading = false;
        _failed = false;
      });
    } catch (_) {
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _file = null;
        _loading = false;
        _failed = true;
      });
    }
  }

  void _retry() {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _failed = false;
      _file = null;
    });
    _resolve();
  }

  @override
  Widget build(BuildContext context) {
    final c = ThemeController().colors;
    if (_loading) {
      return Container(
        width: widget.width,
        height: widget.height,
        color: c.comicReaderBackground,
        alignment: Alignment.center,
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(
            strokeWidth: 2.5,
            color: c.accent,
            backgroundColor: c.divider,
          ),
        ),
      );
    }
    final file = _file;
    if (_failed || file == null) {
      return Container(
        width: widget.width,
        height: widget.height,
        color: c.comicReaderBackground,
        alignment: Alignment.center,
        child: _buildRetry(c),
      );
    }

    final config = AppConfig();
    final filterQuality = config.comicFilterQuality == 1
        ? FilterQuality.high
        : FilterQuality.medium;
    final colorFilter = ComicImageFilter.build(
      brightness: config.comicBrightness,
      contrast: config.comicContrast,
      saturation: config.comicSaturation,
      grayscale: config.comicGrayscale,
      invert: config.comicInvert,
    );
    final double decodeScale;
    switch (config.comicDecodeQuality) {
      case 1:
        decodeScale = 1.5;
        break;
      case 2:
        decodeScale = 2.0;
        break;
      default:
        decodeScale = 1.0;
    }
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final decodeWidth = (widget.width * dpr * decodeScale).round();
    final imageWidget = Image.file(
      file,
      width: widget.width,
      height: widget.height,
      fit: BoxFit.fill,
      filterQuality: filterQuality,
      gaplessPlayback: true,
      cacheWidth: decodeWidth > 0 ? decodeWidth : null,
      errorBuilder: (context, error, stackTrace) => Container(
        width: widget.width,
        height: widget.height,
        color: c.comicReaderBackground,
        alignment: Alignment.center,
        child: _buildRetry(c),
      ),
    );
    return SizedBox(
      width: widget.width,
      height: widget.height,
      child: colorFilter != null
          ? ColorFiltered(colorFilter: colorFilter, child: imageWidget)
          : imageWidget,
    );
  }

  Widget _buildRetry(AppColorScheme c) {
    return TextButton.icon(
      onPressed: _retry,
      icon: Icon(
        Icons.broken_image_outlined,
        size: 24,
        color: c.secondaryText,
      ),
      label: Text(
        '加载失败，点击重试',
        style: TextStyle(fontSize: 13, color: c.secondaryText),
      ),
    );
  }
}
