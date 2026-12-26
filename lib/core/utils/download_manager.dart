import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/comic_model.dart';
import '../sources/comic_source.dart';
import '../sources/source_registry.dart';
import 'app_config.dart';
import 'comic_manager.dart';
import 'image_dimension_reader.dart';

/// 后台下载任务状态
enum DownloadTaskStatus { queued, downloading, paused, completed, failed }

/// 单章下载任务
class DownloadChapterTask {
  final String id;
  final String title;
  final int index;
  final int imageCount;
  bool done;

  DownloadChapterTask({
    required this.id,
    required this.title,
    required this.index,
    required this.imageCount,
    this.done = false,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'index': index,
    'imageCount': imageCount,
    'done': done,
  };

  factory DownloadChapterTask.fromJson(Map<String, dynamic> json) {
    return DownloadChapterTask(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      index: (json['index'] as num?)?.toInt() ?? 0,
      imageCount: (json['imageCount'] as num?)?.toInt() ?? 0,
      done: json['done'] == true,
    );
  }
}

/// 后台下载任务（可持久化、可断点续传）
class DownloadTask {
  final String id;
  final String sourceId;
  final String sourceName;
  final String comicId;
  final String title;
  final String author;
  final String coverUrl;
  final String comicDirName;
  final int skippedLockedChapters;
  final List<DownloadChapterTask> chapters;
  final DateTime createdAt;

  DownloadTaskStatus status;
  DateTime updatedAt;

  /// 已下载图片数 / 预计总图片数
  int downloadedImages;
  int plannedImages;
  int downloadedBytes;

  /// 当前章节进度（用于章节内平滑进度条）
  int currentChapterTotal;
  int currentChapterDone;

  /// 实时速度/预计剩余时间（不持久化）
  double speedBytesPerSec;
  int? etaSeconds;

  String statusMessage;
  String? error;

  DownloadTask({
    required this.id,
    required this.sourceId,
    required this.sourceName,
    required this.comicId,
    required this.title,
    required this.author,
    required this.coverUrl,
    required this.comicDirName,
    required this.skippedLockedChapters,
    required this.chapters,
    required this.createdAt,
    required this.updatedAt,
    this.status = DownloadTaskStatus.queued,
    this.downloadedImages = 0,
    this.plannedImages = 0,
    this.downloadedBytes = 0,
    this.currentChapterTotal = 0,
    this.currentChapterDone = 0,
    this.speedBytesPerSec = 0,
    this.etaSeconds,
    this.statusMessage = '等待下载',
    this.error,
  });

  int get totalChapters => chapters.length;
  int get completedChapters => chapters.where((c) => c.done).length;
  bool get isActive =>
      status == DownloadTaskStatus.downloading ||
      status == DownloadTaskStatus.queued;
  bool get isPaused => status == DownloadTaskStatus.paused;
  bool get isCompleted => status == DownloadTaskStatus.completed;
  bool get isFailed => status == DownloadTaskStatus.failed;

  double get progress {
    if (chapters.isEmpty) return 0;
    if (status == DownloadTaskStatus.completed) return 1;
    final done = completedChapters.toDouble();
    if (status == DownloadTaskStatus.downloading && currentChapterTotal > 0) {
      final frac = (currentChapterDone / currentChapterTotal).clamp(0.0, 1.0);
      return ((done + frac) / chapters.length).clamp(0.0, 1.0);
    }
    return (done / chapters.length).clamp(0.0, 1.0);
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'sourceId': sourceId,
    'sourceName': sourceName,
    'comicId': comicId,
    'title': title,
    'author': author,
    'coverUrl': coverUrl,
    'comicDirName': comicDirName,
    'skippedLockedChapters': skippedLockedChapters,
    'chapters': chapters.map((c) => c.toJson()).toList(),
    'status': status.name,
    'downloadedImages': downloadedImages,
    'plannedImages': plannedImages,
    'downloadedBytes': downloadedBytes,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
    'statusMessage': statusMessage,
    'error': error,
  };

  factory DownloadTask.fromJson(Map<String, dynamic> json) {
    final chaptersRaw = json['chapters'];
    final chapters = <DownloadChapterTask>[];
    if (chaptersRaw is List) {
      for (final item in chaptersRaw) {
        if (item is Map) {
          chapters.add(
            DownloadChapterTask.fromJson(Map<String, dynamic>.from(item)),
          );
        }
      }
    }
    DownloadTaskStatus status = DownloadTaskStatus.queued;
    final statusName = json['status']?.toString();
    for (final value in DownloadTaskStatus.values) {
      if (value.name == statusName) {
        status = value;
        break;
      }
    }
    final created =
        DateTime.tryParse(json['createdAt']?.toString() ?? '') ??
        DateTime.now();
    final updated =
        DateTime.tryParse(json['updatedAt']?.toString() ?? '') ?? created;
    return DownloadTask(
      id: json['id']?.toString() ?? '',
      sourceId: json['sourceId']?.toString() ?? '',
      sourceName: json['sourceName']?.toString() ?? '',
      comicId: json['comicId']?.toString() ?? '',
      title: json['title']?.toString() ?? '漫画',
      author: json['author']?.toString() ?? '',
      coverUrl: json['coverUrl']?.toString() ?? '',
      comicDirName: json['comicDirName']?.toString() ?? '',
      skippedLockedChapters:
          (json['skippedLockedChapters'] as num?)?.toInt() ?? 0,
      chapters: chapters,
      createdAt: created,
      updatedAt: updated,
      status: status,
      downloadedImages: (json['downloadedImages'] as num?)?.toInt() ?? 0,
      plannedImages: (json['plannedImages'] as num?)?.toInt() ?? 0,
      downloadedBytes: (json['downloadedBytes'] as num?)?.toInt() ?? 0,
      statusMessage: json['statusMessage']?.toString() ?? '等待下载',
      error: json['error']?.toString(),
    );
  }
}

/// 全局后台下载管理器
///
/// - 单例在应用进程内持续运行，页面退出不会中断下载
/// - 任务队列与章节进度持久化到 `download_tasks.json`
/// - 应用重启后自动恢复未完成任务，已下载图片自动跳过（断点续传）
class DownloadManager extends ChangeNotifier {
  DownloadManager._();
  static final DownloadManager instance = DownloadManager._();

  /// 同时下载的任务数上限；超出的任务按加入顺序排队。
  static const int maxConcurrentTasks = 3;

  final List<DownloadTask> _tasks = [];
  final Set<String> _cancelRequested = {};
  final Set<String> _threadSwitchRequested = {};
  final Set<String> _activeTaskIds = {};
  final Set<String> _persistedDone = {};
  final Map<String, List<({DateTime t, int bytes})>> _speedSamples = {};
  final Map<String, ComicSource> _testSources = {};
  Future<void> _saveChain = Future<void>.value();
  Future<void> _libraryChain = Future<void>.value();

  bool _initialized = false;
  bool _pumping = false;
  Timer? _ticker;
  File? _taskFile;
  Directory? _comicsDir;

  List<DownloadTask> get tasks => List<DownloadTask>.unmodifiable(_tasks);

  bool get hasActiveTasks => _tasks.any(
    (t) =>
        t.status == DownloadTaskStatus.downloading ||
        t.status == DownloadTaskStatus.queued,
  );

  DownloadTask? get activeOrLatest {
    for (final t in _tasks) {
      if (t.status == DownloadTaskStatus.downloading) return t;
    }
    for (final t in _tasks) {
      if (t.status == DownloadTaskStatus.queued) return t;
    }
    return _tasks.isEmpty ? null : _tasks.first;
  }

  int get activeCount => _tasks.where((t) => t.isActive).length;
  int get completedCount => _tasks.where((t) => t.isCompleted).length;

  DownloadTask? taskById(String id) {
    for (final task in _tasks) {
      if (task.id == id) return task;
    }
    return null;
  }

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    try {
      final docs = await getApplicationDocumentsDirectory();
      _comicsDir = Directory(p.join(docs.path, 'comics'));
      _taskFile = File(p.join(docs.path, 'download_tasks.json'));
      await _load();
    } catch (e) {
      debugPrint('下载管理器初始化失败: $e');
    }
    _ticker ??= Timer.periodic(const Duration(milliseconds: 500), (_) {
      var changed = false;
      for (final task in _tasks) {
        if (task.status == DownloadTaskStatus.downloading) {
          _updateMetrics(task);
          changed = true;
        }
      }
      if (changed) notifyListeners();
    });
    if (_tasks.any((t) => t.status == DownloadTaskStatus.queued)) {
      unawaited(_pump());
    }
  }

  Future<void> _load() async {
    final file = _taskFile;
    if (file == null || !await file.exists()) return;
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! List) return;
      _tasks.clear();
      for (final item in decoded) {
        if (item is! Map) continue;
        final task = DownloadTask.fromJson(Map<String, dynamic>.from(item));
        // 退出应用时正在下载/排队的任务：下次进入自动继续
        if (task.status == DownloadTaskStatus.downloading) {
          task.status = DownloadTaskStatus.queued;
          task.statusMessage = '等待继续下载';
        }
        _tasks.add(task);
      }
    } catch (e) {
      debugPrint('读取下载任务失败: $e');
    }
  }

  Future<void> _save({bool force = false}) async {
    final file = _taskFile;
    if (file == null) return;
    if (!force) {
      // 简单节流：同一任务短时间多次触发只写一次（最多每 250ms 一次）
      if (_persistedDone.contains('busy')) return;
      _persistedDone.add('busy');
      Future<void>.delayed(const Duration(milliseconds: 250), () async {
        _persistedDone.remove('busy');
        await _save(force: true);
      });
      return;
    }
    final snapshot = jsonEncode(_tasks.map((t) => t.toJson()).toList());
    final next = _saveChain.then((_) async {
      try {
        await file.writeAsString(snapshot, flush: true);
      } catch (e) {
        debugPrint('保存下载任务失败: $e');
      }
    });
    _saveChain = next;
    await next;
  }

  /// 添加任务到下载队列末尾；已在进行中的任务不会被暂停。
  /// 同时最多运行 [maxConcurrentTasks] 个任务，其余按顺序排队。
  Future<DownloadTask> enqueue({
    required ComicSource source,
    required SourceComicDetail detail,
    required List<SourceChapter> chapters,
  }) async {
    await init();
    final manager = ComicManager();
    try {
      await manager.loadComics();
    } catch (e) {
      debugPrint('加载书架列表失败，继续创建下载: $e');
    }
    final comicsDir = _comicsDir ??= Directory(
      p.join((await getApplicationDocumentsDirectory()).path, 'comics'),
    );
    if (!await comicsDir.exists()) await comicsDir.create(recursive: true);

    final existingNames = <String>{
      ...manager.comics.map((c) => c.name),
      ..._tasks.map((t) => t.comicDirName),
    };
    final baseName = _sanitizeComicName(detail.title);
    final comicName = _chooseUniqueName(
      baseName,
      existingNames,
      comicsDir,
      source.name,
    );
    final unlocked = chapters.where((c) => !c.locked).toList();
    final planned = unlocked.fold<int>(
      0,
      (sum, ch) => sum + (ch.imageCount > 0 ? ch.imageCount : 0),
    );
    final now = DateTime.now();
    final task = DownloadTask(
      id: '${now.microsecondsSinceEpoch}-${_tasks.length}',
      sourceId: source.id,
      sourceName: source.name,
      comicId: detail.id,
      title: detail.title.trim().isEmpty ? '漫画' : detail.title.trim(),
      author: detail.author,
      coverUrl: detail.coverUrl,
      comicDirName: comicName,
      skippedLockedChapters: chapters.length - unlocked.length,
      chapters: [
        for (var i = 0; i < unlocked.length; i++)
          DownloadChapterTask(
            id: unlocked[i].id,
            title: unlocked[i].title.trim().isEmpty
                ? '第 ${i + 1} 话'
                : unlocked[i].title.trim(),
            index: i + 1,
            imageCount: unlocked[i].imageCount,
          ),
      ],
      createdAt: now,
      updatedAt: now,
      plannedImages: planned,
      statusMessage: '等待下载',
    );
    _tasks.add(task);
    await _save(force: true);
    notifyListeners();
    unawaited(_pump());
    return task;
  }

  /// 下载线程数变化时调用：暂停所有正在下载的任务，待当前并发请求收尾后
  /// 自动按新线程数恢复下载（已下载图片会跳过，任务保持原队列顺序）。
  /// 返回是否有正在下载的任务被切换。
  bool applyThreadChange() {
    final active = _tasks
        .where(
          (task) =>
              _activeTaskIds.contains(task.id) &&
              task.status == DownloadTaskStatus.downloading,
        )
        .toList();
    if (active.isEmpty) return false;
    for (final task in active) {
      _threadSwitchRequested.add(task.id);
      task.status = DownloadTaskStatus.paused;
      task.statusMessage = '切换线程中，暂停下载…';
      task.speedBytesPerSec = 0;
      task.etaSeconds = null;
      task.updatedAt = DateTime.now();
    }
    notifyListeners();
    return true;
  }

  Future<void> _requeueForThreadSwitch(DownloadTask task) async {
    if (!_threadSwitchRequested.remove(task.id)) return;
    task.status = DownloadTaskStatus.queued;
    task.statusMessage = '已切换为 ${AppConfig().downloadThreads} 线程，正在继续…';
    task.currentChapterTotal = 0;
    task.currentChapterDone = 0;
    task.updatedAt = DateTime.now();
    await _save(force: true);
    notifyListeners();
  }

  Future<void> pause(String taskId) async {
    final task = taskById(taskId);
    if (task == null) return;
    if (task.status != DownloadTaskStatus.downloading &&
        task.status != DownloadTaskStatus.queued) {
      return;
    }
    task.status = DownloadTaskStatus.paused;
    task.speedBytesPerSec = 0;
    task.etaSeconds = null;
    task.statusMessage = '已暂停';
    task.updatedAt = DateTime.now();
    await _save(force: true);
    notifyListeners();
  }

  Future<void> resume(String taskId) async {
    final task = taskById(taskId);
    if (task == null) return;
    if (task.status == DownloadTaskStatus.completed ||
        task.status == DownloadTaskStatus.downloading ||
        task.status == DownloadTaskStatus.queued) {
      return;
    }
    if (_cancelRequested.contains(taskId)) return;
    task.status = DownloadTaskStatus.queued;
    task.error = null;
    task.statusMessage = '等待下载';
    task.updatedAt = DateTime.now();
    await _save(force: true);
    notifyListeners();
    unawaited(_pump());
  }

  /// 取消未完成任务（删除已下载的临时目录与任务）；移除已完成记录不删书架内容
  Future<void> removeTask(String taskId) async {
    final task = taskById(taskId);
    if (task == null) return;
    if (_activeTaskIds.contains(taskId) ||
        task.status == DownloadTaskStatus.downloading) {
      _cancelRequested.add(taskId);
      task.status = DownloadTaskStatus.paused;
      task.statusMessage = '正在取消…';
      task.speedBytesPerSec = 0;
      task.etaSeconds = null;
      notifyListeners();
      return;
    }
    _tasks.remove(task);
    if (task.status != DownloadTaskStatus.completed) {
      await _deleteTaskDir(task);
    }
    await _save(force: true);
    notifyListeners();
  }

  Future<void> clearCompleted() async {
    _tasks.removeWhere((t) => t.status == DownloadTaskStatus.completed);
    await _save(force: true);
    notifyListeners();
  }

  Future<void> _deleteTaskDir(DownloadTask task) async {
    try {
      final comicsDir = _comicsDir;
      if (comicsDir == null) return;
      final dir = Directory(p.join(comicsDir.path, task.comicDirName));
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
  }

  Future<void> _pump() async {
    if (_pumping) return;
    _pumping = true;
    try {
      while (_activeTaskIds.length < maxConcurrentTasks) {
        DownloadTask? next;
        for (final task in _tasks) {
          if (task.status == DownloadTaskStatus.queued &&
              !_activeTaskIds.contains(task.id)) {
            next = task;
            break;
          }
        }
        if (next == null) break;
        _activeTaskIds.add(next.id);
        unawaited(_runTask(next));
      }
    } finally {
      _pumping = false;
    }
  }

  Future<void> _runTask(DownloadTask task) async {
    try {
      await _processTask(task);
    } catch (e) {
      if (!task.isCompleted && !task.isFailed) {
        _fail(task, _errorMessage(e));
      }
    } finally {
      _activeTaskIds.remove(task.id);
      _threadSwitchRequested.remove(task.id);
      if (_cancelRequested.remove(task.id)) {
        _tasks.remove(task);
        await _deleteTaskDir(task);
        await _save(force: true);
      }
      notifyListeners();
      unawaited(_pump());
    }
  }

  /// 串行写入书架，避免多个任务同时完成时并发写 comics.json 互相覆盖。
  Future<void> _addComicToLibrary(Comic comic) {
    final next = _libraryChain.then((_) async {
      final manager = ComicManager();
      try {
        await manager.loadComics();
      } catch (_) {}
      await manager.addComic(comic);
    });
    _libraryChain = next.catchError((Object _) {});
    return next;
  }

  Future<void> _processTask(DownloadTask task) async {
    task.status = DownloadTaskStatus.downloading;
    task.error = null;
    task.statusMessage = '准备下载…';
    task.speedBytesPerSec = 0;
    task.etaSeconds = null;
    task.updatedAt = DateTime.now();
    notifyListeners();

    final source = _sourceById(task.sourceId);
    if (source == null) {
      _fail(task, '站点脚本不存在或已删除：${task.sourceName}');
      return;
    }
    final comicsDir =
        _comicsDir ??
        Directory(
          p.join((await getApplicationDocumentsDirectory()).path, 'comics'),
        );
    _comicsDir = comicsDir;
    final comicDir = Directory(p.join(comicsDir.path, task.comicDirName));
    if (!await comicDir.exists()) await comicDir.create(recursive: true);

    // 重新扫描已下载图片，实现断点续传（不依赖上次保存的计数）
    await _rescanExisting(task, comicDir);
    _speedSamples[task.id] = [];

    // 封面（存在则跳过，失败不致命）
    try {
      if (task.coverUrl.trim().isNotEmpty) {
        final hasCover = await _findCover(comicDir) != null;
        if (!hasCover) {
          task.statusMessage = '正在下载封面…';
          notifyListeners();
          final bytes = await source.fetchImageBytes(task.coverUrl);
          final ext = _extensionForBytes(bytes);
          await File(
            p.join(comicDir.path, 'cover.$ext'),
          ).writeAsBytes(bytes, flush: true);
        }
      }
    } catch (e) {
      debugPrint('下载封面失败（继续下载章节）: $e');
    }

    final errors = <String>[];
    for (var ci = 0; ci < task.chapters.length; ci++) {
      final chapter = task.chapters[ci];
      if (chapter.done) continue;
      if (!_canContinue(task)) {
        await _requeueForThreadSwitch(task);
        return;
      }

      task.statusMessage = '正在获取章节：${chapter.title}';
      task.currentChapterTotal = 0;
      task.currentChapterDone = 0;
      task.updatedAt = DateTime.now();
      notifyListeners();

      List<SourceImage> images;
      try {
        images = await source.getChapterImages(chapter.id);
      } catch (e) {
        errors.add('《${chapter.title}》: ${_errorMessage(e)}');
        continue;
      }
      if (!_canContinue(task)) {
        await _requeueForThreadSwitch(task);
        return;
      }
      if (images.isEmpty) {
        errors.add('《${chapter.title}》没有可用图片');
        continue;
      }

      final chapterDir = Directory(
        p.join(comicDir.path, 'chapters', (ci + 1).toString().padLeft(3, '0')),
      );
      if (!await chapterDir.exists()) await chapterDir.create(recursive: true);
      final existing = _scanChapterDir(chapterDir);
      var matched = 0;
      for (var i = 0; i < images.length; i++) {
        if (existing.containsKey(i)) matched++;
      }
      task.currentChapterTotal = images.length;
      task.currentChapterDone = matched;
      if (task.plannedImages <
          task.downloadedImages + (images.length - matched)) {
        task.plannedImages = task.downloadedImages + (images.length - matched);
      }
      task.statusMessage = '正在下载：${chapter.title}';
      notifyListeners();

      final results = await _downloadChapterImages(
        task: task,
        source: source,
        images: images,
        chapterDir: chapterDir,
        existing: existing,
      );
      if (task.status == DownloadTaskStatus.paused ||
          task.status == DownloadTaskStatus.failed ||
          _cancelRequested.contains(task.id)) {
        await _requeueForThreadSwitch(task);
        await _save(force: true);
        return;
      }

      final savedCount = results.where((f) => f != null).length;
      final failedCount = images.length - savedCount;
      if (savedCount == 0 || failedCount > savedCount) {
        errors.add('《${chapter.title}》失败图片过多（$failedCount/${images.length}）');
      } else {
        chapter.done = true;
        if (failedCount > 0) {
          errors.add('《${chapter.title}》有 $failedCount 张图片失败');
        }
      }
      task.currentChapterTotal = 0;
      task.currentChapterDone = 0;
      task.statusMessage = chapter.done
          ? '已完成：${chapter.title}'
          : '章节失败：${chapter.title}';
      task.updatedAt = DateTime.now();
      await _save(force: true);
      notifyListeners();
    }

    if (!_canContinue(task)) {
      await _requeueForThreadSwitch(task);
      return;
    }

    if (task.completedChapters == 0) {
      _fail(task, errors.isEmpty ? '没有可下载的公开章节' : errors.first);
      return;
    }

    // 部分章节失败时仍将成功章节加入书架，避免整本被单个异常章节拖垮
    try {
      final comic = await _buildComic(task, comicDir);
      if (comic == null) {
        _fail(task, '下载目录中没有可用图片');
        return;
      }
      await _addComicToLibrary(comic);
      task.status = DownloadTaskStatus.completed;
      task.statusMessage = errors.isEmpty
          ? '已完成，已加入书架'
          : '已完成（${errors.length} 项异常），已加入书架';
      task.error = errors.isEmpty ? null : errors.join('；');
      task.speedBytesPerSec = 0;
      task.etaSeconds = 0;
      task.currentChapterTotal = 0;
      task.currentChapterDone = 0;
      task.updatedAt = DateTime.now();
      await _save(force: true);
      notifyListeners();
    } catch (e) {
      _fail(task, '写入书架失败：${_errorMessage(e)}');
    }
  }

  bool _canContinue(DownloadTask task) =>
      task.status == DownloadTaskStatus.downloading &&
      !_cancelRequested.contains(task.id);

  void _fail(DownloadTask task, String message) {
    task.status = DownloadTaskStatus.failed;
    task.error = message;
    task.statusMessage = '下载失败';
    task.speedBytesPerSec = 0;
    task.etaSeconds = null;
    task.updatedAt = DateTime.now();
    _save(force: true);
    notifyListeners();
  }

  ComicSource? _sourceById(String id) {
    final testSource = _testSources[id];
    if (testSource != null) return testSource;
    for (final source in SourceRegistry.all) {
      if (source.id == id) return source;
    }
    return null;
  }

  @visibleForTesting
  void registerTestSource(ComicSource source) {
    _testSources[source.id] = source;
  }

  @visibleForTesting
  void resetForTest() {
    _ticker?.cancel();
    _ticker = null;
    _tasks.clear();
    _cancelRequested.clear();
    _threadSwitchRequested.clear();
    _activeTaskIds.clear();
    _speedSamples.clear();
    _persistedDone.clear();
    _testSources.clear();
    _initialized = false;
    _pumping = false;
    _taskFile = null;
    _comicsDir = null;
    _saveChain = Future<void>.value();
    _libraryChain = Future<void>.value();
  }

  Future<List<File?>> _downloadChapterImages({
    required DownloadTask task,
    required ComicSource source,
    required List<SourceImage> images,
    required Directory chapterDir,
    required Map<int, File> existing,
  }) async {
    final maxConcurrency = AppConfig().downloadThreads.clamp(1, 8);
    const maxAttempts = 3;
    final results = List<File?>.filled(images.length, null);
    var nextIndex = 0;
    final missingIndices = <int>[];
    for (var i = 0; i < images.length; i++) {
      if (existing.containsKey(i)) {
        results[i] = existing[i];
      } else {
        missingIndices.add(i);
      }
    }
    if (missingIndices.isEmpty) return results;

    Future<void> worker() async {
      while (true) {
        if (!_canContinue(task)) return;
        if (nextIndex >= missingIndices.length) return;
        final i = missingIndices[nextIndex++];
        final img = images[i];
        final baseName = (i + 1).toString().padLeft(3, '0');

        for (var attempt = 0; attempt < maxAttempts; attempt++) {
          if (!_canContinue(task)) return;
          try {
            final bytes = await source.fetchImageBytes(img.url);
            final ext = _extensionForBytes(bytes);
            final file = File(p.join(chapterDir.path, '$baseName.$ext'));
            await file.writeAsBytes(bytes, flush: true);
            results[i] = file;
            task.downloadedImages++;
            task.downloadedBytes += bytes.length;
            task.currentChapterDone++;
            task.updatedAt = DateTime.now();
            _addSpeedSample(task);
            _updateMetrics(task);
            notifyListeners();
            break;
          } catch (e) {
            if (attempt >= maxAttempts - 1) {
              debugPrint('图片下载失败 (${img.url}): $e');
            } else {
              await Future<void>.delayed(
                Duration(milliseconds: 250 * (attempt + 1)),
              );
            }
          }
        }
      }
    }

    final workerCount = math.min(
      maxConcurrency,
      math.max(1, missingIndices.length),
    );
    await Future.wait(List.generate(workerCount, (_) => worker()));
    return results;
  }

  Map<int, File> _scanChapterDir(Directory dir) {
    final result = <int, File>{};
    if (!dir.existsSync()) return result;
    final reg = RegExp(
      r'^(\d+)\.(jpg|jpeg|png|webp|gif)$',
      caseSensitive: false,
    );
    for (final entity in dir.listSync()) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      final m = reg.firstMatch(name);
      if (m == null) continue;
      final seq = int.tryParse(m.group(1)!);
      if (seq == null || seq <= 0) continue;
      result[seq - 1] = entity;
    }
    return result;
  }

  Future<void> _rescanExisting(DownloadTask task, Directory comicDir) async {
    var count = 0;
    var bytes = 0;
    for (var i = 0; i < task.chapters.length; i++) {
      final dir = Directory(
        p.join(comicDir.path, 'chapters', (i + 1).toString().padLeft(3, '0')),
      );
      final map = _scanChapterDir(dir);
      count += map.length;
      for (final file in map.values) {
        try {
          bytes += await file.length();
        } catch (_) {}
      }
    }
    task.downloadedImages = count;
    task.downloadedBytes = bytes;
    if (task.plannedImages < count) task.plannedImages = count;
  }

  Future<Comic?> _buildComic(DownloadTask task, Directory comicDir) async {
    final chapters = <Chapter>[];
    var chapterNumber = 1;
    for (var i = 0; i < task.chapters.length; i++) {
      final ch = task.chapters[i];
      final dir = Directory(
        p.join(comicDir.path, 'chapters', (i + 1).toString().padLeft(3, '0')),
      );
      final map = _scanChapterDir(dir);
      if (map.isEmpty) continue;
      final indices = map.keys.toList()..sort();
      final images = <ComicImage>[];
      for (var j = 0; j < indices.length; j++) {
        final file = map[indices[j]]!;
        int width = 1920;
        int height = 1080;
        try {
          final size = await ImageDimensionReader.read(file.path);
          if (size != null && size.width > 0 && size.height > 0) {
            width = size.width.round();
            height = size.height.round();
          }
        } catch (_) {}
        images.add(ComicImage(file.path, width, height, j));
      }
      chapters.add(Chapter(chapterNumber, dir.path, images, title: ch.title));
      chapterNumber++;
    }
    if (chapters.isEmpty) return null;
    final cover = await _findCover(comicDir);
    return Comic(
      task.comicDirName,
      chapters,
      originalChapterCount: chapters.length,
      coverImagePath: cover?.path ?? chapters.first.images.first.path,
      type: 'comic',
    );
  }

  Future<File?> _findCover(Directory comicDir) async {
    if (!await comicDir.exists()) return null;
    final reg = RegExp(
      r'^cover\.(jpg|jpeg|png|webp|gif)$',
      caseSensitive: false,
    );
    await for (final entity in comicDir.list()) {
      if (entity is File && reg.hasMatch(p.basename(entity.path))) {
        return entity;
      }
    }
    return null;
  }

  void _addSpeedSample(DownloadTask task) {
    final list = _speedSamples.putIfAbsent(task.id, () => []);
    final now = DateTime.now();
    list.add((t: now, bytes: task.downloadedBytes));
    final cutoff = now.subtract(const Duration(seconds: 6));
    list.removeWhere((s) => s.t.isBefore(cutoff));
    if (list.length > 30) list.removeRange(0, list.length - 30);
  }

  void _updateMetrics(DownloadTask task) {
    final samples = _speedSamples[task.id];
    double speed = 0;
    if (samples != null && samples.length >= 2) {
      final first = samples.first;
      final last = samples.last;
      final dtMs = last.t.difference(first.t).inMilliseconds;
      final dBytes = last.bytes - first.bytes;
      if (dtMs > 300 && dBytes > 0) {
        speed = dBytes * 1000 / dtMs;
      }
    }
    if (speed <= 0 && task.speedBytesPerSec > 0) {
      // 连续下载中短暂没有新样本（正在拉取大图）时保留最近速度
      final last = samples?.isNotEmpty == true ? samples!.last.t : null;
      if (last != null &&
          DateTime.now().difference(last) < const Duration(seconds: 5)) {
        speed = task.speedBytesPerSec;
      }
    }
    task.speedBytesPerSec = speed;
    if (speed > 0) {
      final remainingImages = math.max(
        0,
        task.plannedImages - task.downloadedImages,
      );
      final avgBytes = task.downloadedImages > 0
          ? task.downloadedBytes / task.downloadedImages
          : 0.0;
      if (remainingImages == 0 && task.plannedImages > 0) {
        task.etaSeconds = 0;
      } else if (remainingImages > 0 && avgBytes > 0) {
        task.etaSeconds = math.max(
          1,
          ((remainingImages * avgBytes) / speed).round(),
        );
      } else {
        task.etaSeconds = null;
      }
    } else if (task.isCompleted) {
      task.etaSeconds = 0;
    } else {
      task.etaSeconds = null;
    }
  }

  static String _sanitizeComicName(String raw) {
    var name = raw.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F\x7F]'), '').trim();
    name = name.replaceAll(RegExp(r'[. ]+$'), '');
    return name.isEmpty ? '漫画' : name;
  }

  static String _chooseUniqueName(
    String baseName,
    Set<String> existingNames,
    Directory comicsDir,
    String sourceName,
  ) {
    bool isUnique(String name) {
      if (existingNames.contains(name)) return false;
      return !Directory(p.join(comicsDir.path, name)).existsSync();
    }

    if (isUnique(baseName)) return baseName;
    final fallback = '$baseName ($sourceName)';
    if (isUnique(fallback)) return fallback;
    for (var i = 2; i < 100000; i++) {
      final candidate = '$baseName ($i)';
      if (isUnique(candidate)) return candidate;
    }
    return '$baseName (${DateTime.now().millisecondsSinceEpoch})';
  }

  static String _extensionForBytes(Uint8List bytes) {
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return 'jpg';
    }
    if (bytes.length >= 4 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'png';
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'webp';
    }
    if (bytes.length >= 4 &&
        bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x38) {
      return 'gif';
    }
    return 'jpg';
  }

  static String _errorMessage(Object error) {
    final text = error.toString();
    if (text.startsWith('Exception: ')) {
      return text.substring('Exception: '.length);
    }
    return text;
  }
}

/// 下载速度/流量/剩余时间格式化工具
class DownloadFormat {
  DownloadFormat._();

  static String bytes(int value) {
    if (value <= 0) return '0 B';
    if (value < 1024) return '$value B';
    if (value < 1024 * 1024) return '${(value / 1024).toStringAsFixed(1)} KB';
    if (value < 1024 * 1024 * 1024) {
      return '${(value / 1024 / 1024).toStringAsFixed(1)} MB';
    }
    return '${(value / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
  }

  static String speed(double bytesPerSecond) {
    if (bytesPerSecond <= 0) return '计算中…';
    if (bytesPerSecond < 1024) {
      return '${bytesPerSecond.toStringAsFixed(0)} B/s';
    }
    if (bytesPerSecond < 1024 * 1024) {
      return '${(bytesPerSecond / 1024).toStringAsFixed(1)} KB/s';
    }
    return '${(bytesPerSecond / 1024 / 1024).toStringAsFixed(2)} MB/s';
  }

  static String eta(int? seconds) {
    if (seconds == null) return '计算中…';
    if (seconds <= 0) return '即将完成';
    if (seconds < 60) return '约 $seconds 秒';
    if (seconds < 3600) {
      final m = seconds ~/ 60;
      final s = seconds % 60;
      return s == 0 ? '约 $m 分钟' : '约 $m 分 $s 秒';
    }
    final h = seconds ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    return '约 $h 小时 $m 分';
  }
}
