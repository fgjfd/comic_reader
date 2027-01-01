import 'dart:io';
import 'dart:math';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:photo_view/photo_view.dart';
import 'package:photo_view/photo_view_gallery.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';
import '../../core/utils/reader_scroll_physics.dart';
import '../../core/utils/comic_manager.dart';
import '../../core/utils/app_config.dart';
import '../../core/utils/comic_image_filter.dart';
import '../../core/utils/image_dimension_reader.dart';
import '../../core/utils/bookmark_manager.dart';
import '../../core/utils/bookmark_position.dart';
import '../../core/themes/theme_controller.dart';
import '../../core/models/comic_model.dart';
import '../../core/utils/haptics.dart';

class ComicViewPage extends StatefulWidget {
  final String? comicName;
  final int? chapterNumber;
  final int? totalChapters;
  final Comic? comic;
  final int initialChapterIndex;
  final int initialImagePosition;

  /// 图片内归一化位置（0.0 顶部 ~ 1.0 底部），用于书签/进度精准恢复。
  final double initialImageOffset;

  const ComicViewPage({
    super.key,
    this.comicName,
    this.chapterNumber,
    this.totalChapters,
    this.comic,
    this.initialChapterIndex = 0,
    this.initialImagePosition = 0,
    this.initialImageOffset = 0.0,
  });

  @override
  State<ComicViewPage> createState() => _ComicViewPageState();
}

class _ComicViewPageState extends State<ComicViewPage> {
  final ItemScrollController _itemScrollController = ItemScrollController();
  final ItemPositionsListener _itemPositionsListener =
      ItemPositionsListener.create();
  final ComicManager _comicManager = ComicManager();
  final BookmarkManager _bookmarkManager = BookmarkManager();
  final ThemeController _themeController = ThemeController();

  bool _showAppBar = true;
  int _currentChapterIndex = 0;
  int _currentImagePosition = 0;
  double _currentImageOffset = 0.0;
  final ScrollOffsetController _scrollOffsetController = ScrollOffsetController();
  double _listViewportExtent = 0.0;
  bool _isFirstBuild = true;
  final Map<String, Size> _imageSizes = {};

  final List<ComicImage> _allImages = [];
  final List<int> _chapterStartIndices = [];
  final Set<int> _precachedPagedIndices = {};
  late final PageController _pageController;

  @override
  void initState() {
    super.initState();
    _initializeData();
    _itemPositionsListener.itemPositions.addListener(_onPositionChanged);
    _themeController.addListener(_onThemeChanged);
  }

  void _onThemeChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_isFirstBuild) {
      _scrollToInitialPosition();
      _isFirstBuild = false;
    }
  }

  void _initializeData() {
    _currentChapterIndex = widget.initialChapterIndex;
    _currentImagePosition = widget.initialImagePosition;
    _currentImageOffset = widget.initialImageOffset.clamp(0.0, 1.0).toDouble();
    _initImageList();
    final int initialGlobal = (_getGlobalImageIndex(
      widget.initialChapterIndex,
      widget.initialImagePosition,
    )).clamp(0, max(0, _allImages.length - 1));
    _pageController = PageController(initialPage: initialGlobal);
    _correctPlaceholderDimensions();
  }

  void _initImageList() {
    if (widget.comic == null) return;

    _allImages.clear();
    _chapterStartIndices.clear();

    for (int i = 0; i < widget.comic!.chapters.length; i++) {
      _chapterStartIndices.add(_allImages.length);
      _allImages.addAll(widget.comic!.chapters[i].images);
    }
  }

  /// 尺寸为 1920x1080 的图片是渐进式导入时写入的占位值，
  /// 这里只读文件头快速解析真实尺寸并纠正，避免列表项高度与图片实际比例不符。
  /// 已存真实尺寸的图片不做任何 I/O。
  void _correctPlaceholderDimensions() {
    final targets = _allImages
        .where((img) => img.originalWidth == 1920 && img.originalHeight == 1080)
        .map((img) => img.path)
        .toList();
    if (targets.isEmpty) return;

    () async {
      const concurrency = 8; // 限制并发，避免同时打开过多文件
      for (int i = 0; i < targets.length; i += concurrency) {
        final batch = targets.sublist(i, min(i + concurrency, targets.length));
        final sizes = await Future.wait(batch.map(ImageDimensionReader.read));
        if (!mounted) return;
        var changed = false;
        for (var j = 0; j < batch.length; j++) {
          final size = sizes[j];
          if (size != null && _imageSizes[batch[j]] != size) {
            _imageSizes[batch[j]] = size;
            changed = true;
          }
        }
        // 每批最多触发一次 setState，合并 rebuild
        if (changed) setState(() {});
      }
    }();
  }

  void _scrollToInitialPosition() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final int rawIndex = _getGlobalImageIndex(
        widget.initialChapterIndex,
        widget.initialImagePosition,
      );
      final int globalIndex = _allImages.isEmpty
          ? 0
          : rawIndex.clamp(0, _allImages.length - 1);
      _jumpToGlobalImage(
        globalIndex,
        imageOffset: widget.initialImageOffset,
      );
      _schedulePagedPrecache(globalIndex);
    });
  }

  int _pagedDecodeWidth(BuildContext context) {
    // 翻页模式需要放大查看，至少保持 2x 解码；选择超清时提升到 2x/2.0x
    final decodeScale = max(2.0, _comicDecodeScale());
    return (MediaQuery.sizeOf(context).width *
            MediaQuery.devicePixelRatioOf(context) *
            decodeScale)
        .round();
  }

  ImageProvider _pagedImageProvider(ComicImage image, int decodeWidth) {
    return ResizeImage.resizeIfNeeded(
      decodeWidth,
      null,
      FileImage(File(image.path)),
    );
  }

  /// 预加载当前页前后相邻图片，避免第一次滑动时还停在 loading。
  void _schedulePagedPrecache(int index) {
    if (AppConfig().comicReadingMode == 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final decodeWidth = _pagedDecodeWidth(context);
      for (final target in [index - 1, index + 1]) {
        if (target < 0 || target >= _allImages.length) continue;
        if (!_precachedPagedIndices.add(target)) continue;
        final file = File(_allImages[target].path);
        if (!file.existsSync()) continue;
        final provider = _pagedImageProvider(_allImages[target], decodeWidth);
        unawaited(
          precacheImage(provider, context, onError: (_, _) {})
              .catchError((_) {}),
        );
      }
    });
  }

  int _getGlobalImageIndex(int chapterIndex, int imagePosition) {
    if (chapterIndex >= _chapterStartIndices.length) return 0;
    return _chapterStartIndices[chapterIndex] + imagePosition;
  }

  int _getChapterIndexFromGlobal(int globalIndex) {
    for (int i = _chapterStartIndices.length - 1; i >= 0; i--) {
      if (globalIndex >= _chapterStartIndices[i]) {
        return i;
      }
    }
    return 0;
  }

  int _getImagePositionFromGlobal(int globalIndex, int chapterIndex) {
    if (chapterIndex >= _chapterStartIndices.length) return 0;
    return globalIndex - _chapterStartIndices[chapterIndex];
  }

  /// 竖向模式精确定位：先对齐图片顶部，再按图片内偏移滚动。
  ///
  /// 书签保存的是图片内归一化位置，回忆度到不同屏幕高度也能落在同一位置。
  Future<void> _jumpToVerticalImagePosition(
    int index,
    double imageOffset,
  ) async {
    if (!mounted || index < 0 || index >= _allImages.length) return;
    final offset = imageOffset.clamp(0.0, 1.0).toDouble();
    _itemScrollController.jumpTo(index: index, alignment: 0);
    // 旧书签没有图片内位置（offset=0），保持跳转到图片顶部
    if (offset <= 1e-6) return;
    if (_listViewportExtent <= 0) return;
    ItemPosition? target;
    for (var attempt = 0; attempt < 3 && target == null; attempt++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      for (final item in _itemPositionsListener.itemPositions.value) {
        if (item.index == index) {
          target = item;
          break;
        }
      }
    }
    if (target == null) return;
    final desiredLeading = bookmarkRestoreLeading(
      offset: offset,
      itemLeadingEdge: target.itemLeadingEdge,
      itemTrailingEdge: target.itemTrailingEdge,
    );
    if (desiredLeading >= 0.0) {
      _itemScrollController.jumpTo(
        index: index,
        alignment: desiredLeading.clamp(0.0, 1.0),
      );
      return;
    }
    final delta = bookmarkRestoreDelta(
      offset: offset,
      itemLeadingEdge: target.itemLeadingEdge,
      itemTrailingEdge: target.itemTrailingEdge,
      viewportDimension: _listViewportExtent,
    );
    if (delta.abs() <= 0.5) return;
    await _scrollOffsetController.animateScroll(
      offset: delta,
      duration: const Duration(milliseconds: 1),
      curve: Curves.linear,
    );
  }

  /// 跳转到全局图片索引：竖向模式滚动列表，横向分页模式翻页
  void _jumpToGlobalImage(int index, {double imageOffset = 0.0}) {
    if (!mounted || index < 0 || index >= _allImages.length) return;
    if (AppConfig().comicReadingMode == 0) {
      unawaited(_jumpToVerticalImagePosition(index, imageOffset));
      return;
    }
    if (!_pageController.hasClients) return;
    final int current =
        _pageController.page?.round() ?? _pageController.initialPage;
    if (current == index) {
      _applyPagedIndex(index, scheduleBookmark: true);
      return;
    }
    if ((current - index).abs() > 1) {
      _pageController.jumpToPage(index);
      _applyPagedIndex(index);
    } else {
      _pageController.animateToPage(
        index,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
      );
    }
  }

  /// 横向分页模式页码变化时同步章节/图片位置与阅读进度
  void _applyPagedIndex(int index, {bool scheduleBookmark = false}) {
    if (!mounted || index < 0 || index >= _allImages.length) return;
    final int newChapterIndex = _getChapterIndexFromGlobal(index);
    final int newImagePosition = _getImagePositionFromGlobal(
      index,
      newChapterIndex,
    );
    if (newChapterIndex != _currentChapterIndex ||
        newImagePosition != _currentImagePosition) {
      if (newChapterIndex != _currentChapterIndex) {
        AppHaptics.selectionClick();
      }
      setState(() {
        _currentChapterIndex = newChapterIndex;
        _currentImagePosition = newImagePosition;
        _currentImageOffset = 0.0;
      });
      _scheduleAutoBookmark();
    } else if (scheduleBookmark) {
      _scheduleAutoBookmark();
    }
  }

  void _onPagedPageChanged(int index) {
    _applyPagedIndex(index);
    _schedulePagedPrecache(index);
  }

  void _onPositionChanged() {
    final positions = _itemPositionsListener.itemPositions.value;
    if (positions.isEmpty) return;
    // 取视口中心点所在的 item（正在看的图）：比 first 更稳健，
    // 避免首项部分滚出视口时 first 长时间不变导致进度不更新
    ItemPosition? centerItem;
    for (final p in positions) {
      final center = (p.itemLeadingEdge + p.itemTrailingEdge) / 2;
      if (center >= 0 && center <= 1) {
        if (centerItem == null ||
            center <
                (centerItem.itemLeadingEdge + centerItem.itemTrailingEdge) /
                    2) {
          centerItem = p;
        }
      }
    }
    final position = centerItem ?? positions.first;
    int currentIndex = position.index;

    if (currentIndex >= 0 && currentIndex < _allImages.length) {
      int newChapterIndex = _getChapterIndexFromGlobal(currentIndex);
      int newImagePosition = _getImagePositionFromGlobal(
        currentIndex,
        newChapterIndex,
      );
      final newOffset = bookmarkImageOffsetFromEdges(
        position.itemLeadingEdge,
        position.itemTrailingEdge,
      );
      final imageChanged =
          newChapterIndex != _currentChapterIndex ||
          newImagePosition != _currentImagePosition;
      final offsetChanged = (newOffset - _currentImageOffset).abs() > 0.002;

      if (imageChanged) {
        if (newChapterIndex != _currentChapterIndex) {
          AppHaptics.selectionClick();
        }
        setState(() {
          _currentChapterIndex = newChapterIndex;
          _currentImagePosition = newImagePosition;
          _currentImageOffset = newOffset;
        });
        // 防抖保存：滑动停止 500ms 后写盘，避免每帧磁盘 IO 与并发乱序覆盖
        _scheduleAutoBookmark();
      } else if (offsetChanged) {
        _currentImageOffset = newOffset;
        _scheduleAutoBookmark();
      }
    }
  }

  int _getCurrentChapterNumber() {
    if (widget.comic != null &&
        _currentChapterIndex >= 0 &&
        _currentChapterIndex < widget.comic!.chapters.length) {
      return widget.comic!.chapters[_currentChapterIndex].number;
    }
    return widget.chapterNumber ?? 1;
  }

  int _getTotalChapters() {
    return widget.comic?.chapters.length ?? widget.totalChapters ?? 1;
  }

  int _getTotalImagesInCurrentChapter() {
    if (widget.comic != null &&
        _currentChapterIndex >= 0 &&
        _currentChapterIndex < widget.comic!.chapters.length) {
      return widget.comic!.chapters[_currentChapterIndex].images.length;
    }
    return 0;
  }

  /// 漫画解码清晰度倍率：标准 1.0x / 高清 1.5x / 超清 2.0x
  double _comicDecodeScale() {
    switch (AppConfig().comicDecodeQuality) {
      case 1:
        return 1.5;
      case 2:
        return 2.0;
      default:
        return 1.0;
    }
  }

  /// 图片缩放滤镜质量：0=medium 1=high
  FilterQuality _comicImageFilterQuality() {
    return AppConfig().comicFilterQuality == 1
        ? FilterQuality.high
        : FilterQuality.medium;
  }

  /// 构建当前漫画色彩增强滤镜（默认参数返回 null）
  ColorFilter? _buildComicColorFilter() {
    final config = AppConfig();
    return ComicImageFilter.build(
      brightness: config.comicBrightness,
      contrast: config.comicContrast,
      saturation: config.comicSaturation,
      grayscale: config.comicGrayscale,
      invert: config.comicInvert,
    );
  }

  /// 底栏中间文本：章节名 + 当前图片进度
  String _buildBottomBarCenterText() {
    final comic = widget.comic;
    if (comic == null ||
        _currentChapterIndex < 0 ||
        _currentChapterIndex >= comic.chapters.length) {
      return '';
    }
    final chapter = comic.chapters[_currentChapterIndex];
    final title = (chapter.title != null && chapter.title!.isNotEmpty)
        ? chapter.title!
        : '第 ${chapter.number} 章 / ${comic.chapters.length} 章';
    final totalImages = chapter.images.length;
    if (totalImages <= 0) return title;
    final position = (_currentImagePosition + 1).clamp(1, totalImages);
    return '$title · $position/$totalImages';
  }

  Future<void> _addManualBookmark() async {
    if (!_canSaveBookmark()) return;

    try {
      int chapterNumber = widget.comic!.chapters[_currentChapterIndex].number;
      final offsetPercent = (_currentImageOffset * 100).round();
      String defaultName =
          '第 $chapterNumber 章 - 图片 ${_currentImagePosition + 1} · $offsetPercent%';

      String? bookmarkName = await _showBookmarkNameDialog(defaultName);

      if (bookmarkName != null && bookmarkName.isNotEmpty) {
        await _saveManualBookmark(bookmarkName);
        _showSuccessMessage('书签已添加');
      }
    } catch (e) {
      _showErrorMessage('添加书签失败: $e');
    }
  }

  bool _canSaveBookmark() {
    return widget.comicName != null &&
        widget.comic != null &&
        _currentChapterIndex >= 0 &&
        _currentChapterIndex < widget.comic!.chapters.length;
  }

  Future<String?> _showBookmarkNameDialog(String defaultName) {
    TextEditingController controller = TextEditingController(text: defaultName);
    return showDialog<String>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('添加书签'),
          content: TextField(
            controller: controller,
            decoration: const InputDecoration(labelText: '书签名称'),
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
  }

  Future<void> _saveManualBookmark(String name) async {
    if (!_canSaveBookmark()) return;

    int chapterNumber = widget.comic!.chapters[_currentChapterIndex].number;
    final bookmark = Bookmark(
      chapterNumber: chapterNumber,
      imagePosition: _currentImagePosition,
      imageOffset: _currentImageOffset,
      name: name,
      createdAt: DateTime.now(),
      isAuto: false,
    );
    await _bookmarkManager.saveBookmark(widget.comicName!, bookmark);
  }

  /// 自动书签保存防抖 Timer（滑动停止 500ms 后保存）
  double _chapterSwipeDx = 0;
  double _chapterSwipeDy = 0;
  int? _chapterSwipePointer;
  Timer? _autoBookmarkDebounce;

  /// 保存任务是否在途（串行化，防止并发读改写乱序覆盖旧位置）
  bool _autoSaveInFlight = false;

  /// 保存期间又有新位置变化 → 保存完成后补一次最新位置
  bool _autoSavePending = false;

  /// 滑动位置变化时调用：防抖后保存
  void _scheduleAutoBookmark() {
    _autoBookmarkDebounce?.cancel();
    _autoBookmarkDebounce = Timer(
      const Duration(milliseconds: 500),
      _flushAutoBookmark,
    );
  }

  /// 立即保存（返回页面时调用）。串行化保证最后一次写入的是最新位置
  void _flushAutoBookmark() {
    _autoBookmarkDebounce?.cancel();
    if (_autoSaveInFlight) {
      _autoSavePending = true;
      return;
    }
    _autoSaveInFlight = true;
    _doSaveAutoBookmark().whenComplete(() {
      _autoSaveInFlight = false;
      if (_autoSavePending) {
        _autoSavePending = false;
        _flushAutoBookmark();
      }
    });
  }

  Future<void> _doSaveAutoBookmark() async {
    if (!_canSaveBookmark()) return;

    try {
      int chapterNumber = widget.comic!.chapters[_currentChapterIndex].number;
      final offsetPercent = (_currentImageOffset * 100).round();
      await _comicManager.saveReadingProgress(
        widget.comicName!,
        chapterNumber,
        _currentImagePosition,
        imageOffset: _currentImageOffset,
      );
      final autoBookmark = Bookmark(
        chapterNumber: chapterNumber,
        imagePosition: _currentImagePosition,
        imageOffset: _currentImageOffset,
        name:
            '最近阅读: 第 $chapterNumber 章 - 图片 ${_currentImagePosition + 1} · $offsetPercent%',
        createdAt: DateTime.now(),
        isAuto: true,
      );
      await _bookmarkManager.saveBookmark(widget.comicName!, autoBookmark);
    } catch (e) {
      debugPrint('保存阅读进度失败: $e');
    }
  }

  void _showSuccessMessage(String message) {
    final c = _themeController.colors;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message, style: TextStyle(color: c.primaryText)),
        backgroundColor: c.cardBackground,
      ),
    );
  }

  void _showErrorMessage(String message) {
    final c = _themeController.colors;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message, style: TextStyle(color: c.primaryText)),
        backgroundColor: c.cardBackground,
      ),
    );
  }

  String _buildTitle() {
    int currentChapterNumber = _getCurrentChapterNumber();
    int totalChapters = _getTotalChapters();
    int currentImageInChapter = _currentImagePosition + 1;
    int totalImagesInChapter = _getTotalImagesInCurrentChapter();

    return '第 $currentChapterNumber 章/$totalChapters 章 - 图片 $currentImageInChapter/$totalImagesInChapter';
  }

  Widget _buildFloatingTopBar() {
    final double topPadding = MediaQuery.of(context).padding.top;
    final double toolbarHeight = kToolbarHeight / 2;
    final double barHeight = toolbarHeight + topPadding;
    final c = _themeController.colors;

    return AnimatedPositioned(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeInOut,
      top: _showAppBar ? 0 : -barHeight,
      left: 0,
      right: 0,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 200),
        opacity: _showAppBar ? 1.0 : 0.0,
        child: IgnorePointer(
          ignoring: !_showAppBar,
          child: Material(
            elevation: 4,
            color: c.appBarBackground.withValues(alpha: 0.95),
            child: SizedBox(
              height: barHeight,
              child: Padding(
                padding: EdgeInsets.only(top: topPadding),
                child: Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.arrow_back),
                      tooltip: '返回',
                      onPressed: () => Navigator.of(context).pop(),
                      iconSize: 20,
                      padding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                      constraints: BoxConstraints.tightFor(
                        width: toolbarHeight,
                        height: toolbarHeight,
                      ),
                      color: c.appBarForeground,
                    ),
                    Expanded(
                      child: Text(
                        _buildTitle(),
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w500,
                          color: c.appBarForeground,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.bookmark_add),
                      onPressed: _addManualBookmark,
                      tooltip: '添加书签',
                      iconSize: 20,
                      padding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                      constraints: BoxConstraints.tightFor(
                        width: toolbarHeight,
                        height: toolbarHeight,
                      ),
                      color: c.appBarForeground,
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

  /// 底栏：上一章/下一章按钮 + 章节指示（与顶栏同显隐）
  Widget _buildFloatingBottomBar() {
    final double bottomPadding = MediaQuery.of(context).padding.bottom;
    final c = _themeController.colors;
    final isFirst = _currentChapterIndex == 0;
    final isLast = _currentChapterIndex >= widget.comic!.chapters.length - 1;

    return AnimatedPositioned(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeInOut,
      bottom: _showAppBar ? 0 : -(56 + bottomPadding),
      left: 0,
      right: 0,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 200),
        opacity: _showAppBar ? 1.0 : 0.0,
        child: IgnorePointer(
          ignoring: !_showAppBar,
          child: Material(
            elevation: 4,
            color: c.cardBackground,
            child: Container(
              padding: EdgeInsets.only(bottom: bottomPadding),
              decoration: BoxDecoration(
                color: c.cardBackground,
                border: Border(top: BorderSide(color: c.divider, width: 1)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: TextButton.icon(
                      onPressed: isFirst
                          ? null
                          : () {
                              final prevStart = _getGlobalImageIndex(
                                _currentChapterIndex - 1,
                                0,
                              );
                              _jumpToGlobalImage(prevStart);
                            },
                      icon: const Icon(Icons.chevron_left),
                      label: const Text('上一章'),
                      style: TextButton.styleFrom(
                        foregroundColor: c.accent,
                        disabledForegroundColor: c.divider,
                      ),
                    ),
                  ),
                  Flexible(
                    child: Text(
                      _buildBottomBarCenterText(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 13, color: c.secondaryText),
                    ),
                  ),
                  Expanded(
                    child: TextButton.icon(
                      onPressed: isLast
                          ? null
                          : () {
                              final nextStart = _getGlobalImageIndex(
                                _currentChapterIndex + 1,
                                0,
                              );
                              _jumpToGlobalImage(nextStart);
                            },
                      icon: const Icon(Icons.chevron_right),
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
    );
  }

  /// 横向翻页（可缩放）图库：支持左翻/右翻，双击或双指缩放
  Widget _buildPagedGallery(BuildContext context, int readingMode) {
    final c = _themeController.colors;
    final int decodeWidth = _pagedDecodeWidth(context);
    final FilterQuality filterQuality = _comicImageFilterQuality();
    final ColorFilter? colorFilter = _buildComicColorFilter();
    final gallery = PhotoViewGallery.builder(
      itemCount: _allImages.length,
      pageController: _pageController,
      onPageChanged: _onPagedPageChanged,
      // 显式使用 PageView.reverse 处理日漫/港漫从右往左翻页；
      // allowImplicitScrolling 让前后相邻页提前构建，翻页更跟手。
      reverse: readingMode == 2,
      allowImplicitScrolling: true,
      gaplessPlayback: true,
      // 参考 JHenTai 等成熟阅读器：翻页统一使用 ClampingScrollPhysics，
      // 避免松垮的回弹/过度滚动，跟手后干脆停到整页。
      scrollPhysics: const ClampingScrollPhysics(),
      // 背景由外层未加滤镜的 ColoredBox 绘制，避免背景色被反色/灰度影响
      backgroundDecoration: const BoxDecoration(color: Colors.transparent),
      loadingBuilder: (context, event) => Center(
        child: SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator(
            strokeWidth: 3,
            color: c.accent,
            backgroundColor: c.divider,
          ),
        ),
      ),
      builder: (context, index) {
        final image = _allImages[index];
        return PhotoViewGalleryPageOptions(
          imageProvider: _pagedImageProvider(image, decodeWidth),
          minScale: PhotoViewComputedScale.contained,
          maxScale: PhotoViewComputedScale.covered * 3,
          initialScale: PhotoViewComputedScale.contained,
          filterQuality: filterQuality,
          onTapUp: (context, details, controllerValue) {
            if (!mounted) return;
            setState(() {
              _showAppBar = !_showAppBar;
            });
          },
          errorBuilder: (context, error, stackTrace) {
            return Center(
              child: Icon(
                Icons.broken_image_outlined,
                size: 40,
                color: c.divider,
              ),
            );
          },
        );
      },
    );
    // 色彩滤镜包裹整个图库以保留 PhotoView 的缩放/双击/点击手势与错误处理；
    // photo_view 0.15 的 customChild 不支持 errorBuilder 且会改变缩放路径，
    // 外层 ColoredBox 保证漫画背景色不受滤镜影响。
    final Widget content = colorFilter != null
        ? ColorFiltered(colorFilter: colorFilter, child: gallery)
        : gallery;
    return ColoredBox(color: c.comicReaderBackground, child: content);
  }

  void _handleChapterSwipePointerUp() {
    try {
      if (!AppConfig().swipeChapterSwitch) return;
      final dx = _chapterSwipeDx;
      final dy = _chapterSwipeDy;
      if (dx.abs() < AppConfig().swipeChapterVelocity) return;
      // 只有明显横向滑动才切换章节，避免快速上下滑动被横向手势吃掉
      if (dy.abs() > dx.abs() * 0.75) return;
      if (dx < 0) {
        final hasNext =
            _currentChapterIndex < widget.comic!.chapters.length - 1;
        if (hasNext) {
          _jumpToGlobalImage(_getGlobalImageIndex(_currentChapterIndex + 1, 0));
        }
      } else if (_currentChapterIndex > 0) {
        _jumpToGlobalImage(_getGlobalImageIndex(_currentChapterIndex - 1, 0));
      }
    } finally {
      _chapterSwipeDx = 0;
      _chapterSwipeDy = 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.comic == null || _allImages.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('漫画阅读')),
        body: const Center(child: Text('没有图片')),
      );
    }

    final int readingMode = AppConfig().comicReadingMode;
    final bool isPaged = readingMode == 1 || readingMode == 2;
    final double decodeScale = _comicDecodeScale();
    final FilterQuality filterQuality = _comicImageFilterQuality();
    final ColorFilter? colorFilter = _buildComicColorFilter();

    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, result) {
        // 返回时立即保存最新位置（串行化，不会与滑动中的保存乱序）
        _flushAutoBookmark();
      },
      child: Scaffold(
        // 不再使用 appBar，标题栏改为浮动层叠加在 body 之上，避免挤压内容导致图片跳动
        body: Stack(
          children: [
            // 底层：漫画图片列表 / 横向翻页图库，始终占满整个屏幕高度
            if (isPaged)
              Positioned.fill(child: _buildPagedGallery(context, readingMode))
            else
              GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: () {
                  setState(() {
                    _showAppBar = !_showAppBar;
                  });
                },
                child: Listener(
                  behavior: HitTestBehavior.translucent,
                  onPointerDown: (event) {
                    if (_chapterSwipePointer == null) {
                      _chapterSwipePointer = event.pointer;
                      _chapterSwipeDx = 0;
                      _chapterSwipeDy = 0;
                    }
                  },
                  onPointerMove: (event) {
                    if (event.pointer != _chapterSwipePointer) return;
                    _chapterSwipeDx += event.delta.dx;
                    _chapterSwipeDy += event.delta.dy;
                  },
                  onPointerUp: (event) {
                    if (event.pointer != _chapterSwipePointer) return;
                    _chapterSwipePointer = null;
                    _handleChapterSwipePointerUp();
                  },
                  onPointerCancel: (event) {
                    if (event.pointer != _chapterSwipePointer) return;
                    _chapterSwipePointer = null;
                    _chapterSwipeDx = 0;
                    _chapterSwipeDy = 0;
                  },
                  child: NotificationListener<ScrollUpdateNotification>(
                    // 真正滚动时自动隐藏 AppBar（点击不触发 ScrollUpdate，不影响切换）
                    onNotification: (notification) {
                      if (_showAppBar) {
                        setState(() {
                          _showAppBar = false;
                        });
                      }
                      return false;
                    },
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        _listViewportExtent = constraints.maxHeight;
                        return ScrollablePositionedList.builder(
                      itemScrollController: _itemScrollController,
                      itemPositionsListener: _itemPositionsListener,
                      scrollOffsetController: _scrollOffsetController,
                      itemCount: _allImages.length,
                      addSemanticIndexes: false,
                      scrollDirection: Axis.vertical,
                      // Clamping 语义 + 可调滚动速度/惯性（手势灵敏度配置），
                      // Bouncing 在列表项尺寸变化时会放大跳动故不用
                      physics: defaultReaderPhysics(),
                      itemBuilder: (context, index) {
                        final image = _allImages[index];
                        final c = _themeController.colors;

                        return ColoredBox(
                          color: c.comicReaderBackground,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              LayoutBuilder(
                                builder: (context, constraints) {
                                  final width = constraints.maxWidth;
                                  // 优先使用文件头纠正后的尺寸，否则用导入时存储的尺寸，
                                  // 保证图片加载前后列表项高度一致，消除滚动跳动
                                  final corrected = _imageSizes[image.path];
                                  final rawHeight = corrected != null
                                      ? width *
                                            corrected.height /
                                            corrected.width
                                      : image.getDisplayHeight(width);
                                  final double dpr =
                                      MediaQuery.devicePixelRatioOf(context);
                                  // 高度向上对齐到物理像素，并让图片填满每项盒子：
                                  // 消除小数高度/BoxFit.contain 留白导致的相邻图片细缝
                                  final double height =
                                      (rawHeight * dpr).ceilToDouble() / dpr;
                                  final Widget imageWidget = Image(
                                    // 按显示宽度 × 清晰度倍率解码位图，兼顾清晰度与内存
                                    image: ResizeImage.resizeIfNeeded(
                                      (width * dpr * decodeScale).round(),
                                      null,
                                      FileImage(File(image.path)),
                                    ),
                                    width: width,
                                    height: height,
                                    fit: BoxFit.fill,
                                    filterQuality: filterQuality,
                                    gaplessPlayback: true,
                                    frameBuilder:
                                        (
                                          context,
                                          child,
                                          frame,
                                          wasSynchronouslyLoaded,
                                        ) {
                                          if (frame != null) {
                                            return child;
                                          }
                                          return Container(
                                            color: c.comicReaderBackground,
                                            child: Center(
                                              child: SizedBox(
                                                width: 24,
                                                height: 24,
                                                child:
                                                    CircularProgressIndicator(
                                                      strokeWidth: 3,
                                                      color: c.accent,
                                                      backgroundColor:
                                                          c.divider,
                                                    ),
                                              ),
                                            ),
                                          );
                                        },
                                    errorBuilder: (context, error, stackTrace) {
                                      return Container(
                                        color: c.comicReaderBackground,
                                        child: Center(
                                          child: Icon(
                                            Icons.broken_image_outlined,
                                            size: 40,
                                            color: c.divider,
                                          ),
                                        ),
                                      );
                                    },
                                  );
                                  return SizedBox(
                                    width: width,
                                    height: height,
                                    child: colorFilter != null
                                        ? ColorFiltered(
                                            colorFilter: colorFilter,
                                            child: imageWidget,
                                          )
                                        : imageWidget,
                                  );
                                },
                              ),
                            ],
                          ),
                        );
                      },
                    );
                      },
                    ),
                  ),
                ),
              ),
            // 顶层：浮动的标题栏，平移/淡出，不影响下方内容布局
            _buildFloatingTopBar(),
            // 底栏：上一章/下一章按钮
            _buildFloatingBottomBar(),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _autoBookmarkDebounce?.cancel();
    _pageController.dispose();
    _itemPositionsListener.itemPositions.removeListener(_onPositionChanged);
    _themeController.removeListener(_onThemeChanged);
    super.dispose();
  }
}
