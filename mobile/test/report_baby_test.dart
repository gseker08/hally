import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/features/privacy/privacy_repository.dart';
import 'package:hally/features/privacy/privacy_screen.dart';
import 'package:hally/features/tips/weekly_report.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

const _me = Me(id: 'u1', displayName: 'Güler', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Yılmaz')]);

class _Privacy implements PrivacyRepository {
  @override
  Future<PrivacyInfo> info() async => PrivacyInfo(aiProviderNoTraining: true, originalsRetentionDays: 30);

  @override
  Future<Uint8List> export() async => Uint8List(0);

  @override
  Future<void> leaveFamily(String familyId) async {}

  @override
  Future<void> deleteAccount() async {}
}

WeeklyReport _report({bool baby = true}) => WeeklyReport.fromJson({
      'offset': 0,
      'weekStart': '2027-05-03',
      'weekEnd': '2027-05-09',
      'tasksDone': 11,
      'tasksDonePrevious': 14,
      'events': 4,
      'exams': 0,
      'adults': [
        {'userId': 'u1', 'firstName': 'Güler', 'completed': 5},
        {'userId': 'u2', 'firstName': 'Mert', 'completed': 6},
      ],
      'helperCompleted': 0,
      'children': [
        {
          'childId': 'c1',
          'firstName': 'Ela',
          'color': 'sky',
          'exams': [],
          'studyMinutes': 140,
          'screenAvgMinutes': 50,
          'sleepAvgMinutes': null,
          'cherries': 9,
          'activities': 2,
        },
      ],
      'nextWeek': {'weekStart': '2027-05-10', 'exams': [], 'events': 3, 'busiestDay': null, 'busiestCount': 0},
      'tip': null,
      'quiet': false,
      'babies': [
        if (baby) {'childId': 'c2', 'firstName': 'Can', 'color': 'mint', 'feeds': 53, 'diapers': 46, 'nightWakes': 17, 'days': 7},
      ],
    });

List<Override> _overrides({WeeklyReport? report}) => [
      meProvider.overrideWith((ref) async => _me),
      weeklyReportProvider.overrideWith((ref, args) async => report ?? _report()),
      privacyRepositoryProvider.overrideWithValue(_Privacy()),
      familyProvider.overrideWith((ref, id) async => FamilyDetails.fromJson({
            'id': id,
            'name': 'Yılmaz',
            'timeZoneId': 'Europe/Istanbul',
            'members': [
              {'userId': 'u1', 'displayName': 'Güler', 'role': 'Owner'},
              {'userId': 'u2', 'displayName': 'Mert', 'role': 'Adult'},
            ],
          })),
    ];

Widget _app(List<Override> overrides, Widget home, {Brightness brightness = Brightness.light}) => ProviderScope(
      overrides: overrides,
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
          home: home,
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

  test('the report reads babies and is fine without them', () {
    final r = _report();
    expect(r.babies.single, (name: 'Can', color: 'mint', feeds: 53, diapers: 46, nightWakes: 17, days: 7));
    final old = WeeklyReport.fromJson({..._rawWithoutBabies()});
    expect(old.babies, isEmpty);
  });

  for (final brightness in Brightness.values) {
    final suffix = brightness == Brightness.light ? 'acik' : 'koyu';

    testWidgets('weekly report: the baby card shows daily averages and night wakes ($suffix)', (tester) async {
      _phone(tester);
      await tester.pumpWidget(_app(_overrides(), const WeeklyReportScreen(), brightness: brightness));
      await tester.pumpAndSettle();

      final card = find.byKey(const Key('report.baby.Can'));
      expect(card, findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('Can bu hafta')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('8')), findsOneWidget, reason: '53 feeds over 7 days');
      expect(find.descendant(of: card, matching: find.text('7')), findsOneWidget, reason: '46 diapers over 7 days');
      expect(find.descendant(of: card, matching: find.text('17')), findsOneWidget);
      expect(find.text('Haftada toplam 53 beslenme, 46 bez.'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _shot(tester, '1-rapor-bebek-$suffix');
    });

    testWidgets('privacy: the pregnancy and baby diary points ($suffix)', (tester) async {
      _phone(tester);
      await tester.pumpWidget(_app(_overrides(), const PrivacyScreen(), brightness: brightness));
      await tester.pumpAndSettle();
      final pregnancy = find.textContaining('"Bebek bekliyoruz" isteğe bağlıdır');
      await tester.scrollUntilVisible(pregnancy, 200, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      expect(pregnancy, findsOneWidget);
      expect(find.textContaining('yalnızca hamile olan kişiye verilir'), findsOneWidget);
      final baby = find.textContaining('Bebek günlüğü (bez, beslenme, aşı)');
      await tester.scrollUntilVisible(baby, 200, scrollable: find.byType(Scrollable).first);
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 450));
      await tester.pumpAndSettle();
      expect(baby, findsOneWidget);
      await _shot(tester, '2-gizlilik-$suffix');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });
  }

  testWidgets('weekly report: no baby card without a baby', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(_overrides(report: _report(baby: false)), const WeeklyReportScreen()));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('report.baby.Can')), findsNothing);
  });
}

Map<String, dynamic> _rawWithoutBabies() => {
      'offset': 0,
      'weekStart': '2027-05-03',
      'weekEnd': '2027-05-09',
      'tasksDone': 0,
      'tasksDonePrevious': 0,
      'events': 0,
      'exams': 0,
      'adults': [],
      'helperCompleted': 0,
      'children': [],
      'nextWeek': {'weekStart': '2027-05-10', 'exams': [], 'events': 0},
      'quiet': true,
    };
