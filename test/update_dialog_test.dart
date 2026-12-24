import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:comic/core/constants/app_links.dart';
import 'package:comic/core/services/update_service.dart';
import 'package:comic/presentation/widgets/update_dialog.dart';

void main() {
  testWidgets(
    'UpdateDialog only reminds update, recommends Quark, supports copy link',
    (tester) async {
      String? copiedText;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copiedText = (call.arguments as Map)['text'] as String?;
          } else if (call.method == 'Clipboard.getData') {
            return <String, dynamic>{'text': copiedText};
          }
          return null;
        },
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
      });

      const result = UpdateCheckResult(
        hasUpdate: true,
        currentVersion: '1.2.3',
        currentBuild: '13',
        release: UpdateRelease(
          tagName: 'v1.20.0',
          version: '1.20.0',
          title: '鲸阅 v1.20.0',
          htmlUrl: 'https://github.com/fgjfd/comic_reader/releases/tag/v1.20.0',
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => showUpdateDialog(context, result),
                  child: const Text('check'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('check'));
      await tester.pumpAndSettle();

      expect(find.text('发现新版本 v1.20.0'), findsOneWidget);
      expect(find.text('由于 GitHub 下载速度受网络影响，推荐使用夸克网盘下载更新包。'), findsOneWidget);
      expect(find.text('夸克网盘下载（推荐）'), findsOneWidget);
      expect(find.text('GitHub 下载'), findsOneWidget);
      expect(find.text('复制链接'), findsOneWidget);

      // 不再展示更新说明，也不提供应用内直接下载/安装
      expect(find.text('更新内容'), findsNothing);
      expect(find.text('立即更新'), findsNothing);

      await tester.tap(find.text('复制链接'));
      await tester.pumpAndSettle();
      expect(find.text('已复制'), findsOneWidget);
      expect(kQuarkDownloadUrl, isNotEmpty);

      final data = await Clipboard.getData(Clipboard.kTextPlain);
      expect(data?.text, kQuarkDownloadUrl);
      expect(copiedText, kQuarkDownloadUrl);
    },
  );
}
