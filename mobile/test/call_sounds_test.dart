import 'package:flutter_test/flutter_test.dart';
import 'package:hally/features/calls/call_controller.dart';
import 'package:hally/features/calls/call_sounds.dart';
import 'package:hally/features/calls/calls_repository.dart';

CallInfo _call({required String caller, String status = 'Ringing'}) => CallInfo.fromJson({
      'id': 'c1',
      'familyId': 'f1',
      'kind': 'Direct',
      'video': true,
      'status': status,
      'startedAt': DateTime.now().toUtc().toIso8601String(),
      'caller': {'identity': caller, 'name': 'Güler'},
      'participants': const [],
    });

void main() {
  test('an incoming call rings, my own ringing call plays the ring-back tone, an answered one is silent', () {
    expect(callSoundFor(const CallState()), CallSound.none);
    expect(callSoundFor(CallState(phase: CallPhase.incoming, call: _call(caller: 'u:b'), identity: 'u:a')), CallSound.ringtone);
    expect(callSoundFor(CallState(phase: CallPhase.inCall, call: _call(caller: 'u:a'), identity: 'u:a')), CallSound.ringback);
    expect(callSoundFor(CallState(phase: CallPhase.connecting, call: _call(caller: 'u:a'), identity: 'u:a')), CallSound.ringback);
    expect(callSoundFor(CallState(phase: CallPhase.inCall, call: _call(caller: 'u:a', status: 'Active'), identity: 'u:a')), CallSound.none);
    expect(callSoundFor(CallState(phase: CallPhase.inCall, call: _call(caller: 'u:b', status: 'Active'), identity: 'u:a')), CallSound.none);
    expect(callSoundFor(CallState(phase: CallPhase.ended, call: _call(caller: 'u:a', status: 'Missed'), identity: 'u:a')), CallSound.none);
  });

  test('Hally shows over the lock screen from ringing until the call is over', () {
    expect(callShowsOverLock(const CallState()), isFalse);
    expect(callShowsOverLock(CallState(phase: CallPhase.incoming, call: _call(caller: 'u:b'), identity: 'u:a')), isTrue);
    expect(callShowsOverLock(CallState(phase: CallPhase.connecting, call: _call(caller: 'u:b'), identity: 'u:a')), isTrue);
    expect(callShowsOverLock(CallState(phase: CallPhase.inCall, call: _call(caller: 'u:b', status: 'Active'), identity: 'u:a')), isTrue);
    expect(callShowsOverLock(CallState(phase: CallPhase.ended, call: _call(caller: 'u:b', status: 'Ended'), identity: 'u:a')), isFalse);
  });

  test('a call this phone is in stays alive with the screen off; a video call with the camera on keeps the screen on', () {
    expect(callKeepAliveFor(const CallState()), isNull);
    expect(callKeepAliveFor(CallState(phase: CallPhase.incoming, call: _call(caller: 'u:b'), identity: 'u:a')), isNull);
    expect(callKeepAliveFor(CallState(phase: CallPhase.inCall, call: _call(caller: 'u:b', status: 'Active'), identity: 'u:a', cameraOn: true)),
        (video: true, name: 'Güler'));
    expect(callKeepAliveFor(CallState(phase: CallPhase.inCall, call: _call(caller: 'u:b', status: 'Active'), identity: 'u:a', cameraOn: false))?.video,
        isFalse);
    expect(callKeepAliveFor(CallState(phase: CallPhase.connecting, call: _call(caller: 'u:a'), identity: 'u:a')), isNotNull);
    expect(callKeepAliveFor(CallState(phase: CallPhase.ended, call: _call(caller: 'u:b', status: 'Ended'), identity: 'u:a')), isNull);
  });
}
