import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';
import 'package:local_auth_android/local_auth_android.dart';
import 'package:local_auth_darwin/local_auth_darwin.dart';

import '../../l10n/gen/app_localizations.dart';
import '../auth/token_storage.dart';
import '../locale/app_language.dart';

/// Ebeveyn kilidi: a child holding a parent's phone must not approve their own cherries, grant screen time or
/// leave child mode. Sensitive calls first ask for the phone's own lock (face, fingerprint or the phone's code).
/// One check is good for [ParentLock.grace]. Hally never sees the face, fingerprint or code: the system does it.

/// What a sensitive call touches; shown in Profile → Güvenlik.
enum ParentLockArea { cherries, screen, childMode, money, family }

final _family = RegExp(r'^/api/v1/families/[^/]+(/.*)?$');

/// The area a call belongs to, or null when it needs no check. Only writes are guarded.
ParentLockArea? parentLockAreaFor(String method, String path) {
  final m = method.toUpperCase();
  if (m == 'GET' || m == 'HEAD') return null;
  final p = path.split('?').first;
  if (m == 'DELETE' && p == '/api/v1/me') return ParentLockArea.family;
  final match = _family.firstMatch(p);
  if (match == null) return null;
  final rest = match.group(1) ?? '';
  for (final rule in _rules) {
    if ((rule.method == null || rule.method == m) && rule.path.hasMatch(rest)) return rule.area;
  }
  return null;
}

class _Rule {
  const _Rule(this.method, this.pattern, this.area);

  final String? method;
  final String pattern;
  final ParentLockArea area;

  RegExp get path => RegExp('^$pattern\$');
}

const _seg = '[^/]+';
const _rules = [
  // Cherries: approving or rejecting a child's claim, ticking a chore for them, undoing an entry, spending a reward,
  // changing what chores and rewards are worth, saving an exam result (it pays cherries).
  _Rule('POST', '/claims/$_seg/(approve|reject)', ParentLockArea.cherries),
  _Rule('POST', '/children/$_seg/chores/$_seg/done', ParentLockArea.cherries),
  _Rule('DELETE', '/children/$_seg/points/$_seg', ParentLockArea.cherries),
  _Rule('POST', '/children/$_seg/rewards/$_seg/redeem', ParentLockArea.cherries),
  _Rule(null, '/chores(/$_seg)?', ParentLockArea.cherries),
  _Rule(null, '/rewards(/$_seg)?', ParentLockArea.cherries),
  _Rule('PUT', '/exams/$_seg/result', ParentLockArea.cherries),
  // Screen time: extra minutes, the daily goal, answering a child's "Bir şey iste".
  _Rule('POST', '/children/$_seg/screen-bonus', ParentLockArea.screen),
  _Rule('PUT', '/children/$_seg/screen-time/goal', ParentLockArea.screen),
  _Rule('POST', '/asks/$_seg/answer', ParentLockArea.screen),
  // Child mode: its settings, the exit PIN, pairing and unpairing a phone, a child's location sharing.
  _Rule('PUT', '/child-mode(/exit-pin)?', ParentLockArea.childMode),
  _Rule('POST', '/children/$_seg/pairing-code', ParentLockArea.childMode),
  _Rule('DELETE', '/children/$_seg/devices/$_seg', ParentLockArea.childMode),
  _Rule('PUT', '/children/$_seg/location', ParentLockArea.childMode),
  // Money: allowance settings and payouts, the subscription trial.
  _Rule('PUT', '/children/$_seg/allowance', ParentLockArea.money),
  _Rule('POST', '/allowance-requests/$_seg/decide', ParentLockArea.money),
  _Rule('POST', '/subscription/trial', ParentLockArea.money),
  // Family: invitations, a member's rights or departure, removing a member or a child.
  _Rule('POST', '/invitations', ParentLockArea.family),
  _Rule('PUT', '/members/$_seg/(access|departure)', ParentLockArea.family),
  _Rule('DELETE', '/members/$_seg(/departure)?', ParentLockArea.family),
  _Rule('DELETE', '/children/$_seg', ParentLockArea.family),
];

/// How a check with the phone's own lock ended.
enum DeviceAuthResult {
  ok,
  cancelled,

  /// The phone has no screen lock (or no way to check one): Hally cannot verify anyone and lets the call through.
  unavailable,
}

/// Texts for the system sheet.
class DeviceAuthTexts {
  const DeviceAuthTexts({required this.reason, required this.title, required this.cancel});

  final String reason;
  final String title;
  final String cancel;
}

abstract interface class DeviceAuthenticator {
  /// Whether the phone has a screen lock Hally can ask for.
  Future<bool> isAvailable();

  Future<DeviceAuthResult> authenticate(DeviceAuthTexts texts);
}

/// The phone's own lock via local_auth: face (Face ID or Android face unlock), fingerprint, or the phone's
/// PIN/pattern/password as a fallback.
class LocalDeviceAuthenticator implements DeviceAuthenticator {
  LocalDeviceAuthenticator([LocalAuthentication? auth]) : _auth = auth ?? LocalAuthentication();

  final LocalAuthentication _auth;

  @override
  Future<bool> isAvailable() async {
    try {
      return await _auth.isDeviceSupported();
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<DeviceAuthResult> authenticate(DeviceAuthTexts texts) async {
    try {
      final ok = await _auth.authenticate(
        localizedReason: texts.reason,
        authMessages: [
          AndroidAuthMessages(signInTitle: texts.title, signInHint: texts.reason, cancelButton: texts.cancel),
          IOSAuthMessages(cancelButton: texts.cancel),
        ],
        // Face or fingerprint first, the phone's code as the fallback.
        biometricOnly: false,
        persistAcrossBackgrounding: true,
      );
      return ok ? DeviceAuthResult.ok : DeviceAuthResult.cancelled;
    } on LocalAuthException catch (e) {
      return switch (e.code) {
        LocalAuthExceptionCode.noCredentialsSet || LocalAuthExceptionCode.noBiometricHardware => DeviceAuthResult.unavailable,
        _ => DeviceAuthResult.cancelled,
      };
    } on PlatformException {
      return DeviceAuthResult.cancelled;
    }
  }
}

/// Whether Ebeveyn kilidi is on; on unless turned off. Kept per phone in the keystore.
abstract interface class ParentLockStore {
  Future<bool> readEnabled();
  Future<void> writeEnabled(bool enabled);
}

class SecureParentLockStore implements ParentLockStore {
  SecureParentLockStore([FlutterSecureStorage? storage]) : _storage = storage ?? hallySecureStorage;

  static const _key = 'hally.parent_lock';
  final FlutterSecureStorage _storage;

  @override
  Future<bool> readEnabled() async => await _storage.read(key: _key) != 'off';

  @override
  Future<void> writeEnabled(bool enabled) => _storage.write(key: _key, value: enabled ? 'on' : 'off');
}

/// Raised (inside a DioException) when the parent lock check was cancelled; the call never left the phone.
class ParentLockCancelled implements Exception {
  const ParentLockCancelled();

  static const code = 'parent_lock.cancelled';

  @override
  String toString() => code;
}

class ParentLock {
  ParentLock({
    required DeviceAuthenticator authenticator,
    required ParentLockStore store,
    required AppLocalizations Function() l10n,
    DateTime Function()? clock,
  })  : _auth = authenticator,
        _store = store,
        _l10n = l10n,
        _clock = clock ?? DateTime.now;

  static const grace = Duration(minutes: 5);

  final DeviceAuthenticator _auth;
  final ParentLockStore _store;
  final AppLocalizations Function() _l10n;
  final DateTime Function() _clock;

  bool? _enabled;
  DateTime? _until;
  Future<DeviceAuthResult>? _pending;

  Future<bool> isEnabled() async => _enabled ??= await _store.readEnabled();

  Future<bool> isAvailable() => _auth.isAvailable();

  bool get unlocked => _until != null && _clock().isBefore(_until!);

  /// Turns the lock on or off. Turning it off asks for the phone's lock first, so a child cannot.
  Future<bool> setEnabled(bool enabled) async {
    if (!enabled && await isEnabled()) {
      final result = await _check(_l10n().parentLockReasonOff, force: true);
      if (result == DeviceAuthResult.cancelled) return false;
    }
    await _store.writeEnabled(enabled);
    _enabled = enabled;
    return true;
  }

  /// Asks for the phone's lock unless it was given in the last [grace]. True when the action may go ahead.
  /// [force] asks even when the lock is off (resetting the exit PIN).
  Future<bool> unlock(ParentLockArea area, {bool force = false}) async {
    if (!force && !await isEnabled()) return true;
    return await _check(_reasonFor(area), force: force) != DeviceAuthResult.cancelled;
  }

  /// Resetting a forgotten exit PIN: always asks for the phone's lock, even when the parent lock is off.
  Future<bool> confirmPinReset() async =>
      await _check(_l10n().parentLockReasonPinReset, force: true) != DeviceAuthResult.cancelled;

  /// Opening the Belge kasası: always asks for the phone's lock with [reason], even when the parent lock is off.
  /// A pass also counts as the parent lock check for the next [grace].
  Future<bool> confirm(String reason) async => await _check(reason, force: true) != DeviceAuthResult.cancelled;

  /// For [ApiClient]: lets a request through, or false when the check was cancelled.
  Future<bool> allows(RequestOptions options) async {
    final area = parentLockAreaFor(options.method, options.path);
    if (area == null) return true;
    return unlock(area);
  }

  Future<DeviceAuthResult> _check(String reason, {required bool force}) async {
    if (!force && unlocked) return DeviceAuthResult.ok;
    // Two calls at once (approve, then the list refresh) share one system sheet.
    final pending = _pending ??= () async {
      final l10n = _l10n();
      try {
        return await _auth.authenticate(DeviceAuthTexts(reason: reason, title: l10n.parentLockTitle, cancel: l10n.cancel));
      } finally {
        _pending = null;
      }
    }();
    final result = await pending;
    if (result == DeviceAuthResult.ok) _until = _clock().add(grace);
    return result;
  }

  String _reasonFor(ParentLockArea area) {
    final l10n = _l10n();
    return switch (area) {
      ParentLockArea.cherries => l10n.parentLockReasonCherries,
      ParentLockArea.screen => l10n.parentLockReasonScreen,
      ParentLockArea.childMode => l10n.parentLockReasonChildMode,
      ParentLockArea.money => l10n.parentLockReasonMoney,
      ParentLockArea.family => l10n.parentLockReasonFamily,
    };
  }
}

final deviceAuthenticatorProvider = Provider<DeviceAuthenticator>((ref) => LocalDeviceAuthenticator());

final parentLockStoreProvider = Provider<ParentLockStore>((ref) => SecureParentLockStore());

final parentLockProvider = Provider<ParentLock>((ref) => ParentLock(
      authenticator: ref.watch(deviceAuthenticatorProvider),
      store: ref.watch(parentLockStoreProvider),
      l10n: () {
        final language = ref.read(languageProvider);
        return lookupAppLocalizations(language.locale ?? resolveDeviceLocale(ref.read(deviceLocaleProvider)));
      },
    ));

/// Whether the lock is on, for the Güvenlik screen.
final parentLockEnabledProvider = FutureProvider<bool>((ref) => ref.watch(parentLockProvider).isEnabled());

/// Whether the phone has a screen lock to ask for.
final parentLockAvailableProvider = FutureProvider<bool>((ref) => ref.watch(parentLockProvider).isAvailable());
