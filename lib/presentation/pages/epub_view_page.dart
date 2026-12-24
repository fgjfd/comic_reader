import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import '../../core/utils/reader_scroll_physics.dart';
import '../../core/models/comic_model.dart';
import '../../core/utils/comic_manager.dart';
import '../../core/utils/app_config.dart';
import '../../core/utils/bookmark_manager.dart';
import '../../core/themes/theme_controller.dart';

/// EPUB 电子书阅读页
///
/// 单章滚动 + 点击上一章/下一章切换：
/// - 每章一个独立滚动视图，底部浮动栏"上一章/下一章"切换
/// - 顶栏只显示当前章节标题
/// - 点击正文切换沉浸模式（顶栏/底栏显隐）
/// - 书签：记录章节 + 章节内滚动百分比，点击定位
/// - 阅读进度记忆（章节 + 章节内滚动百分比）
class EpubViewPage extends StatefulWidget {
  final Comic comic;
  final int initialChapterIndex;
  final int initialScrollPercent;

  const EpubViewPage({
    super.key,
    required this.comic,
    this.initialChapterIndex = 0,
    this.initialScrollPercent = 0,
  });

  @override
  State<EpubViewPage> createState() => _EpubViewPageState();
}

class _EpubViewPageState extends State<EpubViewPage> {
  final ComicManager comicManager = ComicManager();
  final AppConfig _appConfig = AppConfig();
  double _chapterSwipeDx = 0;
  final ThemeController _themeController = ThemeController();
  final BookmarkManager _bookmarkManager = BookmarkManager();

  final ScrollController _scrollController = ScrollController();
  Timer? _progressDebounce;

  /// 字号/行距设置防抖：拖动滑条时延迟应用，
  /// 避免每次 onChanged 都触发 HtmlWidget 全量重建（textStyle 在 rebuildTriggers 中）
  Timer? _styleDebounce;

  /// 顶栏/底栏显隐状态：用 ValueNotifier 隔离，
  /// 点击/滚动切换时不重建正文（HtmlWidget 构建成本高，避免卡顿）
  final ValueNotifier<bool> _showChrome = ValueNotifier(true);
  List<Bookmark> _bookmarks = [];

  /// 当前章节索引（顶栏标题用，切章时更新）
  late int _currentChapterIndex;

  /// 待恢复的滚动百分比（书签定位用）
  int _pendingScrollPercent = 0;

  /// 记录屏幕方向：横竖屏切换后布局重排，按百分比恢复位置避免偏移
  Orientation _lastOrientation = Orientation.portrait;

  /// 当前章节 HTML 与加载状态
  String _html = '';
  bool _loading = true;
  bool _scrollRestored = false;

  /// 程序化跳转期间抑制进度保存（恢复/校准/切章不污染保存值）
  bool _suppressScrollSave = false;

  /// 章节 HTML 缓存（切章时秒开）
  final Map<int, String> _htmlCache = {};
  final Set<int> _loadingChapters = {};

  double get _fontSize => _appConfig.epubFontSize;
  double get _lineHeight => _appConfig.epubLineHeight;

  /// 电子书正文字体族（null = 跟随系统默认）
  String? get _epubFontFamily => _appConfig.epubFontFamily;

  List<Chapter> get _chapters => widget.comic.chapters;

  @override
  void initState() {
    super.initState();
    _currentChapterIndex = widget.initialChapterIndex.clamp(
      0,
      _chapters.length - 1,
    );
    _scrollController.addListener(_onScroll);
    _themeController.addListener(_onThemeChanged);
    _loadBookmarks();
    _loadChapter();
    // 预取相邻章节
    _prefetchChapters(_currentChapterIndex);
  }

  @override
  void dispose() {
    _progressDebounce?.cancel();
    _styleDebounce?.cancel();
    _scrollController.removeListener(_onScroll);
    _themeController.removeListener(_onThemeChanged);
    _showChrome.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  /// 返回前等待进度/自动书签保存完成，确保详情页"最近阅读"及时更新
  Future<void> _onExit() async {
    await _saveProgress();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 横竖屏切换：布局宽度变化导致滚动像素位置失效，
    // 记录当前百分比，等新布局就绪后恢复，避免位置偏移
    final orientation = MediaQuery.orientationOf(context);
    if (orientation != _lastOrientation) {
      _lastOrientation = orientation;
      final pos = _scrollController.hasClients
          ? _scrollController.position
          : null;
      if (pos != null && pos.hasContentDimensions) {
        final maxExtent = pos.maxScrollExtent;
        if (maxExtent > 0) {
          _pendingScrollPercent = (pos.pixels / maxExtent * 100).round().clamp(
            0,
            100,
          );
        }
      }
      // 等新布局就绪后按百分比恢复
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _pendingScrollPercent <= 0) return;
        Future.delayed(const Duration(milliseconds: 150), () {
          _restoreScroll(_pendingScrollPercent);
        });
      });
    }
  }

  void _onThemeChanged() {
    if (mounted) setState(() {});
  }

  void _onScroll() {
    // 程序化跳转（恢复/校准/切章）期间不保存进度，避免把中间值存进去
    if (_suppressScrollSave) return;
    _progressDebounce?.cancel();
    _progressDebounce = Timer(const Duration(milliseconds: 800), _saveProgress);
  }

  /// 程序化跳转：跳转期间抑制进度保存（跳转触发的滚动事件不写入进度）
  void _jumpTo(double px) {
    if (!_scrollController.hasClients) return;
    _suppressScrollSave = true;
    _scrollController.jumpTo(px);
    // 跳转后的滚动事件集中在短时间内，延迟释放抑制标志
    Future.delayed(const Duration(milliseconds: 200), () {
      _suppressScrollSave = false;
    });
  }

  /// 保存进度：chapter 存章节号，image 存 0-100 章节内滚动百分比
  Future<void> _saveProgress() async {
    if (!mounted) return;
    final chapterNumber = _chapters[_currentChapterIndex].number;
    int percent = 0;
    final pos = _scrollController.hasClients
        ? _scrollController.position
        : null;
    if (pos != null && pos.hasContentDimensions && pos.maxScrollExtent > 0) {
      percent = (pos.pixels / pos.maxScrollExtent * 100).round().clamp(0, 100);
    } else if (_pendingScrollPercent > 0) {
      // 内容尚未就绪（切章后立即返回）：保存目标百分比，确保自动书签更新到该章节
      percent = _pendingScrollPercent.clamp(0, 100);
    }
    await comicManager.saveReadingProgress(
      widget.comic.name,
      chapterNumber,
      percent,
    );
    // 同步保存自动书签（最近阅读），供详情页"最近阅读"显示
    await _bookmarkManager.saveBookmark(
      widget.comic.name,
      Bookmark(
        chapterNumber: chapterNumber,
        imagePosition: percent,
        name: '最近阅读: 第 $chapterNumber 章 - $percent%',
        createdAt: DateTime.now(),
        isAuto: true,
      ),
    );
  }

  /// 加载当前章节 HTML（带缓存）
  ///
  /// 优化：缓存命中时不显示 loading（无 spinner 闪烁与内容跳变）；
  /// 未命中时保留旧内容显示，新内容就绪后直接替换（避免白屏卡顿感）
  Future<void> _loadChapter() async {
    final index = _currentChapterIndex;
    final cached = _htmlCache[index];
    if (cached != null) {
      // 缓存命中：直接切换，不触发 loading 状态
      setState(() {
        _html = cached;
        _loading = false;
        _scrollRestored = false;
      });
      _restoreAfterLoad(index);
      return;
    }

    // 未命中：保留当前内容，后台加载后替换
    final html = await _loadChapterHtml(index);
    if (!mounted || index != _currentChapterIndex) return;
    setState(() {
      _html = html;
      _loading = false;
      _scrollRestored = false;
    });
    _restoreAfterLoad(index);
  }

  /// 内容就绪后恢复滚动位置（进入/书签定位时）
  void _restoreAfterLoad(int index) {
    final restorePercent = _pendingScrollPercent > 0
        ? _pendingScrollPercent
        : (widget.initialScrollPercent > 0 &&
              index == widget.initialChapterIndex)
        ? widget.initialScrollPercent
        : 0;
    if (restorePercent <= 0) return;
    // RenderMode.listView 惰性构建下内容尺寸可能稍后才就绪，轮询等待
    var attempts = 0;
    void tryRestore() {
      if (!mounted) return;
      if (_scrollController.hasClients &&
          _scrollController.position.hasContentDimensions) {
        _restoreScroll(restorePercent);
        return;
      }
      attempts++;
      if (attempts < 30) {
        Future.delayed(const Duration(milliseconds: 100), tryRestore);
      }
    }

    Future.delayed(const Duration(milliseconds: 100), tryRestore);
  }

  /// 惰性加载章节 HTML（带缓存 + 预取相邻章节）
  Future<String> _loadChapterHtml(int index) async {
    final cached = _htmlCache[index];
    if (cached != null) return cached;
    if (_loadingChapters.contains(index)) {
      // 该章节正在预取（后台读文件）：轮询等待预取完成，
      // 避免预取未结束时返回空字符串导致空白页
      for (var i = 0; i < 60; i++) {
        await Future.delayed(const Duration(milliseconds: 50));
        final ready = _htmlCache[index];
        if (ready != null) return ready;
        if (!_loadingChapters.contains(index)) break; // 预取已结束
      }
      return _htmlCache[index] ?? _fallbackHtml(index);
    }
    _loadingChapters.add(index);
    try {
      final file = File(_chapters[index].path);
      String html = '';
      if (await file.exists()) {
        html = await file.readAsString();
      }
      if (html.trim().isEmpty) {
        html = _fallbackHtml(index);
      }
      _htmlCache[index] = _cleanHtml(html);
      _prefetchChapters(index);
      return _htmlCache[index]!;
    } finally {
      _loadingChapters.remove(index);
    }
  }

  /// 清理 HTML 中的多余空格：
  /// - 标题标签（h1-h6）内的前导/尾部空白
  /// - 段落标签内的前导/尾部空白（部分 EPUB 排版留白过多）
  String _cleanHtml(String html) {
    // 标题标签内去前导/尾部空白：<h3>  第一章  </h3> -> <h3>第一章</h3>
    var cleaned = html.replaceAllMapped(
      RegExp(
        r'(<h[1-6][^>]*>)\s*([\s\S]*?)\s*(</h[1-6]>)',
        caseSensitive: false,
      ),
      (match) => '${match.group(1)}${match.group(2)!.trim()}${match.group(3)}',
    );
    // 段落标签内去前导空白（保留尾部换行相关结构）：<p>  正文 -> <p>正文
    cleaned = cleaned.replaceAllMapped(
      RegExp(r'(<p[^>]*>)\s+', caseSensitive: false),
      (match) => match.group(1)!,
    );
    return cleaned;
  }

  String _fallbackHtml(int index) {
    return '<h3>${_chapters[index].title ?? '第 ${_chapters[index].number} 章'}</h3>';
  }

  /// 预取相邻章节 HTML（数量由设置控制：-1 全部，0 不预存，N 前后各 N 章）
  void _prefetchChapters(int index) {
    final prefetchCount = _appConfig.epubPrefetchChapters;
    if (prefetchCount == 0) return;

    final indices = <int>[];
    if (prefetchCount < 0) {
      for (var i = 0; i < _chapters.length; i++) {
        indices.add(i);
      }
    } else {
      for (var d = 1; d <= prefetchCount; d++) {
        indices.add(index - d);
        indices.add(index + d);
      }
    }

    for (final i in indices) {
      if (i < 0 || i >= _chapters.length) continue;
      if (_htmlCache.containsKey(i) || _loadingChapters.contains(i)) continue;
      _loadingChapters.add(i);
      Future(() async {
        try {
          final file = File(_chapters[i].path);
          if (await file.exists()) {
            final html = await file.readAsString();
            _htmlCache[i] = html.trim().isEmpty
                ? _fallbackHtml(i)
                : _cleanHtml(html);
          } else {
            _htmlCache[i] = _fallbackHtml(i);
          }
        } catch (e) {
        } finally {
          _loadingChapters.remove(i);
        }
      });
    }
  }

  /// 恢复滚动位置（进入/书签定位时）
  void _restoreScroll(int percent) {
    final pos = _scrollController.position;
    if (!pos.hasContentDimensions || _scrollRestored) return;
    _scrollRestored = true;
    final maxExtent = pos.maxScrollExtent;
    final target = maxExtent * percent / 100.0;
    if (target > 0) {
      _jumpTo(target.clamp(0.0, maxExtent));
      // 二次校准：HtmlWidget 异步构建，内容高度可能还在增长，
      // 等布局稳定后按最终 maxExtent 重新计算百分比位置，消除偏差。
      // 位置差很小（≤2px）时不跳，避免可见抖动。
      Future.delayed(const Duration(milliseconds: 300), () {
        if (!mounted || !_scrollController.hasClients) return;
        final pos2 = _scrollController.position;
        if (!pos2.hasContentDimensions) return;
        final maxExtent2 = pos2.maxScrollExtent;
        if (maxExtent2 > 0) {
          final target2 = maxExtent2 * percent / 100.0;
          if ((target2 - pos2.pixels).abs() > 2) {
            _jumpTo(target2.clamp(0.0, maxExtent2));
          }
        }
      });
    }
    _pendingScrollPercent = 0;
  }

  /// 切换章节：[scrollToEnd] 为 true 时新章节滚动到底部（用于"上一章"按钮）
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
    HapticFeedback.selectionClick();
    if (_scrollController.hasClients) {
      _jumpTo(0);
    }
    _loadChapter();
    _prefetchChapters(index);
    if (scrollToEnd) {
      // 惰性构建下内容尺寸稍后就绪，轮询等待后滚动到底部
      var attempts = 0;
      void tryScrollEnd() {
        if (!mounted || !_scrollController.hasClients) return;
        final pos = _scrollController.position;
        if (pos.hasContentDimensions) {
          _jumpTo(pos.maxScrollExtent);
          return;
        }
        attempts++;
        if (attempts < 30) {
          Future.delayed(const Duration(milliseconds: 100), tryScrollEnd);
        }
      }

      Future.delayed(const Duration(milliseconds: 100), tryScrollEnd);
    }
  }

  void _prevChapter() =>
      _goToChapter(_currentChapterIndex - 1, scrollToEnd: true);
  void _nextChapter() => _goToChapter(_currentChapterIndex + 1);

  // ---------------- 书签 ----------------

  Future<void> _loadBookmarks() async {
    final bookmarks = await _bookmarkManager.loadBookmarks(widget.comic.name);
    if (mounted) {
      setState(() {
        _bookmarks = bookmarks;
      });
    }
  }

  /// 添加手动书签（记录当前章节 + 章节内滚动百分比）
  Future<void> _addBookmark() async {
    final pos = _scrollController.position;
    if (!pos.hasContentDimensions) return;
    final maxExtent = pos.maxScrollExtent;
    final percent = maxExtent > 0
        ? (pos.pixels / maxExtent * 100).round().clamp(0, 100)
        : 0;
    final chapter = _chapters[_currentChapterIndex];
    final bookmark = Bookmark(
      chapterNumber: chapter.number,
      imagePosition: percent,
      name: '第 ${chapter.number} 章 · $percent%',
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

  /// 书签列表弹层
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
                      '书签 (${manual.length})',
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
                          '暂无书签',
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

  /// 定位到书签位置
  Future<void> _gotoBookmark(Bookmark bookmark) async {
    int chapterIndex = 0;
    for (var i = 0; i < _chapters.length; i++) {
      if (_chapters[i].number == bookmark.chapterNumber) {
        chapterIndex = i;
        break;
      }
    }
    setState(() {
      _currentChapterIndex = chapterIndex;
      _pendingScrollPercent = bookmark.imagePosition;
    });
    await _loadChapter();
  }

  String _formatTime(DateTime t) {
    final local = t.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}';
  }

  // ---------------- 目录 / 设置 ----------------

  /// 阅读背景与文字色：跟随主题或用户自定义（'背景HEX|文字HEX'）
  (Color, Color) get _readerColors {
    final c = _themeController.colors;
    final cfg = _appConfig.readerBackground;
    if (cfg == 'theme' || !cfg.contains('|')) {
      return (c.scaffoldBackground, c.primaryText);
    }
    final parts = cfg.split('|');
    Color? parse(String hex) {
      final v = int.tryParse(hex.replaceFirst('#', ''), radix: 16);
      if (v == null) return null;
      return Color(0xFF000000 | v);
    }

    final bg = parse(parts[0]);
    final fg = parts.length > 1 ? parse(parts[1]) : null;
    if (bg == null || fg == null) return (c.scaffoldBackground, c.primaryText);
    return (bg, fg);
  }

  /// 阅读设置里的背景色选项块
  Widget _buildBgOption(
    StateSetter setSheet,
    String value,
    Color bg,
    Color fg,
    String label,
  ) {
    final c = _themeController.colors;
    final selected = _appConfig.readerBackground == value;
    return GestureDetector(
      onTap: () {
        setSheet(() {});
        setState(() {});
        _appConfig.setReaderBackground(value);
      },
      child: Column(
        children: [
          Container(
            width: 52,
            height: 36,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: selected ? c.accent : c.divider,
                width: selected ? 2 : 1,
              ),
            ),
            child: Center(
              child: Text(
                '文',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: fg,
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 10,
              color: selected ? c.accent : c.secondaryText,
            ),
          ),
        ],
      ),
    );
  }

  /// 阅读设置弹层（字号 / 行距 / 电子书字体）
  void _showSettings() {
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
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final c = _themeController.colors;
            return Container(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
              decoration: BoxDecoration(
                color: c.cardBackground,
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(12.0),
                  topRight: Radius.circular(12.0),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '阅读设置',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: c.primaryText,
                    ),
                  ),
                  const SizedBox(height: 20),
                  // 字号（内存即时更新，正文重建防抖 300ms）
                  Row(
                    children: [
                      Text('字号', style: TextStyle(color: c.primaryText)),
                      Expanded(
                        child: Slider(
                          value: _fontSize.clamp(14.0, 26.0),
                          min: 14,
                          max: 26,
                          divisions: 12,
                          label: '${_fontSize.round()}',
                          onChanged: (v) {
                            // 立即更新内存（滑块值跟随拖动），写盘与正文重建防抖
                            _appConfig.setEpubFontSize(v);
                            setSheetState(() {});
                            _styleDebounce?.cancel();
                            _styleDebounce = Timer(
                              const Duration(milliseconds: 300),
                              () {
                                if (mounted) setState(() {});
                              },
                            );
                          },
                        ),
                      ),
                      SizedBox(
                        width: 40,
                        child: Text(
                          '${_fontSize.round()}',
                          textAlign: TextAlign.end,
                          style: TextStyle(color: c.secondaryText),
                        ),
                      ),
                    ],
                  ),
                  // 行距（内存即时更新，正文重建防抖）
                  Row(
                    children: [
                      Text('行距', style: TextStyle(color: c.primaryText)),
                      Expanded(
                        child: Slider(
                          value: _lineHeight.clamp(1.2, 2.5),
                          min: 1.2,
                          max: 2.5,
                          divisions: 13,
                          label: _lineHeight.toStringAsFixed(1),
                          onChanged: (v) {
                            _appConfig.setEpubLineHeight(v);
                            setSheetState(() {});
                            _styleDebounce?.cancel();
                            _styleDebounce = Timer(
                              const Duration(milliseconds: 300),
                              () {
                                if (mounted) setState(() {});
                              },
                            );
                          },
                        ),
                      ),
                      SizedBox(
                        width: 40,
                        child: Text(
                          _lineHeight.toStringAsFixed(1),
                          textAlign: TextAlign.end,
                          style: TextStyle(color: c.secondaryText),
                        ),
                      ),
                    ],
                  ),
                  // 两端对齐（英文排版：消除行尾参差）
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      '两端对齐',
                      style: TextStyle(fontSize: 15, color: c.primaryText),
                    ),
                    subtitle: Text(
                      '英文文本每行尾部对齐，消除参差不齐',
                      style: TextStyle(fontSize: 12, color: c.secondaryText),
                    ),
                    value: _appConfig.epubJustify,
                    activeThumbColor: c.accent,
                    onChanged: (v) async {
                      setSheetState(() {});
                      setState(() {});
                      await _appConfig.setEpubJustify(v);
                    },
                  ),
                  // 字母间距（英文排版微调）
                  Row(
                    children: [
                      Text('字母间距', style: TextStyle(color: c.primaryText)),
                      Expanded(
                        child: Slider(
                          value: _appConfig.epubLetterSpacing.clamp(0.0, 2.0),
                          min: 0,
                          max: 2,
                          divisions: 20,
                          label: _appConfig.epubLetterSpacing.toStringAsFixed(
                            1,
                          ),
                          onChanged: (v) {
                            // 立即更新内存（滑块值跟随），正文重建防抖
                            _appConfig.setEpubLetterSpacing(v);
                            setSheetState(() {});
                            _styleDebounce?.cancel();
                            _styleDebounce = Timer(
                              const Duration(milliseconds: 300),
                              () {
                                if (mounted) setState(() {});
                              },
                            );
                          },
                        ),
                      ),
                      SizedBox(
                        width: 40,
                        child: Text(
                          _appConfig.epubLetterSpacing.toStringAsFixed(1),
                          textAlign: TextAlign.end,
                          style: TextStyle(color: c.secondaryText),
                        ),
                      ),
                    ],
                  ),
                  // 背景色
                  const SizedBox(height: 16),
                  Text('背景色', style: TextStyle(color: c.primaryText)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 12,
                    runSpacing: 10,
                    children: [
                      _buildBgOption(
                        setSheetState,
                        'theme',
                        c.scaffoldBackground,
                        c.primaryText,
                        '跟随主题',
                      ),
                      _buildBgOption(
                        setSheetState,
                        '#F5EFE1|#5C4A3A',
                        const Color(0xFFF5EFE1),
                        const Color(0xFF5C4A3A),
                        '羊皮纸',
                      ),
                      _buildBgOption(
                        setSheetState,
                        '#FFFFFF|#212121',
                        Colors.white,
                        const Color(0xFF212121),
                        '纯白',
                      ),
                      _buildBgOption(
                        setSheetState,
                        '#EDEDED|#333333',
                        const Color(0xFFEDEDED),
                        const Color(0xFF333333),
                        '浅灰',
                      ),
                      _buildBgOption(
                        setSheetState,
                        '#121212|#C8C8C8',
                        const Color(0xFF121212),
                        const Color(0xFFC8C8C8),
                        '夜间',
                      ),
                      _buildBgOption(
                        setSheetState,
                        '#D9E9DA|#4F6251',
                        const Color(0xFFD9E9DA),
                        const Color(0xFF4F6251),
                        '豆沙绿',
                      ),
                    ],
                  ),
                  // 电子书字体
                  const SizedBox(height: 12),
                  Text('字体', style: TextStyle(color: c.primaryText)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: _fontChoices.map((choice) {
                      final selected = _epubFontFamily == choice.family;
                      return GestureDetector(
                        onTap: () {
                          setSheetState(() {});
                          setState(() {});
                          _appConfig.setEpubFontFamily(choice.family);
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: selected
                                ? c.accent.withValues(alpha: 0.15)
                                : c.iconBackground,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: selected ? c.accent : c.divider,
                              width: 1,
                            ),
                          ),
                          child: Text(
                            choice.label,
                            style: TextStyle(
                              fontSize: 13,
                              color: selected ? c.accent : c.primaryText,
                              fontWeight: selected
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  /// 电子书字体选项（内置 + 已导入的自定义字体）
  List<({String label, String? family})> get _fontChoices => [
    (label: '系统默认', family: null),
    (label: '衬线', family: 'serif'),
    (label: '无衬线', family: 'sans-serif'),
    (label: '等宽', family: 'monospace'),
    for (final path in _appConfig.importedFonts)
      (
        label: '自定义: ${path.split(Platform.pathSeparator).last}',
        family: 'font_$path',
      ),
  ];

  /// 目录弹层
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
                      '目录 (${_chapters.length})',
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
                                chapter.title ?? '第 ${chapter.number} 章',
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

  // ---------------- UI ----------------

  @override
  Widget build(BuildContext context) {
    final c = _themeController.colors;

    // 电子书正文字号由"阅读设置"单独控制，
    // 重置全局主题字体缩放，避免叠加放大
    final mediaQuery = MediaQuery.of(context);
    return MediaQuery(
      data: mediaQuery.copyWith(textScaler: TextScaler.noScaling),
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, result) async {
          // didPop=true 表示已经成功弹出（本页 pop 完成后的回调），无需再操作
          if (didPop) return;
          // 保存进度/自动书签后再返回，详情页书签即时更新
          await _onExit();
          if (mounted && Navigator.of(context).canPop()) {
            Navigator.of(context).pop();
          }
        },
        child: Scaffold(
          body: Stack(
            children: [
              // 底层：当前章节正文滚动
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  // 只更新 notifier，不 setState（正文不重建）
                  _showChrome.value = !_showChrome.value;
                },
                // 滑动切换章节：左滑下一章、右滑上一章（偏好可关）
                // 滑动切换章节：左滑下一章、右滑上一章（累计滑动距离达到阈值才切）
                onHorizontalDragUpdate: (details) {
                  _chapterSwipeDx += details.delta.dx;
                },
                onHorizontalDragEnd: (details) {
                  if (!_appConfig.swipeChapterSwitch) return;
                  // 一次滑动的累计距离（不是速度）：快速小滑动不会误触
                  final dist = _chapterSwipeDx;
                  _chapterSwipeDx = 0;
                  if (dist.abs() < AppConfig().swipeChapterVelocity) return;
                  if (dist < 0) {
                    _nextChapter();
                  } else {
                    _prevChapter();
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
                    color: _readerColors.$1,
                    child: _loading
                        ? Center(
                            child: CircularProgressIndicator(color: c.accent),
                          )
                        : AnimatedSwitcher(
                            duration: MediaQuery.of(context).disableAnimations
                                ? Duration.zero
                                : const Duration(milliseconds: 200),
                            switchInCurve: Curves.easeOut,
                            switchOutCurve: Curves.easeOut,
                            child: HtmlWidget(
                              // key 随章节变化：切章时淡入过渡，掩盖构建耗时
                              key: ValueKey(_currentChapterIndex),
                              _html,
                              // 惰性构建：只构建可见区域的子节点，长章节首帧不卡
                              renderMode: ListViewMode(
                                controller: _scrollController,
                                physics: defaultReaderPhysics(),
                                padding: const EdgeInsets.fromLTRB(
                                  20,
                                  20,
                                  20,
                                  60,
                                ),
                              ),
                              textStyle: TextStyle(
                                fontSize: _fontSize,
                                height: _lineHeight,
                                color: _readerColors.$2,
                                fontFamily: _epubFontFamily,
                                // 英文排版：可调字母间距
                                letterSpacing: _appConfig.epubLetterSpacing == 0
                                    ? null
                                    : _appConfig.epubLetterSpacing,
                              ),
                              customStylesBuilder: (element) {
                                final local = element.localName;
                                if (local == 'h1' ||
                                    local == 'h2' ||
                                    local == 'h3' ||
                                    local == 'h4' ||
                                    local == 'h5' ||
                                    local == 'h6') {
                                  return {
                                    'color': _colorToCss(_readerColors.$2),
                                  };
                                }
                                if (local == 'p' ||
                                    local == 'div' ||
                                    local == 'li') {
                                  return {
                                    'color': _colorToCss(_readerColors.$2),
                                    // 两端对齐：英文文本行尾对齐，消除参差
                                    if (_appConfig.epubJustify)
                                      'text-align': 'justify',
                                  };
                                }
                                return null;
                              },
                              onTapUrl: (url) => false,
                              buildAsync: true,
                              enableCaching: true,
                            ),
                          ),
                  ),
                ),
              ),
              _buildFloatingTopBar(),
              _buildFloatingBottomBar(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFloatingTopBar() {
    return ValueListenableBuilder<bool>(
      valueListenable: _showChrome,
      builder: (context, show, _) => _buildTopBarBody(show),
    );
  }

  Widget _buildTopBarBody(bool show) {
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
                      // 只显示当前章节（不显示书名）
                      child: Text(
                        _chapters[_currentChapterIndex].title?.trim() ??
                            '第 ${_chapters[_currentChapterIndex].number} 章',
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w500,
                          color: c.appBarForeground,
                        ),
                      ),
                    ),
                    // 工具菜单：添加书签 / 书签列表 / 阅读设置 / 目录 合并为一个按钮，
                    // 避免 4 个按钮挤压标题空间
                    PopupMenuButton<String>(
                      icon: Icon(
                        Icons.more_vert,
                        color: c.appBarForeground,
                        size: 20,
                      ),
                      tooltip: '更多',
                      color: c.cardBackground,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                      onSelected: (value) {
                        switch (value) {
                          case 'bookmark_add':
                            _addBookmark();
                            break;
                          case 'bookmark_list':
                            _showBookmarks();
                            break;
                          case 'settings':
                            _showSettings();
                            break;
                          case 'chapter_list':
                            _showChapterList();
                            break;
                        }
                      },
                      itemBuilder: (context) => [
                        PopupMenuItem(
                          value: 'bookmark_add',
                          child: Row(
                            children: [
                              Icon(
                                Icons.bookmark_add,
                                size: 20,
                                color: c.iconColor,
                              ),
                              const SizedBox(width: 12),
                              Text(
                                '添加书签',
                                style: TextStyle(
                                  fontSize: 15,
                                  color: c.primaryText,
                                ),
                              ),
                            ],
                          ),
                        ),
                        PopupMenuItem(
                          value: 'bookmark_list',
                          child: Row(
                            children: [
                              Icon(
                                Icons.bookmarks,
                                size: 20,
                                color: c.iconColor,
                              ),
                              const SizedBox(width: 12),
                              Text(
                                '书签列表',
                                style: TextStyle(
                                  fontSize: 15,
                                  color: c.primaryText,
                                ),
                              ),
                            ],
                          ),
                        ),
                        PopupMenuItem(
                          value: 'settings',
                          child: Row(
                            children: [
                              Icon(
                                Icons.format_size,
                                size: 20,
                                color: c.iconColor,
                              ),
                              const SizedBox(width: 12),
                              Text(
                                '阅读设置',
                                style: TextStyle(
                                  fontSize: 15,
                                  color: c.primaryText,
                                ),
                              ),
                            ],
                          ),
                        ),
                        PopupMenuItem(
                          value: 'chapter_list',
                          child: Row(
                            children: [
                              Icon(Icons.list, size: 20, color: c.iconColor),
                              const SizedBox(width: 12),
                              Text(
                                '目录',
                                style: TextStyle(
                                  fontSize: 15,
                                  color: c.primaryText,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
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

  Widget _buildFloatingBottomBar() {
    return ValueListenableBuilder<bool>(
      valueListenable: _showChrome,
      builder: (context, show, _) => _buildBottomBarBody(show),
    );
  }

  Widget _buildBottomBarBody(bool show) {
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
                      onPressed: isFirst ? null : _prevChapter,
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
                      onPressed: isLast ? null : _nextChapter,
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

  static String _colorToCss(Color color) {
    final r = (color.r * 255).round().toRadixString(16).padLeft(2, '0');
    final g = (color.g * 255).round().toRadixString(16).padLeft(2, '0');
    final b = (color.b * 255).round().toRadixString(16).padLeft(2, '0');
    return '#$r$g$b';
  }
}
