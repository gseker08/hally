import 'dart:async';
import 'dart:io' show Platform;

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/locale/app_language.dart';
import '../../router.dart';
import '../asks/asks.dart' show familyAsksProvider;
import '../calls/call_controller.dart' show callControllerProvider;
import '../calls/call_notifications.dart' show handleCallPush;
import '../calls/callkit.dart';
import '../messages/messages_repository.dart';
import '../../l10n/gen/app_localizations.dart';
import 'device_notifications.dart';
import 'notifications_repository.dart';

/// A push as the app sees it: the title and body FCM shows, and the `data` map the server attaches.
class PushEvent {
  const PushEvent({this.title, this.body, this.data = const {}});

  final String? title;
  final String? body;
  final Map<String, dynamic> data;
}

/// Where tapping a push should take the user. Pure so it can be unit tested.
///
/// The server sends `kind=Message` + `chatKey` for chat messages, and `targetKind` (Task/Event) for reminders and
/// the evening summary, `kind=ScreenTimeGoal` when a child's daily screen time goal is reached, `MedicationGiven`/`MedicationDue`/`MedicationMissed`/`MedicationRefill` for medications, `MeasurementAlert` for a reading outside the family's range, `ShoppingHeadingOut` for the shopping list, `StudyGoal` for homework/reading, `DutyDone` for the school run, `HandoffReport`/`HandoffThanks` for caregiver reports, `FamilyGoalReached` for the weekly family goal, `ChildAsk`/`ChildAskAnswered` for a child's requests, `MorningBriefing` for the spoken morning summary, `ExamStudy`/`ExamResult` for exams, `SchoolBag` for the evening "Yarın çantaya", `WeeklyReport` for the weekly family report, `CaregiverLeft` when a caregiver's access ended, `SpecialDay` for birthdays and anniversaries, `RideMissing`/`RideClaimed` for who drives to a child's event, `PrepListsEvening`/`PrepListDone` for packing lists, `ChildAppInstalled` for a new app on a child's device, `ChildProtectionOff` when a child's site filter or uninstall protection was turned off, `VaultExpiring` for a vault document that expires, `HelpCall`/`HelpHandled` for a relative's help call, `CheckInMissed` for a missed daily check-in, `VisitTurn`/`VisitOverdue` for the visit rota, `ChangeProposed`/`ChangeDecided` for a caregiver's suggestions (Today shows them). Anything else opens the inbox.
String pushRoute(Map<String, dynamic> data) {
  final chatKey = data['chatKey'];
  if (data['kind'] == 'CallMissed') {
    if (data['callKind'] == 'Family') return '/chats/family';
    final caller = data['callerIdentity'];
    if (caller is String && caller.startsWith('u:') && caller.length == 34) {
      final h = caller.substring(2);
      return '/chats/${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
    }
    // A missed call from a child's phone opens the chat with that child.
    if (caller is String && caller.startsWith('c:') && caller.length == 34) {
      final h = caller.substring(2);
      return '/chats/child:${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
    }
    return '/chats';
  }
  // The incoming call screen opens by itself (the app asks for ringing calls when it comes to the front).
  if (data['kind'] == 'CallIncoming' || data['kind'] == 'CallEnded') return '/chats';
  if (data['kind'] == 'Message' && chatKey is String && chatKey.isNotEmpty) return '/chats/$chatKey';
  if (data['kind'] == 'ScreenTimeGoal') return '/screen-time';
  if (data['kind'] == 'ChildAppInstalled' && data['targetId'] is String) return '/child/${data['targetId']}/apps';
  if (data['kind'] == 'ChildProtectionOff' && data['targetId'] is String) return '/child/${data['targetId']}/apps?tab=web';
  if (data['kind'] == 'ShoppingHeadingOut') return '/shopping';
  if (data['kind'] == 'StudyGoal') return '/study';
  if (data['kind'] == 'StudyCheckIn' || data['kind'] == 'StudyAutoStopped') {
    final child = data['studyChildId'];
    return child is String ? '/study?child=$child' : '/study';
  }
  final examId = data['targetId'];
  if (data['kind'] == 'ExamStudy') return '/exams';
  if (data['kind'] == 'SchoolBag') return examId is String ? '/timetable?child=$examId' : '/timetable';
  if (data['kind'] == 'ExamResult' && examId is String) return '/exams/$examId/result';
  if (data['kind'] == 'DutyDone') return '/school-run';
  if (data['kind'] == 'FamilyGoalReached') return '/family-goal';
  if (data['kind'] == 'ChildAsk' || data['kind'] == 'ChildAskAnswered') return '/asks';
  if (data['kind'] == 'MorningBriefing') return '/assistant?briefing=1';
  // The weekly notification opens the celebration (confetti once per week); Plus families
  // reach the detailed report from there.
  if (data['kind'] == 'WeeklyReport') return '/weekly-card?celebrate=1&offset=${weeklyOffsetFor(DateTime.now())}';
  if (data['kind'] == 'CaregiverLeft') return '/family';
  if (data['kind'] == 'SpecialDay') return '/special-days';
  if (data['kind'] == 'RideMissing' || data['kind'] == 'RideClaimed') return '/today';
  if ((data['kind'] == 'HelpCall' || data['kind'] == 'HelpHandled') && data['helpId'] is String) return '/help?id=${data['helpId']}';
  if (data['kind'] == 'CheckInMissed') return '/today';
  if (data['kind'] == 'ChangeProposed' || data['kind'] == 'ChangeDecided') return '/today';
  if (data['kind'] == 'PrepListsEvening' || data['kind'] == 'PrepListDone') return '/prep/tomorrow';
  if (data['kind'] == 'VaultExpiring') return data['targetId'] is String ? '/vault/${data['targetId']}' : '/vault';
  final familyId = data['familyId'];
  final childId = data['targetId'];
  if (data['kind'] == 'AllowanceRequest' && childId is String && familyId is String) return '/allowance/$childId?familyId=$familyId';
  if (data['kind'] == 'HandoffReport' || data['kind'] == 'HandoffThanks') return '/handoffs';
  if (const {'MedicationGiven', 'MedicationDue', 'MedicationMissed', 'MedicationRefill'}.contains(data['kind'])) return '/medications';
  if (data['kind'] == 'VisitTurn' || data['kind'] == 'VisitOverdue') return data['targetId'] is String ? '/visits?person=${data['targetId']}' : '/visits';
  if (data['kind'] == 'MeasurementAlert') return data['targetId'] is String ? '/measurements?person=${data['targetId']}' : '/measurements';
  return switch (data['targetKind']) {
    'Task' => '/tasks',
    'Event' => '/calendar',
    _ => '/notifications',
  };
}

/// The device side of push. [FirebasePushMessaging] in the app, a fake in tests.
abstract interface class PushMessaging {
  /// False when push is not available (no google-services.json, unsupported platform). Everything else is then a no-op.
  Future<bool> init();

  /// Asks the user (Android 13+, iOS). Returns false if they said no.
  Future<bool> requestPermission();
  Future<String?> token();
  Stream<String> get tokenRefresh;

  /// Pushes that arrive while the app is open. Android and iOS do not show those by themselves.
  Stream<PushEvent> get foreground;

  /// Taps on a push while the app was in the background.
  Stream<PushEvent> get opened;

  /// The push whose tap started the app, if any.
  Future<PushEvent?> initialOpened();
  Future<void> deleteToken();
}

/// Firebase Cloud Messaging. Firebase reads its settings from `android/app/google-services.json`
/// (and `ios/Runner/GoogleService-Info.plist`); without them [init] returns false and the app runs without push.
class FirebasePushMessaging implements PushMessaging {
  // Data-only pushes (the medication reminder on Android) carry their texts in `data`.
  static PushEvent _event(RemoteMessage m) => PushEvent(
        title: m.notification?.title ?? m.data['title'] as String?,
        body: m.notification?.body ?? m.data['body'] as String?,
        data: m.data,
      );

  FirebaseMessaging get _fm => FirebaseMessaging.instance;

  @override
  Future<bool> init() async {
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) return false;
    try {
      if (Firebase.apps.isEmpty) await Firebase.initializeApp();
      if (Platform.isAndroid) FirebaseMessaging.onBackgroundMessage(hallyBackgroundPush);
      return true;
    } catch (e) {
      debugPrint('push: Firebase is not configured ($e)');
      return false;
    }
  }

  @override
  Future<bool> requestPermission() async {
    final settings = await _fm.requestPermission();
    return settings.authorizationStatus == AuthorizationStatus.authorized || settings.authorizationStatus == AuthorizationStatus.provisional;
  }

  // The server sends with FCM HTTP v1 `message.token`, which takes this registration token. The newer register()/
  // onRegistered API hands out an installation id for direct send instead; switch both sides together later.
  @override
  Future<String?> token() async {
    // On iPhone FCM needs the APNs token first; it arrives shortly after the permission prompt.
    if (Platform.isIOS) {
      for (var i = 0; i < 10 && await _fm.getAPNSToken() == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
      if (await _fm.getAPNSToken() == null) return null;
    }
    // ignore: deprecated_member_use
    return _fm.getToken();
  }

  @override
  // ignore: deprecated_member_use
  Stream<String> get tokenRefresh => _fm.onTokenRefresh;

  @override
  Stream<PushEvent> get foreground => FirebaseMessaging.onMessage.map(_event);

  @override
  Stream<PushEvent> get opened => FirebaseMessaging.onMessageOpenedApp.map(_event);

  @override
  Future<PushEvent?> initialOpened() async {
    final m = await _fm.getInitialMessage();
    return m == null ? null : _event(m);
  }

  @override
  // ignore: deprecated_member_use
  Future<void> deleteToken() => _fm.deleteToken();
}

/// Pushes while the app is in the background or closed (Android, own isolate). The system already shows normal
/// pushes; this draws the data-only medication reminder with its "Verdim" button, and clears it when the other
/// parent gave the dose.
@pragma('vm:entry-point')
Future<void> hallyBackgroundPush(RemoteMessage message) async {
  final notifications = LocalDeviceNotifications();
  await notifications.initBackground();
  final l10n = await backgroundLocalizations();
  if (await handleCallPush(message.data, l10n)) return;
  await handleNotificationPush(message.data, notifications, l10n);
}

/// Push is off: before Firebase is set up, on desktop, and in widget tests.
class NoPushMessaging implements PushMessaging {
  @override
  Future<bool> init() async => false;
  @override
  Future<bool> requestPermission() async => false;
  @override
  Future<String?> token() async => null;
  @override
  Stream<String> get tokenRefresh => const Stream.empty();
  @override
  Stream<PushEvent> get foreground => const Stream.empty();
  @override
  Stream<PushEvent> get opened => const Stream.empty();
  @override
  Future<PushEvent?> initialOpened() async => null;
  @override
  Future<void> deleteToken() async {}
}

final pushMessagingProvider = Provider<PushMessaging>((ref) {
  // `flutter test` sets FLUTTER_TEST; plugins have no native side there.
  if (!kIsWeb && Platform.environment.containsKey('FLUTTER_TEST')) return NoPushMessaging();
  return FirebasePushMessaging();
});

/// Shows foreground pushes as a snack bar. Set on MaterialApp.
final hallyMessengerKey = GlobalKey<ScaffoldMessengerState>();

/// Connects the device to the signed-in user: registers the FCM token with the API, follows token refreshes,
/// opens the right screen when a push is tapped, and shows pushes that arrive while the app is open.
class PushController {
  PushController(this._messaging, this._api, this._open, {this.onForeground});

  final PushMessaging _messaging;
  final ApiClient _api;
  final void Function(String route) _open;
  final void Function(PushEvent event)? onForeground;
  final _subscriptions = <StreamSubscription<Object?>>[];
  String? _token;
  bool _disposed = false;

  /// The token the API knows for this device, once registered.
  String? get registeredToken => _token;

  Future<void> start() async {
    if (!await _messaging.init() || _disposed) return;
    _subscriptions
      ..add(_messaging.opened.listen((e) => _open(pushRoute(e.data))))
      ..add(_messaging.foreground.listen((e) => onForeground?.call(e)))
      ..add(_messaging.tokenRefresh.listen(_register));

    final initial = await _messaging.initialOpened();
    if (initial != null && !_disposed) _open(pushRoute(initial.data));

    if (!await _messaging.requestPermission() || _disposed) return;
    final token = await _messaging.token();
    if (token != null) await _register(token);
    // iPhone: a new VoIP token (calls ring on the call screen when the app is closed) goes with the same device.
    if (IosCallKit.supported) {
      _subscriptions.add(IosCallKit.tokenChanges.listen((_) {
        final current = _token;
        if (current != null) unawaited(_register(current));
      }));
    }
  }

  Future<void> _register(String token) async {
    if (_disposed) return;
    try {
      final voip = await IosCallKit.waitForToken();
      await _api.dio.put<void>('/api/v1/me/devices', data: {
        'platform': _platform,
        'token': token,
        if (voip != null) 'voipToken': voip,
      });
      _token = token;
    } catch (e) {
      // The next app start registers again.
      debugPrint('push: device registration failed (${ApiClient.toApiException(e).status})');
    }
  }

  /// Call before signing out, while the session is still valid, so this device stops getting that user's pushes.
  Future<void> unregister() async {
    final token = _token;
    if (token == null) return;
    _token = null;
    try {
      await _api.dio.delete<void>('/api/v1/me/devices', queryParameters: {'token': token}).timeout(const Duration(seconds: 5));
    } catch (_) {
      // Best effort: a token the server still has is cleaned up when FCM reports it unregistered.
    }
  }

  static String get _platform => !kIsWeb && Platform.isIOS ? 'ios' : 'android';

  void dispose() {
    _disposed = true;
    for (final s in _subscriptions) {
      s.cancel();
    }
  }
}

/// One controller per signed-in user. HallyApp watches it so it starts with the app.
final pushControllerProvider = Provider<PushController?>((ref) {
  final userId = ref.watch(meProvider.select((me) => me.valueOrNull?.id));
  if (userId == null) return null;

  void open(String route) {
    final router = ref.read(routerProvider);
    // Calendar is a tab; the others open on top of the current screen.
    route == '/calendar' ? router.go(route) : router.push(route);
  }

  final controller = PushController(
    ref.watch(pushMessagingProvider),
    ref.watch(apiClientProvider),
    open,
    onForeground: (e) {
      final familyId = ref.read(meProvider).valueOrNull?.primaryFamily?.id;
      final kind = e.data['kind'];
      if (kind is String && kind.startsWith('Call')) {
        // The open app rings on its own screen; the live channel usually got there first.
        final calls = ref.read(callControllerProvider.notifier);
        final callId = e.data['callId'];
        if (kind == 'CallIncoming') unawaited(calls.poll());
        if (kind != 'CallIncoming' && callId is String) unawaited(calls.refresh(callId));
        if (kind != 'CallMissed') return;
      }
      if (kind == 'ChildAsk' || kind == 'ChildAskAnswered') {
        // A new request rings with Evet / Hayır even while the app is open (the parent may be on another screen);
        // "answered" clears the tray copy the other parent already answered. Today shows it live too.
        final language = ref.read(languageProvider);
        final l10n = lookupAppLocalizations(language.locale ?? resolveDeviceLocale(ref.read(deviceLocaleProvider)));
        unawaited(handleNotificationPush(e.data, ref.read(deviceNotificationsProvider), l10n).catchError((Object _) => false));
        if (familyId != null) ref.invalidate(familyAsksProvider(familyId));
        ref.invalidate(inboxProvider);
        return;
      }
      if (kind == 'MedicationDue' || kind == 'MedicationGiven') {
        final language = ref.read(languageProvider);
        final l10n = lookupAppLocalizations(language.locale ?? resolveDeviceLocale(ref.read(deviceLocaleProvider)));
        unawaited(handleNotificationPush(e.data, ref.read(deviceNotificationsProvider), l10n).catchError((Object _) => false));
        // The reminder goes to the tray with its "Verdim" button instead of a snack bar.
        if (kind == 'MedicationDue' && ref.read(deviceNotificationsProvider) is! NoDeviceNotifications) {
          ref.invalidate(inboxProvider);
          return;
        }
      }
      if (kind == 'StudyCheckIn' || kind == 'StudyAutoStopped') {
        // "Hâlâ okuyor mu?" goes to the tray with Devam ediyor / Bitir; "durdu" clears it and the timer.
        final device = ref.read(deviceNotificationsProvider);
        ref.invalidate(inboxProvider);
        if (device is! NoDeviceNotifications) {
          final language = ref.read(languageProvider);
          final l10n = lookupAppLocalizations(language.locale ?? resolveDeviceLocale(ref.read(deviceLocaleProvider)));
          unawaited(handleNotificationPush(e.data, device, l10n).catchError((Object _) => false));
          return;
        }
      }
      if (kind == 'Message') {
        // Chats update live; just refresh the unread badge.
        if (familyId != null) ref.invalidate(chatListProvider(familyId));
        return;
      }
      ref.invalidate(inboxProvider);
      // A real notification with sound and a pop-up (FCM stays silent while the app is open); the snack bar is
      // only for builds without device notifications.
      final device = ref.read(deviceNotificationsProvider);
      final title = e.title ?? '';
      if (device is! NoDeviceNotifications && (title.isNotEmpty || (e.body ?? '').isNotEmpty)) {
        final language = ref.read(languageProvider);
        final l10n = lookupAppLocalizations(language.locale ?? resolveDeviceLocale(ref.read(deviceLocaleProvider)));
        unawaited(device.showPush(pushRoute(e.data), title, e.body ?? '', l10n).catchError((Object err) => debugPrint('push: $err')));
        return;
      }
      final text = [e.title, e.body].whereType<String>().where((s) => s.isNotEmpty).join('\n');
      final messenger = hallyMessengerKey.currentState;
      if (text.isEmpty || messenger == null) return;
      messenger.showSnackBar(SnackBar(
        content: Text(text),
        action: SnackBarAction(label: AppLocalizations.of(messenger.context).pushOpen, onPressed: () => open(pushRoute(e.data))),
      ));
    },
  );
  unawaited(controller.start());
  ref.onDispose(controller.dispose);
  return controller;
});

/// The week the Sunday notification is about: this week, or last week when it is read on Monday morning.
int weeklyOffsetFor(DateTime now) => now.weekday == DateTime.monday && now.hour < 12 ? -1 : 0;
