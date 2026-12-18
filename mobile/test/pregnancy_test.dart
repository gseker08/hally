import 'dart:convert';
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
import 'package:hally/features/elder/elder_screens.dart';
import 'package:hally/features/expecting/pregnancy.dart';
import 'package:hally/features/expecting/pregnancy_help.dart';
import 'package:hally/features/expecting/pregnancy_screens.dart';
import 'package:hally/features/expecting/pregnancy_week_content.dart';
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
    id: 'f1', name: 'Yılmaz', timeZoneId: 'Europe/Istanbul', members: _members, children: [_ayten, _ela], caresForChildren: true, caresForElders: true);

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

Pregnancy _twins() => Pregnancy(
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
      babyCount: 2,
      nicknames: const ['Fıstık', 'Badem'],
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

class _FakeRepo implements PregnancyRepository {
  _FakeRepo(this.items);

  List<Pregnancy> items;
  Map<String, PregnancyView>? sharedWith;
  bool? sharedChildren;
  ({DateTime due, bool consent, String? nickname, int babyCount, List<String?>? nicknames})? created;
  List<BornBaby>? bornBabies;

  @override
  Future<List<Pregnancy>> list(String familyId, {bool archived = false}) async => items;

  @override
  Future<Pregnancy> create(String familyId,
      {String? nickname, required DateTime dueDate, required bool consent, int babyCount = 1, List<String?>? nicknames}) async {
    created = (due: dueDate, consent: consent, nickname: nickname, babyCount: babyCount, nicknames: nicknames);
    final p = _mine(sharing: const {});
    items = [p];
    return p;
  }

  @override
  Future<Pregnancy> update(String familyId, String id, {String? nickname, required DateTime dueDate, int? babyCount, List<String?>? nicknames}) async =>
      items.first;

  @override
  Future<Pregnancy> share(String familyId, String id, {required Map<String, PregnancyView> viewers, required bool showToChildren}) async {
    sharedWith = viewers;
    sharedChildren = showToChildren;
    return items.first;
  }

  @override
  Future<ChildProfile> born(String familyId, String id,
          {required String firstName, required DateTime bornOn, double? weightKg, bool keepRecords = true, bool healthConsent = false}) async =>
      ChildProfile(id: 'b1', firstName: firstName, birthYear: bornOn.year, color: 'peach');

  @override
  Future<List<ChildProfile>> bornMany(String familyId, String id,
      {required List<BornBaby> babies, required DateTime bornOn, bool keepRecords = true, bool healthConsent = false}) async {
    bornBabies = babies;
    return [for (final (i, b) in babies.indexed) ChildProfile(id: 'b$i', firstName: b.firstName, birthYear: bornOn.year, color: 'peach')];
  }

  @override
  Future<void> delete(String familyId, String id) async => items = [];

  bool? closedKeeping;

  @override
  Future<void> close(String familyId, String id, {required bool keepRecords}) async {
    closedKeeping = keepRecords;
    items = [];
  }
}

List<Override> _overrides(MemoryCareProfileStore store, _FakeRepo repo, {FamilyDetails family = _family}) => [
      meProvider.overrideWith((ref) async => _me),
      familyProvider.overrideWith((ref, id) async => family),
      careProfileStoreProvider.overrideWithValue(store),
      pregnancyRepositoryProvider.overrideWithValue(repo),
      todayProvider.overrideWith((ref, id) async => _today),
      focusProvider.overrideWith((ref, id) async => const FocusSettings(areas: [FocusArea.school], setupDone: true)),
      chatRealtimeProvider.overrideWithValue(NoChatRealtime()),
      chatListProvider.overrideWith((ref, id) async => const ChatList(chats: [], totalUnread: 0)),
      inboxProvider.overrideWith((ref) async => const Inbox(unread: 0, items: [])),
      pregnancyHelpRepositoryProvider.overrideWithValue(_NoHelp()),
    ];

class _NoHelp implements PregnancyHelpRepository {
  @override
  Future<List<PregnancyHelpItem>> list(String familyId, String pregnancyId) async => const [];

  @override
  Future<PregnancyFeeling> feeling(String familyId, String pregnancyId) async => const PregnancyFeeling();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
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

  await family('Figtree', [for (final w in [400, 500, 600, 700, 800]) 'assets/fonts/Figtree-$w.ttf']);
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

  test('due date and weeks are plain arithmetic', () {
    expect(dueDateFromLastPeriod(DateTime(2026, 7, 1)), DateTime(2027, 4, 7));
    expect(pregnancyWeekOn(DateTime(2027, 4, 7), DateTime(2026, 7, 1)), 0);
    expect(pregnancyWeekOn(DateTime(2027, 4, 7), DateTime(2026, 12, 16)), 24);
    expect(pregnancyWeekOn(DateTime(2027, 4, 7), DateTime(2026, 12, 15)), 23);
    expect(trimesterOfWeek(13), 1);
    expect(trimesterOfWeek(14), 2);
    expect(trimesterOfWeek(28), 3);
  });

  test('a countdown viewer gets no profile; the date never reaches them', () async {
    final countdown = Pregnancy.fromJson(const {
      'id': 'p9',
      'view': 'Countdown',
      'mine': false,
      'carrierUserId': 'u2',
      'carrierName': 'Mert',
      'dueMonth': '2027-04',
      'daysLeft': 112,
    });
    expect(countdown.dueDate, isNull);
    expect(countdown.week, isNull);
    final c = ProviderContainer(overrides: _overrides(MemoryCareProfileStore(), _FakeRepo([countdown])));
    addTearDown(c.dispose);
    await c.read(pregnanciesProvider('f1').future);
    expect(c.read(pregnancyProfilesProvider('f1')), isEmpty);
    expect(c.read(myPregnancyProvider('f1')), isNull);
  });

  test('picking "Bebeğimiz" shows the pregnancy, not a relative, and only untagged family items', () async {
    final store = MemoryCareProfileStore();
    final c = ProviderContainer(overrides: _overrides(store, _FakeRepo([_mine()])));
    addTearDown(c.dispose);
    await c.read(familyProvider('f1').future);
    await c.read(pregnanciesProvider('f1').future);
    expect(c.read(activePregnancyProvider('f1')), isNull, reason: 'a family with children opens on the children');
    expect(c.read(myPregnancyProvider('f1'))?.id, 'p1');

    c.read(careProfileProvider.notifier).select('p1');
    expect(c.read(activePregnancyProvider('f1'))?.nickname, 'Fıstık');
    expect(c.read(activeElderProvider('f1')), isNull);
    expect(store.elderId, 'p1');
  });

  test('a family with no children or relatives opens on the pregnancy', () async {
    const empty = FamilyDetails(id: 'f1', name: 'Yılmaz', timeZoneId: 'Europe/Istanbul', members: _members, children: []);
    final c = ProviderContainer(overrides: _overrides(MemoryCareProfileStore(), _FakeRepo([_mine()]), family: empty));
    addTearDown(c.dispose);
    await c.read(familyProvider('f1').future);
    await c.read(pregnanciesProvider('f1').future);
    expect(c.read(activePregnancyProvider('f1'))?.id, 'p1');
    expect(showsCareSwitcher(empty, 1), isFalse, reason: 'one profile needs no switcher');
    expect(showsCareSwitcher(const FamilyDetails(id: 'f1', name: 'Y', timeZoneId: 'Europe/Istanbul', members: [], children: [_ela]), 1), isTrue);
  });

  testWidgets('the switcher lists "Bebeğimiz" next to the children and Annem', (tester) async {
    _phone(tester);
    final store = MemoryCareProfileStore();
    final c = ProviderContainer(overrides: _overrides(store, _FakeRepo([_mine()])));
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, const Scaffold(body: SafeArea(child: CareProfilePill(familyId: 'f1')))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('careProfile.pill')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('careProfile.pregnancy.p1')), findsOneWidget);
    expect(find.text('Fıstık'), findsOneWidget);
    expect(find.byKey(const Key('careProfile.addPregnancy')), findsNothing, reason: 'she already has one');
    await tester.tap(find.byKey(const Key('careProfile.pregnancy.p1')));
    await tester.pumpAndSettle();
    expect(store.elderId, 'p1');
  });

  testWidgets('Bebeğimiz Today: countdown, week, untagged tasks, no medical advice', (tester) async {
    _phone(tester);
    final store = MemoryCareProfileStore('p1');
    final c = ProviderContainer(overrides: _overrides(store, _FakeRepo([_mine()])));
    addTearDown(c.dispose);
    await c.read(familyProvider('f1').future);
    await c.read(pregnanciesProvider('f1').future);
    await tester.pumpWidget(_app(c, PregnancyTodayScreen(familyId: 'f1', pregnancy: _mine())));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pregnancy.hero')), findsOneWidget);
    expect(find.text('112'), findsOneWidget);
    expect(find.textContaining('24. hafta'), findsWidgets);
    expect(find.byKey(const Key('pregnancyToday.feeling')), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const Key('pregnancyToday.shortcut.kicks')), 200);
    expect(find.byKey(const Key('pregnancyToday.shortcut.kicks')), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Ekmek al'), 200);
    expect(find.text('Ekmek al'), findsOneWidget);
    expect(find.text('Ela okul formu'), findsNothing);
    expect(find.text('Annemin reçetesini al'), findsNothing);
    await tester.scrollUntilVisible(find.byKey(const Key('pregnancy.noMedical')), 200);
    expect(find.byKey(const Key('pregnancy.noMedical')), findsOneWidget);
  });

  testWidgets('the add sheet needs consent and turns a last period into a due date', (tester) async {
    _phone(tester);
    final repo = _FakeRepo([]);
    final c = ProviderContainer(overrides: _overrides(MemoryCareProfileStore(), repo));
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(
        c,
        Consumer(
            builder: (context, ref, _) => Scaffold(
                body: Center(
                    child: TextButton(
                        key: const Key('open'), onPressed: () => showPregnancySheet(context, ref, familyId: 'f1'), child: const Text('open')))))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pregnancy.ownNote')), findsOneWidget);
    expect(find.textContaining('Kim bekliyor'), findsNothing, reason: 'no picker for someone else');
    await tester.enterText(find.byKey(const Key('pregnancy.nickname')), 'Fıstık');
    await tester.ensureVisible(find.byKey(const Key('pregnancy.save')));
    await tester.tap(find.byKey(const Key('pregnancy.save')));
    await tester.pumpAndSettle();
    expect(repo.created, isNull, reason: 'no date and no consent yet');
  });

  testWidgets('sharing: a caregiver can get the countdown but never everything', (tester) async {
    _phone(tester);
    final repo = _FakeRepo([_mine()]);
    final c = ProviderContainer(overrides: _overrides(MemoryCareProfileStore(), repo));
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, const PregnancySharingScreen(familyId: 'f1', pregnancyId: 'p1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pregnancySharing.member.u1')), findsNothing, reason: 'not herself');
    expect(find.byKey(const Key('pregnancySharing.member.u2')), findsOneWidget);
    expect(find.byKey(const Key('pregnancySharing.member.u3')), findsOneWidget);
    final selin = find.byKey(const Key('pregnancySharing.view.u3'));
    expect(find.descendant(of: selin, matching: find.text('Her şey')), findsNothing);
    await tester.tap(find.descendant(of: selin, matching: find.text('Geri sayım')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('pregnancySharing.save')), 200);
    await tester.tap(find.byKey(const Key('pregnancySharing.save')));
    await tester.pumpAndSettle();
    expect(repo.sharedWith, {'u2': PregnancyView.full, 'u3': PregnancyView.countdown});
    expect(repo.sharedChildren, isFalse);
  });

  test('every language has weeks 4–42, each with a size and two lines for the baby and for her', () {
    for (final lang in pregnancyWeekLanguages) {
      final raw = jsonDecode(File('assets/pregnancy/weeks_$lang.json').readAsStringSync()) as Map<String, dynamic>;
      final weeks = raw['weeks'] as Map<String, dynamic>;
      expect(weeks.keys.map(int.parse).toSet(), {for (var w = 4; w <= 42; w++) w}, reason: lang);
      for (final e in weeks.entries) {
        final c = PregnancyWeekContent.fromJson(int.parse(e.key), e.value as Map<String, dynamic>);
        expect(c.size, isNotEmpty, reason: '$lang ${e.key}');
        expect(c.baby, hasLength(2), reason: '$lang ${e.key}');
        expect(c.mother, hasLength(2), reason: '$lang ${e.key}');
        expect([...c.baby, ...c.mother].every((t) => t.trim().isNotEmpty), isTrue, reason: '$lang ${e.key}');
      }
    }
  });

  test('the week the doctor told counts back to a due date', () {
    final today = DateTime(2026, 12, 18);
    expect(dueDateFromWeek(24, 3, today), DateTime(2027, 4, 6));
    expect(pregnancyWeekOn(dueDateFromWeek(24, 3, today), today), 24);
    expect(pregnancyWeekOn(dueDateFromWeek(8, 0, today), today), 8);
  });

  testWidgets('someone who starts mid-pregnancy can give the week instead of a date', (tester) async {
    _phone(tester);
    final repo = _FakeRepo([]);
    final c = ProviderContainer(overrides: _overrides(MemoryCareProfileStore(), repo));
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(
        c,
        Consumer(
            builder: (context, ref, _) => Scaffold(
                body: Center(
                    child: TextButton(
                        key: const Key('open'), onPressed: () => showPregnancySheet(context, ref, familyId: 'f1'), child: const Text('open')))))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('pregnancy.dateMode.week')));
    await tester.tap(find.byKey(const Key('pregnancy.dateMode.week')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pregnancy.date')), findsNothing);
    await tester.ensureVisible(find.byKey(const Key('pregnancy.week')));
    await tester.tap(find.byKey(const Key('pregnancy.week')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('6. hafta').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pregnancy.computed')), findsOneWidget);
    expect(find.textContaining('6. hafta'), findsWidgets);
    await tester.ensureVisible(find.byKey(const Key('pregnancy.consent')));
    await tester.tap(find.byKey(const Key('pregnancy.consent')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('pregnancy.save')));
    await tester.tap(find.byKey(const Key('pregnancy.save')));
    await tester.pumpAndSettle();
    expect(repo.created, isNotNull);
    expect(pregnancyWeekOn(repo.created!.due, DateTime.now()), 6);
  });

  testWidgets('a date already given turns into the same week', (tester) async {
    _phone(tester);
    final draft = PregnancyDraft(dueDate: dueDateFromWeek(25, 2, DateTime.now()));
    final c = ProviderContainer(overrides: _overrides(MemoryCareProfileStore(), _FakeRepo([])));
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(
        c,
        Scaffold(
            body: SingleChildScrollView(
                child: StatefulBuilder(builder: (_, set) => PregnancyFields(draft: draft, askConsent: false, onChanged: () => set(() {})))))));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('pregnancy.dateMode.week')));
    await tester.tap(find.byKey(const Key('pregnancy.dateMode.week')));
    await tester.pumpAndSettle();
    expect(draft.week, 25);
    expect(draft.weekDay, 2);
    expect(find.text('25. hafta'), findsOneWidget);
  });

  testWidgets('opened by a link, a countdown viewer sees the countdown and the sharing page explains itself', (tester) async {
    _phone(tester);
    final countdown = Pregnancy.fromJson(const {
      'id': 'p9',
      'view': 'Countdown',
      'mine': false,
      'carrierUserId': 'u2',
      'carrierName': 'Mert',
      'dueMonth': '2027-04',
      'daysLeft': 112,
    });
    final c = ProviderContainer(overrides: _overrides(MemoryCareProfileStore(), _FakeRepo([countdown])));
    addTearDown(c.dispose);
    await c.read(pregnanciesProvider('f1').future);
    await tester.pumpWidget(_app(c, const PregnancyWeeksScreen(familyId: 'f1', pregnancyId: 'p9')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pregnancyWeeks.notShared')), findsOneWidget);
    expect(find.byKey(const Key('pregnancyCountdown.days')), findsOneWidget);
    expect(find.text('0. hafta'), findsNothing);
    await tester.pumpWidget(_app(c, const PregnancySharingScreen(familyId: 'f1', pregnancyId: 'p9')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pregnancySharing.notMine')), findsOneWidget);
  });

  testWidgets('"Hafta hafta" shows the week card; her partner reads the second part by her name', (tester) async {
    _phone(tester);
    final c = ProviderContainer(overrides: [
      ..._overrides(MemoryCareProfileStore(), _FakeRepo([_mine()])),
      pregnancyWeekContentProvider.overrideWith((ref, lang) async => {
            24: const PregnancyWeekContent(week: 24, emoji: '🌽', size: 'Bir mısır koçanı kadar', lengthCm: 30, weightG: 600,
                baby: ['Seslere tepki veriyor.', 'Uyku düzeni belirginleşiyor.'], mother: ['Mide yanması olabilir.', 'Şeker testi yaklaşıyor.']),
          }),
    ]);
    addTearDown(c.dispose);
    await c.read(pregnanciesProvider('f1').future);
    await tester.pumpWidget(_app(c, const Scaffold(body: SingleChildScrollView(child: PregnancyWeekCards(week: 24)))));
    await tester.pumpAndSettle();
    expect(find.text('Bir mısır koçanı kadar'), findsOneWidget);
    expect(find.text('~30 cm · ~600 g (ortalama)'), findsOneWidget);
    expect(find.text('Bu hafta bebeğinde'), findsOneWidget);
    expect(find.text('Bu hafta sende'), findsOneWidget);
    expect(find.text('Mide yanması olabilir.'), findsOneWidget);
    expect(find.byKey(const Key('pregnancyWeeks.source')), findsOneWidget);

    await tester.pumpWidget(_app(c, const Scaffold(body: SingleChildScrollView(child: PregnancyWeekCards(week: 24, carrierName: 'Güler')))));
    await tester.pumpAndSettle();
    expect(find.text('Güler için bu hafta'), findsOneWidget);
  });

  test('twins: names joined, unnamed babies fall back to "İkizlerimiz"', () async {
    final l10n = await AppLocalizations.delegate.load(const Locale('tr'));
    expect(pregnancyName(l10n, _twins()), 'Fıstık ve Badem');
    expect(pregnancyHeroLabel(l10n, _twins()), 'Fıstık ve Badem · İkizlerimiz yolda');
    final unnamed = Pregnancy.fromJson(const {
      'id': 'p2',
      'view': 'Full',
      'mine': true,
      'carrierUserId': 'u1',
      'dueMonth': '2027-04',
      'daysLeft': 100,
      'babyCount': 3,
      'nicknames': ['Fıstık', null, null],
    });
    expect(pregnancyName(l10n, unnamed), 'Üçüzlerimiz');
    expect(pregnancyHeroLabel(l10n, unnamed), 'Üçüzlerimiz yolda');
    expect(pregnancyBabyName(l10n, unnamed, 1), '2. bebek');
    // An old server answer without "nicknames" is one baby.
    final old = Pregnancy.fromJson(const {'id': 'p3', 'view': 'Full', 'carrierUserId': 'u1', 'nickname': 'Minik', 'daysLeft': 3});
    expect(old.babyCount, 1);
    expect(pregnancyName(l10n, old), 'Minik');
  });

  testWidgets('twins: the add sheet asks how many and a nickname for each', (tester) async {
    _phone(tester);
    final repo = _FakeRepo([]);
    final c = ProviderContainer(overrides: _overrides(MemoryCareProfileStore(), repo));
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(
        c,
        Consumer(
            builder: (context, ref, _) => Scaffold(
                body: Center(
                    child: TextButton(
                        key: const Key('open'), onPressed: () => showPregnancySheet(context, ref, familyId: 'f1'), child: const Text('open')))))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pregnancy.nickname.1')), findsNothing);
    await tester.tap(find.text('2 · İkiz'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('pregnancy.nickname')), 'Fıstık');
    await tester.enterText(find.byKey(const Key('pregnancy.nickname.1')), 'Badem');
    expect(find.byKey(const Key('pregnancy.multipleNote')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('pregnancy.date')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pregnancy.date')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tamam'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('pregnancy.consent')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pregnancy.consent')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('pregnancy.save')));
    await tester.tap(find.byKey(const Key('pregnancy.save')));
    await tester.pumpAndSettle();
    expect(repo.created?.babyCount, 2);
    expect(repo.created?.nicknames, ['Fıstık', 'Badem']);
  });

  testWidgets('twins: Today shows both, the born form makes a child each', (tester) async {
    _phone(tester);
    final repo = _FakeRepo([_twins()]);
    final c = ProviderContainer(overrides: _overrides(MemoryCareProfileStore('p1'), repo));
    addTearDown(c.dispose);
    await c.read(familyProvider('f1').future);
    await c.read(pregnanciesProvider('f1').future);
    await tester.pumpWidget(_app(c, PregnancyTodayScreen(familyId: 'f1', pregnancy: _twins())));
    await tester.pumpAndSettle();
    expect(find.text('Fıstık ve Badem · İkizlerimiz yolda'), findsOneWidget);
    expect(find.byKey(const Key('pregnancy.baby.1')), findsOneWidget);

    await tester.pumpWidget(_app(
        c,
        Consumer(
            builder: (context, ref, _) => Scaffold(
                body: Center(
                    child: TextButton(
                        key: const Key('born'),
                        onPressed: () => showPregnancyBornSheet(context, ref, familyId: 'f1', pregnancy: _twins()),
                        child: const Text('born')))))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('born')));
    await tester.pumpAndSettle();
    expect(find.text('Hoş geldiniz bebeklerim'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('pregnancyBorn.name')), 'Defne');
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(find.byKey(const Key('pregnancyBorn.save'))).onPressed, isNull, reason: 'each baby needs a name');
    await tester.enterText(find.byKey(const Key('pregnancyBorn.name.1')), 'Deniz');
    await tester.enterText(find.byKey(const Key('pregnancyBorn.weight.1')), '2,4');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('pregnancyBorn.healthConsent')));
    await tester.tap(find.byKey(const Key('pregnancyBorn.healthConsent')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('pregnancyBorn.save')));
    await tester.tap(find.byKey(const Key('pregnancyBorn.save')));
    await tester.pumpAndSettle();
    expect(repo.bornBabies?.map((b) => b.firstName), ['Defne', 'Deniz']);
    expect(repo.bornBabies?.last.weightKg, 2.4);
    expect(find.text('Defne ve Deniz aileye katıldı'), findsOneWidget);
  });

  for (final b in Brightness.values) {
    final suffix = b == Brightness.dark ? '-koyu' : '';
    testWidgets('twin screens render in ${b.name} mode', (tester) async {
      _phone(tester);
      final repo = _FakeRepo([_twins()]);
      final c = ProviderContainer(overrides: _overrides(MemoryCareProfileStore('p1'), repo));
      addTearDown(c.dispose);
      await c.read(familyProvider('f1').future);
      await c.read(pregnanciesProvider('f1').future);

      await tester.pumpWidget(_app(
          c,
          Consumer(
              builder: (context, ref, _) => Scaffold(
                  body: SafeArea(
                      child: Column(children: [
                    TextButton(
                        key: const Key('edit'),
                        onPressed: () => showPregnancySheet(context, ref, familyId: 'f1', pregnancy: _twins()),
                        child: const Text('edit')),
                    TextButton(
                        key: const Key('born'),
                        onPressed: () => showPregnancyBornSheet(context, ref, familyId: 'f1', pregnancy: _twins()),
                        child: const Text('born')),
                  ])))),
          brightness: b));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('edit')));
      await tester.pumpAndSettle();
      await _shot(tester, 'ikiz-1-kac-bebek$suffix');
      Navigator.of(tester.element(find.byKey(const Key('pregnancy.save')))).pop();
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('born')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('pregnancyBorn.name')), 'Defne');
      await tester.enterText(find.byKey(const Key('pregnancyBorn.weight')), '2,6');
      await tester.enterText(find.byKey(const Key('pregnancyBorn.name.1')), 'Deniz');
      await tester.enterText(find.byKey(const Key('pregnancyBorn.weight.1')), '2,4');
      await tester.pumpAndSettle();
      await _shot(tester, 'ikiz-4-dogdu$suffix');

      await tester.pumpWidget(_app(c, PregnancyTodayScreen(familyId: 'f1', pregnancy: _twins()), brightness: b));
      await tester.pumpAndSettle();
      await _shot(tester, 'ikiz-2-bugun$suffix');

      await tester.runAsync(() => c.read(pregnancyWeekContentProvider('tr').future));
      await tester.pumpWidget(_app(c, const PregnancyWeeksScreen(familyId: 'f1', pregnancyId: 'p1'), brightness: b));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.byKey(const Key('pregnancyWeeks.multipleNote')), 300, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await _shot(tester, 'ikiz-2b-hafta$suffix');
    });
  }

  for (final b in Brightness.values) {
    final suffix = b == Brightness.dark ? '-koyu' : '';
    testWidgets('screens render in ${b.name} mode', (tester) async {
      _phone(tester);
      final repo = _FakeRepo([_mine(sharing: const {'u2': PregnancyView.full, 'u3': PregnancyView.countdown})]);
      final c = ProviderContainer(overrides: _overrides(MemoryCareProfileStore('p1'), repo));
      addTearDown(c.dispose);
      await c.read(familyProvider('f1').future);
      await c.read(pregnanciesProvider('f1').future);

      await tester.pumpWidget(_app(c, PregnancyTodayScreen(familyId: 'f1', pregnancy: _mine()), brightness: b));
      await tester.pumpAndSettle();
      await _shot(tester, '1-bugun$suffix');

      await tester.runAsync(() => c.read(pregnancyWeekContentProvider('tr').future));
      await tester.pumpWidget(_app(c, const PregnancyWeeksScreen(familyId: 'f1', pregnancyId: 'p1'), brightness: b));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pregnancyWeeks.card')), findsOneWidget);
      await _shot(tester, '2-hafta-hafta$suffix');
      await tester.scrollUntilVisible(find.byKey(const Key('pregnancyWeeks.mother')), 300, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await _shot(tester, '2b-hafta-kartlari$suffix');

      await tester.pumpWidget(_app(c, const PregnancySharingScreen(familyId: 'f1', pregnancyId: 'p1'), brightness: b));
      await tester.pumpAndSettle();
      await _shot(tester, '3-kimler-gorsun$suffix');

      await tester.pumpWidget(_app(
          c,
          Consumer(
              builder: (context, ref, _) => Scaffold(
                  body: SafeArea(
                      child: Column(children: [
                    const CareProfilePill(familyId: 'f1'),
                    TextButton(key: const Key('born'), onPressed: () => showPregnancyBornSheet(context, ref, familyId: 'f1', pregnancy: _mine()), child: const Text('born')),
                    TextButton(key: const Key('add'), onPressed: () => showPregnancySheet(context, ref, familyId: 'f1'), child: const Text('add')),
                  ])))),
          brightness: b));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('careProfile.pill')));
      await tester.pumpAndSettle();
      await _shot(tester, '4-profil-secici$suffix');
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('add')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('pregnancy.nickname')), 'Fıstık');
      await tester.tap(find.byKey(const Key('pregnancy.date')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tamam'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pregnancy.computed')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('pregnancy.consent')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('pregnancy.consent')));
      await tester.pumpAndSettle();
      await _shot(tester, '5-ekle$suffix');
      await tester.ensureVisible(find.byKey(const Key('pregnancy.save')));
      await tester.tap(find.byKey(const Key('pregnancy.save')));
      await tester.pumpAndSettle();
      expect(repo.created?.consent, isTrue);
      expect(repo.created?.nickname, 'Fıstık');

      await tester.tap(find.byKey(const Key('born')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('pregnancyBorn.name')), 'Defne');
      await tester.pumpAndSettle();
      await _shot(tester, '6-bebek-dogdu$suffix');
    });
  }
}
