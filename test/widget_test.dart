import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yapsafe_app/main.dart';

void main() {
  testWidgets('app builds the identity setup screen', (tester) async {
    await tester.pumpWidget(const YapSafeApp());
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(MaterialApp), findsOneWidget);
  });
}
