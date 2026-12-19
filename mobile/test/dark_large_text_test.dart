import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/core/design/tokens.dart';
import 'package:hally/core/design/widgets.dart';

double _contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return ((x > y ? x : y) + 0.05) / ((x > y ? y : x) + 0.05);
}

void main() {
  testWidgets('segment labels stay on one line with large text on a small phone', (tester) async {
    tester.view.physicalSize = const Size(640, 1136);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(MaterialApp(
      theme: buildHallyTheme(Brightness.dark),
      home: Scaffold(
        body: SegmentedButton<int>(
          segments: const [
            ButtonSegment(value: 0, label: HallySegmentLabel('Dönüşümlü')),
            ButtonSegment(value: 1, label: HallySegmentLabel('Gün gün')),
            ButtonSegment(value: 2, label: HallySegmentLabel('Kapalı')),
          ],
          selected: const {0},
          onSelectionChanged: (_) {},
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
    final button = tester.getRect(find.byType(SegmentedButton<int>));
    for (final t in ['Dönüşümlü', 'Gün gün', 'Kapalı']) {
      final r = tester.getRect(find.text(t));
      expect(button.contains(r.topLeft) && button.contains(r.bottomRight), isTrue, reason: t);
    }
  });

  test('warning and hint colours are readable on dark cards', () {
    for (final c in [HallyColors.error, HallyColors.apricot, HallyColors.mintDeep, HallyColors.sage]) {
      expect(_contrast(HallyColors.accent(c, Brightness.dark), HallyColors.surfaceDark), greaterThan(4.5));
    }
  });
}
