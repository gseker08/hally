import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/expecting/pregnancy.dart';
import 'package:hally/features/expecting/pregnancy_checkups.dart';
import 'package:hally/features/billing/billing_repository.dart';
import 'package:hally/features/calendar_sync/calendar_sync.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/features/planning/calendar_screen.dart';
import 'package:hally/features/planning/planning_repository.dart';
import 'package:hally/features/health/photo_reading.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

const _members = [
  FamilyMember(userId: 'u1', displayName: 'Güler', role: 'Parent'),
  FamilyMember(userId: 'u2', displayName: 'Mert', role: 'Parent'),
];

const _family = FamilyDetails(
    id: 'f1', name: 'Yılmaz', timeZoneId: 'Europe/Istanbul', members: _members, children: [], caresForChildren: true, caresForElders: false);

Pregnancy _preg({bool mine = true, PregnancyView view = PregnancyView.full}) => Pregnancy(
      id: 'p1',
      view: view,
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
    );

DateTime _day(int days, int hour, [int minute = 0]) {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day + days, hour, minute);
}

List<PregnancyCheckup> _sample() => [
      PregnancyCheckup(
          id: 'c0',
          kind: CheckupKind.routine,
          title: 'Rutin kontrol',
          at: _day(-8, 11),
          doctor: 'Dr. Kaya',
          result: 'Her şey yolunda, tansiyon normal.'),
      PregnancyCheckup(
        id: 'c1',
        kind: CheckupKind.test,
        title: 'Şeker yükleme testi',
        at: _day(2, 9),
        doctor: 'Dr. Kaya',
        place: 'Merkez Hst.',
        remindMinutes: const [1440, 120],
        driverUserId: 'u2',
        questions: const [
          CheckupQuestion(id: 'q1', text: 'Testten önce ne kadar aç kalmalıyım?'),
          CheckupQuestion(id: 'q2', text: 'Demir ilacına devam mı?', done: true),
          CheckupQuestion(id: 'q3', text: 'Spor yapabilir miyim?'),
        ],
        createdByUserId: 'u1',
      ),
      PregnancyCheckup(id: 'c2', kind: CheckupKind.ultrasound, title: 'Ultrason (2. düzey)', at: _day(21, 14, 30), createdByUserId: 'u1'),
      PregnancyCheckup(id: 'c3', kind: CheckupKind.routine, title: 'Rutin kontrol', at: _day(31, 11), remindMinutes: const [1440], createdByUserId: 'u1'),
    ];

class _Repo implements PregnancyCheckupRepository {
  _Repo(this.items);

  List<PregnancyCheckup> items;
  CheckupDraft? created;
  final rides = <(String, bool)>[];
  final questions = <String>[];

  PregnancyCheckup _get(String id) => items.firstWhere((c) => c.id == id);

  @override
  Future<List<PregnancyCheckup>> list(String familyId, String pregnancyId) async => items;

  @override
  Future<PregnancyCheckup> create(String familyId, String pregnancyId, CheckupDraft draft) async {
    created = draft;
    final c = PregnancyCheckup(id: 'n${items.length}', kind: draft.kind, title: draft.title, at: draft.at, remindMinutes: draft.remindMinutes);
    items = [...items, c];
    return c;
  }

  @override
  Future<PregnancyCheckup> update(String familyId, String pregnancyId, String checkupId, CheckupDraft draft) async => _get(checkupId);

  @override
  Future<void> delete(String familyId, String pregnancyId, String checkupId) async => items = items.where((c) => c.id != checkupId).toList();

  @override
  Future<PregnancyCheckup> ride(String familyId, String pregnancyId, String checkupId, {required bool take}) async {
    rides.add((checkupId, take));
    return _get(checkupId);
  }

  @override
  Future<PregnancyCheckup> setResult(String familyId, String pregnancyId, String checkupId, String? result) async => _get(checkupId);

  @override
  Future<PregnancyCheckup> addQuestion(String familyId, String pregnancyId, String checkupId, String text) async {
    questions.add(text);
    return _get(checkupId);
  }

  @override
  Future<PregnancyCheckup> setQuestionDone(String familyId, String pregnancyId, String checkupId, String questionId, bool done) async =>
      _get(checkupId);

  @override
  Future<PregnancyCheckup> deleteQuestion(String familyId, String pregnancyId, String checkupId, String questionId) async => _get(checkupId);
}

class _Pregnancies implements PregnancyRepository {
  _Pregnancies(this.items);

  final List<Pregnancy> items;

  @override
  Future<List<Pregnancy>> list(String familyId, {bool archived = false}) async => items;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Phone implements PhoneCalendarGateway {
  var access_ = CalendarAccess.notDetermined;
  final cals = <PhoneCalendar>[];
  final titles = <String>[];

  @override
  Future<CalendarAccess> access() async => access_;

  @override
  Future<bool> requestAccess() async {
    access_ = CalendarAccess.granted;
    return true;
  }

  @override
  Future<List<PhoneCalendar>> calendars() async => List.of(cals);

  @override
  Future<String> createCalendar(String name, String colorHex) async {
    cals.add(PhoneCalendar(id: 'hally', name: name, provider: CalendarProvider.other, colorHex: colorHex));
    return 'hally';
  }

  @override
  Future<String> createEvent(String calendarId, {required String title, required DateTime start, required DateTime end, required bool allDay, String? location}) async {
    titles.add(title);
    return 'ev${titles.length}';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Planning implements PlanningRepository {
  @override
  Future<List<EventItem>> events(String familyId, DateTime from, DateTime to) async {
    final n = DateTime.now();
    return [EventItem(id: 'e1', title: 'Piyano dersi', startsAt: DateTime(n.year, n.month, n.day, 17), allDay: false)];
  }

  @override
  Future<List<TaskItem>> tasks(String familyId, {required String state}) async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Storage implements CalendarSyncStorage {
  CalendarSyncSettings? value = const CalendarSyncSettings(familyId: 'f1');

  @override
  Future<CalendarSyncSettings?> read() async => value;

  @override
  Future<void> write(CalendarSyncSettings settings) async => value = settings;
}

Future<ProviderContainer> _container(_Repo repo,
    {bool mine = true, String me = 'u1', PregnancyView view = PregnancyView.full, List<Override> extra = const []}) async {
  final c = ProviderContainer(overrides: [
    ...extra,
    meProvider.overrideWith((ref) async => Me(id: me, displayName: me == 'u1' ? 'Güler' : 'Mert', locale: 'tr', families: const [FamilyRef(id: 'f1', name: 'Yılmaz')])),
    familyProvider.overrideWith((ref, id) async => _family),
    pregnancyRepositoryProvider.overrideWithValue(_Pregnancies([_preg(mine: mine, view: view)])),
    pregnancyCheckupRepositoryProvider.overrideWithValue(repo),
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

  test('a check-up reads the server answer; reminders read as words', () async {
    final c = PregnancyCheckup.fromJson(const {
      'id': 'c',
      'kind': 'Ultrasound',
      'title': 'Ultrason',
      'at': '2027-01-05T11:30:00Z',
      'remindMinutes': [1440, 120],
      'questions': [
        {'id': 'q', 'text': 'Cinsiyet?', 'done': false}
      ],
    });
    expect(c.kind, CheckupKind.ultrasound);
    expect(c.questions.single.text, 'Cinsiyet?');
    final l10n = await AppLocalizations.delegate.load(const Locale('tr'));
    expect(checkupRemindersText(l10n, c.remindMinutes), '1 gün önce + 2 sa önce');
  });

  testWidgets('upcoming, past and results; she sees who takes her', (tester) async {
    _phone(tester);
    final c = await _container(_Repo(_sample()));
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, const PregnancyCheckupsScreen(familyId: 'f1', pregnancyId: 'p1')));
    await tester.pumpAndSettle();
    expect(find.text('Şeker yükleme testi'), findsOneWidget);
    expect(find.text('Mert götürüyor'), findsOneWidget);
    expect(find.text('Sorular (3)'), findsOneWidget);
    expect(find.text('Kim götürecek: henüz kimse'), findsNWidgets(2));
    expect(find.byKey(const Key('checkups.take.c2')), findsNothing, reason: 'she does not take herself');
    await tester.scrollUntilVisible(find.byKey(const Key('checkups.noAdvice')), 300, scrollable: find.byType(Scrollable).first);
    expect(find.byKey(const Key('checkups.noAdvice')), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Sonuçlar'), -300, scrollable: find.byType(Scrollable).first);

    await tester.tap(find.text('Sonuçlar'));
    await tester.pumpAndSettle();
    expect(find.text('Sonuç: Her şey yolunda, tansiyon normal.'), findsOneWidget);
    expect(find.text('Şeker yükleme testi'), findsNothing);
  });

  testWidgets('her partner says "Ben götürürüm"', (tester) async {
    _phone(tester);
    final repo = _Repo(_sample());
    final c = await _container(repo, mine: false, me: 'u2');
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, const PregnancyCheckupsScreen(familyId: 'f1', pregnancyId: 'p1')));
    await tester.pumpAndSettle();
    expect(find.text('Sen götürüyorsun'), findsOneWidget);
    await tester.tap(find.byKey(const Key('checkups.take.c2')));
    await tester.pumpAndSettle();
    expect(repo.rides, [('c2', true)]);
  });

  testWidgets('adding a check-up: the kind names it, two reminders by default', (tester) async {
    _phone(tester);
    final repo = _Repo([]);
    final c = await _container(repo);
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, const PregnancyCheckupsScreen(familyId: 'f1', pregnancyId: 'p1')));
    await tester.pumpAndSettle();
    expect(find.text('Yaklaşan kontrol yok'), findsOneWidget);
    await tester.tap(find.byKey(const Key('checkups.add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('checkupForm.kind.Test')));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(find.byKey(const Key('checkupForm.save'))).onPressed, isNull, reason: 'no day and time yet');
    await tester.tap(find.byKey(const Key('checkupForm.day')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tamam'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('checkupForm.time')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('timePicker.done')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('checkupForm.save')));
    await tester.tap(find.byKey(const Key('checkupForm.save')));
    await tester.pumpAndSettle();
    expect(repo.created?.title, 'Test');
    expect(repo.created?.kind, CheckupKind.test);
    expect(repo.created?.remindMinutes, [1440, 120]);
  });

  testWidgets('the sheet keeps "Doktora soracaklarım"', (tester) async {
    _phone(tester);
    final repo = _Repo(_sample());
    final c = await _container(repo);
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, const PregnancyCheckupsScreen(familyId: 'f1', pregnancyId: 'p1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Şeker yükleme testi'));
    await tester.pumpAndSettle();
    expect(find.text('Doktora soracaklarım'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('checkupSheet.questionField')), 'Ne zaman sonuç çıkar?');
    await tester.tap(find.byKey(const Key('checkupSheet.addQuestion')));
    await tester.pumpAndSettle();
    expect(repo.questions, ['Ne zaman sonuç çıkar?']);
  });

  for (final b in Brightness.values) {
    testWidgets('the family calendar shows the check-up to those who see it in full (${b.name})', (tester) async {
      _phone(tester);
      final today = [..._sample(), PregnancyCheckup(id: 'c9', kind: CheckupKind.test, title: 'Kan tahlili', at: _day(0, 9, 30), driverUserId: 'u2')];
      final c = await _container(_Repo(today), mine: false, me: 'u2', extra: [planningRepositoryProvider.overrideWithValue(_Planning())]);
      addTearDown(c.dispose);
      await tester.pumpWidget(_app(c, const CalendarScreen(), brightness: b));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('calendar.checkup.c9')), findsOneWidget);
      expect(find.text('09:30 · Gebelik kontrolü · Fıstık · Sen götürüyorsun'), findsOneWidget);
      expect(find.text('Piyano dersi'), findsOneWidget);
      await _shot(tester, '10-takvimde-kontrol${b == Brightness.dark ? '-koyu' : ''}');
      await tester.tap(find.byKey(const Key('calendar.checkup.c9')));
      await tester.pumpAndSettle();
      expect(find.text('Doktora soracaklarım'), findsOneWidget);
    });
  }

  testWidgets('a countdown viewer never sees check-ups on the calendar', (tester) async {
    _phone(tester);
    final c = await _container(_Repo([PregnancyCheckup(id: 'c9', kind: CheckupKind.test, title: 'Kan tahlili', at: _day(0, 9, 30))]),
        mine: false, me: 'u2', view: PregnancyView.countdown, extra: [planningRepositoryProvider.overrideWithValue(_Planning())]);
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, const CalendarScreen()));
    await tester.pumpAndSettle();
    expect(find.text('Piyano dersi'), findsOneWidget);
    expect(find.byKey(const Key('calendar.checkup.c9')), findsNothing);
  });

  for (final plus in [true, false]) {
    testWidgets('"Telefon takvimime ekle" puts the check-ups in the phone calendar (plus: $plus)', (tester) async {
      _phone(tester);
      final phone = _Phone();
      final storage = _Storage();
      final c = await _container(_Repo(_sample()), extra: [
        phoneCalendarGatewayProvider.overrideWithValue(phone),
        calendarSyncStorageProvider.overrideWithValue(storage),
        entitlementProvider.overrideWith((ref) async => null),
        planLimitsProvider.overrideWithValue(PlanLimits(maxAdults: 6, scansPerWeek: 0, scansPerMonth: 0, activeShareLinks: 0, remindersPerItem: 5, calendarSync: plus)),
      ]);
      addTearDown(c.dispose);
      await tester.pumpWidget(_app(c, const PregnancyCheckupsScreen(familyId: 'f1', pregnancyId: 'p1')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.byKey(const Key('checkups.noAdvice')), 300, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      if (!plus) {
        expect(find.text('Plus'), findsOneWidget);
        await tester.tap(find.byKey(const Key('checkups.calendarSwitch')));
        await tester.pumpAndSettle();
        expect(find.text('paywall calendar_sync'), findsOneWidget);
        expect(phone.titles, isEmpty);
        return;
      }
      await _shot(tester, '8-takvime-ekle');
      await tester.tap(find.byKey(const Key('checkups.calendarSwitch')));
      await tester.pumpAndSettle();
      expect(storage.value!.exportCheckups, isTrue);
      expect(storage.value!.exportEnabled, isFalse, reason: 'family events are not switched on with it');
      expect(phone.titles, containsAll(['Şeker yükleme testi', 'Ultrason (2. düzey)']));
      expect(find.text('Kontroller telefon takvimine eklendi'), findsOneWidget);
      await _shot(tester, '9-takvime-eklendi');
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
    });
  }

  for (final b in Brightness.values) {
    testWidgets('"Fotoğraftan oku" puts the text read on the phone into the result (${b.name})', (tester) async {
      _phone(tester);
      final c = await _container(_Repo(_sample()), extra: [
        healthPhotoPickerProvider.overrideWithValue((context, {required camera}) async => 'sonuc.jpg'),
        textReaderProvider.overrideWithValue((path) async => const [
              TextLine('Hemoglobin', left: 10, top: 10, right: 200, bottom: 40),
              TextLine('11,8 g/dL', left: 260, top: 12, right: 380, bottom: 40),
              TextLine('(11,5 - 15,5)', left: 420, top: 11, right: 600, bottom: 41),
              TextLine('Glukoz (AKŞ)', left: 10, top: 60, right: 200, bottom: 90),
              TextLine('88 mg/dL', left: 260, top: 61, right: 380, bottom: 90),
            ]),
      ]);
      addTearDown(c.dispose);
      await tester.pumpWidget(_app(c, const PregnancyCheckupsScreen(familyId: 'f1', pregnancyId: 'p1'), brightness: b));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sonuçlar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rutin kontrol'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('checkupSheet.readPhoto')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('checkupSheet.readPhoto')));
      await tester.pumpAndSettle();
      expect(find.textContaining('fotoğraf hiçbir yere gönderilmez'), findsOneWidget);
      await _shot(tester, '6-fotograftan-oku${b == Brightness.dark ? '-koyu' : ''}');
      await tester.tap(find.byKey(const Key('photoRead.camera')));
      await tester.pumpAndSettle();
      final field = tester.widget<TextField>(find.byKey(const Key('checkupSheet.result')));
      expect(field.controller!.text, 'Her şey yolunda, tansiyon normal.\nHemoglobin 11,8 g/dL (11,5 - 15,5)\nGlukoz (AKŞ) 88 mg/dL');
      expect(find.textContaining('Hally yorum yapmaz'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('checkupSheet.result')));
      await tester.pumpAndSettle();
      await _shot(tester, '7-okunan-sonuc${b == Brightness.dark ? '-koyu' : ''}');
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
    });

    final suffix = b == Brightness.dark ? '-koyu' : '';
    testWidgets('check-up screens render in ${b.name} mode', (tester) async {
      _phone(tester);
      final c = await _container(_Repo(_sample()));
      addTearDown(c.dispose);
      await tester.pumpWidget(_app(c, const PregnancyCheckupsScreen(familyId: 'f1', pregnancyId: 'p1'), brightness: b));
      await tester.pumpAndSettle();
      await _shot(tester, '1-kontroller$suffix');

      await tester.tap(find.text('Şeker yükleme testi'));
      await tester.pumpAndSettle();
      await _shot(tester, '2-kontrol-ayrinti$suffix');
      Navigator.of(tester.element(find.byKey(const Key('checkupSheet.questionField')))).pop();
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('checkups.add')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('checkupForm.kind.Ultrasound')));
      await tester.enterText(find.byKey(const Key('checkupForm.doctor')), 'Dr. Kaya');
      await tester.pumpAndSettle();
      await _shot(tester, '3-kontrol-ekle$suffix');
      await tester.tap(find.byKey(const Key('checkupForm.time')));
      await tester.pumpAndSettle();
      await _shot(tester, '3-kontrol-saati$suffix');
      Navigator.of(tester.element(find.byKey(const Key('timePicker.done')))).pop();
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.byKey(const Key('checkupForm.save')))).pop();
      await tester.pumpAndSettle();

      await tester.tap(find.text('Sonuçlar'));
      await tester.pumpAndSettle();
      await _shot(tester, '4-sonuclar$suffix');

      final partner = await _container(_Repo(_sample()), mine: false, me: 'u2');
      addTearDown(partner.dispose);
      await tester.pumpWidget(_app(partner, const PregnancyCheckupsScreen(familyId: 'f1', pregnancyId: 'p1'), brightness: b));
      await tester.pumpAndSettle();
      await _shot(tester, '5-es-tarafi$suffix');
    });
  }
}
