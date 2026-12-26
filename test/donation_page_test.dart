import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:comic/presentation/pages/donation_page.dart';

void main() {
  testWidgets('DonationPage shows appreciation QR image and hints', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: DonationPage()));
    await tester.pump();
    expect(find.text('赞赏'), findsOneWidget);
    expect(find.text('感谢你的支持'), findsOneWidget);
    expect(find.text('请使用微信扫一扫识别赞赏码'), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);
  });
}
