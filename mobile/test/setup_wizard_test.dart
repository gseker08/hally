import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/assistant/briefing.dart';
import 'package:hally/features/elder/elder.dart';
import 'package:hally/core/analytics/analytics.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/features/expecting/pregnancy.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/features/family/family_setup_screen.dart';
import 'package:hally/features/setup/focus.dart';
import 'package:hally/features/setup/setup_wizard.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

class _Family extends Fake implements FamilyRepository {
  final added = <(String, int?)>[];
  final created = <String>[];
  final updated = <String>[];
  String name = 'Yılmaz';

  @override
  Future<FamilyDetails> create(String name, String timeZoneId) async {
    created.add(name);
    this.name = name;
    return FamilyDetails(id: 'f1', name: name, timeZoneId: timeZoneId, members: const []);
  }

  @override
  Future<FamilyDetails> update(String familyId, {required String name, required String timeZoneId}) async {
    updated.add('$familyId|$name|$timeZoneId');
    this.name = name;
    return FamilyDetails(id: familyId, name: name, timeZoneId: timeZoneId, members: const []);
  }

  @override
  Future<FamilyDetails> get(String familyId) async => FamilyDetails(id: familyId, name: name, timeZoneId: 'Europe/Istanbul', members: const []);

  @override
  Future<ChildProfile> addChild(String familyId, {required String firstName, int? birthYear, String? color}) async {
    added.add((firstName, birthYear));
    return ChildProfile(id: 'c${added.length}', firstName: firstName, birthYear: birthYear, color: color ?? 'sky');
  }
}

class _Elders implements ElderRepository {
  (bool, bool)? careFor;
  final added = <(String, String, int?, String)>[];

  @override
  Future<ChildProfile> addElder(String familyId,
      {required String firstName, required String relation, int? birthYear, String? color, required String consentMode}) async {
    added.add((firstName, relation, birthYear, consentMode));
    return ChildProfile(id: 'e${added.length}', firstName: firstName, birthYear: birthYear, kind: 'Elder', relation: relation);
  }

  @override
  Future<ChildProfile> updateElder(String familyId, String id,
          {required String firstName, required String relation, int? birthYear, required String color}) async =>
      ChildProfile(id: id, firstName: firstName, kind: 'Elder', relation: relation);

  @override
  Future<void> setCareFor(String familyId, {required bool children, required bool elders}) async => careFor = (children, elders);
}

class _Focus implements FocusRepository {
  List<FocusArea>? saved;

  @override
  Future<FocusSettings> get(String familyId) async => FocusSettings(areas: saved ?? const [], setupDone: saved != null);

  @override
  Future<FocusSettings> set(String familyId, List<FocusArea> areas) async {
    saved = areas;
    return FocusSettings(areas: areas, setupDone: true);
  }
}

class _Briefing extends Fake implements BriefingRepository {
  String? value;

  @override
  Future<String?> time(String familyId) async => value;

  @override
  Future<String?> setTime(String familyId, String? time) async => value = time;
}

/// With SHOTS=dir, saves a PNG of the screen for review.
Future<void> _shot(WidgetTester tester, String name) async {
  final dir = Platform.environment['SHOTS'];
  if (dir == null) return;
  await tester.runAsync(() async {
    final render = tester.renderObject<RenderRepaintBoundary>(find.byType(RepaintBoundary).first);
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
}

void main() {
  setUpAll(_loadFonts);

  test('suggestions follow the children\'s ages and never pass four', () {
    expect(suggestFocus([8, 2]), [FocusArea.school, FocusArea.tasks, FocusArea.baby]);
    expect(suggestFocus([12, 4, 1]), [FocusArea.school, FocusArea.tasks, FocusArea.baby, FocusArea.screen, FocusArea.routines]);
    expect(suggestFocus([]), [FocusArea.tasks, FocusArea.shopping, FocusArea.teamwork]);
    expect(const FocusSettings(areas: [], setupDone: true).shows(FocusArea.cherries), isTrue);
    expect(const FocusSettings(areas: [FocusArea.school], setupDone: true).shows(FocusArea.cherries), isFalse);
  });

  testWidgets('a new family: children, areas chosen from none, morning summary, then the partner invite', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final family = _Family();
    final focus = _Focus();
    final briefing = _Briefing();
    final year = DateTime.now().year;
    final elders = _Elders();
    final c = ProviderContainer(overrides: [
      familyRepositoryProvider.overrideWithValue(family),
      elderRepositoryProvider.overrideWithValue(elders),
      careProfileStoreProvider.overrideWithValue(MemoryCareProfileStore()),
      familyProvider.overrideWith(
          (ref, id) async => FamilyDetails(id: id, name: 'Yılmaz', timeZoneId: 'Europe/Istanbul', members: const [], children: const [])),
      focusRepositoryProvider.overrideWithValue(focus),
      briefingRepositoryProvider.overrideWithValue(briefing),
    ]);
    addTearDown(c.dispose);
    final router = GoRouter(initialLocation: '/setup', routes: [
      GoRoute(path: '/setup', builder: (_, __) => const SetupWizardScreen(familyId: 'f1', next: '/invite')),
      GoRoute(path: '/invite', builder: (_, __) => const Scaffold(body: Text('INVITE'))),
    ]);
    await tester.pumpWidget(UncontrolledProviderScope(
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
        routerConfig: router,
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Hally ile kime bakıyorsun?'), findsOneWidget);
    // The language can still be switched on the first step; later steps keep the bar quiet.
    expect(find.descendant(of: find.byKey(const Key('setup.language')), matching: find.text('Türkçe')), findsOneWidget);
    await tester.tap(find.byKey(const Key('setup.who.kids')));
    await tester.tap(find.byKey(const Key('setup.next')));
    await tester.pumpAndSettle();
    expect(elders.careFor, (true, false));
    expect(find.byKey(const Key('setup.language')), findsNothing);

    expect(find.text('Çocuklarını tanıyalım'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('setup.kidName.0')), 'Ela');
    await tester.ensureVisible(find.byKey(Key('setup.kidYear.0.${year - 8}')));
    await tester.tap(find.byKey(Key('setup.kidYear.0.${year - 8}')));
    await tester.pump();
    expect(find.text('${year - 8} · 8 yaş'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('setup.addKid')));
    await tester.tap(find.byKey(const Key('setup.addKid')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('setup.kidName.1')), 'Deniz');
    await tester.ensureVisible(find.byKey(Key('setup.kidYear.1.${year - 2}')));
    await tester.tap(find.byKey(Key('setup.kidYear.1.${year - 2}')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('setup.next')));
    await tester.pumpAndSettle();
    expect(family.added, [('Ela', year - 8), ('Deniz', year - 2)]);

    expect(find.text('Hally en çok neyde yardım etsin?'), findsOneWidget);
    // v4: nothing is pre-selected; tasks, the calendar and approvals are always on Today.
    expect(find.byKey(const Key('setup.alwaysOn')), findsOneWidget);
    expect(find.byKey(const Key('setup.area.tasks')), findsNothing);
    expect(find.text('Devam'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('setup.area.school')));
    await tester.tap(find.byKey(const Key('setup.area.school')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('setup.area.baby')));
    await tester.tap(find.byKey(const Key('setup.area.baby')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('setup.area.health')));
    await tester.tap(find.byKey(const Key('setup.area.health')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('setup.area.shopping')));
    await tester.tap(find.byKey(const Key('setup.area.shopping'))); // no limit: Today still shows 3 cards at most
    await tester.pump();
    expect(find.text('Devam · 4 seçili'), findsOneWidget);
    await tester.tap(find.byKey(const Key('setup.next')));
    await tester.pumpAndSettle();

    expect(find.text('Bugün ekranın hazır'), findsOneWidget);
    expect(find.text('Ödev, okuma'), findsWidgets);
    await tester.tap(find.byKey(const Key('setup.next')));
    await tester.pumpAndSettle();

    expect(focus.saved, [FocusArea.school, FocusArea.baby, FocusArea.health, FocusArea.shopping]);
    expect(briefing.value, '07:30');
    expect(find.text('INVITE'), findsOneWidget);
  });

  test('a relative gets the daily check-in and medicines first; an elder-only family no child areas', () {
    expect(suggestFocus([8], elders: true), [FocusArea.elderDaily, FocusArea.elderHealth, FocusArea.school, FocusArea.tasks]);
    expect(suggestFocus(const [], elders: true, kids: false), [FocusArea.elderDaily, FocusArea.elderHealth, FocusArea.tasks]);
    const f = FamilyDetails(id: 'f', name: 'Y', timeZoneId: 'Europe/Istanbul', members: [], caresForChildren: false, caresForElders: true);
    expect(areasForFamily(f).where((a) => FocusArea.childAreas.contains(a)), isEmpty);
    expect(areasForFamily(f), containsAll(FocusArea.elderAreas));
  });

  testWidgets('nothing ticked: Devam still works, the family keeps its default and the people step is skipped', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final elders = _Elders();
    final c = ProviderContainer(overrides: [
      familyRepositoryProvider.overrideWithValue(_Family()),
      elderRepositoryProvider.overrideWithValue(elders),
      careProfileStoreProvider.overrideWithValue(MemoryCareProfileStore()),
      familyProvider.overrideWith(
          (ref, id) async => FamilyDetails(id: id, name: 'Yılmaz', timeZoneId: 'Europe/Istanbul', members: const [], children: const [])),
      focusRepositoryProvider.overrideWithValue(_Focus()),
      briefingRepositoryProvider.overrideWithValue(_Briefing()),
    ]);
    addTearDown(c.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: c,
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
        home: const SetupWizardScreen(familyId: 'f1'),
      ),
    ));
    await tester.pumpAndSettle();

    // A new family starts with nothing ticked, and a tick can be taken back.
    expect(find.byKey(const Key('setup.who.both')), findsNothing);
    await tester.tap(find.byKey(const Key('setup.who.kids')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('setup.who.kids')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('setup.next')));
    await tester.pumpAndSettle();

    expect(elders.careFor, isNull);
    expect(find.text('Sevdiklerini tanıyalım'), findsNothing);
    expect(find.text('Hally ile kime bakıyorsun?'), findsNothing);
  });

  testWidgets('"İkisi de": a child and a relative (with consent), areas grouped per person', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final family = _Family();
    final elders = _Elders();
    final focus = _Focus();
    final year = DateTime.now().year;
    final c = ProviderContainer(overrides: [
      familyRepositoryProvider.overrideWithValue(family),
      elderRepositoryProvider.overrideWithValue(elders),
      careProfileStoreProvider.overrideWithValue(MemoryCareProfileStore()),
      familyProvider.overrideWith(
          (ref, id) async => FamilyDetails(id: id, name: 'Yılmaz', timeZoneId: 'Europe/Istanbul', members: const [], children: const [])),
      focusRepositoryProvider.overrideWithValue(focus),
      briefingRepositoryProvider.overrideWithValue(_Briefing()),
    ]);
    addTearDown(c.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: c,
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
        home: const SetupWizardScreen(familyId: 'f1'),
      ),
    ));
    await tester.pumpAndSettle();
    // Children and a relative, ticked one by one (there is no "İkisi de" any more).
    await tester.tap(find.byKey(const Key('setup.who.kids')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('setup.who.elder')));
    await tester.pump();
    expect(find.textContaining('Kardeşlerinle'), findsOneWidget);
    await tester.tap(find.byKey(const Key('setup.next')));
    await tester.pumpAndSettle();
    expect(elders.careFor, (true, true));

    expect(find.text('Sevdiklerini tanıyalım'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('setup.elder.0.name')), 'Ayten');
    await tester.tap(find.byKey(const Key('setup.elder.0.relation.Mother')));
    await tester.pump();
    await tester.dragUntilVisible(find.byKey(Key('setup.elder.0.year.${year - 58}')), find.byType(ListView).first, const Offset(0, -100));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('setup.elder.0.year.${year - 58}')));
    await tester.pump();
    expect(find.text('${year - 58} · 58 yaş'), findsOneWidget);
    await tester.dragUntilVisible(find.byKey(Key('setup.kidYear.0.${year - 8}')), find.byType(ListView).first, const Offset(0, -200));
    await tester.enterText(find.byKey(const Key('setup.kidName.0')), 'Ela');
    await tester.ensureVisible(find.byKey(Key('setup.kidYear.0.${year - 8}')));
    await tester.tap(find.byKey(Key('setup.kidYear.0.${year - 8}')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('setup.next')));
    await tester.pump();
    expect(elders.added, isEmpty, reason: 'no consent yet');
    expect(find.text('Onayın nasıl alınacağını seç.'), findsOneWidget);
    await tester.dragUntilVisible(find.byKey(const Key('setup.elder.0.consent.attested')), find.byType(ListView).first, const Offset(0, 200));
    await tester.tap(find.byKey(const Key('setup.elder.0.consent.attested')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('setup.next')));
    await tester.pumpAndSettle();
    expect(elders.added, [('Ayten', 'Mother', year - 58, 'attested')]);
    expect(family.added, [('Ela', year - 8)]);

    expect(find.text('Annem için'), findsOneWidget);
    expect(find.text('Ela için'), findsOneWidget);
    expect(find.text('Devam'), findsOneWidget, reason: 'nothing pre-selected');
    await tester.dragUntilVisible(find.text('Herkes için'), find.byType(ListView).first, const Offset(0, -200));
    expect(find.text('Herkes için'), findsOneWidget);
    expect(find.byKey(const Key('setup.area.screen')), findsOneWidget, reason: 'children are looked after too');
  });

  for (final hasCaregiver in [false, true]) {
    testWidgets('"Devir teslim" shortcut ${hasCaregiver ? 'shows with' : 'hides without'} a caregiver', (tester) async {
      await tester.pumpWidget(ProviderScope(
        overrides: [familyHasCaregiverProvider.overrideWithValue(hasCaregiver)],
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
          home: const Scaffold(body: FocusShortcutRow(areas: [FocusArea.teamwork], familyId: 'f1')),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('focus.shortcut.balance')), findsOneWidget);
      expect(find.byKey(const Key('focus.shortcut.handoffs')), hasCaregiver ? findsOneWidget : findsNothing);
    });
  }

  for (final fromToday in [true, false]) {
    testWidgets('back: every step returns one step; the first step ${fromToday ? 'returns to Today' : 'has nothing to go back to'}',
        (tester) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final c = ProviderContainer(overrides: [
        familyRepositoryProvider.overrideWithValue(_Family()),
        elderRepositoryProvider.overrideWithValue(_Elders()),
        careProfileStoreProvider.overrideWithValue(MemoryCareProfileStore()),
        familyProvider.overrideWith(
            (ref, id) async => FamilyDetails(id: id, name: 'Yılmaz', timeZoneId: 'Europe/Istanbul', members: const [], children: const [])),
        focusRepositoryProvider.overrideWithValue(_Focus()),
        briefingRepositoryProvider.overrideWithValue(_Briefing()),
      ]);
      addTearDown(c.dispose);
      final router = GoRouter(initialLocation: fromToday ? '/today' : '/setup', routes: [
        GoRoute(
            path: '/today',
            builder: (context, _) => Scaffold(
                body: TextButton(key: const Key('today.setup'), onPressed: () => context.push('/setup'), child: const Text('TODAY')))),
        GoRoute(path: '/setup', builder: (_, __) => const SetupWizardScreen(familyId: 'f1')),
      ]);
      await tester.pumpWidget(UncontrolledProviderScope(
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
          builder: (context, child) => RepaintBoundary(child: child!),
          routerConfig: router,
        ),
      ));
      await tester.pumpAndSettle();
      if (fromToday) {
        await tester.tap(find.byKey(const Key('today.setup')));
        await tester.pumpAndSettle();
      }

      expect(find.text('Hally ile kime bakıyorsun?'), findsOneWidget);
      expect(find.byKey(const Key('setup.back')), fromToday ? findsOneWidget : findsNothing);
      await _shot(tester, fromToday ? '6-sihirbaz-ilk-adim-bugunden' : '7-sihirbaz-ilk-adim-ilk-kurulum');
      await tester.tap(find.byKey(const Key('setup.who.kids')));
      await tester.tap(find.byKey(const Key('setup.next')));
      await tester.pumpAndSettle();
      expect(find.text('Çocuklarını tanıyalım'), findsOneWidget);
      await tester.tap(find.byKey(const Key('setup.next')));
      await tester.pumpAndSettle();
      expect(find.text('Çocuklarını tanıyalım'), findsNothing);
      if (fromToday) await _shot(tester, '8-sihirbaz-alanlar');

      await tester.tap(find.byKey(const Key('setup.back')));
      await tester.pumpAndSettle();
      expect(find.text('Çocuklarını tanıyalım'), findsOneWidget);
      await tester.tap(find.byKey(const Key('setup.back')));
      await tester.pumpAndSettle();
      expect(find.text('Hally ile kime bakıyorsun?'), findsOneWidget);
      if (fromToday) {
        await tester.tap(find.byKey(const Key('setup.back')));
        await tester.pumpAndSettle();
        expect(find.text('TODAY'), findsOneWidget);
      }
    });
  }

  testWidgets('right after creating the family, back from the first step fixes the name instead of opening a second family',
      (tester) async {
    // A little wider than a phone: the time zone menu does not fit in the test font (fine with the app's).
    tester.view.physicalSize = Size(Platform.environment['SHOTS'] == null ? 1440 : 1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final family = _Family();
    final c = ProviderContainer(overrides: [
      meProvider.overrideWith((ref) async => const Me(id: 'u1', displayName: 'Güler', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Yılmaz')])),
      analyticsProvider.overrideWithValue(DebugAnalytics()),
      familyRepositoryProvider.overrideWithValue(family),
      elderRepositoryProvider.overrideWithValue(_Elders()),
      careProfileStoreProvider.overrideWithValue(MemoryCareProfileStore()),
      familyProvider.overrideWith(
          (ref, id) async => FamilyDetails(id: id, name: family.name, timeZoneId: 'Europe/Istanbul', members: const [], children: const [])),
      focusRepositoryProvider.overrideWithValue(_Focus()),
      briefingRepositoryProvider.overrideWithValue(_Briefing()),
    ]);
    addTearDown(c.dispose);
    final router = GoRouter(initialLocation: '/family/new', routes: [
      GoRoute(path: '/family/new', builder: (_, __) => const FamilySetupScreen()),
      GoRoute(
          path: '/setup',
          builder: (_, s) => SetupWizardScreen(
              familyId: s.uri.queryParameters['familyId']!, next: s.uri.queryParameters['next'], backToName: s.uri.queryParameters['back'] == 'name')),
      GoRoute(path: '/family/:id/name', builder: (_, s) => FamilySetupScreen(familyId: s.pathParameters['id']!)),
    ]);
    await tester.pumpWidget(UncontrolledProviderScope(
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
        builder: (context, child) => RepaintBoundary(child: child!),
        routerConfig: router,
      ),
    ));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('familySetup.name')), 'Yılmz');
    await tester.tap(find.byKey(const Key('familySetup.create')));
    await tester.pumpAndSettle();
    expect(find.text('Hally ile kime bakıyorsun?'), findsOneWidget);
    expect(family.created, ['Yılmz']);
    await _shot(tester, '9-sihirbaz-ilk-adim-yeni-aile');

    // Back: the name screen of the same family, filled in, with "Devam" instead of "Aileyi oluştur".
    await tester.tap(find.byKey(const Key('setup.back')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextFormField, 'Yılmz'), findsOneWidget);
    expect(find.text('Aileyi oluştur'), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Devam'), findsOneWidget);
    await _shot(tester, '10-aile-adi-duzelt');

    await tester.enterText(find.byKey(const Key('familySetup.name')), 'Yılmaz Ailesi');
    await tester.tap(find.byKey(const Key('familySetup.create')));
    await tester.pumpAndSettle();
    expect(family.created, ['Yılmz'], reason: 'no second family');
    expect(family.updated, ['f1|Yılmaz Ailesi|Europe/Istanbul']);
    expect(find.text('Hally ile kime bakıyorsun?'), findsOneWidget);
    expect(find.byKey(const Key('setup.back')), findsOneWidget);
  });

  testWidgets('"Bebek bekliyoruz": an extra step adds her own pregnancy, with consent', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final pregnancies = _Pregnancies();
    final c = ProviderContainer(overrides: [
      familyRepositoryProvider.overrideWithValue(_Family()),
      elderRepositoryProvider.overrideWithValue(_Elders()),
      careProfileStoreProvider.overrideWithValue(MemoryCareProfileStore()),
      pregnancyRepositoryProvider.overrideWithValue(pregnancies),
      familyProvider.overrideWith((ref, id) async => FamilyDetails(
          id: id,
          name: 'Yılmaz',
          timeZoneId: 'Europe/Istanbul',
          members: const [],
          children: const [ChildProfile(id: 'c1', firstName: 'Ela', birthYear: 2018, color: 'mint')])),
      focusRepositoryProvider.overrideWithValue(_Focus()),
      briefingRepositoryProvider.overrideWithValue(_Briefing()),
    ]);
    addTearDown(c.dispose);
    final router = GoRouter(initialLocation: '/setup', routes: [
      GoRoute(path: '/setup', builder: (_, __) => const SetupWizardScreen(familyId: 'f1', next: '/invite')),
      GoRoute(path: '/invite', builder: (_, __) => const Scaffold(body: Text('INVITE'))),
    ]);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: c,
      child: MaterialApp.router(
        debugShowCheckedModeBanner: false,
        theme: buildHallyTheme(Brightness.light),
        locale: const Locale('tr'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: router,
      ),
    ));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.byKey(const Key('setup.who.baby')), 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.byKey(const Key('setup.who.baby')));
    await tester.pumpAndSettle();
    await _shot(tester, 'bebek-kurulum-kim');
    await tester.tap(find.byKey(const Key('setup.next')));
    await tester.pumpAndSettle();

    // Ela is already in the family, so the next step is the baby's.
    expect(find.byKey(const Key('setup.baby')), findsOneWidget);
    expect(find.byKey(const Key('pregnancy.ownNote')), findsOneWidget);
    await tester.tap(find.byKey(const Key('setup.next')));
    await tester.pumpAndSettle();
    expect(pregnancies.created, isEmpty, reason: 'no date yet');
    tester.state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger)).removeCurrentSnackBar();
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const Key('pregnancy.date')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pregnancy.date')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tamam'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('setup.next')));
    await tester.pumpAndSettle();
    expect(pregnancies.created, isEmpty, reason: 'no consent yet');
    tester.state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger)).removeCurrentSnackBar();
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.byKey(const Key('pregnancy.consent')), 200, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pregnancy.consent')));
    await tester.pumpAndSettle();
    await _shot(tester, 'bebek-kurulum-tarih');
    await tester.tap(find.byKey(const Key('setup.next')));
    await tester.pumpAndSettle();
    expect(pregnancies.created, hasLength(1));
    expect(find.text('Hally en çok neyde yardım etsin?'), findsOneWidget);
    expect(c.read(careProfileProvider).elderId, isNull, reason: 'with children, the app still opens on them');
  });
}

class _Pregnancies extends Fake implements PregnancyRepository {
  final created = <DateTime>[];

  @override
  Future<List<Pregnancy>> list(String familyId, {bool archived = false}) async => const [];

  @override
  Future<Pregnancy> create(String familyId,
      {String? nickname, required DateTime dueDate, required bool consent, int babyCount = 1, List<String?>? nicknames}) async {
    created.add(dueDate);
    return Pregnancy(id: 'p1', view: PregnancyView.full, mine: true, carrierUserId: 'u1', dueMonth: '', daysLeft: 180, dueDate: dueDate);
  }
}
