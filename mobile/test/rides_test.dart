import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/features/notifications/device_notifications.dart';
import 'package:hally/features/notifications/push.dart';
import 'package:hally/features/rides/rides.dart';
import 'package:hally/features/rides/rides_widgets.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

const _me = Me(id: 'u1', displayName: 'Güler', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Şeker')]);

DateTime get _tomorrow => DateUtils.dateOnly(DateTime.now()).add(const Duration(days: 1));

class _FakeRides implements RidesRepository {
  final calls = <String>[];
  late List<RideSlot> slots = [
    RideSlot(
      eventId: 'e1',
      title: 'Yüzme dersi',
      startsAt: _tomorrow.add(const Duration(hours: 9, minutes: 30)),
      endsAt: _tomorrow.add(const Duration(hours: 10, minutes: 30)),
      day: _tomorrow,
      childIds: const ['c1'],
      pickUp: const RideHolder(userId: 'u2', name: 'Mehmet'),
    ),
    RideSlot(
      eventId: 'e2',
      title: 'Okuldan al',
      startsAt: _tomorrow.add(const Duration(hours: 15, minutes: 30)),
      day: _tomorrow,
      childIds: const ['c2'],
      dropOff: const RideHolder(userId: 'u3', name: 'Ayşe', caregiver: true),
      pickUp: const RideHolder(userId: 'u3', name: 'Ayşe', caregiver: true),
    ),
  ];

  @override
  Future<List<RideSlot>> list(String familyId, DateTime from, {DateTime? to}) async => slots;

  @override
  Future<RideSlot> assign(String familyId, String eventId, DateTime day, RideLeg leg, {String? userId}) async {
    calls.add('assign $eventId ${leg.wire} $userId');
    final s = slots.firstWhere((s) => s.eventId == eventId);
    final me = RideHolder(userId: userId ?? 'u1', name: userId == null ? 'Güler' : 'Mehmet');
    return RideSlot(
        eventId: s.eventId, title: s.title, startsAt: s.startsAt, day: s.day, childIds: s.childIds,
        dropOff: leg == RideLeg.dropOff ? me : s.dropOff, pickUp: leg == RideLeg.pickUp ? me : s.pickUp);
  }

  @override
  Future<void> clear(String familyId, String eventId, DateTime day, RideLeg leg) async => calls.add('clear $eventId ${leg.wire}');

  @override
  Future<RideSlot> claimOpen(String familyId, String eventId, {DateTime? day}) async {
    calls.add('claim $eventId');
    return slots.first;
  }

  @override
  Future<void> setOff(String familyId, String eventId, bool off) async => calls.add('off $eventId $off');
}

Widget _app(_FakeRides repo, Widget home) => ProviderScope(
      overrides: [
        meProvider.overrideWith((ref) async => _me),
        ridesRepositoryProvider.overrideWithValue(repo),
        familyProvider.overrideWith((ref, id) async => const FamilyDetails(id: 'f1', name: 'Şeker', timeZoneId: 'Europe/Istanbul', members: [], children: [])),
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
        home: home,
      ),
    );

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

class _Tray extends NoDeviceNotifications {
  final shown = <String>[];

  @override
  Future<void> showRideMissing(NotificationTarget target, String title, String body, AppLocalizations l10n) async => shown.add('${target.type} ${target.id} $title');

  @override
  Future<void> cancel(NotificationTarget target) async => shown.add('cancel ${target.type} ${target.id}');
}

void main() {
  test('ride pushes open Today', () {
    expect(pushRoute({'kind': 'RideMissing', 'targetId': 'e1', 'targetKind': 'Event'}), '/today');
    expect(pushRoute({'kind': 'RideClaimed', 'targetId': 'e1', 'targetKind': 'Event'}), '/today');
  });

  test('a missing ride is drawn with Ben alırım and a claim clears it', () async {
    final tray = _Tray();
    final l10n = await AppLocalizations.delegate.load(const Locale('tr'));
    expect(await handleNotificationPush({'kind': 'RideMissing', 'familyId': 'f1', 'rideEventId': 'e1', 'title': 'götüren yok'}, tray, l10n), isTrue);
    await handleNotificationPush({'kind': 'RideClaimed', 'familyId': 'f1', 'rideEventId': 'e1'}, tray, l10n);
    expect(tray.shown, ['ride e1 götüren yok', 'cancel ride e1']);
  });

  testWidgets('Today warns about an open leg and lists who drives where tomorrow', (tester) async {
    _phone(tester);
    final repo = _FakeRides();
    await tester.pumpWidget(_app(repo, const Scaffold(body: SingleChildScrollView(child: TomorrowRidesCard(familyId: 'f1')))));
    await tester.pumpAndSettle();

    expect(find.text('Yarın 1 etkinlikte ulaşım boş'), findsOneWidget);
    expect(find.text('Yarın kim nerede?'), findsOneWidget);
    expect(find.text('Mehmet'), findsOneWidget);
    expect(find.text('Ayşe'), findsOneWidget);
    expect(find.textContaining('getir · Yüzme dersi'), findsOneWidget);

    await tester.tap(find.byKey(const Key('today.ridesOpen.open')));
    await tester.pumpAndSettle();
    expect(find.text('Henüz kimse üstlenmedi'), findsOneWidget);
    await tester.tap(find.byKey(const Key('rides.take.DropOff')));
    await tester.pumpAndSettle();
    expect(repo.calls, ['assign e1 DropOff null']);
    expect(find.text('Güler'), findsOneWidget);

    await tester.tap(find.byKey(const Key('rides.off')));
    await tester.pumpAndSettle();
    expect(repo.calls.last, 'off e1 true');
  });

  testWidgets('an event row shows both legs, the open one in orange', (tester) async {
    _phone(tester);
    final repo = _FakeRides();
    await tester.pumpWidget(_app(repo, Scaffold(body: EventRideRow(familyId: 'f1', eventId: 'e1', day: _tomorrow))));
    await tester.pumpAndSettle();
    expect(find.text('🚗 ?'), findsOneWidget);
    expect(find.text('🏠 Mehmet'), findsOneWidget);
  });
}
