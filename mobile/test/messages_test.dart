import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:hally/features/messages/chat_photo.dart';

import 'package:hally/features/messages/chat_realtime.dart';
import 'package:hally/features/messages/chat_voice.dart';
import 'package:hally/features/privacy/ai_consent.dart';
import 'package:hally/features/messages/chat_screen.dart';
import 'package:hally/features/messages/chats_screen.dart';
import 'package:hally/features/messages/messages_repository.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

const _me = Me(id: 'u1', displayName: 'Ayşe', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Yılmaz')]);

class _FakeMessages implements MessagesRepository {
  final byKey = <String, List<FamilyChatMessage>>{};
  final read = <String>[];
  var _n = 0;

  final photos = <String, ({String key, String contentType, String? caption})>{};

  FamilyChatMessage add(String key, String sender, String body, {String? name, bool photo = false}) {
    final m = FamilyChatMessage(
      id: 'm${_n++}',
      senderUserId: sender,
      senderName: name,
      body: body,
      createdAt: DateTime.utc(2026, 11, 22, 10, _n),
      hasPhoto: photo,
    );
    byKey.putIfAbsent(key, () => []).add(m);
    return m;
  }

  @override
  Future<ChatList> chats(String familyId) async {
    final chats = [
      ChatSummary(key: familyChatKey, isFamily: true, lastMessage: byKey[familyChatKey]?.last, unread: read.contains(familyChatKey) ? 0 : 2),
      ChatSummary(key: 'u2', isFamily: false, otherUserId: 'u2', otherName: 'Mehmet', lastMessage: byKey['u2']?.last, unread: 0),
    ];
    return ChatList(chats: chats, totalUnread: chats.fold(0, (a, c) => a + c.unread));
  }

  @override
  Future<List<FamilyChatMessage>> messages(String familyId, String key, {DateTime? after, DateTime? before}) async {
    final all = byKey[key] ?? [];
    if (after != null) return all.where((m) => m.createdAt.isAfter(after)).toList();
    return List.of(all);
  }

  @override
  Future<FamilyChatMessage> send(String familyId, String key, String body, {String? taskId, String? eventId}) async => add(key, 'u1', body);

  @override
  Future<void> markRead(String familyId, String key) async => read.add(key);

  @override
  Future<FamilyChatMessage> sendPhoto(String familyId, String key, List<int> bytes, String fileName, String contentType, {String? caption}) async {
    final m = add(key, 'u1', caption ?? '', photo: true);
    photos[m.id] = (key: key, contentType: contentType, caption: caption);
    return m;
  }

  @override
  Future<Uint8List> photo(String familyId, String key, String messageId) async => _png;

  final voices = <String, ({String key, Duration duration, String waveform, int bytes})>{};

  @override
  Future<FamilyChatMessage> sendVoice(String familyId, String key, List<int> bytes, Duration duration, String waveform) async {
    final m = FamilyChatMessage(
      id: 'm${_n++}',
      senderUserId: 'u1',
      body: '',
      createdAt: DateTime.utc(2026, 11, 22, 10, _n),
      voiceDurationMs: duration.inMilliseconds,
      voiceWaveform: waveform,
    );
    byKey.putIfAbsent(key, () => []).add(m);
    voices[m.id] = (key: key, duration: duration, waveform: waveform, bytes: bytes.length);
    return m;
  }

  final voiceLoads = <String>[];
  final transcribed = <String>[];

  @override
  Future<String> transcribe(String familyId, String key, String messageId) async {
    transcribed.add(messageId);
    return 'Servis 10 dakika gecikecek';
  }

  @override
  Future<Uint8List> voice(String familyId, String key, String messageId) async {
    voiceLoads.add(messageId);
    return Uint8List.fromList([1, 2, 3]);
  }

  final deleted = <String>[];

  @override
  Future<void> deleteMessage(String familyId, String key, String messageId) async {
    deleted.add(messageId);
    byKey[key]?.removeWhere((m) => m.id == messageId);
  }
}

// 1x1 transparent PNG.
final _png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=');

class _FakeRealtime implements ChatRealtime {
  final controller = StreamController<ChatMessageEvent>.broadcast();
  @override
  bool isConnected = false;

  @override
  Stream<ChatMessageEvent> get events => controller.stream;

  @override
  Stream<Map<String, dynamic>> get medicationEvents => const Stream.empty();

  @override
  Stream<Map<String, dynamic>> get shoppingEvents => const Stream.empty();
  @override
  Stream<Map<String, dynamic>> get sleepEvents => const Stream.empty();
  @override
  Stream<Map<String, dynamic>> get feedingEvents => const Stream.empty();
  @override
  Stream<Map<String, dynamic>> get studyEvents => const Stream.empty();
  @override
  Stream<Map<String, dynamic>> get pointsEvents => const Stream.empty();
  @override
  Stream<Map<String, dynamic>> get habitsEvents => const Stream.empty();
  @override
  Stream<Map<String, dynamic>> get dutiesEvents => const Stream.empty();
  @override
  Stream<Map<String, dynamic>> get expensesEvents => const Stream.empty();
  @override
  Stream<Map<String, dynamic>> get healthEvents => const Stream.empty();

  @override
  Stream<Map<String, dynamic>> get callEvents => const Stream.empty();

  @override
  Stream<Map<String, dynamic>> get locationEvents => const Stream.empty();

  @override
  Stream<Map<String, dynamic>> get changesEvents => const Stream.empty();

  final deletions = StreamController<Map<String, dynamic>>.broadcast();

  @override
  Stream<Map<String, dynamic>> get messageDeletedEvents => deletions.stream;

  @override
  Stream<Map<String, dynamic>> get screenTimeEvents => const Stream.empty();

  @override
  Future<void> dispose() => controller.close();
}

class _Consented extends AiConsentController {
  @override
  Future<bool> build() async => true;
}

/// A microphone that "records" until stopped; loudness is fed by the test.
class FakeRecorder implements VoiceRecorder {
  FakeRecorder({this.allowed = true});

  final bool allowed;
  final levelsController = StreamController<double>.broadcast();
  var started = false;
  var cancelled = false;

  @override
  Future<bool> start() async => started = allowed;

  @override
  Stream<double> get levels => levelsController.stream;

  @override
  Future<Uint8List?> stop() async => Uint8List.fromList(List.filled(1200, 7));

  @override
  Future<void> cancel() async => cancelled = true;

  @override
  Future<void> dispose() async {}
}

/// A stopwatch the test moves forward.
class FakeStopwatch implements Stopwatch {
  Duration now = Duration.zero;
  var running = false;

  @override
  Duration get elapsed => now;
  @override
  void start() => running = true;
  @override
  void stop() => running = false;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakePlayer implements VoicePlayer {
  final played = <int>[];
  final positions = StreamController<Duration>.broadcast();
  final done = StreamController<void>.broadcast();
  var paused = false;

  @override
  Future<void> play(Uint8List bytes, String contentType) async => played.add(bytes.length);
  @override
  Future<void> pause() async => paused = true;
  @override
  Future<void> resume() async => paused = false;
  @override
  Future<void> stop() async {}
  @override
  Stream<Duration> get position => positions.stream;
  @override
  Stream<void> get completed => done.stream;
}

Widget _app(Widget child, _FakeMessages repo,
        {ChatRealtime? realtime, PhotoPicker? picker, FakeRecorder? recorder, FakeStopwatch? watch, FakePlayer? player}) =>
    ProviderScope(
      overrides: [
        if (recorder != null) voiceRecorderProvider.overrideWithValue(() => recorder),
        if (watch != null) voiceStopwatchProvider.overrideWithValue(() => watch),
        voicePlayerProvider.overrideWithValue(player ?? FakePlayer()),
        aiConsentProvider.overrideWith(_Consented.new),
        if (picker != null) photoPickerProvider.overrideWithValue(picker),
        meProvider.overrideWith((ref) async => _me),
        messagesRepositoryProvider.overrideWithValue(repo),
        chatRealtimeProvider.overrideWithValue(realtime ?? NoChatRealtime()),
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
        home: child,
      ),
    );

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets('chat list shows the family chat first with its unread count', (tester) async {
    _phone(tester);
    final repo = _FakeMessages()..add(familyChatKey, 'u2', 'Akşam yemeği bende', name: 'Mehmet Yılmaz');
    await tester.pumpWidget(_app(const ChatsScreen(), repo));
    await tester.pumpAndSettle();

    expect(find.text('Aile sohbeti'), findsOneWidget);
    expect(find.text('Mehmet: Akşam yemeği bende'), findsOneWidget);
    expect(find.byKey(const Key('chat.family.unread')), findsOneWidget);
    expect(find.text('Mehmet'), findsOneWidget);
    expect(find.text('Henüz mesaj yok'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a chat shows names in the family chat, sends, and picks up new messages', (tester) async {
    _phone(tester);
    final repo = _FakeMessages()..add(familyChatKey, 'u2', 'Okuldan kim alıyor?', name: 'Mehmet');
    await tester.pumpWidget(_app(const ChatScreen(chatKey: familyChatKey), repo));
    await tester.pumpAndSettle();

    expect(find.text('Mehmet'), findsOneWidget);
    expect(find.text('Okuldan kim alıyor?'), findsOneWidget);
    expect(repo.read, contains(familyChatKey));

    await tester.enterText(find.byKey(const Key('chat.input')), 'Ben alırım');
    await tester.pump();
    await tester.tap(find.byKey(const Key('chat.send')));
    await tester.pumpAndSettle();
    expect(find.text('Ben alırım'), findsOneWidget);
    expect(repo.byKey[familyChatKey]!.last.senderUserId, 'u1');

    repo.add(familyChatKey, 'u2', 'Teşekkürler!', name: 'Mehmet');
    await tester.pump(chatPollInterval);
    await tester.pumpAndSettle();
    expect(find.text('Teşekkürler!'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a live event shows up at once, without waiting for a poll', (tester) async {
    _phone(tester);
    final repo = _FakeMessages()..add('u2', 'u2', 'Merhaba', name: 'Mehmet');
    final live = _FakeRealtime()..isConnected = true;
    await tester.pumpWidget(_app(const ChatScreen(chatKey: 'u2', title: 'Mehmet'), repo, realtime: live));
    await tester.pumpAndSettle();
    repo.read.clear();

    final message = repo.add('u2', 'u2', 'Yoldayım', name: 'Mehmet');
    live.controller.add(ChatMessageEvent(familyId: 'f1', chatKey: 'u2', message: message));
    // Another chat's event is ignored.
    live.controller.add(ChatMessageEvent(familyId: 'f1', chatKey: familyChatKey, message: repo.add(familyChatKey, 'u3', 'Başka sohbet')));
    await tester.pump(); // deliver the stream events
    await tester.pump(); // rebuild
    expect(find.text('Yoldayım'), findsOneWidget);
    expect(find.text('Başka sohbet'), findsNothing);
    expect(repo.read, ['u2']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('my own message can be deleted for everyone, and a live deletion drops one at once', (tester) async {
    _phone(tester);
    final repo = _FakeMessages()
      ..add(familyChatKey, 'u2', 'Akşam pizza?', name: 'Mehmet')
      ..add(familyChatKey, 'u1', 'Yanlış mesaj');
    final live = _FakeRealtime()..isConnected = true;
    await tester.pumpWidget(_app(const ChatScreen(chatKey: familyChatKey), repo, realtime: live));
    await tester.pumpAndSettle();

    // Someone else's text message has nothing to offer.
    await tester.longPress(find.text('Akşam pizza?'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chat.action.delete')), findsNothing);

    await tester.longPress(find.text('Yanlış mesaj'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chat.action.delete')));
    await tester.pumpAndSettle();
    expect(repo.deleted, ['m1']);
    expect(find.text('Yanlış mesaj'), findsNothing);

    live.deletions.add({'familyId': 'f1', 'chatKey': familyChatKey, 'messageId': 'm0'});
    await tester.pump();
    await tester.pump();
    expect(find.text('Akşam pizza?'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an empty direct chat explains it is private', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(const ChatScreen(chatKey: 'u2', title: 'Mehmet'), _FakeMessages()));
    await tester.pumpAndSettle();
    expect(find.text('Bu yazışmayı yalnızca ikiniz görürsünüz.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a photo is picked, previewed with a caption, sent and opened full screen', (tester) async {
    _phone(tester);
    final repo = _FakeMessages()..add('u2', 'u2', 'Karneyi gönderir misin?', name: 'Mehmet');
    ImageSource? asked;
    Future<PickedPhoto?> picker(ImageSource source) async {
      asked = source;
      return PickedPhoto(bytes: _png, fileName: 'IMG_1.jpg', contentType: PickedPhoto.contentTypeOf('IMG_1.jpg'));
    }

    await tester.pumpWidget(_app(const ChatScreen(chatKey: 'u2', title: 'Mehmet'), repo, picker: picker));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('chat.photo')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chat.photo.gallery')));
    await tester.pumpAndSettle();
    expect(asked, ImageSource.gallery);
    expect(find.byKey(const Key('chat.photo.preview')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('chat.photo.caption')), 'İşte karne');
    await tester.tap(find.byKey(const Key('chat.photo.send')));
    await tester.pumpAndSettle();

    final sent = repo.byKey['u2']!.last;
    expect(sent.hasPhoto, isTrue);
    expect(repo.photos[sent.id]!.contentType, 'image/jpeg');
    expect(find.text('İşte karne'), findsOneWidget);
    expect(find.byKey(Key('chat.photo.${sent.id}')), findsOneWidget);

    await tester.tap(find.byKey(Key('chat.photo.${sent.id}')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chat.photo.viewer')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the chat list shows a photo as "📷 Fotoğraf"', (tester) async {
    _phone(tester);
    final repo = _FakeMessages()..add(familyChatKey, 'u2', '', name: 'Mehmet Yılmaz', photo: true);
    await tester.pumpWidget(_app(const ChatsScreen(), repo));
    await tester.pumpAndSettle();
    expect(find.text('Mehmet: 📷 Fotoğraf'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the mic records a voice message, shows it as a bubble and plays it', (tester) async {
    _phone(tester);
    final repo = _FakeMessages()..add('u2', 'u2', 'Neredesin?', name: 'Mehmet');
    final recorder = FakeRecorder();
    final watch = FakeStopwatch();
    final player = FakePlayer();
    await tester.pumpWidget(_app(const ChatScreen(chatKey: 'u2', title: 'Mehmet'), repo, recorder: recorder, watch: watch, player: player));
    await tester.pumpAndSettle();

    // An empty box offers the microphone; typing turns it into send.
    expect(find.byKey(const Key('chat.voice')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('chat.input')), 'a');
    await tester.pump();
    expect(find.byKey(const Key('chat.voice')), findsNothing);
    expect(find.byKey(const Key('chat.send')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('chat.input')), '');
    await tester.pump();

    await tester.tap(find.byKey(const Key('chat.voice')));
    await tester.pump();
    await tester.pump();
    expect(recorder.started, isTrue);
    expect(find.byKey(const Key('voice.recorder')), findsOneWidget);
    expect(find.byKey(const Key('chat.input')), findsNothing);

    for (final v in [0.1, 0.9, 0.5, 0.3]) {
      recorder.levelsController.add(v);
    }
    watch.now = const Duration(seconds: 12, milliseconds: 300);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('0:12'), findsOneWidget);

    await tester.tap(find.byKey(const Key('voice.send')));
    await tester.pump();
    await tester.pump();
    final sent = repo.byKey['u2']!.last;
    expect(sent.isVoice, isTrue);
    expect(repo.voices[sent.id]!.duration, const Duration(seconds: 12, milliseconds: 300));
    expect(repo.voices[sent.id]!.waveform, hasLength(voiceWaveformBars));
    expect(find.byKey(const Key('voice.recorder')), findsNothing);
    expect(find.byKey(Key('voice.play.${sent.id}')), findsOneWidget);

    // Playing downloads the recording once and plays it; tapping again pauses.
    await tester.tap(find.byKey(Key('voice.play.${sent.id}')));
    await tester.pump();
    await tester.pump();
    expect(repo.voiceLoads, [sent.id]);
    expect(player.played, [3]);
    player.positions.add(const Duration(seconds: 4));
    await tester.pump();
    expect(find.text('0:04'), findsOneWidget);
    await tester.tap(find.byKey(Key('voice.play.${sent.id}')));
    await tester.pump();
    expect(player.paused, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('recording can be discarded, stops itself at two minutes, and needs the microphone', (tester) async {
    _phone(tester);
    final repo = _FakeMessages();
    final recorder = FakeRecorder();
    final watch = FakeStopwatch();
    await tester.pumpWidget(_app(const ChatScreen(chatKey: 'u2', title: 'Mehmet'), repo, recorder: recorder, watch: watch));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('chat.voice')));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.byKey(const Key('voice.cancel')));
    await tester.pump();
    await tester.pump();
    expect(recorder.cancelled, isTrue);
    expect(find.byKey(const Key('voice.recorder')), findsNothing);
    expect(repo.voices, isEmpty);

    // Two minutes: the clock stops and it waits to be sent.
    await tester.tap(find.byKey(const Key('chat.voice')));
    await tester.pump();
    await tester.pump();
    watch.now = const Duration(minutes: 2, seconds: 1);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('2 dakika doldu, gönderebilirsin'), findsOneWidget);
    expect(find.text('2:00'), findsOneWidget);
    await tester.tap(find.byKey(const Key('voice.send')));
    await tester.pump();
    await tester.pump();
    expect(repo.voices.values.single.duration, voiceMaxDuration);

    // Too short is not sent.
    await tester.tap(find.byKey(const Key('chat.voice')));
    await tester.pump();
    await tester.pump();
    watch.now = const Duration(milliseconds: 400);
    await tester.tap(find.byKey(const Key('voice.send')));
    await tester.pump();
    await tester.pump();
    expect(repo.voices, hasLength(1));
    expect(find.text('Çok kısa oldu. Konuşurken kayıtta kal.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('without microphone permission it says so', (tester) async {
    _phone(tester);
    final repo = _FakeMessages();
    await tester
        .pumpWidget(_app(const ChatScreen(chatKey: 'u2', title: 'Mehmet'), repo, recorder: FakeRecorder(allowed: false), watch: FakeStopwatch()));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chat.voice')));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('voice.recorder')), findsNothing);
    expect(find.text('Mikrofona ulaşılamadı. Ayarlardan mikrofon iznini ver.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the chat list shows a voice message with its length', (tester) async {
    _phone(tester);
    final repo = _FakeMessages();
    await repo.sendVoice('f1', familyChatKey, [1], const Duration(seconds: 75), '123');
    await tester.pumpWidget(_app(const ChatsScreen(), repo));
    await tester.pumpAndSettle();
    expect(find.text('Sen: 🎤 Sesli mesaj 1:15'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  test('loudness samples are squeezed into 48 bars of 0-9', () {
    final bars = VoiceClip.barsFrom([for (var i = 0; i < 100; i++) i / 99]);
    expect(bars, hasLength(48));
    expect(bars.first, 0);
    expect(bars.last, 9);
    expect(VoiceClip.barsFrom(const []), everyElement(0));
    expect(VoiceClip.barsFrom(const [0.5]), everyElement(5));
    expect(VoiceClip.parseBars('09x5'), [0, 9, 5]);
  });

  testWidgets('a voice message is turned into text without listening, and an existing text shows at once', (tester) async {
    _phone(tester);
    final repo = _FakeMessages();
    final received = await repo.sendVoice('f1', 'u2', [1], const Duration(seconds: 9), '1234');
    repo.byKey['u2']!
      ..clear()
      ..add(FamilyChatMessage(
          id: received.id, senderUserId: 'u2', body: '', createdAt: received.createdAt, voiceDurationMs: 9000, voiceWaveform: '1234'))
      ..add(FamilyChatMessage(
          id: 'done', senderUserId: 'u2', body: '', createdAt: DateTime.utc(2026, 11, 22, 11), voiceDurationMs: 3000, voiceTranscript: 'Geliyorum'));
    await tester.pumpWidget(_app(const ChatScreen(chatKey: 'u2', title: 'Mehmet'), repo));
    await tester.pumpAndSettle();

    expect(find.text('Geliyorum'), findsOneWidget);
    expect(find.byKey(const Key('voice.toText.done')), findsNothing);
    await tester.tap(find.byKey(Key('voice.toText.${received.id}')));
    await tester.pumpAndSettle();
    expect(repo.transcribed, [received.id]);
    expect(repo.voiceLoads, isEmpty, reason: 'nothing was played');
    expect(find.text('Servis 10 dakika gecikecek'), findsOneWidget);
    expect(find.byKey(Key('voice.toText.${received.id}')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
