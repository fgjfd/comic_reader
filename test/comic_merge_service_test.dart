import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:comic/core/models/comic_model.dart';
import 'package:comic/core/utils/comic_manager.dart';
import 'package:comic/core/utils/comic_merge_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempRoot;
  const pathChannel = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    tempRoot = Directory.systemTemp.createTempSync('jingyue_merge_service_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, (call) async => tempRoot.path);
    final manager = ComicManager();
    await manager.loadComics();
    manager.comics.clear();
  });

  tearDown(() async {
    ComicManager().comics.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, null);
    try {
      if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<({Directory dir, File image})> makeChapter(
    String comicName,
    String dirName,
  ) async {
    final dir = Directory(
      '${tempRoot.path}/comics/$comicName/chapters/$dirName',
    );
    await dir.create(recursive: true);
    final image = File('${dir.path}/001.jpg');
    await image.writeAsBytes(<int>[0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4]);
    return (dir: dir, image: image);
  }

  test('不同站点同名漫画可查找并导入缺失章节，重复章节跳过，源书移除', () async {
    final a1 = await makeChapter('同名漫画', 'a1');
    final a3 = await makeChapter('同名漫画', 'a3');
    final targetCover = File('${tempRoot.path}/comics/同名漫画/cover.jpg');
    await targetCover.writeAsBytes(<int>[1, 2, 3]);
    final target = Comic(
      '同名漫画',
      [
        Chapter(
          1,
          a1.dir.path,
          [ComicImage(a1.image.path, 800, 1200, 0)],
          title: '第1话 相遇',
          sourceChapterId: 'a1',
        ),
        Chapter(
          3,
          a3.dir.path,
          [ComicImage(a3.image.path, 800, 1200, 0)],
          title: '第3话 后续',
          sourceChapterId: 'a3',
        ),
      ],
      originalChapterCount: 10,
      coverImagePath: targetCover.path,
      sourceId: 'siteA',
      sourceComicId: 'comicA',
      sourceName: '站点A',
    );
    // 故意和我方目标同名来源的漫画应被识别为同名站点
    final b1 = await makeChapter('同名漫画 (站点B)', 'b1');
    final b2 = await makeChapter('同名漫画 (站点B)', 'b2');
    final b3 = await makeChapter('同名漫画 (站点B)', 'b3');
    final b4 = await makeChapter('同名漫画 (站点B)', 'b4');
    final source = Comic(
      '同名漫画 (站点B)',
      [
        Chapter(
          1,
          b1.dir.path,
          [ComicImage(b1.image.path, 800, 1200, 0)],
          title: '第1话 相遇',
          sourceChapterId: 'b1',
        ),
        Chapter(
          2,
          b2.dir.path,
          [ComicImage(b2.image.path, 800, 1200, 0)],
          title: '第2话 发展',
          sourceChapterId: 'b2',
        ),
        Chapter(
          3,
          b3.dir.path,
          [ComicImage(b3.image.path, 800, 1200, 0)],
          title: '第3话 另一标题',
          sourceChapterId: 'b3',
        ),
        Chapter(
          4,
          b4.dir.path,
          [ComicImage(b4.image.path, 800, 1200, 0)],
          title: '第4话 结局',
          sourceChapterId: 'b4',
        ),
      ],
      originalChapterCount: 12,
      coverImagePath: targetCover.path,
      sourceId: 'siteB',
      sourceComicId: 'comicB',
      sourceName: '站点B',
    );
    final importedDir = await makeChapter('同名漫画', 'imported-ch');
    final imported = Comic('同名漫画', [
      Chapter(99, importedDir.dir.path, [
        ComicImage(importedDir.image.path, 800, 1200, 0),
      ], title: '本地导入章节'),
    ], coverImagePath: importedDir.image.path);
    final manager = ComicManager();
    manager.comics.addAll([target, source, imported]);

    final candidates = ComicMergeService.findCandidateComics(target);
    expect(candidates.map((c) => c.name).toList(), [
      '同名漫画 (站点B)',
    ], reason: '同名本地导入漫画不能作为候选');

    final plan = ComicMergeService.buildPlan(target, source);
    expect(plan.chaptersToImport.map((c) => c.number).toList(), [2, 4]);
    expect(plan.duplicateCount, 2);

    final merged = await ComicMergeService.mergeInto(
      target: target,
      source: source,
    );

    expect(merged.name, '同名漫画');
    expect(merged.coverImagePath, targetCover.path);
    expect(merged.sourceId, 'siteA');
    expect(merged.chapters.map((c) => c.number).toList(), [1, 2, 3, 4]);
    expect(merged.chapters.map((c) => c.sourceChapterId).toList(), [
      'a1',
      'b2',
      'a3',
      'b4',
    ]);
    final targetRoot = p.normalize(p.join(tempRoot.path, 'comics', '同名漫画'));
    for (final idx in [1, 3]) {
      final chapter = merged.chapters[idx];
      final imagePath = chapter.images.single.path;
      expect(File(imagePath).existsSync(), isTrue);
      expect(p.isWithin(targetRoot, p.normalize(imagePath)), isTrue);
    }
    expect(
      Directory('${tempRoot.path}/comics/同名漫画 (站点B)').existsSync(),
      isFalse,
      reason: '合并成功后源漫画目录应被移除',
    );
    expect(manager.comics.any((c) => c.name == '同名漫画 (站点B)'), isFalse);
    expect(manager.comics.any((c) => c.sourceId == null), isTrue);
    expect(File(importedDir.image.path).existsSync(), isTrue);

    final comicsJson = File('${tempRoot.path}/comics.json').readAsStringSync();
    expect(comicsJson.contains('同名漫画 (站点B)'), isFalse);
    expect(comicsJson.contains('"number":4'), isTrue);
  });
}
