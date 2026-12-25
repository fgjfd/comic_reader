import 'package:comic/core/sources/source_registry.dart';
import 'package:comic/main.dart' as app;
import 'package:comic/presentation/pages/source_detail_page.dart';
import 'package:comic/presentation/pages/source_reader_page.dart';
import 'package:comic/presentation/pages/source_search_page.dart';
import 'package:comic/presentation/widgets/pressable.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

Future<void> _pump(WidgetTester tester, [int millis = 300]) async {
  await tester.pump(Duration(milliseconds: millis));
  if (find.text('稍后').evaluate().isNotEmpty) {
    await tester.tap(find.text('稍后').last, warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 300));
  }
}

Future<void> _waitFor(
  WidgetTester tester,
  Finder finder, {
  int seconds = 60,
  String? reason,
}) async {
  final deadline = DateTime.now().add(Duration(seconds: seconds));
  while (DateTime.now().isBefore(deadline)) {
    if (finder.evaluate().isNotEmpty) return;
    await _pump(tester);
  }
  fail(reason ?? '等待超时：$finder');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('可插拔站点：导入脚本识别 + 搜索 → 详情 → 在线阅读', (tester) async {
    await app.main();
    await tester.pump();
    await _pump(tester, 1000);

    // 我的 → 在线漫画源
    await _waitFor(tester, find.text('我的'));
    await tester.tap(find.text('我的').last);
    await _pump(tester, 500);
    await _waitFor(tester, find.text('在线漫画源'));
    await tester.tap(find.text('在线漫画源').last);
    await _pump(tester, 500);

    await _waitFor(tester, find.byType(SourceSearchPage));
    await _waitFor(tester, find.text('漫蛙1'));
    expect(find.text('漫蛙2'), findsOneWidget);
    expect(find.text('漫蛙3'), findsOneWidget);
    expect(find.text('拷贝漫画'), findsOneWidget);
    expect(find.text('漫画1234'), findsOneWidget);
    expect(find.byTooltip('导入站点脚本（JSON）'), findsOneWidget);
    expect(find.byTooltip('站点测速'), findsOneWidget);

    // 模拟选择手机 JSON 文件后的导入流程：落盘到应用文档目录并刷新源列表
    await SourceRegistry.importScriptText(
      '{"schema":1,"id":"demo_import","name":"测试导入源","baseUrl":"https://example.com/","search":{},"detail":{},"images":{}}',
    );
    expect(SourceRegistry.all.any((s) => s.id == 'demo_import'), isTrue);
    await _waitFor(tester, find.text('测试导入源'));

    // 搜索
    await tester.enterText(find.byType(TextField), '斗罗');
    await tester.pump();
    await tester.tap(find.byTooltip('搜索'));
    await _waitFor(
      tester,
      find.byType(GridView),
      seconds: 60,
      reason: '搜索在线漫画超时',
    );

    final firstCard = find
        .descendant(of: find.byType(GridView), matching: find.byType(Pressable))
        .first;
    await tester.tap(firstCard);
    await _pump(tester, 500);

    await _waitFor(tester, find.byType(SourceDetailPage));
    await _waitFor(
      tester,
      find.textContaining('点击章节可在线阅读'),
      seconds: 60,
      reason: '漫画详情加载超时',
    );
    await _waitFor(tester, find.byIcon(Icons.chevron_right_rounded));

    // 点击第一个公开章节进入在线阅读
    await tester.tap(find.byIcon(Icons.chevron_right_rounded).first);
    await _pump(tester, 300);
    await _waitFor(tester, find.byType(SourceReaderPage));

    // 等待章节图片列表加载完成（显示“N 页”）；失败时页面会出现“重试”
    var loaded = false;
    final deadline = DateTime.now().add(const Duration(seconds: 60));
    while (DateTime.now().isBefore(deadline)) {
      if (find.textContaining(RegExp(r'\d+\s*页')).evaluate().isNotEmpty) {
        loaded = true;
        break;
      }
      if (find.text('重试').evaluate().isNotEmpty) {
        fail('在线阅读章节加载失败（出现重试按钮）');
      }
      await _pump(tester);
    }
    expect(loaded, isTrue, reason: '在线阅读章节图片加载超时');
  }, timeout: const Timeout(Duration(minutes: 5)));
}
