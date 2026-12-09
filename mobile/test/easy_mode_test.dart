import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/calls/calls_repository.dart';
import 'package:hally/features/calls/kid_call.dart';
import 'package:hally/features/easy_mode/easy_mode.dart';
import 'package:hally/features/elder/elder.dart';
import 'package:hally/features/elder/elder_alerts.dart';
import 'package:hally/features/elder/elder_care_repository.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/features/medications/medications_repository.dart';
import 'package:hally/features/messages/kid_chats.dart';
import 'package:hally/features/messages/messages_repository.dart';
import 'package:hally/features/notifications/device_notifications.dart';
import 'package:hally/features/notifications/push.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

const _me = Me(id: 'u1', displayName: 'Güler', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Şeker')]);
const _ayten = ChildProfile(id: 'e1', firstName: 'Ayten', birthYear: 1948, color: 'sky', kind: 'Elder', relation: 'Mother');

class _EasyApi implements EasyApi {
  final calls = <String>[];
  bool takenTwice = false;

  @override
  Future<EasyHome> home() async => EasyHome(
          personId: 'e1',
          firstName: 'Ayten',
          checkInBy: '10:00',
          checkedIn: false,
          consent: consent,
          askedBy: 'Güler Şeker',
          medications: [
            EasyMedication(id: 'm1', name: 'Beloc', dose: '50 mg', today: [DoseSlot(time: '08:00', at: DateTime.now().subtract(const Duration(minutes: 10)))]),
          ]);

  @override
  Future<void> checkIn() async => calls.add('checkin');

  @override
  Future<void> taken(String medicationId) async {
    calls.add('taken $medicationId');
    if (takenTwice) throw AlreadyTakenException();
    takenTwice = true;
  }

  @override
  Future<void> measureBloodPressure(int value, int value2, int? pulse) async => calls.add('bp $value/$value2 $pulse');

  String consent = 'given';

  @override
  Future<void> answerConsent(bool accept) async {
    calls.add('consent $accept');
    consent = accept ? 'given' : 'declined';
  }

  @override
  Future<HelpCall> help({double? latitude, double? longitude, double? accuracy, int? battery}) async {
    calls.add('help $latitude $battery');
    return HelpCall(id: 'h1', personId: 'e1', personName: 'Ayten', createdAt: DateTime.now(), latitude: latitude, longitude: longitude, battery: battery);
  }
}

class _Care implements ElderCareRepository {
  final calls = <String>[];
  var handled = false;
  var late = true;

  HelpCall get _help => HelpCall(
      id: 'h1',
      personId: 'e1',
      personName: 'Ayten',
      createdAt: DateTime.now().subtract(const Duration(minutes: 2)),
      latitude: 41.0,
      longitude: 29.0,
      battery: 61,
      handledByUserId: handled ? 'u2' : null,
      handledByName: handled ? 'Mert' : null);

  @override
  Future<List<ElderStatus>> status(String familyId) async =>
      [ElderStatus(personId: 'e1', firstName: 'Ayten', checkInBy: '10:00', late: late, hasEasyPhone: true, activeHelp: _help)];

  @override
  Future<HelpCall> help(String familyId, String helpId) async => _help;

  @override
  Future<HelpCall> handleHelp(String familyId, String helpId) async {
    calls.add('handle $helpId');
    handled = true;
    return _help;
  }

  @override
  Future<void> checkIn(String familyId, String personId) async {
    calls.add('checkin $personId');
    late = false;
  }

  @override
  Future<void> setCheckInTime(String familyId, String personId, String? time) async => calls.add('time $personId $time');
}

Widget _app(Widget home, {EasyApi? easy, ElderCareRepository? care}) => ProviderScope(
      overrides: [
        meProvider.overrideWith((ref) async => _me),
        familyProvider.overrideWith((ref, id) async => const FamilyDetails(
            id: 'f1', name: 'Şeker', timeZoneId: 'Europe/Istanbul', members: [], children: [_ayten], caresForChildren: false, caresForElders: true)),
        careProfileStoreProvider.overrideWithValue(MemoryCareProfileStore()),
        if (easy != null) easyApiProvider.overrideWithValue(easy),
        if (care != null) elderCareRepositoryProvider.overrideWithValue(care),
        kidChatListProvider.overrideWith((ref) async => const ChatList(chats: [], totalUnread: 0)),
        kidCallContactsProvider.overrideWith((ref) async => const [
              CallContact(to: 'u1', party: CallParty(identity: 'u1', name: 'Güler Şeker', kind: 'User')),
              CallContact(to: 'u2', party: CallParty(identity: 'u2', name: 'Mert', kind: 'User')),
            ]),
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

class _EasyHomeHost extends ConsumerWidget {
  const _EasyHomeHost(this.onHelp);

  final Future<void> Function() onHelp;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final home = ref.watch(easyHomeProvider).valueOrNull;
    return home == null ? const SizedBox() : EasyHomeView(home: home, onHelp: onHelp);
  }
}

class _ConsentHost extends ConsumerWidget {
  const _ConsentHost();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final home = ref.watch(easyHomeProvider).valueOrNull;
    if (home == null) return const SizedBox();
    return home.consent == 'pending' ? EasyConsentView(home: home) : EasyHomeView(home: home, onHelp: () async {});
  }
}

class _Tray extends NoDeviceNotifications {
  final shown = <String>[];

  @override
  Future<void> showHelpCall(NotificationTarget target, String title, String body, AppLocalizations l10n) async => shown.add('ring ${target.id} $title');

  @override
  Future<void> showPush(String route, String title, String body, AppLocalizations l10n, {bool message = false}) async => shown.add('push $route $title');

  @override
  Future<void> cancel(NotificationTarget target) async => shown.add('cancel ${target.type} ${target.id}');
}

void main() {
  test('a help call rings, and "handled" stops it and says who', () async {
    final tray = _Tray();
    final l10n = await AppLocalizations.delegate.load(const Locale('tr'));
    expect(await handleNotificationPush({'kind': 'HelpCall', 'familyId': 'f1', 'helpId': 'h1', 'title': 'Ayten yardım istiyor'}, tray, l10n), isTrue);
    await handleNotificationPush({'kind': 'HelpHandled', 'familyId': 'f1', 'helpId': 'h1', 'title': 'Mert, Ayten ile ilgileniyor'}, tray, l10n);
    expect(tray.shown, ['ring h1 Ayten yardım istiyor', 'cancel help h1', 'push /help?id=h1 Mert, Ayten ile ilgileniyor']);
    expect(pushRoute({'kind': 'HelpCall', 'helpId': 'h1'}), '/help?id=h1');
    expect(pushRoute({'kind': 'CheckInMissed', 'targetId': 'e1'}), '/today');
  });

  testWidgets('Kolay mod asks the relative for their health consent first; "Hayır" hides medicines and readings', (tester) async {
    _phone(tester);
    final api = _EasyApi()..consent = 'pending';
    await tester.pumpWidget(_app(const _ConsentHost(), easy: api));
    await tester.pumpAndSettle();

    expect(find.text('Merhaba Ayten'), findsOneWidget);
    expect(find.text("Güler, ilaçlarınızı ve tansiyon ölçümlerinizi Hally'de takip etmek istiyor."), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('easy.consent.more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('easy.consent.more')));
    await tester.pumpAndSettle();
    expect(find.textContaining('7 gün sonra silinir'), findsOneWidget);
    await tester.tap(find.text('Tamam'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const Key('easy.consent.no')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('easy.consent.no')));
    await tester.pumpAndSettle();
    expect(api.calls, ['consent false']);
    expect(find.byKey(const Key('easy.home')), findsOneWidget);
    expect(find.byKey(const Key('easy.taken.m1')), findsNothing);
    expect(find.byKey(const Key('easy.measure')), findsNothing);

    // Changing their mind on the same phone.
    await tester.tap(find.byKey(const Key('easy.consentOff')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('easy.consent.yes')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('easy.consent.yes')));
    await tester.pumpAndSettle();
    expect(api.calls, ['consent false', 'consent true']);
    expect(find.byKey(const Key('easy.taken.m1')), findsOneWidget);
  });

  testWidgets('Kolay mod: İyiyim, Aldım once, Tansiyon yaz', (tester) async {
    _phone(tester);
    final api = _EasyApi();
    await tester.pumpWidget(_app(_EasyHomeHost(() async {}), easy: api));
    await tester.pumpAndSettle();

    expect(find.text('Merhaba Ayten'), findsOneWidget);
    expect(find.text('Bugün henüz basmadın · kontrol saati 10:00'), findsOneWidget);
    expect(find.text('50 mg · Saat 08:00 ilacı'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Güler'), 300, scrollable: find.byType(Scrollable).first);
    expect(find.text('Güler'), findsOneWidget);
    expect(find.byKey(const Key('easy.newMed')), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const Key('easy.fine')), -300, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('easy.fine')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('easy.taken.m1')));
    await tester.pumpAndSettle();
    expect(find.text('Kaydedildi, ailen gördü'), findsOneWidget);
    await tester.tap(find.byKey(const Key('easy.taken.m1')));
    await tester.pumpAndSettle();
    expect(find.text('Bu saatin ilacı zaten işaretli.'), findsOneWidget);

    // The "Söyle" button sits above it now.
    await tester.ensureVisible(find.byKey(const Key('easy.measure')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('easy.measure')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('easy.measure.big')), '80');
    await tester.enterText(find.byKey(const Key('easy.measure.small')), '120');
    await tester.tap(find.byKey(const Key('easy.measure.save')));
    await tester.pumpAndSettle();
    expect(find.text('Büyük sayı, küçük sayıdan fazla olmalı.'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('easy.measure.big')), '400');
    await tester.enterText(find.byKey(const Key('easy.measure.small')), '80');
    await tester.tap(find.byKey(const Key('easy.measure.save')));
    await tester.pumpAndSettle();
    expect(find.text('Bir sayı yanlış yazılmış olabilir. Aletteki sayılara tekrar bak.'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('easy.measure.big')), '135');
    await tester.enterText(find.byKey(const Key('easy.measure.small')), '85');
    await tester.enterText(find.byKey(const Key('easy.measure.pulse')), '72');
    await tester.tap(find.byKey(const Key('easy.measure.save')));
    await tester.pumpAndSettle();

    // "12'ye 8" and "12,5'e 8", as people say it in Turkey, are saved as 120/80 and 125/80.
    await tester.tap(find.byKey(const Key('easy.measure')));
    await tester.pumpAndSettle();
    expect(find.text("12'ye 8 ya da 120/80 diye yazabilirsin."), findsOneWidget);
    await tester.enterText(find.byKey(const Key('easy.measure.big')), '12');
    await tester.enterText(find.byKey(const Key('easy.measure.small')), '8');
    await tester.enterText(find.byKey(const Key('easy.measure.pulse')), '99');
    await tester.pump();
    expect(find.text('120/80 olarak kaydedilecek'), findsOneWidget);
    await tester.tap(find.byKey(const Key('easy.measure.save')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('easy.measure')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('easy.measure.big')), '12,5');
    await tester.enterText(find.byKey(const Key('easy.measure.small')), '8');
    await tester.tap(find.byKey(const Key('easy.measure.save')));
    await tester.pumpAndSettle();
    expect(api.calls, ['checkin', 'taken m1', 'taken m1', 'bp 135/85 72', 'bp 120/80 99', 'bp 125/80 null']);
  });

  testWidgets('Yardım fires only after three seconds held', (tester) async {
    _phone(tester);
    var fired = 0;
    await tester.pumpWidget(_app(Scaffold(body: Center(child: HelpHoldButton(onHelp: () async => fired++)))));
    final button = find.byKey(const Key('easy.help'));

    // A short touch does nothing.
    final quick = await tester.startGesture(tester.getCenter(button));
    await tester.pump(const Duration(seconds: 1));
    await quick.up();
    await tester.pumpAndSettle();
    expect(fired, 0);

    final hold = await tester.startGesture(tester.getCenter(button));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Bırakma…'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await hold.up();
    await tester.pumpAndSettle();
    expect(fired, 1);
  });

  testWidgets('after Yardım the phone says the family knows, then who is coming', (tester) async {
    _phone(tester);
    final call = HelpCall(id: 'h1', personId: 'e1', personName: 'Ayten', createdAt: DateTime.now());
    await tester.pumpWidget(_app(EasyHelpSentView(help: call, onClose: () {})));
    expect(find.text('Ailene haber verildi'), findsOneWidget);
    expect(find.text('Konum gönderilemedi; ailen seni arayacak.'), findsOneWidget);
    expect(find.byKey(const Key('easy.112')), findsOneWidget);

    await tester.pumpWidget(_app(EasyHelpSentView(
        help: HelpCall(id: 'h1', personId: 'e1', personName: 'Ayten', createdAt: DateTime.now(), latitude: 41, longitude: 29, handledByUserId: 'u2', handledByName: 'Mert'),
        onClose: () {})));
    expect(find.text('Mert ilgileniyor'), findsOneWidget);
  });

  testWidgets('Today shows the help call and the missed check-in; the family takes them', (tester) async {
    _phone(tester);
    final care = _Care();
    await tester.pumpWidget(_app(const Scaffold(body: SingleChildScrollView(child: ElderAlertsCard(familyId: 'f1'))), care: care));
    await tester.pumpAndSettle();

    expect(find.text('Annem yardım istiyor'), findsOneWidget);
    expect(find.textContaining('pil %61'), findsOneWidget);
    expect(find.text('Annem bugün "İyiyim" demedi'), findsOneWidget);

    await tester.tap(find.byKey(const Key('help.take')));
    await tester.pumpAndSettle();
    expect(find.text('Mert ilgileniyor'), findsOneWidget);

    await tester.tap(find.byKey(const Key('checkIn.talked')));
    await tester.pumpAndSettle();
    expect(find.text('Annem bugün "İyiyim" demedi'), findsNothing);
    expect(care.calls, ['handle h1', 'checkin e1']);
  });
}
