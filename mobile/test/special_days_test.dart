import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/features/notifications/push.dart';
import 'package:hally/features/special_days/special_days.dart';
import 'package:hally/features/special_days/special_days_screen.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

const _me = Me(id: 'u1', displayName: 'Ayşe', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Yılmaz')]);
const _ela = ChildProfile(id: 'c1', firstName: 'Ela', color: 'sky', birthYear: 2019);
const _can = ChildProfile(id: 'c2', firstName: 'Can', color: 'mint', birthYear: 2016);

DateTime get _today => DateUtils.dateOnly(DateTime.now());

class _FakeDays implements SpecialDaysRepository {
  final calls = <String>[];
  late List<SpecialDay> days = [
    SpecialDay(
        id: 'd1', kind: SpecialDayKind.birthday, name: 'Ela', childId: 'c1', month: 1, day: 1, year: 2019,
        nextDate: _today.add(const Duration(days: 3)), daysLeft: 3, turning: 7),
    SpecialDay(
        id: 'd2', kind: SpecialDayKind.anniversary, name: 'Evlilik yıl dönümü', title: 'Evlilik yıl dönümü', month: 1, day: 10, year: 2017,
        nextDate: _today.add(const Duration(days: 41)), daysLeft: 41, turning: 9, parentsOnly: true),
  ];

  @override
  Future<List<SpecialDay>> list(String familyId) async => days;

  @override
  Future<SpecialDay> create(String familyId, SpecialDayDraft draft) async {
    calls.add('create ${draft.kind.wire} ${draft.childId} ${draft.title} ${draft.parentsOnly} ${draft.remindWeekBefore}');
    return days.first;
  }

  @override
  Future<SpecialDay> update(String familyId, String id, SpecialDayDraft draft) async {
    calls.add('update $id');
    return days.first;
  }

  @override
  Future<void> delete(String familyId, String id) async => calls.add('delete $id');
}

Widget _app(_FakeDays repo, Widget home) => ProviderScope(
      overrides: [
        meProvider.overrideWith((ref) async => _me),
        specialDaysRepositoryProvider.overrideWithValue(repo),
        familyProvider.overrideWith((ref, id) async => const FamilyDetails(id: 'f1', name: 'Yılmaz', timeZoneId: 'Europe/Istanbul', members: [], children: [_ela, _can])),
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
        home: home,
      ),
    );

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

void main() {
  test('special day pushes open the list', () {
    expect(pushRoute({'kind': 'SpecialDay', 'targetId': 'd1'}), '/special-days');
  });

  testWidgets('the list counts down, marks a surprise and nudges for a missing birthday', (tester) async {
    _phone(tester);
    final repo = _FakeDays();
    await tester.pumpWidget(_app(repo, const SpecialDaysScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Doğum günü · Ela 🎂'), findsOneWidget);
    expect(find.textContaining('7 yaşına giriyor'), findsOneWidget);
    expect(find.text('41'), findsOneWidget);
    expect(find.textContaining('9. yıl'), findsOneWidget);
    expect(find.text('Sadece ebeveynler'), findsOneWidget);
    expect(find.text('Doğum günü eksik: Can. Eklersen yaş kendiliğinden yazılır.'), findsOneWidget);
  });

  testWidgets('a day for someone else needs a name and a date before it saves', (tester) async {
    _phone(tester);
    final repo = _FakeDays();
    await tester.pumpWidget(_app(repo, const SpecialDaysScreen()));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('specialDays.add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('specialDay.someoneElse')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('specialDay.title')), 'Anneanne');
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(find.byKey(const Key('specialDay.save'))).onPressed, isNull, reason: 'no date yet');

    await tester.tap(find.byKey(const Key('specialDay.date')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tamam').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('specialDay.remind.week')));
    await tester.ensureVisible(find.byKey(const Key('specialDay.parentsOnly')));
    await tester.tap(find.byKey(const Key('specialDay.parentsOnly')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('specialDay.save')));
    await tester.tap(find.byKey(const Key('specialDay.save')));
    await tester.pumpAndSettle();

    expect(repo.calls, ['create Birthday null Anneanne true false']);
  });

  testWidgets('Today shows the nearest day within a week', (tester) async {
    _phone(tester);
    final repo = _FakeDays();
    await tester.pumpWidget(_app(repo, const Scaffold(body: SpecialDayTodayCard(familyId: 'f1'))));
    await tester.pumpAndSettle();
    expect(find.text('Doğum günü · Ela 🎂'), findsOneWidget);
    expect(find.textContaining('3 gün kaldı'), findsOneWidget);

  });

  testWidgets('Today stays quiet when the nearest day is more than a week away', (tester) async {
    _phone(tester);
    final repo = _FakeDays();
    repo.days = [repo.days.last];
    await tester.pumpWidget(_app(repo, const Scaffold(body: SpecialDayTodayCard(familyId: 'f1'))));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('today.specialDay')), findsNothing, reason: '41 days is too far for Today');
  });
}
