import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/sources/comic_source.dart';
import '../../core/sources/source_cache.dart';
import '../../core/themes/app_colors.dart';
import '../../core/themes/theme_controller.dart';
import '../../core/utils/app_config.dart';
import '../../core/utils/comic_image_filter.dart';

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
  bool _showBars = true;
  int _loadRequestId = 0;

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
      _showBars = true;
    }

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
    setState(() {
      _showBars = !_showBars;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = _themeController.colors;
    return Scaffold(
      backgroundColor: c.comicReaderBackground,
      body: Stack(
        children: [
          Positioned.fill(child: _buildContent(c)),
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
    return AnimatedSlide(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      offset: _showBars ? Offset.zero : const Offset(0, -1.1),
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 180),
        opacity: _showBars ? 1 : 0,
        child: IgnorePointer(
          ignoring: !_showBars,
          child: Material(
            color: c.comicReaderTopBar,
            elevation: 2,
            child: SafeArea(
              bottom: false,
              child: SizedBox(
                height: kToolbarHeight,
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
                              fontWeight: FontWeight.w600,
                              color: c.appBarForeground,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            chapterTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: c.secondaryText,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(right: 14),
                      child: Text(
                        _loading ? '加载中…' : '${_images.length} 页',
                        style: TextStyle(fontSize: 12, color: c.secondaryText),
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
    return AnimatedSlide(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      offset: _showBars ? Offset.zero : const Offset(0, 1.1),
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 180),
        opacity: _showBars ? 1 : 0,
        child: IgnorePointer(
          ignoring: !_showBars,
          child: Material(
            color: c.cardBackground,
            elevation: 2,
            child: SafeArea(
              top: false,
              child: Container(
                height: 52,
                decoration: BoxDecoration(
                  border: Border(
                    top: BorderSide(color: c.divider, width: 1),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: TextButton.icon(
                        onPressed: isFirst
                            ? null
                            : () => _loadChapter(_chapterIndex - 1),
                        icon: const Icon(Icons.chevron_left_rounded),
                        label: const Text('上一章'),
                        style: TextButton.styleFrom(
                          foregroundColor: c.accent,
                          disabledForegroundColor: c.divider,
                        ),
                      ),
                    ),
                    Flexible(
                      child: Text(
                        centerText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: c.secondaryText,
                        ),
                      ),
                    ),
                    Expanded(
                      child: TextButton.icon(
                        onPressed: isLast
                            ? null
                            : () => _loadChapter(_chapterIndex + 1),
                        icon: const Icon(Icons.chevron_right_rounded),
                        label: const Text('下一章'),
                        style: TextButton.styleFrom(
                          foregroundColor: c.accent,
                          disabledForegroundColor: c.divider,
                        ),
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
