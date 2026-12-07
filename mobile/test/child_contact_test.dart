import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/api/api_client.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/calls/call_controller.dart';
import 'package:hally/features/calls/calls_repository.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/features/messages/chat_realtime.dart';
import 'package:hally/features/messages/chat_voice.dart';
import 'package:hally/features/messages/chats_screen.dart';
import 'package:hally/features/messages/kid_chats.dart';
import 'package:hally/features/messages/messages_repository.dart';
import 'package:hally/features/notifications/push.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

const _me = Me(id: 'u1', displayName: 'Elif', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Yılmaz')]);

const _family = FamilyDetails(id: 'f1', name: 'Yılmaz', timeZoneId: 'Europe/Istanbul', members: [
  FamilyMember(userId: 'u1', displayName: 'Elif', role: 'Owner'),
  FamilyMember(userId: 'u2', displayName: 'Murat', role: 'Adult'),
  FamilyMember(userId: 'u3', displayName: 'Zeynep', role: 'Caregiver'),
]);

class _Calls implements CallsApi {
  _Calls([this.reachable = const ['family', 'u2', 'u3', 'child:c1', 'child:c2']]);

  final started = <(String, bool)>[];

  /// Who the server says may be called.
  final List<String> reachable;

  @override
  Future<List<CallContact>> contacts() async =>
      [for (final to in reachable) CallContact(to: to, party: CallParty(identity: to, name: to, kind: 'Parent'))];

  @override
  Future<CallJoin> start(String to, {bool video = true}) async {
    started.add((to, video));
    throw ApiException(503, 'call.unavailable', 'no media server in tests');
  }

  @override
  Future<List<CallInfo>> open() async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Messages implements MessagesRepository {
  @override
  Future<ChatList> chats(String familyId) async => const ChatList(totalUnread: 1, chats: [
        ChatSummary(key: familyChatKey, isFamily: true, unread: 0),
        ChatSummary(key: 'u2', isFamily: false, otherUserId: 'u2', otherName: 'Murat', unread: 0),
        ChatSummary(key: 'u3', isFamily: false, otherUserId: 'u3', otherName: 'Zeynep', unread: 1),
        ChatSummary(key: 'child:c1', isFamily: false, isChild: true, childId: 'c1', otherName: 'Deniz', unread: 0),
        ChatSummary(key: 'child:c2', isFamily: false, isChild: true, childId: 'c2', paired: false, otherName: 'Ela', unread: 0),
      ]);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _KidChats implements KidChatsApi {
  final sent = <(String, String)>[];

  @override
  Future<ChatList> chats() async => const ChatList(totalUnread: 1, chats: [
        ChatSummary(key: 'u1', isFamily: false, isChild: true, otherUserId: 'u1', otherName: 'Elif Yılmaz', unread: 1),
        ChatSummary(key: 'u2', isFamily: false, isChild: true, otherUserId: 'u2', otherName: 'Murat Yılmaz', unread: 0),
      ]);

  @override
  Future<List<FamilyChatMessage>> messages(String userId, {DateTime? after}) async => after != null
      ? const []
      : [FamilyChatMessage(id: 'm1', senderUserId: userId, body: 'Eve geldin mi?', createdAt: DateTime.utc(2026, 12, 2, 12))];

  @override
  Future<FamilyChatMessage> send(String userId, String body) async {
    sent.add((userId, body));
    return FamilyChatMessage(
        id: 'm${sent.length + 1}', senderUserId: '', senderChildId: 'c1', body: body, createdAt: DateTime.utc(2026, 12, 2, 12, 1));
  }

  @override
  Future<void> markRead(String userId) async {}

  @override
  Future<Uint8List> photo(String userId, String messageId) async => Uint8List(0);

  final voices = <(String, Duration)>[];

  @override
  Future<FamilyChatMessage> sendVoice(String userId, List<int> bytes, Duration duration, String waveform) async {
    voices.add((userId, duration));
    return FamilyChatMessage(
        id: 'v${voices.length}',
        senderUserId: '',
        senderChildId: 'c1',
        body: '',
        createdAt: DateTime.utc(2026, 12, 2, 12, 2),
        voiceDurationMs: duration.inMilliseconds,
        voiceWaveform: waveform);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Recorder implements VoiceRecorder {
  @override
  Future<bool> start() async => true;
  @override
  Stream<double> get levels => const Stream.empty();
  @override
  Future<Uint8List?> stop() async => Uint8List.fromList([1, 2, 3]);
  @override
  Future<void> cancel() async {}
  @override
  Future<void> dispose() async {}
}

class _Watch implements Stopwatch {
  Duration now = Duration.zero;
  @override
  Duration get elapsed => now;
  @override
  void start() {}
  @override
  void stop() {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _app(Widget child, {_Calls? calls, _KidChats? kid, _Watch? watch}) => ProviderScope(
      overrides: [
        voiceRecorderProvider.overrideWithValue(_Recorder.new),
        if (watch != null) voiceStopwatchProvider.overrideWithValue(() => watch),
        meProvider.overrideWith((ref) async => _me),
        familyProvider.overrideWith((ref, id) async => _family),
        activeCallsApiProvider.overrideWithValue(calls ?? _Calls()),
        chatRealtimeProvider.overrideWithValue(NoChatRealtime()),
        messagesRepositoryProvider.overrideWithValue(_Messages()),
        kidChatsApiProvider.overrideWithValue(kid ?? _KidChats()),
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
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets('messages list adults and children with call buttons on every row', (tester) async {
    _phone(tester);
    final calls = _Calls();
    await tester.pumpWidget(_app(const ChatsScreen(), calls: calls));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('chats.adults')), findsOneWidget);
    expect(find.byKey(const Key('chats.children')), findsOneWidget);
    expect(find.textContaining('Bakıcı ·'), findsOneWidget);
    expect(find.textContaining('Ebeveyn ·'), findsOneWidget);

    // A caregiver and a paired child can be called straight from the list.
    expect(find.byKey(const Key('chat.child:c1.voice')), findsOneWidget);
    await tester.tap(find.byKey(const Key('chat.child:c1.video')));
    await tester.pump();
    expect(calls.started, [('child:c1', true)]);
    expect(find.byKey(const Key('chat.u3.voice')), findsOneWidget);

    // Someone the server says this person may not call gets no call buttons (a caregiver and another family member).
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_app(const ChatsScreen(), calls: _Calls(['family', 'u2', 'child:c1'])));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chat.u3.voice')), findsNothing);
    expect(find.byKey(const Key('chat.u3.video')), findsNothing);
    expect(find.byKey(const Key('chat.child:c1.voice')), findsOneWidget);

    // A child without a paired phone offers pairing instead.
    expect(find.byKey(const Key('chat.child:c2.pair')), findsOneWidget);
    expect(find.byKey(const Key('chat.child:c2.video')), findsNothing);
    expect(find.text('Telefonu eşleşince yazabilirsin'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets("a child's phone writes to a parent with a ready answer and calls them", (tester) async {
    _phone(tester);
    final calls = _Calls();
    final kid = _KidChats();
    await tester.pumpWidget(_app(const Scaffold(body: KidFamilyPage()), calls: calls, kid: kid));
    await tester.pumpAndSettle();

    expect(find.text('Ailem'), findsOneWidget);
    expect(find.text('Elif'), findsOneWidget);
    await tester.tap(find.byKey(const Key('kid.call.u2')));
    await tester.pump();
    expect(calls.started, [('u2', true)]);

    await tester.tap(find.byKey(const Key('kid.chat.u1.write')));
    await tester.pumpAndSettle();
    expect(find.text('Eve geldin mi?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('kid.chat.quick.0')));
    await tester.pumpAndSettle();
    expect(kid.sent, [('u1', 'Geldim 🏠')]);
    expect(find.text('Geldim 🏠'), findsNWidgets(2)); // the bubble and the ready answer
    await tester.pumpWidget(const SizedBox());
  });

  test("a missed call from a child's phone opens the chat with the child", () {
    expect(pushRoute({'kind': 'CallMissed', 'callKind': 'Direct', 'callerIdentity': 'c:0123456789abcdef0123456789abcdef'}),
        '/chats/child:01234567-89ab-cdef-0123-456789abcdef');
    expect(pushRoute({'kind': 'Message', 'chatKey': 'child:c1'}), '/chats/child:c1');
  });

  testWidgets("a child's phone sends a voice message with the big microphone", (tester) async {
    _phone(tester);
    final kid = _KidChats();
    final watch = _Watch();
    await tester.pumpWidget(_app(const KidChatScreen(userId: 'u1', name: 'Elif Yılmaz'), kid: kid, watch: watch));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('kid.chat.voice')));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('voice.recorder')), findsOneWidget);
    watch.now = const Duration(seconds: 6);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byKey(const Key('voice.send')));
    await tester.pump();
    await tester.pump();
    expect(kid.voices, [('u1', const Duration(seconds: 6))]);
    expect(find.byKey(const Key('voice.play.v1')), findsOneWidget);
    expect(find.text('0:06'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
