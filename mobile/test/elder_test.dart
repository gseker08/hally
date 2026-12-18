import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/elder/elder.dart';
import 'package:hally/features/elder/elder_screens.dart';
import 'package:hally/features/family/children.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/features/kids/kids_screen.dart';
import 'package:hally/features/medications/medications_repository.dart';
import 'package:hally/features/messages/chat_realtime.dart';
import 'package:hally/features/messages/messages_repository.dart';
import 'package:hally/features/notifications/notifications_repository.dart';
import 'package:hally/features/planning/planning_repository.dart';
import 'package:hally/features/setup/focus.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

const _me = Me(id: 'u1', displayName: 'Güler', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Yılmaz')]);
const _ela = ChildProfile(id: 'c1', firstName: 'Ela', birthYear: 2018, color: 'mint');
const _ayten = ChildProfile(id: 'e1', firstName: 'Ayten', birthYear: 1948, color: 'sky', kind: 'Elder', relation: 'Mother');
const _family = FamilyDetails(
    id: 'f1', name: 'Yılmaz', timeZoneId: 'Europe/Istanbul', members: [], children: [_ayten, _ela], caresForChildren: true, caresForElders: true);

final _meds = [
  Medication(id: 'm1', childId: 'e1', name: 'Beloc', dose: '50 mg', minIntervalMinutes: 720, dosesLast24h: 1, lastDose: Dose(id: 'd1', givenAt: DateTime(2026, 12, 2, 8, 5))),
  const Medication(id: 'm2', childId: 'c1', name: 'Ateş şurubu', minIntervalMinutes: 360),
];

final _today = TodayData(
  overdue: const [],
  dueToday: const [
    TaskItem(id: 't1', title: 'Annemin reçetesini al', allDay: true, state: 'Open', childIds: ['e1']),
    TaskItem(id: 't2', title: 'Ela okul formu', allDay: true, state: 'Open', childIds: ['c1']),
    TaskItem(id: 't3', title: 'Ekmek al', allDay: true, state: 'Open'),
  ],
  events: const [],
  waiting: const [],
);

List<Override> _overrides(MemoryCareProfileStore store, {FamilyDetails family = _family}) => [
      meProvider.overrideWith((ref) async => _me),
      familyProvider.overrideWith((ref, id) async => family),
      careProfileStoreProvider.overrideWithValue(store),
      medicationsProvider.overrideWith((ref, id) async => _meds),
      todayProvider.overrideWith((ref, id) async => _today),
      focusProvider.overrideWith((ref, id) async => const FocusSettings(areas: [FocusArea.elderDaily, FocusArea.school], setupDone: true)),
      chatRealtimeProvider.overrideWithValue(NoChatRealtime()),
      chatListProvider.overrideWith((ref, id) async => const ChatList(chats: [], totalUnread: 0)),
      inboxProvider.overrideWith((ref) async => const Inbox(unread: 0, items: [])),
    ];

Widget _app(ProviderContainer c, Widget home) => UncontrolledProviderScope(
      container: c,
      child: MaterialApp.router(
        theme: buildHallyTheme(Brightness.light),
        locale: const Locale('tr'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: GoRouter(routes: [
          GoRoute(path: '/', builder: (_, __) => home),
          GoRoute(path: '/medications', builder: (_, __) => const Scaffold(body: Text('MEDS'))),
        ]),
      ),
    );

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

void main() {
  test('a relative is named by relation, children only list children', () {
    expect(_family.children.map((c) => c.id), ['c1']);
    expect(_family.elders.map((c) => c.id), ['e1']);
    expect(_family.people.length, 2);
    expect(showsCareSwitcher(_family), isTrue);
    expect(showsCareSwitcher(const FamilyDetails(id: 'f', name: 'Y', timeZoneId: 'Europe/Istanbul', members: [], children: [_ayten])), isFalse);
  });

  test('the choice is remembered unless turned off', () async {
    final store = MemoryCareProfileStore();
    final c = ProviderContainer(overrides: _overrides(store));
    addTearDown(c.dispose);
    await c.read(familyProvider('f1').future);
    expect(c.read(activeElderProvider('f1')), isNull, reason: 'a family with children opens on the children');

    c.read(careProfileProvider.notifier).select('e1');
    expect(c.read(activeElderProvider('f1'))?.firstName, 'Ayten');
    expect(store.elderId, 'e1', reason: 'remembered by default');
    c.read(careProfileProvider.notifier).setRemember(false);
    expect(store.elderId, isNull);
  });

  testWidgets('Today in the children\'s profile leaves out what only concerns a relative; Annem\'s shows hers', (tester) async {
    _phone(tester);
    final c = ProviderContainer(overrides: _overrides(MemoryCareProfileStore()));
    addTearDown(c.dispose);
    final shownIds = <String>[];
    await tester.pumpWidget(_app(
        c,
        Consumer(builder: (context, ref, _) {
          shownIds
            ..clear()
            ..addAll(filterForProfile(ref, 'f1', _today.dueToday, (t) => t.childIds).map((t) => t.id));
          return const Scaffold(body: SizedBox());
        })));
    await tester.pumpAndSettle();
    expect(shownIds, ['t2', 't3']);
    c.read(careProfileProvider.notifier).select('e1');
    await tester.pumpAndSettle();
    expect(shownIds, ['t1', 't3']);
    // A relative picked on the medicines screen is not a child filter on Today.
    c.read(careProfileProvider.notifier).select(null);
    c.read(childFilterProvider.notifier).state = 'e1';
    await tester.pumpAndSettle();
    expect(shownIds, ['t2', 't3']);
  });

  testWidgets('the switcher sheet moves between the children and Annem; the second tab follows', (tester) async {
    _phone(tester);
    final store = MemoryCareProfileStore();
    final c = ProviderContainer(overrides: _overrides(store));
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, const Scaffold(body: SafeArea(child: Column(children: [CareProfilePill(familyId: 'f1'), Expanded(child: KidsScreen())])))));
    await tester.pumpAndSettle();
    expect(find.text('Çocuklar'), findsWidgets);
    expect(find.byKey(const Key('elderProfile')), findsNothing);

    await tester.tap(find.byKey(const Key('careProfile.pill')));
    await tester.pumpAndSettle();
    expect(find.text('Kimin gününe bakıyorsun?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('careProfile.elder.e1')));
    await tester.pumpAndSettle();

    expect(store.elderId, 'e1');
    expect(find.byKey(const Key('elderProfile')), findsOneWidget);
    expect(find.text('Annem'), findsWidgets);
    expect(find.text('Annem · ${DateTime.now().year - 1948} yaş'), findsOneWidget);
    expect(find.text('Beloc · 50 mg'), findsOneWidget);
    expect(find.text('Ateş şurubu'), findsNothing, reason: 'Ela\'s medicine stays on her page');
  });

  testWidgets('Annem\'s Today: her shortcuts, medicines and tasks plus whole-family ones', (tester) async {
    _phone(tester);
    final c = ProviderContainer(overrides: _overrides(MemoryCareProfileStore('e1')));
    addTearDown(c.dispose);
    await c.read(familyProvider('f1').future);
    await tester.pumpWidget(_app(c, const ElderTodayScreen(familyId: 'f1', elder: _ayten)));
    await tester.pumpAndSettle();

    expect(find.text('Annem bugün'), findsOneWidget);
    expect(find.byKey(const Key('focus.shortcut.elderProfile')), findsOneWidget);
    expect(find.byKey(const Key('focus.shortcut.study')), findsNothing, reason: 'school is a child area');
    expect(find.text('Beloc · 50 mg'), findsOneWidget);
    expect(find.text('Annemin reçetesini al'), findsOneWidget);
    expect(find.text('Ekmek al'), findsOneWidget);
    expect(find.text('Ela okul formu'), findsNothing);

    await tester.tap(find.byKey(const Key('elderToday.med.m1')));
    await tester.pumpAndSettle();
    expect(find.text('MEDS'), findsOneWidget);
    expect(c.read(childFilterProvider), 'e1');
  });

  testWidgets("a family member without the health permission is not told that there are no medicines", (tester) async {
    _phone(tester);
    const fatma = Me(
        id: 'u2', displayName: 'Fatma', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Yılmaz', role: 'Caregiver', kinship: 'PaternalGrandmother')]);
    final c = ProviderContainer(overrides: [
      ..._overrides(MemoryCareProfileStore()).skip(1),
      meProvider.overrideWith((ref) async => fatma),
    ]);
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, const Scaffold(body: ElderStatusStrip(familyId: 'f1'))));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('elderStrip.e1')), findsOneWidget);
    expect(find.text('Henüz ilaç eklenmedi'), findsNothing);

    c.read(careProfileProvider.notifier).select('e1');
    await tester.pumpWidget(_app(c, const ElderTodayScreen(familyId: 'f1', elder: _ayten)));
    await tester.pumpAndSettle();
    expect(find.text('Annemin reçetesini al'), findsOneWidget);
    expect(find.text('Henüz ilaç eklenmedi'), findsNothing);
    expect(find.byKey(const Key('elderToday.meds')), findsNothing);
  });

  testWidgets("a family member without the health permission gets no buttons to a relative's health screens", (tester) async {
    tester.view.physicalSize = const Size(390, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const fatma = Me(
        id: 'u2', displayName: 'Fatma', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Yılmaz', role: 'Caregiver', kinship: 'PaternalGrandmother')]);
    final c = ProviderContainer(overrides: [
      ..._overrides(MemoryCareProfileStore()).skip(1),
      meProvider.overrideWith((ref) async => fatma),
    ]);
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, const ElderProfileScreen(elderId: 'e1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('elder.visits')), findsOneWidget);
    expect(find.text('Ölçümler'), findsNothing);
    expect(find.byKey(const Key('elder.emergency')), findsNothing);
    expect(find.byKey(const Key('elder.mood')), findsNothing);
  });

  testWidgets('an elder-only family always opens on the relative', (tester) async {
    _phone(tester);
    const onlyElder = FamilyDetails(
        id: 'f1', name: 'Yılmaz', timeZoneId: 'Europe/Istanbul', members: [], children: [_ayten], caresForChildren: false, caresForElders: true);
    final c = ProviderContainer(overrides: _overrides(MemoryCareProfileStore(), family: onlyElder));
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, const KidsScreen()));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('elderProfile')), findsOneWidget);
    expect(areasForFamily(onlyElder).contains(FocusArea.screen), isFalse);
  });
}
