import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:comic/core/sources/comic_source.dart';
import 'package:comic/core/utils/app_config.dart';
import 'package:comic/core/utils/comic_manager.dart';
import 'package:comic/core/utils/download_manager.dart';

Uint8List _fakeJpeg(int seed) => Uint8List.fromList(<int>[
  0xFF,
  0xD8,
  0xFF,
  0xE0,
  seed & 0xFF,
  (seed >> 8) & 0xFF,
  1,
  2,
  3,
  4,
]);

class _RetrySource implements ComicSource {
  bool failChapter = true;
  bool failPartial = true;

  @override
  String get id => 'fake_retry';

  @override
  String get name => '失败重试测试源';

  @override
  String get baseUrl => 'https://example.com/';

  @override
  String get imageReferer => baseUrl;

  @override
  Map<String, String> get imageHeaders => const {
    'Referer': 'https://example.com/',
  };

  @override
  List<SourceCategory> get categories => const [];

  @override
  Future<List<SourceComicSummary>> search(String keyword) async => const [];

  @override
  Future<List<SourceComicSummary>> fetchCategory(
    String categoryId, {
    int page = 1,
  }) async => const [];

  @override
  Future<List<SourceComicSummary>> fetchRecommendations() async => const [];

  @override
  Future<int?> measureLatency() async => null;

  @override
  Future<SourceComicDetail> getDetail(String comicId) async =>
      const SourceComicDetail(id: 'unused', title: 'unused');

  @override
  Future<List<SourceImage>> getChapterImages(String chapterId) async {
    if (chapterId == 'partial') {
      return [
        SourceImage(url: 'https://example.com/partial/1.jpg'),
        SourceImage(url: 'https://example.com/partial/2.jpg'),
      ];
    }
    return [SourceImage(url: 'https://example.com/$chapterId/1.jpg')];
  }

  @override
  Future<Uint8List> fetchImageBytes(String url) async {
    if (url.contains('/bad/') && failChapter) {
      throw Exception('章节图片缺失');
    }
    if (url.endsWith('/partial/2.jpg') && failPartial) {
      throw Exception('部分图片缺失');
    }
    if (url.endsWith('/partial/1.jpg')) return _fakeJpeg(1);
    if (url.endsWith('/partial/2.jpg')) return _fakeJpeg(2);
    return _fakeJpeg(url.hashCode);
  }
}

class _PerChapterRetrySource implements ComicSource {
  final Set<String> failing = {'bad1', 'bad2'};
  final List<String> requestedChapters = [];

  @override
  String get id => 'fake_per_chapter';

  @override
  String get name => '按章节重试测试源';

  @override
  String get baseUrl => 'https://example.com/';

  @override
  String get imageReferer => baseUrl;

  @override
  Map<String, String> get imageHeaders => const {
    'Referer': 'https://example.com/',
  };

  @override
  List<SourceCategory> get categories => const [];

  @override
  Future<List<SourceComicSummary>> search(String keyword) async => const [];

  @override
  Future<List<SourceComicSummary>> fetchCategory(
    String categoryId, {
    int page = 1,
  }) async => const [];

  @override
  Future<List<SourceComicSummary>> fetchRecommendations() async => const [];

  @override
  Future<int?> measureLatency() async => null;

  @override
  Future<SourceComicDetail> getDetail(String comicId) async =>
      const SourceComicDetail(id: 'unused', title: 'unused');

  @override
  Future<List<SourceImage>> getChapterImages(String chapterId) async {
    requestedChapters.add(chapterId);
    return [SourceImage(url: 'https://example.com/$chapterId/1.jpg')];
  }

  @override
  Future<Uint8List> fetchImageBytes(String url) async {
    final chapterId = Uri.parse(url).pathSegments.first;
    if (failing.contains(chapterId)) {
      throw Exception('章节 $chapterId 图片失败');
    }
    return _fakeJpeg(chapterId.hashCode);
  }
}

class _ActiveRetrySource implements ComicSource {
  bool failBad = true;
  final List<String> requestedChapters = [];
  final Completer<void> holdStarted = Completer<void>();
  final Completer<void> holdRelease = Completer<void>();

  @override
  String get id => 'fake_active_retry';

  @override
  String get name => '进行中重试测试源';

  @override
  String get baseUrl => 'https://example.com/';

  @override
  String get imageReferer => baseUrl;

  @override
  Map<String, String> get imageHeaders => const {
    'Referer': 'https://example.com/',
  };

  @override
  List<SourceCategory> get categories => const [];

  @override
  Future<List<SourceComicSummary>> search(String keyword) async => const [];

  @override
  Future<List<SourceComicSummary>> fetchCategory(
    String categoryId, {
    int page = 1,
  }) async => const [];

  @override
  Future<List<SourceComicSummary>> fetchRecommendations() async => const [];

  @override
  Future<int?> measureLatency() async => null;

  @override
  Future<SourceComicDetail> getDetail(String comicId) async =>
      const SourceComicDetail(id: 'unused', title: 'unused');

  @override
  Future<List<SourceImage>> getChapterImages(String chapterId) async {
    requestedChapters.add(chapterId);
    return [SourceImage(url: 'https://example.com/$chapterId/1.jpg')];
  }

  @override
  Future<Uint8List> fetchImageBytes(String url) async {
    final chapterId = Uri.parse(url).pathSegments.first;
    if (chapterId == 'bad' && failBad) {
      throw Exception('章节 bad 偶发失败');
    }
    if (chapterId == 'hold') {
      if (!holdStarted.isCompleted) holdStarted.complete();
      await holdRelease.future;
    }
    return _fakeJpeg(chapterId.hashCode);
  }
}

class _ImageConcurrencySource implements ComicSource {
  int inFlight = 0;
  int maxInFlight = 0;

  @override
  String get id => 'fake_image_concurrency';

  @override
  String get name => '图片并发测试源';

  @override
  String get baseUrl => 'https://example.com/';

  @override
  String get imageReferer => baseUrl;

  @override
  Map<String, String> get imageHeaders => const {
    'Referer': 'https://example.com/',
  };

  @override
  List<SourceCategory> get categories => const [];

  @override
  Future<List<SourceComicSummary>> search(String keyword) async => const [];

  @override
  Future<List<SourceComicSummary>> fetchCategory(
    String categoryId, {
    int page = 1,
  }) async => const [];

  @override
  Future<List<SourceComicSummary>> fetchRecommendations() async => const [];

  @override
  Future<int?> measureLatency() async => null;

  @override
  Future<SourceComicDetail> getDetail(String comicId) async =>
      const SourceComicDetail(id: 'unused', title: 'unused');

  @override
  Future<List<SourceImage>> getChapterImages(String chapterId) async => [
    for (var i = 1; i <= 8; i++)
      SourceImage(url: 'https://example.com/$chapterId/$i.jpg'),
  ];

  @override
  Future<Uint8List> fetchImageBytes(String url) async {
    inFlight++;
    if (inFlight > maxInFlight) maxInFlight = inFlight;
    await Future<void>.delayed(const Duration(milliseconds: 60));
    inFlight--;
    return _fakeJpeg(url.hashCode);
  }
}

Future<void> _waitFor(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 8),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  fail('等待条件超时');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempRoot;
  const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
  final manager = DownloadManager.instance;
  final source = _RetrySource();

  setUp(() async {
    tempRoot = Directory.systemTemp.createTempSync('jingyue_retry_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, (call) async => tempRoot.path);
    await AppConfig().setDownloadPath(null);
    await AppConfig().setDownloadThreads(2);
    ComicManager().resetAfterDataClear();
    manager.resetForTest();
    manager.registerTestSource(source);
    await manager.init();
    source.failChapter = true;
    source.failPartial = true;
  });

  tearDown(() async {
    manager.resetForTest();
    await AppConfig().setDownloadPath(null);
    await AppConfig().setDownloadThreads(2);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, null);
    try {
      if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('已完成任务重试失败章节，只补全失败章节', () async {
    const detail = SourceComicDetail(
      id: 'comic-retry',
      title: '失败章节重试测试',
      chapters: [
        SourceChapter(id: 'bad', title: '失败章节', index: 1, imageCount: 1),
        SourceChapter(id: 'good', title: '正常章节', index: 2, imageCount: 1),
      ],
    );
    final task = await manager.enqueue(
      source: source,
      detail: detail,
      chapters: detail.chapters,
    );
    await _waitFor(() => task.status == DownloadTaskStatus.completed);
    expect(task.completedChapters, 1);
    expect(task.failedChapterCount, 1);
    expect(task.isFailedOrIncomplete, isTrue);
    expect(task.error, contains('失败章节'));

    source.failChapter = false;
    await manager.resume(task.id);
    await _waitFor(
      () => task.status == DownloadTaskStatus.completed && task.error == null,
    );
    expect(task.completedChapters, 2);
    expect(task.failedChapterCount, 0);
    expect(task.isFailedOrIncomplete, isFalse);

    final cm = ComicManager();
    await cm.loadComics(forceRefresh: true);
    final book = cm.comics.singleWhere((c) => c.name == '失败章节重试测试');
    expect(book.chapters, hasLength(2));
  });

  test('部分图片失败章节也可重试补全', () async {
    const detail = SourceComicDetail(
      id: 'comic-partial',
      title: '部分图片失败重试测试',
      chapters: [
        SourceChapter(
          id: 'partial',
          title: '部分图片失败',
          index: 1,
          imageCount: 2,
        ),
      ],
    );
    final task = await manager.enqueue(
      source: source,
      detail: detail,
      chapters: detail.chapters,
    );
    await _waitFor(() => task.status == DownloadTaskStatus.completed);
    expect(task.chapters.single.done, isTrue);
    expect(task.chapters.single.incomplete, isTrue);
    expect(task.chapters.single.imageCount, 2);
    expect(task.chapters.single.downloadedImages, 1);
    expect(task.chapters.single.error, isNotEmpty);
    expect(task.failedChapterCount, 1);
    expect(task.hasFailedChapters, isTrue);

    var cm = ComicManager();
    await cm.loadComics(forceRefresh: true);
    var book = cm.comics.singleWhere((c) => c.name == '部分图片失败重试测试');
    expect(book.chapters.single.images, hasLength(1));

    source.failPartial = false;
    await manager.resume(task.id);
    await _waitFor(
      () => task.status == DownloadTaskStatus.completed && task.error == null,
    );
    expect(task.chapters.single.incomplete, isFalse);
    expect(task.chapters.single.downloadedImages, 2);
    expect(task.chapters.single.error, isNull);
    expect(task.failedChapterCount, 0);

    cm = ComicManager();
    await cm.loadComics(forceRefresh: true);
    book = cm.comics.singleWhere((c) => c.name == '部分图片失败重试测试');
    expect(book.chapters.single.images, hasLength(2));
  });

  test('多个失败章节可只重试其中一个，不影响其它失败章节', () async {
    final perSource = _PerChapterRetrySource();
    manager.registerTestSource(perSource);
    const detail = SourceComicDetail(
      id: 'comic-two-bad',
      title: '按章节重试测试',
      chapters: [
        SourceChapter(id: 'bad1', title: '失败一', index: 1, imageCount: 1),
        SourceChapter(id: 'good', title: '正常', index: 2, imageCount: 1),
        SourceChapter(id: 'bad2', title: '失败二', index: 3, imageCount: 1),
      ],
    );
    final task = await manager.enqueue(
      source: perSource,
      detail: detail,
      chapters: detail.chapters,
    );
    await _waitFor(() => task.status == DownloadTaskStatus.completed);
    expect(task.completedChapters, 1);
    expect(task.failedChapterCount, 2);
    final bad1 = task.chapters.firstWhere((c) => c.id == 'bad1');
    final bad2 = task.chapters.firstWhere((c) => c.id == 'bad2');
    expect(bad1.error, isNotEmpty);
    expect(bad2.error, isNotEmpty);
    expect(bad1.downloadedImages, 0);

    perSource.failing.remove('bad2');
    expect(await manager.retryChapter(task.id, 'bad2'), isTrue);
    await _waitFor(
      () => task.status == DownloadTaskStatus.completed && bad2.done,
    );
    expect(bad2.done, isTrue);
    expect(bad2.error, isNull);
    expect(bad2.downloadedImages, 1);
    expect(bad1.done, isFalse);
    expect(bad1.error, isNotEmpty);
    expect(task.completedChapters, 2);
    expect(task.failedChapterCount, 1);
    expect(task.error, contains('失败一'));
    expect(task.error, isNot(contains('失败二')));

    var cm = ComicManager();
    await cm.loadComics(forceRefresh: true);
    var book = cm.comics.singleWhere((c) => c.name == '按章节重试测试');
    expect(book.chapters, hasLength(2));

    perSource.failing.remove('bad1');
    expect(await manager.retryChapter(task.id, 'bad1'), isTrue);
    await _waitFor(
      () =>
          task.status == DownloadTaskStatus.completed &&
          bad1.done &&
          task.error == null,
    );
    expect(task.completedChapters, 3);
    expect(task.failedChapterCount, 0);
    cm = ComicManager();
    await cm.loadComics(forceRefresh: true);
    book = cm.comics.singleWhere((c) => c.name == '按章节重试测试');
    expect(book.chapters, hasLength(3));
  });

  test('任务下载进行中即可重试某个失败章节，不等待整本下载完', () async {
    final activeSource = _ActiveRetrySource();
    manager.registerTestSource(activeSource);
    const detail = SourceComicDetail(
      id: 'comic-active-retry',
      title: '进行中章节重试测试',
      chapters: [
        SourceChapter(id: 'bad', title: '偶发失败章节', index: 1, imageCount: 1),
        SourceChapter(id: 'hold', title: '阻塞章节', index: 2, imageCount: 1),
      ],
    );
    final task = await manager.enqueue(
      source: activeSource,
      detail: detail,
      chapters: detail.chapters,
    );
    await activeSource.holdStarted.future.timeout(const Duration(seconds: 5));
    final bad = task.chapters.firstWhere((c) => c.id == 'bad');
    final hold = task.chapters.firstWhere((c) => c.id == 'hold');
    await _waitFor(() => !bad.downloading && bad.error != null);
    expect(task.status, DownloadTaskStatus.downloading);
    expect(hold.downloading, isTrue);
    expect(bad.done, isFalse);
    expect(bad.error, isNotEmpty);

    activeSource.failBad = false;
    expect(await manager.retryChapter(task.id, 'bad'), isTrue);
    expect(task.status, DownloadTaskStatus.downloading);
    expect(bad.error, isNull);
    expect(bad.downloadedImages, 0);

    activeSource.holdRelease.complete();
    await _waitFor(
      () => task.status == DownloadTaskStatus.completed && task.error == null,
    );
    expect(bad.done, isTrue);
    expect(bad.downloadedImages, 1);
    expect(task.completedChapters, 2);
    expect(task.failedChapterCount, 0);
    expect(activeSource.requestedChapters, ['bad', 'hold', 'bad']);
  });

  test('章节内图片下载按线程数并行执行（4 线程）', () async {
    await AppConfig().setDownloadThreads(4);
    final probe = _ImageConcurrencySource();
    manager.registerTestSource(probe);
    const detail = SourceComicDetail(
      id: 'comic-image-parallel',
      title: '图片并发测试',
      chapters: [
        SourceChapter(id: 'ch1', title: '第1话', index: 1, imageCount: 8),
      ],
    );
    final task = await manager.enqueue(
      source: probe,
      detail: detail,
      chapters: detail.chapters,
    );
    await _waitFor(() => task.status == DownloadTaskStatus.completed);
    expect(task.completedChapters, 1);
    expect(probe.maxInFlight, 4);
    expect(task.chapters.single.downloadedImages, 8);
  });
}
