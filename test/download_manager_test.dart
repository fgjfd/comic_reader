import 'dart:io';

import 'package:comic/core/sources/source_registry.dart';
import 'package:comic/core/utils/comic_manager.dart';
import 'package:comic/core/utils/download_manager.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const bool _live = bool.fromEnvironment('LIVE');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  test(
    '后台下载队列：加入任务、进度统计、断点续传标记与入库',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('jingyue_dl');
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async => tempDir.path);
      addTearDown(() async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      await SourceRegistry.ensureLoaded(force: true);
      final source = SourceRegistry.all.firstWhere((s) => s.id == 'caigle');
      final results = await source.search('斗罗');
      expect(results, isNotEmpty);
      final detail = await source.getDetail(results.first.id);
      final free = detail.chapters.where((c) => !c.locked).toList();
      expect(free, isNotEmpty);
      final chapter = free.first;

      final manager = DownloadManager.instance;
      final task = await manager.enqueue(
        source: source,
        detail: detail,
        chapters: [chapter],
      );
      // ignore: avoid_print
      print(
        '[download] enqueued ${task.id} ${task.title} chapters=${task.totalChapters}',
      );

      final deadline = DateTime.now().add(const Duration(seconds: 90));
      while (DateTime.now().isBefore(deadline) &&
          task.status != DownloadTaskStatus.completed &&
          task.status != DownloadTaskStatus.failed) {
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      // ignore: avoid_print
      print(
        '[download] status=${task.status.name} msg=${task.statusMessage} '
        'progress=${task.progress.toStringAsFixed(2)} speed=${DownloadFormat.speed(task.speedBytesPerSec)} '
        'eta=${DownloadFormat.eta(task.etaSeconds)} images=${task.downloadedImages}/${task.plannedImages} '
        'bytes=${task.downloadedBytes} err=${task.error}',
      );
      expect(task.status, DownloadTaskStatus.completed, reason: task.error);
      expect(task.downloadedImages, greaterThan(0));
      expect(task.downloadedBytes, greaterThan(100));
      final cm = ComicManager();
      await cm.loadComics();
      expect(cm.comics.any((c) => c.name == task.comicDirName), isTrue);
      expect(File('${tempDir.path}/download_tasks.json').existsSync(), isTrue);
      final chaptersDir = Directory(
        '${tempDir.path}/comics/${task.comicDirName}/chapters',
      );
      expect(chaptersDir.existsSync(), isTrue);
      expect(
        chaptersDir.listSync(recursive: true).whereType<File>().isNotEmpty,
        isTrue,
      );

      // 持久化任务状态应为 completed，可被下次启动恢复
      final saved = File(
        '${tempDir.path}/download_tasks.json',
      ).readAsStringSync();
      expect(saved.contains('"status":"completed"'), isTrue);
      expect(saved.contains('"downloadedImages"'), isTrue);
    },
    skip: _live ? false : '使用 --dart-define=LIVE=true 运行',
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
