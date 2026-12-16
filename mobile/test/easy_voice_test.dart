import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/assistant/voice_input.dart';
import 'package:hally/features/bedtime/bedtime.dart';
import 'package:hally/features/calls/calls_repository.dart';
import 'package:hally/features/calls/kid_call.dart';
import 'package:hally/features/easy_mode/easy_mode.dart';
import 'package:hally/features/easy_mode/easy_needs.dart';
import 'package:hally/features/easy_mode/easy_voice.dart';
import 'package:hally/features/easy_mode/easy_voice_parser.dart';
import 'package:hally/features/elder/elder_care_repository.dart';
import 'package:hally/features/medications/medications_repository.dart';
import 'package:hally/features/messages/kid_chats.dart';
import 'package:hally/features/messages/messages_repository.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

const _ayse = CallContact(to: 'u1', party: CallParty(identity: 'u1', name: 'Ayşe Şeker', kind: 'Parent', userId: 'u1'));
const _mert = CallContact(to: 'u2', party: CallParty(identity: 'u2', name: 'Mert', kind: 'Parent', userId: 'u2'));

EasyMedication _med(String id, String name) =>
    EasyMedication(id: id, name: name, today: [DoseSlot(time: '08:00', at: DateTime.now().subtract(const Duration(minutes: 10)))]);

final _beloc = _med('m1', 'Beloc');
final _glifor = _med('m2', 'Glifor');

class _Api implements EasyApi {
  final calls = <String>[];
  final needList = <EasyNeed>[];

  @override
  Future<List<EasyNeed>> needs() async => List.of(needList);

  @override
  Future<List<EasyNeed>> addNeed(String text, {bool neededToday = false, bool health = false}) async {
    calls.add('need $text $neededToday $health');
    for (final t in text.split(', ')) {
      needList.add(EasyNeed(id: 'n${needList.length + 1}', text: t, neededToday: neededToday, health: health));
    }
    return List.of(needList);
  }

  @override
  Future<EasyHome> home() async => EasyHome(personId: 'e1', firstName: 'Ayten', checkedIn: false, medications: [_beloc, _glifor]);

  @override
  Future<void> checkIn() async => calls.add('checkin');

  @override
  Future<void> mood(String mood, List<String> reasons) async => calls.add('mood $mood ${reasons.join(',')}'.trim());

  @override
  Future<void> taken(String medicationId) async => calls.add('taken $medicationId');

  @override
  Future<void> measureBloodPressure(int value, int value2, int? pulse) async => calls.add('bp $value/$value2 $pulse');

  @override
  Future<HelpCall> help({double? latitude, double? longitude, double? accuracy, int? battery}) async => throw UnimplementedError();

  @override
  Future<void> answerConsent(bool accept) async {}
}

/// Plays back what the test says, one listening at a time.
class _Voice implements VoiceInput {
  bool ready = true;
  void Function(String)? _onDone;
  int listens = 0;

  bool get listening => _onDone != null;

  void say(String words) {
    final done = _onDone;
    _onDone = null;
    done?.call(words);
  }

  @override
  Future<bool> ensureReady() async => ready;

  @override
  Future<void> listen({required String localeId, required void Function(String words) onText, required void Function(String words) onDone}) async {
    listens++;
    _onDone = onDone;
  }

  @override
  Future<void> stop() async => say('');

  @override
  Future<void> cancel() async => _onDone = null;
}

class _Speaker implements StorySpeaker {
  final said = <String>[];

  @override
  Future<void> speak(String text, {required String language, required void Function() onDone}) async {
    said.add(text);
    onDone();
  }

  @override
  Future<void> stop() async {}
}

class _Chats implements KidChatsApi {
  final sent = <String>[];

  @override
  Future<FamilyChatMessage> send(String userId, String body) async {
    sent.add('$userId $body');
    throw StateError('not needed');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('parseEasyCommand (Turkish)', () {
    EasyVoiceCommand p(String s) => parseEasyCommand(s, 'tr', meds: [_beloc, _glifor], contacts: const [_ayse, _mert]);

    test('İyiyim', () {
      expect(p('İyiyim'), isA<VoiceFine>());
      expect(p('iyiyim kızım'), isA<VoiceFine>());
    });

    test('how they feel: eh işte, iyi değilim, and a reason alone', () {
      (String, String?) m(String s) {
        final c = p(s);
        return c is VoiceMood ? (c.mood, c.reason) : ('-', null);
      }

      expect(m('eh işte'), ('Okay', null));
      expect(m('idare eder'), ('Okay', null));
      expect(m('fena değil'), ('Okay', null));
      expect(m('bugün pek iyi değilim'), ('Unwell', null));
      expect(m('İyi hissetmiyorum'), ('Unwell', null));
      expect(m('başım ağrıyor'), ('Unwell', 'Pain'));
      expect(m('çok yorgunum'), ('Unwell', 'Tired'));
      expect(m('canım sıkkın'), ('Unwell', 'Down'));
      expect(m('kendimi yalnız hissediyorum'), ('Unwell', 'Lonely'));
      expect(p('ilacımı aldım'), isA<VoiceTaken>(), reason: 'a medicine still wins');
    });

    test('other languages', () {
      expect((parseEasyCommand("I'm not feeling well, my back hurts", 'en') as VoiceMood).reason, 'Pain');
      expect((parseEasyCommand('so-so', 'en') as VoiceMood).mood, 'Okay');
      expect((parseEasyCommand('mir geht es nicht gut', 'de') as VoiceMood).mood, 'Unwell');
      expect((parseEasyCommand('今日は疲れた', 'ja') as VoiceMood).reason, 'Tired');
      expect((parseEasyCommand('我不太好', 'zh') as VoiceMood).mood, 'Unwell');
      expect((parseEasyCommand('estou me sentindo sozinha', 'pt') as VoiceMood).reason, 'Lonely');
      expect((parseEasyCommand('saya lelah', 'id') as VoiceMood).reason, 'Tired');
    });

    test('needs: "Bez ve ekmek lazım", "İlacım bitti", "bugün"', () {
      final n = p('Bez ve ekmek lazım') as VoiceNeed;
      expect(n.items, ['Bez', 'Ekmek']);
      expect(n.today, isFalse);
      expect(n.health, isFalse);
      final today = p('bugün bana süt lazım') as VoiceNeed;
      expect(today.items, ['Süt']);
      expect(today.today, isTrue);
      final med = p('ilacım bitti') as VoiceNeed;
      expect(med.health, isTrue);
      expect(med.items, isEmpty);
      expect((p('bir şey lazım') as VoiceNeed).items, isEmpty);
      expect(p('ilacımı aldım'), isA<VoiceTaken>(), reason: 'a dose stays a dose');
      expect(p('yardım lazım'), isA<VoiceHelp>(), reason: 'help always wins');
      expect((parseEasyCommand('I need bread and milk', 'en') as VoiceNeed).items, ['Bread', 'Milk']);
      expect((parseEasyCommand('Ich brauche Brot', 'de') as VoiceNeed).items, ['Brot']);
      expect(parseNeedWhen('acelesi yok', 'tr'), isFalse);
      expect(parseNeedWhen('bugün', 'tr'), isTrue);
      expect(parseNeedWhen('hmm', 'tr'), isNull);
    });

    test('Yardım always wins and only asks', () {
      expect(p('Yardım'), isA<VoiceHelp>());
      expect(p('imdat düştüm'), isA<VoiceHelp>());
    });

    test('blood pressure in all the ways it is said', () {
      String bp(String s) {
        final c = p(s) as VoiceBloodPressure;
        return c.check.ok ? '${c.check.label} ${c.check.pulse}' : 'bad';
      }

      expect(bp("Tansiyonum 12'ye 8"), '120/80 null');
      expect(bp('tansiyonum on ikiye sekiz'), '120/80 null');
      expect(bp('yüz yirmiye seksen nabız yetmiş iki'), '120/80 72');
      expect(bp('yüz otuz beş doksan'), '135/90 null');
      expect(bp('120/80 nabız 72'), '120/80 72');
      expect(bp("12,5'e 8"), '125/80 null');
      expect(bp('on üç sekiz altmış beş'), '130/80 65');
      expect(bp('tansiyonum'), 'bad');
    });

    test('medicines by name, all, or just "ilacımı aldım"', () {
      final named = p("Beloc'umu aldım") as VoiceTaken;
      expect(named.meds.map((m) => m.id), ['m1']);
      final plain = p('ilacımı aldım') as VoiceTaken;
      expect(plain.meds, isEmpty);
      expect(plain.all, isFalse);
      expect((p('ilaçların hepsini içtim') as VoiceTaken).all, isTrue);
    });

    test('calls by first name, or "kızımı ara" asks who', () {
      expect((p("Ayşe'yi ara") as VoiceCall).contact, _ayse);
      expect((p('Mert arar mısın') as VoiceCall).contact, _mert);
      expect((p('kızımı ara') as VoiceCall).contact, isNull);
      expect(p('arabaya bin'), isA<VoiceUnknown>());
    });

    test('messages: who and what', () {
      final m = p("Ayşe'ye mesaj yaz akşam yemeğe gel") as VoiceMessage;
      expect(m.contact, _ayse);
      expect(m.text, 'akşam yemeğe gel');
      final noText = p("Mert'e mesaj gönder") as VoiceMessage;
      expect(noText.contact, _mert);
      expect(noText.text, isEmpty);
    });

    test('anything else is not understood', () {
      expect(p('bugün hava nasıl'), isA<VoiceUnknown>());
      expect(p(''), isA<VoiceUnknown>());
    });

    test('yes and no', () {
      expect(parseYesNo('Evet', 'tr'), isTrue);
      expect(parseYesNo('tamam kaydet', 'tr'), isTrue);
      expect(parseYesNo('hayır', 'tr'), isFalse);
      expect(parseYesNo('yok yok vazgeç', 'tr'), isFalse);
      expect(parseYesNo('bilmiyorum', 'tr'), isNull);
    });
  });

  test('other languages', () {
    expect(parseEasyCommand("I'm fine", 'en'), isA<VoiceFine>());
    expect((parseEasyCommand('blood pressure one twenty over eighty pulse seventy', 'en') as VoiceBloodPressure).check.label, '120/80');
    expect(parseEasyCommand('Hilfe', 'de'), isA<VoiceHelp>());
    expect(parseEasyCommand('血圧120 80', 'ja'), isA<VoiceBloodPressure>());
    expect(parseEasyCommand('救命', 'zh'), isA<VoiceHelp>());
    expect(parseYesNo('はい', 'ja'), isTrue);
    expect(parseYesNo('não', 'pt'), isFalse);
    expect(parseYesNo('iya', 'id'), isTrue);
  });

  group('the screen', () {
    late _Api api;
    late _Voice voice;
    late _Speaker speaker;
    late _Chats chats;
    late List<String> helps;

    Future<void> open(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      // The listening ring pulses forever otherwise.
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      api = _Api();
      voice = _Voice();
      speaker = _Speaker();
      chats = _Chats();
      helps = [];
      await tester.pumpWidget(ProviderScope(
        overrides: [
          easyApiProvider.overrideWithValue(api),
          voiceInputProvider.overrideWithValue(voice),
          storySpeakerProvider.overrideWithValue(speaker),
          kidChatsApiProvider.overrideWithValue(chats),
          kidCallContactsProvider.overrideWith((ref) async => const [_ayse, _mert]),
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
          home: Consumer(builder: (context, ref, _) {
            ref.watch(kidCallContactsProvider);
            final home = ref.watch(easyHomeProvider).value;
            return home == null ? const SizedBox() : EasyHomeView(home: home, onHelp: () async => helps.add('help'));
          }),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('easy.voice')));
      await tester.pumpAndSettle();
      expect(voice.listening, isTrue);
    }

    testWidgets('blood pressure is read back and saved only after a spoken "Evet"', (tester) async {
      await open(tester);
      voice.say("tansiyonum 12'ye 8 nabız 72");
      await tester.pumpAndSettle();
      expect(find.text('Tansiyonunuz 120/80, nabız 72. Kaydedeyim mi?'), findsOneWidget);
      expect(speaker.said.last, 'Tansiyonunuz 120/80, nabız 72. Kaydedeyim mi?');
      expect(api.calls, isEmpty);
      // After reading it out, the phone listens for the answer.
      expect(voice.listening, isTrue);
      voice.say('evet');
      await tester.pumpAndSettle();
      expect(api.calls, ['bp 120/80 72']);
      expect(find.text('Yazıldı, ailen görecek'), findsOneWidget);
    });

    testWidgets('"Bez ve ekmek lazım, bugün" goes on the family list only after "Evet"', (tester) async {
      await open(tester);
      voice.say('Bugün bez ve ekmek lazım');
      await tester.pumpAndSettle();
      expect(find.text('Ailene söyleyeyim mi: Bez, Ekmek?'), findsOneWidget);
      expect(api.calls, isEmpty);
      voice.say('evet');
      await tester.pumpAndSettle();
      expect(api.calls, ['need Bez, Ekmek true false']);
      expect(find.text('Ailene haber verdim'), findsOneWidget);
    });

    testWidgets('"Hayır" closes without saving', (tester) async {
      await open(tester);
      voice.say('iyiyim');
      await tester.pumpAndSettle();
      expect(find.text('Bugün iyisiniz. Ailenize söyleyeyim mi?'), findsOneWidget);
      voice.say('hayır');
      await tester.pumpAndSettle();
      expect(api.calls, isEmpty);
      expect(find.byKey(const Key('easy.voiceScreen')), findsNothing);
    });

    testWidgets('"iyi değilim, başım ağrıyor" asks first, then tells the family', (tester) async {
      await open(tester);
      voice.say('bugün iyi değilim başım ağrıyor');
      await tester.pumpAndSettle();
      expect(find.text('Bugün iyi hissetmiyorsunuz. Ailenize söyleyeyim mi?'), findsOneWidget);
      expect(find.text('🤕 Ağrım var'), findsOneWidget);
      expect(api.calls, isEmpty);
      voice.say('evet');
      await tester.pumpAndSettle();
      expect(api.calls, ['mood Unwell Pain']);
      expect(find.text('Geçmiş olsun, ailenize haber verdim.'), findsOneWidget);
    });

    testWidgets('two medicines due: asks which, then saves the tapped one', (tester) async {
      await open(tester);
      voice.say('ilacımı aldım');
      await tester.pumpAndSettle();
      expect(find.text('Hangi ilacı aldınız?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('easy.voice.med.m2')));
      await tester.pumpAndSettle();
      expect(find.text('Aldığınız ilaç: Glifor. Kaydedeyim mi?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('easy.voice.yes')));
      await tester.pumpAndSettle();
      expect(api.calls, ['taken m2']);
    });

    testWidgets('Yardım never goes out from the first sentence; it asks, then closes after 20 seconds', (tester) async {
      await open(tester);
      voice.say('yardım');
      await tester.pumpAndSettle();
      expect(find.text('Ailenize yardım çağrısı göndereyim mi?'), findsOneWidget);
      expect(helps, isEmpty);
      voice.say('bilmiyorum');
      await tester.pump(helpQuestionTimeout);
      await tester.pumpAndSettle();
      expect(helps, isEmpty);
      expect(find.byKey(const Key('easy.voiceScreen')), findsNothing);
    });

    testWidgets('Yardım goes out after "Evet"', (tester) async {
      await open(tester);
      voice.say('yardım');
      await tester.pumpAndSettle();
      voice.say('evet');
      await tester.pumpAndSettle();
      expect(helps, ['help']);
    });

    testWidgets('a message: who, then what, then read back', (tester) async {
      await open(tester);
      voice.say("Ayşe'ye mesaj yaz");
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      expect(speaker.said.last, 'Ayşe için ne yazayım?');
      expect(voice.listening, isTrue);
      voice.say('akşam gel');
      await tester.pumpAndSettle();
      expect(find.text('Ayşe için mesaj: "akşam gel". Göndereyim mi?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('easy.voice.yes')));
      await tester.pumpAndSettle();
      expect(chats.sent, ['u1 akşam gel']);
    });

    testWidgets('not understood shows examples; "kızımı ara" asks who', (tester) async {
      await open(tester);
      voice.say('bugün hava nasıl');
      await tester.pumpAndSettle();
      expect(find.text('Tam anlayamadım'), findsOneWidget);
      expect(find.text('Duyduğum: "bugün hava nasıl"'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('easy.voice.again')));
      await tester.tap(find.byKey(const Key('easy.voice.again')));
      await tester.pumpAndSettle();
      voice.say('kızımı ara');
      await tester.pumpAndSettle();
      expect(find.text('Kimi arayayım?'), findsOneWidget);
      expect(find.byKey(const Key('easy.voice.contact.u1')), findsOneWidget);
    });

    testWidgets('the blood pressure sheet fills in from speech', (tester) async {
      await open(tester);
      await tester.tap(find.byKey(const Key('easy.voice.cancel')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.byKey(const Key('easy.measure')), 200, scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(find.byKey(const Key('easy.measure')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('easy.measure')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('easy.measure.voice')));
      await tester.pumpAndSettle();
      voice.say('on üçe sekiz nabız altmış');
      await tester.pumpAndSettle();
      expect(find.text('130/80 olarak kaydedilecek'), findsOneWidget);
      await tester.tap(find.byKey(const Key('easy.measure.save')));
      await tester.pumpAndSettle();
      expect(api.calls, ['bp 130/80 60']);
    });
  });
}
