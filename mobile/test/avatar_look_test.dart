import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/design/faces.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/core/design/widgets.dart';

void main() {
  test('looks parse only known drawings and backgrounds', () {
    expect(HallyLooks.face('womanBob:sage'), isNotNull);
    expect(HallyLooks.face('girl:peach')!.background, HallyLooks.of('girl', 'peach').background);
    expect(HallyLooks.face(null), isNull);
    expect(HallyLooks.face('dragon:sage'), isNull);
    expect(HallyLooks.face('girl:red'), isNull);
    expect(HallyLooks.face('girl'), isNull);
  });

  testWidgets('a name-only avatar draws the look the family chose, else the initial', (tester) async {
    addTearDown(() => HallyLooks.byName.value = const {});
    await tester.pumpWidget(MaterialApp(
      theme: buildHallyTheme(Brightness.light),
      home: const Row(children: [HallyAvatar(name: 'Ayşe'), HallyAvatar(name: 'Mert')]),
    ));
    expect(find.byKey(const Key('avatar.drawn')), findsNothing);
    expect(find.text('A'), findsOneWidget);

    HallyLooks.byName.value = {'Ayşe': 'woman:powder'};
    await tester.pump();
    expect(find.byKey(const Key('avatar.drawn')), findsOneWidget);
    expect(find.text('A'), findsNothing);
    expect(find.text('M'), findsOneWidget);
  });
}
