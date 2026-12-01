import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/features/notifications/push.dart';
import 'package:hally/features/prep/prep.dart';
import 'package:hally/features/prep/prep_screens.dart';
import 'package:hally/features/school/school.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

const _me = Me(id: 'u1', displayName: 'Güler', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Şeker')]);

class _FakePrep implements PrepRepository {
  final calls = <String>[];
  late List<PrepList> data = [
    PrepList(
      id: 'l1',
      title: 'Yüzme çantası',
      emoji: '🏊',
      day: prepTomorrow(),
      eventId: 'e1',
      eventTitle: 'Yüzme dersi',
      childIds: const ['c1'],
      dropOff: 'Güler',
      items: const [
        PrepItem(id: 'i1', text: 'Mayo', done: true, doneBy: 'Ela', doneByChild: true),
        PrepItem(id: 'i2', text: 'Havlu', done: true, doneBy: 'Mehmet'),
        PrepItem(id: 'i3', text: 'Terlik'),
      ],
    ),
    PrepList(
        id: 'l2',
        title: 'Doğum günü partisi',
        emoji: '🎈',
        day: prepTomorrow(),
        childIds: const ['c2'],
        items: const [PrepItem(id: 'j1', text: 'Hediye')]),
  ];

  @override
  Future<List<PrepList>> lists(String familyId, DateTime from, {DateTime? to}) async => data;

  @override
  Future<PrepList> check(String familyId, String listId, String itemId, bool done) async {
    calls.add('check $listId $itemId $done');
    return data.first;
  }

  final saved = [
    const PrepTemplate(id: 't1', title: 'Yüzme çantası', emoji: '🏊', items: ['Mayo', 'Havlu'], keyword: 'yüzme'),
    const PrepTemplate(id: 't2', title: 'Hastane çantası', emoji: '🏥', items: ['Pijama']),
  ];

  @override
  Future<List<PrepTemplate>> templates(String familyId) async => [...saved];

  @override
  Future<void> deleteTemplate(String familyId, String id) async {
    calls.add('delete $id');
    saved.removeWhere((t) => t.id == id);
  }

  @override
  Future<PrepTemplate> attach(String familyId, String templateId, String eventId, {bool attach = true}) async {
    calls.add('attach $templateId $eventId');
    return (await templates(familyId)).first;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSchool implements SchoolRepository {
  @override
  Future<SchoolState> get(String familyId) async => SchoolState(today: DateTime.now());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _app(_FakePrep repo, Widget home) => ProviderScope(
      overrides: [
        meProvider.overrideWith((ref) async => _me),
        prepRepositoryProvider.overrideWithValue(repo),
        schoolRepositoryProvider.overrideWithValue(_FakeSchool()),
        familyProvider.overrideWith((ref, id) async => const FamilyDetails(
            id: 'f1',
            name: 'Şeker',
            timeZoneId: 'Europe/Istanbul',
            members: [],
            children: [ChildProfile(id: 'c1', firstName: 'Ela'), ChildProfile(id: 'c2', firstName: 'Can')])),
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
  test('packing-list pushes open the tomorrow screen', () {
    expect(pushRoute({'kind': 'PrepListsEvening'}), '/prep/tomorrow');
    expect(pushRoute({'kind': 'PrepListDone', 'targetId': 'l1'}), '/prep/tomorrow');
  });

  testWidgets('tomorrow shows each list with who ticked what, filtered by child', (tester) async {
    _phone(tester);
    final repo = _FakePrep();
    await tester.pumpWidget(_app(repo, const PrepTomorrowScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Yüzme çantası · Ela'), findsOneWidget);
    expect(find.text('2/3'), findsOneWidget);
    expect(find.text('Ela'), findsWidgets);
    expect(find.text('Mehmet'), findsOneWidget);
    expect(find.text('Doğum günü partisi · Can'), findsOneWidget);

    await tester.tap(find.byKey(const Key('prep.item.i3')));
    await tester.pumpAndSettle();
    expect(repo.calls, ['check l1 i3 true']);

    await tester.tap(find.byKey(const Key('prep.filter.c1')));
    await tester.pumpAndSettle();
    expect(find.text('Doğum günü partisi · Can'), findsNothing);
  });

  testWidgets('a template the family does not use is deleted from the list, by swipe or menu', (tester) async {
    _phone(tester);
    final repo = _FakePrep();
    await tester.pumpWidget(_app(repo, const PrepScreen()));
    await tester.pumpAndSettle();
    expect(find.textContaining('sola kaydırarak'), findsOneWidget);

    await tester.drag(find.byKey(const Key('prep.template.t2')), const Offset(-600, 0));
    await tester.pumpAndSettle();
    expect(find.text('"Hastane çantası" silinsin mi?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('prep.deleteConfirm')));
    await tester.pumpAndSettle();
    expect(repo.calls, ['delete t2']);
    expect(find.text('Hastane çantası'), findsNothing);
    expect(find.text('Şablon silindi'), findsOneWidget);

    await tester.tap(find.byKey(const Key('prep.templateMenu.t1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('prep.templateDelete')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('prep.deleteConfirm')));
    await tester.pumpAndSettle();
    expect(repo.calls, ['delete t2', 'delete t1']);
    expect(find.byKey(const Key('prep.template.t1')), findsNothing);
  });

  testWidgets('Today sums up tomorrow\'s lists', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(_FakePrep(), const Scaffold(body: PrepTodayCard(familyId: 'f1'))));
    await tester.pumpAndSettle();
    expect(find.text('Yarın için hazırla'), findsOneWidget);
    expect(find.text('🏊 Yüzme çantası · Ela · 1 eksik'), findsOneWidget);
  });

  testWidgets('the child sees big boxes and who drives', (tester) async {
    _phone(tester);
    final list = (await _FakePrep().lists('f1', prepTomorrow())).first;
    await tester.pumpWidget(_app(_FakePrep(), Scaffold(body: SingleChildScrollView(child: KidPrepCards(lists: [list])))));
    await tester.pumpAndSettle();
    expect(find.text('Yarın için çantam'), findsOneWidget);
    expect(find.text('Götüren: Güler'), findsOneWidget);
    expect(find.text('2/3 çantada'), findsOneWidget);
  });
}
