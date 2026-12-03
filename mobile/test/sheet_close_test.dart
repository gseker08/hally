import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/design/sheet_close.dart';

void main() {
  testWidgets('a form sheet closes from its X without saving', (tester) async {
    bool? result = true;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => result = await showModalBottomSheet<bool>(
            context: context,
            builder: (c) => withSheetClose(c, const SizedBox(height: 200, child: Text('form'))),
          ),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('form'), findsOneWidget);
    await tester.tap(find.byKey(const Key('sheet.close')));
    await tester.pumpAndSettle();
    expect(find.text('form'), findsNothing);
    expect(result, isNull);
  });
}
