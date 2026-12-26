import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:comic/core/sources/comic_source.dart';
import 'package:comic/core/sources/source_utils.dart';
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

class _Gate {
  final Completer<void> started = Completer<void>();
  final Completer<void> release = Completer<void>();
}

class _FakeMultiSource implements ComicSource {
  final Map<String, _Gate> gates = {};
  final Set<String> inFlight = {};
  int maxInFlight = 0;

  _Gate gateFor(String chapterId) =>
      gates.putIfAbsent(chapterId, () => _Gate());

  @override
  String get id => 'fake_multi';

  @override
  String get name => '多任务测试源';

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
    return [SourceImage(url: 'https://example.com/$chapterId/1.jpg')];
  }

  @override
  Future<Uint8List> fetchImageBytes(String url) async {
    final chapterId = Uri.parse(url).pathSegments.first;
    final gate = gateFor(chapterId);
    inFlight.add(chapterId);
    if (inFlight.length > maxInFlight) maxInFlight = inFlight.length;
    if (!gate.started.isCompleted) gate.started.complete();
    await gate.release.future;
    inFlight.remove(chapterId);
    return _fakeJpeg(chapterId.hashCode);
  }
}

class _PartialFailureSource implements ComicSource {
  @override
  String get id => 'fake_partial';

  @override
  String get name => '部分失败测试源';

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
    return [SourceImage(url: 'https://example.com/$chapterId/1.jpg')];
  }

  @override
  Future<Uint8List> fetchImageBytes(String url) async {
    if (url.contains('/bad/')) {
      throw const SourceException('图片内容为空');
    }
    return _fakeJpeg(9);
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
  final fake = _FakeMultiSource();

  setUp(() async {
    tempRoot = Directory.systemTemp.createTempSync('jingyue_dl_multi_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, (call) async => tempRoot.path);
    manager.resetForTest();
    manager.registerTestSource(fake);
    await manager.init();
  });

  tearDown(() async {
    manager.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, null);
    try {
      if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('新任务排到队尾且不暂停当前任务，支持多任务同时下载', () async {
    SourceComicDetail detailFor(String label) {
      return SourceComicDetail(
        id: 'comic-$label',
        title: '并发测试$label',
        chapters: [
          SourceChapter(id: 'ch$label', title: '第1话', index: 1, imageCount: 1),
        ],
      );
    }

    final a = await manager.enqueue(
      source: fake,
      detail: detailFor('A'),
      chapters: detailFor('A').chapters,
    );
    await fake.gateFor('chA').started.future;
    expect(a.status, DownloadTaskStatus.downloading);

    final b = await manager.enqueue(
      source: fake,
      detail: detailFor('B'),
      chapters: detailFor('B').chapters,
    );
    await fake.gateFor('chB').started.future;
    expect(
      a.status,
      DownloadTaskStatus.downloading,
      reason: '加入新任务不能暂停正在下载的任务',
    );
    expect(b.status, DownloadTaskStatus.downloading);

    final c = await manager.enqueue(
      source: fake,
      detail: detailFor('C'),
      chapters: detailFor('C').chapters,
    );
    await fake.gateFor('chC').started.future;
    expect(manager.tasks.map((t) => t.id).toList(), [
      a.id,
      b.id,
      c.id,
    ], reason: '新任务按加入顺序排在队尾');
    expect(fake.maxInFlight, DownloadManager.maxConcurrentTasks);

    final d = await manager.enqueue(
      source: fake,
      detail: detailFor('D'),
      chapters: detailFor('D').chapters,
    );
    expect(manager.tasks.last.id, d.id);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(d.status, DownloadTaskStatus.queued);
    expect(
      manager.tasks.where((t) => t.status == DownloadTaskStatus.downloading),
      hasLength(DownloadManager.maxConcurrentTasks),
    );

    fake.gateFor('chA').release.complete();
    await fake.gateFor('chD').started.future;
    await _waitFor(() => a.status == DownloadTaskStatus.completed);
    expect(d.status, DownloadTaskStatus.downloading);

    fake.gateFor('chB').release.complete();
    fake.gateFor('chC').release.complete();
    fake.gateFor('chD').release.complete();
    await _waitFor(
      () => [a, b, c, d].every((t) => t.status == DownloadTaskStatus.completed),
    );

    for (final task in [a, b, c, d]) {
      expect(task.error, isNull);
      final chaptersDir = Directory(
        '${tempRoot.path}${Platform.pathSeparator}comics'
        '${Platform.pathSeparator}${task.comicDirName}'
        '${Platform.pathSeparator}chapters',
      );
      final hasChapterFiles =
          chaptersDir.existsSync() &&
          chaptersDir
              .listSync(recursive: true)
              .any(
                (entity) =>
                    entity is File &&
                    entity.path.toLowerCase().endsWith('.jpg'),
              );
      expect(hasChapterFiles, isTrue, reason: '任务 ${task.title} 应下载到独立目录');
    }
    final cm = ComicManager();
    await cm.loadComics();
    for (final title in ['并发测试A', '并发测试B', '并发测试C', '并发测试D']) {
      expect(cm.comics.any((c) => c.name == title), isTrue);
    }
  }, timeout: const Timeout(Duration(seconds: 30)));

  test('部分章节源站缺图时保留成功章节并标记异常（不整本失败）', () async {
    final source = _PartialFailureSource();
    manager.registerTestSource(source);
    const detail = SourceComicDetail(
      id: 'comic-partial',
      title: '部分失败测试',
      chapters: [
        SourceChapter(id: 'bad', title: '缺图章节', index: 1, imageCount: 1),
        SourceChapter(id: 'good', title: '正常章节', index: 2, imageCount: 1),
      ],
    );
    final task = await manager.enqueue(
      source: source,
      detail: detail,
      chapters: detail.chapters,
    );
    await _waitFor(
      () =>
          task.status == DownloadTaskStatus.completed ||
          task.status == DownloadTaskStatus.failed,
    );
    expect(task.status, DownloadTaskStatus.completed);
    expect(task.completedChapters, 1);
    expect(task.error, contains('缺图章节'));
    final cm = ComicManager();
    await cm.loadComics();
    final saved = cm.comics.where((c) => c.name == '部分失败测试').toList();
    expect(saved, hasLength(1));
    expect(saved.single.chapters, hasLength(1));
    expect(saved.single.chapters.single.title, '正常章节');
  }, timeout: const Timeout(Duration(seconds: 30)));
}
