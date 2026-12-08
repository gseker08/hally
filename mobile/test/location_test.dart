import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/location/location.dart';
import 'package:hally/features/location/location_screens.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

final _now = DateTime.now();
final directions = <String>[];
MapViewSpec? lastSpec;

FamilyLocations _map({bool meSharing = true, bool childSharing = true}) => FamilyLocations(
      people: [
        LocationPerson(
            id: 'u1',
            isChild: false,
            name: 'Güler Şeker',
            role: 'Owner',
            me: true,
            sharing: meSharing,
            visibleTo: const ['u3'],
            latitude: meSharing ? 41.0 : null,
            longitude: meSharing ? 29.0 : null,
            batteryPercent: meSharing ? 81 : null,
            positionAt: meSharing ? _now : null,
            placeId: meSharing ? 'home' : null,
            placeSince: meSharing ? _now.subtract(const Duration(hours: 2)) : null),
        LocationPerson(
            id: 'u2',
            isChild: false,
            name: 'Murat',
            role: 'Adult',
            sharing: true,
            until: _now.add(const Duration(minutes: 42)),
            latitude: 41.01,
            longitude: 29.01,
            batteryPercent: 37,
            positionAt: _now.subtract(const Duration(minutes: 1))),
        const LocationPerson(id: 'u3', isChild: false, name: 'Ayşe Hanım', role: 'Caregiver'),
        const LocationPerson(id: 'u4', isChild: false, name: 'Nermin', role: 'Caregiver', kinship: 'PaternalGrandmother'),
        LocationPerson(
            id: 'c1',
            isChild: true,
            name: 'Deniz',
            sharing: childSharing,
            visibleTo: const [],
            latitude: 40.99,
            longitude: 29.03,
            batteryPercent: 64,
            positionAt: _now.subtract(const Duration(minutes: 2)),
            placeId: 'school',
            placeSince: DateTime(_now.year, _now.month, _now.day, 8, 12)),
      ],
      places: const [
        SavedPlace(id: 'home', name: 'Ev', emoji: '🏠', latitude: 41.0, longitude: 29.0),
        SavedPlace(id: 'school', name: 'Okul', emoji: '🏫', latitude: 40.99, longitude: 29.03, watchIds: ['c1']),
      ],
    );

class _Repo implements LocationRepository {
  _Repo(this.current);

  FamilyLocations current;
  final calls = <String>[];
  SavedPlace? saved;

  @override
  Future<FamilyLocations> map(String familyId) async => current;

  @override
  Future<FamilyLocations> setMine(String familyId,
      {required bool enabled, ShareDuration duration = ShareDuration.always, List<String> visibleTo = const []}) async {
    calls.add('mine $enabled ${duration.name} ${visibleTo.join(',')}');
    return current;
  }

  @override
  Future<FamilyLocations> setChild(String familyId, String childId, {required bool enabled, List<String> visibleTo = const []}) async {
    calls.add('child $childId $enabled ${visibleTo.join(',')}');
    return current;
  }

  @override
  Future<bool> report(String familyId, Fix fix) async {
    calls.add('report ${fix.latitude}');
    return true;
  }

  @override
  Future<SavedPlace> savePlace(String familyId, SavedPlace place) async => saved = place;

  @override
  Future<void> deletePlace(String familyId, String placeId) async => calls.add('delete $placeId');
}

class _Source implements PositionSource {
  _Source({this.allowed = true});

  bool allowed;
  final stream = StreamController<Fix>.broadcast();

  @override
  Future<bool> ensurePermission() async => allowed;

  @override
  Future<Fix?> current() async => const Fix(latitude: 41.0, longitude: 29.0, accuracyMeters: 10, batteryPercent: 80);

  @override
  Stream<Fix> watch({int distanceMeters = 50, Duration minGap = const Duration(seconds: 30)}) => stream.stream;
}

class _KidLocation implements ChildLocationApi {
  @override
  Future<ChildLocation> get() async => ChildLocation.fromJson({
        'sharing': true,
        'places': [
          {'id': 'school', 'name': 'Okul', 'emoji': '🏫', 'here': true, 'alerts': true},
          {'id': 'home', 'name': 'Ev', 'emoji': '🏠', 'here': false, 'alerts': true},
        ],
      });

  @override
  Future<ChildLocation> report(Fix fix) => get();

  @override
  Future<ChildLocation> answer({required bool share}) => get();
}

Widget _app(Widget home, _Repo repo, {String role = 'Owner', _Source? source, bool realMap = false}) => ProviderScope(
      overrides: [
        meProvider.overrideWith(
            (ref) async => Me(id: 'u1', displayName: 'Güler Şeker', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Şeker', role: role)])),
        locationRepositoryProvider.overrideWithValue(repo),
        positionSourceProvider.overrideWithValue(source ?? _Source()),
        childLocationApiProvider.overrideWithValue(_KidLocation()),
        directionsLauncherProvider.overrideWithValue((lat, lng) async => directions.add('$lat,$lng')),
        if (realMap)
          mapsKeyAvailableProvider.overrideWith((ref) async => false)
        else
          familyMapViewProvider
              .overrideWithValue((context, spec) => (lastSpec = spec, Container(key: const Key('fake.map'), color: const Color(0xFFEEF0E6))).$2),
      ],
      child: MaterialApp(
        theme: buildHallyTheme(Brightness.light),
        locale: const Locale('tr'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: home,
      ),
    );

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(1200, 2600);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets('the map lists who is where, and only parents add places or change a child', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(const FamilyMapScreen(), _Repo(_map())));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('fake.map')), findsOneWidget);
    expect(find.textContaining('🏫 Okul · Varış 08:12'), findsOneWidget);
    expect(find.textContaining('dk kaldı'), findsOneWidget);
    expect(find.text('🔋 64%'), findsOneWidget);
    expect(find.text('Paylaşım kapalı'), findsNWidgets(2)); // Ayşe Hanım, Nermin
    expect(find.text('Ayşe · Bakıcı'), findsOneWidget);
    expect(find.text('Nermin · Babaanne'), findsOneWidget);
    expect(find.byKey(const Key('map.addPlace')), findsOneWidget);
    expect(find.byKey(const Key('map.child.c1')), findsOneWidget);

    // One tap starts directions to a person or a place; never to yourself or someone without a position.
    expect(find.byKey(const Key('map.directions.u1')), findsNothing);
    expect(find.byKey(const Key('map.directions.u3')), findsNothing);
    directions.clear();
    await tester.drag(find.byKey(const Key('map.person.u1')), const Offset(0, -400));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('map.directions.c1')));
    await tester.drag(find.byKey(const Key('map.person.c1')), const Offset(0, -300));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('map.directions.school')));
    expect(directions, ['40.99,29.03', '40.99,29.03']);

    // Tapping a pin on the map opens its card with a big "Yol tarifi" button.
    lastSpec!.onPersonTap!(_map().people[1]);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('map.selected')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('map.selected')), matching: find.text('Murat')), findsOneWidget);
    await tester.tap(find.byKey(const Key('map.selected.directions')));
    expect(directions.last, '41.01,29.01');
    lastSpec!.onPlaceTap!(_map().places[1]);
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const Key('map.selected')), matching: find.text('Okul')), findsOneWidget);
    await tester.tap(find.byKey(const Key('map.selected.close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('map.selected')), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_app(const FamilyMapScreen(), _Repo(_map()), role: 'Caregiver'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('map.addPlace')), findsNothing);
    expect(find.byKey(const Key('map.child.c1')), findsNothing);
  });

  testWidgets('without a Google Maps key the map says so instead of closing the app; the list still works', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(const FamilyMapScreen(), _Repo(_map()), realMap: true));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('location.noMap')), findsOneWidget);
    expect(find.text('Harita henüz açık değil'), findsOneWidget);
    expect(find.textContaining('🏫 Okul · Varış 08:12'), findsOneWidget);
  });

  testWidgets('a parent lets the caregiver see the child', (tester) async {
    _phone(tester);
    final repo = _Repo(_map());
    await tester.pumpWidget(_app(const FamilyMapScreen(), repo));
    await tester.pumpAndSettle();
    await tester.drag(find.byKey(const Key('map.person.u1')), const Offset(0, -400));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('map.child.c1')));
    await tester.pumpAndSettle();
    final sheet = find.byType(ChildShareSheet);
    expect(find.descendant(of: sheet, matching: find.text('Ayşe Hanım · Bakıcı')), findsOneWidget);
    expect(find.descendant(of: sheet, matching: find.text('Nermin · Babaanne')), findsOneWidget);
    await tester.tap(find.byKey(const Key('loc.audience.u3')));
    await tester.pumpAndSettle();
    expect(repo.calls, ['child c1 true u3']);
  });

  testWidgets('a relative waits for their own yes; the sheet says they decide on their phone', (tester) async {
    _phone(tester);
    final map = _map();
    final repo = _Repo(FamilyLocations(people: [
      ...map.people,
      const LocationPerson(id: 'e1', isChild: true, elder: true, name: 'Ayten', sharing: false, consent: 'pending', visibleTo: []),
      const LocationPerson(id: 'e2', isChild: true, elder: true, name: 'Ahmet', sharing: false, consent: 'no', visibleTo: []),
    ], places: map.places));
    await tester.pumpWidget(_app(const FamilyMapScreen(), repo));
    await tester.pumpAndSettle();
    await tester.drag(find.byKey(const Key('map.person.u1')), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(find.text('Onayı bekleniyor'), findsOneWidget);
    expect(find.text('Paylaşmak istemedi'), findsOneWidget);
    await tester.tap(find.byKey(const Key('map.child.e1')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Yakınının Kolay mod telefonunda'), findsOneWidget);
  });

  testWidgets('turning my sharing on asks for permission first, then saves with the chosen people', (tester) async {
    _phone(tester);
    final repo = _Repo(_map(meSharing: false));
    final source = _Source(allowed: false);
    await tester.pumpWidget(_app(const MyLocationScreen(), repo, source: source));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('loc.share')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Konum izni yok'), findsOneWidget);
    expect(repo.calls.where((c) => c.startsWith('mine')), isEmpty);

    source.allowed = true;
    await tester.tap(find.text('1 saat'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('loc.share')));
    await tester.pumpAndSettle();
    expect(repo.calls.where((c) => c.startsWith('mine')), ['mine true hour u3']);
    expect(repo.calls, contains('report 41.0'), reason: 'the first fix goes right away');
    expect(find.text('Arka planda da paylaş'), findsOneWidget);
  });

  testWidgets('the child phone always says its location is shared', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(const Scaffold(body: KidLocationCard()), _Repo(_map())));
    await tester.pumpAndSettle();
    expect(find.textContaining('Konumun ailenle paylaşılıyor'), findsOneWidget);
    expect(find.text('🏫 Okul · Buradasın'), findsOneWidget);
    expect(find.text('🏠 Ev · Varınca ailene haber gider'), findsOneWidget);
  });

  test('the reporter stops when the server no longer wants positions', () async {
    final source = _Source();
    var wanted = true;
    final sent = <double>[];
    final reporter = LocationReporter(source, (fix) async {
      sent.add(fix.latitude);
      return wanted;
    });
    await reporter.start();
    expect(reporter.running, isTrue);
    wanted = false;
    source.stream.add(const Fix(latitude: 42, longitude: 29));
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(sent, [41.0, 42]);
    expect(reporter.running, isFalse);
  });
}
