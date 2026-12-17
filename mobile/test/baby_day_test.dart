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
import 'package:hally/features/baby/baby_day.dart';
import 'package:hally/features/baby/diaper.dart';
import 'package:hally/features/baby/night_rota.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/features/feeding/feeding_repository.dart';
import 'package:hally/features/kids/kids_screen.dart';
import 'package:hally/features/sleep/sleep_repository.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

const _me = Me(id: 'u1', displayName: 'Güler', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Yılmaz')]);

DateTime _ago(int minutes) => DateTime.now().subtract(Duration(minutes: minutes));
DateTime _bornDaysAgo(int d) => DateUtils.dateOnly(DateTime.now()).subtract(Duration(days: d));

ChildProfile _baby(String id, String name, String color, {int days = 28}) =>
    ChildProfile(id: id, firstName: name, birthYear: _bornDaysAgo(days).year, color: color, bornOn: _bornDaysAgo(days));
const _ela = ChildProfile(id: 'c1', firstName: 'Ela', birthYear: 2018, color: 'mint');

FamilyDetails _family(List<ChildProfile> babies) => FamilyDetails(
      id: 'f1',
      name: 'Yılmaz',
      timeZoneId: 'Europe/Istanbul',
      members: const [
        FamilyMember(userId: 'u1', displayName: 'Güler', role: 'Parent'),
        FamilyMember(userId: 'u2', displayName: 'Mert', role: 'Parent')
      ],
      children: [_ela, ...babies],
    );

class _Diapers implements DiaperRepository {
  _Diapers(this.childIds);

  final List<String> childIds;
  final added = <(String, DiaperKind)>[];
  late final entries = <DiaperEntry>[
    for (final id in childIds) ...[
      DiaperEntry(id: '$id-1', childId: id, kind: DiaperKind.wet, at: _ago(40), byName: 'Mert'),
      DiaperEntry(id: '$id-2', childId: id, kind: DiaperKind.both, at: _ago(200), byName: 'Güler', note: 'Biraz kızarıklık'),
      DiaperEntry(id: '$id-3', childId: id, kind: DiaperKind.wet, at: _ago(380), byName: 'Güler'),
      DiaperEntry(id: '$id-4', childId: id, kind: DiaperKind.dirty, at: _ago(60 * 26), byName: 'Mert'),
    ],
  ];

  @override
  Future<List<ChildDiaperStatus>> status(String familyId) async => [
        for (final id in childIds)
          ChildDiaperStatus(childId: id, last: entries.firstWhere((e) => e.childId == id), today: 3 + added.length, wetToday: 3, dirtyToday: 1),
      ];

  @override
  Future<DiaperHistory> history(String familyId, String childId) async {
    final today = DateUtils.dateOnly(DateTime.now());
    final mine = entries.where((e) => e.childId == childId).toList();
    return DiaperHistory(days: [
      for (var i = 2; i >= 0; i--)
        DiaperDay(
            date: today.subtract(Duration(days: i)), changes: mine.where((e) => DateUtils.isSameDay(e.at, today.subtract(Duration(days: i)))).length),
    ], entries: mine);
  }

  @override
  Future<ChildDiaperStatus> add(String familyId, String childId, DiaperKind kind, {DateTime? at, String? note}) async {
    added.add((childId, kind));
    return ChildDiaperStatus(childId: childId);
  }

  @override
  Future<void> delete(String familyId, String childId, String entryId) async {}
}

List<Override> _overrides(List<ChildProfile> babies, _Diapers diapers) => [
      meProvider.overrideWith((ref) async => _me),
      familyProvider.overrideWith((ref, id) async => _family(babies)),
      diaperRepositoryProvider.overrideWithValue(diapers),
      nightRotaProvider.overrideWith((ref, id) async => NightRota(tonight: NightItem(night: DateTime.now()))),
      feedingStatusProvider.overrideWith((ref, id) async => {
            for (final b in babies)
              b.id: ChildFeedingStatus(
                childId: b.id,
                nextSide: 'Right',
                lastBreast: FeedingEntry(id: 'f-${b.id}', childId: b.id, kind: 'Breast', at: _ago(100), side: 'Left', minutes: 15),
                lastBottle: FeedingEntry(id: 'b-${b.id}', childId: b.id, kind: 'Bottle', at: _ago(310), amountMl: 90),
              ),
          }),
      sleepStatusProvider.overrideWith((ref, id) async => {
            for (final (n, b) in babies.indexed)
              b.id: n == 0
                  ? ChildSleepStatus(childId: b.id, asleep: SleepEntry(id: 's-${b.id}', childId: b.id, kind: 'Nap', startedAt: _ago(42)))
                  : ChildSleepStatus(
                      childId: b.id,
                      lastSleep: SleepEntry(id: 's-${b.id}', childId: b.id, kind: 'Nap', startedAt: _ago(120), endedAt: _ago(25), minutes: 95)),
          }),
    ];

Widget _app(List<Override> overrides, Widget home, {Brightness brightness = Brightness.light}) => ProviderScope(
      overrides: overrides,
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
            GoRoute(path: '/diaper', builder: (_, s) => DiaperScreen(childId: s.uri.queryParameters['child'])),
            GoRoute(path: '/sleep', builder: (_, __) => const Scaffold(body: Text('SLEEP'))),
          ]),
        ),
      ),
    );

Widget _today() => Scaffold(
      appBar: AppBar(title: const Text('Bugün')),
      body: const SingleChildScrollView(padding: EdgeInsets.fromLTRB(16, 0, 16, 16), child: BabyDayCards(familyId: 'f1')),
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

  test('a baby is a child with a birth day in the last year', () {
    final now = DateTime(2027, 5, 3);
    final can = ChildProfile.fromJson(const {'id': 'b', 'firstName': 'Can', 'birthYear': 2027, 'bornOn': '2027-04-06'});
    expect(can.isBaby(now), isTrue);
    expect(can.isBaby(DateTime(2028, 4, 7)), isFalse);
    expect(_ela.isBaby(now), isFalse, reason: 'only the year is known');
    final s = ChildDiaperStatus.fromJson(const {
      'childId': 'b',
      'last': {'id': 'd', 'childId': 'b', 'kind': 'Both', 'at': '2027-05-03T05:20:00Z'},
      'today': 5
    });
    expect(s.last!.kind, DiaperKind.both);
    expect(s.today, 5);
  });

  testWidgets('the age reads in days, then weeks, then months', (tester) async {
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('tr'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(builder: (context) {
        final l10n = AppLocalizations.of(context);
        final now = DateTime(2027, 5, 3);
        return Text([babyAge(l10n, DateTime(2027, 4, 30), now), babyAge(l10n, DateTime(2027, 4, 5), now), babyAge(l10n, DateTime(2026, 12, 1), now)]
            .join('|'));
      }),
    ));
    expect(find.text('3 günlük|4 haftalık|5 aylık'), findsOneWidget);
  });

  testWidgets("the baby's day shows the last feed, bottle, sleep and diaper; Bez is one tap", (tester) async {
    _phone(tester);
    final diapers = _Diapers(['b1']);
    await tester.pumpWidget(_app(_overrides([_baby('b1', 'Can', 'sky')], diapers), _today()));
    await tester.pumpAndSettle();
    expect(find.text('Bebeğin günü'), findsOneWidget);
    expect(find.text('Can · 4 haftalık'), findsOneWidget);
    expect(find.textContaining('önce · Sol'), findsOneWidget);
    expect(find.textContaining('90 ml'), findsOneWidget);
    expect(find.textContaining('Şu an uyuyor'), findsOneWidget);
    expect(find.textContaining('Bugün 3 · son'), findsOneWidget);
    expect(find.byKey(const Key('babyDay.c1')), findsNothing, reason: 'Ela is not a baby');

    await tester.tap(find.byKey(const Key('babyDay.diaper.b1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('diaper.add.Wet')));
    await tester.pumpAndSettle();
    expect(diapers.added, [('b1', DiaperKind.wet)]);
    expect(find.text('Kaydedildi: Islak'), findsOneWidget);

    await tester.tap(find.byKey(const Key('babyDay.diaperAll.b1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('diaper.today')), findsOneWidget);
    expect(find.text('Biraz kızarıklık', findRichText: true), findsNothing);
    expect(find.textContaining('Biraz kızarıklık'), findsOneWidget);
  });

  testWidgets('twins get a card each; no baby, no card', (tester) async {
    _phone(tester);
    await tester
        .pumpWidget(_app(_overrides([_baby('b1', 'Can', 'sky', days: 5), _baby('b2', 'Su', 'peach', days: 5)], _Diapers(['b1', 'b2'])), _today()));
    await tester.pumpAndSettle();
    expect(find.text('Can · 5 günlük'), findsOneWidget);
    expect(find.text('Su · 5 günlük'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_app(_overrides(const [], _Diapers(const [])), _today()));
    await tester.pumpAndSettle();
    expect(find.text('Bebeğin günü'), findsNothing);
  });

  test('babies and toddlers get the Bez tracker', () {
    expect(trackersForAge(0), contains(Tracker.diaper));
    expect(trackersForAge(5), isNot(contains(Tracker.diaper)));
  });

  for (final b in Brightness.values) {
    final suffix = b == Brightness.dark ? '-koyu' : '';
    testWidgets('baby diary renders in ${b.name} mode', (tester) async {
      _phone(tester);
      await tester.pumpWidget(_app(_overrides([_baby('b1', 'Can', 'sky')], _Diapers(['b1'])), _today(), brightness: b));
      await tester.pumpAndSettle();
      await _shot(tester, '1-bebegin-gunu$suffix');

      await tester.tap(find.byKey(const Key('babyDay.diaper.b1')));
      await tester.pumpAndSettle();
      await _shot(tester, '2-bez-hizli$suffix');
      Navigator.of(tester.element(find.byKey(const Key('diaper.add.Wet')))).pop();
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('babyDay.diaperAll.b1')));
      await tester.pumpAndSettle();
      await _shot(tester, '3-bez-gecmisi$suffix');
    });

    testWidgets('twins render in ${b.name} mode', (tester) async {
      _phone(tester);
      await tester.pumpWidget(_app(
          _overrides([_baby('b1', 'Can', 'sky', days: 5), _baby('b2', 'Su', 'peach', days: 5)], _Diapers(['b1', 'b2'])), _today(),
          brightness: b));
      await tester.pumpAndSettle();
      await _shot(tester, '4-ikizler$suffix');
    });
  }
}
