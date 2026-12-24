import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:comic/core/utils/zip_importer.dart';
import 'package:comic/presentation/widgets/import_progress_dialog.dart';

void main() {
  testWidgets('后台运行 button closes dialog and keeps import running', (
    tester,
  ) async {
    final controller = StreamController<ImportProgress>.broadcast();
    var closedCount = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () {
                  showImportProgressDialog(
                    context,
                    controller: controller,
                    title: '正在导入文件',
                    onDialogClosed: () => closedCount++,
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('后台运行'), findsOneWidget);

    await tester.tap(find.text('后台运行'));
    await tester.pumpAndSettle();

    expect(find.text('后台运行'), findsNothing);
    expect(closedCount, 1);
    // 弹窗关闭后进度流仍可用（后台导入继续）
    expect(controller.isClosed, isFalse);
    controller.add(
      ImportProgress(stage: '导入', current: 1, total: 2, message: '后台中'),
    );
    await controller.close();
  });
}
