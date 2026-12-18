import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'call_controller.dart';

/// What a call sounds like on this phone: the phone's own ringtone while a call rings here, and a ring-back tone
/// while this phone is calling someone who has not answered yet.
enum CallSound { none, ringtone, ringback }

/// Picks the sound for a call state. Pure so it can be unit tested.
CallSound callSoundFor(CallState state) {
  final call = state.call;
  if (call == null) return CallSound.none;
  if (state.phase == CallPhase.incoming) return CallSound.ringtone;
  final mine = call.caller.identity == state.identity;
  if (mine && call.isRinging && (state.phase == CallPhase.connecting || state.phase == CallPhase.inCall)) return CallSound.ringback;
  return CallSound.none;
}

/// Plays [CallSound]s. Android: RingtoneManager / ToneGenerator (MainActivity, channel `hally/call_sounds`).
class CallSoundPlayer {
  static const _channel = MethodChannel('hally/call_sounds');

  Future<void> play(CallSound sound) async {
    try {
      await _channel.invokeMethod<void>(switch (sound) {
        CallSound.ringtone => 'ringtone',
        CallSound.ringback => 'ringback',
        CallSound.none => 'stop',
      });
    } catch (e) {
      // No sound on this platform (tests, iPhone for now): the call still works.
      debugPrint('call sounds: $e');
    }
  }

  /// Android: shows Hally over the lock screen (and wakes the screen) while a call rings or runs, so a locked phone
  /// shows the call instead of hiding it behind the PIN. Off again when the call is over.
  /// Android: starts or stops the ongoing-call service (MainActivity, CallService.kt).
  Future<void> keepAlive(({bool video, String name})? call) async {
    try {
      await _channel.invokeMethod<void>('callService', {'on': call != null, 'video': call?.video ?? false, 'name': call?.name ?? ''});
    } catch (e) {
      debugPrint('call sounds: $e');
    }
  }

  Future<void> showOverLock(bool on) async {
    try {
      await _channel.invokeMethod<void>('overLock', on);
    } catch (e) {
      debugPrint('call sounds: $e');
    }
  }
}

/// What keeps a call this phone is in alive with the screen off (Android): null when there is no such call. The other
/// person's name goes in the ongoing-call notification; [video] also keeps the screen on.
({bool video, String name})? callKeepAliveFor(CallState state) {
  final call = state.call;
  if (call == null || !(state.phase == CallPhase.connecting || state.phase == CallPhase.inCall)) return null;
  final mine = call.caller.identity == state.identity;
  final other = mine ? call.callee : call.caller;
  return (video: call.video && state.cameraOn, name: other?.name ?? '');
}

/// Whether Hally should show over the lock screen for this call state: from ringing until the call is over.
bool callShowsOverLock(CallState state) => state.phase == CallPhase.incoming || state.phase == CallPhase.connecting || state.phase == CallPhase.inCall;

final callSoundPlayerProvider = Provider<CallSoundPlayer>((ref) => CallSoundPlayer());

/// Follows the call and starts or stops the sound. HallyApp watches it so it runs whenever a call is on.
final callSoundsProvider = Provider<void>((ref) {
  final player = ref.watch(callSoundPlayerProvider);
  var current = CallSound.none;
  void apply(CallState state) {
    final next = callSoundFor(state);
    if (next == current) return;
    current = next;
    player.play(next);
  }

  // The ringing notification already turned "over the lock screen" on natively when it opened the app; the call
  // shows up a moment later (the app asks the server). Turn it off only once a call is over, or if none shows up.
  bool? overLock;
  Timer? noCall;
  void applyLock(CallState state) {
    final next = callShowsOverLock(state);
    if (next) noCall?.cancel();
    if (next == overLock) return;
    if (overLock == null && !next) {
      if (noCall?.isActive ?? false) return;
      noCall = Timer(const Duration(seconds: 20), () {
        if (overLock == null) player.showOverLock(false);
      });
      return;
    }
    overLock = next;
    player.showOverLock(next);
  }

  ({bool video, String name})? alive;
  void applyAlive(CallState state) {
    final next = callKeepAliveFor(state);
    if (next == alive) return;
    alive = next;
    player.keepAlive(next);
  }

  ref.listen<CallState>(callControllerProvider, (_, next) {
    apply(next);
    applyLock(next);
    applyAlive(next);
  }, fireImmediately: true);
  ref.onDispose(() {
    noCall?.cancel();
    if (current != CallSound.none) player.play(CallSound.none);
    if (overLock == true) player.showOverLock(false);
    if (alive != null) player.keepAlive(null);
  });
});
