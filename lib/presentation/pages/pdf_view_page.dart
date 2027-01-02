import 'dart:async';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';
import '../../core/utils/pdf_password_cache.dart';
import '../../core/utils/reader_scroll_physics.dart';
import '../../core/models/comic_model.dart';
import '../../core/utils/comic_manager.dart';
import '../../core/utils/app_config.dart';
import '../../core/utils/bookmark_manager.dart';
import '../../core/utils/bookmark_position.dart';
import '../../core/themes/theme_controller.dart';
import '../../core/utils/haptics.dart';

/// 每份 PDF 文档的按页加载队列：避免多个可见页面同时 reloadPages 互相覆盖。
final Expando<Future<void>> _pdfPageLoadQueues =
    Expando<Future<void>>('pdfPageLoadQueues');

/// 按需加载指定页真实宽高并返回最新 Page 实例（已修复 reloadPages 索引错位）。
Future<PdfPage> _ensurePdfPageLoaded(
  PdfDocument document,
  int pageNumber,
) async {
  var page = document.pages[pageNumber - 1];
  if (page.isLoaded) return page;
  final previous = _pdfPageLoadQueues[document] ?? Future<void>.value();
  late Future<void> task;
  task = previous.catchError((_) {}).then((_) async {
    final current = document.pages[pageNumber - 1];
    if (current.isLoaded) return;
    await document.reloadPages(pageNumbersToReload: [pageNumber]);
  });
  _pdfPageLoadQueues[document] = task;
  await task;
  page = document.pages[pageNumber - 1];
  return page;
}

/// 全局单通道 PDF 渲染调度器：PDFium 原生 worker 实际单线程串行，
/// 集中排队后可见页(urgent)可以插队到预取页之前，避免被预取任务阻塞。
class _PdfRenderJob {
  _PdfRenderJob({
    required this.token,
    required this.urgent,
    required this.seq,
    required this.task,
  });

  final PdfPageRenderCancellationToken token;
  final int seq;
  final Future<PdfImage?> Function() task;
  bool urgent;
  final Completer<PdfImage?> completer = Completer<PdfImage?>();
}

class _PdfRenderScheduler {
  static final _PdfRenderScheduler instance = _PdfRenderScheduler._();
  _PdfRenderScheduler._();

  final List<_PdfRenderJob> _queue = [];
  final Map<PdfPageRenderCancellationToken, _PdfRenderJob> _lookup = {};
  bool _running = false;
  int _nextSeq = 0;

  Future<PdfImage?> schedule({
    required bool urgent,
    required PdfPageRenderCancellationToken token,
    required Future<PdfImage?> Function() task,
  }) {
    if (token.isCanceled) return Future<PdfImage?>.value(null);
    final job = _PdfRenderJob(
      token: token,
      urgent: urgent,
      seq: _nextSeq++,
      task: task,
    );
    _queue.add(job);
    _lookup[token] = job;
    _sort();
    unawaited(_pump());
    return job.completer.future;
  }

  void promote(PdfPageRenderCancellationToken? token) {
    if (token == null) return;
    final job = _lookup[token];
    if (job == null || job.urgent) return;
    job.urgent = true;
    _sort();
  }

  void _sort() {
    _queue.sort((a, b) {
      if (a.urgent != b.urgent) return a.urgent ? -1 : 1;
      return a.seq.compareTo(b.seq);
    });
  }

  Future<void> _pump() async {
    if (_running) return;
    _running = true;
    try {
      while (_queue.isNotEmpty) {
        final job = _queue.removeAt(0);
        if (identical(_lookup[job.token], job)) {
          _lookup.remove(job.token);
        }
        if (job.token.isCanceled) {
          job.completer.complete(null);
          continue;
        }
        try {
          final result = await job.task();
          job.completer.complete(result);
        } catch (e, st) {
          job.completer.completeError(e, st);
        }
      }
    } finally {
      _running = false;
    }
  }
}

/// PDF 婕敾闃呰椤?///
/// 鐢?pdfrx 瀹炴椂娓叉煋 PDF 椤甸潰锛岀珫鍚戞棤缂濊鎺ユ粴鍔細
/// - 姣忎釜绔犺妭 = 涓€涓?PDF 鏂囦欢锛坈hapter.path锛夛紝澶氱珷杩炵画婊氬姩
/// - 椤甸潰鎸夊睆骞曞搴﹁嚜閫傚簲娓叉煋锛圥dfPageView 鍐呴儴澶勭悊 DPI锛?/// - 娌夋蹈妯″紡锛氱偣鍑诲垏鎹㈤《鏍?搴曟爮鏄鹃殣锛屾粴鍔ㄨ嚜鍔ㄩ殣钘?/// - 杩涘害璁板繂锛歝hapter 瀛樼珷鑺傚彿锛宨mage 瀛?0-100 婊氬姩鐧惧垎姣?/// - 涔︾锛氳褰曠珷鑺?+ 婊氬姩鐧惧垎姣旓紝鐐瑰嚮瀹氫綅
class PdfViewPage extends StatefulWidget {
  final Comic comic;
  final int initialChapterIndex;

  /// 鍒濆婊氬姩鐧惧垎姣旓紙0-100锛夛紝鐢ㄤ簬涔︾瀹氫綅
  final int initialScrollPercent;

  /// 精确滚动比例（0.0-1.0，旧版 PDF 书签兼容用）
  final double initialScrollFraction;

  /// 精准定位：PDF 页码（0-based）与页内归一化位置（0.0 顶部 ~ 1.0 底部）
  final int? initialPageIndex;
  final double initialPageOffset;

  const PdfViewPage({
    super.key,
    required this.comic,
    this.initialChapterIndex = 0,
    this.initialScrollPercent = 0,
    this.initialScrollFraction = -1.0,
    this.initialPageIndex,
    this.initialPageOffset = 0.0,
  });

  @override
  State<PdfViewPage> createState() => _PdfViewPageState();
}

class _PdfViewPageState extends State<PdfViewPage> {
  final ComicManager comicManager = ComicManager();
  final ThemeController _themeController = ThemeController();
  double _chapterSwipeDx = 0;
  final BookmarkManager _bookmarkManager = BookmarkManager();

  final ItemScrollController _itemScrollController = ItemScrollController();
  final ItemPositionsListener _itemPositionsListener =
      ItemPositionsListener.create();
  final ScrollOffsetController _scrollOffsetController = ScrollOffsetController();
  Timer? _progressDebounce;
  List<Bookmark> _bookmarks = [];

  /// 当前视口中心所在 PDF 页（0-based）与页内归一化位置
  int _currentPdfPage = 0;
  double _currentPdfPageOffset = 0.0;
  PdfDocument? _pdfDocument;
  int? _pdfPageCount;
  bool _pendingRestoreInitial = false;
  bool _restoreInitialRunning = false;
  int? _pendingBookmarkPage;
  double _pendingBookmarkOffset = 0.0;
  bool _pendingJumpLastPage = false;

  /// 椤舵爮/搴曟爮鏄鹃殣鐘舵€侊細鐢?ValueNotifier 闅旂锛?  /// 鐐瑰嚮鍒囨崲鏃朵笉閲嶅缓 PDF 灞傦紝閬垮厤闂姩
  final ValueNotifier<bool> _showChrome = ValueNotifier(true);

  /// 褰撳墠绔犺妭绱㈠紩锛堥《鏍忔爣棰樼敤锛?
  final ValueNotifier<int> _currentChapterNotifier = ValueNotifier(0);
  int _currentChapterIndex = 0;

  List<Chapter> get _chapters => widget.comic.chapters;

  @override
  void initState() {
    super.initState();
    _currentChapterIndex = widget.initialChapterIndex.clamp(
      0,
      _chapters.length - 1,
    );
    _currentChapterNotifier.value = _currentChapterIndex;
    _itemPositionsListener.itemPositions.addListener(_onPdfPositionsChanged);
    _themeController.addListener(_onThemeChanged);
    _loadBookmarks();

    if (widget.initialPageIndex != null ||
        widget.initialScrollFraction >= 0 ||
        widget.initialScrollPercent > 0) {
      _pendingRestoreInitial = true;
      _tryRestoreInitialPosition();
    }
  }

  double get _initialFraction {
    if (widget.initialScrollFraction >= 0) {
      return widget.initialScrollFraction.clamp(0.0, 1.0).toDouble();
    }
    return widget.initialScrollPercent.clamp(0, 100) / 100.0;
  }

  void _onPdfPositionsChanged() {
    if (!mounted) return;
    final positions = _itemPositionsListener.itemPositions.value;
    if (positions.isEmpty) return;
    ItemPosition? center;
    double centerDist = 1e9;
    for (final pos in positions) {
      final mid = (pos.itemLeadingEdge + pos.itemTrailingEdge) / 2;
      if (mid < 0 || mid > 1) continue;
      final dist = (mid - 0.5).abs();
      if (center == null || dist < centerDist) {
        center = pos;
        centerDist = dist;
      }
    }
    if (center == null) return;
    final count = _pdfPageCount;
    final index = count != null && count > 0
        ? center.index.clamp(0, count - 1)
        : center.index;
    final offset = bookmarkImageOffsetFromEdges(
      center.itemLeadingEdge,
      center.itemTrailingEdge,
    );
    final changed =
        index != _currentPdfPage ||
        (offset - _currentPdfPageOffset).abs() > 0.002;
    _currentPdfPage = index;
    _currentPdfPageOffset = offset;
    if (changed) _scheduleProgressSave();
  }

  void _scheduleProgressSave() {
    _progressDebounce?.cancel();
    _progressDebounce = Timer(
      const Duration(milliseconds: 800),
      _saveProgress,
    );
  }

  void _onDocumentOpened(PdfDocument document) {
    _pdfDocument = document;
    final pageCount = document.pages.length;
    if (pageCount <= 0) return;
    _pdfPageCount = pageCount;
    if (_pendingJumpLastPage) {
      _pendingJumpLastPage = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_jumpToPdfPageOffset(pageCount - 1, 0.0));
      });
      return;
    }
    if (_pendingBookmarkPage != null) {
      final page = _pendingBookmarkPage!;
      final offset = _pendingBookmarkOffset;
      _pendingBookmarkPage = null;
      _pendingBookmarkOffset = 0.0;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_jumpToPdfPageOffset(page, offset));
      });
      return;
    }
    if (_pendingRestoreInitial) {
      _tryRestoreInitialPosition();
    }
  }

  void _tryRestoreInitialPosition() {
    if (!_pendingRestoreInitial || _restoreInitialRunning) return;
    final pageCount = _pdfPageCount;
    if (pageCount == null ||
        pageCount <= 0 ||
        !_itemScrollController.isAttached) {
      Future.delayed(const Duration(milliseconds: 100), () {
        if (mounted && _pendingRestoreInitial) _tryRestoreInitialPosition();
      });
      return;
    }
    _pendingRestoreInitial = false;
    _restoreInitialRunning = true;
    int page;
    double offset;
    if (widget.initialPageIndex != null) {
      page = widget.initialPageIndex!.clamp(0, pageCount - 1);
      offset = widget.initialPageOffset.clamp(0.0, 1.0).toDouble();
    } else {
      // 兼容旧版整本百分比/比例书签：换算到最近页顶部
      final fraction = _initialFraction;
      page = (fraction * (pageCount - 1)).round().clamp(0, pageCount - 1);
      offset = 0.0;
    }
    unawaited(
      _jumpToPdfPageOffset(page, offset).whenComplete(() {
        _restoreInitialRunning = false;
      }),
    );
  }

  Future<void> _jumpToPdfPageOffset(int pageIndex, double offset) async {
    final pageCount = _pdfPageCount;
    if (pageCount == null || pageCount <= 0) return;
    final target = pageIndex.clamp(0, pageCount - 1);
    final within = offset.clamp(0.0, 1.0).toDouble();
    for (var i = 0; i < 60; i++) {
      if (!mounted) return;
      if (_itemScrollController.isAttached) break;
      await Future.delayed(const Duration(milliseconds: 100));
    }
    if (!mounted || !_itemScrollController.isAttached) return;
    final doc = _pdfDocument;
    if (doc != null && !doc.pages[target].isLoaded) {
      try {
        await _ensurePdfPageLoaded(doc, target + 1);
      } catch (_) {
        return;
      }
      if (!mounted || !_itemScrollController.isAttached) return;
    }
    _itemScrollController.jumpTo(index: target, alignment: 0);
    _currentPdfPage = target;
    _currentPdfPageOffset = within;
    _scheduleProgressSave();
    if (within <= 1e-6) return;
    ItemPosition? targetPosition;
    for (var attempt = 0; attempt < 4 && targetPosition == null; attempt++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      for (final pos in _itemPositionsListener.itemPositions.value) {
        if (pos.index == target) {
          targetPosition = pos;
          break;
        }
      }
    }
    if (targetPosition == null || !mounted) return;
    final desiredLeading = bookmarkRestoreLeading(
      offset: within,
      itemLeadingEdge: targetPosition.itemLeadingEdge,
      itemTrailingEdge: targetPosition.itemTrailingEdge,
    );
    if (desiredLeading >= 0.0) {
      _itemScrollController.jumpTo(
        index: target,
        alignment: desiredLeading.clamp(0.0, 1.0),
      );
      return;
    }
    final delta = bookmarkRestoreDelta(
      offset: within,
      itemLeadingEdge: targetPosition.itemLeadingEdge,
      itemTrailingEdge: targetPosition.itemTrailingEdge,
      viewportDimension: MediaQuery.sizeOf(context).height,
    );
    if (delta.abs() > 0.5) {
      await _scrollOffsetController.animateScroll(
        offset: delta,
        duration: const Duration(milliseconds: 1),
        curve: Curves.linear,
      );
    }
  }

  @override
  void dispose() {
    _progressDebounce?.cancel();
    _itemPositionsListener.itemPositions.removeListener(
      _onPdfPositionsChanged,
    );
    _themeController.removeListener(_onThemeChanged);
    _showChrome.dispose();
    _currentChapterNotifier.dispose();
    super.dispose();
  }

  Future<void> _onExit() async {
    await _saveProgress();
  }

  void _onThemeChanged() {
    if (mounted) setState(() {});
  }

  void _toggleChrome() {
    _showChrome.value = !_showChrome.value;
  }

  Future<void> _saveProgress() async {
    if (!mounted) return;
    await _persistProgress();
  }

  void _onTapPageChanged(int pageIndex, int pageCount) {
    if (pageCount <= 0) return;
    _pdfPageCount = pageCount;
    _currentPdfPage = pageIndex.clamp(0, pageCount - 1);
    _currentPdfPageOffset = 0.0;
    _scheduleProgressSave();
  }

  Future<void> _persistProgress() async {
    final pageCount = _pdfPageCount;
    final page = pageCount != null && pageCount > 0
        ? _currentPdfPage.clamp(0, pageCount - 1)
        : _currentPdfPage;
    final offset = _currentPdfPageOffset.clamp(0.0, 1.0).toDouble();
    final fraction = pageCount != null && pageCount > 0
        ? ((page + offset) / pageCount).clamp(0.0, 1.0).toDouble()
        : 0.0;
    final percent = (fraction * 100).round().clamp(0, 100);
    final chapterNumber = _chapters[_currentChapterIndex].number;
    final label = '第 ${page + 1} 页 · ${(offset * 100).round()}%';
    await comicManager.saveReadingProgress(
      widget.comic.name,
      chapterNumber,
      percent,
      imageOffset: offset,
      pageIndex: page,
    );
    await _bookmarkManager.saveBookmark(
      widget.comic.name,
      Bookmark(
        chapterNumber: chapterNumber,
        imagePosition: percent,
        imageOffset: offset,
        pageIndex: page,
        name: '最近阅读: 第 $chapterNumber 章 - $label',
        createdAt: DateTime.now(),
        isAuto: true,
      ),
    );
  }

  void _goToChapter(int index, {bool scrollToEnd = false}) {
    if (index < 0 ||
        index >= _chapters.length ||
        index == _currentChapterIndex) {
      return;
    }
    _progressDebounce?.cancel();
    setState(() {
      _currentChapterIndex = index;
    });
    _currentChapterNotifier.value = index;
    _currentPdfPage = 0;
    _currentPdfPageOffset = 0.0;
    _pdfPageCount = null;
    _pendingBookmarkPage = null;
    _pendingJumpLastPage = scrollToEnd;
    AppHaptics.selectionClick();
  }

  Future<void> _loadBookmarks() async {
    final bookmarks = await _bookmarkManager.loadBookmarks(widget.comic.name);
    if (mounted) {
      setState(() {
        _bookmarks = bookmarks;
      });
    }
  }



  /// 娣诲姞鎵嬪姩涔︾锛堣褰曞綋鍓嶇珷鑺?+ 婊氬姩鐧惧垎姣旓級
  Future<void> _addBookmark() async {
    final chapter = _chapters[_currentChapterIndex];
    final pageCount = _pdfPageCount ?? 0;
    final page = _currentPdfPage;
    final offset = _currentPdfPageOffset.clamp(0.0, 1.0).toDouble();
    final fraction = pageCount > 0
        ? ((page + offset) / pageCount).clamp(0.0, 1.0).toDouble()
        : 0.0;
    final percent = (fraction * 100).round().clamp(0, 100);
    final bookmark = Bookmark(
      chapterNumber: chapter.number,
      imagePosition: percent,
      imageOffset: offset,
      pageIndex: page,
      name:
          '第 ${chapter.number} 章 · 第 ${page + 1} 页 · ${(offset * 100).round()}%',
      createdAt: DateTime.now(),
      isAuto: false,
    );
    await _bookmarkManager.saveBookmark(widget.comic.name, bookmark);
    await _loadBookmarks();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '书签已添加',
            style: TextStyle(color: _themeController.colors.primaryText),
          ),
          backgroundColor: _themeController.colors.cardBackground,
          duration: const Duration(seconds: 1),
        ),
      );
    }
  }

  /// 涔︾鍒楄〃寮瑰眰
  void _showBookmarks() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(12.0),
          topRight: Radius.circular(12.0),
        ),
      ),
      builder: (context) {
        final c = _themeController.colors;
        final manual = _bookmarks.where((b) => !b.isAuto).toList();
        return Container(
          height: MediaQuery.of(context).size.height * 0.6,
          decoration: BoxDecoration(
            color: c.cardBackground,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(12.0),
              topRight: Radius.circular(12.0),
            ),
          ),
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.all(16.0),
                decoration: BoxDecoration(
                  color: c.cardBackground,
                  border: Border(
                    bottom: BorderSide(color: c.divider, width: 1),
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '涔︾ (${manual.length})',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: c.primaryText,
                      ),
                    ),
                    IconButton(
                      icon: Icon(Icons.close, color: c.secondaryText),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: manual.isEmpty
                    ? Center(
                        child: Text(
                          '鏆傛棤涔︾',
                          style: TextStyle(
                            color: c.secondaryText,
                            fontSize: 14,
                          ),
                        ),
                      )
                    : ListView.builder(
                        itemCount: manual.length,
                        itemBuilder: (context, index) {
                          final bookmark = manual[index];
                          return ListTile(
                            leading: Icon(Icons.bookmark, color: c.accent),
                            title: Text(
                              bookmark.name,
                              style: TextStyle(
                                fontSize: 14,
                                color: c.primaryText,
                              ),
                            ),
                            subtitle: Text(
                              _formatTime(bookmark.createdAt),
                              style: TextStyle(
                                fontSize: 12,
                                color: c.secondaryText,
                              ),
                            ),
                            trailing: IconButton(
                              icon: Icon(
                                Icons.delete_outline,
                                color: c.secondaryText,
                              ),
                              onPressed: () async {
                                await _bookmarkManager.deleteBookmark(
                                  widget.comic.name,
                                  bookmark,
                                );
                                await _loadBookmarks();
                              },
                            ),
                            onTap: () {
                              Navigator.pop(context);
                              _gotoBookmark(bookmark);
                            },
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// 瀹氫綅鍒颁功绛句綅缃細鍒囧埌瀵瑰簲绔犺妭 + 婊氬姩鍒扮櫨鍒嗘瘮浣嶇疆
  void _gotoBookmark(Bookmark bookmark) {
    int chapterIndex = 0;
    for (var i = 0; i < _chapters.length; i++) {
      if (_chapters[i].number == bookmark.chapterNumber) {
        chapterIndex = i;
        break;
      }
    }
    int targetPage = bookmark.pageIndex ?? 0;
    double targetOffset = bookmark.imageOffset;
    if (bookmark.pageIndex == null) {
      final count = _pdfPageCount;
      final fraction = bookmark.imageOffset > 0
          ? bookmark.imageOffset
          : bookmark.imagePosition / 100.0;
      targetPage = count != null && count > 0
          ? (fraction * (count - 1)).round().clamp(0, count - 1)
          : 0;
      targetOffset = 0.0;
    }
    if (chapterIndex != _currentChapterIndex) {
      setState(() {
        _currentChapterIndex = chapterIndex;
      });
      _currentChapterNotifier.value = chapterIndex;
      _currentPdfPage = 0;
      _currentPdfPageOffset = 0.0;
      _pdfPageCount = null;
      _pendingBookmarkPage = targetPage;
      _pendingBookmarkOffset = targetOffset;
    } else {
      unawaited(_jumpToPdfPageOffset(targetPage, targetOffset));
    }
  }

  String _formatTime(DateTime t) {
    final local = t.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}';
  }

  /// 绔犺妭鍒楄〃寮瑰眰锛堝钩閾哄睍绀哄悇 PDF 绔犺妭锛?
  void _showChapterList() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(12.0),
          topRight: Radius.circular(12.0),
        ),
      ),
      builder: (context) {
        return Container(
          height: MediaQuery.of(context).size.height * 0.7,
          decoration: BoxDecoration(
            color: _themeController.colors.cardBackground,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(12.0),
              topRight: Radius.circular(12.0),
            ),
          ),
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.all(16.0),
                decoration: BoxDecoration(
                  color: _themeController.colors.cardBackground,
                  border: Border(
                    bottom: BorderSide(
                      color: _themeController.colors.divider,
                      width: 1,
                    ),
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '鐩綍 (${_chapters.length})',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: _themeController.colors.primaryText,
                      ),
                    ),
                    IconButton(
                      icon: Icon(
                        Icons.close,
                        color: _themeController.colors.secondaryText,
                      ),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: _chapters.length,
                  itemBuilder: (context, index) {
                    final chapter = _chapters[index];
                    final isCurrent = index == _currentChapterIndex;
                    return InkWell(
                      onTap: () {
                        Navigator.pop(context);
                        _goToChapter(index);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        color: isCurrent
                            ? _themeController.colors.accent.withValues(
                                alpha: 0.1,
                              )
                            : null,
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '第 ${chapter.number} 章 · ${chapter.title ?? ''}'
                                    .replaceAll(RegExp(r'\s*路\s*$'), ''),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  color: isCurrent
                                      ? _themeController.colors.accent
                                      : _themeController.colors.primaryText,
                                  fontWeight: isCurrent
                                      ? FontWeight.bold
                                      : FontWeight.normal,
                                ),
                              ),
                            ),
                            if (isCurrent)
                              Icon(
                                Icons.menu_book,
                                size: 16,
                                color: _themeController.colors.accent,
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = _themeController.colors;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        // 淇濆瓨杩涘害/鑷姩涔︾鍚庡啀杩斿洖锛岃鎯呴〉涔︾鍗虫椂鏇存柊
        await _onExit();
        if (mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        // 娴姩灞傛柟妗堬紙涓庢极鐢婚槄璇诲櫒涓€鑷达級锛氶《鏍?搴曟爮鎮诞锛屼笉鎸ゅ帇姝ｆ枃
        body: Stack(
          children: [
            // 搴曞眰锛歅DF 椤甸潰绔栧悜鏃犵紳婊氬姩
            // 涓嶄緷璧?_showChrome锛屽垏鎹㈡樉闅愭椂瀹屽叏涓嶈閲嶅缓
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _toggleChrome,
              // 滑动切换章节：左滑下一章、右滑上一章（偏好可关）。
              // 点击翻页模式（PageView）会拦截横向手势，自动不冲突
              onHorizontalDragUpdate: (details) {
                _chapterSwipeDx += details.delta.dx;
              },
              onHorizontalDragEnd: (details) {
                if (!AppConfig().swipeChapterSwitch) return;
                // 一次滑动的累计距离（不是速度）：快速小滑动不会误触
                final dist = _chapterSwipeDx;
                _chapterSwipeDx = 0;
                if (dist.abs() < AppConfig().swipeChapterVelocity) return;
                if (dist < 0) {
                  _goToChapter(_currentChapterIndex + 1);
                } else {
                  _goToChapter(_currentChapterIndex - 1);
                }
              },
              child: NotificationListener<ScrollUpdateNotification>(
                onNotification: (notification) {
                  if (_showChrome.value) {
                    _showChrome.value = false;
                  }
                  return false;
                },
                child: Container(
                  color: c.scaffoldBackground,
                  child: _PdfListView(
                    chapter: _chapters[_currentChapterIndex],
                    itemScrollController: _itemScrollController,
                    itemPositionsListener: _itemPositionsListener,
                    scrollOffsetController: _scrollOffsetController,
                    onDocumentOpened: _onDocumentOpened,
                    // 下一章路径（滚动接近底部时预加载，切章不卡顿）
                    nextPath: _currentChapterIndex < _chapters.length - 1
                        ? _chapters[_currentChapterIndex + 1].path
                        : null,
                    // 点击翻页模式页码变化 -> 保存进度
                    onPageChanged: _onTapPageChanged,
                    // 点击翻页模式跨章节
                    onNextChapter: () => _goToChapter(_currentChapterIndex + 1),
                    onPrevChapter: () => _goToChapter(
                      _currentChapterIndex - 1,
                      scrollToEnd: true,
                    ),
                  ),
                ),
              ),
            ),
            // 顶栏：独立监听显隐状态，切换时只重建自身
            ValueListenableBuilder<bool>(
              valueListenable: _showChrome,
              builder: (context, show, _) => _buildFloatingTopBar(show),
            ),
            // 底栏：上一章/下一章按钮
            ValueListenableBuilder<bool>(
              valueListenable: _showChrome,
              builder: (context, show, _) => _buildFloatingBottomBar(show),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFloatingTopBar(bool show) {
    final double topPadding = MediaQuery.of(context).padding.top;
    final double toolbarHeight = kToolbarHeight / 2;
    final double barHeight = toolbarHeight + topPadding;
    final c = _themeController.colors;

    return AnimatedPositioned(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeInOut,
      top: show ? 0 : -barHeight,
      left: 0,
      right: 0,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 200),
        opacity: show ? 1.0 : 0.0,
        child: IgnorePointer(
          ignoring: !show,
          child: Material(
            elevation: 4,
            color: c.appBarBackground,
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
                      // 鍙樉绀哄綋鍓嶇珷鑺傚彿锛堜笉鏄剧ず涔﹀悕/鏂囦欢鍚嶏級锛屾粦鍔ㄥ垏鎹㈢珷鑺傛椂瀹炴椂鏇存柊
                      child: ValueListenableBuilder<int>(
                        valueListenable: _currentChapterNotifier,
                        builder: (context, idx, _) {
                          final chapter =
                              _chapters[idx.clamp(0, _chapters.length - 1)];
                          return Text(
                            '第 ${chapter.number} 章',
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w500,
                              color: c.appBarForeground,
                            ),
                          );
                        },
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.bookmark_add),
                      tooltip: '娣诲姞涔︾',
                      onPressed: _addBookmark,
                      iconSize: 20,
                      padding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                      constraints: BoxConstraints.tightFor(
                        width: toolbarHeight,
                        height: toolbarHeight,
                      ),
                      color: c.appBarForeground,
                    ),
                    IconButton(
                      icon: const Icon(Icons.bookmarks),
                      tooltip: '涔︾鍒楄〃',
                      onPressed: _showBookmarks,
                      iconSize: 20,
                      padding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                      constraints: BoxConstraints.tightFor(
                        width: toolbarHeight,
                        height: toolbarHeight,
                      ),
                      color: c.appBarForeground,
                    ),
                    IconButton(
                      icon: const Icon(Icons.list),
                      tooltip: '鐩綍',
                      onPressed: _showChapterList,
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

  /// 搴曟爮锛氫笂涓€绔?涓嬩竴绔犳寜閽紙鐐瑰嚮鍒囨崲锛岄厤鍚堟枃妗ｇ紦瀛橀檷浣庡崱椤匡級
  Widget _buildFloatingBottomBar(bool show) {
    final c = _themeController.colors;
    final isFirst = _currentChapterIndex == 0;
    final isLast = _currentChapterIndex == _chapters.length - 1;
    final double bottomPadding = MediaQuery.of(context).padding.bottom;

    return AnimatedPositioned(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeInOut,
      bottom: show ? 0 : -(56 + bottomPadding),
      left: 0,
      right: 0,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 200),
        opacity: show ? 1.0 : 0.0,
        child: IgnorePointer(
          ignoring: !show,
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
                          : () => _goToChapter(_currentChapterIndex - 1),
                      icon: const Icon(Icons.chevron_left),
                      label: const Text('上一章'),
                      style: TextButton.styleFrom(
                        foregroundColor: c.accent,
                        disabledForegroundColor: c.divider,
                      ),
                    ),
                  ),
                  Text(
                    '${_currentChapterIndex + 1} / ${_chapters.length}',
                    style: TextStyle(fontSize: 13, color: c.secondaryText),
                  ),
                  Expanded(
                    child: TextButton.icon(
                      onPressed: isLast
                          ? null
                          : () => _goToChapter(_currentChapterIndex + 1),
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
}

/// PDF 绔栧悜鏃犵紳鍒楄〃锛堢嫭绔?StatefulWidget锛?///
/// 鍐呴儴鎸佹湁 PdfDocumentViewBuilder 鐘舵€侊細绔犺妭锛坧ath锛変笉鍙樻椂锛?/// 鐖剁骇 setState锛堝鍒囨崲娌夋蹈妯″紡锛変笉浼氶噸鏂板姞杞?PDF锛?/// 閬垮厤闂姩涓庤烦鍥炵涓€椤点€?
class _PdfListView extends StatefulWidget {
  final Chapter chapter;
  final String? nextPath;
  final ItemScrollController itemScrollController;
  final ItemPositionsListener itemPositionsListener;
  final ScrollOffsetController scrollOffsetController;
  final ValueChanged<PdfDocument>? onDocumentOpened;

  /// 鐐瑰嚮缈婚〉妯″紡椤电爜鍙樺寲鍥炶皟锛堥〉鐮?-> 绔犺妭鍐呰繘搴︾櫨鍒嗘瘮锛?
  final void Function(int pageIndex, int pageCount)? onPageChanged;

  /// 鐐瑰嚮缈婚〉妯″紡璺ㄧ珷鑺傚洖璋冿紙鏈〉鐐逛笅涓€椤?-> 涓嬩竴绔?/ 棣栭〉鐐逛笂涓€椤?-> 涓婁竴绔狅級
  final VoidCallback? onNextChapter;
  final VoidCallback? onPrevChapter;

  const _PdfListView({
    required this.chapter,
    required this.itemScrollController,
    required this.itemPositionsListener,
    required this.scrollOffsetController,
    this.onDocumentOpened,
    this.nextPath,
    this.onPageChanged,
    this.onNextChapter,
    this.onPrevChapter,
  });

  @override
  State<_PdfListView> createState() => _PdfListViewState();
}

class _PdfListViewState extends State<_PdfListView> {
  StreamSubscription<PdfDocumentEvent>? _eventSubscription;
  Orientation? _lastOrientation;
  PdfDocument? _currentDocument;
  PdfDocument? _notifiedDocument;

  /// 鐐瑰嚮缈婚〉妯″紡锛氬綋鍓嶉〉鐮佷笌椤甸潰鎬绘暟
  int _tapPageIndex = 0;
  final PageController _tapPageController = PageController();
  final ValueNotifier<int> _currentPageNumber = ValueNotifier<int>(1);

  @override
  void initState() {
    super.initState();
    widget.itemPositionsListener.itemPositions.addListener(
      _onPositionsChanged,
    );
    _nextPath = widget.nextPath;
    _pageMode = AppConfig().pdfPageMode;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final orientation = MediaQuery.orientationOf(context);
    if (_lastOrientation != null && orientation != _lastOrientation) {
      // 横竖屏切换后所有缓存分块分辨率失效，统一清理，避免页面状态销毁后写入旧方向缓存
      _disposePageRenderCache();
    }
    _lastOrientation = orientation;
  }

  @override
  void dispose() {
    _eventSubscription?.cancel();
    _tapPageController.dispose();
    widget.itemPositionsListener.itemPositions.removeListener(
      _onPositionsChanged,
    );
    _currentPageNumber.dispose();
    // 閲婃斁缂撳瓨鐨勬枃妗ｄ笌椤甸潰鍥惧儚
    _disposePageRenderCache();
    for (final doc in _docCache.values) {
      doc.dispose();
    }
    _docCache.clear();
    super.dispose();
  }

  void _disposePageRenderCache() {
    for (final tiles in _pageRenderCache.values) {
      for (final img in tiles) {
        img?.dispose();
      }
    }
    _pageRenderCache.clear();
  }

  void _onPositionsChanged() {
    final positions = widget.itemPositionsListener.itemPositions.value;
    if (positions.isEmpty) return;
    ItemPosition? center;
    double bestDist = 1e9;
    var maxIndex = 0;
    for (final pos in positions) {
      if (pos.index > maxIndex) maxIndex = pos.index;
      final mid = (pos.itemLeadingEdge + pos.itemTrailingEdge) / 2;
      if (mid < 0 || mid > 1) continue;
      final dist = (mid - 0.5).abs();
      if (center == null || dist < bestDist) {
        center = pos;
        bestDist = dist;
      }
    }
    if (center != null) {
      final wanted = center.index + 1;
      if (_currentPageNumber.value != wanted) {
        _currentPageNumber.value = wanted;
      }
    }
    final nextPath = _nextPath;
    if (nextPath == null || nextPath.isEmpty) return;
    final doc = _currentDocument;
    if (doc == null) return;
    if (maxIndex >= doc.pages.length - 3) {
      _preloadDoc(nextPath);
    }
  }

  final Map<String, PdfDocument> _docCache = {};

  /// 椤甸潰娓叉煋缂撳瓨锛歱ageNumber -> 鍒嗗潡鍥惧儚
  /// 婊氬姩鍥炵湅鏃剁洿鎺ュ鐢紝閬垮厤閲嶆柊娓叉煋瀵艰嚧鍗￠】锛涘垏绔犳椂娓呯┖
  final Map<int, List<ui.Image?>> _pageRenderCache = {};

  /// 鎵撳紑涓殑璇锋眰锛歱ath -> future锛堝悓涓€ path 骞跺彂鍙墦寮€涓€娆★級
  final Map<String, Future<PdfDocument>> _opening = {};

  /// 已输入的 PDF 密码缓存：path -> 密码（切章/重开同文件免重复输入）
  final Map<String, String> _passwordCache = {};
  String? _currentPath;
  String? _nextPath;

  /// 缈婚〉妯″紡锛?=婊戝姩杩炵画婊氬姩 1=鐐瑰嚮缈婚〉
  int _pageMode = 0;

  /// 鎵撳紑/澶嶇敤鏂囨。锛涢鍔犺浇鐨勬枃妗ｇ珛鍗冲鐢紝閬垮厤鍒囩珷绛夊緟
  Future<PdfDocument> _openDoc(String path) async {
    final cached = _docCache[path];
    if (cached != null) return cached;
    final pending = _opening[path];
    if (pending != null) return pending;

    final future = _doOpenDoc(path);
    _opening[path] = future;
    try {
      return await future;
    } finally {
      _opening.remove(path);
    }
  }

  Future<PdfDocument> _doOpenDoc(String path) async {
    // 加载持久化密码缓存（幂等）
    await PdfPasswordCache.load();
    // 加密 PDF：pdfrx 需要密码时调用 passwordProvider，引导用户输入
    var attempts = 0;
    final doc = await PdfDocument.openFile(
      path,
      useProgressiveLoading: true,
      passwordProvider: () async {
        // 会话缓存或持久化缓存命中 → 免输
        final cached = _passwordCache[path] ?? await PdfPasswordCache.get(path);
        if (cached != null && cached.isNotEmpty) {
          _passwordCache[path] = cached;
          return cached;
        }
        if (!mounted) return null;
        attempts++;
        final pwd = await _askPassword(context, path, attempts > 1);
        if (pwd != null && pwd.isNotEmpty) {
          _passwordCache[path] = pwd;
          // 持久化，重进/重启免重复输入
          await PdfPasswordCache.put(path, pwd);
        }
        return pwd; // null 表示用户取消
      },
    );
    // 中等页数文档一次性用快速页尺寸接口读取所有页面宽高，避免滚动中逐页
    // reloadPages 与渲染抢 worker，也避免占位比例不同导致页面高度跳变卡顿。
    if (doc.pages.length <= 2000) {
      try {
        await doc.loadPagesProgressively();
      } catch (e) {
        debugPrint('预加载 PDF 页面尺寸失败: $e');
      }
    }
    _docCache[path] = doc;
    if (_docCache.length > 3) {
      final oldest = _docCache.keys.firstWhere(
        (k) => k != path && k != _currentPath,
        orElse: () => _docCache.keys.first,
      );
      final docToClose = _docCache.remove(oldest);
      docToClose?.dispose();
    }
    return doc;
  }
  /// 弹出密码输入框，返回用户输入的密码；取消返回 null
  Future<String?> _askPassword(
    BuildContext context,
    String path,
    bool isRetry,
  ) {
    final controller = TextEditingController();
    final c = ThemeController().colors;
    return showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        return AlertDialog(
          title: const Text('此 PDF 已加密'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isRetry ? '密码错误，请重新输入' : '请输入密码以打开该 PDF',
                style: TextStyle(fontSize: 13, color: c.secondaryText),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                obscureText: true,
                autofocus: true,
                style: TextStyle(color: c.primaryText),
                decoration: InputDecoration(
                  labelText: 'PDF 密码',
                  hintText: '请输入密码',
                  border: const OutlineInputBorder(),
                ),
                onSubmitted: (value) {
                  if (value.isNotEmpty) Navigator.pop(context, value);
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () {
                final value = controller.text;
                if (value.isNotEmpty) Navigator.pop(context, value);
              },
              child: const Text('确定'),
            ),
          ],
        );
      },
    );
  }

  /// 鍚庡彴棰勫姞杞芥枃妗ｏ紙涓嶇瓑寰咃紝涓嶉樆濉炲叾浠栨枃妗ｆ墦寮€锛?
  void _preloadDoc(String path) {
    if (_docCache.containsKey(path) || _opening.containsKey(path)) return;
    // 静默失败：预加载失败不影响当前阅读
    _openDoc(path).then(
      (_) {},
      onError: (e) {
        debugPrint('预加载 PDF 失败: $e');
      },
    );
  }

  @override
  void didUpdateWidget(covariant _PdfListView oldWidget) {
    super.didUpdateWidget(oldWidget);
    _nextPath = widget.nextPath;
    final newMode = AppConfig().pdfPageMode;
    if (newMode != _pageMode) {
      _pageMode = newMode;
      _tapPageIndex = 0;
    }
    if (oldWidget.chapter.path != widget.chapter.path) {
      _currentPath = widget.chapter.path;
      // 鍒囨崲绔犺妭锛氭竻鐞嗕笂涓€绔犵殑椤甸潰娓叉煋缂撳瓨锛堝浘鍍忕粦瀹氭棫鏂囨。锛?      _disposePageRenderCache();
      // 鍒囨崲绔犺妭鍚庨噸缃偣鍑荤炕椤甸〉鐮?      _tapPageIndex = 0;
      if (_tapPageController.hasClients) {
        _tapPageController.jumpToPage(0);
      }
      // 鍒囨崲绔犺妭鍚庨鍔犺浇涓嬩竴绔犳枃妗ｏ紙缂撳瓨锛岄檷浣庡啀娆″垏绔犲崱椤匡級
      if (widget.nextPath != null && widget.nextPath!.isNotEmpty) {
        _preloadDoc(widget.nextPath!);
      }
    }
  }

  /// 打开全屏缩放查看页（双击进入）
  void _openZoomView(PdfDocument document, int pageNumber) async {
    AppHaptics.lightImpact();
    // 先按需加载该页，确保缩放页拿到的宽高是真实页面尺寸而不是渐进占位尺寸
    try {
      await _ensurePdfPageLoaded(document, pageNumber);
    } catch (_) {
      return;
    }
    if (!mounted) return;
    final cfg = AppConfig();
    final c = ThemeController().colors;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => _PdfPageZoomView(
          document: document,
          pageNumber: pageNumber,
          backgroundColor: c.scaffoldBackground,
          oversample: cfg.pdfOversample,
          maxTileHeight: cfg.pdfTileHeight.toDouble(),
          previewWidth: cfg.pdfPreviewWidth,
          renderConcurrency: cfg.pdfRenderConcurrency,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = ThemeController().colors;
    _currentPath ??= widget.chapter.path;

    return FutureBuilder<PdfDocument?>(
      future: _openDoc(widget.chapter.path),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: Text(
              'PDF 加载失败\n${snapshot.error}',
              style: TextStyle(color: c.secondaryText),
              textAlign: TextAlign.center,
            ),
          );
        }
        final document = snapshot.data;
        if (document == null) {
          return Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                CircularProgressIndicator(color: c.accent),
                const SizedBox(height: 16),
                Text(
                  '正在打开 PDF，请稍候...',
                  style: TextStyle(color: c.secondaryText, fontSize: 14),
                ),
              ],
            ),
          );
        }
        final pageCount = document.pages.length;
        if (pageCount == 0) {
          return Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                CircularProgressIndicator(color: c.accent),
                const SizedBox(height: 16),
                Text(
                  '姝ｅ湪瑙ｆ瀽椤甸潰...',
                  style: TextStyle(color: c.secondaryText, fontSize: 14),
                ),
              ],
            ),
          );
        }
        _currentDocument = document;
        if (!identical(_notifiedDocument, document)) {
          _notifiedDocument = document;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              widget.onDocumentOpened?.call(document);
            }
          });
        }
        if (_pageMode == 1) {
          // ---------- 鐐瑰嚮缈婚〉妯″紡锛氭瘡灞忎竴椤碉紝鐐瑰嚮宸﹀彸鍗婂尯缈婚〉 ----------
          return Stack(
            children: [
              PageView.builder(
                controller: _tapPageController,
                itemCount: pageCount,
                allowImplicitScrolling: true,
                onPageChanged: (index) {
                  _tapPageIndex = index;
                  _currentPageNumber.value = index + 1;
                  // 椤电爜鍙樺寲鏃堕€氱煡鐖剁骇淇濆瓨杩涘害锛堢櫨鍒嗘瘮 = 椤电爜/鎬婚〉鏁帮級
                  widget.onPageChanged?.call(index, pageCount);
                },
                itemBuilder: (context, index) {
                  final cfg = AppConfig();
                  return PdfTiledPageView(
                    document: document,
                    pageNumber: index + 1,
                    backgroundColor: c.scaffoldBackground,
                    scrollListenable: _tapPageController,
                    currentPageListenable: _currentPageNumber,
                    oversample: cfg.pdfOversample,
                    maxTileHeight: cfg.pdfTileHeight.toDouble(),
                    previewWidth: cfg.pdfPreviewWidth,
                    renderConcurrency: cfg.pdfRenderConcurrency,
                    sharedCache: _pageRenderCache,
                  );
                },
              ),
              // 鐐瑰嚮缈婚〉灞傦細宸﹀崐鍖轰笂涓€椤点€佸彸鍗婂尯涓嬩竴椤碉紙杈圭紭璺ㄧ珷鑺傦級
              Positioned.fill(
                child: Row(
                  children: [
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onTap: () {
                          if (_tapPageIndex > 0) {
                            _tapPageController.previousPage(
                              duration: const Duration(milliseconds: 200),
                              curve: Curves.easeInOut,
                            );
                          } else {
                            // 绗竴绔犵涓€椤碉細鍒囦笂涓€绔犲苟婊氬埌搴?                            widget.onPrevChapter?.call();
                          }
                        },
                        onDoubleTap: () =>
                            _openZoomView(document, _tapPageIndex + 1),
                      ),
                    ),
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onTap: () {
                          if (_tapPageIndex < pageCount - 1) {
                            _tapPageController.nextPage(
                              duration: const Duration(milliseconds: 200),
                              curve: Curves.easeInOut,
                            );
                          } else {
                            // 鏈€鍚庝竴椤碉細鍒囦笅涓€绔?                            widget.onNextChapter?.call();
                          }
                        },
                        onDoubleTap: () =>
                            _openZoomView(document, _tapPageIndex + 1),
                      ),
                    ),
                  ],
                ),
              ),
              // 椤电爜鎸囩ず
              Positioned(
                bottom: 12,
                left: 0,
                right: 0,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: c.iconBackground.withValues(alpha: 0.8),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '${_tapPageIndex + 1} / $pageCount',
                      style: TextStyle(fontSize: 12, color: c.secondaryText),
                    ),
                  ),
                ),
              ),
            ],
          );
        }

        return ScrollablePositionedList.builder(
          key: ValueKey(widget.chapter.path),
          itemScrollController: widget.itemScrollController,
          itemPositionsListener: widget.itemPositionsListener,
          scrollOffsetController: widget.scrollOffsetController,
          physics: defaultReaderPhysics(),
          itemCount: pageCount,
          minCacheExtent: 3200,
          itemBuilder: (context, index) {
            final cfg = AppConfig();
            return GestureDetector(
              behavior: HitTestBehavior.translucent,
              onDoubleTap: () => _openZoomView(document, index + 1),
              child: PdfTiledPageView(
                document: document,
                pageNumber: index + 1,
                backgroundColor: c.scaffoldBackground,
                scrollListenable: widget.itemPositionsListener.itemPositions,
                currentPageListenable: _currentPageNumber,
                oversample: cfg.pdfOversample,
                maxTileHeight: cfg.pdfTileHeight.toDouble(),
                previewWidth: cfg.pdfPreviewWidth,
                renderConcurrency: cfg.pdfRenderConcurrency,
                sharedCache: _pageRenderCache,
              ),
            );
          },
        );
      },
    );
  }
}

/// 分块渲染的 PDF 页面
///
/// 解决超高页面（高度 >20000px）整页渲染时被 GPU 纹理上限降采样而模糊的问题。
/// 采用"视口按需渲染"策略（与 pdfrx 官方 PdfViewer 一致）：
/// - 立即渲染一张低清整页预览（快速显示内容）
/// - 监听滚动，只渲染当前视口覆盖区域的高清分块（宽 = 屏幕物理像素 × 超采样）
/// - 分块渲染结果写入页面级共享缓存，滚动回看直接复用，不重新渲染
class PdfTiledPageView extends StatefulWidget {
  final PdfDocument document;
  final int pageNumber; // 1-based
  final Color backgroundColor;

  /// 滚动通知（用于监听滚动/翻页，按需渲染视口内的块）
  final Listenable? scrollListenable;

  /// 当前视口页（1-based），用于预渲染前后相邻页
  final ValueListenable<int>? currentPageListenable;

  /// 超采样倍率：渲染像素 / 屏幕物理像素，1.0 即 1:1 清晰。
  /// 在偏好 → 阅读偏好 → PDF 渲染 中调节。
  /// 想更清晰可调大（如 1.25），代价是渲染更慢、内存更多。
  /// 想更流畅可调小（如 0.8），画面略模糊但滚动更顺。
  final double oversample;

  /// 单块渲染最大高度（像素），低于常见 GPU 纹理上限 4096。
  /// 在偏好 → 阅读偏好 → PDF 渲染 中调节。
  /// 块越小：单块内存越小、渲染越快出第一屏，但块数变多、拼接更频繁。
  /// 块越大：块数少、拼接少，但单块内存大、首块渲染更慢。
  /// 手机 GPU 纹理上限多为 4096 或 8192，不要超过 8192。
  final double maxTileHeight;

  /// 低清预览渲染宽度（像素），仅用于滚动时先快速显示内容。
  /// 在偏好 → 阅读偏好 → PDF 渲染 中调节。
  /// 越大预览越清晰，但首屏等待稍长。
  final double previewWidth;

  /// 分块渲染并发数（同时渲染几块）。
  /// 在偏好 → 阅读偏好 → PDF 渲染 中调节。
  /// 越大滚动越流畅，但 CPU/内存尖峰越高，低端机可能反向变卡。
  final int renderConcurrency;

  /// 页面渲染缓存（pageNumber -> 分块图像），由列表持有，页面销毁不清除
  final Map<int, List<ui.Image?>>? sharedCache;

  /// 渲染倍率：全屏缩放查看时提升分块分辨率（默认 1.0，保持原有清晰度）。
  /// 会限制在 1.0..3.0，且最大渲染宽度限制为 8192px，避免内存暴涨。
  final double renderScale;

  const PdfTiledPageView({
    super.key,
    required this.document,
    required this.pageNumber,
    required this.backgroundColor,
    this.scrollListenable,
    this.currentPageListenable,
    this.oversample = 1.0,
    this.maxTileHeight = 4096,
    this.previewWidth = 480,
    this.renderConcurrency = 2,
    this.sharedCache,
    this.renderScale = 1.0,
  });

  @override
  State<PdfTiledPageView> createState() => _PdfTiledPageViewState();
}

class _PdfTiledPageViewState extends State<PdfTiledPageView> {
  /// 低清整页预览图（立即显示）
  ui.Image? _preview;

  /// 渲染完成的分块图像（按顺序），null 表示对应块尚未渲染完成
  List<ui.Image?>? _tiles;

  /// 页面原始尺寸（PDF 点）
  Size? _pagePointSize;

  /// 渲染全尺寸（像素）
  Size? _renderSize;

  /// 每块的渲染高度
  double _tileHeight = 0;

  /// 待渲染队列（去重）：滚动时按需入队，多个块可并发渲染
  final Set<int> _pendingTiles = {};

  /// 当前视口必须优先渲染的块（滚动时插队到预取块之前）
  final Set<int> _urgentTiles = {};

  /// 正在渲染的块（index -> 本次渲染标记，避免同块重复提交）
  final Map<int, Object> _renderingMarkers = {};

  /// 各块渲染取消令牌：页面销毁/失效时让排队中的 PDFium 渲染快速跳过
  final Map<int, PdfPageRenderCancellationToken> _renderCancels = {};
  PdfPageRenderCancellationToken? _previewCancel;

  /// 当前并发渲染数（上限 = widget.renderConcurrency）
  int _activeRenders = 0;
  int? _sizeLoadRequestId;
  Timer? _prefetchTimer;

  /// 滚动方向预取：视口外前方多预渲染的块数（每块约一屏高）
  static const int _prefetchAhead = 3;

  /// 相邻页预取范围：当前页前后 N 页提前渲染首块，避免连续滚动空白
  static const int _prefetchPageRange = 5;

  /// 上次滚动位置（判断滚动方向用）
  double? _lastPageTop;

  /// 滚动停止定时器：停止滚动一段时间后渲染整页剩余块（空闲填充，滚动时不打扰）
  Timer? _scrollStopTimer;

  /// 滚动停止后等待多久开始全量渲染（ms）
  static const int _scrollStopDelay = 500;

  int _requestId = 0;
  bool _disposed = false;

  /// 记录屏幕方向，方向变化时重算渲染尺寸并重渲染（横竖屏宽度不同）
  Orientation _lastOrientation = Orientation.portrait;

  @override
  void initState() {
    super.initState();
    // 立即设置页面点尺寸（来自 document，无需 MediaQuery），
    // 保证首帧就有正确高度，避免 ListView 从 0 高度突变为全高导致滚动跳动
    _pagePointSize = _getPagePointSize();
    _lastOrientation = MediaQuery.orientationOf(context);
    // 优先使用共享缓存（滚动回看不重新渲染）；未真正加载的页面不能复用占位尺寸缓存
    final pageLoaded = widget.document.pages[widget.pageNumber - 1].isLoaded;
    final cached = pageLoaded ? widget.sharedCache?.remove(widget.pageNumber) : null;
    if (cached != null && cached.isNotEmpty) {
      _tiles = cached;
      _renderSize = _calcRenderSize(_pagePointSize!);
      _tileHeight = _renderSize!.height / _tiles!.length;
      _schedulePostFrameScroll();
    } else {
      _scheduleInit();
    }
    widget.scrollListenable?.addListener(_onScroll);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 横竖屏切换：屏幕宽度变化 → 渲染尺寸需重算（旧块按旧宽度渲染，直接复用会错位/模糊）
    final orientation = MediaQuery.orientationOf(context);
    if (orientation != _lastOrientation) {
      _lastOrientation = orientation;
      _onOrientationChanged();
    }
  }

  /// 方向变化：清空旧块与缓存，按新屏幕宽度重新渲染
  void _onOrientationChanged() {
    _disposeLocalImages();
    _pendingTiles.clear();
    _renderSize = null;
    // 共享缓存中的图像绑定旧方向渲染尺寸，一并清除
    final cache = widget.sharedCache;
    if (cache != null && cache.containsKey(widget.pageNumber)) {
      final removed = cache.remove(widget.pageNumber);
      if (removed != null) {
        for (final img in removed) {
          img?.dispose();
        }
      }
    }
    _scheduleInit();
  }

  Size _getPagePointSize() {
    final page = widget.document.pages[widget.pageNumber - 1];
    return Size(page.width.toDouble(), page.height.toDouble());
  }

  Size _calcRenderSize(Size pointSize) {
    final query = MediaQuery.of(context);
    // 渲染宽度 = 屏幕物理宽度 × 超采样 × 缩放倍率，保证 1:1 像素清晰
    final renderScale = widget.renderScale.clamp(1.0, 3.0);
    var targetWidth =
        (query.size.width *
                query.devicePixelRatio *
                widget.oversample *
                renderScale)
            .ceilToDouble();
    // 放大查看时限制最大渲染宽度，避免超大内存占用；默认 1.0 行为不变
    if (renderScale > 1.0 && targetWidth > 8192) {
      targetWidth = 8192;
    }
    final scale = targetWidth / pointSize.width;
    return Size(targetWidth, (pointSize.height * scale).ceilToDouble());
  }

  @override
  void didUpdateWidget(covariant PdfTiledPageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final pageChanged =
        oldWidget.document != widget.document ||
        oldWidget.pageNumber != widget.pageNumber;
    final scaleChanged = oldWidget.renderScale != widget.renderScale;
    // 渐进加载占位页尺寸不准：页面真正加载后尺寸会变化，必须刷新布局与渲染
    final currentPage = widget.document.pages[widget.pageNumber - 1];
    final currentSize = Size(
      currentPage.width.toDouble(),
      currentPage.height.toDouble(),
    );
    final pageSizeChanged =
        currentPage.isLoaded &&
        (_pagePointSize == null ||
            (_pagePointSize!.width - currentSize.width).abs() > 0.01 ||
            (_pagePointSize!.height - currentSize.height).abs() > 0.01);
    final invalidateCache = scaleChanged || pageSizeChanged;
    if (pageChanged || invalidateCache) {
      _requestId++;
      _cancelPendingRenders();
      _disposeLocalImages();
      if (invalidateCache) {
        // 渲染倍率或页面真实尺寸变化：旧分块分辨率/比例失效，清理缓存后重新渲染
        final cache = widget.sharedCache;
        if (cache != null) {
          final removed = cache.remove(widget.pageNumber);
          if (removed != null) {
            for (final img in removed) {
              img?.dispose();
            }
          }
        }
        _renderSize = null;
        _tiles = null;
      }
      // 先设置点尺寸，避免切章瞬间高度为 0 导致滚动跳动
      _pagePointSize = _getPagePointSize();
      final cached = invalidateCache
          ? null
          : widget.sharedCache?.remove(widget.pageNumber);
      if (cached != null && cached.isNotEmpty) {
        _tiles = cached;
        _renderSize = _calcRenderSize(_pagePointSize!);
        _tileHeight = _renderSize!.height / _tiles!.length;
        _schedulePostFrameScroll();
      } else {
        _scheduleInit();
      }
    }
    if (oldWidget.scrollListenable != widget.scrollListenable) {
      oldWidget.scrollListenable?.removeListener(_onScroll);
      widget.scrollListenable?.addListener(_onScroll);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _requestId++;
    _scrollStopTimer?.cancel();
    _scrollStopTimer = null;
    _prefetchTimer?.cancel();
    _prefetchTimer = null;
    widget.scrollListenable?.removeListener(_onScroll);
    _cancelPendingRenders();
    _storeTilesToSharedCache();
    _disposeLocalImages();
    super.dispose();
  }

  void _cancelPendingRenders() {
    final previewCancel = _previewCancel;
    _previewCancel = null;
    previewCancel?.cancel();
    for (final token in _renderCancels.values) {
      token.cancel();
    }
    _renderCancels.clear();
    _pendingTiles.clear();
    _urgentTiles.clear();
    _renderingMarkers.clear();
  }

  void _disposeLocalImages() {
    final previewCancel = _previewCancel;
    _previewCancel = null;
    previewCancel?.cancel();
    _preview?.dispose();
    _preview = null;
    final tiles = _tiles;
    _tiles = null;
    // 共享缓存中的图像由缓存持有，不在此释放
    if (tiles != null && widget.sharedCache?[widget.pageNumber] != tiles) {
      for (final img in tiles) {
        img?.dispose();
      }
    }
  }

  /// 页面销毁时把已渲染分块交给共享缓存，回看时直接复用；按页数和字节预算 LRU 淘汰。
  void _storeTilesToSharedCache() {
    final tiles = _tiles;
    final cache = widget.sharedCache;
    if (tiles == null || tiles.isEmpty || cache == null) return;
    var hasImage = false;
    for (final img in tiles) {
      if (img != null) {
        hasImage = true;
        break;
      }
    }
    if (!hasImage) return;
    cache.remove(widget.pageNumber);
    cache[widget.pageNumber] = tiles;
    _tiles = null;
    _trimSharedCache(cache);
  }

  static int _tilesBytes(List<ui.Image?> tiles) {
    var bytes = 0;
    for (final img in tiles) {
      if (img != null) bytes += img.width * img.height * 4;
    }
    return bytes;
  }

  static void _trimSharedCache(Map<int, List<ui.Image?>> cache) {
    const maxPages = 6;
    const maxBytes = 128 * 1024 * 1024;
    var total = 0;
    for (final tiles in cache.values) {
      total += _tilesBytes(tiles);
    }
    while (cache.length > 1 && (cache.length > maxPages || total > maxBytes)) {
      final oldestKey = cache.keys.first;
      final removed = cache.remove(oldestKey);
      if (removed != null) {
        total -= _tilesBytes(removed);
        for (final img in removed) {
          img?.dispose();
        }
      }
    }
  }

  void _schedulePostFrameScroll() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_disposed || !mounted) return;
      _onScroll();
    });
  }

  void _scheduleInit() {
    final requestId = ++_requestId;
    _sizeLoadRequestId = null;
    _cancelPendingRenders();
    _prefetchTimer?.cancel();
    _prefetchTimer = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_disposed || requestId != _requestId) return;
      _initRender(requestId);
    });
  }

  /// 仅对视口内或相邻预取页读取真实尺寸；避免缓存区大量页面同时触发 reloadPages 阻塞渲染。
  void _maybeSchedulePageSizeLoad(int requestId) {
    final page = widget.document.pages[widget.pageNumber - 1];
    if (page.isLoaded || _sizeLoadRequestId == requestId) return;
    _sizeLoadRequestId = requestId;
    unawaited(
      Future<void>.delayed(const Duration(milliseconds: 16), () {
        if (_disposed || requestId != _requestId) return;
        unawaited(
          _loadRealPageSize(requestId).then((_) {
            if (_disposed || requestId != _requestId) return;
            // 尺寸未变化时不会走 _scheduleInit，这里补一次调度以继续渲染/预取
            _onScroll();
          }),
        );
      }),
    );
  }

  ({double top, double bottom, double screenH})? _pageRect() {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    final top = box.localToGlobal(Offset.zero).dy;
    return (
      top: top,
      bottom: top + box.size.height,
      screenH: MediaQuery.of(context).size.height,
    );
  }

  Future<void> _initRender(int requestId) async {
    final page = widget.document.pages[widget.pageNumber - 1];
    final pointSize = Size(page.width.toDouble(), page.height.toDouble());
    final previousPointSize = _pagePointSize;
    final sizeChanged =
        previousPointSize == null ||
        (previousPointSize.width - pointSize.width).abs() > 0.01 ||
        (previousPointSize.height - pointSize.height).abs() > 0.01;
    if (sizeChanged) {
      _disposeLocalImages();
      final cache = widget.sharedCache;
      if (cache != null) {
        final removed = cache.remove(widget.pageNumber);
        if (removed != null) {
          for (final img in removed) {
            img?.dispose();
          }
        }
      }
      _pendingTiles.clear();
      _pagePointSize = pointSize;
      _renderSize = null;
      _tiles = null;
      if (mounted) setState(() {});
    } else {
      _pagePointSize = pointSize;
    }

    final renderSize = _calcRenderSize(pointSize);
    _renderSize = renderSize;
    final tileCount = (renderSize.height / widget.maxTileHeight).ceil().clamp(
      1,
      500,
    );
    _tileHeight = renderSize.height / tileCount;
    _tiles = List<ui.Image?>.filled(tileCount, null);
    if (mounted) setState(() {});

    // 视口内的长页先请求高清分块（优先保障当前画面），仅中等长度页面补低清整页预览；
    // 超长页面整页预览会拖慢首块渲染，直接依赖分块预取。
    _onScroll();
    final pageNow = widget.document.pages[widget.pageNumber - 1];
    final rect = _pageRect();
    final nearViewport =
        rect != null &&
        rect.bottom > -200 &&
        rect.top < rect.screenH + 200;
    if (pageNow.isLoaded &&
        tileCount > 1 &&
        tileCount <= 4 &&
        nearViewport) {
      unawaited(_renderPreview(requestId, pointSize));
    }
  }

  Future<void> _renderPreview(int requestId, Size pointSize) async {
    final page = widget.document.pages[widget.pageNumber - 1];
    final previewHeight =
        (pointSize.height * widget.previewWidth / pointSize.width).ceil().clamp(
          1,
          (widget.maxTileHeight * 4).round(),
        );
    final token = page.createCancellationToken();
    final previous = _previewCancel;
    _previewCancel = token;
    if (previous != null) previous.cancel();
    try {
      final preview = await _PdfRenderScheduler.instance.schedule(
        urgent: false,
        token: token,
        task: () => page.render(
          fullWidth: widget.previewWidth,
          fullHeight: previewHeight.toDouble(),
          backgroundColor: 0xFFFFFFFF,
          cancellationToken: token,
        ),
      );
      if (_disposed || requestId != _requestId) {
        preview?.dispose();
        return;
      }
      if (preview != null) {
        final img = await preview.createImage();
        preview.dispose();
        if (_disposed || requestId != _requestId) {
          img.dispose();
          return;
        }
        if (mounted) {
          setState(() {
            _preview = img;
          });
        }
      }
    } finally {
      if (identical(_previewCancel, token)) _previewCancel = null;
    }
  }

  /// 异步加载真实页面尺寸（不阻塞首屏渲染）；尺寸变化时再重新布局和渲染。
  Future<void> _loadRealPageSize(int requestId) async {
    try {
      final loaded = await _ensurePdfPageLoaded(
        widget.document,
        widget.pageNumber,
      );
      if (_disposed || requestId != _requestId) return;
      final newSize = Size(loaded.width.toDouble(), loaded.height.toDouble());
      final oldSize = _pagePointSize;
      if (oldSize != null &&
          (oldSize.width - newSize.width).abs() <= 0.01 &&
          (oldSize.height - newSize.height).abs() <= 0.01) {
        return;
      }
      _disposeLocalImages();
      final cache = widget.sharedCache;
      if (cache != null) {
        final removed = cache.remove(widget.pageNumber);
        if (removed != null) {
          for (final img in removed) {
            img?.dispose();
          }
        }
      }
      _pendingTiles.clear();
      _urgentTiles.clear();
      _pagePointSize = newSize;
      _renderSize = null;
      _tiles = null;
      if (mounted) setState(() {});
      _scheduleInit();
    } catch (e) {
      debugPrint('按需加载 PDF 页面失败: $e');
    }
  }

  /// 滚动回调：渲染当前视口覆盖区域的分块 + 按滚动方向预取前方块
  void _onScroll() {
    if (_disposed || _tiles == null || _renderSize == null) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;

    final top = box.localToGlobal(Offset.zero).dy; // 页面顶部在屏幕中的位置
    final bottom = top + box.size.height;
    final screenH = MediaQuery.of(context).size.height;

    // 页面可见区域（相对页面顶部）
    final visTop = top < 0 ? -top : 0.0;
    final visBottom = bottom > screenH
        ? box.size.height - (bottom - screenH)
        : box.size.height;
    if (visBottom <= visTop) {
      final current = widget.currentPageListenable?.value;
      if (current != null) {
        final distance = (widget.pageNumber - current).abs();
        if (distance > 0 && distance <= _prefetchPageRange) {
          _scheduleOffscreenPrefetch();
        } else if (distance > _prefetchPageRange) {
          _cancelOffscreenPrefetch();
        }
      }
      return;
    }
    _prefetchTimer?.cancel();
    _prefetchTimer = null;

    // 换算到渲染像素坐标
    final scaleY = _renderSize!.height / box.size.height;
    final startTile = (visTop * scaleY / _tileHeight).floor().clamp(
      0,
      _tiles!.length - 1,
    );
    final endTile = (visBottom * scaleY / _tileHeight).ceil().clamp(
      0,
      _tiles!.length - 1,
    );

    // 判断滚动方向：向下滚动预取下方块，向上滚动预取上方块
    final scrollingDown = _lastPageTop == null || top <= _lastPageTop!;
    _lastPageTop = top;

    // 真实页面尺寸在后台加载；未加载真实尺寸前不渲染，避免按占位比例渲染后重排重复工作。
    final page = widget.document.pages[widget.pageNumber - 1];
    if (!page.isLoaded) {
      _maybeSchedulePageSizeLoad(_requestId);
      return;
    }

    // 可见块优先渲染，滚动方向前方的预取块放入普通队列
    for (var i = startTile; i <= endTile; i++) {
      _requestTile(i, urgent: true);
    }
    if (scrollingDown) {
      final prefetchEnd = (endTile + _prefetchAhead).clamp(
        0,
        _tiles!.length - 1,
      );
      for (var i = endTile + 1; i <= prefetchEnd; i++) {
        _requestTile(i);
      }
    } else {
      final prefetchStart = (startTile - _prefetchAhead).clamp(
        0,
        _tiles!.length - 1,
      );
      for (var i = prefetchStart; i < startTile; i++) {
        _requestTile(i);
      }
    }

    // 重置停止定时器：滚动停止 _scrollStopDelay 后渲染整页剩余块
    _scrollStopTimer?.cancel();
    _scrollStopTimer = Timer(
      const Duration(milliseconds: _scrollStopDelay),
      _renderRemainingTiles,
    );
  }

  /// 离当前页较远且已离开预取窗口时，取消排队中的预取渲染，给可见页让路。
  void _cancelOffscreenPrefetch() {
    _prefetchTimer?.cancel();
    _prefetchTimer = null;
    if (_pendingTiles.isEmpty &&
        _urgentTiles.isEmpty &&
        _renderingMarkers.isEmpty &&
        _renderCancels.isEmpty &&
        _previewCancel == null) {
      return;
    }
    _cancelPendingRenders();
  }

  /// 空闲时预渲染当前页前后 N 页的首块，避免连续滚动时出现空白等待。
  void _scheduleOffscreenPrefetch() {
    if (_disposed || _prefetchTimer != null) return;
    _prefetchTimer = Timer(const Duration(milliseconds: 50), () {
      _prefetchTimer = null;
      if (_disposed || _tiles == null || _renderSize == null) return;
      final rect = _pageRect();
      if (rect == null) return;
      if (rect.bottom > 0 && rect.top < rect.screenH) return;
      final current = widget.currentPageListenable?.value;
      if (current == null ||
          widget.pageNumber == current ||
          (widget.pageNumber - current).abs() > _prefetchPageRange) {
        return;
      }
      final page = widget.document.pages[widget.pageNumber - 1];
      if (!page.isLoaded) {
        _maybeSchedulePageSizeLoad(_requestId);
        return;
      }
      if (_tiles!.isNotEmpty && _tiles![0] != null) return;
      if (_renderingMarkers.containsKey(0)) return;
      _requestTile(0);
    });
  }

  /// 滚动停止后：小页面补齐全部分块；超长页面不做全量渲染，避免抢占下一屏渲染。
  void _renderRemainingTiles() {
    if (_disposed || _tiles == null) return;
    if (_tiles!.length > 4) return;
    final rect = _pageRect();
    if (rect == null || rect.bottom <= 0 || rect.top >= rect.screenH) return;
    for (var i = 0; i < _tiles!.length; i++) {
      _requestTile(i);
    }
  }

  void _requestTile(int index, {bool urgent = false}) {
    if (_disposed || index < 0 || index >= _tiles!.length) return;
    if (_tiles![index] != null) return; // 已渲染
    if (_renderingMarkers.containsKey(index)) {
      // 该块已经在队列里/正在渲染，若变为可见块则提升全局调度优先级
      if (urgent) _PdfRenderScheduler.instance.promote(_renderCancels[index]);
      return;
    }
    if (urgent) {
      _pendingTiles.remove(index);
      _urgentTiles.add(index);
    } else if (!_urgentTiles.contains(index)) {
      _pendingTiles.add(index);
    }
    _drainQueue();
  }

  /// 并发渲染队列：可见块优先，最多同时渲染 widget.renderConcurrency 块
  Future<void> _drainQueue() async {
    if (_disposed || _activeRenders >= widget.renderConcurrency) return;
    while (_urgentTiles.isNotEmpty || _pendingTiles.isNotEmpty) {
      if (_disposed) return;
      int index;
      final urgent = _urgentTiles.isNotEmpty;
      if (urgent) {
        index = _urgentTiles.first;
        _urgentTiles.remove(index);
      } else {
        index = _pendingTiles.first;
        _pendingTiles.remove(index);
      }
      if (_tiles![index] != null) continue; // 可能已被其他路径渲染
      if (_renderingMarkers.containsKey(index)) continue;
      final marker = Object();
      _renderingMarkers[index] = marker;
      _activeRenders++;
      try {
        await _renderTile(index, urgent: urgent);
      } finally {
        _activeRenders--;
        if (identical(_renderingMarkers[index], marker)) {
          _renderingMarkers.remove(index);
        }
      }
    }
  }

  Future<void> _renderTile(int index, {bool urgent = false}) async {
    final requestId = _requestId;
    final page = widget.document.pages[widget.pageNumber - 1];
    final renderSize = _renderSize!;
    final y = (index * _tileHeight).round();
    final h =
        (index == _tiles!.length - 1 ? renderSize.height - y : _tileHeight)
            .round();
    if (h <= 0) return;

    final token = page.createCancellationToken();
    _renderCancels[index] = token;
    try {
      final tile = await _PdfRenderScheduler.instance.schedule(
        urgent: urgent,
        token: token,
        task: () => page.render(
          x: 0,
          y: y,
          width: renderSize.width.round(),
          height: h,
          fullWidth: renderSize.width,
          fullHeight: renderSize.height,
          backgroundColor: 0xFFFFFFFF,
          cancellationToken: token,
        ),
      );
      if (_disposed || requestId != _requestId) {
        tile?.dispose();
        return;
      }
      if (tile == null) return;
      final image = await tile.createImage();
      tile.dispose();
      if (_disposed || requestId != _requestId) {
        image.dispose();
        return;
      }
      if (mounted) {
        setState(() {
          _tiles![index] = image;
        });
      }
    } finally {
      if (identical(_renderCancels[index], token)) {
        _renderCancels.remove(index);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final pointSize = _pagePointSize;
    if (pointSize == null) {
      return const SizedBox.shrink();
    }

    // 页面按宽度贴合屏幕，高度按比例
    return AspectRatio(
      aspectRatio: pointSize.width / pointSize.height,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final renderSize = _renderSize;
          if (renderSize == null) {
            // 渲染参数未就绪（缓存命中时已设置，未命中时首帧短暂空白）
            return Container(color: widget.backgroundColor);
          }
          // 分块列：已渲染的块显示高清图，未渲染的显示低清预览或背景
          return Stack(
            fit: StackFit.expand,
            children: [
              // 低清预览作为底层（滚动时新块未渲染前不空白）
              if (_preview != null)
                RawImage(
                  image: _preview!,
                  fit: BoxFit.fitWidth,
                  alignment: Alignment.topCenter,
                  filterQuality: FilterQuality.low,
                )
              else
                Container(color: widget.backgroundColor),
              // 高清分块覆盖层：每块独立 RepaintBoundary，
              // 单块渲染完成 setState 时只重绘该块，避免整页重绘抖动
              Column(
                children: [
                  for (var i = 0; i < _tiles!.length; i++)
                    Expanded(
                      flex: _tileFlex(i, renderSize),
                      child: RepaintBoundary(
                        child: _tiles![i] != null
                            ? RawImage(
                                image: _tiles![i]!,
                                fit: BoxFit.cover,
                                filterQuality: FilterQuality.low,
                                width: double.infinity,
                                height: double.infinity,
                              )
                            : const SizedBox.shrink(),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  int _tileFlex(int index, Size renderSize) {
    final y = (index * _tileHeight).round();
    if (index == _tiles!.length - 1) {
      return (renderSize.height - y).round().clamp(1, 999999);
    }
    return _tileHeight.round().clamp(1, 999999);
  }
}

/// 全屏缩放查看页：双指缩放 / 拖动平移 / 双击放大还原
class _PdfPageZoomView extends StatefulWidget {
  final PdfDocument document;
  final int pageNumber; // 1-based
  final Color backgroundColor;
  final double oversample;
  final double maxTileHeight;
  final double previewWidth;
  final int renderConcurrency;

  const _PdfPageZoomView({
    required this.document,
    required this.pageNumber,
    required this.backgroundColor,
    required this.oversample,
    required this.maxTileHeight,
    required this.previewWidth,
    required this.renderConcurrency,
  });

  @override
  State<_PdfPageZoomView> createState() => _PdfPageZoomViewState();
}

class _PdfPageZoomViewState extends State<_PdfPageZoomView> {
  /// 局部滚动控制器：缩放页无外层滚动，仅满足 PdfTiledPageView 接口
  final ScrollController _scrollController = ScrollController();

  /// 缩放变换控制器：双击放大/还原与双指缩放/拖动平移共用
  final TransformationController _transformationController =
      TransformationController();

  /// 缩放页私有分块缓存（与主页面缓存隔离，退出时统一释放）
  final Map<int, List<ui.Image?>> _zoomImageCache = {};

  /// 双击放大倍率
  static const double _doubleTapScale = 2.5;

  Offset _doubleTapPosition = Offset.zero;

  @override
  void dispose() {
    _scrollController.dispose();
    _transformationController.dispose();
    for (final tiles in _zoomImageCache.values) {
      for (final img in tiles) {
        img?.dispose();
      }
    }
    _zoomImageCache.clear();
    super.dispose();
  }

  void _handleDoubleTap() {
    final controller = _transformationController;
    final currentScale = controller.value.getMaxScaleOnAxis();
    if (currentScale > 1.01) {
      // 还原到原始大小（同时清除平移）
      controller.value = Matrix4.identity();
      return;
    }
    // 以双击位置为中心放大：screen = scale * p + t，保持 p = focal 映射到 focal
    final focal = _doubleTapPosition;
    controller.value = Matrix4.identity()
      ..translateByDouble(
        focal.dx * (1 - _doubleTapScale),
        focal.dy * (1 - _doubleTapScale),
        0,
        1,
      )
      ..scaleByDouble(_doubleTapScale, _doubleTapScale, 1, 1);
  }

  @override
  Widget build(BuildContext context) {
    final page = widget.document.pages[widget.pageNumber - 1];
    final pageWidth = page.width.toDouble();
    final pageHeight = page.height.toDouble();
    final screenWidth = MediaQuery.of(context).size.width;
    final displayHeight = pageWidth > 0
        ? screenWidth * pageHeight / pageWidth
        : screenWidth;

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onDoubleTapDown: (details) {
                _doubleTapPosition = details.localPosition;
              },
              onDoubleTap: _handleDoubleTap,
              child: InteractiveViewer(
                transformationController: _transformationController,
                minScale: 1.0,
                maxScale: 5.0,
                boundaryMargin: const EdgeInsets.all(80),
                panEnabled: true,
                scaleEnabled: true,
                constrained: false,
                alignment: Alignment.topCenter,
                child: SizedBox(
                  width: screenWidth,
                  height: displayHeight,
                  child: PdfTiledPageView(
                    document: widget.document,
                    pageNumber: widget.pageNumber,
                    backgroundColor: widget.backgroundColor,
                    scrollListenable: _scrollController,
                    oversample: widget.oversample,
                    maxTileHeight: widget.maxTileHeight,
                    previewWidth: widget.previewWidth,
                    renderConcurrency: widget.renderConcurrency,
                    renderScale: 2.5,
                    sharedCache: _zoomImageCache,
                  ),
                ),
              ),
            ),
          ),
          SafeArea(
            child: Align(
              alignment: Alignment.topRight,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Material(
                  color: Colors.black54,
                  shape: const CircleBorder(),
                  child: IconButton(
                    icon: const Icon(Icons.close, color: Colors.white),
                    tooltip: '关闭',
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ),
              ),
            ),
          ),
          SafeArea(
            child: Align(
              alignment: Alignment.bottomCenter,
              child: IgnorePointer(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    '双击放大/还原 · 双指缩放 · 拖动平移',
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
