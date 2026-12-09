import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// What happened on the iPhone call screen (CallKit): `accept`, `decline` or `hangup` of a call, or `incoming`.
@immutable
class CallKitEvent {
  const CallKitEvent(this.action, this.callId, this.familyId);

  factory CallKitEvent.fromMap(Map<Object?, Object?> map) =>
      CallKitEvent('${map['action']}', '${map['callId'] ?? ''}'.toLowerCase(), map['familyId'] as String?);

  final String action;
  final String callId;
  final String? familyId;
}

/// iPhone only: calls ring on the phone's own call screen through VoIP pushes, also when Hally is closed
/// (ios/Runner/CallKitBridge.swift). This side hands the VoIP token to the server, and passes what the person did on
/// the call screen to the call controller.
class IosCallKit {
  IosCallKit._();

  static const _channel = MethodChannel('app.hally/callkit');

  static final _tokens = StreamController<String?>.broadcast();
  static final _events = StreamController<CallKitEvent>.broadcast();
  static final _buffer = <CallKitEvent>[];
  static Future<String?>? _started;
  static String? _token;

  /// Off on Android, on the web and in tests (no native side there).
  static bool get supported => !kIsWeb && Platform.isIOS && !Platform.environment.containsKey('FLUTTER_TEST');

  /// The phone's VoIP token for the server, once iOS has handed it out (null before, and on Android).
  static String? get token => _token;

  /// A new or withdrawn VoIP token: the device registration is sent again.
  static Stream<String?> get tokenChanges => _tokens.stream;

  /// Call screen actions. The first listener also gets those from before it listened (Kabul et while Hally was
  /// closed arrives at app start, before the call controller exists).
  static Stream<CallKitEvent> get events {
    final buffered = List.of(_buffer);
    _buffer.clear();
    return Stream<CallKitEvent>.multi((c) {
      buffered.forEach(c.add);
      final sub = _events.stream.listen(c.add, onError: c.addError, onDone: c.close);
      c.onCancel = sub.cancel;
    });
  }

  /// Connects to the native side once; returns the VoIP token known so far.
  static Future<String?> start() {
    if (!supported) return Future.value();
    return _started ??= () async {
      _channel.setMethodCallHandler((call) async {
        if (call.method != 'event') return;
        final map = Map<Object?, Object?>.from(call.arguments as Map);
        if (map['action'] == 'token') {
          _token = map['token'] as String?;
          _tokens.add(_token);
          return;
        }
        final event = CallKitEvent.fromMap(map);
        if (_events.hasListener) {
          _events.add(event);
        } else {
          _buffer.add(event);
        }
      });
      try {
        _token = await _channel.invokeMethod<String>('ready');
      } catch (e) {
        debugPrint('callkit: $e');
      }
      return _token;
    }();
  }

  /// Waits a moment for the VoIP token (iOS hands it out shortly after start), so the first device registration
  /// can already carry it.
  static Future<String?> waitForToken({Duration max = const Duration(seconds: 3)}) async {
    if (!supported) return null;
    await start();
    if (_token != null) return _token;
    try {
      return await tokenChanges.firstWhere((t) => t != null).timeout(max);
    } catch (_) {
      return _token;
    }
  }

  /// Takes the call off the call screen (it ended, was answered in Hally, or was declined there).
  static Future<void> end(String callId) async {
    if (!supported) return;
    try {
      await _channel.invokeMethod<void>('end', {'callId': callId});
    } catch (e) {
      debugPrint('callkit: $e');
    }
  }
}
