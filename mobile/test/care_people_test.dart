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
import 'package:hally/features/easy_mode/easy_mode.dart';
import 'package:hally/features/elder/elder.dart';
import 'package:hally/features/expecting/pregnancy.dart';
import 'package:hally/features/expecting/pregnancy_screens.dart';
import 'package:hally/features/family/care_people.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

const _me = Me(id: 'u1', displayName: 'Güler', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Yılmaz')]);
const _ela = ChildProfile(id: 'c1', firstName: 'Ela', birthYear: 2018, color: 'mint');
const _can = ChildProfile(id: 'c2', firstName: 'Can', birthYear: 2021, color: 'sky');
const _ayten = ChildProfile(id: 'e1', firstName: 'Ayten', birthYear: 1948, color: 'peach', kind: 'Elder', relation: 'Mother');
final _hasan = ChildProfile(
    id: 'e2', firstName: 'Hasan', birthYear: 1945, color: 'lavender', kind: 'Elder', relation: 'Father', pausedAt: DateTime(2026, 11, 3));
const _members = [
  FamilyMember(userId: 'u1', displayName: 'Güler', role: 'Parent'),
  FamilyMember(userId: 'u2', displayName: 'Mert', role: 'Parent'),
];

FamilyDetails _family() => FamilyDetails(
    id: 'f1',
    name: 'Yılmaz',
    timeZoneId: 'Europe/Istanbul',
    members: _members,
    children: [_ela, _can, _ayten, _hasan],
    caresForChildren: true,
    caresForElders: true);

Pregnancy _mine() => Pregnancy(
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
      sharing: const {'u2': PregnancyView.full},
    );

class _People implements CarePeopleRepository {
  final paused = <String>[];
  final resumed = <String>[];

  @override
  Future<ChildProfile> pause(String familyId, String personId) async {
    paused.add(personId);
    return _ayten;
  }

  @override
  Future<ChildProfile> resume(String familyId, String personId) async {
    resumed.add(personId);
    return _hasan;
  }
}

class _Family extends Fake implements FamilyRepository {
  final deleted = <String>[];

  @override
  Future<void> deleteChild(String familyId, String childId) async => deleted.add(childId);
}

class _Pregnancies extends Fake implements PregnancyRepository {
  _Pregnancies(this.items);

  List<Pregnancy> items;
  bool? closedKeeping;

  @override
  Future<List<Pregnancy>> list(String familyId, {bool archived = false}) async => items;

  @override
  Future<void> close(String familyId, String id, {required bool keepRecords}) async {
    closedKeeping = keepRecords;
    items = [];
  }
}

List<Override> _overrides(_People people, _Family family, _Pregnancies pregnancies) => [
      meProvider.overrideWith((ref) async => _me),
      familyProvider.overrideWith((ref, id) async => _family()),
      careProfileStoreProvider.overrideWithValue(MemoryCareProfileStore()),
      carePeopleRepositoryProvider.overrideWithValue(people),
      familyRepositoryProvider.overrideWithValue(family),
      pregnancyRepositoryProvider.overrideWithValue(pregnancies),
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
            GoRoute(path: '/kids', builder: (_, __) => const Scaffold(body: Text('KIDS'))),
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

Future<ProviderContainer> _container(_People people, _Family family, _Pregnancies pregnancies) async {
  final c = ProviderContainer(overrides: _overrides(people, family, pregnancies));
  await c.read(familyProvider('f1').future);
  await c.read(pregnanciesProvider('f1').future);
  return c;
}

void main() {
  setUpAll(_loadFonts);

  test('a paused profile leaves every list but stays in the family', () {
    final f = _family();
    expect(f.elders.map((e) => e.id), ['e1']);
    expect(f.paused.map((e) => e.id), ['e2']);
    expect(f.all, hasLength(4));
    expect(ChildProfile.fromJson(const {'id': 'x', 'firstName': 'X', 'color': 'mint', 'pausedAt': '2026-12-01T10:00:00Z'}).paused, isTrue);
  });

  test('Kolay mod reads "paused" from the server', () {
    final h = EasyHome.fromJson(const {'personId': 'e1', 'firstName': 'Ayten', 'paused': true});
    expect(h.paused, isTrue);
    expect(EasyHome.fromJson(const {'personId': 'e1', 'firstName': 'Ayten'}).paused, isFalse);
  });

  testWidgets('lists who we look after, and turns a paused relative back on', (tester) async {
    _phone(tester);
    final people = _People();
    final c = await _container(people, _Family(), _Pregnancies([_mine()]));
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, const CarePeopleScreen(familyId: 'f1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('carePeople.kids')), findsOneWidget);
    expect(find.byKey(const Key('carePeople.elder.e1')), findsOneWidget);
    expect(find.byKey(const Key('carePeople.elder.e2')), findsNothing);
    expect(find.byKey(const Key('carePeople.pregnancy.p1')), findsOneWidget);
    expect(find.byKey(const Key('carePeople.paused.e2')), findsOneWidget);
    expect(find.byKey(const Key('carePeople.addPregnancy'), skipOffstage: false), findsNothing, reason: 'she already has one');
    await tester.tap(find.byKey(const Key('carePeople.resume.e2')));
    await tester.pumpAndSettle();
    expect(people.resumed, ['e2']);
    expect(find.text('Hasan yeniden açıldı'), findsOneWidget);
  });

  testWidgets('pausing a relative shows what stops and what is kept', (tester) async {
    _phone(tester);
    final people = _People();
    final c = await _container(people, _Family(), _Pregnancies(const []));
    addTearDown(c.dispose);
    c.read(careProfileProvider.notifier).select('e1');
    await tester.pumpWidget(_app(c, const CarePeopleScreen(familyId: 'f1')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('carePeople.addPregnancy')), 200, scrollable: find.byType(Scrollable).first);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 2000));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('carePeople.elder.e1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('carePeople.menu.pause')));
    await tester.pumpAndSettle();
    expect(find.text('Annem için ara verilsin mi?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('carePeople.pause.confirm')));
    await tester.pumpAndSettle();
    expect(people.paused, ['e1']);
    expect(c.read(careProfileProvider).elderId, isNull, reason: 'Today no longer opens on a paused relative');
  });

  testWidgets('deleting for good needs the name typed', (tester) async {
    _phone(tester);
    final family = _Family();
    final c = await _container(_People(), family, _Pregnancies(const []));
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, const CarePeopleScreen(familyId: 'f1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('carePeople.elder.e1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('carePeople.menu.delete')));
    await tester.pumpAndSettle();
    FilledButton button() => tester.widget<FilledButton>(find.byKey(const Key('carePeople.delete.confirm')));
    expect(button().onPressed, isNull);
    await tester.enterText(find.byKey(const Key('carePeople.delete.name')), 'Ayse');
    await tester.pump();
    expect(button().onPressed, isNull);
    await tester.enterText(find.byKey(const Key('carePeople.delete.name')), 'ayten ');
    await tester.pump();
    expect(button().onPressed, isNotNull);
    await tester.tap(find.byKey(const Key('carePeople.delete.confirm')));
    await tester.pumpAndSettle();
    expect(family.deleted, ['e1']);
  });

  testWidgets('closing a pregnancy keeps it in her archive by default', (tester) async {
    _phone(tester);
    final pregnancies = _Pregnancies([_mine()]);
    final c = await _container(_People(), _Family(), pregnancies);
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, const CarePeopleScreen(familyId: 'f1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('carePeople.pregnancy.p1')));
    await tester.pumpAndSettle();
    expect(find.text('Bu kaydı kapatmak istiyor musun?'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('pregnancy.close.confirm')));
    await tester.tap(find.byKey(const Key('pregnancy.close.confirm')));
    await tester.pumpAndSettle();
    expect(pregnancies.closedKeeping, isTrue);
    expect(find.byKey(const Key('carePeople.pregnancy.p1')), findsNothing);
  });

  testWidgets('closing a pregnancy can delete it instead', (tester) async {
    _phone(tester);
    final pregnancies = _Pregnancies([_mine()]);
    final c = await _container(_People(), _Family(), pregnancies);
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(
        c, Consumer(builder: (context, ref, _) => Scaffold(body: Center(child: PregnancyMenuButton(familyId: 'f1', pregnancy: _mine()))))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pregnancy.menu')));
    await tester.pumpAndSettle();
    expect(find.text('Kaydı kapat'), findsOneWidget);
    await tester.tap(find.byKey(const Key('pregnancy.menu.delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pregnancy.close.delete')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('pregnancy.close.confirm')));
    await tester.tap(find.byKey(const Key('pregnancy.close.confirm')));
    await tester.pumpAndSettle();
    expect(pregnancies.closedKeeping, isFalse);
  });

  for (final b in Brightness.values) {
    final suffix = b == Brightness.dark ? '-koyu' : '';
    testWidgets('screens render in ${b.name} mode', (tester) async {
      _phone(tester);
      final c = await _container(_People(), _Family(), _Pregnancies([_mine()]));
      addTearDown(c.dispose);
      await tester.pumpWidget(_app(c, const CarePeopleScreen(familyId: 'f1'), brightness: b));
      await tester.pumpAndSettle();
      await _shot(tester, '1-kime-bakiyoruz$suffix');

      await tester.tap(find.byKey(const Key('carePeople.elder.e1')));
      await tester.pumpAndSettle();
      await _shot(tester, '2-menu$suffix');
      await tester.tap(find.byKey(const Key('carePeople.menu.pause')));
      await tester.pumpAndSettle();
      await _shot(tester, '3-ara-ver$suffix');
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('carePeople.elder.e1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('carePeople.menu.delete')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('carePeople.delete.name')), 'Ayten');
      await tester.pump();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await _shot(tester, '4-kalici-sil$suffix');
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('carePeople.pregnancy.p1')));
      await tester.pumpAndSettle();
      await _shot(tester, '5-gebelik-kapat$suffix');

      await tester.pumpWidget(_app(c, const EasyPausedView(), brightness: b));
      await tester.pumpAndSettle();
      expect(find.text('Hally şu an kapalı'), findsOneWidget);
      await _shot(tester, '6-kolay-mod-kapali$suffix');
    });
  }
}
