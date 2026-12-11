import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_data.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const sizes = [
    Size(800, 600),
    Size(1024, 768),
    Size(1280, 800),
    Size(1440, 900),
    Size(1920, 1080),
  ];

  // Unselected icons for the three remaining sections.
  const navIcons = [
    Icons.science_outlined,
    Icons.settings_outlined,
  ];

  for (final size in sizes) {
    testWidgets(
        'three-section UI has no overflow at ${size.width.toInt()}x${size.height.toInt()}',
        (tester) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final c = await populatedController();
      await tester.pumpWidget(shell(c));
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'Chat overflow at $size');

      // Secure Chat content is present.
      expect(find.text('hello bob'), findsOneWidget);

      for (final icon in navIcons) {
        final f = find.byIcon(icon);
        expect(f, findsWidgets, reason: 'missing nav $icon at $size');
        await tester.tap(f.first, warnIfMissed: false);
        await tester.pump();
        await tester.pump();
        expect(tester.takeException(), isNull,
            reason: 'section $icon overflow at $size');
      }

      // Close any timers before teardown.
      await tester.pumpWidget(const SizedBox());
      await c.disconnect();
    });
  }
}
