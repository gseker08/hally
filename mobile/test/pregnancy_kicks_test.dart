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
import 'package:hally/features/expecting/pregnancy_kicks.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

const _members = [
  FamilyMember(userId: 'u1', displayName: 'Güler', role: 'Parent'),
  FamilyMember(userId: 'u2', displayName: 'Mert', role: 'Parent'),
];

const _family = FamilyDetails(
    id: 'f1', name: 'Yılmaz', timeZoneId: 'Europe/Istanbul', members: _members, children: [], caresForChildren: true, caresForElders: false);

Pregnancy _preg({bool mine = true, bool twins = false}) => Pregnancy(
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
      sharing: mine ? const {'u2': PregnancyView.full} : null,
      babyCount: twins ? 2 : 1,
      nicknames: twins ? const ['Fıstık', 'Badem'] : const ['Fıstık'],
    );

DateTime _at(int daysAgo, int hour, int minute) {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day - daysAgo, hour, minute);
}

class _Kicks implements PregnancyKickRepository {
  _Kicks({List<PregnancyKick>? kicks, List<PregnancyMemory>? memories})
      : items = kicks ?? [],
        mems = memories ?? [];

  List<PregnancyKick> items;
  List<PregnancyMemory> mems;
  ({String? note, bool notify})? added;
  int? addedBaby;
  final felt = <String>[];
  final deleted = <String>[];

  @override
  Future<List<PregnancyKick>> kicks(String familyId, String pregnancyId, {int days = 7}) async => items;

  @override
  Future<PregnancyKick> add(String familyId, String pregnancyId, {String? note, bool notify = true, int? baby}) async {
    added = (note: note, notify: notify);
    addedBaby = baby;
    final k = PregnancyKick(id: 'k${items.length + 1}', at: DateTime.now(), note: note, first: mems.every((m) => !m.firstKick), baby: baby);
    if (k.first) mems = [...mems, PregnancyMemory(id: 'mk', kind: 'FirstKick', on: DateTime.now(), week: 24, note: note, kickId: k.id)];
    items = [...items, k];
    return k;
  }

  @override
  Future<void> delete(String familyId, String pregnancyId, String kickId) async {
    deleted.add(kickId);
    items = items.where((k) => k.id != kickId).toList();
  }

  @override
  Future<PregnancyKick> feltToo(String familyId, String pregnancyId, String kickId) async {
    felt.add(kickId);
    final k = items.firstWhere((k) => k.id == kickId);
    final n = PregnancyKick(id: k.id, at: k.at, note: k.note, first: k.first, feltBy: [...k.feltBy, 'u2']);
    items = [for (final x in items) x.id == kickId ? n : x];
    mems = [for (final m in mems) m.kickId == kickId ? PregnancyMemory(id: m.id, kind: m.kind, on: m.on, week: m.week, note: m.note, kickId: m.kickId, feltBy: ['u2']) : m];
    return n;
  }

  @override
  Future<List<PregnancyMemory>> memories(String familyId, String pregnancyId) async => mems;

  @override
  Future<PregnancyMemory> addMemory(String familyId, String pregnancyId, {required String title, required DateTime on, String? note}) async {
    final m = PregnancyMemory(id: 'm${mems.length + 1}', kind: 'Custom', title: title, on: on, week: 23, note: note);
    mems = [m, ...mems];
    return m;
  }

  @override
  Future<void> deleteMemory(String familyId, String pregnancyId, String memoryId) async => mems = mems.where((m) => m.id != memoryId).toList();
}

class _Pregnancies extends Fake implements PregnancyRepository {
  _Pregnancies(this.items);

  final List<Pregnancy> items;

  @override
  Future<List<Pregnancy>> list(String familyId, {bool archived = false}) async => items;
}

Future<ProviderContainer> _container(_Kicks kicks, {bool mine = true, String me = 'u1', bool twins = false}) async {
  final c = ProviderContainer(overrides: [
    meProvider.overrideWith((ref) async => Me(id: me, displayName: me == 'u1' ? 'Güler' : 'Mert', locale: 'tr', families: const [FamilyRef(id: 'f1', name: 'Yılmaz')])),
    familyProvider.overrideWith((ref, id) async => _family),
    pregnancyRepositoryProvider.overrideWithValue(_Pregnancies([_preg(mine: mine, twins: twins)])),
    pregnancyKickRepositoryProvider.overrideWithValue(kicks),
  ]);
  await c.read(familyProvider('f1').future);
  await c.read(pregnanciesProvider('f1').future);
  return c;
}

List<PregnancyKick> _week() => [
      for (var d = 6; d >= 1; d--) ...[
        PregnancyKick(id: 'a$d', at: _at(d, 9, 10)),
        PregnancyKick(id: 'b$d', at: _at(d, 21, 30)),
        if (d.isEven) PregnancyKick(id: 'c$d', at: _at(d, 22, 40)),
        if (d == 3) PregnancyKick(id: 'd$d', at: _at(d, 14, 5)),
      ],
      PregnancyKick(id: 't1', at: _at(0, 0, 40), note: 'hıçkırık gibi'),
      PregnancyKick(id: 't2', at: _at(0, 0, 55), feltBy: const ['u2']),
    ];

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
            GoRoute(path: '/pregnancy/:id/memories', builder: (_, __) => const PregnancyMemoriesScreen(familyId: 'f1', pregnancyId: 'p1')),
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

  await family('Figtree', [for (final w in [400, 500, 600, 700, 800]) 'assets/fonts/Figtree-$w.ttf']);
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

  test('the pattern counts kicks per two-hour slot', () {
    final p = kickPattern([PregnancyKick(id: 'a', at: DateTime(2026, 1, 1, 0, 30)), PregnancyKick(id: 'b', at: DateTime(2026, 1, 1, 23, 59)),
      PregnancyKick(id: 'c', at: DateTime(2026, 1, 2, 22, 0))]);
    expect(p, [1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2]);
    expect(PregnancyMemory.fromJson(const {'id': 'm', 'kind': 'FirstKick', 'on': '2026-11-03', 'week': 21, 'kickId': 'k'}).firstKick, isTrue);
  });

  testWidgets('the very first kick asks for a note and whom to tell, then logs with one tap', (tester) async {
    _phone(tester);
    final kicks = _Kicks();
    final c = await _container(kicks);
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, const PregnancyKicksScreen(familyId: 'f1', pregnancyId: 'p1')));
    await tester.pumpAndSettle();
    expect(find.text('Fıstık kıpırdadı mı?'), findsOneWidget);
    expect(find.byKey(const Key('pregnancyKicks.safety')), findsOneWidget);
    await tester.tap(find.byKey(const Key('pregnancyKicks.tap')));
    await tester.pumpAndSettle();
    expect(find.text('İlk kıpırtı!'), findsOneWidget);
    expect(find.text('Haber ver: Mert'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('pregnancyKicks.note')), 'Kanepede');
    await tester.tap(find.byKey(const Key('pregnancyKicks.notify')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pregnancyKicks.save')));
    await tester.pumpAndSettle();
    expect(kicks.added, (note: 'Kanepede', notify: false));

    await tester.tap(find.byKey(const Key('pregnancyKicks.tap')));
    await tester.pumpAndSettle();
    expect(find.text('İlk kıpırtı!'), findsNothing, reason: 'only once');
    expect(kicks.items, hasLength(2));
    expect(find.textContaining('Kaydedildi'), findsOneWidget);
    await tester.tap(find.text('Geri al'));
    await tester.pumpAndSettle();
    expect(kicks.deleted, ['k2']);
  });

  testWidgets('the partner sees the first kick and says "Ben de hissettim"; no button to log', (tester) async {
    _phone(tester);
    final kicks = _Kicks(
      kicks: [PregnancyKick(id: 'k1', at: _at(0, 0, 10), note: 'Kanepede', first: true)],
      memories: [PregnancyMemory(id: 'mk', kind: 'FirstKick', on: DateTime.now(), week: 24, note: 'Kanepede', kickId: 'k1')],
    );
    final c = await _container(kicks, mine: false, me: 'u2');
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, const PregnancyKicksScreen(familyId: 'f1', pregnancyId: 'p1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pregnancyKicks.tap')), findsNothing);
    expect(find.text('Fıstık ilk kez kıpırdadı!'), findsOneWidget);
    await tester.tap(find.byKey(const Key('pregnancyKicks.firstFelt')));
    await tester.pumpAndSettle();
    expect(kicks.felt, ['k1']);
    expect(tester.widget<FilledButton>(find.byKey(const Key('pregnancyKicks.firstFelt'))).onPressed, isNull);
    expect(find.textContaining('Hisseden: Mert'), findsOneWidget);
  });

  testWidgets('she adds a memory to the baby book', (tester) async {
    _phone(tester);
    final kicks = _Kicks(memories: [PregnancyMemory(id: 'mk', kind: 'FirstKick', on: DateTime(2026, 11, 3), week: 21, feltBy: const ['u2'], kickId: 'k1')]);
    final c = await _container(kicks);
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, const PregnancyMemoriesScreen(familyId: 'f1', pregnancyId: 'p1')));
    await tester.pumpAndSettle();
    expect(find.text('İlk kıpırtı · 21. hafta'), findsOneWidget);
    await tester.tap(find.byKey(const Key('pregnancyMemories.add')));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(find.byKey(const Key('pregnancyMemory.save'))).onPressed, isNull);
    await tester.enterText(find.byKey(const Key('pregnancyMemory.title')), 'İlk ultrason');
    await tester.pump();
    await tester.tap(find.byKey(const Key('pregnancyMemory.save')));
    await tester.pumpAndSettle();
    expect(find.text('İlk ultrason · 23. hafta'), findsOneWidget);
  });

  List<PregnancyKick> twinKicks() => [
        for (final k in _week())
          PregnancyKick(id: k.id, at: k.at, note: k.note, feltBy: k.feltBy, baby: k.id == 't1' ? 1 : k.id == 't2' ? null : k.id.codeUnits.last % 2),
      ];

  testWidgets('twins: "Kim kıpırdadı?" logs which baby, or "Bilmiyorum"', (tester) async {
    _phone(tester);
    final kicks = _Kicks(kicks: twinKicks(), memories: [PregnancyMemory(id: 'mk', kind: 'FirstKick', on: DateTime.now(), week: 23, kickId: 'k0')]);
    final c = await _container(kicks, twins: true);
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, const PregnancyKicksScreen(familyId: 'f1', pregnancyId: 'p1')));
    await tester.pumpAndSettle();
    expect(find.text('Kim kıpırdadı?'), findsOneWidget);
    expect(find.byKey(const Key('pregnancyKicks.tap')), findsNothing);
    await tester.tap(find.byKey(const Key('pregnancyKicks.baby.1')));
    await tester.pumpAndSettle();
    expect(kicks.addedBaby, 1);
    await tester.tap(find.byKey(const Key('pregnancyKicks.unknown')));
    await tester.pumpAndSettle();
    expect(kicks.addedBaby, isNull);
    expect(find.textContaining('Badem · '), findsWidgets);
  });

  for (final b in Brightness.values) {
    final suffix = b == Brightness.dark ? '-koyu' : '';
    testWidgets('twin kicks render in ${b.name} mode', (tester) async {
      _phone(tester);
      final kicks = _Kicks(kicks: twinKicks(), memories: [PregnancyMemory(id: 'mk', kind: 'FirstKick', on: DateTime.now(), week: 23, kickId: 'k0')]);
      final c = await _container(kicks, twins: true);
      addTearDown(c.dispose);
      await tester.pumpWidget(_app(c, const PregnancyKicksScreen(familyId: 'f1', pregnancyId: 'p1'), brightness: b));
      await tester.pumpAndSettle();
      await _shot(tester, 'ikiz-3-kipirti$suffix');
    });
  }

  for (final b in Brightness.values) {
    final suffix = b == Brightness.dark ? '-koyu' : '';
    testWidgets('screens render in ${b.name} mode', (tester) async {
      _phone(tester);
      final kicks = _Kicks(kicks: _week(), memories: [
        PregnancyMemory(id: 'mk', kind: 'FirstKick', on: DateTime.now().subtract(const Duration(days: 20)), week: 21, note: 'Kanepede', feltBy: const ['u2'], kickId: 'k0'),
      ]);
      final c = await _container(kicks);
      addTearDown(c.dispose);
      await tester.pumpWidget(_app(c, const PregnancyKicksScreen(familyId: 'f1', pregnancyId: 'p1'), brightness: b));
      await tester.pumpAndSettle();
      await _shot(tester, '1-kipirtilar$suffix');

      final fresh = _Kicks();
      final c2 = await _container(fresh);
      addTearDown(c2.dispose);
      await tester.pumpWidget(_app(c2, const PregnancyKicksScreen(familyId: 'f1', pregnancyId: 'p1'), brightness: b));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('pregnancyKicks.tap')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('pregnancyKicks.note')), 'Kanepede, Mert elini koydu');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await _shot(tester, '2-ilk-kipirti$suffix');

      final partner = _Kicks(
        kicks: [PregnancyKick(id: 'k1', at: _at(0, 0, 10), note: 'Kanepede', first: true)],
        memories: [PregnancyMemory(id: 'mk', kind: 'FirstKick', on: DateTime.now(), week: 24, note: 'Kanepede', kickId: 'k1')],
      );
      final c3 = await _container(partner, mine: false, me: 'u2');
      addTearDown(c3.dispose);
      await tester.pumpWidget(_app(c3, const PregnancyKicksScreen(familyId: 'f1', pregnancyId: 'p1'), brightness: b));
      await tester.pumpAndSettle();
      await _shot(tester, '3-es-tarafi$suffix');

      final book = _Kicks(memories: [
        PregnancyMemory(id: 'm1', kind: 'FirstKick', on: DateTime(2026, 11, 3), week: 21, note: 'Kanepede', feltBy: const ['u2'], kickId: 'k1'),
        PregnancyMemory(id: 'm2', kind: 'Custom', title: 'İkinci düzey ultrason', on: DateTime(2026, 10, 27), week: 20),
        PregnancyMemory(id: 'm3', kind: 'Custom', title: "Ela'ya söyledik", on: DateTime(2026, 9, 29), week: 16, note: 'Kardeşin geliyor sayacı açıldı'),
      ]);
      final c4 = await _container(book);
      addTearDown(c4.dispose);
      await tester.pumpWidget(_app(c4, const PregnancyMemoriesScreen(familyId: 'f1', pregnancyId: 'p1'), brightness: b));
      await tester.pumpAndSettle();
      await _shot(tester, '4-bebek-defteri$suffix');
    });
  }
}
