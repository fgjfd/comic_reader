import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:comic/core/models/comic_model.dart';
import 'package:comic/core/sources/comic_source.dart';
import 'package:comic/core/utils/comic_manager.dart';
import 'package:comic/core/utils/online_reading_manager.dart';

class _FakeSource implements ComicSource {
  @override
  String get id => 'fake_online';

  @override
  String get name => '测试在线源';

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
      const SourceComicDetail(id: 'c1', title: '漫画');

  @override
  Future<List<SourceImage>> getChapterImages(String chapterId) async =>
      const [];

  @override
  Future<Uint8List> fetchImageBytes(String url) async => Uint8List(0);
}

const _detail = SourceComicDetail(
  id: 'comic-1',
  title: '测试漫画',
  author: '作者',
  coverUrl: 'https://example.com/cover.jpg',
  chapters: [
    SourceChapter(id: 'ch1', title: '第1话', index: 1),
    SourceChapter(id: 'ch2', title: '第2话', index: 2),
  ],
);

const _ch1 = SourceChapter(id: 'ch1', title: '第1话', index: 1);
const _ch2 = SourceChapter(id: 'ch2', title: '第2话', index: 2);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempRoot;
  const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
  final source = _FakeSource();
  final manager = OnlineReadingManager.instance;

  setUp(() async {
    tempRoot = Directory.systemTemp.createTempSync('jingyue_online_reading_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, (call) async => tempRoot.path);
    await manager.resetForTest();
  });

  tearDown(() async {
    await manager.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, null);
    try {
      if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('在线阅读历史记录、收藏切换与文件持久化', () async {
    await manager.recordReading(
      source: source,
      detail: _detail,
      chapter: _ch1,
      chapterIndex: 0,
      imageIndex: 2,
      scrollProgress: 0.4,
    );

    expect(manager.historyEntries, hasLength(1));
    var entry = manager.historyEntries.single;
    expect(entry.sourceId, source.id);
    expect(entry.sourceName, source.name);
    expect(entry.comicId, _detail.id);
    expect(entry.title, _detail.title);
    expect(entry.chapterId, _ch1.id);
    expect(entry.chapterTitle, _ch1.title);
    expect(entry.imageIndex, 2);
    expect(entry.scrollProgress, 0.4);
    expect(entry.favorite, isFalse);
    expect(manager.favoriteEntries, isEmpty);

    final favored = await manager.toggleFavorite(
      source: source,
      detail: _detail,
      chapter: _ch2,
      chapterIndex: 1,
      imageIndex: 3,
      scrollProgress: 0.25,
    );
    expect(favored, isTrue);
    expect(manager.isFavorite(source.id, _detail.id), isTrue);
    expect(manager.favoriteEntries, hasLength(1));
    expect(manager.favoriteEntries.single.chapterId, _ch2.id);

    await manager.recordReading(
      source: source,
      detail: _detail,
      chapter: _ch2,
      chapterIndex: 1,
      imageIndex: 5,
      scrollProgress: 0.8,
    );
    entry = manager.entryFor(source.id, _detail.id)!;
    expect(entry.favorite, isTrue, reason: '记录进度不能清掉收藏状态');
    expect(entry.imageIndex, 5);
    expect(entry.scrollProgress, 0.8);

    await manager.flush();
    await manager.resetForTest();
    await manager.ensureLoaded();

    expect(manager.historyEntries, hasLength(1));
    entry = manager.historyEntries.single;
    expect(entry.favorite, isTrue);
    expect(entry.chapterId, _ch2.id);
    expect(entry.imageIndex, 5);
    expect(entry.scrollProgress, 0.8);
    expect(manager.favoriteEntries.single.comicId, _detail.id);

    await manager.setFavorite(source.id, _detail.id, false);
    expect(manager.favoriteEntries, isEmpty);
    expect(manager.historyEntries, hasLength(1));

    await manager.removeEntry(entry);
    expect(manager.historyEntries, isEmpty);
    await manager.flush();
    await manager.resetForTest();
    await manager.ensureLoaded();
    expect(manager.historyEntries, isEmpty);
  });

  test('阅读记录按最近阅读时间倒序，收藏按收藏时间倒序', () async {
    const detail2 = SourceComicDetail(
      id: 'comic-2',
      title: '另一部漫画',
      chapters: [_ch1],
    );
    await manager.recordReading(
      source: source,
      detail: _detail,
      chapter: _ch1,
      chapterIndex: 0,
      imageIndex: 0,
      scrollProgress: 0,
    );
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await manager.recordReading(
      source: source,
      detail: detail2,
      chapter: _ch1,
      chapterIndex: 0,
      imageIndex: 1,
      scrollProgress: 0.1,
    );
    expect(manager.historyEntries.first.comicId, detail2.id);

    await manager.toggleFavorite(
      source: source,
      detail: _detail,
      chapter: _ch1,
      chapterIndex: 0,
      imageIndex: 0,
      scrollProgress: 0,
    );
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await manager.toggleFavorite(
      source: source,
      detail: detail2,
      chapter: _ch1,
      chapterIndex: 0,
      imageIndex: 1,
      scrollProgress: 0.1,
    );
    expect(manager.favoriteEntries, hasLength(2));
    expect(manager.favoriteEntries.first.comicId, detail2.id);
  });

  test('清空历史记录：删除未收藏项，收藏保留并隐藏，重新阅读后恢复历史', () async {
    const detail2 = SourceComicDetail(
      id: 'comic-2',
      title: '另一部漫画',
      chapters: [_ch1],
    );
    await manager.recordReading(
      source: source,
      detail: _detail,
      chapter: _ch1,
      chapterIndex: 0,
      imageIndex: 1,
      scrollProgress: 0.2,
    );
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await manager.recordReading(
      source: source,
      detail: detail2,
      chapter: _ch1,
      chapterIndex: 0,
      imageIndex: 2,
      scrollProgress: 0.3,
    );
    await manager.toggleFavorite(
      source: source,
      detail: _detail,
      chapter: _ch1,
      chapterIndex: 0,
      imageIndex: 1,
      scrollProgress: 0.2,
    );
    expect(manager.historyEntries, hasLength(2));
    expect(manager.favoriteEntries, hasLength(1));

    await manager.clearHistory();

    expect(manager.historyEntries, isEmpty);
    expect(manager.favoriteEntries, hasLength(1));
    expect(manager.favoriteEntries.single.comicId, _detail.id);
    expect(manager.entryFor(source.id, _detail.id)?.inHistory, isFalse);
    expect(manager.entryFor(source.id, detail2.id), isNull);

    await manager.recordReading(
      source: source,
      detail: _detail,
      chapter: _ch2,
      chapterIndex: 1,
      imageIndex: 3,
      scrollProgress: 0.4,
    );
    expect(manager.historyEntries, hasLength(1));
    expect(manager.historyEntries.single.comicId, _detail.id);
    expect(manager.favoriteEntries, hasLength(1));
  });

  test('删除书架漫画时同步清理对应在线阅读历史和收藏', () async {
    await manager.recordReading(
      source: source,
      detail: _detail,
      chapter: _ch1,
      chapterIndex: 0,
      imageIndex: 2,
      scrollProgress: 0.4,
    );
    await manager.toggleFavorite(
      source: source,
      detail: _detail,
      chapter: _ch1,
      chapterIndex: 0,
      imageIndex: 2,
      scrollProgress: 0.4,
    );
    expect(manager.historyEntries, hasLength(1));
    expect(manager.favoriteEntries, hasLength(1));

    final comicManager = ComicManager();
    await comicManager.loadComics();
    comicManager.comics.clear();
    final localComic = Comic(
      _detail.title,
      const [],
      sourceId: source.id,
      sourceComicId: _detail.id,
      sourceName: source.name,
    );
    comicManager.comics.add(localComic);
    final beforeRevision = comicManager.libraryRevision.value;

    await comicManager.removeComic(comicManager.comics.indexOf(localComic));

    expect(comicManager.comics, isEmpty);
    expect(
      comicManager.libraryRevision.value,
      greaterThan(beforeRevision),
      reason: '书架变更需要通知历史页刷新',
    );
    expect(manager.historyEntries, isEmpty);
    expect(manager.favoriteEntries, isEmpty);
  });
}
