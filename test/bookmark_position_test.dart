import 'dart:convert';
import 'dart:io';

import 'package:comic/core/services/comic_service.dart';
import 'package:comic/core/utils/bookmark_manager.dart';
import 'package:comic/core/utils/bookmark_position.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('图片内书签位置计算', () {
    test('根据 ItemPosition 计算长图内归一化位置', () {
      // 图片高度是视口 2.5 倍，图片顶部已滚出 0.75 个视口：处于滚动范围一半。
      expect(
        bookmarkImageOffsetFromEdges(-0.75, 1.75),
        closeTo(0.5, 1e-6),
      );
      expect(bookmarkImageOffsetFromEdges(-1.5, 1.0), closeTo(0.8, 1e-6));
      expect(bookmarkImageOffsetFromEdges(0, 2.5), closeTo(0.2, 1e-6));
      // 普通短图也记录图片在视口可用空间内的位置。
      expect(
        bookmarkImageOffsetFromEdges(0.2, 0.8),
        closeTo(0.5, 1e-6),
      );
      expect(
        bookmarkRestoreLeading(
          offset: 0.5,
          itemLeadingEdge: 0.2,
          itemTrailingEdge: 0.8,
        ),
        closeTo(0.2, 1e-6),
      );
    });

    test('恢复到图片内位置所需滚动像素', () {
      expect(
        bookmarkRestoreDelta(
          offset: 0.5,
          itemLeadingEdge: 0,
          itemTrailingEdge: 2.5,
          viewportDimension: 1000,
        ),
        closeTo(750, 1e-6),
      );
      expect(
        bookmarkRestoreDelta(
          offset: 0.0,
          itemLeadingEdge: 0,
          itemTrailingEdge: 2.5,
          viewportDimension: 1000,
        ),
        0,
      );
      expect(
        bookmarkRestoreDelta(
          offset: 0.5,
          itemLeadingEdge: 0,
          itemTrailingEdge: 0.8,
          viewportDimension: 1000,
        ),
        0,
      );
    });
  });

  testWidgets('ScrollablePositionedList 按图片内比例恢复并精确落点', (tester) async {
    final controller = ItemScrollController();
    final offsetController = ScrollOffsetController();
    final listener = ItemPositionsListener.create();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 600,
            child: LayoutBuilder(
              builder: (context, constraints) => ScrollablePositionedList.builder(
                itemScrollController: controller,
                scrollOffsetController: offsetController,
                itemPositionsListener: listener,
                itemCount: 3,
                itemBuilder: (context, index) => SizedBox(
                  height: index == 0 ? 1500 : 500,
                  child: Text('item $index'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    const targetOffset = 0.5;
    controller.jumpTo(index: 0, alignment: 0);
    await tester.pumpAndSettle();

    final before = listener.itemPositions.value.firstWhere(
      (p) => p.index == 0,
    );
    final delta = bookmarkRestoreDelta(
      offset: targetOffset,
      itemLeadingEdge: before.itemLeadingEdge,
      itemTrailingEdge: before.itemTrailingEdge,
      viewportDimension: 600,
    );
    expect(delta, greaterThan(0));

    final scrollFuture = offsetController.animateScroll(
      offset: delta,
      duration: const Duration(milliseconds: 1),
      curve: Curves.linear,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 2));
    await scrollFuture;
    await tester.pumpAndSettle();

    final after = listener.itemPositions.value.firstWhere((p) => p.index == 0);
    expect(
      bookmarkImageOffsetFromEdges(
        after.itemLeadingEdge,
        after.itemTrailingEdge,
      ),
      closeTo(targetOffset, 0.02),
    );
  });

  group('Bookmark 精准位置持久化', () {
    test('兼容旧书签 JSON 并保存 imageOffset', () {
      final old = Bookmark.fromJson({
        'chapterNumber': 2,
        'imagePosition': 5,
        'name': '旧书签',
        'createdAt': '2026-01-01T00:00:00.000',
        'isAuto': false,
      });
      expect(old.imageOffset, 0.0);

      final bookmark = Bookmark(
        chapterNumber: 2,
        imagePosition: 5,
        imageOffset: 0.375,
        name: '精确位置',
        createdAt: DateTime(2026, 1, 1),
      );
      final restored = Bookmark.fromJson(
        jsonDecode(jsonEncode(bookmark.toJson())) as Map<String, dynamic>,
      );
      expect(restored.imageOffset, closeTo(0.375, 1e-9));
      expect(restored, bookmark);
      expect(bookmark.toJson()['imageOffset'], 0.375);
    });

    test('阅读进度文件保存并读取 imageOffset', () async {
      final tempDir = Directory.systemTemp.createTempSync('bookmark_progress');
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async => tempDir.path);
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      await ComicService.saveReadingProgress(
        '精准书签测试',
        3,
        7,
        imageOffset: 0.625,
      );
      final progress = await ComicService.loadReadingProgress('精准书签测试');
      expect(progress, isNotNull);
      expect(progress!['chapter'], 3);
      expect(progress['image'], 7);
      expect((progress['imageOffset'] as num).toDouble(), closeTo(0.625, 1e-9));
    });
  });
}
