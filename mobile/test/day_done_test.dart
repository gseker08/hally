import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/home/day_done.dart';
import 'package:hally/features/planning/planning_repository.dart';
import 'package:hally/features/streak/streak.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

const _t = TaskItem(id: 't1', title: 'Ekmek al', allDay: true, state: 'Open');
const _open = TodayData(overdue: [], dueToday: [_t], events: [], waiting: []);
const _done = TodayData(overdue: [], dueToday: [], events: [], waiting: [], doneToday: [_t, _t, _t]);
const _emptyNoDone = TodayData(overdue: [], dueToday: [], events: [], waiting: []);

Future<BuildContext> _host(WidgetTester tester) async {
  late BuildContext ctx;
  await tester.pumpWidget(ProviderScope(
    overrides: [
      streakProvider.overrideWith((ref, id) async => const FamilyStreak(days: 4, todayDone: true, restUsedThisWeek: false)),
    ],
    child: MaterialApp(
      theme: buildHallyTheme(Brightness.light),
      locale: const Locale('tr'),
      localizationsDelegates: const [AppLocalizations.delegate, GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      })),
    ),
  ));
  return ctx;
}

void main() {
  setUp(DayDone.reset);

  testWidgets('finishing the last open task shows the day in numbers once', (tester) async {
    final ctx = await _host(tester);
    final now = DateTime(2026, 12, 15, 18);
    DayDone.onTodayChanged(ctx, 'f1', const AsyncData(_open), const AsyncData(_done), now: now);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('dayDone.sheet')), findsOneWidget);
    expect(find.text('Hepsi bitti, harika gün!'), findsOneWidget);
    expect(find.text('Bugün ailece 3 işi hallettiniz.'), findsOneWidget);
    expect(find.byKey(const Key('dayDone.streak')), findsOneWidget);

    await tester.tap(find.byKey(const Key('dayDone.close')));
    await tester.pumpAndSettle();
    // A task reopened and done again the same day: no second sheet.
    DayDone.onTodayChanged(ctx, 'f1', const AsyncData(_open), const AsyncData(_done), now: now);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('dayDone.sheet')), findsNothing);
  });

  testWidgets('an empty Today that opens empty, or empty without anything done, stays quiet', (tester) async {
    final ctx = await _host(tester);
    DayDone.onTodayChanged(ctx, 'f1', null, const AsyncData(_done));
    DayDone.onTodayChanged(ctx, 'f1', const AsyncData(_done), const AsyncData(_done));
    DayDone.onTodayChanged(ctx, 'f1', const AsyncData(_open), const AsyncData(_emptyNoDone));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('dayDone.sheet')), findsNothing);
  });
}
