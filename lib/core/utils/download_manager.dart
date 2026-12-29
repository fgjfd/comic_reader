import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../models/comic_model.dart';
import '../sources/comic_source.dart';
import '../sources/source_registry.dart';
import 'app_config.dart';
import 'comic_manager.dart';
import 'image_dimension_reader.dart';
import 'storage_paths.dart';

/// 后台下载任务状态
enum DownloadTaskStatus { queued, downloading, paused, completed, failed }

/// 单章下载任务
class DownloadChapterTask {
  final String id;
  final String title;

  /// 旧版本地顺序号（新任务仍写入，兼容旧目录）
  final int index;

  /// 源站章节原始序号（用于书架章节号、跳章与缺失章节间隔）
  final int sourceIndex;

  /// 稳定章节目录名（基于源章节 ID 哈希；旧任务为空走历史目录）
  final String? dirKey;

  /// 章节图片总数（获取到真实图片列表后会更新为准确数量）
  int imageCount;

  /// 该章节已成功保存的图片数（用于章节级进度展示）
  int downloadedImages;

  /// 该章节最近一次失败原因；成功后清空
  String? error;
  bool done;

  /// 本次任务是否需要原子替换已有章节（下载到临时目录，成功后覆盖旧目录）
  bool replaceExisting;

  /// 章节已入库但仍有图片缺失（用于完成后重试失败图片）
  bool incomplete;

  /// 该章节当前是否正在下载（仅内存状态，不持久化）
  bool downloading;

  DownloadChapterTask({
    required this.id,
    required this.title,
    required this.index,
    int? sourceIndex,
    this.dirKey,
    required this.imageCount,
    this.downloadedImages = 0,
    this.error,
    this.done = false,
    this.replaceExisting = false,
    this.incomplete = false,
    this.downloading = false,
  }) : sourceIndex = sourceIndex ?? index;

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'index': index,
    'sourceIndex': sourceIndex,
    'dirKey': dirKey,
    'imageCount': imageCount,
    'downloadedImages': downloadedImages,
    if (error != null) 'error': error,
    'done': done,
    'replaceExisting': replaceExisting,
    'incomplete': incomplete,
  };

  factory DownloadChapterTask.fromJson(Map<String, dynamic> json) {
    final index = (json['index'] as num?)?.toInt() ?? 0;
    return DownloadChapterTask(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      index: index,
      sourceIndex: (json['sourceIndex'] as num?)?.toInt() ?? index,
      dirKey: json['dirKey']?.toString(),
      imageCount: (json['imageCount'] as num?)?.toInt() ?? 0,
      downloadedImages: (json['downloadedImages'] as num?)?.toInt() ?? 0,
      error: json['error']?.toString(),
      done: json['done'] == true,
      replaceExisting: json['replaceExisting'] == true,
      incomplete: json['incomplete'] == true,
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

  /// 该任务创建时使用的下载根目录（旧任务为空时回退默认 comics 目录）
  final String downloadDir;

  /// 源站完整章节总数（用于书架显示“共 X 章 / Y 章可用”）
  final int sourceTotalChapters;

  /// 是否拥有整个漫画目录（true=新书；false=合并到已有书架漫画，取消时不能删原书）
  final bool ownsComicDir;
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

  /// 实时速度（用于内部统计）/ 总体估算剩余时间（秒）
  double speedBytesPerSec;
  int? etaSeconds;

  /// 任务累计处于下载状态的时间（毫秒），用于按整体进度估算剩余时间
  int activeDownloadMs;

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
    this.downloadDir = '',
    this.sourceTotalChapters = 0,
    this.ownsComicDir = true,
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
    this.activeDownloadMs = 0,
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

  /// 失败/待补全的章节数量（实际失败章节 + 部分图片缺失章节）。
  /// 下载中尚未轮到或尚未结束的章节不计入异常。
  int get failedChapterCount => chapters.where((c) {
    if (c.incomplete) return true;
    if ((c.error?.trim().isNotEmpty ?? false)) return true;
    if (!c.done &&
        (status == DownloadTaskStatus.completed ||
            status == DownloadTaskStatus.failed)) {
      return true;
    }
    return false;
  }).length;

  bool get hasFailedChapters => failedChapterCount > 0;

  /// 仍需要下载的章节数（开启“跳过失败章节”时排除已跳过等待重试的失败章节）。
  int get remainingChaptersToDownload {
    final skipFailed = AppConfig().skipFailedChapters;
    return chapters.where((c) {
      if (c.done) return false;
      if (skipFailed && (c.error?.trim().isNotEmpty ?? false)) return false;
      return true;
    }).length;
  }

  /// 是否显示在「下载失败」列表或提供重试失败章节入口
  bool get isFailedOrIncomplete =>
      status == DownloadTaskStatus.failed ||
      (status == DownloadTaskStatus.completed && hasFailedChapters);

  double get progress {
    if (chapters.isEmpty) return 0;
    if (status == DownloadTaskStatus.completed) return 1;
    var done = 0;
    var partial = 0.0;
    for (final chapter in chapters) {
      if (chapter.done) {
        done++;
      } else if (chapter.imageCount > 0) {
        partial += (chapter.downloadedImages / chapter.imageCount).clamp(
          0.0,
          1.0,
        );
      }
    }
    return ((done + partial) / chapters.length).clamp(0.0, 1.0);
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
    'downloadDir': downloadDir,
    'skippedLockedChapters': skippedLockedChapters,
    'sourceTotalChapters': sourceTotalChapters,
    'ownsComicDir': ownsComicDir,
    'chapters': chapters.map((c) => c.toJson()).toList(),
    'status': status.name,
    'downloadedImages': downloadedImages,
    'plannedImages': plannedImages,
    'downloadedBytes': downloadedBytes,
    'activeDownloadMs': activeDownloadMs,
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
      downloadDir: json['downloadDir']?.toString() ?? '',
      skippedLockedChapters:
          (json['skippedLockedChapters'] as num?)?.toInt() ?? 0,
      sourceTotalChapters: (json['sourceTotalChapters'] as num?)?.toInt() ?? 0,
      ownsComicDir: json['ownsComicDir'] != false,
      chapters: chapters,
      createdAt: created,
      updatedAt: updated,
      status: status,
      downloadedImages: (json['downloadedImages'] as num?)?.toInt() ?? 0,
      plannedImages: (json['plannedImages'] as num?)?.toInt() ?? 0,
      downloadedBytes: (json['downloadedBytes'] as num?)?.toInt() ?? 0,
      activeDownloadMs: (json['activeDownloadMs'] as num?)?.toInt() ?? 0,
      statusMessage: json['statusMessage']?.toString() ?? '等待下载',
      error: json['error']?.toString(),
    );
  }
}

class _ChapterRetryDirective {
  final Set<String> chapterIds = <String>{};
  bool targetOnly = false;
  bool resumePaused = false;
}

class _NetworkPauseException implements Exception {
  const _NetworkPauseException();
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

  /// 当前没有可重试的失败/异常章节时返回 0。
  int get retryableChapterCount {
    var count = 0;
    for (final task in _tasks) {
      final doneStatus =
          task.status == DownloadTaskStatus.completed ||
          task.status == DownloadTaskStatus.failed;
      for (final chapter in task.chapters) {
        if (chapter.downloading) continue;
        if (chapter.incomplete ||
            (chapter.error?.trim().isNotEmpty ?? false) ||
            (!chapter.done && doneStatus)) {
          count++;
        }
      }
    }
    return count;
  }

  /// 是否有失败任务需要整体重试（例如站点脚本/写入书架等非章节级失败）。
  bool get hasRetryableTask =>
      retryableChapterCount > 0 ||
      _tasks.any((task) => task.status == DownloadTaskStatus.failed);

  /// 新书首批入库所需的成功章节数（不足时下载完整任务后入库）。
  static const int firstBatchChapters = 10;

  static const MethodChannel _backgroundChannel = MethodChannel(
    'com.example.comic/background_download',
  );
  bool _backgroundServiceRunning = false;
  String? _lastBackgroundNotification;
  DateTime _lastBackgroundUpdate = DateTime.fromMillisecondsSinceEpoch(0);

  final List<DownloadTask> _tasks = [];
  final Set<String> _cancelRequested = {};
  final Set<String> _threadSwitchRequested = {};
  final Set<String> _activeTaskIds = {};
  final Set<String> _persistedDone = {};
  final Map<String, _ChapterRetryDirective> _retryDirectives = {};
  final Map<String, List<({DateTime t, int bytes})>> _speedSamples = {};

  /// 测试用：覆盖网络可用性检测（返回是否联网）
  @visibleForTesting
  Future<bool> Function()? debugNetworkAvailabilityProbe;

  int _lastNetworkCheckMs = 0;
  bool _lastNetworkCheckOk = true;
  final Map<String, ComicSource> _testSources = {};
  Future<void> _saveChain = Future<void>.value();
  Future<void> _libraryChain = Future<void>.value();

  bool _initialized = false;
  bool _suppressPersistence = false;
  bool _pumping = false;
  int _libraryRevision = 0;
  Timer? _ticker;
  Timer? _comicSaveTimer;
  File? _taskFile;

  /// 书架下载内容变更计数（首页监听后刷新书架）
  int get libraryRevision => _libraryRevision;

  /// 查找已有的下载漫画：优先同源同漫画 ID，其次同名下载漫画。
  /// 本地导入漫画没有 sourceId，不会参与匹配。
  Future<Comic?> findExistingComic({
    required String sourceId,
    required String comicId,
    String? title,
  }) async {
    final manager = ComicManager();
    try {
      final exact = await manager.findDownloadedComic(
        sourceId: sourceId,
        comicId: comicId,
      );
      if (exact != null) return exact;
      if (title != null && title.trim().isNotEmpty) {
        return await manager.findSameNameDownloadedComic(title);
      }
    } catch (_) {}
    return null;
  }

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
      final docs = await StoragePaths.appRoot();
      await StoragePaths.downloadDir();
      _taskFile = File(p.join(docs.path, StoragePaths.tasksFileName));
      await _load();
    } catch (e) {
      debugPrint('下载管理器初始化失败: $e');
    }
    _ticker ??= Timer.periodic(const Duration(milliseconds: 500), (_) {
      var changed = false;
      for (final task in _tasks) {
        if (task.status == DownloadTaskStatus.downloading) {
          task.activeDownloadMs += 500;
          _updateMetrics(task);
          changed = true;
        }
      }
      _syncBackgroundDownloadService();
      if (changed) notifyListeners();
    });
    if (_tasks.any((t) => t.status == DownloadTaskStatus.queued)) {
      unawaited(_pump());
    }
    _syncBackgroundDownloadService(force: true);
  }

  /// 设置中修改下载位置后刷新后续新任务使用的目录（已有任务保持各自原目录）。
  Future<void> refreshDownloadDirectory() async {
    await StoragePaths.downloadDir();
    notifyListeners();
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
    if (_suppressPersistence) return;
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
  /// [mergeComicName] 非空且匹配当前源/漫画时合并到已有书架漫画。
  Future<DownloadTask> enqueue({
    required ComicSource source,
    required SourceComicDetail detail,
    required List<SourceChapter> chapters,
    String? mergeComicName,
    int? sourceTotalChapters,
  }) async {
    _suppressPersistence = false;
    await init();
    final manager = ComicManager();
    try {
      await manager.loadComics();
    } catch (e) {
      debugPrint('加载书架列表失败，继续创建下载: $e');
    }
    final comicsDir = await StoragePaths.downloadDir();
    if (!await comicsDir.exists()) await comicsDir.create(recursive: true);

    Comic? existingTarget;
    final targetName = mergeComicName?.trim() ?? '';
    if (targetName.isNotEmpty) {
      for (final comic in manager.comics) {
        if (comic.name == targetName &&
            comic.type == 'comic' &&
            comic.sourceId != null &&
            comic.sourceComicId != null) {
          existingTarget = comic;
          break;
        }
      }
    }

    String comicName;
    if (existingTarget != null) {
      comicName = existingTarget.name;
    } else {
      final existingNames = <String>{
        ...manager.comics.map((c) => c.name),
        ..._tasks.map((t) => t.comicDirName),
      };
      final baseName = _sanitizeComicName(detail.title);
      comicName = _chooseUniqueName(
        baseName,
        existingNames,
        comicsDir,
        source.name,
      );
    }
    final existingChapterIds =
        existingTarget?.chapters
            .map((chapter) => chapter.sourceChapterId)
            .whereType<String>()
            .toSet() ??
        const <String>{};
    final existingChapterNumbers =
        existingTarget?.chapters.map((chapter) => chapter.number).toSet() ??
        const <int>{};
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
      downloadDir: comicsDir.path,
      skippedLockedChapters: chapters.length - unlocked.length,
      sourceTotalChapters:
          sourceTotalChapters != null && sourceTotalChapters > 0
          ? sourceTotalChapters
          : (detail.chapters.isNotEmpty
                ? detail.chapters.length
                : unlocked.length),
      ownsComicDir: existingTarget == null,
      chapters: [
        for (var i = 0; i < unlocked.length; i++)
          () {
            final sourceIndex = unlocked[i].index > 0
                ? unlocked[i].index
                : i + 1;
            return DownloadChapterTask(
              id: unlocked[i].id,
              title: unlocked[i].title.trim().isEmpty
                  ? '第 $sourceIndex 话'
                  : unlocked[i].title.trim(),
              index: i + 1,
              sourceIndex: sourceIndex,
              dirKey: _chapterDirKey(unlocked[i].id),
              imageCount: unlocked[i].imageCount,
              replaceExisting:
                  existingChapterIds.contains(unlocked[i].id) ||
                  existingChapterNumbers.contains(sourceIndex),
            );
          }(),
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
    _syncBackgroundDownloadService(force: true);
    return task;
  }

  /// 同步 Android 前台下载服务通知，保证 App 在后台或阅读页时下载不被系统暂停。
  void _syncBackgroundDownloadService({bool force = false}) {
    final active = _tasks
        .where(
          (t) =>
              t.status == DownloadTaskStatus.downloading ||
              t.status == DownloadTaskStatus.queued,
        )
        .toList();
    if (active.isEmpty) {
      if (_backgroundServiceRunning) {
        _backgroundServiceRunning = false;
        _lastBackgroundNotification = null;
        unawaited(_invokeBackgroundMethod('stop'));
      }
      return;
    }
    final now = DateTime.now();
    if (!force &&
        _backgroundServiceRunning &&
        now.difference(_lastBackgroundUpdate) <
            const Duration(milliseconds: 900)) {
      return;
    }
    final downloading = active
        .where((t) => t.status == DownloadTaskStatus.downloading)
        .toList();
    final queuedCount = active.length - downloading.length;
    final String message;
    final int progress;
    if (active.length == 1) {
      final task = active.single;
      final raw = task.status == DownloadTaskStatus.downloading
          ? '《${task.title}》${task.statusMessage}'
          : '《${task.title}》排队中';
      message = raw.length > 60 ? '${raw.substring(0, 60)}…' : raw;
      progress = task.plannedImages > 0
          ? (task.progress * 100).clamp(0, 100).round()
          : -1;
    } else {
      final planned = active.fold<int>(
        0,
        (sum, t) => sum + math.max(t.plannedImages, t.downloadedImages),
      );
      final downloaded = active.fold<int>(
        0,
        (sum, t) => sum + t.downloadedImages,
      );
      message = queuedCount > 0
          ? '${downloading.length} 个任务下载中 · $queuedCount 个排队'
          : '${downloading.length} 个任务同时下载中';
      progress = planned > 0
          ? ((downloaded / planned) * 100).clamp(0, 100).round()
          : -1;
    }
    final signature = '鲸阅后台下载|$message|$progress';
    if (!force &&
        signature == _lastBackgroundNotification &&
        _backgroundServiceRunning) {
      return;
    }
    _lastBackgroundUpdate = now;
    _lastBackgroundNotification = signature;
    _backgroundServiceRunning = true;
    unawaited(
      _invokeBackgroundMethod('start', {
        'title': '鲸阅后台下载',
        'message': message,
        'progress': progress,
      }),
    );
  }

  Future<void> _invokeBackgroundMethod(
    String method, [
    Map<String, dynamic>? args,
  ]) async {
    try {
      await _backgroundChannel.invokeMethod(method, args);
    } catch (_) {
      // 非 Android 或测试环境无原生通道时忽略
    }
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
    _syncBackgroundDownloadService(force: true);
  }

  Future<void> resume(String taskId) async {
    final task = taskById(taskId);
    if (task == null) return;
    _suppressPersistence = false;
    _lastNetworkCheckMs = 0;
    if (task.status == DownloadTaskStatus.downloading ||
        task.status == DownloadTaskStatus.queued) {
      return;
    }
    final retryingCompleted = task.status == DownloadTaskStatus.completed;
    if (retryingCompleted) {
      // 已完成但存在异常章节：只重试失败章节与图片缺失章节。
      if (!task.hasFailedChapters) return;
      final targetIds = <String>[];
      for (final chapter in task.chapters) {
        if (chapter.done &&
            (chapter.incomplete ||
                (chapter.error?.trim().isNotEmpty ?? false))) {
          chapter.done = false;
          chapter.incomplete = false;
          // 已入库章节重新下载时先写临时目录，成功后原子替换，避免破坏旧内容。
          chapter.replaceExisting = true;
        }
        if (!chapter.done) targetIds.add(chapter.id);
      }
      final directive =
          _retryDirectives[task.id] ?? _ChapterRetryDirective();
      directive.targetOnly = true;
      directive.resumePaused = false;
      directive.chapterIds.addAll(targetIds);
      _retryDirectives[task.id] = directive;
    }
    if (_cancelRequested.contains(taskId)) return;
    if (!retryingCompleted) _retryDirectives.remove(taskId);
    task.status = DownloadTaskStatus.queued;
    task.error = null;
    task.statusMessage = retryingCompleted ? '等待重试失败章节' : '等待下载';
    // 上一轮完成时进度按 100% 计算，重试时恢复为按章节统计。
    task.currentChapterTotal = 0;
    task.currentChapterDone = 0;
    task.updatedAt = DateTime.now();
    await _save(force: true);
    notifyListeners();
    unawaited(_pump());
    _syncBackgroundDownloadService(force: true);
  }

  /// 单独重试某一失败/图片缺失章节。
  ///
  /// - 任务正在下载/排队时：把该章节加入优先重试队列，不等待其它章节全部结束；
  /// - 任务已暂停/失败/已完成时：只重新执行这一个章节，完成后恢复相应任务状态。
  Future<bool> retryChapter(String taskId, String chapterId) async {
    _suppressPersistence = false;
    final task = taskById(taskId);
    if (task == null) return false;
    final index = task.chapters.indexWhere((c) => c.id == chapterId);
    if (index < 0) return false;
    final chapter = task.chapters[index];
    if (chapter.downloading) return false;
    if (chapter.done && !chapter.incomplete) return false;

    final existingDirective = _retryDirectives[taskId];
    if (existingDirective != null &&
        existingDirective.chapterIds.contains(chapterId) &&
        (task.status == DownloadTaskStatus.downloading ||
            task.status == DownloadTaskStatus.queued)) {
      return true;
    }

    final bool wasDone = chapter.done;
    chapter.done = false;
    chapter.incomplete = false;
    chapter.error = null;
    chapter.downloadedImages = 0;
    if (wasDone) {
      // 已入库但图片缺失的章节，重试时先下到临时目录再原子替换旧内容。
      chapter.replaceExisting = true;
    }

    final directive = existingDirective ?? _ChapterRetryDirective();
    directive.chapterIds.add(chapterId);
    _retryDirectives[taskId] = directive;

    if (task.status == DownloadTaskStatus.downloading ||
        task.status == DownloadTaskStatus.queued) {
      // 进行中的任务：不改变整体状态，worker 会在当前章节处理完后优先执行该章节。
      task.updatedAt = DateTime.now();
      await _save(force: true);
      notifyListeners();
      if (task.status == DownloadTaskStatus.queued) {
        unawaited(_pump());
      }
      _syncBackgroundDownloadService(force: true);
      return true;
    }

    final previousStatus = task.status;
    directive.targetOnly = true;
    directive.resumePaused = previousStatus == DownloadTaskStatus.paused;
    task.status = DownloadTaskStatus.queued;
    task.error = null;
    task.statusMessage = '等待重试：${chapter.title}';
    task.currentChapterTotal = 0;
    task.currentChapterDone = 0;
    task.speedBytesPerSec = 0;
    task.etaSeconds = null;
    task.updatedAt = DateTime.now();
    await _save(force: true);
    notifyListeners();
    unawaited(_pump());
    _syncBackgroundDownloadService(force: true);
    return true;
  }

  /// 一键重试：重置全部失败/图片缺失章节，并重新排队所有需要重试的任务。
  /// 返回本次重置/发起重试的章节或任务数量；没有可重试内容返回 0。
  Future<int> retryAllFailed() async {
    _suppressPersistence = false;
    var retried = 0;
    var changed = false;
    for (final task in _tasks) {
      final bool active =
          task.status == DownloadTaskStatus.downloading ||
          task.status == DownloadTaskStatus.queued;
      final bool wasCompleted = task.status == DownloadTaskStatus.completed;
      final bool wasFailed = task.status == DownloadTaskStatus.failed;
      final bool wasPaused = task.status == DownloadTaskStatus.paused;
      final List<DownloadChapterTask> targets = [];
      for (final chapter in task.chapters) {
        if (chapter.downloading) continue;
        final bool needsRetry =
            chapter.incomplete ||
            (chapter.error?.trim().isNotEmpty ?? false) ||
            (!chapter.done && (wasCompleted || wasFailed));
        if (!needsRetry) continue;
        targets.add(chapter);
      }
      if (targets.isNotEmpty) {
        for (final chapter in targets) {
          final bool wasDone = chapter.done;
          chapter.done = false;
          chapter.incomplete = false;
          chapter.error = null;
          chapter.downloadedImages = 0;
          if (wasDone) chapter.replaceExisting = true;
          retried++;
          changed = true;
        }
      }

      if (active) {
        if (targets.isNotEmpty) {
          final directive =
              _retryDirectives[task.id] ?? _ChapterRetryDirective();
          directive.chapterIds.addAll(targets.map((c) => c.id));
          _retryDirectives[task.id] = directive;
          task.updatedAt = DateTime.now();
          if (task.status == DownloadTaskStatus.queued) unawaited(_pump());
        }
        continue;
      }

      if (wasCompleted || wasFailed || wasPaused) {
        // 已暂停任务只有确实存在失败章节时才自动重试；
        // 失败任务即使没有章节级目标（如站点/入库失败）也重新入队。
        if (targets.isEmpty && !wasFailed) continue;
        final directive =
            _retryDirectives[task.id] ?? _ChapterRetryDirective();
        directive.targetOnly = true;
        directive.resumePaused = wasPaused;
        directive.chapterIds.addAll(targets.map((c) => c.id));
        _retryDirectives[task.id] = directive;
        task.status = DownloadTaskStatus.queued;
        task.error = null;
        task.statusMessage = targets.isEmpty ? '等待重试任务' : '等待一键重试';
        task.currentChapterTotal = 0;
        task.currentChapterDone = 0;
        task.speedBytesPerSec = 0;
        task.etaSeconds = null;
        task.updatedAt = DateTime.now();
        if (targets.isEmpty) retried++;
        changed = true;
      }
    }
    if (!changed) return 0;
    await _save(force: true);
    notifyListeners();
    unawaited(_pump());
    _syncBackgroundDownloadService(force: true);
    return retried;
  }

  bool _isNetworkFailure(Object error) {
    if (error is SocketException ||
        error is TimeoutException ||
        error is HttpException ||
        error is HandshakeException ||
        error is TlsException) {
      return true;
    }
    final text = error.toString().toLowerCase();
    const markers = [
      'socketexception',
      'failed host lookup',
      'network is unreachable',
      'no route to host',
      'connection refused',
      'connection reset',
      'connection closed',
      'connection timed out',
      'connection error',
      'timeoutexception',
      'handshakeexception',
      'tlsexception',
      '网络不可用',
      '网络请求超时',
      '网络请求失败',
      '网络连接',
      '请求超时',
      'http 502',
      'http 503',
      'http 504',
      'http 429',
    ];
    return markers.any(text.contains);
  }

  Future<bool> _hasNetworkConnectionForTask(DownloadTask task) async {
    final probe = debugNetworkAvailabilityProbe;
    if (probe != null) return probe();
    // 单元测试里注入的假源不依赖真实网络；没有覆盖探针时视为可用，
    // 避免测试环境无网卡时误暂停。
    if (_testSources.containsKey(task.sourceId)) return true;

    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastNetworkCheckMs < 5000) return _lastNetworkCheckOk;
    var ok = false;
    try {
      final interfaces = await NetworkInterface.list(
        includeLoopback: false,
        type: InternetAddressType.any,
      );
      if (interfaces.isNotEmpty) {
        // 有网卡不代表真的联网（如无信号的 Wi-Fi / 移动网络），
        // 再做一次轻量 DNS 解析确认能访问外网。
        final addresses = await InternetAddress.lookup(
          'www.baidu.com',
        ).timeout(const Duration(seconds: 2));
        ok = addresses.isNotEmpty;
      }
    } catch (_) {
      ok = false;
    }
    _lastNetworkCheckMs = now;
    _lastNetworkCheckOk = ok;
    return ok;
  }

  void _pauseTaskForNetwork(DownloadTask task, {bool offline = false}) {
    _lastNetworkCheckMs = 0;
    task.status = DownloadTaskStatus.paused;
    task.error = null;
    task.statusMessage = offline ? '未检测到网络，已暂停下载' : '网络连接异常，已暂停下载';
    task.speedBytesPerSec = 0;
    task.etaSeconds = null;
    task.currentChapterTotal = 0;
    task.currentChapterDone = 0;
    task.updatedAt = DateTime.now();
    for (final chapter in task.chapters) {
      chapter.downloading = false;
    }
  }

  int? _takePendingRetryIndex(DownloadTask task) {
    final directive = _retryDirectives[task.id];
    if (directive == null || directive.chapterIds.isEmpty) return null;
    while (directive.chapterIds.isNotEmpty) {
      final chapterId = directive.chapterIds.first;
      directive.chapterIds.remove(chapterId);
      final index = task.chapters.indexWhere((c) => c.id == chapterId);
      if (index >= 0) return index;
    }
    return null;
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
    _retryDirectives.remove(taskId);
    if (task.status != DownloadTaskStatus.completed) {
      await _deleteTaskDir(task);
    }
    await _save(force: true);
    notifyListeners();
  }

  Future<void> clearCompleted() async {
    final removedIds = _tasks
        .where((t) => t.status == DownloadTaskStatus.completed)
        .map((t) => t.id)
        .toList();
    _tasks.removeWhere((t) => t.status == DownloadTaskStatus.completed);
    for (final id in removedIds) {
      _retryDirectives.remove(id);
    }
    await _save(force: true);
    notifyListeners();
  }

  Future<void> _deleteTaskDir(DownloadTask task) async {
    try {
      final comicsDir = await _taskComicsDir(task);
      final dir = Directory(p.join(comicsDir.path, task.comicDirName));
      if (!task.ownsComicDir) {
        // 合并任务只清理自己的临时替换目录，绝不删除已有书架漫画。
        await _cleanupTaskTempDirs(task, dir);
        return;
      }
      if (await dir.exists()) await dir.delete(recursive: true);
      final manager = ComicManager();
      try {
        await manager.loadComics();
      } catch (_) {}
      final index = manager.comics.indexWhere(
        (c) =>
            c.name == task.comicDirName &&
            c.sourceId == task.sourceId &&
            c.sourceComicId == task.comicId,
      );
      if (index >= 0) {
        manager.comics.removeAt(index);
        _libraryRevision++;
        await manager.saveComics();
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> _cleanupTaskTempDirs(
    DownloadTask task,
    Directory comicDir,
  ) async {
    final chaptersDir = Directory(p.join(comicDir.path, 'chapters'));
    if (!await chaptersDir.exists()) return;
    final prefix = _tempPrefix(task);
    await for (final entity in chaptersDir.list()) {
      if (entity is Directory && p.basename(entity.path).startsWith(prefix)) {
        try {
          await entity.delete(recursive: true);
        } catch (_) {}
      }
    }
  }

  Future<Directory> _taskComicsDir(DownloadTask task) async {
    final custom = task.downloadDir.trim();
    final dir = custom.isNotEmpty
        ? Directory(custom)
        : await StoragePaths.defaultDownloadDir();
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// 清除全部应用数据前调用：停止活动任务并清空内存任务列表。
  /// 磁盘目录/持久化文件由 AppDataManager 统一清理。
  Future<void> clearAllForDataClear() async {
    _suppressPersistence = true;
    _comicSaveTimer?.cancel();
    _comicSaveTimer = null;
    for (final task in _tasks) {
      if (task.status == DownloadTaskStatus.downloading ||
          task.status == DownloadTaskStatus.queued) {
        task.status = DownloadTaskStatus.paused;
        task.statusMessage = '已停止';
      }
    }
    _tasks.clear();
    _cancelRequested.clear();
    _threadSwitchRequested.clear();
    _activeTaskIds.clear();
    _persistedDone.clear();
    _speedSamples.clear();
    _retryDirectives.clear();
    _backgroundServiceRunning = false;
    _lastBackgroundNotification = null;
    _lastBackgroundUpdate = DateTime.fromMillisecondsSinceEpoch(0);
    await _invokeBackgroundMethod('stop');
    notifyListeners();
  }

  static String _chapterDirKey(String chapterId) {
    final digest = sha1.convert(utf8.encode(chapterId)).toString();
    return 'c_${digest.substring(0, 20)}';
  }

  String _tempPrefix(DownloadTask task) => '.tmp_${task.id}_';

  String _chapterDirName(DownloadChapterTask chapter, int index) {
    final key = chapter.dirKey;
    if (key != null && key.isNotEmpty) return key;
    // 兼容旧任务：历史版本按本地顺序 chapters/001、002...
    return (chapter.index > 0 ? chapter.index : index + 1).toString().padLeft(
      3,
      '0',
    );
  }

  Directory _finalChapterDir(
    Directory comicDir,
    DownloadChapterTask chapter,
    int index,
  ) => Directory(
    p.join(comicDir.path, 'chapters', _chapterDirName(chapter, index)),
  );

  Directory _workChapterDir(
    Directory comicDir,
    DownloadTask task,
    DownloadChapterTask chapter,
    int index,
  ) {
    if (!chapter.replaceExisting) {
      return _finalChapterDir(comicDir, chapter, index);
    }
    final name = '${_tempPrefix(task)}${_chapterDirName(chapter, index)}';
    return Directory(p.join(comicDir.path, 'chapters', name));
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

  void _scheduleComicSave() {
    _comicSaveTimer?.cancel();
    _comicSaveTimer = Timer(const Duration(milliseconds: 800), () {
      _comicSaveTimer = null;
      final next = _libraryChain.then((_) async {
        try {
          await ComicManager().saveComics();
        } catch (e) {
          debugPrint('保存书架增量失败: $e');
        }
      });
      _libraryChain = next.catchError((Object _) {});
    });
  }

  String _bookChapterKey(Chapter chapter) {
    final id = chapter.sourceChapterId;
    if (id != null && id.isNotEmpty) return 'id:$id';
    return 'legacy:${chapter.number}:${chapter.path}';
  }

  String _taskChapterKey(DownloadChapterTask chapter) => 'id:${chapter.id}';

  int _compareChapters(Chapter a, Chapter b) {
    final byNumber = a.number.compareTo(b.number);
    if (byNumber != 0) return byNumber;
    final byTitle = (a.title ?? '').compareTo(b.title ?? '');
    if (byTitle != 0) return byTitle;
    return a.path.compareTo(b.path);
  }

  Future<Chapter?> _buildChapterFromDir(
    DownloadChapterTask chapterTask,
    Directory dir,
    int fallbackIndex,
  ) async {
    final map = _scanChapterDir(dir);
    if (map.isEmpty) return null;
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
    if (images.isEmpty) return null;
    final number = chapterTask.sourceIndex > 0
        ? chapterTask.sourceIndex
        : (chapterTask.index > 0 ? chapterTask.index : fallbackIndex + 1);
    return Chapter(
      number,
      dir.path,
      images,
      title: chapterTask.title.isEmpty ? null : chapterTask.title,
      sourceChapterId: chapterTask.id,
    );
  }

  /// 增量写入/合并书架中的下载漫画；返回是否存在可用的书架条目。
  Future<bool> _publishTaskBook(
    DownloadTask task,
    Directory comicDir, {
    DownloadChapterTask? updatedChapter,
    required bool forcePublish,
    bool forceSave = false,
  }) async {
    if (forceSave) {
      _comicSaveTimer?.cancel();
      _comicSaveTimer = null;
    }
    var published = false;
    final next = _libraryChain.then((_) async {
      final manager = ComicManager();
      try {
        await manager.loadComics();
      } catch (_) {}
      Comic? existing;
      for (final comic in manager.comics) {
        if (comic.type == 'comic' &&
            comic.name == task.comicDirName &&
            comic.sourceId != null &&
            comic.sourceComicId != null) {
          existing = comic;
          break;
        }
      }
      existing ??= await manager.findDownloadedComic(
        sourceId: task.sourceId,
        comicId: task.comicId,
      );
      final doneCount = task.chapters.where((c) => c.done).length;

      if (existing == null) {
        final threshold = math.min(firstBatchChapters, task.chapters.length);
        if (!forcePublish && doneCount < threshold) return;
        if (doneCount == 0) return;
        final chapters = <Chapter>[];
        for (var i = 0; i < task.chapters.length; i++) {
          final ch = task.chapters[i];
          if (!ch.done) continue;
          final built = await _buildChapterFromDir(
            ch,
            _finalChapterDir(comicDir, ch, i),
            i,
          );
          if (built != null) chapters.add(built);
        }
        if (chapters.isEmpty) return;
        chapters.sort(_compareChapters);
        final cover = await _findCover(comicDir);
        final comic = Comic(
          task.comicDirName,
          chapters,
          originalChapterCount: task.sourceTotalChapters > 0
              ? math.max(task.sourceTotalChapters, chapters.length)
              : chapters.length,
          coverImagePath: cover?.path ?? chapters.first.images.first.path,
          type: 'comic',
          sourceId: task.sourceId,
          sourceComicId: task.comicId,
          sourceName: task.sourceName,
        );
        await manager.upsertDownloadedComic(comic);
        _libraryRevision++;
        published = true;
        await manager.saveComics();
        notifyListeners();
        return;
      }

      final map = <String, Chapter>{};
      for (final old in existing.chapters) {
        map[_bookChapterKey(old)] = old;
      }
      var changed = false;

      Future<void> mergeTaskChapter(int index) async {
        final ch = task.chapters[index];
        if (!ch.done) return;
        final built = await _buildChapterFromDir(
          ch,
          _finalChapterDir(comicDir, ch, index),
          index,
        );
        if (built == null) return;
        final newKey = _taskChapterKey(ch);
        final replaced = <Chapter>[];
        map.removeWhere((key, value) {
          if (key == newKey) return true;
          if (value.number == built.number) {
            replaced.add(value);
            return true;
          }
          return false;
        });
        map[newKey] = built;
        changed = true;
        await _deleteOrphanChapterDirs(replaced, built.path, comicDir);
      }

      if (updatedChapter != null && updatedChapter.done) {
        final idx = task.chapters.indexOf(updatedChapter);
        if (idx >= 0) await mergeTaskChapter(idx);
      }
      if (forcePublish) {
        for (var i = 0; i < task.chapters.length; i++) {
          final ch = task.chapters[i];
          if (!ch.done) continue;
          if (identical(ch, updatedChapter)) continue;
          // 结束任务时重建本次任务已完成章节，保证替换/崩溃恢复后的路径与页码一致。
          await mergeTaskChapter(i);
        }
      }

      if (!changed) {
        published = true;
        if (forceSave) await manager.saveComics();
        return;
      }
      final chapters = map.values.toList()..sort(_compareChapters);
      final cover = await _findCover(comicDir);
      final comic = Comic(
        existing.name,
        chapters,
        originalChapterCount: math.max(
          math.max(existing.originalChapterCount, task.sourceTotalChapters),
          chapters.length,
        ),
        coverImagePath:
            cover?.path ??
            existing.coverImagePath ??
            chapters.first.images.first.path,
        type: 'comic',
        sourceId: task.sourceId,
        sourceComicId: task.comicId,
        sourceName: task.sourceName,
      );
      await manager.upsertDownloadedComic(comic, existingName: existing.name);
      _libraryRevision++;
      published = true;
      if (forceSave) {
        await manager.saveComics();
      } else {
        _scheduleComicSave();
      }
      notifyListeners();
    });
    _libraryChain = next.catchError((Object _) {});
    await next;
    return published;
  }

  Future<void> _deleteOrphanChapterDirs(
    List<Chapter> oldChapters,
    String keepPath,
    Directory comicDir,
  ) async {
    if (oldChapters.isEmpty) return;
    final root = p.normalize(p.join(comicDir.path, 'chapters'));
    final keep = p.normalize(keepPath);
    final visited = <String>{};
    for (final old in oldChapters) {
      final path = p.normalize(old.path);
      if (path == keep || !visited.add(path)) continue;
      if (!p.isWithin(root, path)) continue;
      try {
        final dir = Directory(path);
        if (await dir.exists()) await dir.delete(recursive: true);
      } catch (_) {}
    }
  }

  Future<void> _processTask(DownloadTask task) async {
    task.status = DownloadTaskStatus.downloading;
    task.error = null;
    task.statusMessage = '准备下载…';
    task.speedBytesPerSec = 0;
    task.etaSeconds = null;
    task.updatedAt = DateTime.now();
    for (final chapter in task.chapters) {
      chapter.downloading = false;
    }
    notifyListeners();

    if (!await _hasNetworkConnectionForTask(task)) {
      _pauseTaskForNetwork(task, offline: true);
      await _save(force: true);
      notifyListeners();
      _syncBackgroundDownloadService(force: true);
      return;
    }

    final source = _sourceById(task.sourceId);
    if (source == null) {
      _fail(task, '站点脚本不存在或已删除：${task.sourceName}');
      return;
    }
    final comicsDir = await _taskComicsDir(task);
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

    final directiveAtStart = _retryDirectives[task.id];
    final targetOnly = directiveAtStart?.targetOnly ?? false;
    final resumePausedAfterTarget = directiveAtStart?.resumePaused ?? false;

    final attempted = <int>{};
    var cursor = 0;
    int? takeNextChapter() {
      if (!_canContinue(task)) return null;
      // 重试章节始终优先：只要当前章节出现空闲下载位，就立刻开始重试章节。
      final pendingRetry = _takePendingRetryIndex(task);
      if (pendingRetry != null) {
        attempted.add(pendingRetry);
        return pendingRetry;
      }
      if (targetOnly) return null;
      final skipFailed = AppConfig().skipFailedChapters;
      while (cursor < task.chapters.length &&
          (task.chapters[cursor].done ||
              attempted.contains(cursor) ||
              (skipFailed &&
                  !task.chapters[cursor].done &&
                  (task.chapters[cursor].error?.trim().isNotEmpty ?? false)))) {
        cursor++;
      }
      if (cursor >= task.chapters.length) return null;
      final index = cursor++;
      attempted.add(index);
      return index;
    }

    final chapterConcurrency = AppConfig().downloadChapterConcurrency.clamp(
      1,
      4,
    );
    final workerCount = math.max(
      1,
      math.min(chapterConcurrency, task.chapters.length),
    );
    Future<void> chapterWorker() async {
      while (_canContinue(task)) {
        final ci = takeNextChapter();
        if (ci == null) break;
        await _processOneChapter(task, ci, source, comicDir);
      }
    }

    // 外层循环用于兜底：若所有 worker 刚退出时刚好收到新的章节重试请求，
    // 立即重新拉起 worker 优先处理重试章节。
    while (_canContinue(task)) {
      await Future.wait(List.generate(workerCount, (_) => chapterWorker()));
      final pendingDirective = _retryDirectives[task.id];
      if (pendingDirective == null || pendingDirective.chapterIds.isEmpty) {
        break;
      }
    }

    for (final chapter in task.chapters) {
      chapter.downloading = false;
    }
    if (!_canContinue(task)) {
      await _requeueForThreadSwitch(task);
      return;
    }

    final directive = _retryDirectives[task.id];
    if (directive != null && directive.chapterIds.isEmpty) {
      _retryDirectives.remove(task.id);
    }

    if (targetOnly &&
        resumePausedAfterTarget &&
        task.chapters.any((c) => !c.done || c.incomplete)) {
      task.status = DownloadTaskStatus.paused;
      task.speedBytesPerSec = 0;
      task.etaSeconds = null;
      task.statusMessage = '已暂停';
      task.updatedAt = DateTime.now();
      await _save(force: true);
      notifyListeners();
      _syncBackgroundDownloadService(force: true);
      return;
    }

    final allErrors = _collectChapterErrors(task);
    if (task.completedChapters == 0) {
      _fail(task, allErrors.isEmpty ? '没有可下载的公开章节' : allErrors.first);
      return;
    }

    // 部分章节失败时仍保留成功章节；此处最终同步全部已完成章节到书架。
    try {
      final published = await _publishTaskBook(
        task,
        comicDir,
        forcePublish: true,
        forceSave: true,
      );
      if (!published) {
        _fail(task, '下载目录中没有可用图片');
        return;
      }
      await _cleanupTaskTempDirs(task, comicDir);
      task.status = DownloadTaskStatus.completed;
      task.statusMessage = allErrors.isEmpty
          ? '已完成，已加入书架'
          : '已完成（${allErrors.length} 项异常），已加入书架';
      task.error = allErrors.isEmpty ? null : allErrors.join('；');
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

  void _refreshActiveStatus(DownloadTask task, {required String fallback}) {
    final activeCount = task.chapters.where((c) => c.downloading).length;
    task.statusMessage = activeCount > 1
        ? '同时下载 $activeCount 个章节'
        : fallback;
    task.updatedAt = DateTime.now();
    _updateOverallEta(task);
  }

  Future<void> _processOneChapter(
    DownloadTask task,
    int ci,
    ComicSource source,
    Directory comicDir,
  ) async {
    final chapter = task.chapters[ci];
    if (chapter.done) return;
    chapter.downloading = true;
    _refreshActiveStatus(task, fallback: '正在获取章节：${chapter.title}');
    notifyListeners();

    if (!await _hasNetworkConnectionForTask(task)) {
      _pauseTaskForNetwork(task, offline: true);
      await _save(force: true);
      notifyListeners();
      _syncBackgroundDownloadService(force: true);
      return;
    }

    List<SourceImage> images;
    try {
      images = await source.getChapterImages(chapter.id);
    } catch (e) {
      if (_isNetworkFailure(e)) {
        chapter.downloading = false;
        chapter.error = null;
        _pauseTaskForNetwork(task);
        await _save(force: true);
        notifyListeners();
        _syncBackgroundDownloadService(force: true);
        return;
      }
      chapter.done = false;
      chapter.incomplete = false;
      chapter.downloading = false;
      chapter.error = _errorMessage(e);
      _refreshActiveStatus(task, fallback: '章节获取失败：${chapter.title}');
      await _save(force: true);
      notifyListeners();
      return;
    }
    if (!_canContinue(task)) {
      chapter.downloading = false;
      notifyListeners();
      return;
    }
    if (images.isEmpty) {
      chapter.done = false;
      chapter.incomplete = false;
      chapter.downloading = false;
      chapter.error = '没有可用图片';
      _refreshActiveStatus(task, fallback: '章节失败：${chapter.title}');
      await _save(force: true);
      notifyListeners();
      return;
    }

    chapter.imageCount = images.length;
    chapter.error = null;
    final finalChapterDir = _finalChapterDir(comicDir, chapter, ci);
    final chapterDir = _workChapterDir(comicDir, task, chapter, ci);
    if (!await chapterDir.exists()) await chapterDir.create(recursive: true);
    final existing = _scanChapterDir(chapterDir);
    var matched = 0;
    for (var i = 0; i < images.length; i++) {
      if (existing.containsKey(i)) matched++;
    }
    chapter.downloadedImages = matched;
    task.currentChapterTotal = images.length;
    task.currentChapterDone = matched;
    if (task.plannedImages <
        task.downloadedImages + (images.length - matched)) {
      task.plannedImages = task.downloadedImages + (images.length - matched);
    }
    _refreshActiveStatus(task, fallback: '正在下载：${chapter.title}');
    notifyListeners();

    List<File?> results;
    try {
      results = await _downloadChapterImages(
        task: task,
        chapter: chapter,
        source: source,
        images: images,
        chapterDir: chapterDir,
        existing: existing,
      );
    } on _NetworkPauseException {
      chapter.downloading = false;
      chapter.downloadedImages = _scanChapterDir(chapterDir).length;
      chapter.error = null;
      _pauseTaskForNetwork(task);
      await _save(force: true);
      notifyListeners();
      _syncBackgroundDownloadService(force: true);
      return;
    }
    chapter.downloading = false;
    if (task.status == DownloadTaskStatus.paused ||
        task.status == DownloadTaskStatus.failed ||
        _cancelRequested.contains(task.id)) {
      chapter.downloadedImages = results.where((f) => f != null).length;
      await _save(force: true);
      notifyListeners();
      return;
    }

    final savedCount = results.where((f) => f != null).length;
    final failedCount = images.length - savedCount;
    chapter.imageCount = images.length;
    chapter.downloadedImages = savedCount;
    if (savedCount == 0 || failedCount > savedCount) {
      chapter.done = false;
      chapter.incomplete = false;
      chapter.error = '失败图片过多（$failedCount/${images.length}）';
    } else {
      if (chapter.replaceExisting) {
        // 新内容先下载到临时目录，成功后替换旧章节，避免失败时破坏原章节。
        if (await chapterDir.exists()) {
          if (await finalChapterDir.exists()) {
            await finalChapterDir.delete(recursive: true);
          }
          await chapterDir.rename(finalChapterDir.path);
        }
        chapter.replaceExisting = false;
      }
      chapter.done = true;
      chapter.incomplete = failedCount > 0;
      chapter.error = failedCount > 0 ? '有 $failedCount 张图片失败' : null;
    }
    task.currentChapterTotal = 0;
    task.currentChapterDone = 0;
    _refreshActiveStatus(
      task,
      fallback: chapter.done
          ? '已完成：${chapter.title}'
          : '章节失败：${chapter.title}',
    );
    await _save(force: true);
    notifyListeners();
    if (chapter.done) {
      try {
        await _publishTaskBook(
          task,
          comicDir,
          updatedChapter: chapter,
          forcePublish: false,
        );
      } catch (e) {
        debugPrint('增量更新书架失败（任务结束后重试）: $e');
      }
    }
  }

  List<String> _collectChapterErrors(DownloadTask task) {
    final errors = <String>[];
    for (final chapter in task.chapters) {
      final error = chapter.error?.trim() ?? '';
      if (error.isNotEmpty) {
        errors.add('《${chapter.title}》$error');
      } else if (!chapter.done) {
        errors.add('《${chapter.title}》未完成');
      } else if (chapter.incomplete) {
        errors.add('《${chapter.title}》有图片缺失');
      }
    }
    return errors;
  }

  bool _canContinue(DownloadTask task) =>
      task.status == DownloadTaskStatus.downloading &&
      !_cancelRequested.contains(task.id);

  void _fail(DownloadTask task, String message) {
    task.status = DownloadTaskStatus.failed;
    for (final chapter in task.chapters) {
      chapter.downloading = false;
    }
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
    _comicSaveTimer?.cancel();
    _comicSaveTimer = null;
    _libraryRevision = 0;
    _backgroundServiceRunning = false;
    _lastBackgroundNotification = null;
    _lastBackgroundUpdate = DateTime.fromMillisecondsSinceEpoch(0);
    _tasks.clear();
    _cancelRequested.clear();
    _threadSwitchRequested.clear();
    _activeTaskIds.clear();
    _speedSamples.clear();
    _persistedDone.clear();
    _retryDirectives.clear();
    _testSources.clear();
    debugNetworkAvailabilityProbe = null;
    _lastNetworkCheckMs = 0;
    _lastNetworkCheckOk = true;
    _initialized = false;
    _suppressPersistence = false;
    _pumping = false;
    _taskFile = null;
    _saveChain = Future<void>.value();
    _libraryChain = Future<void>.value();
  }

  Future<List<File?>> _downloadChapterImages({
    required DownloadTask task,
    required DownloadChapterTask chapter,
    required ComicSource source,
    required List<SourceImage> images,
    required Directory chapterDir,
    required Map<int, File> existing,
  }) async {
    final maxConcurrency = AppConfig().downloadThreads.clamp(1, 4);
    // 首次下载 + 自动重试 2 遍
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
            chapter.downloadedImages++;
            task.downloadedBytes += bytes.length;
            task.currentChapterDone++;
            task.updatedAt = DateTime.now();
            _addSpeedSample(task);
            _updateMetrics(task);
            notifyListeners();
            break;
          } catch (e) {
            if (_isNetworkFailure(e)) {
              // 网络连接异常：立即暂停任务，不把章节标成失败，也不继续消耗重试次数。
              _pauseTaskForNetwork(task);
              throw const _NetworkPauseException();
            }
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
      final ch = task.chapters[i];
      final dir = ch.done
          ? _finalChapterDir(comicDir, ch, i)
          : _workChapterDir(comicDir, task, ch, i);
      final map = _scanChapterDir(dir);
      ch.downloadedImages = map.length;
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
    _updateOverallEta(task);
  }

  /// 按整体章节进度估算剩余时间，而不是使用瞬时速度。
  ///
  /// 将已完成章节计为 1，正在下载的章节按 图片进度 计入，
  /// 用任务累计下载时长计算整体平均速度；公式天然包含当前并发章节数
  /// 与每章图片线程数带来的实际吞吐，并排除已跳过的失败章节。
  void _updateOverallEta(DownloadTask task) {
    if (task.status == DownloadTaskStatus.completed) {
      task.etaSeconds = 0;
      return;
    }
    if (task.chapters.isEmpty || task.activeDownloadMs <= 0) {
      task.etaSeconds = null;
      return;
    }
    final skipFailed = AppConfig().skipFailedChapters;
    var doneEquivalent = 0.0;
    var remainingEquivalent = 0.0;
    for (final chapter in task.chapters) {
      if (chapter.done) {
        doneEquivalent += 1;
        continue;
      }
      if (skipFailed && (chapter.error?.trim().isNotEmpty ?? false)) {
        continue;
      }
      final double progress = chapter.imageCount > 0
          ? (chapter.downloadedImages / chapter.imageCount).clamp(0.0, 1.0)
          : 0.0;
      doneEquivalent += progress;
      remainingEquivalent += 1.0 - progress;
    }
    if (remainingEquivalent <= 0) {
      task.etaSeconds = 0;
      return;
    }
    if (doneEquivalent <= 0) {
      task.etaSeconds = null;
      return;
    }
    final seconds =
        (task.activeDownloadMs / 1000.0) *
        (remainingEquivalent / doneEquivalent);
    task.etaSeconds = seconds.ceil().clamp(1, 8640000);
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
