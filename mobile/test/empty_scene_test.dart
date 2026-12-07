import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/design/icons.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/core/design/widgets.dart';

Widget _app(Widget child) => MaterialApp(theme: buildHallyTheme(Brightness.light), home: Scaffold(body: child));

void main() {
  test('empty screens pick the drawing that fits their icon; errors keep the icon', () {
    expect(HallyScene.forIcon(HallyIcons.basket), HallyScene.basket);
    expect(HallyScene.forIcon(HallyIcons.chatCircle), HallyScene.chat);
    expect(HallyScene.forIcon(HallyIcons.pill), HallyScene.care);
    expect(HallyScene.forIcon(HallyIcons.backpack), HallyScene.book);
    expect(HallyScene.forIcon(HallyIcons.cloudSlash), isNull);
    expect(HallyScene.forIcon(HallyIcons.lock), isNull);
  });

  testWidgets('an empty shopping list shows the basket drawing', (t) async {
    await t.pumpWidget(_app(const HallyEmptyState(icon: HallyIcons.basket, title: 'Liste boş', body: '')));
    expect(find.byKey(const Key('emptyState.scene.basket')), findsOneWidget);
    expect(find.byIcon(HallyIcons.basket), findsNothing);
  });

  testWidgets('the error state keeps its icon', (t) async {
    await t.pumpWidget(_app(HallyEmptyState(icon: HallyIcons.cloudSlash, title: 'Hata', body: '', scene: null)));
    expect(find.byIcon(HallyIcons.cloudSlash), findsOneWidget);
  });
}
