import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/expecting/pregnancy.dart';
import 'package:hally/features/expecting/pregnancy_prep.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

const _members = [
  FamilyMember(userId: 'u1', displayName: 'Güler', role: 'Parent'),
  FamilyMember(userId: 'u2', displayName: 'Mert', role: 'Parent'),
];

const _family = FamilyDetails(
    id: 'f1', name: 'Yılmaz', timeZoneId: 'Europe/Istanbul', members: _members, children: [], caresForChildren: true, caresForElders: false);

Pregnancy _preg({bool full = true, int babies = 2}) => Pregnancy(
      id: 'p1',
      view: full ? PregnancyView.full : PregnancyView.countdown,
      mine: full,
      carrierUserId: 'u1',
      carrierName: 'Güler',
      nickname: 'Fıstık',
      dueDate: DateTime.now().add(const Duration(days: 112)),
      dueMonth: '2027-04',
      daysLeft: 112,
      week: 24,
      dayOfWeek: 0,
      trimester: 2,
      babyCount: babies,
      nicknames: babies == 2 ? const ['Fıstık', 'Badem'] : const ['Fıstık'],
    );

PrepPregItem _i(String id, PrepPregList l, String text,
        {PrepPregSection s = PrepPregSection.none, bool perBaby = false, String? to, bool done = false, String? by}) =>
    PrepPregItem(
        id: id,
        list: l,
        section: s,
        text: text,
        perBaby: perBaby,
        assigneeUserId: to,
        assigneeName: to == null ? null : (to == 'u1' ? 'Güler' : 'Mert'),
        done: done,
        doneBy: by);

const _bag = PrepPregList.hospitalBag, _room = PrepPregList.nursery, _home = PrepPregList.homeWeek;
const _m = PrepPregSection.mother, _b = PrepPregSection.baby, _p = PrepPregSection.partner;

List<PrepPregItem> _sample() => [
      _i('b1', _bag, 'Kimlik ve sağlık kartı', s: _m, done: true, by: 'Güler'),
      _i('b2', _bag, 'Önden açılan gecelik veya pijama', s: _m, done: true, by: 'Güler'),
      _i('b3', _bag, 'Emzirme sütyeni', s: _m),
      _i('b4', _bag, 'Terlik ve çorap', s: _m, done: true, by: 'Güler'),
      _i('b5', _bag, 'Zıbın ve body (3-4 takım)', s: _b, perBaby: true, done: true, by: 'Güler'),
      _i('b6', _bag, 'Tulum ve şapka', s: _b, perBaby: true),
      _i('b7', _bag, 'Ana kucağı / oto koltuğu', s: _b, perBaby: true, to: 'u2'),
      _i('b8', _bag, 'Yenidoğan bezi ve ıslak mendil', s: _b),
      _i('b9', _bag, 'Kimlik', s: _p, done: true, by: 'Mert'),
      _i('b10', _bag, 'Su ve atıştırmalık', s: _p, to: 'u2'),
      _i('n1', _room, 'Beşik ve yatak', perBaby: true, done: true, by: 'Mert'),
      _i('n2', _room, 'Bebek kıyafetlerini yıka', to: 'u1'),
      _i('n3', _room, 'Dolap ve çekmece düzeni', to: 'u2'),
      _i('n4', _room, 'Bebek arabası', perBaby: true, to: 'u2'),
      _i('n5', _room, 'Gece lambası'),
      _i('h1', _home, 'Buzdolabını doldur'),
      _i('h2', _home, 'Ziyaret günlerini konuş'),
      _i('h3', _home, 'Gece sırasını konuş'),
    ];

const _people = [PrepPregPerson('u1', 'Güler'), PrepPregPerson('u2', 'Mert')];

class _Repo implements PregnancyPrepRepository {
  _Repo(this.items, {this.babies = 2, this.full = true, this.me = 'u1'});

  List<PrepPregItem> items;
  final int babies;
  final bool full;
  final String me;
  final checks = <(String, bool)>[];
  final assigned = <(String, String?)>[];
  final added = <(PrepPregList, PrepPregSection, String, bool)>[];

  PregnancyPrep get _now => PregnancyPrep(
      babyCount: babies, full: full, items: full ? items : items.where((i) => i.assigneeUserId == me).toList(), people: full ? _people : const []);

  PrepPregItem _copy(PrepPregItem i, {String? text, bool? perBaby, String? to, bool clear = false, bool? done}) => PrepPregItem(
      id: i.id,
      list: i.list,
      section: i.section,
      text: text ?? i.text,
      perBaby: perBaby ?? i.perBaby,
      assigneeUserId: clear ? null : to ?? i.assigneeUserId,
      assigneeName: clear
          ? null
          : (to ?? i.assigneeUserId) == null
              ? null
              : ((to ?? i.assigneeUserId) == 'u1' ? 'Güler' : 'Mert'),
      done: done ?? i.done,
      doneBy: (done ?? i.done) ? 'Güler' : null);

  @override
  Future<PregnancyPrep> get(String familyId, String pregnancyId) async => _now;

  @override
  Future<PregnancyPrep> add(String familyId, String pregnancyId, PrepPregList list, PrepPregSection section, String text,
      {bool perBaby = false}) async {
    added.add((list, section, text, perBaby));
    items = [...items, PrepPregItem(id: 'x${items.length}', list: list, section: section, text: text, perBaby: perBaby)];
    return _now;
  }

  @override
  Future<PregnancyPrep> update(String familyId, String pregnancyId, String itemId, String text, {bool perBaby = false}) async {
    items = [for (final i in items) i.id == itemId ? _copy(i, text: text, perBaby: perBaby) : i];
    return _now;
  }

  @override
  Future<PregnancyPrep> delete(String familyId, String pregnancyId, String itemId) async {
    items = items.where((i) => i.id != itemId).toList();
    return _now;
  }

  @override
  Future<PregnancyPrep> check(String familyId, String pregnancyId, String itemId, bool done) async {
    checks.add((itemId, done));
    items = [for (final i in items) i.id == itemId ? _copy(i, done: done) : i];
    return _now;
  }

  @override
  Future<PregnancyPrep> assign(String familyId, String pregnancyId, String itemId, String? userId) async {
    assigned.add((itemId, userId));
    items = [for (final i in items) i.id == itemId ? _copy(i, to: userId, clear: userId == null) : i];
    return _now;
  }
}

class _Pregnancies implements PregnancyRepository {
  _Pregnancies(this.items);

  final List<Pregnancy> items;

  @override
  Future<List<Pregnancy>> list(String familyId, {bool archived = false}) async => items;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<ProviderContainer> _container(_Repo repo, {bool full = true, String me = 'u1', int babies = 2}) async {
  final c = ProviderContainer(overrides: [
    meProvider.overrideWith(
        (ref) async => Me(id: me, displayName: me == 'u1' ? 'Güler' : 'Mert', locale: 'tr', families: const [FamilyRef(id: 'f1', name: 'Yılmaz')])),
    familyProvider.overrideWith((ref, id) async => _family),
    pregnancyRepositoryProvider.overrideWithValue(_Pregnancies([_preg(full: full, babies: babies)])),
    pregnancyPrepRepositoryProvider.overrideWithValue(repo),
  ]);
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
            GoRoute(
                path: '/pregnancy/:id/prep/:list',
                builder: (_, s) => PregnancyPrepListScreen(
                    familyId: 'f1', pregnancyId: s.pathParameters['id']!, list: PrepPregList.parse(s.pathParameters['list'])!)),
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
  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  if (flutterRoot != null) {
    await family('MaterialIcons', ['$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf']);
  }
}

void main() {
  setUpAll(_loadFonts);

  test('prep reads the server answer', () {
    final p = PregnancyPrep.fromJson(const {
      'babyCount': 2,
      'full': true,
      'items': [
        {
          'id': 'i',
          'list': 'HospitalBag',
          'section': 'Baby',
          'text': 'Ana kucağı',
          'perBaby': true,
          'assigneeUserId': 'u2',
          'assigneeName': 'Mert',
          'done': false
        }
      ],
      'people': [
        {'userId': 'u2', 'name': 'Mert'}
      ],
    });
    expect(p.items.single.list, PrepPregList.hospitalBag);
    expect(p.items.single.section, PrepPregSection.baby);
    expect(p.items.single.perBaby, isTrue);
    expect(p.people.single.name, 'Mert');
  });

  testWidgets('three lists with progress, my open items and the twins note', (tester) async {
    _phone(tester);
    final repo = _Repo(_sample());
    final c = await _container(repo, me: 'u2');
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, const PregnancyPrepScreen(familyId: 'f1', pregnancyId: 'p1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('prepPreg.list.HospitalBag')), findsOneWidget);
    expect(find.text('5/10'), findsOneWidget);
    expect(find.text('1/5'), findsOneWidget);
    expect(find.text('Mert: 2 iş'), findsOneWidget);
    expect(find.byKey(const Key('prepPreg.twins')), findsOneWidget);
    expect(find.byKey(const Key('prepPreg.mine.b7')), findsOneWidget);
    expect(find.byKey(const Key('prepPreg.mine.n2')), findsNothing, reason: "Güler's item");
    await tester.scrollUntilVisible(find.text('Çoğu aile 36. haftadan sonra başlar'), 300, scrollable: find.byType(Scrollable).first);
    tester.state<ScrollableState>(find.byType(Scrollable).first).position.jumpTo(0);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('prepPreg.check.b7')));
    await tester.pumpAndSettle();
    expect(repo.checks, [('b7', true)]);
  });

  testWidgets('the hospital bag has three parts; baby items say ×2 with twins', (tester) async {
    _phone(tester);
    final c = await _container(_Repo(_sample()));
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, const PregnancyPrepScreen(familyId: 'f1', pregnancyId: 'p1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('prepPreg.list.HospitalBag')));
    await tester.pumpAndSettle();
    expect(find.text('Anne için'), findsOneWidget);
    expect(find.text('Bebek için'), findsOneWidget);
    expect(find.byKey(const Key('prepPreg.times.b7')), findsOneWidget);
    expect(find.byKey(const Key('prepPreg.times.b3')), findsNothing);
    expect(find.text('Mert üstlendi'), findsWidgets);
  });

  testWidgets('a single baby gets no ×', (tester) async {
    _phone(tester);
    final c = await _container(_Repo(_sample(), babies: 1), babies: 1);
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, const PregnancyPrepListScreen(familyId: 'f1', pregnancyId: 'p1', list: PrepPregList.hospitalBag)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('prepPreg.times.b7')), findsNothing);
  });

  testWidgets('adding an item to the baby part and giving it to Mert', (tester) async {
    _phone(tester);
    final repo = _Repo(_sample());
    final c = await _container(repo);
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, const PregnancyPrepListScreen(familyId: 'f1', pregnancyId: 'p1', list: PrepPregList.hospitalBag)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('prepPreg.add')));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(find.byKey(const Key('prepPreg.sheet.save'))).onPressed, isNull);
    await tester.tap(find.byKey(const Key('prepPreg.sheet.section.Baby')));
    await tester.enterText(find.byKey(const Key('prepPreg.sheet.text')), 'Emzik');
    await tester.tap(find.byKey(const Key('prepPreg.sheet.perBaby')));
    await tester.tap(find.byKey(const Key('prepPreg.sheet.assign.u2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('prepPreg.sheet.save')));
    await tester.pumpAndSettle();
    expect(repo.added, [(PrepPregList.hospitalBag, PrepPregSection.baby, 'Emzik', true)]);
    expect(repo.assigned.single.$2, 'u2');
  });

  testWidgets('editing: take it back from Mert, or delete', (tester) async {
    _phone(tester);
    final repo = _Repo(_sample());
    final c = await _container(repo);
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, const PregnancyPrepListScreen(familyId: 'f1', pregnancyId: 'p1', list: PrepPregList.nursery)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dolap ve çekmece düzeni', findRichText: true));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('prepPreg.sheet.assign.none')));
    await tester.tap(find.byKey(const Key('prepPreg.sheet.save')));
    await tester.pumpAndSettle();
    expect(repo.assigned, [('n3', null)]);
    await tester.tap(find.text('Gece lambası', findRichText: true));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('prepPreg.sheet.delete')));
    await tester.pumpAndSettle();
    expect(find.text('Gece lambası', findRichText: true), findsNothing);
  });

  testWidgets('someone who sees only the countdown sees just their items', (tester) async {
    _phone(tester);
    final c = await _container(_Repo(_sample(), full: false, me: 'u2'), full: false, me: 'u2');
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, const PregnancyPrepScreen(familyId: 'f1', pregnancyId: 'p1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('prepPreg.countdownNote')), findsOneWidget);
    expect(find.byKey(const Key('prepPreg.list.HospitalBag')), findsNothing);
    expect(find.byKey(const Key('prepPreg.mine.b7')), findsOneWidget);
    expect(find.text('Emzirme sütyeni', findRichText: true), findsNothing);
  });

  for (final b in Brightness.values) {
    final suffix = b == Brightness.dark ? '-koyu' : '';
    testWidgets('prep screens render in ${b.name} mode', (tester) async {
      _phone(tester);
      final c = await _container(_Repo(_sample()), me: 'u2');
      addTearDown(c.dispose);
      await tester.pumpWidget(_app(c, const PregnancyPrepScreen(familyId: 'f1', pregnancyId: 'p1'), brightness: b));
      await tester.pumpAndSettle();
      await _shot(tester, '1-hazirlik$suffix');

      await tester.tap(find.byKey(const Key('prepPreg.list.HospitalBag')));
      await tester.pumpAndSettle();
      await _shot(tester, '2-hastane-cantasi$suffix');

      await tester.tap(find.byKey(const Key('prepPreg.item.b7')));
      await tester.pumpAndSettle();
      await _shot(tester, '3-madde$suffix');
      Navigator.of(tester.element(find.byKey(const Key('prepPreg.sheet.save')))).pop();
      await tester.pumpAndSettle();

      final room = await _container(_Repo(_sample()), me: 'u2');
      addTearDown(room.dispose);
      await tester
          .pumpWidget(_app(room, const PregnancyPrepListScreen(familyId: 'f1', pregnancyId: 'p1', list: PrepPregList.nursery), brightness: b));
      await tester.pumpAndSettle();
      await _shot(tester, '4-bebek-odasi$suffix');

      final aunt = await _container(_Repo(_sample(), full: false, me: 'u2'), full: false, me: 'u2');
      addTearDown(aunt.dispose);
      await tester.pumpWidget(_app(aunt, const PregnancyPrepScreen(familyId: 'f1', pregnancyId: 'p1'), brightness: b));
      await tester.pumpAndSettle();
      await _shot(tester, '5-yalniz-geri-sayim$suffix');
    });
  }
}
