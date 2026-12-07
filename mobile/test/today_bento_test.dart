import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/features/home/today_bento.dart';
import 'package:hally/features/planning/planning_repository.dart';
import 'package:hally/features/setup/focus.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

const _familyCg = FamilyDetails(
  id: 'f1',
  name: 'Yılmaz',
  timeZoneId: 'Europe/Istanbul',
  members: [
    FamilyMember(userId: 'u1', displayName: 'Ayşe Yılmaz', role: 'Owner'),
    FamilyMember(userId: 'u3', displayName: 'Zeynep', role: 'Caregiver'),
  ],
  children: [ChildProfile(id: 'c1', firstName: 'Ela', birthYear: 2017, color: 'mint')],
);

const _family = FamilyDetails(
  id: 'f1',
  name: 'Yılmaz',
  timeZoneId: 'Europe/Istanbul',
  members: [
    FamilyMember(userId: 'u1', displayName: 'Ayşe', role: 'Owner'),
    FamilyMember(userId: 'u2', displayName: 'Mehmet', role: 'Parent'),
  ],
  children: [ChildProfile(id: 'c1', firstName: 'Ela', birthYear: 2017, color: 'mint')],
);

Widget _app(Widget child, {FocusSettings focus = const FocusSettings(areas: [], setupDone: true), FamilyDetails family = _family}) => ProviderScope(
      overrides: [
        familyProvider.overrideWith((ref, id) async => family),
        focusProvider.overrideWith((ref, id) async => focus),
        shoppingOpenCountProvider.overrideWith((ref, id) async => 6),
      ],
      child: MaterialApp(
        theme: buildHallyTheme(Brightness.light),
        locale: const Locale('tr'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: SingleChildScrollView(child: child)),
      ),
    );

const _open = TaskItem(id: 't1', title: 'Faturayı öde', allDay: true, state: 'Open');
const _done = TaskItem(id: 'd1', title: 'Kahvaltı', allDay: true, state: 'Done');

void main() {
  testWidgets('greeting card says how far the day has come', (t) async {
    await t.pumpWidget(_app(const TodayGreetingCard(
        greeting: 'Günaydın, Ayşe',
        data: TodayData(overdue: [], dueToday: [_open, _open], events: [], waiting: [], doneToday: [_done]))));
    expect(find.text('Bugün 3 işten 1 tanesi bitti.'), findsOneWidget);

    await t.pumpWidget(_app(const TodayGreetingCard(
        greeting: 'Günaydın, Ayşe', data: TodayData(overdue: [], dueToday: [], events: [], waiting: [], doneToday: [_done]))));
    expect(find.text('Bugünkü işlerin hepsi bitti.'), findsOneWidget);

    await t.pumpWidget(_app(const TodayGreetingCard(greeting: 'Günaydın, Ayşe', data: TodayData(overdue: [], dueToday: [], events: [], waiting: []))));
    expect(find.text('Bugün sakin bir gün.'), findsOneWidget);
  });

  testWidgets('bento: family rings, what is late, and the shopping list', (t) async {
    await t.pumpWidget(_app(const TodayBento(
        familyId: 'f1', data: TodayData(overdue: [TaskItem(id: 'o1', title: 'Veli izin formu', allDay: true, state: 'Open')], dueToday: [], events: [], waiting: []))));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('today.bento.family')), findsOneWidget);
    expect(find.byKey(const Key('today.family.child.c1')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('today.bento.overdue')), matching: find.text('Veli izin formu')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('today.bento.shopping')), matching: find.text('6 ürün')), findsOneWidget);
  });

  testWidgets('bento without shopping in the chosen areas shows today\'s events instead', (t) async {
    await t.pumpWidget(_app(
      const TodayBento(familyId: 'f1', data: TodayData(overdue: [], dueToday: [_open], events: [], waiting: [])),
      focus: const FocusSettings(areas: [FocusArea.school], setupDone: true),
    ));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('today.bento.shopping')), findsNothing);
    expect(find.byKey(const Key('today.bento.events')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('today.bento.due')), matching: find.text('1 görev')), findsOneWidget);
  });

  testWidgets('caregiver bento: a tile per child, end the day and a call to each parent', (t) async {
    await t.pumpWidget(_app(
      const CaregiverBento(
          familyId: 'f1',
          data: TodayData(
              overdue: [],
              dueToday: [TaskItem(id: 't1', title: 'Şurup', allDay: true, state: 'Open', childIds: ['c1'])],
              events: [],
              waiting: [],
              doneToday: [TaskItem(id: 'd1', title: 'Öğle', allDay: true, state: 'Done', childIds: ['c1'])])),
      family: _familyCg,
    ));
    await t.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const Key('today.bento.child.c1')), matching: find.text('1/2 bitti')), findsOneWidget);
    expect(find.byKey(const Key('today.bento.handoff')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('today.bento.call.u1')), matching: find.text('Ayşe')), findsOneWidget);
    // Only parents get a call tile, not other caregivers.
    expect(find.byKey(const Key('today.bento.call.u3')), findsNothing);
  });
}
