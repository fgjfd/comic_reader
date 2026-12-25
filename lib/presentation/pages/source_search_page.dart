import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/sources/comic_source.dart';
import '../../core/sources/source_registry.dart';
import '../../core/themes/app_colors.dart';
import '../../core/themes/theme_controller.dart';
import '../widgets/pressable.dart';
import 'source_detail_page.dart';

/// 搜索结果条目：保留所属站点，便于聚合搜索与分类/推荐混合展示
class _ResultItem {
  final ComicSource source;
  final SourceComicSummary summary;

  const _ResultItem(this.source, this.summary);
}

/// 轻量内存缓存（搜索结果 / 分类 / 推荐，5 分钟有效）
class _SourceCache {
  static const Duration _ttl = Duration(minutes: 5);
  final Map<String, ({DateTime at, List<SourceComicSummary> items})> _store = {};

  List<SourceComicSummary>? get(String key) {
    final entry = _store[key];
    if (entry == null) return null;
    if (DateTime.now().difference(entry.at) > _ttl) {
      _store.remove(key);
      return null;
    }
    return entry.items;
  }

  void put(String key, List<SourceComicSummary> items) {
    if (_store.length > 120) {
      final oldest = _store.entries.toList()
        ..sort((a, b) => a.value.at.compareTo(b.value.at));
      for (final e in oldest.take(30)) {
        _store.remove(e.key);
      }
    }
    _store[key] = (at: DateTime.now(), items: List.unmodifiable(items));
  }
}

final _SourceCache _cache = _SourceCache();

/// 在线漫画源页：聚合搜索、单源分类/推荐、站点测速与脚本导入
class SourceSearchPage extends StatefulWidget {
  /// 可选源实例（默认选中第一个源）
  final ComicSource? source;

  const SourceSearchPage({super.key, this.source});

  @override
  State<SourceSearchPage> createState() => _SourceSearchPageState();
}

class _SourceSearchPageState extends State<SourceSearchPage> {
  ComicSource? _source;
  bool _aggregate = false;
  bool _importingScript = false;

  final ThemeController _themeController = ThemeController();
  final TextEditingController _keywordController = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  bool _searched = false;
  bool _loading = false;
  bool _loadingMore = false;
  String? _error;
  String _lastKeyword = '';
  String _searchStatus = '';
  List<_ResultItem> _items = const [];

  List<_ResultItem> _recommendItems = const [];
  bool _recommendLoading = false;
  SourceCategory? _activeCategory;
  bool _categoryHasMore = false;

  int _searchRequestId = 0;
  int _recommendRequestId = 0;

  @override
  void initState() {
    super.initState();
    _source =
        widget.source ??
        (SourceRegistry.all.isNotEmpty ? SourceRegistry.all.first : null);
    _themeController.addListener(_onThemeChanged);
    SourceRegistry.notifier.addListener(_onSourcesChanged);
    SourceRegistry.ensureLoaded().then((_) {
      if (!mounted) return;
      _syncSource();
      setState(() {});
      if (_source != null) _loadRecommendations(_source!);
    });
  }

  @override
  void dispose() {
    _searchRequestId++;
    _recommendRequestId++;
    _themeController.removeListener(_onThemeChanged);
    SourceRegistry.notifier.removeListener(_onSourcesChanged);
    _keywordController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onThemeChanged() {
    if (mounted) setState(() {});
  }

  void _onSourcesChanged() {
    if (!mounted) return;
    setState(() {
      _syncSource();
      if (SourceRegistry.all.isEmpty) {
        _searched = false;
        _loading = false;
        _error = null;
        _items = const [];
        _recommendItems = const [];
      }
    });
  }

  void _syncSource({String? preferId}) {
    final sources = SourceRegistry.all;
    if (sources.isEmpty) {
      _source = null;
      _aggregate = false;
      return;
    }
    if (preferId != null) {
      for (final s in sources) {
        if (s.id == preferId) {
          _source = s;
          _aggregate = false;
          return;
        }
      }
    }
    if (_aggregate) {
      _source = null;
      return;
    }
    final current = _source;
    if (current != null) {
      for (final s in sources) {
        if (s.id == current.id) {
          _source = s;
          return;
        }
      }
    }
    _source = widget.source ?? sources.first;
  }

  Future<void> _importScript() async {
    if (_importingScript) return;
    setState(() => _importingScript = true);
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['json'],
        withData: true,
      );
      if (result == null || result.files.isEmpty) return;
      final picked = result.files.single;
      String? text;
      if (picked.bytes != null) {
        text = utf8.decode(picked.bytes!, allowMalformed: true);
      } else if (picked.path != null) {
        text = await File(picked.path!).readAsString();
      }
      if (text == null) {
        throw const FormatException('无法读取脚本文件内容');
      }
      final script = await SourceRegistry.importScriptText(text);
      if (!mounted) return;
      final imported = SourceRegistry.all.firstWhere(
        (s) => s.id == script.id,
        orElse: () => SourceRegistry.all.first,
      );
      setState(() {
        _aggregate = false;
        _source = imported;
        _searched = false;
        _loading = false;
        _error = null;
        _items = const [];
        _recommendItems = const [];
        _activeCategory = null;
        _lastKeyword = '';
        _keywordController.clear();
      });
      _loadRecommendations(imported);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已导入站点脚本：${script.name}（${script.id}）')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('导入脚本失败：${_errorMessage(e)}')));
    } finally {
      if (mounted) setState(() => _importingScript = false);
    }
  }

  // ------------------------- 浏览 / 推荐 / 分类 -------------------------

  Future<void> _loadRecommendations(ComicSource source, {bool force = false}) async {
    final requestId = ++_recommendRequestId;
    final cacheKey = 'rec|${source.id}';
    final cached = force ? null : _cache.get(cacheKey);
    if (cached != null) {
      if (mounted && _source?.id == source.id) {
        setState(() {
          _recommendItems = cached
              .map((s) => _ResultItem(source, s))
              .toList(growable: false);
          _recommendLoading = false;
        });
      }
      return;
    }
    if (mounted) {
      setState(() {
        _recommendItems = const [];
        _recommendLoading = true;
      });
    }
    try {
      final list = await source.fetchRecommendations().timeout(
        const Duration(seconds: 12),
      );
      _cache.put(cacheKey, list);
      if (!mounted || requestId != _recommendRequestId || _source?.id != source.id) {
        return;
      }
      setState(() {
        _recommendItems = list
            .map((s) => _ResultItem(source, s))
            .toList(growable: false);
        _recommendLoading = false;
      });
    } catch (_) {
      if (!mounted || requestId != _recommendRequestId || _source?.id != source.id) {
        return;
      }
      setState(() {
        _recommendItems = const [];
        _recommendLoading = false;
      });
    }
  }

  Future<void> _openCategory(SourceCategory category, {bool loadMore = false}) async {
    final source = _source;
    if (source == null) return;
    if (loadMore && (_loading || _loadingMore)) return;
    final page = loadMore
        ? _activeCategory?.id == category.id
            ? (_items.isEmpty ? 1 : _categoryPage + 1)
            : 1
        : 1;
    final cacheKey = 'cat|${source.id}|${category.id}|$page';
    final cached = _cache.get(cacheKey);
    if (!loadMore) {
      _focusNode.unfocus();
      setState(() {
        _activeCategory = category;
        _categoryPage = 1;
        _searched = true;
        _loading = cached == null;
        _loadingMore = false;
        _error = null;
        _searchStatus = '';
        _categoryHasMore = cached != null;
        _items = cached == null
            ? const []
            : cached
                  .map((s) => _ResultItem(source, s))
                  .toList(growable: false);
      });
    } else {
      setState(() => _loadingMore = true);
    }
    if (cached != null) return;

    try {
      final list = await source
          .fetchCategory(category.id, page: page)
          .timeout(const Duration(seconds: 15));
      _cache.put(cacheKey, list);
      if (!mounted || _source?.id != source.id || _activeCategory?.id != category.id) {
        return;
      }
      setState(() {
        final wrapped = list
            .map((s) => _ResultItem(source, s))
            .toList(growable: false);
        if (loadMore) {
          _loadingMore = false;
          if (list.isEmpty) {
            _categoryHasMore = false;
          } else {
            _categoryPage = page;
            _items = [..._items, ...wrapped];
          }
        } else {
          _loading = false;
          _items = wrapped;
          _categoryPage = 1;
          _categoryHasMore = list.isNotEmpty;
          _error = null;
        }
      });
    } catch (e) {
      if (!mounted || _source?.id != source.id) return;
      setState(() {
        if (loadMore) {
          _loadingMore = false;
          _categoryHasMore = false;
        } else {
          _loading = false;
          _error = _errorMessage(e);
          _items = const [];
        }
      });
    }
  }

  int _categoryPage = 1;

  void _showBrowse() {
    _searchRequestId++;
    final source = _source;
    setState(() {
      _searched = false;
      _loading = false;
      _error = null;
      _items = const [];
      _activeCategory = null;
      _searchStatus = '';
      _loadingMore = false;
    });
    if (source != null) _loadRecommendations(source);
  }

  // ------------------------- 搜索 -------------------------

  Future<void> _search([String? rawKeyword]) async {
    final keyword = (rawKeyword ?? _keywordController.text).trim();
    if (keyword.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请输入搜索关键词')));
      return;
    }
    final sources = SourceRegistry.all;
    if (sources.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('暂无站点脚本，请先点击右上角导入')));
      return;
    }
    _focusNode.unfocus();
    final requestId = ++_searchRequestId;

    if (_aggregate && sources.length > 1) {
      await _searchAllSources(requestId, sources, keyword);
      return;
    }

    final source = _source ?? sources.first;
    final cacheKey = 'search|${source.id}|$keyword';
    final cached = _cache.get(cacheKey);
    setState(() {
      _searched = true;
      _loading = cached == null;
      _error = null;
      _lastKeyword = keyword;
      _activeCategory = null;
      _searchStatus = '';
      _loadingMore = false;
      _categoryHasMore = false;
      _items = cached == null
          ? const []
          : cached.map((s) => _ResultItem(source, s)).toList(growable: false);
    });
    if (cached != null) return;

    try {
      final results = await source.search(keyword).timeout(
        const Duration(seconds: 15),
      );
      _cache.put(cacheKey, results);
      if (!mounted || requestId != _searchRequestId) return;
      setState(() {
        _items = results.map((s) => _ResultItem(source, s)).toList(growable: false);
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted || requestId != _searchRequestId) return;
      setState(() {
        _loading = false;
        _error = _errorMessage(e);
        _items = const [];
      });
    }
  }

  Future<void> _searchAllSources(
    int requestId,
    List<ComicSource> sources,
    String keyword,
  ) async {
    setState(() {
      _searched = true;
      _loading = true;
      _error = null;
      _lastKeyword = keyword;
      _activeCategory = null;
      _items = const [];
      _loadingMore = false;
      _categoryHasMore = false;
      _searchStatus = '正在同时搜索 ${sources.length} 个站点…';
    });

    final seen = <String>{};
    var pending = 0;
    var succeeded = 0;
    var failed = 0;

    void appendResults(ComicSource source, List<SourceComicSummary> list) {
      if (!mounted || requestId != _searchRequestId) return;
      final fresh = <_ResultItem>[];
      for (final summary in list) {
        final key =
            '${summary.title.trim().toLowerCase()}|${summary.author.trim().toLowerCase()}';
        if (key == '|' || seen.add(key)) {
          fresh.add(_ResultItem(source, summary));
        }
      }
      if (fresh.isEmpty) return;
      setState(() {
        _items = [..._items, ...fresh];
      });
    }

    void maybeFinish() {
      if (!mounted || requestId != _searchRequestId) return;
      if (pending > 0) {
        setState(() {
          _searchStatus = '已返回 ${succeeded + failed}/${sources.length} 个站点…';
        });
        return;
      }
      setState(() {
        _loading = false;
        _searchStatus = succeeded == 0
            ? ''
            : '已搜索 ${sources.length} 个站点 · $succeeded 个有响应';
        if (succeeded == 0 && failed > 0) {
          _error = '所有站点搜索失败，请检查网络或稍后重试';
        }
      });
    }

    for (final source in sources) {
      pending++;
      final cacheKey = 'search|${source.id}|$keyword';
      final cached = _cache.get(cacheKey);
      if (cached != null) {
        succeeded++;
        appendResults(source, cached);
        pending--;
        continue;
      }
      unawaited(
        source
            .search(keyword)
            .timeout(const Duration(seconds: 9))
            .then((list) {
              _cache.put(cacheKey, list);
              succeeded++;
              appendResults(source, list);
            })
            .catchError((Object e) {
              failed++;
            })
            .whenComplete(() {
              pending--;
              maybeFinish();
            }),
      );
    }
    maybeFinish();
  }

  // ------------------------- 交互 -------------------------

  void _selectAggregate() {
    if (_aggregate && _source == null) return;
    _searchRequestId++;
    _recommendRequestId++;
    setState(() {
      _aggregate = true;
      _source = null;
      _searched = false;
      _loading = false;
      _error = null;
      _items = const [];
      _recommendItems = const [];
      _activeCategory = null;
      _lastKeyword = '';
      _keywordController.clear();
    });
  }

  void _selectSource(ComicSource? source) {
    _focusNode.unfocus();
    if (source == null) {
      _selectAggregate();
      return;
    }
    if (!_aggregate && source.id == _source?.id) return;
    _searchRequestId++;
    _recommendRequestId++;
    setState(() {
      _aggregate = false;
      _source = source;
      _searched = false;
      _loading = false;
      _error = null;
      _items = const [];
      _recommendItems = const [];
      _activeCategory = null;
      _lastKeyword = '';
      _keywordController.clear();
    });
    _loadRecommendations(source);
  }

  void _openDetail(_ResultItem item) {
    _focusNode.unfocus();
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SourceDetailPage(
          source: item.source,
          comicId: item.summary.id,
          summary: item.summary,
        ),
      ),
    );
  }

  Future<void> _openSpeedTest() async {
    final sources = SourceRegistry.all;
    if (sources.isEmpty) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _SpeedTestSheet(
        sources: sources,
        onSelected: (source) {
          _selectSource(source);
        },
      ),
    );
  }

  // ------------------------- UI -------------------------

  @override
  Widget build(BuildContext context) {
    final c = _themeController.colors;
    return Scaffold(
      backgroundColor: c.scaffoldBackground,
      appBar: AppBar(
        title: Text('在线漫画源', style: TextStyle(color: c.appBarForeground)),
        backgroundColor: c.appBarBackground,
        foregroundColor: c.appBarForeground,
        elevation: 0,
        actions: [
          IconButton(
            tooltip: '站点测速',
            onPressed: SourceRegistry.all.isEmpty ? null : _openSpeedTest,
            icon: Icon(Icons.speed_rounded, color: c.appBarForeground),
          ),
          IconButton(
            tooltip: '导入站点脚本（JSON）',
            onPressed: _importingScript ? null : _importScript,
            icon: _importingScript
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: c.appBarForeground,
                    ),
                  )
                : Icon(Icons.file_upload_outlined, color: c.appBarForeground),
          ),
        ],
      ),
      body: Container(
        color: c.scaffoldBackground,
        child: Column(
          children: [
            _buildSearchBar(c),
            _buildSourceSelector(c),
            _buildCategoryBar(c),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Row(
                children: [
                  Icon(Icons.verified_user_outlined, size: 13, color: c.secondaryText),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      '只读取公开内容 · VIP/付费章节不下载 · 仅供学习交流',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.35,
                        color: c.secondaryText,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(child: _buildContent(c)),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchBar(AppColorScheme c) {
    final hint = SourceRegistry.all.isEmpty
        ? '暂无站点脚本，请点击右上角导入'
        : _aggregate
        ? '搜索全部站点（公开章节）'
        : '搜索 ${_source?.name ?? '在线漫画'}（公开章节）';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Container(
        decoration: BoxDecoration(
          color: c.cardBackground,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: c.divider.withValues(alpha: 0.7)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.03),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: TextField(
          controller: _keywordController,
          focusNode: _focusNode,
          textInputAction: TextInputAction.search,
          onSubmitted: _search,
          onChanged: (_) => setState(() {}),
          style: TextStyle(fontSize: 15, color: c.primaryText),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: TextStyle(fontSize: 14, color: c.secondaryText),
            border: InputBorder.none,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 6,
              vertical: 14,
            ),
            prefixIcon: Icon(Icons.search_rounded, color: c.iconColor),
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_keywordController.text.isNotEmpty)
                  IconButton(
                    tooltip: '清空',
                    onPressed: () {
                      _keywordController.clear();
                      setState(() {});
                    },
                    icon: Icon(Icons.close_rounded, size: 19, color: c.secondaryText),
                  ),
                _loading && _items.isEmpty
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
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSourceSelector(AppColorScheme c) {
    final sources = SourceRegistry.all;
    if (sources.isEmpty) return const SizedBox.shrink();
    final showAll = sources.length > 1;
    return SizedBox(
      height: 46,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        itemCount: sources.length + (showAll ? 1 : 0),
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          if (showAll && index == 0) {
            return _buildSourceChip(
              c,
              key: 'all',
              label: '全部源',
              icon: Icons.hub_rounded,
              selected: _aggregate,
              onTap: _selectAggregate,
            );
          }
          final source = sources[showAll ? index - 1 : index];
          return _buildSourceChip(
            c,
            key: source.id,
            label: source.name,
            icon: Icons.public_rounded,
            selected: !_aggregate && source.id == _source?.id,
            onTap: () => _selectSource(source),
          );
        },
      ),
    );
  }

  Widget _buildSourceChip(
    AppColorScheme c, {
    required String key,
    required String label,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Pressable(
      key: ValueKey('source_chip_$key'),
      pressedScale: 0.96,
      enableHaptic: false,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected
              ? c.accent.withValues(alpha: 0.14)
              : c.cardBackground,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected
                ? c.accent.withValues(alpha: 0.55)
                : c.divider.withValues(alpha: 0.55),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              selected ? Icons.check_circle_rounded : icon,
              size: 15,
              color: selected ? c.accent : c.secondaryText,
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? c.accent : c.secondaryText,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCategoryBar(AppColorScheme c) {
    final source = _source;
    if (_aggregate || source == null || source.categories.isEmpty) {
      return const SizedBox.shrink();
    }
    final cats = source.categories;
    return SizedBox(
      height: 38,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
        itemCount: cats.length + 1,
        separatorBuilder: (_, _) => const SizedBox(width: 7),
        itemBuilder: (context, index) {
          final isRecommend = index == 0;
          final cat = isRecommend ? null : cats[index - 1];
          final selected = isRecommend
              ? _activeCategory == null && !_searched
              : _activeCategory?.id == cat!.id;
          return Pressable(
            pressedScale: 0.96,
            enableHaptic: false,
            onTap: () {
              if (isRecommend) {
                _showBrowse();
              } else {
                _openCategory(cat!);
              }
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
              decoration: BoxDecoration(
                color: selected ? c.accent : c.iconBackground,
                borderRadius: BorderRadius.circular(12),
              ),
              alignment: Alignment.center,
              child: Text(
                isRecommend ? '推荐' : cat!.name,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? c.scaffoldBackground : c.secondaryText,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildContent(AppColorScheme c) {
    if (SourceRegistry.all.isEmpty) {
      return _buildNoSources(c);
    }
    if (_aggregate && _source == null) {
      if (!_searched) return _buildAggregateIntro(c);
      return _buildResultsView(c);
    }
    final source = _source;
    if (source == null) return _buildNoSources(c);
    if (!_searched) return _buildBrowse(c, source);
    return _buildResultsView(c);
  }

  Widget _buildNoSources(AppColorScheme c) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 76,
              height: 76,
              decoration: BoxDecoration(
                color: c.iconBackground,
                borderRadius: BorderRadius.circular(24),
              ),
              child: Icon(Icons.extension_outlined, size: 36, color: c.accent),
            ),
            const SizedBox(height: 16),
            Text(
              '暂无站点脚本',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: c.primaryText,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '点击右上角导入按钮选择 JSON 站点脚本\n导入后会自动识别站点并显示在顶部',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, height: 1.5, color: c.secondaryText),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAggregateIntro(AppColorScheme c) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 28, 20, 32),
      children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                c.accent.withValues(alpha: 0.16),
                c.accent.withValues(alpha: 0.04),
              ],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: c.accent.withValues(alpha: 0.2)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.bolt_rounded, size: 32, color: c.accent),
              const SizedBox(height: 10),
              Text(
                '全网并发搜索',
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  color: c.primaryText,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '同时搜索 ${SourceRegistry.all.length} 个站点，哪个先返回就先显示，自动按标题去重。\n重复搜索会命中 5 分钟本地缓存。',
                style: TextStyle(
                  fontSize: 13,
                  height: 1.55,
                  color: c.secondaryText,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        Text(
          '已启用站点',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: c.primaryText,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final s in SourceRegistry.all)
              ActionChip(
                avatar: Icon(Icons.public_rounded, size: 16, color: c.accent),
                label: Text(s.name),
                backgroundColor: c.cardBackground,
                side: BorderSide(color: c.divider.withValues(alpha: 0.6)),
                labelStyle: TextStyle(fontSize: 12.5, color: c.primaryText),
                onPressed: () => _selectSource(s),
              ),
          ],
        ),
        const SizedBox(height: 20),
        OutlinedButton.icon(
          onPressed: _openSpeedTest,
          icon: Icon(Icons.speed_rounded, color: c.accent),
          label: const Text('测试各站点速度'),
          style: OutlinedButton.styleFrom(
            foregroundColor: c.accent,
            side: BorderSide(color: c.accent.withValues(alpha: 0.5)),
            minimumSize: const Size.fromHeight(46),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
        ),
        const SizedBox(height: 18),
        Text(
          '分类浏览：切换到具体站点（如漫蛙1/2/3、拷贝漫画、漫画1234）后可按分类查看。',
          style: TextStyle(fontSize: 12.5, height: 1.5, color: c.secondaryText),
        ),
      ],
    );
  }

  Widget _buildBrowse(AppColorScheme c, ComicSource source) {
    final hasRec = _recommendItems.isNotEmpty;
    return RefreshIndicator(
      color: c.accent,
      onRefresh: () => _loadRecommendations(source, force: true),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome_rounded, size: 18, color: c.accent),
              const SizedBox(width: 6),
              Text(
                '${source.name} · 推荐',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: c.primaryText,
                ),
              ),
              const Spacer(),
              if (_recommendLoading)
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2, color: c.accent),
                )
              else
                TextButton(
                  onPressed: () => _loadRecommendations(source, force: true),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    foregroundColor: c.accent,
                  ),
                  child: const Text('换一批', style: TextStyle(fontSize: 12.5)),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (_recommendLoading && !hasRec)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Center(
                child: Column(
                  children: [
                    CircularProgressIndicator(color: c.accent),
                    const SizedBox(height: 10),
                    Text(
                      '正在加载推荐…',
                      style: TextStyle(fontSize: 13, color: c.secondaryText),
                    ),
                  ],
                ),
              ),
            )
          else if (hasRec)
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: _gridDelegate,
              itemCount: _recommendItems.length,
              itemBuilder: (context, index) => _buildCard(c, _recommendItems[index]),
            )
          else
            Container(
              padding: const EdgeInsets.symmetric(vertical: 22, horizontal: 16),
              decoration: BoxDecoration(
                color: c.cardBackground,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                children: [
                  Icon(Icons.travel_explore_rounded, size: 34, color: c.accent),
                  const SizedBox(height: 8),
                  Text(
                    '输入关键词搜索 ${source.name}，或点击上方分类浏览',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13, color: c.secondaryText),
                  ),
                ],
              ),
            ),
          if (source.categories.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              '共 ${source.categories.length} 个分类，点击上方分类标签可切换浏览',
              style: TextStyle(fontSize: 12, color: c.secondaryText),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildResultsView(AppColorScheme c) {
    final title = _activeCategory != null
        ? '分类 · ${_activeCategory!.name}'
        : _aggregate
        ? '全网搜索 · $_lastKeyword'
        : '${_source?.name ?? ''} · $_lastKeyword';
    if (_loading && _items.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: c.accent),
            const SizedBox(height: 12),
            Text(
              _searchStatus.isNotEmpty ? _searchStatus : '正在搜索…',
              style: TextStyle(color: c.secondaryText),
            ),
          ],
        ),
      );
    }
    if (_error != null && _items.isEmpty) {
      return _buildError(c, _error!);
    }
    if (_items.isEmpty && !_loading) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 68,
                height: 68,
                decoration: BoxDecoration(
                  color: c.iconBackground,
                  borderRadius: BorderRadius.circular(22),
                ),
                child: Icon(Icons.search_off_outlined, size: 32, color: c.secondaryText),
              ),
              const SizedBox(height: 14),
              Text(
                '未找到相关漫画',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: c.primaryText,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '换个关键词，或切换其他源/分类试试',
                style: TextStyle(fontSize: 13, color: c.secondaryText),
              ),
            ],
          ),
        ),
      );
    }

    final showLoadMore =
        _activeCategory != null && _categoryHasMore && !_loadingMore;
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: c.primaryText,
                        ),
                      ),
                      if (_searchStatus.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            _searchStatus,
                            style: TextStyle(fontSize: 11.5, color: c.secondaryText),
                          ),
                        ),
                    ],
                  ),
                ),
                if (_loading)
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: c.accent),
                    ),
                  ),
                if (_items.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Text(
                      '${_items.length} 部',
                      style: TextStyle(fontSize: 12, color: c.secondaryText),
                    ),
                  ),
              ],
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          sliver: SliverGrid(
            gridDelegate: _gridDelegate,
            delegate: SliverChildBuilderDelegate(
              (context, index) => _buildCard(c, _items[index]),
              childCount: _items.length,
            ),
          ),
        ),
        if (_loadingMore)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Center(
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2, color: c.accent),
                ),
              ),
            ),
          ),
        if (showLoadMore)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
              child: OutlinedButton.icon(
                onPressed: () => _openCategory(_activeCategory!, loadMore: true),
                icon: Icon(Icons.expand_more_rounded, color: c.accent),
                label: const Text('加载下一页'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: c.accent,
                  minimumSize: const Size.fromHeight(44),
                  side: BorderSide(color: c.accent.withValues(alpha: 0.45)),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ),
          )
        else
          const SliverToBoxAdapter(child: SizedBox(height: 20)),
      ],
    );
  }

  static const SliverGridDelegateWithMaxCrossAxisExtent _gridDelegate =
      SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 128,
        mainAxisSpacing: 14,
        crossAxisSpacing: 11,
        childAspectRatio: 0.54,
      );

  Widget _buildCard(AppColorScheme c, _ResultItem item) {
    final summary = item.summary;
    final title = summary.title.trim().isEmpty ? '未命名漫画' : summary.title.trim();
    final author = summary.author.trim().isEmpty ? '作者未知' : summary.author.trim();
    return Pressable(
      pressedScale: 0.97,
      onTap: () => _openDetail(item),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Container(
                    color: c.iconBackground,
                    child: SourceCoverImage(
                      source: item.source,
                      url: summary.coverUrl,
                      fit: BoxFit.cover,
                    ),
                  ),
                  if (_aggregate)
                    Positioned(
                      left: 5,
                      top: 5,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2.5,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.62),
                          borderRadius: BorderRadius.circular(7),
                        ),
                        child: Text(
                          item.source.name,
                          style: const TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                ],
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
              fontWeight: FontWeight.w600,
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

  Widget _buildError(AppColorScheme c, String message) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 68,
              height: 68,
              decoration: BoxDecoration(
                color: c.iconBackground,
                borderRadius: BorderRadius.circular(22),
              ),
              child: Icon(Icons.cloud_off_outlined, size: 32, color: c.secondaryText),
            ),
            const SizedBox(height: 14),
            Text(
              '加载失败',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: c.primaryText,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, height: 1.45, color: c.secondaryText),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () {
                if (_activeCategory != null) {
                  _openCategory(_activeCategory!);
                } else if (_lastKeyword.isNotEmpty) {
                  _search(_lastKeyword);
                } else {
                  _showBrowse();
                }
              },
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('重试'),
            ),
          ],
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

/// 站点测速底部弹窗
class _SpeedTestSheet extends StatefulWidget {
  final List<ComicSource> sources;
  final ValueChanged<ComicSource> onSelected;

  const _SpeedTestSheet({required this.sources, required this.onSelected});

  @override
  State<_SpeedTestSheet> createState() => _SpeedTestSheetState();
}

class _SpeedTestSheetState extends State<_SpeedTestSheet> {
  final Map<String, int?> _latencies = {};
  final Set<String> _running = {};

  @override
  void initState() {
    super.initState();
    _runAll();
  }

  Future<void> _runAll() async {
    setState(() {
      _latencies.clear();
      _running
        ..clear()
        ..addAll(widget.sources.map((s) => s.id));
    });
    await Future.wait(
      widget.sources.map((source) async {
        int? ms;
        try {
          ms = await source.measureLatency().timeout(const Duration(seconds: 10));
        } catch (_) {
          ms = null;
        }
        if (!mounted) return;
        setState(() {
          _latencies[source.id] = ms;
          _running.remove(source.id);
        });
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = ThemeController().colors;
    final sorted = [...widget.sources];
    sorted.sort((a, b) {
      final la = _latencies[a.id];
      final lb = _latencies[b.id];
      if (la == null && lb == null) return 0;
      if (la == null) return 1;
      if (lb == null) return -1;
      return la.compareTo(lb);
    });
    final fastestId = sorted.isNotEmpty &&
            !_running.contains(sorted.first.id) &&
            _latencies[sorted.first.id] != null
        ? sorted.first.id
        : null;
    final stillRunning = _running.isNotEmpty;
    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
        decoration: BoxDecoration(
          color: c.cardBackground,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: c.divider.withValues(alpha: 0.4)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: c.accent.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(Icons.speed_rounded, color: c.accent, size: 21),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '网站测速',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: c.primaryText,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '测试各站点当前响应速度，点击站点可直接切换',
                        style: TextStyle(fontSize: 12, color: c.secondaryText),
                      ),
                    ],
                  ),
                ),
                TextButton.icon(
                  onPressed: stillRunning ? null : _runAll,
                  icon: const Icon(Icons.refresh_rounded, size: 17),
                  label: const Text('重测'),
                  style: TextButton.styleFrom(
                    foregroundColor: c.accent,
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 380),
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    for (final source in sorted)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Material(
                          color: c.scaffoldBackground,
                          borderRadius: BorderRadius.circular(14),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: _running.contains(source.id)
                                ? null
                                : () {
                                    widget.onSelected(source);
                                    Navigator.of(context).pop();
                                  },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 12,
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.public_rounded,
                                    size: 18,
                                    color: c.accent,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      source.name,
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                        color: c.primaryText,
                                      ),
                                    ),
                                  ),
                                  if (fastestId == source.id)
                                    Container(
                                      margin: const EdgeInsets.only(right: 8),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 7,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF1E9E6A)
                                            .withValues(alpha: 0.14),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: const Text(
                                        '最快',
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFF1E9E6A),
                                        ),
                                      ),
                                    ),
                                  if (_running.contains(source.id))
                                    SizedBox(
                                      width: 17,
                                      height: 17,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: c.accent,
                                      ),
                                    )
                                  else
                                    _latencyLabel(c, _latencies[source.id]),
                                  const SizedBox(width: 4),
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
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _latencyLabel(AppColorScheme c, int? ms) {
    if (ms == null) {
      return Text(
        '超时/失败',
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: const Color(0xFFD84A4A),
        ),
      );
    }
    final color = ms < 1000
        ? const Color(0xFF1E9E6A)
        : ms < 2500
        ? const Color(0xFFD98A1F)
        : const Color(0xFFD84A4A);
    return Text(
      '$ms ms',
      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: color),
    );
  }
}
