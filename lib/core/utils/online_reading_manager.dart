import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../sources/comic_source.dart';

/// 一条在线阅读记录（同时用于阅读历史与收藏）。
class OnlineReadingEntry {
  final String sourceId;
  final String sourceName;
  final String comicId;
  final String title;
  final String author;
  final String coverUrl;
  final String chapterId;
  final String chapterTitle;
  final int chapterIndex;
  final int imageIndex;
  final double scrollProgress;
  final DateTime lastReadAt;
  final bool favorite;
  final DateTime? favoritedAt;

  /// 是否显示在历史记录中（清空历史时收藏项保留但隐藏历史显示）。
  final bool inHistory;

  const OnlineReadingEntry({
    required this.sourceId,
    required this.sourceName,
    required this.comicId,
    required this.title,
    required this.author,
    required this.coverUrl,
    required this.chapterId,
    required this.chapterTitle,
    required this.chapterIndex,
    required this.imageIndex,
    required this.scrollProgress,
    required this.lastReadAt,
    this.favorite = false,
    this.favoritedAt,
    this.inHistory = true,
  });

  String get key => '$sourceId|$comicId';

  OnlineReadingEntry copyWith({
    String? sourceName,
    String? title,
    String? author,
    String? coverUrl,
    String? chapterId,
    String? chapterTitle,
    int? chapterIndex,
    int? imageIndex,
    double? scrollProgress,
    DateTime? lastReadAt,
    bool? favorite,
    DateTime? favoritedAt,
    bool clearFavoritedAt = false,
    bool? inHistory,
  }) {
    return OnlineReadingEntry(
      sourceId: sourceId,
      sourceName: sourceName ?? this.sourceName,
      comicId: comicId,
      title: title ?? this.title,
      author: author ?? this.author,
      coverUrl: coverUrl ?? this.coverUrl,
      chapterId: chapterId ?? this.chapterId,
      chapterTitle: chapterTitle ?? this.chapterTitle,
      chapterIndex: chapterIndex ?? this.chapterIndex,
      imageIndex: imageIndex ?? this.imageIndex,
      scrollProgress: scrollProgress ?? this.scrollProgress,
      lastReadAt: lastReadAt ?? this.lastReadAt,
      favorite: favorite ?? this.favorite,
      favoritedAt: clearFavoritedAt ? null : (favoritedAt ?? this.favoritedAt),
      inHistory: inHistory ?? this.inHistory,
    );
  }

  Map<String, dynamic> toJson() => {
    'sourceId': sourceId,
    'sourceName': sourceName,
    'comicId': comicId,
    'title': title,
    'author': author,
    'coverUrl': coverUrl,
    'chapterId': chapterId,
    'chapterTitle': chapterTitle,
    'chapterIndex': chapterIndex,
    'imageIndex': imageIndex,
    'scrollProgress': scrollProgress,
    'lastReadAt': lastReadAt.toIso8601String(),
    'favorite': favorite,
    'inHistory': inHistory,
    if (favoritedAt != null) 'favoritedAt': favoritedAt!.toIso8601String(),
  };

  static OnlineReadingEntry? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    String readString(String key) => (raw[key] ?? '').toString().trim();
    int readInt(String key) {
      final value = raw[key];
      if (value is num) return value.toInt();
      return int.tryParse(value?.toString() ?? '') ?? 0;
    }

    double readDouble(String key) {
      final value = raw[key];
      if (value is num) return value.toDouble();
      return double.tryParse(value?.toString() ?? '') ?? 0;
    }

    final sourceId = readString('sourceId');
    final comicId = readString('comicId');
    final chapterId = readString('chapterId');
    if (sourceId.isEmpty || comicId.isEmpty) return null;
    final lastReadAt =
        DateTime.tryParse(readString('lastReadAt')) ??
        DateTime.fromMillisecondsSinceEpoch(0);
    final favTime = DateTime.tryParse(readString('favoritedAt'));
    return OnlineReadingEntry(
      sourceId: sourceId,
      sourceName: readString('sourceName'),
      comicId: comicId,
      title: readString('title'),
      author: readString('author'),
      coverUrl: readString('coverUrl'),
      chapterId: chapterId,
      chapterTitle: readString('chapterTitle'),
      chapterIndex: readInt('chapterIndex'),
      imageIndex: readInt('imageIndex'),
      scrollProgress: readDouble('scrollProgress').clamp(0.0, 1.0),
      lastReadAt: lastReadAt,
      favorite: raw['favorite'] == true,
      favoritedAt: favTime,
      inHistory: raw['inHistory'] != false,
    );
  }
}

/// 在线阅读历史与收藏（离线持久化到 online_reading.json）。
class OnlineReadingManager extends ChangeNotifier {
  OnlineReadingManager._();
  static final OnlineReadingManager instance = OnlineReadingManager._();

  static const String _fileName = 'online_reading.json';

  final Map<String, OnlineReadingEntry> _entries = {};
  bool _loaded = false;
  Future<void>? _loading;
  Timer? _saveTimer;
  bool _dirty = false;
  File? _file;

  bool get isLoaded => _loaded;

  /// 最近阅读记录（最新在前；清空历史时收藏项会隐藏但不删除）
  List<OnlineReadingEntry> get historyEntries {
    final list = _entries.values.where((e) => e.inHistory).toList()
      ..sort((a, b) => b.lastReadAt.compareTo(a.lastReadAt));
    return List.unmodifiable(list);
  }

  /// 我的收藏（最近收藏/阅读的在前）
  List<OnlineReadingEntry> get favoriteEntries {
    final list = _entries.values.where((e) => e.favorite).toList()
      ..sort((a, b) {
        final at = a.favoritedAt ?? a.lastReadAt;
        final bt = b.favoritedAt ?? b.lastReadAt;
        return bt.compareTo(at);
      });
    return List.unmodifiable(list);
  }

  OnlineReadingEntry? entryFor(String sourceId, String comicId) =>
      _entries['$sourceId|$comicId'];

  bool isFavorite(String sourceId, String comicId) =>
      _entries['$sourceId|$comicId']?.favorite ?? false;

  Future<void> init() async {
    await ensureLoaded();
  }

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loading ??= _load();
    await _loading;
  }

  Future<void> _load() async {
    try {
      final docs = await getApplicationDocumentsDirectory();
      final file = File(p.join(docs.path, _fileName));
      _file = file;
      if (await file.exists()) {
        final text = await file.readAsString();
        if (text.trim().isNotEmpty) {
          final decoded = jsonDecode(text);
          final rawEntries = decoded is Map ? decoded['entries'] : decoded;
          if (rawEntries is List) {
            for (final raw in rawEntries) {
              final entry = OnlineReadingEntry.fromJson(raw);
              if (entry != null) _entries[entry.key] = entry;
            }
          }
        }
      }
    } catch (_) {
      // 文件损坏或首次启动：按空记录处理，不影响阅读
    }
    _loaded = true;
    _loading = null;
    notifyListeners();
  }

  /// 记录/更新阅读进度；不会改变收藏状态。
  Future<void> recordReading({
    required ComicSource source,
    required SourceComicDetail detail,
    required SourceChapter chapter,
    required int chapterIndex,
    required int imageIndex,
    required double scrollProgress,
  }) async {
    await ensureLoaded();
    final key = '${source.id}|${detail.id}';
    final existing = _entries[key];
    final now = DateTime.now();
    final entry = OnlineReadingEntry(
      sourceId: source.id,
      sourceName: source.name,
      comicId: detail.id,
      title: detail.title.trim().isEmpty ? '未命名漫画' : detail.title.trim(),
      author: detail.author.trim(),
      coverUrl: detail.coverUrl.trim(),
      chapterId: chapter.id,
      chapterTitle: chapter.title.trim(),
      chapterIndex: chapterIndex < 0 ? 0 : chapterIndex,
      imageIndex: imageIndex < 0 ? 0 : imageIndex,
      scrollProgress: scrollProgress.clamp(0.0, 1.0),
      lastReadAt: now,
      favorite: existing?.favorite ?? false,
      favoritedAt: existing?.favoritedAt,
      inHistory: true,
    );
    _entries[key] = entry;
    notifyListeners();
    _scheduleSave();
  }

  /// 切换收藏状态，返回切换后的收藏结果。
  Future<bool> toggleFavorite({
    required ComicSource source,
    required SourceComicDetail detail,
    required SourceChapter chapter,
    required int chapterIndex,
    required int imageIndex,
    required double scrollProgress,
  }) async {
    await ensureLoaded();
    final key = '${source.id}|${detail.id}';
    final existing = _entries[key];
    final now = DateTime.now();
    final nextFavorite = !(existing?.favorite ?? false);
    final entry = OnlineReadingEntry(
      sourceId: source.id,
      sourceName: source.name,
      comicId: detail.id,
      title: detail.title.trim().isEmpty ? '未命名漫画' : detail.title.trim(),
      author: detail.author.trim(),
      coverUrl: detail.coverUrl.trim(),
      chapterId: chapter.id,
      chapterTitle: chapter.title.trim(),
      chapterIndex: chapterIndex < 0 ? 0 : chapterIndex,
      imageIndex: imageIndex < 0 ? 0 : imageIndex,
      scrollProgress: scrollProgress.clamp(0.0, 1.0),
      lastReadAt: existing?.lastReadAt ?? now,
      favorite: nextFavorite,
      favoritedAt: nextFavorite ? now : null,
      inHistory: existing?.inHistory ?? true,
    );
    _entries[key] = entry;
    notifyListeners();
    await _saveNow();
    return nextFavorite;
  }

  /// 设置收藏状态（不改变阅读时间与进度）。
  Future<void> setFavorite(
    String sourceId,
    String comicId,
    bool favorite,
  ) async {
    await ensureLoaded();
    final key = '$sourceId|$comicId';
    final existing = _entries[key];
    if (existing == null) return;
    if (!favorite && !existing.inHistory) {
      _entries.remove(key);
    } else {
      _entries[key] = existing.copyWith(
        favorite: favorite,
        favoritedAt: favorite ? DateTime.now() : null,
        clearFavoritedAt: !favorite,
      );
    }
    notifyListeners();
    await _saveNow();
  }

  /// 删除一条阅读记录（同时取消收藏）。
  Future<void> removeEntry(OnlineReadingEntry entry) async {
    await ensureLoaded();
    if (_entries.remove(entry.key) == null) return;
    notifyListeners();
    await _saveNow();
  }

  /// 一键清空历史记录：删除未收藏记录，收藏项保留但不再显示在历史中。
  Future<void> clearHistory() async {
    await ensureLoaded();
    final removeKeys = <String>[];
    var changed = false;
    for (final entry in _entries.entries.toList()) {
      if (entry.value.favorite) {
        if (entry.value.inHistory) {
          _entries[entry.key] = entry.value.copyWith(inHistory: false);
          changed = true;
        }
      } else {
        removeKeys.add(entry.key);
        changed = true;
      }
    }
    if (!changed) return;
    for (final key in removeKeys) {
      _entries.remove(key);
    }
    notifyListeners();
    await _saveNow();
  }

  /// 删除与指定书架漫画对应的在线阅读历史/收藏。
  ///
  /// 优先按来源 ID 精确匹配，同时按书名兼容其他来源的同名记录。
  Future<void> removeForComic({
    String? sourceId,
    String? comicId,
    String? title,
  }) async {
    await ensureLoaded();
    final normalizedSource = sourceId?.trim() ?? '';
    final normalizedComic = comicId?.trim() ?? '';
    final normalizedTitle = title?.trim() ?? '';
    final hasSourceIdentity =
        normalizedSource.isNotEmpty && normalizedComic.isNotEmpty;
    final keys = _entries.values
        .where((e) {
          if (hasSourceIdentity) {
            return e.sourceId == normalizedSource &&
                e.comicId == normalizedComic;
          }
          return normalizedTitle.isNotEmpty &&
              e.title.trim() == normalizedTitle;
        })
        .map((e) => e.key)
        .toList();
    if (keys.isEmpty) return;
    for (final key in keys) {
      _entries.remove(key);
    }
    notifyListeners();
    await _saveNow();
  }

  void _scheduleSave() {
    _dirty = true;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 400), () {
      _saveTimer = null;
      unawaited(_saveNow());
    });
  }

  Future<void> _saveNow() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    if (!_loaded) return;
    if (!_dirty && _file != null) {
      // 收藏/删除操作即使没有挂起的定时器也直接写盘
    }
    _dirty = false;
    try {
      File? file = _file;
      if (file == null) {
        final docs = await getApplicationDocumentsDirectory();
        file = File(p.join(docs.path, _fileName));
        _file = file;
      }
      final payload = {
        'version': 1,
        'entries': _entries.values.map((e) => e.toJson()).toList(),
      };
      await file.writeAsString(jsonEncode(payload), flush: true);
    } catch (_) {
      _dirty = true;
    }
  }

  /// 立即落盘（供退出/测试使用）。
  Future<void> flush() => _saveNow();

  /// 清除全部数据时同步清空内存中的在线阅读历史与收藏（不写回磁盘）。
  void clearAllData() {
    _saveTimer?.cancel();
    _saveTimer = null;
    _entries.clear();
    _dirty = false;
    _loaded = true;
    _loading = null;
    _file = null;
    notifyListeners();
  }

  @visibleForTesting
  Future<void> resetForTest() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    _entries.clear();
    _loaded = false;
    _loading = null;
    _dirty = false;
    _file = null;
    notifyListeners();
  }
}
