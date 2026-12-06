import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/care/departure_repository.dart';
import 'package:hally/features/care/departure_screens.dart';
import 'package:hally/features/family/caregiver_screen.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/features/handoff/handoff_repository.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

class _Repo implements DepartureRepository {
  final calls = <String>[];
  List<CaregiverNote> notesList = [];

  @override
  Future<Handover> handover(String familyId, String userId) async => Handover(
        today: DateTime(2026, 11, 30),
        items: const [
          HandoverItem(kind: 'Task', id: 't1', title: 'Aşı kartını getir'),
          HandoverItem(kind: 'DutyRule', id: 'r0', weekday: 0, dutyKind: 'PickUp', time: '15:30:00'),
          HandoverItem(kind: 'DutyRule', id: 'r2', weekday: 2, dutyKind: 'PickUp', time: '15:30:00'),
        ],
        people: const [
          HandoverPerson(userId: 'u1', name: 'Güler', role: 'Owner'),
          HandoverPerson(userId: 'u2', name: 'Mehmet', role: 'Adult'),
          HandoverPerson(userId: 'u4', name: 'Fatma', role: 'Caregiver', kinship: 'PaternalGrandmother'),
        ],
      );

  @override
  Future<Handover> plan(String familyId, String userId,
      {required DateTime lastDay, required bool askHandoff, required bool askNote, required List<HandoverItem> items, required Map<String, String?> to}) async {
    calls.add('plan $userId ${lastDay.day} handoff=$askHandoff note=$askNote ${items.map((i) => '${i.id}>${to[i.id]}').join(' ')}');
    return handover(familyId, userId);
  }

  @override
  Future<void> cancel(String familyId, String userId) async => calls.add('cancel $userId');

  @override
  Future<List<FormerCaregiver>> former(String familyId) async => [];

  @override
  Future<List<CaregiverNote>> notes(String familyId, String childId) async => notesList;

  @override
  Future<CaregiverNote> saveMine(String familyId, String childId, {String? routines, String? watch, String? tips}) async {
    calls.add('note $childId $routines|$watch|$tips');
    return CaregiverNote(id: 'n1', routines: routines, updatedAt: DateTime.now(), mine: true);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _Handoff implements HandoffRepository {
  @override
  Future<HandoffDraft> draft(String familyId, String childId) async => HandoffDraft(day: DateTime.now(), summary: const HandoffSummary());

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

FamilyDetails _family({bool departing = false}) {
  final now = DateTime.now();
  return FamilyDetails(
    id: 'f1',
    name: 'Şeker',
    timeZoneId: 'Europe/Istanbul',
    members: [
      const FamilyMember(userId: 'u1', displayName: 'Güler', role: 'Owner'),
      FamilyMember(
        userId: 'u3',
        displayName: 'Ayşe',
        role: 'Caregiver',
        canSeeHealth: false,
        departing: departing,
        askHandoff: departing,
        askNote: departing,
        // The end of today: today is the last day.
        accessUntil: departing ? DateTime(now.year, now.month, now.day + 1) : null,
      ),
    ],
    children: const [ChildProfile(id: 'c1', firstName: 'Ela')],
  );
}

Widget _app(_Repo repo, Widget home, {String me = 'u1', String role = 'Owner', bool departing = false}) => ProviderScope(
      key: UniqueKey(),
      overrides: [
        departureRepositoryProvider.overrideWithValue(repo),
        handoffRepositoryProvider.overrideWithValue(_Handoff()),
        familyProvider.overrideWith((ref, id) async => _family(departing: departing)),
        meProvider.overrideWith((ref) async =>
            Me(id: me, displayName: me == 'u1' ? 'Güler' : 'Ayşe Demir', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Şeker', role: role)])),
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
  testWidgets('the handover list groups weekly school runs and sends who takes what', (tester) async {
    _phone(tester);
    final repo = _Repo();
    await tester.pumpWidget(_app(repo, HandoverScreen(familyId: 'f1', userId: 'u3', lastDay: DateTime(2026, 12, 7))));
    await tester.pumpAndSettle();

    expect(find.text('Aşı kartını getir'), findsOneWidget);
    expect(find.textContaining('Okuldan alma · Pzt, Çar 15:30'), findsOneWidget);
    expect(find.text('Fatma · Babaanne'), findsNWidgets(2));
    await tester.scrollUntilVisible(find.textContaining('2 okul nöbeti boş kalacak'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.textContaining('2 okul nöbeti boş kalacak'), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const Key('handover.t1.u1')), -200, scrollable: find.byType(Scrollable).first);

    await tester.tap(find.byKey(const Key('handover.t1.u1'))); // "Ben"
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('handover.r0.u4'))); // the grandmother takes both weekdays
    await tester.pumpAndSettle();
    expect(find.textContaining('boş kalacak'), findsNothing);

    await tester.tap(find.byKey(const Key('handover.save')));
    await tester.pumpAndSettle();
    expect(repo.calls, ['plan u3 7 handoff=true note=true t1>u1 r0>u4 r2>u4']);
  });

  testWidgets('a parent plans a caregiver departure from the caregiver page, and sees it planned', (tester) async {
    _phone(tester);
    final repo = _Repo();
    await tester.pumpWidget(_app(repo, const CaregiverScreen(familyId: 'f1', userId: 'u3')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('departure.plan')), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('Ayrılık planla'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Hemen çıkar'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('Hemen çıkar'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('departure.plan')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('departure.plan')));
    await tester.pumpAndSettle();
    expect(find.text('Ayrılık planla · Ayşe'), findsOneWidget);
    expect(find.textContaining('Birebir mesajlarınız'), findsOneWidget);

    await tester.pumpWidget(_app(repo, const CaregiverScreen(familyId: 'f1', userId: 'u3'), departing: true));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('departure.planned')), findsOneWidget);
    await tester.tap(find.byKey(const Key('departure.cancel')));
    await tester.pumpAndSettle();
    expect(repo.calls, ['cancel u3']);
  });

  testWidgets('on the last day the caregiver gets a farewell card and leaves a note', (tester) async {
    _phone(tester);
    final repo = _Repo();
    await tester.pumpWidget(_app(repo, const Scaffold(body: FarewellCard(familyId: 'f1')), me: 'u3', role: 'Caregiver', departing: true));
    await tester.pumpAndSettle();
    expect(find.text('Bugün son günün, Ayşe 💐'), findsOneWidget);
    expect(find.byKey(const Key('farewell.handoff')), findsOneWidget);
    expect(find.byKey(const Key('farewell.note')), findsOneWidget);

    await tester.pumpWidget(_app(repo, const CaregiverNotesScreen(childId: 'c1'), me: 'u3', role: 'Caregiver', departing: true));
    await tester.pumpAndSettle();
    expect(find.text('Bilmeniz gerekenler · Ela'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('notes.routines')), 'Uykudan önce kitap.');
    await tester.tap(find.byKey(const Key('notes.save')));
    await tester.pumpAndSettle();
    expect(repo.calls, ['note c1 Uykudan önce kitap.||']);
  });

  testWidgets('parents read notes; the farewell card stays hidden before the last day', (tester) async {
    _phone(tester);
    final repo = _Repo()..notesList = [CaregiverNote(id: 'n1', byName: 'Ayşe', routines: 'Uykudan önce kitap.', updatedAt: DateTime(2026, 12, 7))];
    await tester.pumpWidget(_app(repo, const CaregiverNotesScreen(childId: 'c1')));
    await tester.pumpAndSettle();
    expect(find.text('Uykudan önce kitap.'), findsOneWidget);
    expect(find.byKey(const Key('notes.save')), findsNothing);

    await tester.pumpWidget(_app(repo, const Scaffold(body: FarewellCard(familyId: 'f1')), me: 'u3', role: 'Caregiver'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('farewell.card')), findsNothing);
  });
}
