import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yapsafe_app/main.dart';

void main() {
  testWidgets('app boots and renders a MaterialApp', (tester) async {
    await tester.pumpWidget(const YapSafeApp());
    // advance past the brief brand reveal in the splash boot sequence
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.byType(MaterialApp), findsOneWidget);
  });
}
