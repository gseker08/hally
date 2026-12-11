import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/api/api_client.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/assistant/assistant_repository.dart';
import 'package:hally/features/assistant/assistant_screen.dart';
import 'package:hally/features/assistant/briefing.dart';
import 'package:hally/features/bedtime/bedtime.dart';
import 'package:hally/features/assistant/voice_input.dart';
import 'package:hally/features/assistant/voice_launch.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hally/features/capture/capture_models.dart';
import 'package:hally/features/capture/capture_repository.dart';
import 'package:hally/features/notifications/push.dart';
import 'package:hally/features/planning/planning_repository.dart';
import 'package:hally/features/privacy/ai_consent.dart';
import 'package:hally/features/privacy/privacy_repository.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

const _me = Me(id: 'u1', displayName: 'Ayşe', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Yılmaz')]);

class _FakeAssistant implements AssistantRepository {
  final sent = <(String, String?)>[];
  Object? error;
  int? heavyUse;

  @override
  Future<AssistantReply> send(String familyId, String text, {String? conversationId}) async {
    sent.add((text, conversationId));
    if (error != null) throw error!;
    final proposals = text.contains('ekle')
        ? [
            Proposal.fromJson({
              'id': 'p1',
              'kind': 'CreateEvent',
              'status': 'Pending',
              'payload': {'title': 'Yüzme dersi', 'date': '2026-11-14', 'time': '17:00', 'needsInfo': <String>[], 'confidence': 'medium'},
            }),
          ]
        : <Proposal>[];
    if (text.contains('hazırladım') || text.contains('kontrol ettim')) {
      final tasks = [
        TaskItem(
            id: 't1',
            title: text.contains('kontrol') ? "Ela'nın ödev kontrolü" : "Deniz'in yüzme çantasını hazırla",
            dueAt: _todayAt(text.contains('kontrol') ? 19 : 17),
            allDay: false,
            state: 'Open'),
        if (text.contains('kontrol')) TaskItem(id: 't2', title: "Deniz'in ödev kontrolü", dueAt: _todayAt(19, 30), allDay: false, state: 'Open'),
      ];
      return AssistantReply(
        conversationId: 'c1',
        reply: ChatEntry(id: 'm${sent.length}', fromUser: false, text: 'Tamamlandı olarak işaretleyeyim mi?', taskSuggestions: tasks),
      );
    }
    return AssistantReply(
      heavyUseNotice: heavyUse,
      conversationId: 'c1',
      reply: ChatEntry(
          id: 'm${sent.length}', fromUser: false, text: proposals.isEmpty ? 'Yarın: Okul gezisi (09:00)' : 'Ekledim, onayını bekliyor.', proposals: proposals),
    );
  }
}

DateTime _todayAt(int h, [int m = 0]) {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day, h, m);
}

class _FakeCapture extends Fake implements CaptureRepository {
  final approved = <String>[];
  final rejected = <String>[];

  @override
  Future<void> approve(String familyId, String proposalId, ProposalEdits edits) async => approved.add(proposalId);

  @override
  Future<void> reject(String familyId, String proposalId) async => rejected.add(proposalId);
}

class _FakePlanning extends Fake implements PlanningRepository {
  final completed = <String>[];
  final reopened = <String>[];

  @override
  Future<void> completeTask(String familyId, String taskId) async => completed.add(taskId);

  @override
  Future<void> reopenTask(String familyId, String taskId) async => reopened.add(taskId);
}

class _FakeBriefing implements BriefingRepository {
  final asked = <(bool, String)>[];
  String? morning;
  bool fail = false;

  @override
  Future<Briefing> get(String familyId, {required bool tomorrow, required String lang}) async {
    asked.add((tomorrow, lang));
    if (fail) throw Exception('offline');
    return Briefing(
      tomorrow: tomorrow,
      greeting: tomorrow ? 'İyi günler Ayşe! Yarın perşembe.' : 'Günaydın Ayşe! Bugün çarşamba.',
      lines: const [
        BriefingLine(kind: 'Event', emoji: '📅', text: '16:00 Yüzme (Ela)'),
        BriefingLine(kind: 'Tasks', emoji: '✅', text: '2 iş var'),
      ],
      speech: 'Günaydın Ayşe! 16:00 Yüzme (Ela). 2 iş var.',
      shortSpeech: 'Günaydın Ayşe! 1 etkinlik ve 2 iş var.',
    );
  }

  @override
  Future<String?> time(String familyId) async => morning;

  @override
  Future<String?> setTime(String familyId, String? time) async => morning = time;
}

class _FakeSpeaker implements StorySpeaker {
  final spoken = <String>[];
  int stops = 0;
  void Function()? _done;

  void finish() => _done?.call();

  @override
  Future<void> speak(String text, {required String language, required void Function() onDone}) async {
    spoken.add(text);
    _done = onDone;
  }

  @override
  Future<void> stop() async => stops++;
}

class _MemoryConsent implements AiConsentStorage {
  bool granted = false;

  @override
  Future<bool> read() async => granted;

  @override
  Future<void> write(bool value) async => granted = value;
}

/// Speech to text that "hears" whatever the test says.
class _FakeVoice implements VoiceInput {
  bool ready = true;
  String? localeId;
  void Function(String)? _onText;
  void Function(String)? _onDone;

  bool get listening => _onDone != null;

  void say(String words) => _onText?.call(words);

  void finish(String words) {
    final done = _onDone;
    _onDone = null;
    done?.call(words);
  }

  @override
  Future<bool> ensureReady() async => ready;

  @override
  Future<void> listen({required String localeId, required void Function(String words) onText, required void Function(String words) onDone}) async {
    this.localeId = localeId;
    _onText = onText;
    _onDone = onDone;
  }

  @override
  Future<void> stop() async => finish('Yarın okul var mı');

  @override
  Future<void> cancel() async => _onDone = null;
}

class _MemoryNotes implements HeavyUseNoticeStore {
  String? month;

  @override
  Future<String?> lastMonth() async => month;

  @override
  Future<void> remember(String value) async => month = value;
}

Widget _app(_FakeAssistant repo, _MemoryConsent consent,
        {_MemoryNotes? notes,
        _FakePlanning? planning,
        _FakeCapture? capture,
        _FakeVoice? voice, bool startVoice = false, _FakeBriefing? briefing, _FakeSpeaker? speaker, bool startBriefing = false}) =>
    ProviderScope(
      overrides: [
        planningRepositoryProvider.overrideWithValue(planning ?? _FakePlanning()),
        heavyUseNoticeStoreProvider.overrideWithValue(notes ?? _MemoryNotes()),
        captureRepositoryProvider.overrideWithValue(capture ?? _FakeCapture()),
        briefingRepositoryProvider.overrideWithValue(briefing ?? _FakeBriefing()),
        briefingSpeakerProvider.overrideWithValue(speaker ?? _FakeSpeaker()),
        voiceInputProvider.overrideWithValue(voice ?? _FakeVoice()),
        meProvider.overrideWith((ref) async => _me),
        assistantRepositoryProvider.overrideWithValue(repo),
        aiConsentStorageProvider.overrideWithValue(consent),
        privacyInfoProvider.overrideWith(
          (ref) async => const PrivacyInfo(aiProviderNoTraining: false, aiProviderName: 'TestAI', originalsRetentionDays: 30),
        ),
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
        home: AssistantScreen(startVoice: startVoice, startBriefing: startBriefing),
      ),
    );

void main() {
  testWidgets('Plus after 300 messages: a calm note once a month, and Hally keeps answering', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final repo = _FakeAssistant()..heavyUse = 300;
    final notes = _MemoryNotes();
    await tester.pumpWidget(_app(repo, _MemoryConsent()..granted = true, notes: notes));
    await tester.pumpAndSettle();

    for (final q in ['Cumartesi ne var?', 'Pazar ne var?']) {
      await tester.enterText(find.byKey(const Key('assistant.input')), q);
      await tester.tap(find.byKey(const Key('assistant.send')));
      await tester.pumpAndSettle();
    }

    expect(find.text('Yarın: Okul gezisi (09:00)'), findsNWidgets(2), reason: 'nothing stops at 300');
    expect(find.textContaining('Bu ay Hally\'yi çok kullandın: ailece 300 mesajı geçtiniz'), findsOneWidget, reason: 'once a month');
    expect(find.textContaining('Hally Plus'), findsNothing, reason: 'no upsell, no ads');
  });

  testWidgets('Plus hidden cap: Hally says calmly when it reopens and never names the number', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final repo = _FakeAssistant()..error = ApiException(429, 'assistant.monthly_limit', 'paused', resetsAt: DateTime(2027, 1, 1));
    await tester.pumpWidget(_app(repo, _MemoryConsent()..granted = true));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('assistant.input')), 'Cumartesi ne var?');
    await tester.tap(find.byKey(const Key('assistant.send')));
    await tester.pumpAndSettle();

    expect(find.textContaining('asistan 1 Ocak tarihinde yeniden açılacak'), findsOneWidget);
    expect(find.textContaining('1000'), findsNothing);
    expect(find.textContaining('Hally Plus'), findsNothing);
  });

  testWidgets('starter question gets an answer and the conversation continues', (tester) async {
    // A phone-sized surface: the default 800x600 test window leaves the starters under the input bar.
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final repo = _FakeAssistant();
    final consent = _MemoryConsent();
    await tester.pumpWidget(_app(repo, consent));
    await tester.pumpAndSettle();

    final starter = find.byKey(const Key('assistant.starter.0'));
    await tester.ensureVisible(starter);
    await tester.pumpAndSettle();

    // The first message asks for the AI consent; "Not now" sends nothing.
    await tester.tap(starter);
    await tester.pumpAndSettle();
    expect(find.textContaining('TestAI'), findsOneWidget);
    await tester.tap(find.byKey(const Key('aiConsent.decline')));
    await tester.pumpAndSettle();
    expect(repo.sent, isEmpty);
    expect(consent.granted, isFalse);

    await tester.tap(starter);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('aiConsent.accept')));
    await tester.pumpAndSettle();
    expect(consent.granted, isTrue);
    expect(find.text('Yarın ne lazım?'), findsOneWidget);
    expect(find.text('Yarın: Okul gezisi (09:00)'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('assistant.input')), 'Yarın 17:00\'de yüzme dersi ekle');
    await tester.tap(find.byKey(const Key('assistant.send')));
    await tester.pumpAndSettle();
    expect(repo.sent.last.$2, 'c1', reason: 'follow-up messages stay in the same conversation');
    expect(find.byKey(const Key('assistant.proposal.p1')), findsOneWidget);
    expect(find.text('Yüzme dersi'), findsOneWidget);
    expect(find.byKey(const Key('assistant.proposal.p1.accept')), findsOneWidget);
  });

  testWidgets('speaking sends the words as a message', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final repo = _FakeAssistant();
    final consent = _MemoryConsent()..granted = true;
    final voice = _FakeVoice();
    await tester.pumpWidget(_app(repo, consent, voice: voice));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('assistant.voice')));
    await tester.pumpAndSettle();
    expect(voice.listening, isTrue);
    expect(voice.localeId, 'tr_TR');
    expect(find.text('Dinliyorum… konuşabilirsin'), findsOneWidget);

    // Words appear in the field while the parent speaks; the message goes when they stop.
    voice.say('Yarın saat beşte');
    await tester.pump();
    expect(find.text('Yarın saat beşte'), findsOneWidget);
    voice.finish('Yarın saat beşte yüzme dersi ekle');
    await tester.pumpAndSettle();
    expect(repo.sent.single.$1, 'Yarın saat beşte yüzme dersi ekle');
    expect(find.byKey(const Key('assistant.proposal.p1')), findsOneWidget);

    // The stop button sends what was heard so far.
    await tester.tap(find.byKey(const Key('assistant.voice')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('assistant.voice')));
    await tester.pumpAndSettle();
    expect(repo.sent.last.$1, 'Yarın okul var mı');

    // Silence sends nothing.
    await tester.tap(find.byKey(const Key('assistant.voice')));
    await tester.pumpAndSettle();
    voice.finish('');
    await tester.pumpAndSettle();
    expect(repo.sent, hasLength(2));
    expect(find.text('Seni duyamadım. Tekrar dener misin?'), findsOneWidget);
  });

  testWidgets('voice asks for the AI consent before listening, and opens listening from the widget link', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final consent = _MemoryConsent();
    final voice = _FakeVoice();
    await tester.pumpWidget(_app(_FakeAssistant(), consent, voice: voice, startVoice: true));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('aiConsent.decline')), findsOneWidget);
    expect(voice.listening, isFalse);
    await tester.tap(find.byKey(const Key('aiConsent.accept')));
    await tester.pumpAndSettle();
    expect(voice.listening, isTrue);

    expect(isVoiceLaunchUri(Uri.parse('hally://voice')), isTrue);
    expect(isVoiceLaunchUri(Uri.parse('hally://timer/stop')), isFalse);
    expect(isVoiceLaunchUri(null), isFalse);
  });

  testWidgets('a phone without a recognizer says so', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final voice = _FakeVoice()..ready = false;
    await tester.pumpWidget(_app(_FakeAssistant(), _MemoryConsent()..granted = true, voice: voice));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('assistant.voice')));
    await tester.pumpAndSettle();
    expect(voice.listening, isFalse);
    expect(find.textContaining('Mikrofon kullanılamıyor'), findsOneWidget);
  });

  testWidgets('"Bugün ne var?" is read aloud without the AI or its consent, with Durdur, Tekrar oku and Daha kısa', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final repo = _FakeAssistant();
    final consent = _MemoryConsent();
    final briefing = _FakeBriefing();
    final speaker = _FakeSpeaker();
    await tester.pumpWidget(_app(repo, consent, briefing: briefing, speaker: speaker));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('assistant.input')), 'Bugün ne var?');
    await tester.tap(find.byKey(const Key('assistant.send')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('aiConsent.decline')), findsNothing, reason: 'no AI involved');
    expect(repo.sent, isEmpty);
    expect(briefing.asked.single, (false, 'tr'));
    expect(find.text('Günaydın Ayşe! Bugün çarşamba.'), findsOneWidget);
    expect(find.text('📅  16:00 Yüzme (Ela)'), findsOneWidget);
    expect(speaker.spoken.single, 'Günaydın Ayşe! 16:00 Yüzme (Ela). 2 iş var.');

    await tester.tap(find.text('Durdur'));
    await tester.pumpAndSettle();
    expect(speaker.stops, greaterThan(0));
    await tester.tap(find.text('Daha kısa'));
    await tester.pumpAndSettle();
    expect(speaker.spoken.last, 'Günaydın Ayşe! 1 etkinlik ve 2 iş var.');
    speaker.finish();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tekrar oku'));
    await tester.pumpAndSettle();
    expect(speaker.spoken.last, 'Günaydın Ayşe! 16:00 Yüzme (Ela). 2 iş var.');

    await tester.enterText(find.byKey(const Key('assistant.input')), 'yarın neler var');
    await tester.tap(find.byKey(const Key('assistant.send')));
    await tester.pumpAndSettle();
    expect(briefing.asked.last, (true, 'tr'));
    expect(find.text('İyi günler Ayşe! Yarın perşembe.'), findsOneWidget);

    briefing.fail = true;
    await tester.enterText(find.byKey(const Key('assistant.input')), 'Bugün ne var');
    await tester.tap(find.byKey(const Key('assistant.send')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Günün özetini şu an alamadım'), findsOneWidget);
  });

  testWidgets('the morning notification opens the summary playing; the sun icon sets the time', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final briefing = _FakeBriefing();
    final speaker = _FakeSpeaker();
    await tester.pumpWidget(_app(_FakeAssistant(), _MemoryConsent(), briefing: briefing, speaker: speaker, startBriefing: true));
    await tester.pumpAndSettle();
    expect(speaker.spoken, hasLength(1));
    expect(find.text('Günaydın Ayşe! Bugün çarşamba.'), findsOneWidget);

    await tester.tap(find.byKey(const Key('assistant.morning')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('assistant.settings.morning')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('briefing.morning.switch')));
    await tester.pumpAndSettle();
    expect(find.text('07:30'), findsOneWidget);
    await tester.tap(find.byKey(const Key('briefing.morning.save')));
    await tester.pumpAndSettle();
    expect(briefing.morning, '07:30');
    expect(find.text("Her sabah 07:30'da günün özeti gelecek."), findsOneWidget);

    expect(pushRoute({'kind': 'MorningBriefing'}), '/assistant?briefing=1');
  });

  test('only plain day questions skip the AI', () {
    expect(briefingDayOf('Bugün ne var?'), BriefingDay.today);
    expect(briefingDayOf('  yarın  neler var '), BriefingDay.tomorrow);
    expect(briefingDayOf('Hally, bugün ne var'), BriefingDay.today);
    expect(briefingDayOf("What's on tomorrow?"), BriefingDay.tomorrow);
    expect(briefingDayOf('Bu hafta ne var?'), isNull);
    expect(briefingDayOf('Yarın ne lazım?'), isNull);
    expect(briefingDayOf('Yarın 17:00 de yüzme ekle'), isNull);
  });

  test('speech language follows the app language', () {
    expect(voiceLocaleFor('tr'), 'tr_TR');
    expect(voiceLocaleFor('en'), 'en_US');
  });

  testWidgets('"Yüzme çantasını hazırladım": nothing is completed until the parent taps Tamamla, and Geri al reopens', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final repo = _FakeAssistant();
    final planning = _FakePlanning();
    await tester.pumpWidget(_app(repo, _MemoryConsent()..granted = true, planning: planning));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('assistant.input')), 'Yüzme çantasını hazırladım');
    await tester.tap(find.byKey(const Key('assistant.send')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('assistant.done.m1')), findsOneWidget);
    expect(find.text("Deniz'in yüzme çantasını hazırla"), findsOneWidget);
    expect(planning.completed, isEmpty, reason: 'Hally only suggests');

    await tester.tap(find.byKey(const Key('assistant.done.confirm.m1')));
    await tester.pumpAndSettle();
    expect(planning.completed, ['t1']);
    expect(find.text('Tamamlandı'), findsOneWidget);

    await tester.tap(find.byKey(const Key('assistant.done.undo')));
    await tester.pumpAndSettle();
    expect(planning.reopened, ['t1']);
    expect(find.byKey(const Key('assistant.done.confirm.m1')), findsOneWidget);
  });

  testWidgets('two matching tasks: one row at a time, or Vazgeç keeps them open', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final repo = _FakeAssistant();
    final planning = _FakePlanning();
    await tester.pumpWidget(_app(repo, _MemoryConsent()..granted = true, planning: planning));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('assistant.input')), 'Ödevleri kontrol ettim');
    await tester.tap(find.byKey(const Key('assistant.send')));
    await tester.pumpAndSettle();

    expect(find.text('Hepsini tamamla'), findsOneWidget);
    await tester.tap(find.byKey(const Key('assistant.done.row.t2')));
    await tester.pumpAndSettle();
    expect(planning.completed, ['t2']);

    await tester.tap(find.byKey(const Key('assistant.done.dismiss.m1')));
    await tester.pumpAndSettle();
    expect(find.text('Görev açık kaldı.'), findsOneWidget);
    expect(planning.completed, ['t2'], reason: 'the other task stays open');
  });

  test('app icon shortcuts: four for parents, Alışveriş and Bugün for caregivers', () {
    final l10n = lookupAppLocalizations(const Locale('tr'));
    expect(shortcutItemsFor(l10n, caregiver: false).map((s) => s.localizedTitle), ['Yakala', "Hally'ye söyle", 'Alışveriş listesi', 'Bugün']);
    expect(shortcutItemsFor(l10n, caregiver: true).map((s) => s.type), [shoppingShortcutType, todayShortcutType]);
    expect(shortcutTarget(captureShortcutType), (route: '/capture?mode=photo', replace: false));
    expect(shortcutTarget(voiceShortcutType)?.route, '/assistant?voice=1');
    expect(shortcutTarget(todayShortcutType), (route: '/today', replace: true));
    expect(shortcutTarget('something.else'), isNull);
  });

  testWidgets('a suggestion in the chat is accepted right there, the same call as the review screen', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final capture = _FakeCapture();
    await tester.pumpWidget(_app(_FakeAssistant(), _MemoryConsent()..granted = true, capture: capture));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('assistant.input')), 'Yarın 17:00 yüzme dersi ekle');
    await tester.tap(find.byKey(const Key('assistant.send')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('assistant.proposal.p1.accept')));
    await tester.pumpAndSettle();

    expect(capture.approved, ['p1']);
    expect(find.text('Eklendi: Yüzme dersi'), findsOneWidget);
    expect(find.byKey(const Key('assistant.proposal.p1.accept')), findsNothing);
  });

  testWidgets('"Cevapları sesli oku" is off by default; turned on, Hally reads its reply', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final speaker = _FakeSpeaker();
    await tester.pumpWidget(_app(_FakeAssistant(), _MemoryConsent()..granted = true, speaker: speaker));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('assistant.input')), 'Cumartesi ne var?');
    await tester.tap(find.byKey(const Key('assistant.send')));
    await tester.pumpAndSettle();
    expect(speaker.spoken, isEmpty);

    await tester.tap(find.byKey(const Key('assistant.morning')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('assistant.settings.speak')));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('assistant.input')), 'Pazar ne var?');
    await tester.tap(find.byKey(const Key('assistant.send')));
    await tester.pumpAndSettle();
    expect(speaker.spoken, ['Yarın: Okul gezisi (09:00)']);
    expect(find.byKey(const Key('assistant.stopSpeaking')), findsOneWidget);
  });
}
