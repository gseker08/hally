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
import 'package:hally/features/billing/billing_repository.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/features/health/health_repository.dart';
import 'package:hally/features/health/health_screen.dart';
import 'package:hally/features/health/photo_reading.dart';
import 'package:hally/features/messages/chat_realtime.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

const _me = Me(id: 'u1', displayName: 'Ayşe', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Yılmaz')]);
const _ela = ChildProfile(id: 'c1', firstName: 'Ela', color: 'mint');

class _FakeHealth implements HealthRepository {
  final calls = <String>[];
  HealthProfile profile = const HealthProfile();
  final vaccines = <Vaccine>[Vaccine(id: 'v1', name: 'Hepatit A', dueOn: DateTime(2026, 11, 1), overdue: true)];
  final growth = <GrowthMeasurement>[GrowthMeasurement(id: 'g1', measuredOn: DateTime(2026, 5, 1), heightCm: 98.5, weightKg: 15.2)];
  final appointments = <HealthAppointment>[];

  HealthCard get _card =>
      HealthCard(childId: 'c1', profile: profile, vaccines: List.of(vaccines), growth: List.of(growth), appointments: List.of(appointments));

  @override
  Future<HealthCard> card(String familyId, String childId) async => _card;

  @override
  Future<HealthCard> addQuestion(String familyId, String childId, String appointmentId, String text) async => _card;

  @override
  Future<HealthCard> questionDone(String familyId, String childId, String appointmentId, String questionId, bool done) async => _card;

  @override
  Future<HealthCard> deleteQuestion(String familyId, String childId, String appointmentId, String questionId) async => _card;

  @override
  Future<HealthCard> saveAfterNote(String familyId, String childId, String appointmentId, String? note) async => _card;

  @override
  Future<HealthCard> saveContacts(String familyId, String childId, List<EmergencyContact> contacts) async => _card;

  @override
  Future<HealthCard> saveProfile(String familyId, String childId, HealthProfile p) async {
    calls.add('profile ${p.bloodType} ${p.allergies}');
    profile = p;
    return _card;
  }

  @override
  Future<HealthCard> addVaccine(String familyId, String childId, {required String name, DateTime? dueOn, DateTime? givenOn, String? note}) async {
    calls.add('vaccine $name ${givenOn != null ? 'given' : 'due'}');
    vaccines.add(Vaccine(id: 'v2', name: name, dueOn: dueOn, givenOn: givenOn));
    return _card;
  }

  @override
  Future<HealthCard> vaccineGiven(String familyId, String childId, String vaccineId) async {
    calls.add('given $vaccineId');
    final i = vaccines.indexWhere((v) => v.id == vaccineId);
    vaccines[i] = Vaccine(id: vaccineId, name: vaccines[i].name, dueOn: vaccines[i].dueOn, givenOn: DateTime(2026, 11, 23));
    return _card;
  }

  @override
  Future<HealthCard> deleteVaccine(String familyId, String childId, String vaccineId) async => _card;

  @override
  Future<HealthCard> addGrowth(String familyId, String childId, {double? heightCm, double? weightKg, double? headCm, DateTime? measuredOn}) async {
    calls.add('growth $heightCm $weightKg $headCm');
    growth.add(GrowthMeasurement(id: 'g2', measuredOn: DateTime(2026, 11, 23), heightCm: heightCm, weightKg: weightKg, headCm: headCm));
    return _card;
  }

  @override
  Future<HealthCard> deleteGrowth(String familyId, String childId, String measurementId) async => _card;

  @override
  Future<HealthCard> addAppointment(String familyId, String childId,
      {required String title, required DateTime startsAt, String? location, String? doctor, bool remind = true}) async {
    calls.add('appointment $title $doctor $remind');
    appointments.add(HealthAppointment(id: 'a1', eventId: 'e1', title: title, startsAt: startsAt, doctor: doctor));
    return _card;
  }

  @override
  Future<HealthCard> deleteAppointment(String familyId, String childId, String appointmentId) async => _card;
}

TextLine _t(String text, double left, double top) => TextLine(text, left: left, top: top, right: left + text.length * 14.0, bottom: top + 30);

/// A photographed Turkish vaccine card: each cell comes back as its own piece, a little crooked.
final _card = [
  _t('AŞI TAKVİMİ', 200, 10),
  _t('Doğum tarihi: 03.02.2025', 20, 60),
  _t('Hepatit B', 20, 120),
  _t('03.02.2025', 260, 122),
  _t('05.03.2025', 420, 118),
  _t('BCG', 20, 170),
  _t('04.04.2025', 260, 173),
  _t('5li Karma (DaBT-İPA-Hib)', 20, 220),
  _t('04.04.2025', 420, 221),
  _t('KPA', 20, 270),
  _t('4/6/25', 260, 268),
  _t('Kızamık-KKK', 20, 320),
  _t('03.02.2027', 260, 322),
  _t('Dr. imza / kaşe 12.05.2025', 20, 380),
];

Widget _app(_FakeHealth repo, {bool plus = true, Brightness brightness = Brightness.light, List<TextLine> lines = const []}) => ProviderScope(
      overrides: [
        meProvider.overrideWith((ref) async => _me),
        healthRepositoryProvider.overrideWithValue(repo),
        chatRealtimeProvider.overrideWithValue(NoChatRealtime()),
        familyProvider.overrideWith(
            (ref, id) async => const FamilyDetails(id: 'f1', name: 'Yılmaz', timeZoneId: 'Europe/Istanbul', members: [], children: [_ela])),
        planLimitsProvider.overrideWithValue(
            PlanLimits(maxAdults: 6, scansPerWeek: 0, scansPerMonth: 0, activeShareLinks: 0, remindersPerItem: 5, healthPhotos: plus)),
        healthPhotoPickerProvider.overrideWithValue((context, {required camera}) async => 'kart.jpg'),
        textReaderProvider.overrideWithValue((path) async => lines),
      ],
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
            GoRoute(path: '/', builder: (_, __) => const HealthScreen()),
            GoRoute(path: '/paywall', builder: (_, s) => Scaffold(body: Text('paywall ${s.uri.queryParameters['trigger']}'))),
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
  await family('Hally Lira', [
    for (final w in [400, 500, 600, 700, 800]) 'assets/fonts/HallyLira-$w.ttf'
  ]);
  await family('Bricolage Grotesque', ['assets/fonts/BricolageGrotesque-800.ttf']);
  await family('PhosphorLight', ['assets/fonts/PhosphorLight.ttf']);
  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  if (flutterRoot != null) {
    await family('MaterialIcons', ['$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf']);
  }
}

void main() {
  setUpAll(_loadFonts);

  test('pieces on the same line join left to right', () {
    expect(textRows([_t('B', 300, 102), _t('A', 10, 100), _t('C', 10, 160)]), ['A B', 'C']);
    expect(textRows(const []), isEmpty);
  });

  test('a vaccine card gives names with dates; birth date and signature lines are left out', () {
    final got = parseVaccineRows(textRows(_card), today: DateTime(2026, 12, 17));
    expect(got.map((g) => g.toString()), [
      'Hepatit B (1) 2025-02-03',
      'Hepatit B (2) 2025-03-05',
      'BCG 2025-04-04',
      'DaBT-İPA-Hib 2025-04-04',
      'KPA 2025-06-04',
      'KKK 2027-02-03',
    ]);
  });

  test('unknown names are kept as written; impossible dates are skipped', () {
    final got =
        parseVaccineRows(['1. Japon ensefaliti 12.03.2026', 'Grip 31.02.2026', 'Sarı humma 1/13/2026', '12.03.2026'], today: DateTime(2026, 12, 17));
    expect(got.map((g) => g.toString()), ['Japon ensefaliti 2026-03-12']);
  });

  test('result text is copied as read and kept short', () {
    expect(resultTextFromRows(['Hemoglobin 11,8 g/dL', '', 'Glukoz 88']), 'Hemoglobin 11,8 g/dL\nGlukoz 88');
    expect(resultTextFromRows(['x' * 600]).length, 500);
  });

  testWidgets('without Plus the button opens the paywall and reads nothing', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(_FakeHealth(), plus: false, lines: _card));
    await tester.pumpAndSettle();
    expect(find.text('Plus'), findsOneWidget);
    await tester.tap(find.byKey(const Key('health.readVaccines')));
    await tester.pumpAndSettle();
    expect(find.text('paywall health_photos'), findsOneWidget);
  });

  testWidgets('an empty read says so and offers nothing to add', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(_FakeHealth(), lines: [_t('Merhaba', 10, 10)]));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('health.readVaccines')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('photoRead.gallery')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('vaccineRead.none')), findsOneWidget);
    expect(find.byKey(const Key('vaccineRead.save')), findsNothing);
  });

  for (final b in Brightness.values) {
    final suffix = b == Brightness.dark ? '-koyu' : '';
    testWidgets('reads a vaccine card, the parent unticks one and adds the rest (${b.name})', (tester) async {
      _phone(tester);
      final repo = _FakeHealth();
      await tester.pumpWidget(_app(repo, lines: _card, brightness: b));
      await tester.pumpAndSettle();
      await _shot(tester, '1-saglik-karti$suffix');
      await tester.tap(find.byKey(const Key('health.readVaccines')));
      await tester.pumpAndSettle();
      await _shot(tester, '2-kamera-galeri$suffix');
      await tester.tap(find.byKey(const Key('photoRead.camera')));
      await tester.pumpAndSettle();
      expect(find.text('Aşı kartından okunanlar'), findsOneWidget);
      expect(find.text('Seçilenleri ekle (6)'), findsOneWidget);
      expect(find.text('Tarihi ileride: yapılacak olarak eklenir'), findsOneWidget);
      await _shot(tester, '3-okunanlar$suffix');

      await tester.tap(find.byKey(const Key('vaccineRead.check.2')));
      await tester.enterText(find.byKey(const Key('vaccineRead.name.4')), 'KPA (Pnömokok)');
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('vaccineRead.save')));
      await tester.tap(find.byKey(const Key('vaccineRead.save')));
      await tester.pumpAndSettle();
      expect(repo.calls, [
        'vaccine Hepatit B (1) given',
        'vaccine Hepatit B (2) given',
        'vaccine DaBT-İPA-Hib given',
        'vaccine KPA (Pnömokok) given',
        'vaccine KKK due',
      ]);
      expect(find.text('5 aşı eklendi'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
