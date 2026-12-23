import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/features/notifications/push.dart';
import 'package:hally/core/api/api_client.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/core/security/parent_lock.dart';
import 'package:hally/features/bedtime/bedtime_screens.dart' show KidNightView;
import 'package:hally/features/child_mode/child_lock.dart';
import 'package:hally/features/child_mode/child_mode_repository.dart';
import 'package:hally/features/child_mode/kid_screens.dart';
import 'package:hally/features/child_mode/kid_tree.dart';
import 'package:hally/features/child_mode/parent_child_mode.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/l10n/gen/app_localizations.dart';
import 'package:hally/router.dart';

import 'parent_lock_test.dart' show FakeAuthenticator, MemoryLockStore;

ChildHome _home({List<ChildItem>? today, int balance = 34, ChildScreen screen = const ChildScreen(goalMinutes: 60, limitMinutes: 60, usedSeconds: 1560), String? mood = 'Good'}) => ChildHome(
      todayMood: mood,
      childId: 'c1',
      firstName: 'Ela',
      color: 'cherry',
      familyName: 'Yılmaz',
      balance: balance,
      weekCherries: 21,
      streakDays: 6,
      nextBonusIn: 1,
      today: today ??
          const [
            ChildItem(id: 'k1', kind: 'Chore', title: 'Odanı topla', cherries: 3, state: 'Todo'),
            ChildItem(id: 'h1', kind: 'Habit', title: 'Dişlerini fırçala', cherries: 1, state: 'Done'),
          ],
      rewards: const [
        ChildReward(id: 'r1', title: '15 dk ekstra ekran', cost: 20, screenMinutes: 15),
        ChildReward(id: 'r2', title: 'Park günü', cost: 50),
      ],
      screen: screen,
      earned: 50,
      badges: const ['first_cherry', 'streak_7'],
    );

class _KidApi implements ChildApi {
  _KidApi(this.current);

  ChildHome current;
  final calls = <String>[];

  @override
  Future<ChildHome> home() async => current;

  @override
  Future<ChildHome> markDone(ChildItem item) async {
    calls.add('done ${item.id}');
    current = _home(today: [
      for (final i in current.today) i.id == item.id ? ChildItem(id: i.id, kind: i.kind, title: i.title, cherries: i.cherries, state: 'Pending') : i,
    ]);
    return current;
  }

  @override
  Future<ChildHome> redeem(String rewardId) async {
    calls.add('redeem $rewardId');
    return current;
  }

  @override
  Future<void> requestTime(int minutes) async => calls.add('ask $minutes');

  @override
  Future<void> exit(String pin) async {
    calls.add('exit $pin');
    if (pin != '2580') throw const ChildExitException('child.exit_pin_wrong', triesLeft: 4);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _ParentRepo implements ChildModeRepository {
  final calls = <String>[];
  var claimList = [
    ChildClaim(id: 'cl1', childId: 'c1', childName: 'Ela', kind: 'Chore', title: 'Odasını topladı', cherries: 3, at: DateTime(2026, 11, 25, 14, 5)),
  ];

  @override
  Future<PairingCode> pairingCode(String familyId, String childId) async {
    calls.add('code $childId');
    return PairingCode('482715', DateTime.now().add(const Duration(minutes: 10)));
  }

  var deviceList = [ChildDevice(id: 'd1', name: "Ela'nın telefonu", pairedAt: DateTime(2026, 11, 25), lastSeenAt: DateTime(2026, 11, 25, 15))];

  @override
  Future<List<ChildDevice>> devices(String familyId, String childId) async => deviceList;

  @override
  Future<bool> requireApproval(String familyId) async => true;

  bool pinSet = false;

  @override
  Future<bool> hasExitPin(String familyId) async => pinSet;

  @override
  Future<bool> setExitPin(String familyId, String? pin, {String? currentPin, bool reset = false}) async {
    if (pinSet && !reset && currentPin != '1234') throw ApiException(400, 'child.exit_pin_current_wrong', 'wrong');
    calls.add('pin $pin${currentPin == null ? '' : ' current $currentPin'}${reset ? ' reset' : ''}');
    return pinSet = pin != null;
  }

  @override
  Future<ChildScreen> deviceScreen(String familyId, String childId) async => const ChildScreen(goalMinutes: 60, limitMinutes: 60, usedSeconds: 3700, locked: true);

  @override
  Future<ChildScreen> grant(String familyId, String childId, int minutes) async {
    calls.add('grant $minutes');
    return const ChildScreen(goalMinutes: 60, limitMinutes: 75, usedSeconds: 3700);
  }

  @override
  Future<List<ChildClaim>> claims(String familyId) async => claimList;

  @override
  Future<List<ChildClaim>> decide(String familyId, String claimId, {required bool approve}) async {
    calls.add('${approve ? 'approve' : 'reject'} $claimId');
    claimList = [];
    return claimList;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

const _family = FamilyDetails(
  id: 'f1',
  name: 'Yılmaz',
  timeZoneId: 'Europe/Istanbul',
  members: [FamilyMember(userId: 'u1', displayName: 'Ayşe', role: 'Owner')],
  children: [ChildProfile(id: 'c1', firstName: 'Ela')],
);

/// The iPad's native side. [fresh]: a parent approved with their Apple ID a moment ago.
class _IpadLock extends ChildLockController {
  _IpadLock({this.fresh = true});

  bool fresh;
  AppPicksState state = AppPicksState.none;
  int asked = 0;
  final picked = <String>[];

  @override
  Future<void> authorize() async {}

  @override
  Future<bool> pick(String kind, String token) async {
    if (!fresh && state != AppPicksState.approved) throw PlatformException(code: 'needsApproval');
    picked.add(kind);
    return true;
  }

  @override
  Future<AppPicksState> askPicks(String token) async {
    asked++;
    return state = AppPicksState.pending;
  }

  @override
  Future<AppPicksState> picksState(String token) async => state;
}

Widget _app(Widget home, {ChildLockController? ipad, ChildApi? kid, ChildModeRepository? parent, ChildLockStatus? lock, ChildLockStatus Function()? liveLock, DeviceAuthenticator? auth, int? deviceUsed}) => ProviderScope(
      overrides: [
        if (deviceUsed != null) childDeviceUsedProvider.overrideWith((ref) => deviceUsed),
        if (auth != null) ...[
          deviceAuthenticatorProvider.overrideWithValue(auth),
          parentLockStoreProvider.overrideWithValue(MemoryLockStore()),
        ],
        if (ipad != null) ...[
          childLockProvider.overrideWithValue(ipad),
          childSessionProvider.overrideWith((ref) async => const ChildSession(token: 't', childId: 'c1', firstName: 'Ela', familyId: 'f1')),
        ],
        if (liveLock != null) childLockStatusProvider.overrideWith((ref) async => liveLock()),
        if (lock != null) childLockStatusProvider.overrideWith((ref) async => lock),
        if (kid != null) childApiProvider.overrideWithValue(kid),
        if (parent != null) ...[
          childModeRepositoryProvider.overrideWithValue(parent),
          childClaimsProvider.overrideWith((ref, id) => parent.claims(id)),
        ],
        familyProvider.overrideWith((ref, id) async => _family),
      ],
      child: MaterialApp(
        scaffoldMessengerKey: hallyMessengerKey,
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

void main() {
  // Child mode reads its offline codes from the keystore: an empty one in memory.
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('a paired child phone only shows child mode', () {
    const me = Me(id: 'u1', displayName: 'Ayşe', locale: 'tr', families: []);
    expect(resolveRedirect(location: '/today', loading: false, me: null, pendingInviteToken: null, childMode: true), '/kid');
    expect(resolveRedirect(location: '/kid', loading: false, me: null, pendingInviteToken: null, childMode: true), isNull);
    expect(resolveRedirect(location: '/kid/pair', loading: false, me: null, pendingInviteToken: null), isNull);
    expect(resolveRedirect(location: '/kid', loading: false, me: null, pendingInviteToken: null), '/');
    expect(resolveRedirect(location: '/kid', loading: false, me: me, pendingInviteToken: null), '/');
  });

  test("the phone's own count moves the ring and locks at the limit", () {
    const screen = ChildScreen(goalMinutes: 60, limitMinutes: 60, usedSeconds: 1560);
    expect(identical(screen.withDeviceUsed(null), screen), isTrue);
    expect(identical(screen.withDeviceUsed(1000), screen), isTrue, reason: 'never goes back below the server');
    expect(screen.withDeviceUsed(2400).minutesLeft, 20);
    expect(screen.withDeviceUsed(2400).locked, isFalse);
    expect(screen.withDeviceUsed(3600).locked, isTrue);
    const paused = ChildScreen(goalMinutes: 60, limitMinutes: 60, usedSeconds: 1560, lockPaused: true);
    expect(paused.withDeviceUsed(3600).locked, isFalse);
    expect(const ChildScreen().withDeviceUsed(9000).locked, isFalse, reason: 'no limit, no lock');
  });

  testWidgets('the lock page appears as soon as the phone counts the limit', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(const KidShell(), kid: _KidApi(_home()), deviceUsed: 3601));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('kid.lock.ask')), findsOneWidget);
  });

  testWidgets('the child marks a job done and it waits for approval', (tester) async {
    _phone(tester);
    final api = _KidApi(_home());
    await tester.pumpWidget(_app(const KidShell(), kid: api));
    await tester.pumpAndSettle();

    expect(find.text('Merhaba Ela!'), findsOneWidget);
    expect(find.byKey(const Key('kid.balance')), findsOneWidget);
    expect(find.text('34'), findsWidgets);
    expect(find.text('Bir sonraki ödül: Park günü'), findsOneWidget);

    // The jobs are big cards now, below the cherry card: scroll to them.
    await tester.scrollUntilVisible(find.text('Dişlerini fırçala'), 200, scrollable: find.byType(Scrollable).first);
    expect(tester.getSize(find.byKey(const Key('kid.item.k1'))).height, greaterThanOrEqualTo(64));
    await tester.tap(find.text('Odanı topla'));
    await tester.pumpAndSettle();
    expect(api.calls, ['done k1']);
    expect(find.text('Ailene soruldu'), findsOneWidget);

    // A done habit cannot be tapped again.
    await tester.tap(find.text('Dişlerini fırçala'));
    await tester.pumpAndSettle();
    expect(api.calls, ['done k1']);

    await tester.tap(find.byKey(const Key('kid.tab.rewards')));
    await tester.pumpAndSettle();
    expect(find.text('Ödüllerim'), findsOneWidget);
    expect(find.text('16 kiraz daha'), findsOneWidget);
    await tester.tap(find.byKey(const Key('kid.buy.r1')));
    await tester.pumpAndSettle();
    expect(api.calls.last, 'redeem r1');

    await tester.tap(find.byKey(const Key('kid.tab.jar')));
    await tester.pumpAndSettle();
    // 50 cherries ever earned: level 4 (45), 20 more to level 5 (70). Spending doesn't lower it.
    expect(find.text('Ağacım · Seviye 4'), findsOneWidget);
    expect(find.text('Kiraz Kaşifi'), findsOneWidget);
    expect(find.text('Sonraki seviyeye 20 kiraz'), findsOneWidget);
    expect(find.text('34 kiraz · Park günü için 16 kaldı'), findsOneWidget);
    expect(find.byKey(const Key('kid.tree.golden.2')), findsOneWidget);
    expect(find.text('2/10'), findsOneWidget);
    await tester.tap(find.byKey(const Key('kid.badge.helper')));
    await tester.pumpAndSettle();
    expect(find.text('20 görev tamamla.'), findsOneWidget);
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.textContaining('Altın kiraza 1 gün kaldı!'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.textContaining('Altın kiraza 1 gün kaldı!'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('21 kiraz topladın'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('21 kiraz topladın'), findsOneWidget);
  });

  test('levels need five more cherries each time and spending never lowers them', () {
    expect([for (var l = 1; l <= 7; l++) KidLevel.threshold(l)], [0, 10, 25, 45, 70, 100, 135]);
    expect(KidLevel.of(0).level, 1);
    expect(KidLevel.of(9).level, 1);
    expect(KidLevel.of(10).level, 2);
    final l4 = KidLevel.of(50);
    expect((l4.level, l4.left), (4, 20));
    expect(l4.progress, closeTo(5 / 25, 1e-9));
  });

  testWidgets('when time is up the lock page offers cherries and asking a parent', (tester) async {
    _phone(tester);
    final api = _KidApi(_home(screen: const ChildScreen(goalMinutes: 90, limitMinutes: 90, usedSeconds: 5400, locked: true)));
    await tester.pumpWidget(_app(const KidShell(), kid: api));
    await tester.pumpAndSettle();

    expect(find.text('Ekran süren doldu'), findsOneWidget);
    expect(find.textContaining('1 saat 30 dakika'), findsOneWidget);
    expect(find.text('20 kiraz ile 15 dk daha'), findsOneWidget);
    await tester.tap(find.byKey(const Key('kid.lock.ask')));
    await tester.pumpAndSettle();
    expect(api.calls, ['ask 15']);
    expect(find.text('İsteğin gitti'), findsWidgets);
  });

  testWidgets('without enough cherries the lock page says how many more are needed', (tester) async {
    _phone(tester);
    final api = _KidApi(_home(balance: 11, screen: const ChildScreen(goalMinutes: 90, limitMinutes: 90, usedSeconds: 5400, locked: true)));
    await tester.pumpWidget(_app(const KidShell(), kid: api));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('kid.lock.buy')), findsNothing);
    expect(find.text('9 kiraz daha toplarsan 15 dk alabilirsin.'), findsOneWidget);
  });

  testWidgets('holding the greeting asks for the parent PIN and leaves child mode', (tester) async {
    _phone(tester);
    final api = _KidApi(_home());
    await tester.pumpWidget(_app(const KidShell(), kid: api));
    await tester.pumpAndSettle();

    // A short press does nothing.
    await tester.longPress(find.byKey(const Key('kid.hello')));
    await tester.pumpAndSettle();
    expect(find.text('Ebeveyn çıkışı'), findsNothing);

    final hold = await tester.startGesture(tester.getCenter(find.byKey(const Key('kid.hello'))));
    await tester.pump(const Duration(seconds: 3, milliseconds: 100));
    await hold.up();
    await tester.pumpAndSettle();
    expect(find.text('Ebeveyn çıkışı'), findsOneWidget);

    for (final d in ['1', '1', '1', '1']) {
      await tester.tap(find.byKey(Key('pin.$d')));
    }
    await tester.pumpAndSettle();
    expect(find.text('PIN yanlış · 4 deneme kaldı'), findsOneWidget);

    for (final d in ['2', '5', '8', '0']) {
      await tester.tap(find.byKey(Key('pin.$d')));
    }
    await tester.pumpAndSettle();
    expect(api.calls, ['exit 1111', 'exit 2580']);
    expect(find.text('Ebeveyn çıkışı'), findsNothing);
  });

  testWidgets('a parent sets the exit PIN by typing it twice', (tester) async {
    _phone(tester);
    final repo = _ParentRepo();
    await tester.pumpWidget(_app(const ConnectPhoneScreen(familyId: 'f1', childId: 'c1'), parent: repo));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    await tester.scrollUntilVisible(find.byKey(const Key('phone.exitPin.edit')), 200);
    await tester.ensureVisible(find.byKey(const Key('phone.exitPin.edit')));
    await tester.pumpAndSettle();
    expect(find.text('PIN yok'), findsOneWidget);
    await tester.tap(find.byKey(const Key('phone.exitPin.edit')));
    await tester.pumpAndSettle();
    expect(find.text('Yeni PIN belirle'), findsOneWidget);
    for (final d in ['2', '5', '8', '0']) {
      await tester.tap(find.byKey(Key('pin.$d')));
    }
    await tester.pump();
    expect(find.text("PIN'i tekrar gir"), findsOneWidget);
    for (final d in ['2', '5', '8', '1']) {
      await tester.tap(find.byKey(Key('pin.$d')));
    }
    await tester.pump();
    expect(find.text('PIN\'ler aynı değil, baştan girin.'), findsOneWidget);
    for (final d in ['2', '5', '8', '0', '2', '5', '8', '0']) {
      await tester.tap(find.byKey(Key('pin.$d')));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(repo.calls.last, 'pin 2580');
    expect(find.text('Çıkış PIN\'i kaydedildi.'), findsOneWidget);
    expect(find.text('✓ PIN ayarlı'), findsOneWidget);
  });

  Future<void> typePin(WidgetTester tester, String pin) async {
    for (final d in pin.split('')) {
      await tester.tap(find.byKey(Key('pin.$d')));
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  Future<void> openPinSheet(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.scrollUntilVisible(find.byKey(const Key('phone.exitPin.edit')), 200);
    await tester.ensureVisible(find.byKey(const Key('phone.exitPin.edit')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('phone.exitPin.edit')));
    await tester.pumpAndSettle();
  }

  testWidgets('changing the exit PIN asks for the current one first', (tester) async {
    _phone(tester);
    final repo = _ParentRepo()..pinSet = true;
    await tester.pumpWidget(_app(const ConnectPhoneScreen(familyId: 'f1', childId: 'c1'), parent: repo, auth: FakeAuthenticator()));
    await openPinSheet(tester);

    expect(find.text("Şu anki PIN'i gir"), findsOneWidget);
    await typePin(tester, '9999');
    await typePin(tester, '2580');
    await typePin(tester, '2580');
    expect(find.text('Şu anki PIN yanlış, tekrar dene.'), findsOneWidget);
    expect(find.text("Şu anki PIN'i gir"), findsOneWidget);

    await typePin(tester, '1234');
    await typePin(tester, '2580');
    await typePin(tester, '2580');
    expect(repo.calls.last, 'pin 2580 current 1234');
    expect(find.text('Çıkış PIN\'i kaydedildi.'), findsOneWidget);
  });

  testWidgets('a forgotten exit PIN is reset only with the phone lock', (tester) async {
    _phone(tester);
    final repo = _ParentRepo()..pinSet = true;
    final auth = FakeAuthenticator(result: DeviceAuthResult.cancelled);
    await tester.pumpWidget(_app(const ConnectPhoneScreen(familyId: 'f1', childId: 'c1'), parent: repo, auth: auth));
    await openPinSheet(tester);

    await tester.tap(find.byKey(const Key('pin.reset')));
    await tester.pumpAndSettle();
    expect(find.text('Telefon kilidi doğrulanmadı, hiçbir şey değişmedi.'), findsOneWidget);
    expect(find.text("Şu anki PIN'i gir"), findsOneWidget);

    auth.result = DeviceAuthResult.ok;
    await tester.tap(find.byKey(const Key('pin.reset')));
    await tester.pumpAndSettle();
    expect(find.text('Yeni PIN belirle'), findsOneWidget);
    await typePin(tester, '4444');
    await typePin(tester, '4444');
    expect(repo.calls.last, 'pin 4444 reset');
  });

  testWidgets('a parent sees the pairing code, the phone and gives extra time', (tester) async {
    _phone(tester);
    final repo = _ParentRepo();
    await tester.pumpWidget(_app(const ConnectPhoneScreen(familyId: 'f1', childId: 'c1'), parent: repo));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Ela için telefon'), findsOneWidget);
    for (final d in ['4', '8', '2', '7', '1', '5']) {
      expect(find.descendant(of: find.byKey(const Key('phone.code')), matching: find.text(d)), findsOneWidget);
    }
    await tester.scrollUntilVisible(find.text("Ela'nın telefonu"), 200);
    expect(find.text("Ela'nın telefonu"), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Kilitli'), 200);
    expect(find.text('Kilitli'), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const Key('phone.give.15')), 200);
    await tester.tap(find.byKey(const Key('phone.give.15')));
    await tester.pump();
    expect(repo.calls, ['code c1', 'grant 15']);
  });

  testWidgets('the code screen shows the steps, waits for the phone and says when it connected', (tester) async {
    _phone(tester);
    final repo = _ParentRepo()..deviceList = [];
    await tester.pumpWidget(_app(const ConnectPhoneScreen(familyId: 'f1', childId: 'c1'), parent: repo));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text("Çocuğun telefonuna Hally'yi indir"), findsOneWidget);
    expect(find.byKey(const Key('phone.whatsapp')), findsOneWidget);
    expect(find.byKey(const Key('phone.copy')), findsOneWidget);
    expect(find.text('Telefon bekleniyor…'), findsOneWidget);
    expect(find.byKey(const Key('phone.paired')), findsNothing);

    // The child's phone uses the code; the screen notices on its next refresh.
    repo.deviceList = [ChildDevice(id: 'd2', name: null, pairedAt: DateTime.now(), lastSeenAt: DateTime.now())];
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const Key('phone.paired')), findsOneWidget);
    expect(find.text('Telefon bağlandı'), findsOneWidget);
    expect(find.text('Telefon bekleniyor…'), findsNothing);
  });

  test('a pasted message gives its six-digit code', () {
    const f = PairingCodeFormatter();
    TextEditingValue paste(String text) => f.formatEditUpdate(TextEditingValue.empty, TextEditingValue(text: text));
    expect(paste('Hally kodun: 482 913\nHally\'yi aç ve kodu gir.').text, '482913');
    expect(paste('482913').text, '482913');
    expect(paste('48a2').text, '482');
    expect(paste('12345678').text, '123456');
  });

  testWidgets('the approval card on Today approves a claim', (tester) async {
    _phone(tester);
    final repo = _ParentRepo();
    await tester.pumpWidget(_app(const Scaffold(body: SingleChildScrollView(child: ChildClaimsCard(familyId: 'f1'))), parent: repo));
    await tester.pumpAndSettle();

    expect(find.text('Ela: Odasını topladı'), findsOneWidget);
    await tester.tap(find.byKey(const Key('claim.approve.cl1')));
    await tester.pumpAndSettle();
    expect(repo.calls, ['approve cl1']);
    expect(find.text('Ela: Odasını topladı'), findsNothing);
  });

  testWidgets('on Android the child home asks for the lock permissions until both are granted', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(const KidShell(), kid: _KidApi(_home()), lock: const ChildLockStatus(supported: true, usageAccess: true)));
    await tester.pumpAndSettle();
    expect(find.text('Ekran kilidini aç'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('kid.lockSetup.usage')), matching: find.text('Aç')), findsNothing);
    expect(find.descendant(of: find.byKey(const Key('kid.lockSetup.overlay')), matching: find.text('Aç')), findsOneWidget);
    expect(find.text('Site filtresi (VPN)'), findsOneWidget);
    expect(find.text('Silinmeye karşı koruma'), findsOneWidget);
  });

  testWidgets('the setup card goes away once all four are on', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(const KidShell(), kid: _KidApi(_home()), lock: const ChildLockStatus(supported: true, usageAccess: true, overlay: true, running: true, web: true, admin: true)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('kid.lockSetup')), findsNothing);
  });

  testWidgets('on an iPad the card first asks only for Screen Time access', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(const KidShell(), kid: _KidApi(_home()), lock: const ChildLockStatus(supported: true, ios: true)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('kid.lockSetup.ios.access')), findsOneWidget);
    expect(find.byKey(const Key('kid.lockSetup.ios.free')), findsNothing);
    expect(find.text('Kullanım erişimi'), findsNothing);
    expect(find.text('Site filtresi (VPN)'), findsNothing);
  });

  testWidgets('on an iPad the Apple approval is the whole setup; the choices that open are optional', (tester) async {
    _phone(tester);
    final ipad = _IpadLock();
    await tester.pumpWidget(_app(const KidShell(), kid: _KidApi(_home()), ipad: ipad, lock: const ChildLockStatus(supported: true, ios: true)));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byKey(const Key('kid.lockSetup.ios.access')), matching: find.text('Aç')));
    await tester.pumpAndSettle();
    expect(ipad.picked, isEmpty);
    expect(find.byKey(const Key('kid.lockState.open')), findsOneWidget);
    await tester.tap(find.descendant(of: find.byKey(const Key('kid.lockSetup.ios.free')), matching: find.text('Değiştir')));
    await tester.pumpAndSettle();
    expect(ipad.picked, ['free']);
    expect(ipad.asked, 0);
  });

  testWidgets('later the app choices open only after a parent says yes on their phone', (tester) async {
    _phone(tester);
    final ipad = _IpadLock(fresh: false);
    await tester.pumpWidget(_app(const KidShell(), kid: _KidApi(_home()), ipad: ipad, lock: const ChildLockStatus(supported: true, ios: true, authorized: true)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('kid.lockSetup.ios.edit')));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byKey(const Key('kid.lockSetup.ios.free')), matching: find.text('Değiştir')));
    await tester.pumpAndSettle();
    expect(find.text('Telefonundan onayla'), findsOneWidget);
    expect(ipad.asked, 1);
    expect(ipad.picked, isEmpty);

    ipad.state = AppPicksState.refused;
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('Onay verilmedi'), findsOneWidget);
    expect(ipad.picked, isEmpty);

    await tester.tap(find.byKey(const Key('kid.approval.again')));
    await tester.pumpAndSettle();
    expect(ipad.asked, 2);
    ipad.state = AppPicksState.approved;
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('kid.approval')), findsNothing);
    expect(ipad.picked, ['free']);
  });

  testWidgets('the iPad says why its lock would not close the apps', (tester) async {
    _phone(tester);
    for (final (state, text) in [(IosLockState.noLimit, 'Günlük süre sınırı yok'), (IosLockState.paused, 'Ücretsiz planda'), (IosLockState.up, 'Süre doldu')]) {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_app(const KidShell(), kid: _KidApi(_home()), lock: ChildLockStatus(supported: true, ios: true, authorized: true, running: true, state: state)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('kid.lockSetup.ios.edit')));
      await tester.pumpAndSettle();
      expect(find.byKey(Key('kid.lockState.${state.name}')), findsOneWidget);
      expect(find.textContaining(text), findsOneWidget);
    }
  });

  testWidgets('saving a pick closes the choices and says what shows on the phone', (tester) async {
    _phone(tester);
    for (final (named, sent, text) in [(1, true, 'artık telefonunda görünür'), (0, true, 'Henüz ad yazmadın'), (1, false, 'henüz telefonuna gönderilemedi')]) {
      final ipad = _IpadLock();
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_app(const KidShell(),
          kid: _KidApi(_home()),
          ipad: ipad,
          liveLock: () => ChildLockStatus(supported: true, ios: true, authorized: true, running: true, named: ipad.picked.length * named, namedSent: sent)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('kid.lockSetup.ios.edit')));
      await tester.pumpAndSettle();
      final row = find.byKey(const Key('kid.lockSetup.ios.named'));
      await tester.tap(find.descendant(of: row, matching: find.text('Değiştir')));
      await tester.pumpAndSettle();
      expect(ipad.picked, ['named']);
      expect(row, findsNothing);
      expect(find.textContaining(text), findsOneWidget);
    }
  });

  testWidgets('a finished iPad setup leaves only the parent link', (tester) async {
    _phone(tester);
    await tester.pumpWidget(
        _app(const KidShell(), kid: _KidApi(_home()), lock: const ChildLockStatus(supported: true, ios: true, authorized: true, free: 2, running: true)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('kid.lockSetup')), findsNothing);
    expect(find.byKey(const Key('kid.lockSetup.ios.edit')), findsOneWidget);
  });

  testWidgets('on an iPad Hally stays open when time is up and the child can ask for more', (tester) async {
    _phone(tester);
    final api = _KidApi(_home(screen: const ChildScreen(goalMinutes: 60, limitMinutes: 60, usedSeconds: 3600, locked: true)));
    await tester.pumpWidget(_app(const KidShell(), kid: api, lock: const ChildLockStatus(ios: true)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('kid.lock')), findsNothing);
    expect(find.byKey(const Key('kid.nav')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('kid.timeUp.ask')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('kid.timeUp.ask')));
    await tester.pumpAndSettle();
    expect(api.calls, ['ask 15']);
  });

  testWidgets('on an iPad bedtime still closes the day in Hally', (tester) async {
    _phone(tester);
    final api = _KidApi(_home(screen: const ChildScreen(goalMinutes: 60, limitMinutes: 60, locked: true, bedtime: true)));
    await tester.pumpWidget(_app(const KidShell(), kid: api, lock: const ChildLockStatus(ios: true)));
    // The night page breathes for ever, so no pumpAndSettle.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(KidNightView), findsOneWidget);
  });
}
