import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/elder/elder.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/features/measurements/measurements_repository.dart';
import 'package:hally/features/measurements/measurements_screen.dart';
import 'package:hally/features/notifications/push.dart';
import 'package:hally/l10n/gen/app_localizations.dart';
import 'package:hally/l10n/gen/app_localizations_tr.dart';

const _me = Me(id: 'u1', displayName: 'Güler', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Yılmaz')]);
const _ayten = ChildProfile(id: 'e1', firstName: 'Ayten', birthYear: 1948, color: 'sky', kind: 'Elder', relation: 'Mother');
const _ela = ChildProfile(id: 'c1', firstName: 'Ela', birthYear: 2018, color: 'mint');

class _Repo implements MeasurementsRepository {
  final calls = <String>[];
  var data = Measurements(ranges: const [MeasurementRange(kind: MeasurementKind.bloodPressure, min: 100, max: 140)], items: [
    MeasurementItem(id: 'a', kind: MeasurementKind.bloodPressure, value: 128, value2: 82, pulse: 72, measuredAt: DateTime.now(), recordedByName: 'Güler Şeker'),
    MeasurementItem(
        id: 'b',
        kind: MeasurementKind.bloodPressure,
        value: 152,
        value2: 90,
        measuredAt: DateTime.now().subtract(const Duration(days: 2)),
        recordedByName: 'Mert',
        note: 'Baş ağrısı vardı',
        outOfRange: true),
    MeasurementItem(id: 'c', kind: MeasurementKind.temperature, value: 36.8, measuredAt: DateTime.now()),
  ]);

  @override
  Future<Measurements> list(String familyId, String personId, {int days = 30}) async {
    calls.add('list $personId');
    return data;
  }

  @override
  Future<MeasurementItem> add(String familyId, String personId,
      {required MeasurementKind kind, required double value, double? value2, int? pulse, String? timing, DateTime? measuredAt, String? note}) async {
    calls.add('add $personId ${kind.id} $value $value2 $pulse $timing');
    return MeasurementItem(id: 'n', kind: kind, value: value, value2: value2, measuredAt: DateTime.now(), outOfRange: value > 140);
  }

  @override
  Future<void> delete(String familyId, String personId, String id) async => calls.add('delete $id');

  @override
  Future<void> setRange(String familyId, String personId, MeasurementKind kind, {double? min, double? max, double? min2, double? max2}) async =>
      calls.add('range ${kind.id} $min $max $min2 $max2');

  @override
  Future<void> clearRange(String familyId, String personId, MeasurementKind kind) async => calls.add('clear ${kind.id}');
}

Widget _app(_Repo repo, {String? person}) => ProviderScope(
      overrides: [
        meProvider.overrideWith((ref) async => _me),
        familyProvider.overrideWith((ref, id) async => const FamilyDetails(
            id: 'f1', name: 'Yılmaz', timeZoneId: 'Europe/Istanbul', members: [], children: [_ayten, _ela], caresForChildren: true, caresForElders: true)),
        careProfileStoreProvider.overrideWithValue(MemoryCareProfileStore()),
        measurementsRepositoryProvider.overrideWithValue(repo),
      ],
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
        home: MeasurementsScreen(personId: person),
      ),
    );

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

void main() {
  test('an out-of-range notice opens that person\'s readings', () {
    expect(pushRoute({'kind': 'MeasurementAlert', 'targetId': 'e1'}), '/measurements?person=e1');
    expect(const MeasurementRange(kind: MeasurementKind.bloodPressure, min: 100, max: 140, max2: 90).display, '100–140 / ≤ 90');
  });

  testWidgets('Annem\'s blood pressure: the family range, the orange reading, writing a new one', (tester) async {
    _phone(tester);
    final repo = _Repo();
    await tester.pumpWidget(_app(repo));
    await tester.pumpAndSettle();

    expect(repo.calls, ['list e1'], reason: 'a relative comes first when none is chosen');
    expect(find.text('Annem · Ölçümler'), findsOneWidget);
    expect(find.text('Doktorun aralığı: 100–140'), findsOneWidget);
    expect(find.byKey(const Key('measure.chart')), findsOneWidget);
    expect(find.text('128/82 mmHg · nabız 72'), findsOneWidget);
    expect(find.text('Aralık dışı'), findsOneWidget);
    expect(find.textContaining('Baş ağrısı'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('measure.kind.Temperature')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('measure.kind.Temperature')));
    await tester.pumpAndSettle();
    expect(find.text('36,8 °C'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('measure.kind.BloodPressure')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('measure.kind.BloodPressure')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('measure.add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('measure.save')));
    await tester.pumpAndSettle();
    expect(find.text('Değerleri girin.'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('measure.value')), '9');
    await tester.enterText(find.byKey(const Key('measure.value2')), '15');
    await tester.tap(find.byKey(const Key('measure.save')));
    await tester.pumpAndSettle();
    expect(find.text('Büyük tansiyon, küçükten yüksek olmalı.'), findsOneWidget);
    // The short form people use in Turkey ("15'e 9,2") is stored in mmHg.
    await tester.enterText(find.byKey(const Key('measure.value')), '15');
    await tester.enterText(find.byKey(const Key('measure.value2')), '9,2');
    await tester.enterText(find.byKey(const Key('measure.pulse')), '80');
    await tester.pump();
    expect(find.text('150/92 olarak kaydedilecek (mmHg)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('measure.save')));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('add e1 BloodPressure 150.0 92.0 80 null'));
    expect(find.text('Aralık dışı. Ailene haber verdik.'), findsOneWidget);

    await tester.tap(find.byKey(const Key('measure.range')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('measure.max2')), '9');
    await tester.tap(find.byKey(const Key('measure.rangeSave')));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('range BloodPressure 100.0 140.0 null 90.0'));

    await tester.tap(find.byKey(const Key('measure.person.c1')));
    await tester.pumpAndSettle();
    expect(repo.calls.last, 'list c1');
  });

  testWidgets('the doctor\'s PDF builds with Turkish letters', (tester) async {
    final bytes = await tester.runAsync(() => buildMeasurementsPdf(AppLocalizationsTr(), 'tr', 'Annem', _Repo().data));
    expect(bytes, isNotNull);
    expect(String.fromCharCodes(bytes!.take(5)), '%PDF-');
  });
}
