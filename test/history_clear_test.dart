import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:comic/core/utils/bookmark_manager.dart';
import 'package:comic/core/utils/comic_manager.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempRoot;
  const pathChannel = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() {
    tempRoot = Directory.systemTemp.createTempSync('jingyue_clear_history_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, (call) async => tempRoot.path);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, null);
    try {
      if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('清空本地历史：清空阅读进度与自动书签，保留手动书签', () async {
    final manager = ComicManager();
    final bookmarks = BookmarkManager();
    await manager.saveReadingProgress('历史测试书', 2, 5);
    await bookmarks.saveBookmark(
      '历史测试书',
      Bookmark(
        chapterNumber: 2,
        imagePosition: 5,
        name: '最近阅读: 第 2 章 - 图片 6',
        createdAt: DateTime.now(),
        isAuto: true,
      ),
    );
    await bookmarks.saveBookmark(
      '历史测试书',
      Bookmark(
        chapterNumber: 1,
        imagePosition: 0,
        name: '手动书签',
        createdAt: DateTime.now(),
        isAuto: false,
      ),
    );
    expect(await manager.loadAllReadingProgress(), hasLength(1));
    expect(await bookmarks.loadBookmarks('历史测试书'), hasLength(2));

    final beforeRevision = manager.libraryRevision.value;
    await manager.clearHistory();

    expect(await manager.loadAllReadingProgress(), isEmpty);
    final remaining = await bookmarks.loadBookmarks('历史测试书');
    expect(remaining, hasLength(1));
    expect(remaining.single.isAuto, isFalse);
    expect(remaining.single.name, '手动书签');
    expect(manager.libraryRevision.value, greaterThan(beforeRevision));
  });
}
