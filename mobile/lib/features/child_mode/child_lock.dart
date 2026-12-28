import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../../core/config/app_config.dart';

/// The iPad's lock right now: closed at the limit or for the night, open until the limit, or why it won't close.
enum IosLockState { up, bedtime, open, noLimit, paused, notCounting }

/// What the child lock needs and whether it runs: Android (`ChildLock.kt`) or iPad/iPhone (Apple's Screen Time API,
/// `ios/Runner/ChildLockChannel.swift`).
class ChildLockStatus {
  const ChildLockStatus({
    this.supported = false,
    this.usageAccess = false,
    this.overlay = false,
    this.running = false,
    this.web = false,
    this.admin = false,
    this.ios = false,
    this.authorized = false,
    this.state = IosLockState.open,
    this.usedMinutes = 0,
    this.limitMinutes = 0,
    this.free = 0,
    this.blocked = 0,
    this.named = 0,
    this.namedSent = true,
  });

  final bool supported;

  /// iPad/iPhone: Screen Time access ([authorized]) and the apps a parent picked on this device replace the Android
  /// permissions; the site filter and uninstall protection come with the access.
  final bool ios;

  /// iOS: a parent approved Hally's Screen Time access (Family Sharing).
  final bool authorized;

  /// What the lock does right now, with today's minutes (limit -1: none).
  final IosLockState state;
  final int usedMinutes;
  final int limitMinutes;

  /// iOS: apps or categories picked in Apple's picker (that stay open when the time is up / are always closed).
  final int free;
  final int blocked;

  /// iOS: apps a parent named here, so they show in "Uygulamalar" on their phone.
  final int named;

  /// iOS: the server has the last saved names (false: saved here, waiting for the connection).
  final bool namedSent;
  final bool usageAccess;
  final bool overlay;
  final bool running;

  /// The site filter (a DNS-only VPN) runs.
  final bool web;

  /// The uninstall protection (device admin) is on.
  final bool admin;

  /// The two permissions the time lock and app control need (iOS: the Screen Time access; everything then counts and
  /// closes without picking).
  bool get ready => ios ? authorized : usageAccess && overlay;

  /// Everything on: the setup card goes away.
  bool get complete => ios ? ready && running : ready && web && admin;
}

/// A parent's answer to changing the app choices on the iPad; a yes counts for ten minutes.
enum AppPicksState { none, pending, approved, refused }

/// The child device's screen lock: Android (`ChildLock.kt`) and iPad/iPhone (Screen Time API). On iOS builds without
/// Apple's Family Controls approval `status` says not supported and nothing else is called.
class ChildLockController {
  ChildLockController([MethodChannel? channel]) : _channel = channel ?? const MethodChannel('hally/child_lock');

  final MethodChannel _channel;

  static bool get supported => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  static bool get isIos => !kIsWeb && Platform.isIOS;

  Future<ChildLockStatus> status() async {
    if (!supported) return const ChildLockStatus();
    final Map<String, Object?> s;
    try {
      s = await _channel.invokeMapMethod<String, Object?>('status') ?? const {};
    } on MissingPluginException {
      return const ChildLockStatus();
    }
    bool flag(String key) => s[key] == true;
    int count(String key) => (s[key] as num?)?.toInt() ?? 0;
    return ChildLockStatus(
      // Android always has the lock; iOS only in builds signed with Apple's Family Controls approval.
      supported: isIos ? flag('supported') : true,
      usageAccess: flag('usageAccess'),
      overlay: flag('overlay'),
      running: flag('running'),
      web: flag('web'),
      admin: flag('admin'),
      ios: flag('ios'),
      authorized: flag('authorized'),
      state: IosLockState.values.firstWhere((v) => v.name == s['state'], orElse: () => IosLockState.open),
      usedMinutes: count('used'),
      limitMinutes: count('limit'),
      free: count('free'),
      blocked: count('blocked'),
      named: count('named'),
      namedSent: s['namedSent'] != false,
    );
  }

  /// iOS: asks for Screen Time access; a parent approves with their Apple ID. Throws [PlatformException] with code
  /// `notChild` when the device isn't signed in with a child account in Family Sharing, `denied` when cancelled.
  Future<void> authorize() => _channel.invokeMethod<void>('authorize');

  /// iOS: opens Apple's app picker for `free` or `blocked`, or with `named` the list of apps the parent
  /// names for their phone; true when the parent saved. Throws
  /// [PlatformException] `needsApproval` unless a parent approved a moment ago (with their Apple ID here, or [askPicks]).
  Future<bool> pick(String kind, String token) async =>
      await _channel.invokeMethod<bool>('pick', {'kind': kind, 'token': token, 'baseUrl': AppConfig.apiBaseUrl}) ?? false;

  /// iOS: asks the parents' phones to let the app choices be changed (Evet / Hayır there).
  Future<AppPicksState> askPicks(String token) => _picks('askPicks', token);

  /// iOS: how that request stands.
  Future<AppPicksState> picksState(String token) => _picks('picksState', token);

  Future<AppPicksState> _picks(String method, String token) async {
    final state = await _channel.invokeMethod<String>(method, {'token': token, 'baseUrl': AppConfig.apiBaseUrl});
    return AppPicksState.values.firstWhere((s) => s.name == state?.toLowerCase(), orElse: () => AppPicksState.none);
  }

  /// Extra time from a parent's code that this device checked without internet (offline_code.dart): the lock opens at once
  /// and tells the server later. False when it can't be given now (no limit, bedtime).
  Future<bool> addCode(String code, int minutes) async => await _channel.invokeMethod<bool>('code', {'code': code, 'minutes': minutes}) ?? false;

  /// iOS: sends today's count and takes the parents' newest limit, bedtime and site rules. True when the limit or the
  /// lock changed (extra minutes, bedtime), so the child's Today has to load again.
  Future<bool> sync() async {
    if (!isIos) return false;
    try {
      final before = await status();
      await _channel.invokeMethod<void>('sync');
      final after = await status();
      return before.limitMinutes != after.limitMinutes || before.state != after.state;
    } on PlatformException {
      // Builds without the Screen Time approval.
    } on MissingPluginException {
      // Tests.
    }
    return false;
  }

  /// Today's screen time as this phone's lock counted it (seconds); null when the lock doesn't run here.
  Future<int?> usedToday() async {
    if (!supported) return null;
    try {
      return await _channel.invokeMethod<int>('used');
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  Future<void> openUsageAccess() => _channel.invokeMethod<void>('openUsageAccess');

  Future<void> openOverlay() => _channel.invokeMethod<void>('openOverlay');

  /// Starts the site filter; the first time Android asks whether Hally may set up a VPN.
  Future<void> startWeb() => _channel.invokeMethod<void>('startWeb');

  /// Opens Android's "activate device admin" page for the uninstall protection.
  Future<void> requestAdmin() => _channel.invokeMethod<void>('requestAdmin');

  Future<void> start(String token) => _channel.invokeMethod<void>('start', {'token': token, 'baseUrl': AppConfig.apiBaseUrl});

  Future<void> stop() async {
    if (!supported) return;
    try {
      await _channel.invokeMethod<void>('stop');
    } on PlatformException {
      // iOS builds without the Screen Time approval: nothing was locked.
    } on MissingPluginException {
      // Tests.
    }
  }
}

final childLockProvider = Provider<ChildLockController>((ref) => ChildLockController());

final childLockStatusProvider = FutureProvider.autoDispose<ChildLockStatus>((ref) => ref.watch(childLockProvider).status());

/// This phone's own count of today's screen time, read every few seconds while child mode is open so the ring counts
/// down live (the server's number only changes when the home page loads again).
final childDeviceUsedProvider = StateProvider<int?>((ref) => null);
