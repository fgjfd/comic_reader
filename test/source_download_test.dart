import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:comic/core/sources/comic_source.dart';
import 'package:comic/core/sources/source_cache.dart';
import 'package:comic/core/sources/source_downloader.dart';
import 'package:comic/core/utils/comic_manager.dart';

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

class _FakeSource implements ComicSource {
  int imageFetchCount = 0;

  @override
  String get id => 'fake';

  @override
  String get name => '测试源';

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
  Future<SourceComicDetail> getDetail(String comicId) async {
    return const SourceComicDetail(
      id: 'comic-1',
      title: '测试漫画',
      author: '作者',
      coverUrl: 'https://example.com/cover.jpg',
      description: '简介',
      tags: ['热血'],
      chapters: [
        SourceChapter(id: 'c0', title: 'VIP章', index: 1, locked: true),
        SourceChapter(
          id: 'c1',
          title: '第1话',
          index: 2,
          locked: false,
          imageCount: 2,
        ),
        SourceChapter(
          id: 'c2',
          title: '第2话',
          index: 3,
          locked: false,
          imageCount: 1,
        ),
      ],
    );
  }

  @override
  Future<List<SourceImage>> getChapterImages(String chapterId) async {
    if (chapterId == 'c1') {
      return const [
        SourceImage(
          url: 'https://example.com/c1/1.jpg',
          width: 800,
          height: 1200,
        ),
        SourceImage(
          url: 'https://example.com/c1/2.jpg',
          width: 800,
          height: 1200,
        ),
      ];
    }
    if (chapterId == 'c2') {
      return const [
        SourceImage(
          url: 'https://example.com/c2/1.jpg',
          width: 800,
          height: 1200,
        ),
      ];
    }
    throw Exception('locked');
  }

  @override
  Future<Uint8List> fetchImageBytes(String url) async {
    imageFetchCount++;
    return _fakeJpeg(imageFetchCount);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempRoot;
  const pathChannel = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() {
    tempRoot = Directory.systemTemp.createTempSync('jingyue_source_test_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, (call) async {
          return tempRoot.path;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, null);
    try {
      if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
    } catch (_) {}
  });

  test(
    'downloads unlocked chapters to library and skips locked chapters',
    () async {
      final source = _FakeSource();
      final detail = await source.getDetail('comic-1');
      final progress = <String>[];
      final result = await SourceDownloadService.downloadToLibrary(
        source,
        detail,
        onProgress: (done, total, message) {
          progress.add('$done/$total:$message');
        },
      );

      expect(result.downloadedChapters, 2);
      expect(result.skippedLockedChapters, 1);
      expect(result.errors, isEmpty);
      expect(result.comic.name, '测试漫画');
      expect(result.comic.chapters.length, 2);
      expect(result.comic.chapters[0].title, '第1话');
      expect(result.comic.chapters[0].images.length, 2);
      expect(result.comic.chapters[1].images.length, 1);
      expect(File(result.comic.coverImagePath!).existsSync(), isTrue);
      for (final ch in result.comic.chapters) {
        expect(Directory(ch.path).existsSync(), isTrue);
        for (final img in ch.images) {
          expect(File(img.path).existsSync(), isTrue);
          expect(img.originalWidth, 800);
          expect(img.originalHeight, 1200);
        }
      }
      expect(ComicManager().comics.any((c) => c.name == '测试漫画'), isTrue);
      expect(progress, isNotEmpty);
    },
  );

  test('online page cache writes once and reuses cached file', () async {
    final source = _FakeSource();
    const image = SourceImage(
      url: 'https://example.com/page/1.jpg',
      width: 800,
      height: 1200,
    );
    final first = await SourceCache.fetchPage(
      source,
      'comic-cache',
      'chapter-cache',
      0,
      image,
    );
    expect(first.existsSync(), isTrue);
    expect(source.imageFetchCount, 1);

    final second = await SourceCache.fetchPage(
      source,
      'comic-cache',
      'chapter-cache',
      0,
      image,
    );
    expect(second.path, first.path);
    expect(source.imageFetchCount, 1);

    final found = await SourceCache.find(
      source.id,
      'comic-cache',
      'chapter-cache',
      0,
    );
    expect(found?.path, first.path);
  });
}
