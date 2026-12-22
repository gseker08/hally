import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/calls/call_controller.dart';
import 'package:hally/features/calls/call_notifications.dart' show callToAcceptOnOpen;
import 'package:hally/features/calls/call_screen.dart';
import 'package:hally/features/calls/calls_repository.dart';
import 'package:hally/features/calls/kid_call.dart';
import 'package:hally/features/child_mode/child_mode_repository.dart';
import 'package:hally/features/messages/chat_realtime.dart';
import 'package:hally/features/messages/chat_screen.dart';
import 'package:hally/features/messages/messages_repository.dart';
import 'package:hally/features/notifications/push.dart';
import 'package:hally/l10n/gen/app_localizations.dart';
import 'package:livekit_client/livekit_client.dart' show Room;

const _me = Me(id: 'u1', displayName: 'Elif', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Yılmaz')]);

CallInfo _call(
        {String id = 'c1', String status = 'Ringing', String caller = 'u:u2', String callerName = 'Ayşe Babaanne', bool video = true, String kind = 'Direct'}) =>
    CallInfo(
      id: id,
      familyId: 'f1',
      kind: kind,
      video: video,
      status: status,
      caller: CallParty(identity: caller, name: callerName, kind: 'Parent', userId: 'u2'),
      callee: const CallParty(identity: 'u:u1', name: 'Elif', kind: 'Parent', userId: 'u1'),
      invited: const ['u:u1'],
      startedAt: DateTime.now().toUtc(),
      durationSeconds: status == 'Ended' ? 372 : null,
    );

class _FakeCalls implements CallsApi {
  final declined = <String>[];
  final accepted = <String>[];
  final left = <String>[];
  final started = <(String, bool)>[];
  List<CallInfo> ringing = [];

  /// Calls the server has already closed (the other side hung up and the live channel missed it).
  final closed = <String>{};

  CallJoin _join(CallInfo c) => CallJoin(call: c, url: 'wss://rtc.test', token: 't', room: 'hally-${c.id}', identity: 'u:u1');

  @override
  Future<CallJoin> accept(String callId) async {
    accepted.add(callId);
    return _join(_call(id: callId, status: 'Active'));
  }

  @override
  Future<List<CallContact>> contacts() async => const [
        CallContact(to: 'p1', party: CallParty(identity: 'u:p1', name: 'Elif', kind: 'Parent', userId: 'p1')),
        CallContact(to: 'p2', party: CallParty(identity: 'u:p2', name: 'Murat', kind: 'Parent', userId: 'p2')),
        CallContact(to: 'u2', party: CallParty(identity: 'u:u2', name: 'Ayşe', kind: 'Parent', userId: 'u2')),
        CallContact(to: 'family', party: CallParty(identity: 'family', name: 'Aile', kind: 'Family')),
      ];

  @override
  Future<CallInfo> decline(String callId) async {
    declined.add(callId);
    return _call(id: callId, status: 'Declined');
  }

  @override
  Future<CallInfo> get(String callId) async => _call(id: callId, status: closed.contains(callId) ? 'Ended' : 'Active');

  @override
  Future<CallInfo> leave(String callId) async {
    left.add(callId);
    return _call(id: callId, status: 'Ended');
  }

  @override
  Future<List<CallInfo>> open() async => ringing;

  @override
  Future<CallJoin> start(String to, {bool video = true}) async {
    started.add((to, video));
    return _join(_call(id: 'out', caller: 'u:u1', callerName: 'Elif'));
  }
}

class _NoMedia implements CallMedia {
  _NoMedia({this.torch = true});

  final bool torch;
  final screenLight = <bool>[];
  final torchSet = <bool>[];

  @override
  Future<bool> hasTorch(Room? room) async => torch;
  @override
  Future<void> setTorch(Room? room, bool on) async => torchSet.add(on);
  @override
  Future<void> setScreenLight(bool on) async => screenLight.add(on);
  @override
  Future<Room?> connect(CallJoin join, {required bool video}) async => null;
  @override
  Future<void> disconnect(Room? room) async {}
  @override
  Future<void> flipCamera(Room? room, bool front) async {}
  @override
  Future<void> setCamera(Room? room, bool on) async {}
  @override
  Future<void> setMic(Room? room, bool on) async {}
  @override
  Future<void> setSpeaker(bool on) async {}
}

class _NoMessages implements MessagesRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<List<FamilyChatMessage>> messages(String familyId, String key, {DateTime? after, DateTime? before}) async => const [];

  @override
  Future<void> markRead(String familyId, String key) async {}
}

Widget _app(Widget child, _FakeCalls calls, {List<CallInfo> history = const [], _NoMedia? media}) => ProviderScope(
      overrides: [
        meProvider.overrideWith((ref) async => _me),
        childSessionProvider.overrideWith((ref) async => null),
        activeCallsApiProvider.overrideWithValue(calls),
        childCallsApiProvider.overrideWith((ref) => throw UnimplementedError()),
        callMediaProvider.overrideWithValue(media ?? _NoMedia()),
        chatRealtimeProvider.overrideWithValue(NoChatRealtime()),
        messagesRepositoryProvider.overrideWithValue(_NoMessages()),
        chatCallsProvider.overrideWith((ref, k) async => history),
        kidCallContactsProvider.overrideWith((ref) => calls.contacts()),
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
        builder: (context, child) => CallOverlay(child: child!),
        home: child,
      ),
    );

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets('an incoming call covers the app and can be declined', (tester) async {
    _phone(tester);
    final calls = _FakeCalls()..ringing = [_call()];
    await tester.pumpWidget(_app(const Scaffold(body: Text('Bugün')), calls));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('call.incoming.name')), findsOneWidget);
    expect(find.text('Ayşe Babaanne'), findsOneWidget);
    expect(find.text('Hally · görüntülü arama'), findsOneWidget);

    await tester.tap(find.byKey(const Key('call.decline')));
    await tester.pumpAndSettle();
    expect(calls.declined, ['c1']);
    expect(find.byKey(const Key('call.incoming.name')), findsNothing);
    // A declined call does not ring again on the next poll.
    final container = ProviderScope.containerOf(tester.element(find.text('Bugün')));
    await container.read(callControllerProvider.notifier).poll();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('call.incoming.name')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('accepting enters the call, hanging up shows that it ended', (tester) async {
    _phone(tester);
    final calls = _FakeCalls()..ringing = [_call()];
    await tester.pumpWidget(_app(const Scaffold(body: Text('Bugün')), calls));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('call.accept')));
    await tester.pumpAndSettle();
    expect(calls.accepted, ['c1']);

    await tester.tap(find.byKey(const Key('call.end')));
    await tester.pump();
    await tester.pump();
    expect(calls.left, ['c1']);
    expect(find.text('Görüşme bitti'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('Görüşme bitti'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the call screen closes when the server says the call ended, even without the live event', (tester) async {
    _phone(tester);
    final calls = _FakeCalls()..ringing = [_call()];
    await tester.pumpWidget(_app(const Scaffold(body: Text('Bugün')), calls));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('call.accept')));
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(tester.element(find.text('Bugün')));
    expect(container.read(callControllerProvider).phase, CallPhase.inCall);

    // Still open: the screen stays.
    await tester.pump(CallController.watchEvery);
    await tester.pump();
    expect(container.read(callControllerProvider).phase, CallPhase.inCall);

    // The other side hung up.
    calls.closed.add('c1');
    await tester.pump(CallController.watchEvery);
    await tester.pump();
    expect(find.text('Görüşme bitti'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(container.read(callControllerProvider).phase, CallPhase.idle);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('in a direct call, the other person leaving the room ends the call here too', (tester) async {
    _phone(tester);
    final calls = _FakeCalls()..ringing = [_call()];
    await tester.pumpWidget(_app(const Scaffold(body: Text('Bugün')), calls));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('call.accept')));
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(tester.element(find.text('Bugün')));
    final controller = container.read(callControllerProvider.notifier);

    // Nobody in the room yet (still ringing on their side): no hang up.
    controller.peersChanged(0);
    await tester.pump();
    expect(container.read(callControllerProvider).phase, CallPhase.inCall);

    controller.peersChanged(1);
    controller.peersChanged(0);
    await tester.pump();
    await tester.pump();
    expect(calls.left, ['c1']);
    expect(find.text('Görüşme bitti'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a family call stays open when the room empties (others may still join)', (tester) async {
    _phone(tester);
    final calls = _FakeCalls()..ringing = [_call(kind: 'Family')];
    await tester.pumpWidget(_app(const Scaffold(body: Text('Bugün')), calls));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('call.accept')));
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(tester.element(find.text('Bugün')));
    final controller = container.read(callControllerProvider.notifier);
    // accept() reports the call as direct in the fake; put the family call back.
    controller.onCallChanged(_call(kind: 'Family', status: 'Active'));
    controller.peersChanged(1);
    controller.peersChanged(0);
    await tester.pump();
    expect(calls.left, isEmpty);
    expect(container.read(callControllerProvider).phase, CallPhase.inCall);
    await controller.hangUp();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('"Işık" lights the screen on the front camera, the torch on the back, and lets go when the call ends', (tester) async {
    _phone(tester);
    final calls = _FakeCalls()..ringing = [_call()];
    final media = _NoMedia();
    await tester.pumpWidget(_app(const Scaffold(body: Text('Bugün')), calls, media: media));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('call.accept')));
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(tester.element(find.text('Bugün')));
    final controller = container.read(callControllerProvider.notifier);
    CallState s() => container.read(callControllerProvider);

    // Front camera: the screen is the light.
    expect(s().canLight, isTrue);
    await controller.toggleLight();
    expect(s().lightOn, isTrue);
    expect(s().screenLight, isTrue);
    expect(media.screenLight, [true]);

    // Flip to the back camera: the screen light goes off and the torch takes over.
    await controller.flipCamera();
    expect(s().frontCamera, isFalse);
    expect(s().screenLight, isFalse);
    expect(media.screenLight, [true, false]);
    expect(media.torchSet, [true]);
    expect(s().lightOn, isTrue);

    // Camera off: no light, no button.
    await controller.toggleCamera();
    expect(s().lightOn, isFalse);
    expect(s().canLight, isFalse);
    expect(media.torchSet, [true, false]);
    await controller.toggleCamera();
    await controller.flipCamera();

    // Light on, then hang up: the phone's own brightness comes back.
    await controller.toggleLight();
    expect(media.screenLight.last, isTrue);
    await controller.hangUp();
    await tester.pump();
    expect(media.screenLight.last, isFalse);
    expect(s().lightOn, isFalse);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('without a torch the light button only works on the front camera', (tester) async {
    _phone(tester);
    final calls = _FakeCalls()..ringing = [_call()];
    final media = _NoMedia(torch: false);
    await tester.pumpWidget(_app(const Scaffold(body: Text('Bugün')), calls, media: media));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('call.accept')));
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(tester.element(find.text('Bugün')));
    final controller = container.read(callControllerProvider.notifier);
    await controller.flipCamera();
    expect(container.read(callControllerProvider).canLight, isFalse);
    await controller.toggleLight();
    expect(container.read(callControllerProvider).lightOn, isFalse);
    expect(media.torchSet, isEmpty);
    await controller.hangUp();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('"Kabul et" on the ringing notification joins without a second tap', (tester) async {
    _phone(tester);
    final calls = _FakeCalls()..ringing = [_call()];
    callToAcceptOnOpen = 'c1';
    addTearDown(() => callToAcceptOnOpen = null);
    await tester.pumpWidget(_app(const Scaffold(body: Text('Bugün')), calls));
    await tester.pumpAndSettle();
    expect(calls.accepted, ['c1']);
    expect(callToAcceptOnOpen, isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a direct chat calls from its header and shows past and missed calls', (tester) async {
    _phone(tester);
    final calls = _FakeCalls();
    await tester.pumpWidget(_app(const ChatScreen(chatKey: 'u2', title: 'Ayşe'), calls, history: [
      _call(id: 'h1', status: 'Ended', caller: 'u:u1', callerName: 'Elif'),
      _call(id: 'h2', status: 'Missed', video: false),
    ]));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('chat.voiceCall')), findsOneWidget);
    expect(find.text('Görüntülü görüşme'), findsOneWidget);
    expect(find.textContaining('6 dk 12 sn'), findsOneWidget);
    expect(find.text('Cevapsız sesli arama'), findsOneWidget);

    await tester.tap(find.byKey(const Key('call.callBack')));
    await tester.pump();
    expect(calls.started, [('u2', false)]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the family chat starts a family call', (tester) async {
    _phone(tester);
    final calls = _FakeCalls();
    await tester.pumpWidget(_app(const ChatScreen(chatKey: familyChatKey), calls));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chat.voiceCall')), findsNothing);
    await tester.tap(find.byKey(const Key('chat.videoCall')));
    await tester.pump();
    expect(calls.started, [('family', true)]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets("a child's phone lists the parents with big call buttons", (tester) async {
    _phone(tester);
    final calls = _FakeCalls();
    await tester.pumpWidget(_app(const Scaffold(body: KidCallPage()), calls));
    await tester.pumpAndSettle();
    expect(find.text('Kimi aramak istersin?'), findsOneWidget);
    expect(find.text('Murat'), findsOneWidget);
    await tester.tap(find.byKey(const Key('kid.call.p2')));
    await tester.pump();
    expect(calls.started, [('p2', true)]);
    await tester.pumpWidget(const SizedBox());
  });

  test('a missed call push opens the chat with the caller', () {
    expect(pushRoute({'kind': 'CallMissed', 'callKind': 'Direct', 'callerIdentity': 'u:0123456789abcdef0123456789abcdef'}),
        '/chats/01234567-89ab-cdef-0123-456789abcdef');
    expect(pushRoute({'kind': 'CallMissed', 'callKind': 'Family', 'callerIdentity': 'u:0123456789abcdef0123456789abcdef'}), '/chats/family');
    expect(pushRoute({'kind': 'CallIncoming'}), '/chats');
  });
}
