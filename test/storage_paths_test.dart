import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:comic/core/sources/comic_source.dart';
import 'package:comic/core/utils/app_config.dart';
import 'package:comic/core/utils/app_data_manager.dart';
import 'package:comic/core/utils/comic_manager.dart';
import 'package:comic/core/utils/download_manager.dart';
import 'package:comic/core/utils/storage_paths.dart';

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

class _SimpleSource implements ComicSource {
  @override
  String get id => 'fake_storage';

  @override
  String get name => '存储测试源';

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
    SourceImage(url: 'https://example.com/$chapterId/1.jpg'),
  ];

  @override
  Future<Uint8List> fetchImageBytes(String url) async => _fakeJpeg(1);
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

  late Directory appRoot;
  late Directory customRoot;
  const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
  final manager = DownloadManager.instance;
  final source = _SimpleSource();

  setUp(() async {
    appRoot = Directory.systemTemp.createTempSync('jingyue_app_');
    customRoot = Directory.systemTemp.createTempSync('jingyue_custom_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, (call) async => appRoot.path);
    await AppConfig().setDownloadPath(null);
    ComicManager().resetAfterDataClear();
    manager.resetForTest();
    manager.registerTestSource(source);
    await manager.init();
  });

  tearDown(() async {
    manager.resetForTest();
    await AppConfig().setDownloadPath(null);
    ComicManager().resetAfterDataClear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, null);
    for (final dir in [appRoot, customRoot]) {
      try {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  test('下载线程/并发章节上限为 4，阅读方式可持久化并恢复默认', () async {
    final config = AppConfig();
    await config.setDownloadThreads(8);
    expect(config.downloadThreads, 4);
    await config.setDownloadThreads(3);
    expect(config.downloadThreads, 3);
    await config.setDownloadChapterConcurrency(9);
    expect(config.downloadChapterConcurrency, 4);
    await config.setDownloadChapterConcurrency(3);
    expect(config.downloadChapterConcurrency, 3);
    await config.setSkipFailedChapters(false);
    expect(config.skipFailedChapters, isFalse);
    await config.setComicReadingMode(2);
    expect(config.comicReadingMode, 2);

    await config.load();
    expect(config.downloadThreads, 3);
    expect(config.downloadChapterConcurrency, 3);
    expect(config.skipFailedChapters, isFalse);
    expect(config.comicReadingMode, 2);

    config.resetToDefaultsInMemory();
    expect(config.downloadThreads, 2);
    expect(config.downloadChapterConcurrency, 2);
    expect(config.skipFailedChapters, isTrue);
    expect(config.comicReadingMode, 0);
  });

  test('默认下载位置与应用数据根目录统一，校验拒绝根目录', () async {
    final root = await StoragePaths.appRootPath();
    final defaultPath = await StoragePaths.defaultDownloadPath();
    expect(p.normalize(root), p.normalize(appRoot.path));
    expect(p.normalize(defaultPath), p.normalize(p.join(appRoot.path, 'comics')));
    expect(await StoragePaths.currentDownloadPath(), p.normalize(defaultPath));
    expect(await StoragePaths.validateDownloadDir(appRoot.path), isNotNull);
    expect(await StoragePaths.validateDownloadDir(customRoot.path), isNull);
  });

  test('切换下载目录后新任务保存到新目录，清理数据删除全部软件数据并保留无关文件', () async {
    await AppConfig().setDownloadPath(customRoot.path);
    await manager.refreshDownloadDirectory();
    expect(
      p.normalize(await StoragePaths.currentDownloadPath()),
      p.normalize(customRoot.path),
    );

    const detail = SourceComicDetail(
      id: 'storage-comic',
      title: '下载目录测试漫画',
      chapters: [
        SourceChapter(id: 'ch1', title: '第1话', index: 1, imageCount: 1),
      ],
    );
    final task = await manager.enqueue(
      source: source,
      detail: detail,
      chapters: detail.chapters,
    );
    await _waitFor(() => task.status == DownloadTaskStatus.completed);
    expect(p.normalize(task.downloadDir), p.normalize(customRoot.path));
    final comicDir = Directory(p.join(customRoot.path, task.comicDirName));
    expect(comicDir.existsSync(), isTrue);
    expect(
      Directory(p.join(appRoot.path, 'comics', task.comicDirName)).existsSync(),
      isFalse,
      reason: '自定义下载位置生效后不应再写入默认 comics 目录',
    );
    expect(File(p.join(appRoot.path, 'download_tasks.json')).existsSync(), isTrue);
    expect(File(p.join(appRoot.path, 'app_config.json')).existsSync(), isTrue);

    final keepFile = File(p.join(customRoot.path, 'keep.txt'))
      ..writeAsStringSync('user file');
    final otherDir = Directory(p.join(customRoot.path, 'other'))..createSync();
    expect(keepFile.existsSync(), isTrue);

    await AppDataManager.clearAllData();

    expect(comicDir.existsSync(), isFalse, reason: '应用管理的漫画目录应被删除');
    expect(keepFile.existsSync(), isTrue, reason: '自定义目录中的无关文件不能被误删');
    expect(otherDir.existsSync(), isTrue, reason: '自定义目录中的无关目录不能被误删');
    expect(File(p.join(appRoot.path, 'app_config.json')).existsSync(), isFalse);
    expect(File(p.join(appRoot.path, 'comics.json')).existsSync(), isFalse);
    expect(File(p.join(appRoot.path, 'download_tasks.json')).existsSync(), isFalse);
    expect(Directory(p.join(appRoot.path, 'comics')).existsSync(), isFalse);
    expect(AppConfig().downloadPath, isNull);
    expect(manager.tasks, isEmpty);
  });

  test('修改下载目录后，之前创建的任务仍保留自己的下载目录', () async {
    final secondRoot = Directory.systemTemp.createTempSync('jingyue_custom2_');
    addTearDown(() {
      try {
        if (secondRoot.existsSync()) secondRoot.deleteSync(recursive: true);
      } catch (_) {}
    });

    await AppConfig().setDownloadPath(customRoot.path);
    await manager.refreshDownloadDirectory();
    const detailA = SourceComicDetail(
      id: 'storage-a',
      title: '旧目录任务',
      chapters: [
        SourceChapter(id: 'a', title: '第1话', index: 1, imageCount: 1),
      ],
    );
    final taskA = await manager.enqueue(
      source: source,
      detail: detailA,
      chapters: detailA.chapters,
    );
    await _waitFor(() => taskA.status == DownloadTaskStatus.completed);

    await AppConfig().setDownloadPath(secondRoot.path);
    await manager.refreshDownloadDirectory();
    const detailB = SourceComicDetail(
      id: 'storage-b',
      title: '新目录任务',
      chapters: [
        SourceChapter(id: 'b', title: '第1话', index: 1, imageCount: 1),
      ],
    );
    final taskB = await manager.enqueue(
      source: source,
      detail: detailB,
      chapters: detailB.chapters,
    );
    await _waitFor(() => taskB.status == DownloadTaskStatus.completed);
    expect(p.normalize(taskA.downloadDir), p.normalize(customRoot.path));
    expect(p.normalize(taskB.downloadDir), p.normalize(secondRoot.path));
    expect(
      Directory(p.join(customRoot.path, taskA.comicDirName)).existsSync(),
      isTrue,
    );
    expect(
      Directory(p.join(secondRoot.path, taskB.comicDirName)).existsSync(),
      isTrue,
    );
  });
}
