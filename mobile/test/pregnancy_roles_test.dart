import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/elder/elder.dart';
import 'package:hally/features/expecting/pregnancy.dart';
import 'package:hally/features/child_mode/child_mode_repository.dart';
import 'package:hally/features/child_mode/kid_screens.dart';
import 'package:hally/features/expecting/pregnancy_checkups.dart';
import 'package:hally/features/expecting/pregnancy_help.dart';
import 'package:hally/features/expecting/pregnancy_kicks.dart';
import 'package:hally/features/expecting/pregnancy_prep.dart';
import 'package:hally/features/expecting/pregnancy_screens.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/features/messages/chat_realtime.dart';
import 'package:hally/features/messages/messages_repository.dart';
import 'package:hally/features/notifications/notifications_repository.dart';
import 'package:hally/features/planning/planning_repository.dart';
import 'package:hally/features/setup/focus.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

const _me = Me(id: 'u1', displayName: 'Güler', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Yılmaz')]);
const _ela = ChildProfile(id: 'c1', firstName: 'Ela', birthYear: 2018, color: 'mint');
const _ayten = ChildProfile(id: 'e1', firstName: 'Ayten', birthYear: 1948, color: 'sky', kind: 'Elder', relation: 'Mother');
const _members = [
  FamilyMember(userId: 'u1', displayName: 'Güler', role: 'Parent'),
  FamilyMember(userId: 'u2', displayName: 'Mert', role: 'Parent'),
  FamilyMember(userId: 'u3', displayName: 'Selin', role: 'Caregiver'),
];
const _family = FamilyDetails(
    id: 'f1',
    name: 'Yılmaz',
    timeZoneId: 'Europe/Istanbul',
    members: _members,
    children: [_ayten, _ela],
    caresForChildren: true,
    caresForElders: true);

Pregnancy _mine({Map<String, PregnancyView>? sharing, bool mine = true}) => Pregnancy(
      id: 'p1',
      view: PregnancyView.full,
      mine: mine,
      carrierUserId: 'u1',
      carrierName: 'Güler',
      nickname: 'Fıstık',
      dueDate: DateTime.now().add(const Duration(days: 112)),
      dueMonth: '2027-04',
      daysLeft: 112,
      week: 24,
      dayOfWeek: 0,
      trimester: 2,
      sharing: sharing ?? const {'u2': PregnancyView.full},
    );

const _today = TodayData(
  overdue: [],
  dueToday: [
    TaskItem(id: 't1', title: 'Annemin reçetesini al', allDay: true, state: 'Open', childIds: ['e1']),
    TaskItem(id: 't2', title: 'Ela okul formu', allDay: true, state: 'Open', childIds: ['c1']),
    TaskItem(id: 't3', title: 'Ekmek al', allDay: true, state: 'Open'),
  ],
  events: [],
  waiting: [],
);

Pregnancy _countdown({int babies = 1}) => Pregnancy(
      id: 'p1',
      babyCount: babies,
      view: PregnancyView.countdown,
      mine: false,
      carrierUserId: 'u1',
      carrierName: 'Güler',
      nickname: 'Fıstık',
      dueMonth: '2027-04',
      daysLeft: 112,
    );

class _Pregnancies implements PregnancyRepository {
  _Pregnancies(this.items);

  final List<Pregnancy> items;

  @override
  Future<List<Pregnancy>> list(String familyId, {bool archived = false}) async => items;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

DateTime _day(int d) {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day + d);
}

class _Help implements PregnancyHelpRepository {
  _Help({List<PregnancyHelpItem>? items}) : items = items ?? _sample();

  List<PregnancyHelpItem> items;
  PregnancyFeelingKind? today;
  bool told = false;
  final answers = <(PregnancyFeelingKind, bool)>[];
  final claims = <(String, bool)>[];
  final added = <(String, DateTime?)>[];

  @override
  Future<List<PregnancyHelpItem>> list(String familyId, String pregnancyId) async => items;

  @override
  Future<void> add(String familyId, String pregnancyId, String text, DateTime? day) async {
    added.add((text, day));
    items = [...items, PregnancyHelpItem(id: 'n${items.length}', text: text, day: day)];
  }

  @override
  Future<void> update(String familyId, String pregnancyId, String helpId, String text, DateTime? day) async {}

  @override
  Future<void> delete(String familyId, String pregnancyId, String helpId) async => items = items.where((h) => h.id != helpId).toList();

  @override
  Future<void> claim(String familyId, String pregnancyId, String helpId, {required bool take}) async {
    claims.add((helpId, take));
    items = [
      for (final h in items)
        h.id == helpId
            ? PregnancyHelpItem(id: h.id, text: h.text, day: h.day, claimedByUserId: take ? 'u3' : null, claimedBy: take ? 'Selin' : null)
            : h
    ];
  }

  @override
  Future<void> done(String familyId, String pregnancyId, String helpId, bool done) async {}

  @override
  Future<PregnancyFeeling> feeling(String familyId, String pregnancyId) async => PregnancyFeeling(today: today, told: told);

  @override
  Future<PregnancyFeeling> answer(String familyId, String pregnancyId, PregnancyFeelingKind feeling, {bool tell = false}) async {
    answers.add((feeling, tell));
    today = feeling;
    told = tell;
    return PregnancyFeeling(today: feeling, told: tell);
  }
}

List<PregnancyHelpItem> _sample() => [
      PregnancyHelpItem(id: 'h1', text: 'Cuma akşam yemeği', day: _day(2), claimedByUserId: 'u2', claimedBy: 'Mert'),
      PregnancyHelpItem(id: 'h2', text: "Perşembe sabah Ela'yı okula bırak", day: _day(1)),
      PregnancyHelpItem(id: 'h3', text: 'Annemi ziyaret et', day: _day(4)),
      const PregnancyHelpItem(id: 'h4', text: 'Market alışverişi', claimedByUserId: 'u2', claimedBy: 'Mert', done: true),
    ];

List<Override> _overrides(Pregnancy p, _Help help, {Me me = _me}) => [
      meProvider.overrideWith((ref) async => me),
      familyProvider.overrideWith((ref, id) async => _family),
      careProfileStoreProvider.overrideWithValue(MemoryCareProfileStore(p.full ? 'p1' : null)),
      pregnancyRepositoryProvider.overrideWithValue(_Pregnancies([p])),
      todayProvider.overrideWith((ref, id) async => _today),
      focusProvider.overrideWith((ref, id) async => const FocusSettings(areas: [FocusArea.school], setupDone: true)),
      chatRealtimeProvider.overrideWithValue(NoChatRealtime()),
      chatListProvider.overrideWith((ref, id) async => const ChatList(chats: [], totalUnread: 0)),
      inboxProvider.overrideWith((ref) async => const Inbox(unread: 0, items: [])),
      pregnancyHelpRepositoryProvider.overrideWithValue(help),
      pregnancyPrepProvider.overrideWith((ref, k) async => _prep(full: p.full, me: me.id)),
      pregnancyCheckupsProvider.overrideWith((ref, k) async => _checkups),
    ];

DateTime _at(int days, int hour) {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day + days, hour);
}

final _checkups = [
  PregnancyCheckup(
      id: 'c1',
      kind: CheckupKind.test,
      title: 'Şeker yükleme testi',
      at: _at(2, 9),
      doctor: 'Dr. Kaya',
      place: 'Merkez Hst.',
      driverUserId: 'u2',
      createdByUserId: 'u1'),
];

PregnancyPrep _prep({required bool full, required String me}) {
  final all = [
    const PrepPregItem(
        id: 'i1',
        list: PrepPregList.hospitalBag,
        section: PrepPregSection.partner,
        text: 'Telefon şarj aleti',
        assigneeUserId: 'u2',
        assigneeName: 'Mert'),
    const PrepPregItem(id: 'i2', list: PrepPregList.nursery, text: 'Beşiği kur', assigneeUserId: 'u2', assigneeName: 'Mert'),
    const PrepPregItem(id: 'i3', list: PrepPregList.homeWeek, text: 'Dondurucuya yemek hazırla', assigneeUserId: 'u2', assigneeName: 'Mert'),
    const PrepPregItem(id: 'i4', list: PrepPregList.nursery, text: 'Bebek bezi al', assigneeUserId: 'u3', assigneeName: 'Selin'),
    const PrepPregItem(id: 'i5', list: PrepPregList.hospitalBag, section: PrepPregSection.baby, text: 'Zıbın', perBaby: true),
  ];
  return PregnancyPrep(full: full, items: full ? all : all.where((i) => i.assigneeUserId == me).toList());
}

const _mert = Me(id: 'u2', displayName: 'Mert', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Yılmaz')]);
const _selin = Me(id: 'u3', displayName: 'Selin', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Yılmaz')]);

Future<ProviderContainer> _container(Pregnancy p, _Help help, {Me me = _me}) async {
  final c = ProviderContainer(overrides: _overrides(p, help, me: me));
  await c.read(familyProvider('f1').future);
  await c.read(pregnanciesProvider('f1').future);
  await c.read(meProvider.future);
  return c;
}

Widget _app(ProviderContainer c, Widget home, {Brightness brightness = Brightness.light}) => UncontrolledProviderScope(
      container: c,
      child: RepaintBoundary(
        key: const Key('shotRoot'),
        child: MaterialApp.router(
          debugShowCheckedModeBanner: false,
          theme: buildHallyTheme(brightness),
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
            GoRoute(path: '/privacy', builder: (_, __) => const Scaffold(body: Text('PRIVACY'))),
          ]),
        ),
      ),
    );

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

/// With SHOTS=dir, saves a PNG of the screen for review.
Future<void> _shot(WidgetTester tester, String name) async {
  final dir = Platform.environment['SHOTS'];
  if (dir == null) return;
  await tester.runAsync(() async {
    final render = tester.renderObject<RenderRepaintBoundary>(find.byKey(const Key('shotRoot')));
    final image = await render.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

Future<void> _loadFonts() async {
  if (Platform.environment['SHOTS'] == null) return;
  Future<void> family(String name, List<String> files) async {
    final loader = FontLoader(name);
    for (final f in files) {
      loader.addFont(Future.value(ByteData.sublistView(File(f).readAsBytesSync())));
    }
    await loader.load();
  }

  await family('Plus Jakarta Sans', [
    for (final w in [400, 500, 600, 700, 800]) 'assets/fonts/PlusJakartaSans-$w.ttf'
  ]);
  await family('Bricolage Grotesque', ['assets/fonts/BricolageGrotesque-800.ttf']);
  await family('PhosphorLight', ['assets/fonts/PhosphorLight.ttf']);
  if (File('/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf').existsSync()) {
    await family('Noto Color Emoji', ['/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf']);
  }
  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  if (flutterRoot != null) {
    await family('MaterialIcons', ['$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf']);
  }
}

class _KidApi implements ChildApi {
  _KidApi(this.current);

  final ChildHome current;

  @override
  Future<ChildHome> home() async => current;

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

ChildHome _kidHome(ChildSibling? sibling) => ChildHome(
      todayMood: 'Good',
      childId: 'c1',
      firstName: 'Ela',
      color: 'mint',
      familyName: 'Yılmaz',
      balance: 34,
      weekCherries: 21,
      streakDays: 6,
      nextBonusIn: 1,
      today: const [ChildItem(id: 'k1', kind: 'Chore', title: 'Odanı topla', cherries: 3, state: 'Todo')],
      rewards: const [],
      screen: const ChildScreen(goalMinutes: 60, limitMinutes: 60, usedSeconds: 1560),
      earned: 50,
      badges: const [],
      sibling: sibling,
    );

Widget _kidApp(ChildHome home, {Brightness brightness = Brightness.light}) => ProviderScope(
      overrides: [
        childApiProvider.overrideWithValue(_KidApi(home)),
        familyProvider.overrideWith((ref, id) async => _family),
      ],
      child: RepaintBoundary(
        key: const Key('shotRoot'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildHallyTheme(brightness),
          locale: const Locale('tr'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: const KidShell(),
        ),
      ),
    );

void main() {
  // Child mode reads its offline codes from the keystore: an empty one in memory.
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  setUpAll(_loadFonts);

  test('the child home reads the sibling countdown', () {
    final s = ChildSibling.fromJson(const {'daysLeft': 112, 'babyCount': 2});
    expect(s.daysLeft, 112);
    expect(s.babyCount, 2);
  });

  testWidgets('child mode shows Kardeşin geliyor only when shared with children', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_kidApp(_kidHome(const ChildSibling(daysLeft: 112))));
    await tester.pumpAndSettle();
    expect(find.text('Kardeşin geliyor!'), findsOneWidget);
    expect(find.byKey(const Key('kid.sibling.days')), findsOneWidget);

    await tester.pumpWidget(_kidApp(_kidHome(const ChildSibling(daysLeft: 112, babyCount: 2))));
    await tester.pumpAndSettle();
    expect(find.text('Kardeşlerin geliyor!'), findsOneWidget);

    await tester.pumpWidget(_kidApp(_kidHome(null)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('kid.sibling')), findsNothing);
  });

  testWidgets('someone with the countdown sees who, how long, open help and their prep', (tester) async {
    _phone(tester);
    final help = _Help();
    final c = await _container(_countdown(babies: 2), help, me: _selin);
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, const Scaffold(body: SingleChildScrollView(child: PregnancyStatusStrip(familyId: 'f1')))));
    await tester.pumpAndSettle();
    expect(find.text('Güler 2 bebek bekliyor'), findsOneWidget);
    expect(find.text('112'), findsOneWidget);
    expect(find.textContaining('Nisan 2027'), findsOneWidget);
    expect(find.byKey(const Key('pregnancyStrip.help.p1')), findsOneWidget);
    expect(find.byKey(const Key('helpPreg.take.h2')), findsOneWidget);
    await tester.tap(find.byKey(const Key('helpPreg.take.h2')));
    await tester.pumpAndSettle();
    expect(help.claims, [('h2', true)]);
    expect(find.text('Hazırlıkta senin için: 1'), findsOneWidget);
    expect(find.text('Fıstık'), findsNothing, reason: 'the nickname is not part of the countdown');
  });

  testWidgets('someone with only the countdown is told that checkups and kicks are not open, not left loading', (tester) async {
    _phone(tester);
    for (final screen in const [
      PregnancyCheckupsScreen(familyId: 'f1', pregnancyId: 'p1'),
      PregnancyKicksScreen(familyId: 'f1', pregnancyId: 'p1'),
    ]) {
      final c = await _container(_countdown(babies: 2), _Help(), me: _selin);
      addTearDown(c.dispose);
      await tester.pumpWidget(_app(c, screen));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('error.closed')), findsOneWidget);
    }
  });

  testWidgets('the partner sees Sen götürüyorsun and their own prep items on Bebeğimiz', (tester) async {
    _phone(tester);
    final p = _mine(mine: false);
    final c = await _container(p, _Help(), me: _mert);
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, PregnancyTodayScreen(familyId: 'f1', pregnancy: p)));
    await tester.pumpAndSettle();
    expect(find.text('Sen götürüyorsun: Şeker yükleme testi'), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const Key('pregnancyToday.prepMine.p1')), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('Telefon şarj aleti'), findsOneWidget);
    expect(find.text('Beşiği kur'), findsOneWidget);
    expect(find.text('Bebek bezi al'), findsNothing, reason: "Selin's item");
  });

  for (final b in Brightness.values) {
    final suffix = b == Brightness.dark ? '-koyu' : '';
    testWidgets('role views render in ${b.name} mode', (tester) async {
      _phone(tester);
      final p = _mine(mine: false);
      final mert = await _container(p, _Help(), me: _mert);
      addTearDown(mert.dispose);
      await tester.pumpWidget(_app(mert, PregnancyTodayScreen(familyId: 'f1', pregnancy: p), brightness: b));
      await tester.pumpAndSettle();
      await _shot(tester, '1-es-bugun$suffix');
      await tester.scrollUntilVisible(find.byKey(const Key('pregnancyToday.prepMine.p1')), 300, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await _shot(tester, '2-es-hazirlik$suffix');

      final selin = await _container(_countdown(), _Help(), me: _selin);
      addTearDown(selin.dispose);
      await tester.pumpWidget(_app(
          selin,
          Scaffold(
            appBar: AppBar(title: const Text('Bugün')),
            body: const SingleChildScrollView(padding: EdgeInsets.all(16), child: PregnancyStatusStrip(familyId: 'f1')),
          ),
          brightness: b));
      await tester.pumpAndSettle();
      await _shot(tester, '3-geri-sayim$suffix');

      final twins = await _container(_countdown(babies: 2), _Help(), me: _selin);
      addTearDown(twins.dispose);
      await tester.pumpWidget(_app(
          twins,
          Scaffold(
            appBar: AppBar(title: const Text('Bugün')),
            body: const SingleChildScrollView(padding: EdgeInsets.all(16), child: PregnancyStatusStrip(familyId: 'f1')),
          ),
          brightness: b));
      await tester.pumpAndSettle();
      await _shot(tester, '4-geri-sayim-ikiz$suffix');

      await tester.pumpWidget(_kidApp(_kidHome(const ChildSibling(daysLeft: 112)), brightness: b));
      await tester.pumpAndSettle();
      await _shot(tester, '5-cocuk-modu$suffix');
    });
  }
}
