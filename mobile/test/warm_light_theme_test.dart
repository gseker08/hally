import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/design/glow.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/core/design/tokens.dart';

void main() {
  test('morning light until 17:00, evening light after and before 05:00', () {
    expect(HallyGlow.isEvening(DateTime(2026, 12, 15, 5)), isFalse);
    expect(HallyGlow.isEvening(DateTime(2026, 12, 15, 16, 59)), isFalse);
    expect(HallyGlow.isEvening(DateTime(2026, 12, 15, 17)), isTrue);
    expect(HallyGlow.isEvening(DateTime(2026, 12, 15, 4, 59)), isTrue);
  });

  testWidgets('the top glow follows the clock', (tester) async {
    Future<void> at(DateTime now) => tester.pumpWidget(MaterialApp(
        theme: buildHallyTheme(Brightness.light), home: Scaffold(body: HallyTopGlow(now: now))));
    await at(DateTime(2026, 12, 15, 9));
    expect(find.byKey(const Key('glow.morning')), findsOneWidget);
    await at(DateTime(2026, 12, 15, 20));
    expect(find.byKey(const Key('glow.evening')), findsOneWidget);
  });

  test('light theme: white canvas, pill main buttons; dark keeps its own canvas', () {
    final light = buildHallyTheme(Brightness.light);
    expect(light.scaffoldBackgroundColor, Colors.white);
    expect(light.filledButtonTheme.style!.shape!.resolve({}), isA<StadiumBorder>());
    expect(buildHallyTheme(Brightness.dark).scaffoldBackgroundColor, HallyColors.canvasDark);
  });
}
