import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:comic/core/sources/comic_source.dart';
import 'package:comic/core/utils/download_manager.dart';

class _GateSource implements ComicSource {
  final Completer<void> started = Completer<void>();
  final Completer<void> release = Completer<void>();

  @override
  String get id => 'fake_bg';

  @override
  String get name => '后台服务测试源';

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
  Future<List<SourceImage>> getChapterImages(String chapterId) async => const [
    SourceImage(url: 'https://example.com/bg/1.jpg'),
  ];

  @override
  Future<Uint8List> fetchImageBytes(String url) async {
    if (!started.isCompleted) started.complete();
    await release.future;
    return Uint8List.fromList(<int>[0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4]);
  }
}

Future<void> _waitFor(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 5),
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

  late Directory tempRoot;
  const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
  const backgroundChannel = MethodChannel(
    'com.example.comic/background_download',
  );
  final calls = <MethodCall>[];
  final manager = DownloadManager.instance;

  setUp(() async {
    calls.clear();
    tempRoot = Directory.systemTemp.createTempSync('jingyue_bg_service_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, (call) async => tempRoot.path);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(backgroundChannel, (call) async {
          calls.add(call);
          return true;
        });
    manager.resetForTest();
  });

  tearDown(() async {
    manager.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(backgroundChannel, null);
    try {
      if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('下载进行中启动前台服务通知，完成后停止服务', () async {
    final source = _GateSource();
    manager.registerTestSource(source);
    await manager.init();

    const detail = SourceComicDetail(
      id: 'comic-bg',
      title: '后台下载测试',
      chapters: [
        SourceChapter(id: 'ch1', title: '第1话', index: 1, imageCount: 1),
      ],
    );
    final task = await manager.enqueue(
      source: source,
      detail: detail,
      chapters: detail.chapters,
    );
    await source.started.future.timeout(const Duration(seconds: 5));
    await _waitFor(
      () => calls.any((c) => c.method == 'start'),
      timeout: const Duration(seconds: 3),
    );
    final startCall = calls.lastWhere((c) => c.method == 'start');
    final args = Map<String, dynamic>.from(startCall.arguments as Map);
    expect(args['title'], '鲸阅后台下载');
    expect((args['message'] as String).contains('后台下载测试'), isTrue);
    expect(args.containsKey('progress'), isTrue);

    source.release.complete();
    await _waitFor(() => task.status == DownloadTaskStatus.completed);
    await _waitFor(
      () => calls.any((c) => c.method == 'stop'),
      timeout: const Duration(seconds: 3),
    );
    expect(calls.last.method, 'stop');
    expect(manager.tasks.where((t) => t.isActive), isEmpty);
  }, timeout: const Timeout(Duration(seconds: 30)));
}
