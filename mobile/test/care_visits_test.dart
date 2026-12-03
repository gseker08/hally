import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/elder/care_visits.dart';
import 'package:hally/features/elder/elder.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/features/health/health_repository.dart';
import 'package:hally/features/health/health_screen.dart';
import 'package:hally/features/messages/chat_realtime.dart';
import 'package:hally/features/notifications/push.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

const _me = Me(id: 'u1', displayName: 'Güler', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Şeker')]);
const _ayten = ChildProfile(id: 'e1', firstName: 'Ayten', birthYear: 1948, color: 'sky', kind: 'Elder', relation: 'Mother');
const _family = FamilyDetails(
  id: 'f1',
  name: 'Şeker',
  timeZoneId: 'Europe/Istanbul',
  members: [
    FamilyMember(userId: 'u1', displayName: 'Güler Şeker', role: 'Parent'),
    FamilyMember(userId: 'u2', displayName: 'Mert Şeker', role: 'Parent'),
  ],
  children: [_ayten],
  caresForChildren: false,
  caresForElders: true,
);

String get _today => visitDays[DateTime.now().weekday - 1];

class _Visits implements CareVisitsRepository {
  final calls = <String>[];
  var plan = <VisitPlanRow>[];
  final logs = <VisitLog>[];
  EmergencyCard card = const EmergencyCard(
    personId: 'e1',
    firstName: 'Ayten',
    age: 78,
    bloodType: 'A+',
    allergies: 'Penisilin',
    medications: [EmergencyMedication(name: 'Beloc', dose: '50 mg', times: ['08:00', '20:00'])],
    contacts: [EmergencyContact(name: 'Mert', relation: 'Oğlu', phone: '0532 000 00 00')],
  );

  Visits get _v => Visits(
      personId: 'e1',
      plan: List.of(plan),
      lastCallAt: logs.where((l) => l.kind == 'Call').firstOrNull?.at,
      lastVisitAt: DateTime.now().subtract(const Duration(days: 9)),
      recent: List.of(logs));

  @override
  Future<Visits> visits(String familyId, String personId) async => _v;

  @override
  Future<Visits> savePlan(String familyId, String personId, List<VisitPlanRow> rows) async {
    calls.add('plan ${rows.map((r) => '${r.day}/${r.userId}/${r.kind}').join(',')}');
    plan = [for (final (i, r) in rows.indexed) VisitPlanRow(id: 'p$i', day: r.day, userId: r.userId, userName: r.userId == 'u2' ? 'Mert' : 'Güler', kind: r.kind)];
    return _v;
  }

  @override
  Future<Visits> done(String familyId, String personId, String kind, {String? note}) async {
    calls.add('done $kind');
    logs.insert(0, VisitLog(id: 'l${logs.length}', userId: 'u1', userName: 'Güler', kind: kind, at: DateTime.now()));
    return _v;
  }

  @override
  Future<Visits> deleteLog(String familyId, String personId, String logId) async => _v;

  @override
  Future<EmergencyCard> emergencyCard(String familyId, String personId) async => card;

  @override
  Future<EmergencyShare> shareEmergencyCard(String familyId, String personId) async {
    calls.add('share');
    return EmergencyShare(
        url: 'https://x/s/t', shareText: 'Ayten için acil durum kartı', whatsAppUrl: 'https://wa.me/?text=x', expiresAt: DateTime.now().add(const Duration(hours: 24)));
  }
}

class _Health implements HealthRepository {
  final calls = <String>[];
  var questions = <AppointmentQuestion>[];
  String? note;
  var contacts = <EmergencyContact>[];

  HealthCard get _card => HealthCard(childId: 'e1', contacts: contacts, appointments: [
        HealthAppointment(
            id: 'a1', eventId: 'ev1', title: 'Kardiyoloji', startsAt: DateTime.now().add(const Duration(days: 3)), doctor: 'Dr. Kaya', questions: questions, afterNote: note),
      ]);

  @override
  Future<HealthCard> card(String familyId, String childId) async => _card;

  @override
  Future<HealthCard> addQuestion(String familyId, String childId, String appointmentId, String text) async {
    calls.add('q $text');
    questions = [...questions, AppointmentQuestion(id: 'q${questions.length}', text: text)];
    return _card;
  }

  @override
  Future<HealthCard> questionDone(String familyId, String childId, String appointmentId, String questionId, bool done) async {
    calls.add('done $questionId $done');
    questions = [for (final q in questions) q.id == questionId ? AppointmentQuestion(id: q.id, text: q.text, done: done) : q];
    return _card;
  }

  @override
  Future<HealthCard> deleteQuestion(String familyId, String childId, String appointmentId, String questionId) async => _card;

  @override
  Future<HealthCard> saveAfterNote(String familyId, String childId, String appointmentId, String? n) async {
    calls.add('note $n');
    note = n;
    return _card;
  }

  @override
  Future<HealthCard> saveContacts(String familyId, String childId, List<EmergencyContact> c) async {
    calls.add('contacts ${c.map((x) => '${x.name}:${x.phone}').join(',')}');
    contacts = c;
    return _card;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _app(Widget home, {required _Visits visits, _Health? health, List<String>? opened}) => ProviderScope(
      overrides: [
        meProvider.overrideWith((ref) async => _me),
        familyProvider.overrideWith((ref, id) async => _family),
        careProfileStoreProvider.overrideWithValue(MemoryCareProfileStore()),
        careVisitsRepositoryProvider.overrideWithValue(visits),
        chatRealtimeProvider.overrideWithValue(NoChatRealtime()),
        if (health != null) healthRepositoryProvider.overrideWithValue(health),
        emergencyShareOpenerProvider.overrideWithValue((share, {required whatsApp}) async => opened?.add('${whatsApp ? 'wa' : 'share'} ${share.shareText}')),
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

void main() {
  test('a visit reminder opens that person\'s rota', () {
    expect(pushRoute({'kind': 'VisitTurn', 'targetId': 'e1'}), '/visits?person=e1');
    expect(pushRoute({'kind': 'VisitOverdue', 'targetId': 'e1'}), '/visits?person=e1');
  });

  testWidgets('Ziyaret sırası: set up the week, then "Aradım"', (tester) async {
    _phone(tester);
    final visits = _Visits();
    await tester.pumpWidget(_app(const VisitsScreen(personId: 'e1'), visits: visits));
    await tester.pumpAndSettle();

    expect(find.text('Annem · Ziyaret sırası'), findsOneWidget);
    expect(find.text('9 gün önce'), findsOneWidget);
    expect(find.textContaining('Henüz sıra yok'), findsOneWidget);

    await tester.tap(find.byKey(const Key('visit.editPlan')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('visit.addRow')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('visit.addRow')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('visit.who.1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mert').last);
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byKey(const Key('visit.kind.1')), matching: find.text('Ziyaret')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('visit.savePlan')));
    await tester.pumpAndSettle();
    final tomorrow = visitDays[DateTime.now().weekday % 7];
    expect(visits.calls, ['plan $_today/u1/Call,$tomorrow/u2/Visit']);
    expect(find.text('Bugün'), findsOneWidget, reason: 'today\'s turn is marked');
    expect(find.textContaining('Sen'), findsOneWidget);

    await tester.tap(find.byKey(const Key('visit.called')));
    await tester.pumpAndSettle();
    expect(find.text('Kaydedildi, ailen görebilir'), findsOneWidget);
    expect(find.text('Güler aradı'), findsOneWidget);
    expect(visits.calls.last, 'done Call');
  });

  testWidgets('Acil durum kartı: allergies first, contacts, a 24-hour WhatsApp link', (tester) async {
    _phone(tester);
    final visits = _Visits();
    final health = _Health();
    final opened = <String>[];
    await tester.pumpWidget(_app(const EmergencyCardScreen(personId: 'e1'), visits: visits, health: health, opened: opened));
    await tester.pumpAndSettle();

    expect(find.text('78 yaş · Kan grubu A+'), findsOneWidget);
    expect(find.text('Penisilin'), findsOneWidget);
    expect(find.text('Beloc · 50 mg · 08:00, 20:00'), findsOneWidget);
    expect(find.text('Mert (Oğlu)'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('emergency.whatsapp')));
    await tester.tap(find.byKey(const Key('emergency.whatsapp')));
    await tester.pumpAndSettle();
    expect(opened, ['wa Ayten için acil durum kartı']);

    await tester.ensureVisible(find.byKey(const Key('emergency.editContacts')));
    await tester.tap(find.byKey(const Key('emergency.editContacts')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('contact.add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('contact.name.1')), 'Komşu Nermin');
    await tester.tap(find.byKey(const Key('contact.save')));
    await tester.pumpAndSettle();
    expect(find.text('Her kişi için ad ve telefon gir.'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('contact.phone.1')), '0533 111 22 33');
    await tester.tap(find.byKey(const Key('contact.save')));
    await tester.pumpAndSettle();
    expect(health.calls, ['contacts Mert:0532 000 00 00,Komşu Nermin:0533 111 22 33']);
  });

  testWidgets('an appointment keeps the questions for the doctor and the note after', (tester) async {
    _phone(tester);
    final health = _Health();
    await tester.pumpWidget(_app(const Scaffold(body: AppointmentDetailSheet(familyId: 'f1', childId: 'e1', appointmentId: 'a1')), visits: _Visits(), health: health));
    await tester.pumpAndSettle();

    expect(find.text('Doktora soracaklarımız'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('appt.question')), 'Beloc dozu düşer mi?');
    await tester.tap(find.byKey(const Key('appt.addQuestion')));
    await tester.pumpAndSettle();
    expect(find.text('Beloc dozu düşer mi?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('appt.q.q0')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('appt.note')), 'Doz aynı, 3 ay sonra kontrol.');
    await tester.ensureVisible(find.byKey(const Key('appt.saveNote')));
    await tester.tap(find.byKey(const Key('appt.saveNote')));
    await tester.pumpAndSettle();
    expect(health.calls, ['q Beloc dozu düşer mi?', 'done q0 true', 'note Doz aynı, 3 ay sonra kontrol.']);
    expect(find.text('Not kaydedildi, ailen görebilir'), findsOneWidget);
  });
}
