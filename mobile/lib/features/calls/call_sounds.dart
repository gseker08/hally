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
}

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

  ref.listen<CallState>(callControllerProvider, (_, next) => apply(next), fireImmediately: true);
  ref.onDispose(() {
    if (current != CallSound.none) player.play(CallSound.none);
  });
});
