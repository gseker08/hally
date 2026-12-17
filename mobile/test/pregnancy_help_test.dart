import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/elder/elder.dart';
import 'package:hally/features/expecting/pregnancy.dart';
import 'package:hally/features/expecting/pregnancy_help.dart';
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

Pregnancy _mine({Map<String, PregnancyView>? sharing}) => Pregnancy(
      id: 'p1',
      view: PregnancyView.full,
      mine: true,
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

Pregnancy _countdown() => Pregnancy(
      id: 'p1',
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
  _Help({List<PregnancyHelpItem>? items, this.today}) : items = items ?? _sample();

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
      careProfileStoreProvider.overrideWithValue(MemoryCareProfileStore(p.mine ? 'p1' : null)),
      pregnancyRepositoryProvider.overrideWithValue(_Pregnancies([p])),
      todayProvider.overrideWith((ref, id) async => _today),
      focusProvider.overrideWith((ref, id) async => const FocusSettings(areas: [FocusArea.school], setupDone: true)),
      chatRealtimeProvider.overrideWithValue(NoChatRealtime()),
      chatListProvider.overrideWith((ref, id) async => const ChatList(chats: [], totalUnread: 0)),
      inboxProvider.overrideWith((ref) async => const Inbox(unread: 0, items: [])),
      pregnancyHelpRepositoryProvider.overrideWithValue(help),
    ];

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

  await family('Figtree', [
    for (final w in [400, 500, 600, 700, 800]) 'assets/fonts/Figtree-$w.ttf'
  ]);
  await family('Hally Lira', [for (final w in [400, 500, 600, 700, 800]) 'assets/fonts/HallyLira-$w.ttf']);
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

void main() {
  setUpAll(_loadFonts);

  test('help items and feelings read the server answer', () {
    final h = PregnancyHelpItem.fromJson(
        const {'id': 'h', 'text': 'Yemek', 'day': '2027-01-08', 'claimedByUserId': 'u2', 'claimedBy': 'Mert', 'done': false});
    expect(h.day, DateTime(2027, 1, 8));
    expect(h.claimedBy, 'Mert');
    final f = PregnancyFeeling.fromJson(const {'feeling': 'NeedSupport', 'told': true, 'recent': []});
    expect(f.today, PregnancyFeelingKind.needSupport);
    expect(f.told, isTrue);
  });

  testWidgets('Nasılsın? is on her day; Destek lazım asks before telling', (tester) async {
    _phone(tester);
    final help = _Help();
    final c = await _container(_mine(), help);
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, PregnancyTodayScreen(familyId: 'f1', pregnancy: _mine())));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pregnancyToday.feeling')), findsOneWidget);
    await tester.tap(find.byKey(const Key('feel.Tired')));
    await tester.pumpAndSettle();
    expect(help.answers, [(PregnancyFeelingKind.tired, false)]);

    await tester.tap(find.byKey(const Key('feel.NeedSupport')));
    await tester.pumpAndSettle();
    expect(find.text('Haber verelim mi?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('feel.tell.yes')));
    await tester.pumpAndSettle();
    expect(help.answers.last, (PregnancyFeelingKind.needSupport, true));
    expect(find.textContaining('Haber verildi'), findsOneWidget);
  });

  testWidgets('without anyone who sees everything, Destek lazım is just saved', (tester) async {
    _phone(tester);
    final help = _Help();
    final p = _mine(sharing: const {});
    final c = await _container(p, help);
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, PregnancyTodayScreen(familyId: 'f1', pregnancy: p)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('feel.NeedSupport')));
    await tester.pumpAndSettle();
    expect(find.text('Haber verelim mi?'), findsNothing);
    expect(help.answers, [(PregnancyFeelingKind.needSupport, false)]);
  });

  testWidgets('she adds to the help list; she does not take her own items', (tester) async {
    _phone(tester);
    final help = _Help();
    final c = await _container(_mine(), help);
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, const PregnancyHelpScreen(familyId: 'f1', pregnancyId: 'p1')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Mert alır'), findsWidgets);
    expect(find.byKey(const Key('helpPreg.take.h2')), findsNothing);
    await tester.tap(find.byKey(const Key('helpPreg.add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('helpPreg.sheet.text')), 'Akşam çamaşırları as');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('helpPreg.sheet.save')));
    await tester.pumpAndSettle();
    expect(help.added.single.$1, 'Akşam çamaşırları as');
  });

  testWidgets('the caregiver with the countdown says Ben alırım, cannot add', (tester) async {
    _phone(tester);
    final help = _Help();
    final c = await _container(_countdown(), help, me: _selin);
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, const PregnancyHelpScreen(familyId: 'f1', pregnancyId: 'p1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('helpPreg.add')), findsNothing);
    await tester.tap(find.byKey(const Key('helpPreg.take.h2')));
    await tester.pumpAndSettle();
    expect(help.claims, [('h2', true)]);
    expect(find.byKey(const Key('helpPreg.release.h2')), findsOneWidget);
  });

  testWidgets('the countdown strip points to the free help items', (tester) async {
    _phone(tester);
    final c = await _container(_countdown(), _Help(), me: _selin);
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, const Scaffold(body: PregnancyStatusStrip(familyId: 'f1'))));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pregnancyStrip.help.p1')), findsOneWidget);
    expect(find.byKey(const Key('helpPreg.take.h2')), findsOneWidget);
  });

  for (final b in Brightness.values) {
    final suffix = b == Brightness.dark ? '-koyu' : '';
    testWidgets('help screens render in ${b.name} mode', (tester) async {
      _phone(tester);
      final c = await _container(_mine(), _Help(today: PregnancyFeelingKind.tired));
      addTearDown(c.dispose);
      await tester.pumpWidget(_app(c, PregnancyTodayScreen(familyId: 'f1', pregnancy: _mine()), brightness: b));
      await tester.pumpAndSettle();
      await _shot(tester, '1-nasilsin$suffix');

      await tester.tap(find.byKey(const Key('feel.NeedSupport')));
      await tester.pumpAndSettle();
      await _shot(tester, '2-haber-verelim-mi$suffix');
      await tester.tap(find.byKey(const Key('feel.tell.no')));
      await tester.pumpAndSettle();

      final list = await _container(_mine(), _Help());
      addTearDown(list.dispose);
      await tester.pumpWidget(_app(list, const PregnancyHelpScreen(familyId: 'f1', pregnancyId: 'p1'), brightness: b));
      await tester.pumpAndSettle();
      await _shot(tester, '3-yardim-listesi$suffix');

      await tester.tap(find.byKey(const Key('helpPreg.add')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('helpPreg.sheet.text')), 'Cumartesi Ela\'yı yüzmeye götür');
      await tester.pumpAndSettle();
      await _shot(tester, '4-yardim-iste$suffix');
      Navigator.of(tester.element(find.byKey(const Key('helpPreg.sheet.save')))).pop();
      await tester.pumpAndSettle();

      final selin = await _container(_countdown(), _Help(), me: _selin);
      addTearDown(selin.dispose);
      await tester.pumpWidget(_app(selin, const PregnancyHelpScreen(familyId: 'f1', pregnancyId: 'p1'), brightness: b));
      await tester.pumpAndSettle();
      await _shot(tester, '5-bakici-tarafi$suffix');
    });
  }
}
