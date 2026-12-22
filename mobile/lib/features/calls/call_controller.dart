import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:screen_brightness/screen_brightness.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/auth_repository.dart';
import '../child_mode/child_mode_repository.dart';
import '../messages/chat_realtime.dart';
import '../notifications/device_notifications.dart' show NotificationTarget;
import 'call_notifications.dart' show callToAcceptOnOpen, declineCallFromNotification, onCallAcceptRequested;
import 'callkit.dart';
import 'calls_repository.dart';

enum CallPhase {
  idle,

  /// Someone is calling this phone; the incoming call screen shows.
  incoming,

  /// This phone started a call, or accepted one, and is entering the room.
  connecting,

  /// In the room (a call this phone started rings the others from here).
  inCall,

  /// The call just ended; the screen shows why for a moment.
  ended,
}

@immutable
class CallState {
  const CallState({
    this.phase = CallPhase.idle,
    this.call,
    this.identity,
    this.room,
    this.micOn = true,
    this.cameraOn = true,
    this.speakerOn = true,
    this.frontCamera = true,
    this.lightOn = false,
    this.torchAvailable = false,
    this.error,
  });

  final CallPhase phase;
  final CallInfo? call;

  /// This phone's identity in the call (`u:` or `c:`).
  final String? identity;
  final Room? room;
  final bool micOn;
  final bool cameraOn;
  final bool speakerOn;
  final bool frontCamera;

  /// "Işık": the screen ring light on the front camera, the phone's torch on the back camera.
  final bool lightOn;

  /// The back camera has a torch ("Fener"); the light button hides on the back camera without one.
  final bool torchAvailable;

  /// Whether the light button shows: front camera always (the screen is the light), back camera only with a torch.
  bool get canLight => cameraOn && (frontCamera || torchAvailable);

  /// The screen ring light shows (front camera, light on).
  bool get screenLight => lightOn && cameraOn && frontCamera;

  /// An API error code (e.g. `call.unavailable`, `call.child_quiet_hours`) or `call.connect_failed`.
  final String? error;

  bool get active => phase != CallPhase.idle;

  CallState copyWith({
    CallPhase? phase,
    CallInfo? call,
    String? identity,
    Room? room,
    bool? micOn,
    bool? cameraOn,
    bool? speakerOn,
    bool? frontCamera,
    bool? lightOn,
    bool? torchAvailable,
    String? error,
  }) =>
      CallState(
        phase: phase ?? this.phase,
        call: call ?? this.call,
        identity: identity ?? this.identity,
        room: room ?? this.room,
        micOn: micOn ?? this.micOn,
        cameraOn: cameraOn ?? this.cameraOn,
        speakerOn: speakerOn ?? this.speakerOn,
        frontCamera: frontCamera ?? this.frontCamera,
        lightOn: lightOn ?? this.lightOn,
        torchAvailable: torchAvailable ?? this.torchAvailable,
        error: error ?? this.error,
      );
}

/// The media side of a call, so tests can run without WebRTC.
abstract interface class CallMedia {
  /// Enters the room; returns it (or null in tests).
  Future<Room?> connect(CallJoin join, {required bool video});
  Future<void> setMic(Room? room, bool on);
  Future<void> setCamera(Room? room, bool on);
  Future<void> setSpeaker(bool on);
  Future<void> flipCamera(Room? room, bool front);

  /// Whether the camera in use has a torch.
  Future<bool> hasTorch(Room? room);
  Future<void> setTorch(Room? room, bool on);

  /// Screen brightness at full while the front-camera ring light is on; `false` gives the phone's own brightness back.
  Future<void> setScreenLight(bool on);
  Future<void> disconnect(Room? room);
}

class LiveKitCallMedia implements CallMedia {
  @override
  Future<Room?> connect(CallJoin join, {required bool video}) async {
    final room = Room(
      roomOptions: const RoomOptions(
        adaptiveStream: true,
        dynacast: true,
        defaultCameraCaptureOptions: CameraCaptureOptions(params: VideoParametersPresets.h540_169),
      ),
    );
    await room.connect(join.url, join.token);
    await room.localParticipant?.setMicrophoneEnabled(true);
    if (video) await room.localParticipant?.setCameraEnabled(true);
    await Hardware.instance.setSpeakerphoneOn(video);
    return room;
  }

  @override
  Future<void> setMic(Room? room, bool on) async => room?.localParticipant?.setMicrophoneEnabled(on);

  @override
  Future<void> setCamera(Room? room, bool on) async => room?.localParticipant?.setCameraEnabled(on);

  @override
  Future<void> setSpeaker(bool on) => Hardware.instance.setSpeakerphoneOn(on);

  @override
  Future<void> flipCamera(Room? room, bool front) async {
    final track = room?.localParticipant?.videoTrackPublications.firstOrNull?.track;
    if (track is LocalVideoTrack) await track.setCameraPosition(front ? CameraPosition.front : CameraPosition.back);
  }

  LocalVideoTrack? _camera(Room? room) {
    final track = room?.localParticipant?.videoTrackPublications.where((p) => p.source == TrackSource.camera).firstOrNull?.track;
    return track is LocalVideoTrack ? track : null;
  }

  @override
  Future<bool> hasTorch(Room? room) async => await _camera(room)?.mediaStreamTrack.hasTorch() ?? false;

  @override
  Future<void> setTorch(Room? room, bool on) async => _camera(room)?.mediaStreamTrack.setTorch(on);

  @override
  Future<void> setScreenLight(bool on) =>
      on ? ScreenBrightness.instance.setApplicationScreenBrightness(1) : ScreenBrightness.instance.resetApplicationScreenBrightness();

  @override
  Future<void> disconnect(Room? room) async {
    await room?.disconnect();
    await room?.dispose();
  }
}

final callMediaProvider = Provider<CallMedia>((ref) => LiveKitCallMedia());

/// The calls API of whoever uses this phone: the child's phone in child mode, otherwise the signed-in adult's family.
final activeCallsApiProvider = Provider<CallsApi?>((ref) {
  final child = ref.watch(childSessionProvider).value;
  if (child != null) return ref.watch(childCallsApiProvider);
  final familyId = ref.watch(meProvider.select((me) => me.value?.primaryFamily?.id));
  return familyId == null ? null : ref.watch(familyCallsApiProvider(familyId));
});

/// Who this person may call now (the server's rules: a caregiver only the parents, and the children in their care when
/// the family allows it). Chat rows and chat headers show call buttons only for these.
final callContactsProvider = FutureProvider.autoDispose<Set<String>>((ref) async {
  final api = ref.watch(activeCallsApiProvider);
  return api == null ? const {} : {for (final c in await api.contacts()) c.to};
});

/// One call at a time on this phone: ringing, entering the room, the room itself and hanging up. The call screen
/// ([CallOverlay]) shows whenever the phase is not idle.
class CallController extends Notifier<CallState> {
  Timer? _ringTimeout;
  Timer? _endedTimer;

  /// In a call: asks the server every few seconds whether it is still open, so the screen closes even when the live
  /// channel missed the "ended" event (child's phones have none, and a phone back from the background may have lost it).
  Timer? _watch;

  /// The other person has been in the room of this direct call; when they are gone again, the call is over.
  bool _peerSeen = false;
  StreamSubscription<Map<String, dynamic>>? _live;
  StreamSubscription<CallKitEvent>? _callKit;
  final _declined = <String>{};

  /// iPhone: calls answered on the phone's call screen (CallKit). They stay there while they last (iOS keeps the
  /// microphone running in the background for them); a call answered in Hally is taken off it.
  final _callKitAnswered = <String>{};

  AppLifecycleListener? _lifecycle;

  @override
  CallState build() {
    _live = ref.watch(chatRealtimeProvider).callEvents.listen(_onLive);
    // Back from the background (or opened from a call notification): is something ringing?
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(poll()));
    Future.microtask(poll);
    onCallAcceptRequested = _acceptFromNotification;
    if (IosCallKit.supported) _callKit = IosCallKit.events.listen(_onCallKit);
    ref.onDispose(() {
      _callKit?.cancel();
      if (onCallAcceptRequested == _acceptFromNotification) onCallAcceptRequested = null;
      _lifecycle?.dispose();
      _live?.cancel();
      _ringTimeout?.cancel();
      _endedTimer?.cancel();
      _watch?.cancel();
    });
    return const CallState();
  }

  /// "Kabul et" on the ringing notification: join the call it was for, now if it is on screen, otherwise as soon as
  /// it arrives (the app may still be starting).
  void _acceptFromNotification() {
    final id = callToAcceptOnOpen;
    if (id == null) return;
    if (state.phase == CallPhase.incoming && state.call?.id == id) {
      callToAcceptOnOpen = null;
      unawaited(accept());
    } else {
      unawaited(poll());
    }
  }

  /// Kabul et, Reddet or the red button on the iPhone call screen (CallKitBridge.swift).
  void _onCallKit(CallKitEvent e) {
    switch (e.action) {
      case 'incoming':
        unawaited(poll());
      case 'accept':
        _callKitAnswered.add(e.callId);
        callToAcceptOnOpen = e.callId;
        _acceptFromNotification();
      case 'decline':
        if (state.phase == CallPhase.incoming && state.call?.id == e.callId) {
          unawaited(decline());
        } else if (e.familyId != null) {
          _declined.add(e.callId);
          unawaited(declineCallFromNotification(NotificationTarget(type: 'call', familyId: e.familyId!, id: e.callId)));
        }
      case 'hangup':
        if (state.call?.id == e.callId) unawaited(hangUp());
    }
  }

  /// Takes a call off the iPhone call screen (no-op elsewhere, and for calls it does not show).
  void _endCallKit(String? callId) {
    if (callId == null) return;
    _callKitAnswered.remove(callId);
    unawaited(IosCallKit.end(callId));
  }

  CallsApi? get _api => ref.read(activeCallsApiProvider);
  CallMedia get _media => ref.read(callMediaProvider);

  void _onLive(Map<String, dynamic> payload) {
    final raw = payload['call'];
    if (raw is Map) onCallChanged(CallInfo.fromJson(Map<String, dynamic>.from(raw)));
  }

  /// A call changed on the server (live channel, push or a poll).
  void onCallChanged(CallInfo call) {
    final current = state.call;
    if (current != null && current.id == call.id) {
      if (!call.isOpen) {
        _finish(call);
      } else {
        state = state.copyWith(call: call);
      }
      return;
    }
    if (state.phase == CallPhase.idle && call.isOpen) _maybeRing(call);
  }

  /// Asks the server for calls ringing for this phone (app start, back from the background, a call push, or the
  /// child's phone every few seconds).
  Future<void> poll() async {
    final api = _api;
    if (api == null || state.phase != CallPhase.idle) return;
    try {
      // At app start the profile may still be loading; the identity check below needs it.
      await Future.wait<Object?>([ref.read(childSessionProvider.future), ref.read(meProvider.future)]).catchError((Object _) => <Object?>[]);
      for (final call in await api.open()) {
        if (state.phase != CallPhase.idle) break;
        _maybeRing(call);
      }
    } catch (_) {
      // Quiet: the next poll or push tries again.
    }
  }

  /// A push said this call changed (ended, missed): reload it.
  Future<void> refresh(String callId) async {
    try {
      final call = await _api?.get(callId);
      if (call != null) onCallChanged(call);
    } catch (_) {}
  }

  void _maybeRing(CallInfo call) {
    final me = _myIdentity(call);
    if (me == null || call.caller.identity == me || call.inCall.contains(me) || _declined.contains(call.id)) return;
    // A family call stays joinable while it runs; a direct one only rings.
    final age = DateTime.now().difference(call.startedAt.toLocal());
    if (!call.isRinging && !(call.isFamily && age < CallInfo.ringFor)) return;
    state = CallState(phase: CallPhase.incoming, call: call, identity: me, cameraOn: call.video);
    if (callToAcceptOnOpen == call.id) {
      callToAcceptOnOpen = null;
      unawaited(accept());
      return;
    }
    HapticFeedback.heavyImpact();
    _ringTimeout?.cancel();
    final left = CallInfo.ringFor - age;
    _ringTimeout = Timer(left.isNegative ? Duration.zero : left, () {
      if (state.phase == CallPhase.incoming && state.call?.id == call.id) _finish(call, missed: true);
    });
  }

  /// This phone's identity among the call's invitees: the child's on a child's phone, otherwise the user's.
  String? _myIdentity(CallInfo call) {
    final child = ref.read(childSessionProvider).value;
    if (child != null) return 'c:${child.childId.replaceAll('-', '')}';
    final userId = ref.read(meProvider).value?.id;
    return userId == null ? null : 'u:${userId.replaceAll('-', '')}';
  }

  Future<void> start(String to, {required bool video}) async {
    final api = _api;
    if (api == null || state.active) return;
    state = CallState(phase: CallPhase.connecting, cameraOn: video, speakerOn: video);
    try {
      final join = await api.start(to, video: video);
      state = state.copyWith(call: join.call, identity: join.identity);
      await _enter(join, video: video);
    } on ApiException catch (e) {
      _fail(e.code ?? 'call.failed');
    }
  }

  Future<void> accept() async {
    final call = state.call;
    final api = _api;
    if (call == null || api == null || state.phase != CallPhase.incoming) return;
    _ringTimeout?.cancel();
    // Answered here, not on the iPhone call screen: take it off there.
    if (!_callKitAnswered.contains(call.id)) _endCallKit(call.id);
    state = state.copyWith(phase: CallPhase.connecting, speakerOn: call.video);
    try {
      final join = await api.accept(call.id);
      state = state.copyWith(call: join.call, identity: join.identity);
      await _enter(join, video: call.video);
    } on ApiException catch (e) {
      _fail(e.code ?? 'call.failed');
    }
  }

  Future<void> decline() async {
    final call = state.call;
    if (call == null) return;
    _ringTimeout?.cancel();
    _declined.add(call.id);
    _endCallKit(call.id);
    state = const CallState();
    try {
      await _api?.decline(call.id);
    } catch (_) {
      // The call rings out on its own.
    }
  }

  Future<void> _enter(CallJoin join, {required bool video}) async {
    try {
      final room = await _media.connect(join, video: video);
      if (state.phase != CallPhase.connecting || state.call?.id != join.call.id) {
        // Hung up while connecting.
        await _media.disconnect(room);
        return;
      }
      room?.addListener(_onRoomChanged);
      _peerSeen = false;
      state = state.copyWith(phase: CallPhase.inCall, room: room);
      _watch?.cancel();
      _watch = Timer.periodic(watchEvery, (_) => unawaited(_checkStillOpen()));
      if (room != null) peersChanged(room.remoteParticipants.length);
    } catch (e) {
      debugPrint('call: connect failed ($e)');
      try {
        await _api?.leave(join.call.id);
      } catch (_) {}
      _fail('call.connect_failed');
    }
  }

  /// How often a phone in a call checks that the call is still open.
  @visibleForTesting
  static Duration watchEvery = const Duration(seconds: 4);

  void _onRoomChanged() {
    final room = state.room;
    if (room == null || state.phase != CallPhase.inCall) return;
    if (room.connectionState == ConnectionState.disconnected) {
      unawaited(hangUp());
    } else {
      peersChanged(room.remoteParticipants.length);
    }
  }

  /// The number of other people in the room changed. In a direct call, the other person leaving the room (hung up,
  /// app closed, phone lost the connection for good) ends the call here too, without waiting for the server.
  @visibleForTesting
  void peersChanged(int others) {
    final call = state.call;
    if (state.phase != CallPhase.inCall || call == null || call.isFamily) return;
    if (others > 0) {
      _peerSeen = true;
    } else if (_peerSeen) {
      _peerSeen = false;
      unawaited(hangUp());
    }
  }

  Future<void> _checkStillOpen() async {
    final id = state.call?.id;
    if (id == null || state.phase != CallPhase.inCall) return;
    try {
      final call = await _api?.get(id);
      if (call != null && !call.isOpen) onCallChanged(call);
    } catch (_) {
      // Offline for a moment: the next check tries again.
    }
  }

  Future<void> hangUp() async {
    final call = state.call;
    _ringTimeout?.cancel();
    _watch?.cancel();
    _releaseLight();
    final room = state.room;
    room?.removeListener(_onRoomChanged);
    if (call == null) {
      state = const CallState();
      return;
    }
    _endCallKit(call.id);
    CallInfo? ended;
    try {
      ended = await _api?.leave(call.id);
    } catch (_) {
      // The media server tells the API when we are gone.
    }
    await _media.disconnect(room).catchError((Object _) {});
    _showEnded(ended ?? call);
  }

  Future<void> toggleMic() async {
    final on = !state.micOn;
    state = state.copyWith(micOn: on);
    await _media.setMic(state.room, on).catchError((Object _) {});
  }

  Future<void> toggleCamera() async {
    final on = !state.cameraOn;
    if (!on) await _lightOff();
    state = state.copyWith(cameraOn: on);
    await _media.setCamera(state.room, on).catchError((Object _) {});
    if (on && !state.frontCamera) await _checkTorch();
  }

  /// "Işık" / "Fener": the screen lights the face on the front camera, the torch on the back camera.
  Future<void> toggleLight() async {
    final on = !state.lightOn;
    if (on && !state.canLight) return;
    state = state.copyWith(lightOn: on);
    await _applyLight(on);
  }

  Future<void> _applyLight(bool on) async {
    if (state.frontCamera) {
      await _media.setScreenLight(on).catchError((Object _) {});
    } else {
      await _media.setTorch(state.room, on).catchError((Object _) {});
    }
  }

  /// Turns the light off for the camera in use (before a flip, camera off or the end of the call).
  Future<void> _lightOff() async {
    if (!state.lightOn) return;
    await _applyLight(false);
    state = state.copyWith(lightOn: false);
  }

  Future<void> _checkTorch() async {
    final has = await _media.hasTorch(state.room).catchError((Object _) => false);
    state = state.copyWith(torchAvailable: has);
  }

  Future<void> toggleSpeaker() async {
    final on = !state.speakerOn;
    state = state.copyWith(speakerOn: on);
    await _media.setSpeaker(on).catchError((Object _) {});
  }

  Future<void> flipCamera() async {
    // The light follows the camera: screen light on the front, torch on the back.
    final wasOn = state.lightOn;
    await _lightOff();
    final front = !state.frontCamera;
    state = state.copyWith(frontCamera: front, torchAvailable: false);
    await _media.flipCamera(state.room, front).catchError((Object _) {});
    if (!front) await _checkTorch();
    if (wasOn && state.canLight) await toggleLight();
  }

  void _finish(CallInfo call, {bool missed = false}) {
    _ringTimeout?.cancel();
    _watch?.cancel();
    _releaseLight();
    _endCallKit(call.id);
    final room = state.room;
    room?.removeListener(_onRoomChanged);
    if (state.phase == CallPhase.incoming) {
      // Stopped ringing here (answered elsewhere, caller hung up, or nobody answered): no "ended" page.
      state = const CallState();
      return;
    }
    unawaited(_media.disconnect(room).catchError((Object _) {}));
    _showEnded(call);
  }

  void _showEnded(CallInfo call) {
    state = CallState(phase: CallPhase.ended, call: call, identity: state.identity);
    _endedTimer?.cancel();
    _endedTimer = Timer(const Duration(seconds: 2), () {
      if (state.phase == CallPhase.ended) state = const CallState();
    });
  }

  void _fail(String code) {
    _ringTimeout?.cancel();
    _watch?.cancel();
    _releaseLight();
    _endCallKit(state.call?.id);
    state = CallState(phase: CallPhase.ended, call: state.call, identity: state.identity, error: code);
    _endedTimer?.cancel();
    _endedTimer = Timer(const Duration(seconds: 3), () {
      if (state.phase == CallPhase.ended) state = const CallState();
    });
  }

  /// The call is ending: the phone's own brightness comes back (the torch goes off with the camera).
  void _releaseLight() {
    if (!state.lightOn) return;
    if (state.frontCamera) unawaited(_media.setScreenLight(false).catchError((Object _) {}));
    state = state.copyWith(lightOn: false);
  }

  /// Closes the "ended" page at once.
  void dismiss() {
    if (state.phase == CallPhase.ended) state = const CallState();
  }
}

final callControllerProvider = NotifierProvider<CallController, CallState>(CallController.new);
