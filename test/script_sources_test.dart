import 'dart:io';

import 'package:comic/core/sources/source_registry.dart';
import 'package:comic/core/sources/script_source.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const bool _live = bool.fromEnvironment('LIVE');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('站点脚本注册表', () {
    test('内置脚本加载后包含漫蛙1/2/3、拷贝漫画、漫画1234、小包子、G社漫画、好多漫、好国漫、读漫屋', () async {
      await SourceRegistry.ensureLoaded(force: true);
      final ids = SourceRegistry.all.map((e) => e.id).toList();
      expect(
        ids,
        containsAll(<String>[
          'manwa1',
          'manwa2',
          'manwa3',
          'caigle',
          'wmh',
          'baozimh',
          'gmh',
          'haoduoman',
          'haoguoman8_crawler',
          'dumanwu',
        ]),
      );
      expect(ids.length, 10);
      expect(
        SourceRegistry.all.firstWhere((s) => s.id == 'haoguoman8_crawler').name,
        '好国漫',
      );
      expect(
        SourceRegistry.all.firstWhere((s) => s.id == 'dumanwu').name,
        '读漫屋',
      );
      final manwa = SourceRegistry.all.where((s) => s.id.startsWith('manwa'));
      expect(manwa.map((s) => s.name).toSet(), {'漫蛙1', '漫蛙2', '漫蛙3'});
      for (final source in SourceRegistry.all) {
        expect(source.categories, isNotEmpty, reason: '${source.id} 缺少分类');
      }
    });

    test('脚本格式校验会拒绝无效脚本', () {
      expect(
        () => SourceScript.fromJsonString('{}'),
        throwsA(isA<SourceScriptException>()),
      );
      expect(
        () => SourceScript.fromJsonString(
          '{"schema":1,"id":"a","name":"a","baseUrl":"ftp://x","search":{},"detail":{},"images":{}}',
        ),
        throwsA(isA<SourceScriptException>()),
      );
    });

    test('从手机导入脚本后自动识别站点并覆盖内置脚本', () async {
      final tempDir = await Directory.systemTemp.createTemp('jingyue_src');
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async => tempDir.path);
      addTearDown(() async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
        await SourceRegistry.ensureLoaded(force: true);
      });

      final script = await SourceRegistry.importScriptText(
        '{"schema":1,"id":"custom_test","name":"导入测试源","baseUrl":"https://example.com/","search":{},"detail":{},"images":{}}',
      );
      expect(script.id, 'custom_test');
      expect(script.name, '导入测试源');
      expect(
        File(
          '${tempDir.path}${Platform.pathSeparator}sources'
          '${Platform.pathSeparator}custom_test.json',
        ).existsSync(),
        isTrue,
      );
      expect(
        SourceRegistry.all.any(
          (s) => s.id == 'custom_test' && s.name == '导入测试源',
        ),
        isTrue,
      );

      // 同一 id 再次导入视为覆盖更新
      await SourceRegistry.importScriptText(
        '{"schema":1,"id":"custom_test","name":"导入测试源2","baseUrl":"https://example.com/","search":{},"detail":{},"images":{}}',
      );
      expect(SourceRegistry.all.where((s) => s.id == 'custom_test').length, 1);
      expect(
        SourceRegistry.all.firstWhere((s) => s.id == 'custom_test').name,
        '导入测试源2',
      );

      // 非法脚本不应破坏已有源
      await expectLater(
        SourceRegistry.importScriptText('{"schema":99}'),
        throwsA(isA<SourceScriptException>()),
      );
      expect(SourceRegistry.all.any((s) => s.id == 'manwa1'), isTrue);
    });
  });

  group(
    '真实站点冒烟（需 --dart-define=LIVE=true）',
    () {
      setUpAll(() {
        // flutter_test 会安装返回 400 的假 HttpClient；真实站点冒烟恢复真实网络。
        HttpOverrides.global = null;
      });
      for (final entry in const {
        'manwa1': '斗罗',
        'caigle': '斗罗',
        'wmh': '斗罗',
        'baozimh': '斗罗',
        'gmh': '斗罗',
        'haoduoman': '斗罗',
        'haoguoman8_crawler': '斗破苍穹',
        'dumanwu': '斗破苍穹',
      }.entries) {
        test('${entry.key} 搜索→详情→章节→图片', () async {
          await SourceRegistry.ensureLoaded(force: true);
          final source = SourceRegistry.all.firstWhere(
            (s) => s.id == entry.key,
          );

          final results = await source.search(entry.value);
          expect(results, isNotEmpty, reason: '${entry.key} 搜索无结果');
          final first = results.first;
          if (entry.key == 'baozimh' || entry.key == 'gmh') {
            expect(
              first.title,
              isNot(matches(RegExp(r'^[a-z0-9_-]+$'))),
              reason: '${entry.key} 标题不应回退为拼音 slug',
            );
            expect(
              RegExp(r'[\u4e00-\u9fff]').hasMatch(first.title),
              isTrue,
              reason: '${entry.key} 搜索标题应包含中文',
            );
          }
          // ignore: avoid_print
          print(
            '[${entry.key}] search: ${results.length} -> ${first.id} ${first.title}',
          );

          final detail = await source.getDetail(first.id);
          expect(detail.title.trim(), isNotEmpty);
          expect(detail.chapters, isNotEmpty, reason: '${entry.key} 详情无章节');
          // ignore: avoid_print
          print(
            '[${entry.key}] detail: ${detail.title} cover=${detail.coverUrl.isNotEmpty} chapters=${detail.chapters.length}',
          );

          if (detail.coverUrl.isNotEmpty) {
            final cover = await source.fetchImageBytes(detail.coverUrl);
            expect(cover, isNotEmpty, reason: '${entry.key} 封面为空');
            // ignore: avoid_print
            print('[${entry.key}] cover bytes=${cover.length}');
          }

          final free = detail.chapters.where((c) => !c.locked).toList();
          expect(free, isNotEmpty, reason: '${entry.key} 没有非锁定章节');
          final chapter = free.first;
          final images = await source.getChapterImages(chapter.id);
          expect(images, isNotEmpty, reason: '${entry.key} 章节无图片');
          // ignore: avoid_print
          print(
            '[${entry.key}] chapter "${chapter.title}" images=${images.length} first=${images.first.url}',
          );

          final bytes = await source.fetchImageBytes(images.first.url);
          expect(bytes.length, greaterThan(100), reason: '${entry.key} 图片过小');
          // ignore: avoid_print
          print('[${entry.key}] image bytes=${bytes.length}');
        }, timeout: const Timeout(Duration(minutes: 3)));
      }

      test(
        'dumanwu 全知读者视角 完整目录与打包加密图片解析',
        () async {
          await SourceRegistry.ensureLoaded(force: true);
          final source = SourceRegistry.all.firstWhere(
            (s) => s.id == 'dumanwu',
          );
          final rec = await source.fetchRecommendations();
          expect(rec, isNotEmpty, reason: '读漫屋首页推荐为空');
          expect(rec.first.title.trim(), isNotEmpty);
          expect(rec.first.id, isNotEmpty);
          final categoryItems = await source.fetchCategory('1');
          expect(categoryItems, isNotEmpty, reason: '读漫屋冒险分类为空');
          expect(categoryItems.first.title.trim(), isNotEmpty);
          final latency = await source.measureLatency();
          expect(latency, isNotNull, reason: '读漫屋测速失败');
          final detail = await source.getDetail('DjhyZKq');
          expect(detail.title, '全知读者视角');
          expect(detail.author, contains('Sleepy-C'));
          expect(detail.coverUrl, startsWith('http'));
          expect(detail.chapters.length, 323);
          expect(detail.chapters.first.title, contains('序章'));
          expect(detail.chapters.last.title, contains('322'));
          final images = await source.getChapterImages(
            detail.chapters.first.id,
          );
          expect(images.length, 60);
          final bytes = await source.fetchImageBytes(images.first.url);
          expect(bytes.length, greaterThan(100));
          // ignore: avoid_print
          print(
            '[dumanwu] home=${rec.length} category=${categoryItems.length} '
            'latency=${latency}ms detail="${detail.title}" '
            'chapters=${detail.chapters.length} '
            'first="${detail.chapters.first.title}" pages=${images.length} '
            'imageBytes=${bytes.length}',
          );
        },
        timeout: const Timeout(Duration(minutes: 5)),
      );

      test(
        'haoguoman8_crawler 全部国家/题材分类、首页推荐、测速',
        () async {
          await SourceRegistry.ensureLoaded(force: true);
          final source = SourceRegistry.all.firstWhere(
            (s) => s.id == 'haoguoman8_crawler',
          );
          expect(source.name, '好国漫');
          final latency = await source.measureLatency();
          expect(latency, isNotNull, reason: '好国漫测速失败');
          expect(source.categories, hasLength(24));
          for (final cat in source.categories) {
            final items = await source.fetchCategory(cat.id);
            expect(
              items,
              isNotEmpty,
              reason: '好国漫分类 ${cat.id} (${cat.name}) 无结果',
            );
            expect(
              items.first.title.trim(),
              isNotEmpty,
              reason: '好国漫分类 ${cat.id} 标题为空',
            );
          }
          final rec = await source.fetchRecommendations();
          expect(rec, isNotEmpty, reason: '好国漫首页推荐为空');
          expect(rec.first.title.trim(), isNotEmpty);
          // ignore: avoid_print
          print(
            '[haoguoman8_crawler] latency=${latency}ms categories=${source.categories.length} recommend=${rec.length}',
          );
        },
        timeout: const Timeout(Duration(minutes: 2)),
      );

      test(
        'baozimh 非等长分段图片解码（我！天命大反派 第2话）',
        () async {
          await SourceRegistry.ensureLoaded(force: true);
          final source = SourceRegistry.all.firstWhere(
            (s) => s.id == 'baozimh',
          );
          final detail = await source.getDetail(
            'wotianmingdafanpai-tianmingfanpaiyuanzhuhuizhudongman',
          );
          final chapter = detail.chapters.firstWhere(
            (c) => c.title.contains('天命值'),
            orElse: () => detail.chapters[1],
          );
          final images = await source.getChapterImages(chapter.id);
          expect(images.length, greaterThan(100), reason: '第2话应有完整图片列表');
          final bytes = await source.fetchImageBytes(images.first.url);
          expect(bytes.length, greaterThan(100));
          // ignore: avoid_print
          print(
            '[baozimh-fix] chapter=${chapter.title} images=${images.length} bytes=${bytes.length}',
          );
        },
        timeout: const Timeout(Duration(minutes: 2)),
      );

      test('分类/首页推荐/测速均可用', () async {
        await SourceRegistry.ensureLoaded(force: true);
        for (final source in SourceRegistry.all) {
          final latency = await source.measureLatency();
          expect(latency, isNotNull, reason: '${source.id} 测速失败');
          // ignore: avoid_print
          print('[${source.id}] latency=${latency}ms');

          final cats = source.categories;
          expect(cats, isNotEmpty, reason: '${source.id} 分类为空');
          final catItems = await source.fetchCategory(cats.first.id);
          expect(
            catItems,
            isNotEmpty,
            reason: '${source.id} 分类 ${cats.first.id} 无结果',
          );
          // ignore: avoid_print
          print(
            '[${source.id}] category ${cats.first.name}: ${catItems.length} -> ${catItems.first.title}',
          );
          if (source.id == 'baozimh' || source.id == 'gmh') {
            expect(
              catItems.first.title,
              isNot(matches(RegExp(r'^[a-z0-9_-]+$'))),
              reason: '${source.id} 分类标题不应回退为拼音 slug',
            );
            expect(
              RegExp(r'[\u4e00-\u9fff]').hasMatch(catItems.first.title),
              isTrue,
              reason: '${source.id} 分类标题应包含中文',
            );
          }

          final rec = await source.fetchRecommendations();
          expect(rec, isNotEmpty, reason: '${source.id} 首页推荐为空');
          if (source.id == 'baozimh' || source.id == 'gmh') {
            final relativeTime = RegExp(r'^\d+(分钟|小时|天|周|月|年)前$');
            expect(
              rec.first.title,
              isNot(matches(RegExp(r'^[a-z0-9_-]+$'))),
              reason: '${source.id} 首页推荐标题不应回退为拼音 slug',
            );
            expect(
              rec.first.title,
              isNot(matches(relativeTime)),
              reason: '${source.id} 首页推荐标题不应取成更新时间',
            );
            expect(
              RegExp(r'[\u4e00-\u9fff]').hasMatch(rec.first.title),
              isTrue,
              reason: '${source.id} 首页推荐标题应包含中文',
            );
          }
          // ignore: avoid_print
          print(
            '[${source.id}] recommend: ${rec.length} -> ${rec.first.title}',
          );
        }
      }, timeout: const Timeout(Duration(minutes: 3)));
    },
    skip: _live ? false : '使用 --dart-define=LIVE=true 运行',
  );
}
