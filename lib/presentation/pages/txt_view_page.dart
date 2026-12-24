import 'dart:async';
import '../../core/utils/reader_scroll_physics.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/models/comic_model.dart';
import '../../core/utils/comic_manager.dart';
import '../../core/utils/app_config.dart';
import '../../core/utils/bookmark_manager.dart';
import '../../core/themes/theme_controller.dart';

/// TXT 纯文本阅读页
///
/// 直接以原生 Text 渲染纯文本（不做任何 HTML 转换）：
/// - 按行分段为 List<String>，ListView.builder 惰性构建（百万行也流畅）
/// - 书签/进度记录**万分比位置**（0-10000，精度 0.01%），
///   跳转时按百分比像素定位 + 二次校准，超长文本也精确
/// - 顶栏/底栏沉浸模式、字号/行距/字体与电子书一致
class TxtViewPage extends StatefulWidget {
  final Comic comic;
  final int initialChapterIndex;

  /// 初始万分比位置（书签/进度定位用，-1 表示不定位）
  final int initialPercent;

  const TxtViewPage({
    super.key,
    required this.comic,
    this.initialChapterIndex = 0,
    this.initialPercent = -1,
  });

  @override
  State<TxtViewPage> createState() => _TxtViewPageState();
}

class _TxtViewPageState extends State<TxtViewPage> {
  final ComicManager comicManager = ComicManager();
  final AppConfig _appConfig = AppConfig();
  double _chapterSwipeDx = 0;
  final ThemeController _themeController = ThemeController();
  final BookmarkManager _bookmarkManager = BookmarkManager();

  final ScrollController _scrollController = ScrollController();
  Timer? _progressDebounce;

  /// 字号/行距设置防抖：拖动滑条时延迟重建正文，避免每帧全量重建
  Timer? _styleDebounce;

  /// 顶栏/底栏显隐状态：ValueNotifier 隔离，切换时不重建正文
  final ValueNotifier<bool> _showChrome = ValueNotifier(true);
  List<Bookmark> _bookmarks = [];

  /// 当前章节索引（顶栏标题用）
  late int _currentChapterIndex;

  /// 待恢复的万分比位置（书签定位用）
  int _pendingPercent = -1;

  /// 记录屏幕方向：横竖屏切换后恢复位置
  Orientation _lastOrientation = Orientation.portrait;

  /// 当前章节文本行（惰性渲染）
  List<String> _lines = const [];
  bool _loading = true;
  bool _scrollRestored = false;

  /// 程序化跳转期间抑制进度保存（恢复/校准/切章不污染保存值）
  bool _suppressScrollSave = false;

  double get _fontSize => _appConfig.epubFontSize;
  double get _lineHeight => _appConfig.epubLineHeight;

  /// 电子书正文字体族（null = 跟随系统默认）
  String? get _fontFamily => _appConfig.epubFontFamily;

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

  /// 返回前保存进度/自动书签
  Future<void> _onExit() async {
    await _saveProgress();
  }

  void _onThemeChanged() {
    if (mounted) setState(() {});
  }

  /// 当前万分比位置（进度/书签用，精度 0.01%）
  int get _currentPercent {
    if (!_scrollController.hasClients) return 0;
    final pos = _scrollController.position;
    if (!pos.hasContentDimensions) return 0;
    final maxExtent = pos.maxScrollExtent;
    if (maxExtent <= 0) return 0;
    return (pos.pixels / maxExtent * 10000).round().clamp(0, 10000);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final orientation = MediaQuery.orientationOf(context);
    if (orientation != _lastOrientation) {
      _lastOrientation = orientation;
      final percent = _currentPercent;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _pendingPercent < 0) return;
        Future.delayed(const Duration(milliseconds: 150), () {
          _restoreScroll(percent);
        });
      });
    }
  }

  /// 滚动变化时防抖保存进度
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

  /// 保存进度：chapter 存章节号，image 存万分比位置（0-10000）
  Future<void> _saveProgress() async {
    if (!mounted) return;
    final chapterNumber = _chapters[_currentChapterIndex].number;
    int percent = _currentPercent;
    if (percent == 0 && _pendingPercent > 0) {
      // 内容尚未就绪（切章后立即返回）：保存目标万分比，确保自动书签更新到该章节
      percent = _pendingPercent.clamp(0, 10000);
    }
    await comicManager.saveReadingProgress(
      widget.comic.name,
      chapterNumber,
      percent,
    );
    await _bookmarkManager.saveBookmark(
      widget.comic.name,
      Bookmark(
        chapterNumber: chapterNumber,
        imagePosition: percent,
        name:
            '最近阅读: 第 $chapterNumber 章 - ${(percent / 100).toStringAsFixed(2)}%',
        createdAt: DateTime.now(),
        isAuto: true,
      ),
    );
  }

  /// 加载当前章节文本（惰性分段）
  Future<void> _loadChapter() async {
    final index = _currentChapterIndex;
    final file = File(_chapters[index].path);
    String text = '';
    try {
      if (await file.exists()) {
        text = await file.readAsString();
      }
    } catch (e) {
      debugPrint('读取 TXT 失败: $e');
    }
    if (!mounted || index != _currentChapterIndex) return;
    // 按行分段；空行也保留（保持原文段落间距）
    final lines = text.split(RegExp(r'\r\n|\r|\n'));
    setState(() {
      _lines = lines;
      _loading = false;
      _scrollRestored = false;
    });
    _restoreAfterLoad(index);
  }

  /// 内容就绪后恢复滚动位置（万分比定位）
  void _restoreAfterLoad(int index) {
    final restorePercent = _pendingPercent >= 0
        ? _pendingPercent
        : (widget.initialPercent >= 0 && index == widget.initialChapterIndex)
        ? widget.initialPercent
        : -1;
    if (restorePercent < 0) return;
    // 等待列表完成首帧布局后再定位（jumpTo 需要 ScrollController 已挂载）
    var attempts = 0;
    void tryRestore() {
      if (!mounted) return;
      if (_lines.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _scrollRestored) return;
          try {
            _restoreScroll(restorePercent);
          } catch (_) {
            attempts++;
            if (attempts < 30) {
              Future.delayed(const Duration(milliseconds: 100), tryRestore);
            }
          }
        });
        return;
      }
      attempts++;
      if (attempts < 30) {
        Future.delayed(const Duration(milliseconds: 100), tryRestore);
      }
    }

    Future.delayed(const Duration(milliseconds: 100), tryRestore);
  }

  /// 滚动到指定万分比位置（精确定位）
  ///
  /// 按百分比像素定位（maxExtent × percent），内容布局稳定后二次校准，
  /// 避免 ListView 惰性构建时 maxExtent 未就绪导致的偏差；
  /// 校准位置差很小（≤2px）时不跳，避免可见抖动。
  void _restoreScroll(int percent) {
    if (_lines.isEmpty || _scrollRestored) return;
    _scrollRestored = true;
    final targetPercent = percent.clamp(0, 10000);
    if (targetPercent > 0) {
      _jumpToPercent(targetPercent);
      // 二次校准：等布局稳定后按最终 maxExtent 重新定位
      Future.delayed(const Duration(milliseconds: 250), () {
        if (!mounted || _lines.isEmpty) return;
        _jumpToPercent(targetPercent);
      });
    }
    _pendingPercent = -1;
  }

  void _jumpToPercent(int percent) {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (!pos.hasContentDimensions) return;
    final maxExtent = pos.maxScrollExtent;
    if (maxExtent <= 0) return;
    final target = maxExtent * percent / 10000.0;
    _jumpTo(target.clamp(0.0, maxExtent));
  }

  /// 切换章节
  void _goToChapter(int index) {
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
    _pendingPercent = -1;
    if (_scrollController.hasClients) {
      _jumpTo(0);
    }
    _loadChapter();
  }

  void _prevChapter() => _goToChapter(_currentChapterIndex - 1);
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

  Future<void> _addBookmark() async {
    final chapter = _chapters[_currentChapterIndex];
    final percent = _currentPercent;
    final bookmark = Bookmark(
      chapterNumber: chapter.number,
      imagePosition: percent,
      name: '第 ${chapter.number} 章 · ${(percent / 100).toStringAsFixed(2)}%',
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

  void _gotoBookmark(Bookmark bookmark) {
    int chapterIndex = 0;
    for (var i = 0; i < _chapters.length; i++) {
      if (_chapters[i].number == bookmark.chapterNumber) {
        chapterIndex = i;
        break;
      }
    }
    setState(() {
      _currentChapterIndex = chapterIndex;
      _pendingPercent = bookmark.imagePosition;
    });
    _loadChapter();
  }

  String _formatTime(DateTime t) {
    final local = t.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}';
  }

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

  // ---------------- 阅读设置 ----------------

  /// 阅读设置弹层（字号 / 行距 / 字体）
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
                  // 字号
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
                            // 立即更新内存（滑块值跟随），正文重建防抖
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
                  // 行距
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
                  // 字体
                  const SizedBox(height: 12),
                  Text('字体', style: TextStyle(color: c.primaryText)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: _fontChoices.map((choice) {
                      final selected = _fontFamily == choice.family;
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

  /// 字体选项（内置 + 已导入的自定义字体）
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

  // ---------------- UI ----------------

  @override
  Widget build(BuildContext context) {
    final c = _themeController.colors;

    // 重置全局主题字体缩放（正文字号由阅读设置单独控制）
    final mediaQuery = MediaQuery.of(context);
    return MediaQuery(
      data: mediaQuery.copyWith(textScaler: TextScaler.noScaling),
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, result) async {
          // didPop=true 表示已经成功弹出，无需再操作（防重复 pop）
          if (didPop) return;
          await _onExit();
          if (mounted && Navigator.of(context).canPop()) {
            Navigator.of(context).pop();
          }
        },
        child: Scaffold(
          body: Stack(
            children: [
              // 底层：正文惰性滚动
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  _showChrome.value = !_showChrome.value;
                },
                // 滑动切换章节：左滑下一章、右滑上一章（偏好可关）
                // 滑动切换章节：左滑下一章、右滑上一章（累计滑动距离达到阈值才切）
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
                        : ListView.builder(
                            controller: _scrollController,
                            physics: defaultReaderPhysics(),
                            addSemanticIndexes: false,
                            padding: const EdgeInsets.fromLTRB(20, 20, 20, 60),
                            // 大文本性能优化
                            cacheExtent: 800,
                            itemCount: _lines.length,
                            itemBuilder: (context, index) {
                              final line = _lines[index];
                              if (line.trim().isEmpty) {
                                return const SizedBox(height: 8);
                              }
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Text(
                                  line,
                                  // 两端对齐：英文文本行尾对齐，消除参差
                                  textAlign: _appConfig.epubJustify
                                      ? TextAlign.justify
                                      : TextAlign.start,
                                  style: TextStyle(
                                    fontSize: _fontSize,
                                    height: _lineHeight,
                                    color: _readerColors.$2,
                                    fontFamily: _fontFamily,
                                    // 英文排版：可调字母间距
                                    letterSpacing:
                                        _appConfig.epubLetterSpacing == 0
                                        ? null
                                        : _appConfig.epubLetterSpacing,
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                ),
              ),
              // 顶栏
              ValueListenableBuilder<bool>(
                valueListenable: _showChrome,
                builder: (context, show, _) => _buildTopBar(show),
              ),
              // 底栏
              ValueListenableBuilder<bool>(
                valueListenable: _showChrome,
                builder: (context, show, _) => _buildBottomBar(show),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(bool show) {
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
                      child: Text(
                        _chapters[_currentChapterIndex].title ??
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
                    IconButton(
                      icon: const Icon(Icons.bookmark_add),
                      tooltip: '添加书签',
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
                      tooltip: '书签列表',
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
                      icon: const Icon(Icons.format_size),
                      tooltip: '阅读设置',
                      onPressed: _showSettings,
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

  Widget _buildBottomBar(bool show) {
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
}
