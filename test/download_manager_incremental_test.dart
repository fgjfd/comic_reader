import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:comic/core/models/comic_model.dart';
import 'package:comic/core/sources/comic_source.dart';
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

class _IncrementalSource implements ComicSource {
  _IncrementalSource(this.id, {this.useGates = false});

  @override
  final String id;
  final bool useGates;
  int generation = 1;
  final Map<String, _Gate> _gates = {};

  _Gate gateFor(String chapterId) =>
      _gates.putIfAbsent(chapterId, () => _Gate());

  @override
  String get name => '增量测试源';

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
    SourceImage(url: 'https://example.com/$generation/$chapterId/1.jpg'),
  ];

  @override
  Future<Uint8List> fetchImageBytes(String url) async {
    final parsed = Uri.parse(url);
    final segments = parsed.pathSegments;
    final gen = int.tryParse(segments.first) ?? 1;
    final chapterId = segments[1];
    if (useGates) {
      final gate = gateFor(chapterId);
      if (!gate.started.isCompleted) gate.started.complete();
      await gate.release.future;
    }
    final number = int.tryParse(chapterId.replaceFirst('ch', '')) ?? 0;
    return _fakeJpeg(gen * 100 + number);
  }
}

SourceComicDetail _detail({
  required String id,
  required String title,
  required List<int> numbers,
  String idPrefix = 'ch',
}) {
  return SourceComicDetail(
    id: id,
    title: title,
    author: '作者',
    coverUrl: '',
    chapters: [
      for (final n in numbers)
        SourceChapter(
          id: '$idPrefix$n',
          title: '第$n话',
          index: n,
          imageCount: 1,
        ),
    ],
  );
}

Future<void> _waitFor(
  Future<bool> Function() condition, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    if (await condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  fail('等待条件超时');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempRoot;
  const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
  final manager = DownloadManager.instance;

  setUp(() async {
    tempRoot = Directory.systemTemp.createTempSync('jingyue_dl_inc_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, (call) async => tempRoot.path);
    manager.resetForTest();
    ComicManager().comics.clear();
  });

  tearDown(() async {
    manager.resetForTest();
    ComicManager().comics.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, null);
    try {
      if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('下载第50章起：前10章入库、保留原章节号/缺章并逐章追加', () async {
    final source = _IncrementalSource('fake_inc', useGates: true);
    manager.registerTestSource(source);
    await manager.init();

    final full = _detail(
      id: 'comic-inc',
      title: '增量测试漫画',
      numbers: [50, 51, 53, 54, 55, 56, 57, 58, 59, 60, 61, 62],
    );
    final task = await manager.enqueue(
      source: source,
      detail: full,
      chapters: full.chapters,
    );

    // 前 9 章完成时还不能生成书架条目
    for (var i = 0; i < 9; i++) {
      final ch = full.chapters[i];
      final gate = source.gateFor(ch.id);
      await gate.started.future.timeout(const Duration(seconds: 5));
      gate.release.complete();
      await _waitFor(() async => task.completedChapters >= i + 1);
    }
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(
      await ComicManager().findDownloadedComic(
        sourceId: source.id,
        comicId: full.id,
      ),
      isNull,
    );

    // 第 10 章完成后立即生成书架漫画
    final gate10 = source.gateFor(full.chapters[9].id);
    await gate10.started.future.timeout(const Duration(seconds: 5));
    gate10.release.complete();
    await _waitFor(
      () async =>
          await ComicManager().findDownloadedComic(
            sourceId: source.id,
            comicId: full.id,
          ) !=
          null,
    );
    var book = (await ComicManager().findDownloadedComic(
      sourceId: source.id,
      comicId: full.id,
    ))!;
    expect(book.sourceId, source.id);
    expect(book.sourceComicId, full.id);
    expect(book.chapters.map((c) => c.number).toList(), [
      50,
      51,
      53,
      54,
      55,
      56,
      57,
      58,
      59,
      60,
    ]);
    expect(book.chapters.first.number, 50);
    expect(book.chapters[1].number, 51);
    expect(book.chapters[2].number, 53, reason: '不存在的第52章直接跳过');
    expect(book.chapters.map((c) => c.sourceChapterId).toList(), [
      for (var i = 0; i < 10; i++) 'ch${full.chapters[i].index}',
    ]);

    // 第 11 章完成后立即追加
    final gate11 = source.gateFor(full.chapters[10].id);
    await gate11.started.future.timeout(const Duration(seconds: 5));
    gate11.release.complete();
    await _waitFor(
      () async =>
          (await ComicManager().findDownloadedComic(
            sourceId: source.id,
            comicId: full.id,
          ))?.chapters.length ==
          11,
    );
    book = (await ComicManager().findDownloadedComic(
      sourceId: source.id,
      comicId: full.id,
    ))!;
    expect(book.chapters.last.number, 61);

    // 最后一章完成，任务成功并把全部章节落到 comics.json
    final gate12 = source.gateFor(full.chapters[11].id);
    await gate12.started.future.timeout(const Duration(seconds: 5));
    gate12.release.complete();
    await _waitFor(() async => task.status == DownloadTaskStatus.completed);
    expect(task.error, isNull);

    book = (await ComicManager().findDownloadedComic(
      sourceId: source.id,
      comicId: full.id,
    ))!;
    expect(book.chapters.map((c) => c.number).toList(), [
      50,
      51,
      53,
      54,
      55,
      56,
      57,
      58,
      59,
      60,
      61,
      62,
    ]);
    expect(book.originalChapterCount, 12);

    final comicsJson = File('${tempRoot.path}/comics.json').readAsStringSync();
    expect(comicsJson.contains('"sourceId":"fake_inc"'), isTrue);
    expect(comicsJson.contains('"sourceComicId":"comic-inc"'), isTrue);
    expect(comicsJson.contains('"sourceChapterId":"ch50"'), isTrue);
  }, timeout: const Timeout(Duration(seconds: 30)));

  test('同源同漫画合并：保留旧章节、新章节插入、相同章节替换不重复', () async {
    final source = _IncrementalSource('fake_merge');
    manager.registerTestSource(source);
    await manager.init();

    final firstDetail = _detail(
      id: 'comic-merge',
      title: '可合并漫画',
      numbers: [50, 51, 52, 53, 54],
    );
    final firstTask = await manager.enqueue(
      source: source,
      detail: firstDetail,
      chapters: firstDetail.chapters,
    );
    await _waitFor(
      () async => firstTask.status == DownloadTaskStatus.completed,
    );
    var book = (await ComicManager().findDownloadedComic(
      sourceId: source.id,
      comicId: firstDetail.id,
    ))!;
    expect(book.chapters.map((c) => c.number).toList(), [50, 51, 52, 53, 54]);
    final old53Path = book.chapters[3].images.single.path;
    final old53Bytes = File(old53Path).readAsBytesSync();

    source.generation = 2;
    final secondDetail = _detail(
      id: 'comic-merge',
      title: '可合并漫画',
      numbers: [50, 51, 52, 53, 54, 55],
    );
    final secondTask = await manager.enqueue(
      source: source,
      detail: secondDetail,
      chapters: [
        secondDetail.chapters[3], // 53 重复
        secondDetail.chapters[4], // 54 重复
        secondDetail.chapters[5], // 55 新增
      ],
      mergeComicName: book.name,
    );
    expect(secondTask.ownsComicDir, isFalse);
    expect(secondTask.comicDirName, book.name);
    expect(secondTask.chapters[0].replaceExisting, isTrue);
    expect(secondTask.chapters[1].replaceExisting, isTrue);
    expect(secondTask.chapters[2].replaceExisting, isFalse);

    await _waitFor(
      () async => secondTask.status == DownloadTaskStatus.completed,
    );
    expect(secondTask.error, isNull);

    final matches = ComicManager().comics
        .where(
          (c) => c.sourceId == source.id && c.sourceComicId == firstDetail.id,
        )
        .toList();
    expect(matches, hasLength(1), reason: '相同漫画只保留一本');
    book = matches.single;
    expect(book.chapters.map((c) => c.number).toList(), [
      50,
      51,
      52,
      53,
      54,
      55,
    ]);
    final ids = book.chapters
        .map((c) => c.sourceChapterId)
        .whereType<String>()
        .toList();
    expect(ids.toSet().length, ids.length, reason: '相同章节不重复保留');

    final new53Bytes = File(
      book.chapters[3].images.single.path,
    ).readAsBytesSync();
    expect(new53Bytes, isNot(equals(old53Bytes)), reason: '重复章节应替换为新内容');
    expect(new53Bytes[4], 253);
    expect(book.chapters[5].sourceChapterId, 'ch55');

    final chaptersDir = Directory(
      '${tempRoot.path}/comics/${book.name}/chapters',
    );
    final dirs = chaptersDir
        .listSync()
        .whereType<Directory>()
        .where(
          (d) => !d.path.split(Platform.pathSeparator).last.startsWith('.'),
        )
        .toList();
    expect(dirs, hasLength(6));
    expect(
      chaptersDir.listSync().any(
        (e) =>
            e is Directory &&
            e.path.split(Platform.pathSeparator).last.startsWith('.tmp_'),
      ),
      isFalse,
    );
  }, timeout: const Timeout(Duration(seconds: 30)));

  test('同名下载漫画可检测合并；同名本地导入漫画不参与匹配', () async {
    final source1 = _IncrementalSource('fake_src1');
    manager.registerTestSource(source1);
    await manager.init();

    final firstDetail = _detail(
      id: 'comic-src1',
      title: '同名漫画',
      numbers: [50, 51, 52],
    );
    final firstTask = await manager.enqueue(
      source: source1,
      detail: firstDetail,
      chapters: firstDetail.chapters,
    );
    await _waitFor(
      () async => firstTask.status == DownloadTaskStatus.completed,
    );
    final book = (await ComicManager().findDownloadedComic(
      sourceId: source1.id,
      comicId: firstDetail.id,
    ))!;
    expect(book.name, '同名漫画');

    // 同名本地导入漫画不会命中“下载漫画”匹配
    await ComicManager().loadComics();
    ComicManager().comics.add(
      Comic('导入同名', [Chapter(1, '/tmp/imported', const [], title: '第1话')]),
    );
    expect(
      await manager.findExistingComic(
        sourceId: 'other-source',
        comicId: 'other-comic',
        title: '导入同名',
      ),
      isNull,
    );

    // 不同来源但同名：findExistingComic 应返回已有下载书，合并到同名书
    final source2 = _IncrementalSource('fake_src2');
    manager.registerTestSource(source2);
    final matched = await manager.findExistingComic(
      sourceId: source2.id,
      comicId: 'comic-src2',
      title: '同名漫画',
    );
    expect(matched?.name, '同名漫画');

    final secondDetail = _detail(
      id: 'comic-src2',
      title: '同名漫画',
      numbers: [52, 53],
      idPrefix: 'other-ch',
    );
    final secondTask = await manager.enqueue(
      source: source2,
      detail: secondDetail,
      chapters: secondDetail.chapters,
      mergeComicName: book.name,
    );
    expect(secondTask.chapters[0].replaceExisting, isTrue);
    expect(secondTask.chapters[1].replaceExisting, isFalse);
    await _waitFor(
      () async => secondTask.status == DownloadTaskStatus.completed,
    );

    final sameNameBooks = ComicManager().comics
        .where((c) => c.name == '同名漫画')
        .toList();
    expect(sameNameBooks, hasLength(1));
    final merged = sameNameBooks.single;
    expect(merged.sourceId, source2.id);
    expect(merged.chapters.map((c) => c.number).toList(), [50, 51, 52, 53]);
    final ch52 = merged.chapters.firstWhere((c) => c.number == 52);
    expect(ch52.sourceChapterId, 'other-ch52');
    final dirs = Directory(
      '${tempRoot.path}/comics/同名漫画/chapters',
    ).listSync().whereType<Directory>().toList();
    expect(dirs, hasLength(4), reason: '重复第52章旧目录应被删除，不残留');
    final imported = ComicManager().comics.firstWhere((c) => c.name == '导入同名');
    expect(imported.sourceId, isNull);
    expect(imported.sourceComicId, isNull);
  }, timeout: const Timeout(Duration(seconds: 30)));
}
