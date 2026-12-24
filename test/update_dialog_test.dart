import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:comic/core/constants/app_links.dart';
import 'package:comic/core/services/update_service.dart';
import 'package:comic/presentation/widgets/update_dialog.dart';

void main() {
  testWidgets('UpdateDialog shows Quark recommendation and GitHub link only', (
    tester,
  ) async {
    const result = UpdateCheckResult(
      hasUpdate: true,
      currentVersion: '1.2.2',
      currentBuild: '12',
      release: UpdateRelease(
        tagName: 'v1.2.3',
        version: '1.2.3',
        title: '鲸阅 v1.2.3',
        notes: '更新说明内容',
        htmlUrl: 'https://github.com/fgjfd/comic_reader/releases/tag/v1.2.3',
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

    expect(find.text('发现新版本 v1.2.3'), findsOneWidget);
    expect(find.text('更新说明内容'), findsOneWidget);
    expect(find.text('由于 GitHub 下载速度受网络影响，推荐使用夸克网盘下载更新包。'), findsOneWidget);
    expect(find.text('夸克网盘下载（推荐）'), findsOneWidget);
    expect(find.text('GitHub 下载'), findsOneWidget);
    // 不再提供应用内直接下载/安装
    expect(find.text('立即更新'), findsNothing);
    expect(find.textContaining('正在下载'), findsNothing);
    expect(find.textContaining('系统安装'), findsNothing);
    expect(kQuarkDownloadUrl, isNotEmpty);
  });
}
