import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/core/design/time_picker.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

Widget _app(void Function(TimeOfDay?) onPicked, {TimeOfDay initial = const TimeOfDay(hour: 9, minute: 2), int step = 5}) => MaterialApp(
      theme: buildHallyTheme(Brightness.light),
      locale: const Locale('tr'),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async => onPicked(await showHallyTimePicker(context: context, initialTime: initial, minuteStep: step)),
            child: const Text('open'),
          ),
        ),
      ),
    );

void main() {
  testWidgets('a quick time picks and closes with one tap', (tester) async {
    TimeOfDay? picked;
    await tester.pumpWidget(_app((t) => picked = t));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Sık kullanılanlar'), findsOneWidget);
    await tester.tap(find.byKey(const Key('timePicker.quick.1700')));
    await tester.pumpAndSettle();
    expect(picked, const TimeOfDay(hour: 17, minute: 0));
    expect(find.text('Sık kullanılanlar'), findsNothing);
  });

  testWidgets('the wheel starts at the rounded time and Tamam returns what it shows', (tester) async {
    TimeOfDay? picked;
    await tester.pumpWidget(_app((t) => picked = t));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('timePicker.done')));
    await tester.pumpAndSettle();
    expect(picked, const TimeOfDay(hour: 9, minute: 0), reason: '09:02 rounds to the 5-minute step');

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    // Two rows down on each wheel: 11:10.
    await tester.drag(find.byKey(const Key('timePicker.hours')), const Offset(0, -88));
    await tester.pumpAndSettle();
    await tester.drag(find.byKey(const Key('timePicker.minutes')), const Offset(0, -88));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('timePicker.done')));
    await tester.pumpAndSettle();
    expect(picked, const TimeOfDay(hour: 11, minute: 10));
  });

  testWidgets('a one-minute step keeps the exact minute', (tester) async {
    TimeOfDay? picked;
    await tester.pumpWidget(_app((t) => picked = t, initial: const TimeOfDay(hour: 14, minute: 7), step: 1));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('timePicker.done')));
    await tester.pumpAndSettle();
    expect(picked, const TimeOfDay(hour: 14, minute: 7));
  });
}
