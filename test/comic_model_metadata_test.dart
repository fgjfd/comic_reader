import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:comic/core/models/comic_model.dart';

void main() {
  test('本地导入漫画的旧 JSON 保持兼容且不写入下载来源字段', () {
    final legacyJson = <String, dynamic>{
      'name': '本地导入漫画',
      'originalChapterCount': 1,
      'coverImagePath': '/tmp/cover.jpg',
      'type': 'comic',
      'chapters': [
        {
          'number': 1,
          'path': '/tmp/ch1',
          'title': '第1话',
          'images': [
            {
              'path': '/tmp/ch1/001.jpg',
              'originalWidth': 800,
              'originalHeight': 1200,
              'positionInChapter': 0,
            },
          ],
        },
      ],
    };
    final comic = Comic.fromJson(
      jsonDecode(jsonEncode(legacyJson)) as Map<String, dynamic>,
    );
    expect(comic.sourceId, isNull);
    expect(comic.sourceComicId, isNull);
    expect(comic.sourceName, isNull);
    expect(comic.chapters.single.sourceChapterId, isNull);
    final out = comic.toJson();
    expect(out.containsKey('sourceId'), isFalse);
    expect(out.containsKey('sourceComicId'), isFalse);
    expect(out['chapters'][0].containsKey('sourceChapterId'), isFalse);
  });

  test('下载漫画的源站/章节标识可 JSON 往返保留', () {
    final comic = Comic(
      '在线漫画',
      [
        Chapter(
          50,
          '/tmp/50',
          [ComicImage('/tmp/50/001.jpg', 800, 1200, 0)],
          title: '第50话',
          sourceChapterId: 'chapter-50',
        ),
      ],
      originalChapterCount: 100,
      coverImagePath: '/tmp/cover.jpg',
      sourceId: 'source-a',
      sourceComicId: 'comic-1',
      sourceName: '测试源',
    );
    final restored = Comic.fromJson(comic.toJson());
    expect(restored.sourceId, 'source-a');
    expect(restored.sourceComicId, 'comic-1');
    expect(restored.sourceName, '测试源');
    expect(restored.chapters.single.number, 50);
    expect(restored.chapters.single.sourceChapterId, 'chapter-50');
  });
}
