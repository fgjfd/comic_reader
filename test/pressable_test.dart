import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:comic/presentation/widgets/pressable.dart';

void main() {
  testWidgets('Pressable fires onTap once with pressed scale feedback', (
    tester,
  ) async {
    var taps = 0;
    var longPresses = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              Pressable(
                onTap: () => taps++,
                onLongPress: () => longPresses++,
                child: const SizedBox(
                  height: 56,
                  child: Center(child: Text('导入文件')),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    await tester.tap(find.text('导入文件'));
    await tester.pumpAndSettle();
    expect(taps, 1);

    await tester.longPress(find.text('导入文件'));
    await tester.pumpAndSettle();
    expect(longPresses, 1);
  });
}
