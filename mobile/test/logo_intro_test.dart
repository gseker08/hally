import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/features/onboarding/logo_intro.dart';
import 'package:hally/core/design/tokens.dart';

void main() {
  Widget harness({required VoidCallback onFinished, bool reduceMotion = false}) {
    return MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduceMotion),
        child: LogoIntro(onFinished: onFinished),
      ),
    );
  }

  testWidgets('opens the welcome screen after the logo animation', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: StatefulBuilder(builder: (context, setState) {
        var finished = false;
        return finished
            ? const Scaffold(body: Text('Welcome'))
            : LogoIntro(onFinished: () => setState(() => finished = true));
      }),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 3500));
    expect(find.text('Welcome'), findsOneWidget);
  });

  testWidgets('tapping the intro skips the animation', (tester) async {
    var finished = false;
    await tester.pumpWidget(harness(onFinished: () => finished = true));
    await tester.pump();
    await tester.tap(find.byKey(const Key('intro.skip')));
    await tester.pump();
    expect(finished, isTrue);
  });

  testWidgets('reduced motion skips the family transformation', (tester) async {
    var finished = false;
    await tester.pumpWidget(harness(onFinished: () => finished = true, reduceMotion: true));
    await tester.pump();
    expect(find.byKey(const Key('intro.transformation')), findsNothing);
    await tester.pump(HallyMotion.medium);
    expect(finished, isTrue);
  });
}
