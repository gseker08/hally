import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:ui' show PlatformDispatcher;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/design/tokens.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/auth/token_storage.dart';
import '../../core/locale/app_language.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../router.dart';
import 'notification_routes.dart';
import '../home/live_timers.dart';
import '../asks/asks.dart' show ApiAsksRepository;
import '../calls/call_notifications.dart' show acceptCallAction, callToAcceptOnOpen, declineCallAction, declineCallFromNotification, onCallAcceptRequested;
import '../medications/medications_repository.dart';
import '../elder/elder_care_repository.dart' show ApiElderCareRepository;
import '../rides/rides.dart' show ApiRidesRepository;
import '../shopping/shopping_repository.dart' show ApiShoppingRepository;
import '../study/study_repository.dart' show ApiStudyRepository;
import '../planning/task_alarms.dart' show alarmCategory, dismissAlarmAction, handleAlarmAction, snoozeAlarmAction;

/// What a notification belongs to and what its buttons act on. Travels as the notification payload (JSON), so
/// the action handler also works in the background isolate, with the app closed.
class NotificationTarget {
  const NotificationTarget({required this.type, required this.familyId, required this.id});

  factory NotificationTarget.fromPayload(String payload) {
    final j = jsonDecode(payload) as Map<String, dynamic>;
    return NotificationTarget(type: j['type'] as String, familyId: j['familyId'] as String, id: j['id'] as String);
  }

  /// `screen`, `study`, `sleep` (id = child id), `studyask` ("Hâlâ okuyor mu?", id = child id),
  /// `med` (id = medication id), `ask` (id = a child's request),
  /// `ride` (id = the event with no driver tomorrow) or `help` (id = a relative's help call).
  final String type;
  final String familyId;
  final String id;

  String toPayload() => jsonEncode({'type': type, 'familyId': familyId, 'id': id});

  /// The screen a tap on the notification opens.
  String get route => switch (type) {
        'screen' => '/screen-time?child=$id',
        'study' || 'studyask' => '/study?child=$id',
        'sleep' => '/sleep?child=$id',
        'med' => '/medications',
        'ask' => '/asks',
        'call' => '/chats',
        'ride' => '/today',
        'need' => '/shopping',
        'help' => '/help?id=$id',
        'alarm' => '/task-alarm?task=$id',
        'push' when id.startsWith('/') => id,
        _ => '/notifications',
      };
}

/// Stable notification id for a target (Dart's String.hashCode is not guaranteed across runs).
int notificationIdFor(String type, String id) {
  var h = 0x811c9dc5;
  for (final c in '$type:$id'.codeUnits) {
    h = ((h ^ c) * 0x01000193) & 0x7fffffff;
  }
  return h;
}

/// Timer types that get an ongoing notification and a Durdur button.
const liveTimerTypes = ['screen', 'study', 'sleep'];

NotificationTarget timerTarget(LiveTimer t) => NotificationTarget(type: t.type, familyId: t.familyId, id: t.childId);

/// The timers this user started. The other parent's timers stay in the app and the widget, so a timer stopped on
/// another phone never leaves a stale notification here while this app is closed.
List<LiveTimer> myTimers(List<LiveTimer> timers, String userId) => [
      for (final t in timers)
        if (t.startedByUserId == userId) t
    ];

/// The phone's notification tray. [LocalDeviceNotifications] on Android, a no-op elsewhere and in tests.
abstract interface class DeviceNotifications {
  /// [onTap] gets the target of a tapped notification, also the one that started the app. [l10n] names the
  /// buttons (iPhone registers them up front).
  Future<void> init(void Function(NotificationTarget target) onTap, AppLocalizations l10n);

  /// An ongoing notification with a live clock and a Durdur button; on Android 16 also a chip in the status bar.
  /// On iPhone a Live Activity (lock screen and Dynamic Island).
  Future<void> showTimer(LiveTimer timer, AppLocalizations l10n);

  /// A medication reminder from the server (`kind=MedicationDue`, data-only on Android) with a "Verdim" button.
  Future<void> showMedicationDue(NotificationTarget target, String title, String body, AppLocalizations l10n);

  /// "Elif hâlâ okuyor mu?" from the server (`kind=StudyCheckIn`, data-only on Android) with Devam ediyor / Bitir.
  Future<void> showStudyCheckIn(NotificationTarget target, String title, String body, AppLocalizations l10n);

  /// A child's request from the server (`kind=ChildAsk`, data-only on Android) with Evet / Hayır.
  Future<void> showChildAsk(NotificationTarget target, String title, String body, AppLocalizations l10n);

  /// "Yarın götüren yok" from the server (`kind=RideMissing`, data-only on Android) with "Ben alırım".
  Future<void> showRideMissing(NotificationTarget target, String title, String body, AppLocalizations l10n);

  /// "Dede ekledi, kim alacak?" from the server (`kind=ElderNeedAdded/ElderNeedOpen`, data-only on Android) with
  /// "Ben alırım".
  Future<void> showNeed(NotificationTarget target, String title, String body, AppLocalizations l10n);

  /// "Annem yardım istiyor" (`kind=HelpCall`, data-only on Android): rings like an alarm, even on silent, until
  /// someone says "Ben ilgileniyorum" or two minutes pass.
  Future<void> showHelpCall(NotificationTarget target, String title, String body, AppLocalizations l10n);

  /// A push that arrived while the app is open (reminders, summaries…), as a normal notification with sound;
  /// tapping it opens [route]. FCM itself stays silent while the app is in the foreground.
  Future<void> showPush(String route, String title, String body, AppLocalizations l10n, {bool message = false});
  Future<void> cancel(NotificationTarget target);

  /// Targets of the notifications of [type] this app shows now.
  Future<List<NotificationTarget>> active(String type);
  Future<void> cancelAll();
}

class NoDeviceNotifications implements DeviceNotifications {
  @override
  Future<void> init(void Function(NotificationTarget target) onTap, AppLocalizations l10n) async {}
  @override
  Future<void> showTimer(LiveTimer timer, AppLocalizations l10n) async {}
  @override
  Future<void> showMedicationDue(NotificationTarget target, String title, String body, AppLocalizations l10n) async {}
  @override
  Future<void> showStudyCheckIn(NotificationTarget target, String title, String body, AppLocalizations l10n) async {}
  @override
  Future<void> showChildAsk(NotificationTarget target, String title, String body, AppLocalizations l10n) async {}
  @override
  Future<void> showRideMissing(NotificationTarget target, String title, String body, AppLocalizations l10n) async {}
  @override
  Future<void> showNeed(NotificationTarget target, String title, String body, AppLocalizations l10n) async {}
  @override
  Future<void> showHelpCall(NotificationTarget target, String title, String body, AppLocalizations l10n) async {}
  @override
  Future<void> showPush(String route, String title, String body, AppLocalizations l10n, {bool message = false}) async {}
  @override
  Future<void> cancel(NotificationTarget target) async {}
  @override
  Future<List<NotificationTarget>> active(String type) async => const [];
  @override
  Future<void> cancelAll() async {}
}

const notificationIcon = '@mipmap/ic_launcher_monochrome';
const _cherry = HallyColors.cherry;
const stopTimerAction = 'timer.stop';

/// The action id of the first version (screen time only); old notifications may still carry it.
const stopScreenTimeAction = 'screen.stop';
const giveMedicationAction = 'med.given';
const askYesAction = 'ask.yes';
const askNoAction = 'ask.no';
const takeRideAction = 'ride.take';
const takeNeedAction = 'need.take';

/// "Devam ediyor" / "Bitir" on "Hâlâ okuyor mu?"; iPhone category PushSender.StudyCategory on the server.
const continueStudyAction = 'study.continue';
const finishStudyAction = 'study.finish';
const studyCategory = 'hally.study';

/// Android channels for the server's ordinary pushes (PushSender sets them, AndroidManifest names the default).
/// High importance: they make a sound and pop up. The user can still change each one in the system settings.
const remindersChannelId = 'reminders';
const messagesChannelId = 'messages';

/// Creates the sound channels before the first push needs them. Names follow the app language.
Future<void> createPushChannels(FlutterLocalNotificationsPlugin plugin, AppLocalizations l10n) async {
  final android = plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
  if (android == null) return;
  await android.createNotificationChannel(
      AndroidNotificationChannel(remindersChannelId, l10n.pushChannelReminders, description: l10n.pushChannelRemindersBody, importance: Importance.high));
  await android.createNotificationChannel(
      AndroidNotificationChannel(messagesChannelId, l10n.pushChannelMessages, description: l10n.pushChannelMessagesBody, importance: Importance.high));
}

/// iPhone action category of "götüren yok" (PushSender.RideCategory on the server).
const rideCategory = 'hally.ride';

/// iPhone action category of a relative's need (PushSender.NeedCategory on the server).
const needCategory = 'hally.need';

/// iPhone action category of a child's request (PushSender.AskCategory on the server).
const askCategory = 'hally.ask';

/// "Ben ilgileniyorum" on a help call; iPhone category PushSender.HelpCategory on the server.
const takeHelpAction = 'help.take';
const helpCategory = 'hally.help';

/// Android: FLAG_INSISTENT, the alarm repeats until the notification goes away.
const _insistentFlag = 4;

/// iPhone action category of the medication reminder (the server's push uses it too: PushSender.cs).
const medicationCategory = 'hally.med';

/// Settings for every `initialize` call. iPhone permission is asked by push (Firebase), not here.
const notificationInitSettings = InitializationSettings(
  android: AndroidInitializationSettings(notificationIcon),
  iOS: DarwinInitializationSettings(requestAlertPermission: false, requestBadgePermission: false, requestSoundPermission: false),
);

class LocalDeviceNotifications implements DeviceNotifications {
  final _plugin = FlutterLocalNotificationsPlugin();
  Future<void>? _ready;

  @override
  Future<void> init(void Function(NotificationTarget target) onTap, AppLocalizations l10n) => _ready ??= _init(onTap, l10n);

  /// For a background isolate (a push while the app is closed): no tap handling, no permission prompt.
  Future<void> initBackground() => _ready ??= _plugin
      .initialize(
        settings: notificationInitSettings,
        onDidReceiveBackgroundNotificationResponse: hallyNotificationAction,
      )
      .then((_) {});

  Future<void> _init(void Function(NotificationTarget target) onTap, AppLocalizations l10n) async {
    void open(NotificationResponse r) {
      final payload = r.payload;
      if (payload == null) return;
      if (r.actionId == null) {
        onTap(NotificationTarget.fromPayload(payload));
      } else if (r.actionId == snoozeAlarmAction || r.actionId == dismissAlarmAction) {
        unawaited(handleAlarmAction(r.actionId!, payload, background: false));
      } else if (r.actionId == acceptCallAction) {
        // "Kabul et" on the ringing call: join straight away instead of asking again on the call screen.
        callToAcceptOnOpen = NotificationTarget.fromPayload(payload).id;
        onCallAcceptRequested?.call();
      }
    }

    await _plugin.initialize(
      settings: notificationInitSettings,
      onDidReceiveNotificationResponse: open,
      onDidReceiveBackgroundNotificationResponse: hallyNotificationAction,
    );
    final launch = await _plugin.getNotificationAppLaunchDetails();
    if (launch?.didNotificationLaunchApp == true && launch!.notificationResponse != null) open(launch.notificationResponse!);
    // Android 13+ asks once; push asks too, this covers phones without Firebase.
    await _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.requestNotificationsPermission();
    await createPushChannels(_plugin, l10n);
  }

  @override
  Future<void> showPush(String route, String title, String body, AppLocalizations l10n, {bool message = false}) async {
    await _ready;
    await _plugin.show(
      id: notificationIdFor('push', '$route|$title|$body'),
      title: title,
      body: body,
      payload: NotificationTarget(type: 'push', familyId: '', id: route).toPayload(),
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          message ? messagesChannelId : remindersChannelId,
          message ? l10n.pushChannelMessages : l10n.pushChannelReminders,
          channelDescription: message ? l10n.pushChannelMessagesBody : l10n.pushChannelRemindersBody,
          icon: notificationIcon,
          color: _cherry,
          importance: Importance.high,
          priority: Priority.high,
          category: message ? AndroidNotificationCategory.message : AndroidNotificationCategory.reminder,
        ),
      ),
    );
  }

  @override
  Future<void> showTimer(LiveTimer t, AppLocalizations l10n) async {
    await _ready;
    final now = DateTime.now();
    await _plugin.show(
      id: notificationIdFor(t.type, t.childId),
      title: t.title,
      body: t.body,
      payload: timerTarget(t).toPayload(),
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          'live_timers',
          l10n.liveTimerChannel,
          channelDescription: l10n.liveTimerChannelDescription,
          icon: notificationIcon,
          color: _cherry,
          importance: Importance.low,
          priority: Priority.low,
          playSound: false,
          enableVibration: false,
          onlyAlertOnce: true,
          ongoing: true,
          autoCancel: false,
          showWhen: true,
          when: t.countingSince.millisecondsSinceEpoch,
          usesChronometer: true,
          // Android 16+: a "live update" with the running time as a chip in the status bar.
          requestPromotedOngoing: true,
          category: AndroidNotificationCategory.stopwatch,
          visibility: NotificationVisibility.public,
          timeoutAfter: t.until == null ? null : t.until!.difference(now).inMilliseconds.clamp(1000, 1 << 31),
          actions: [AndroidNotificationAction(stopTimerAction, l10n.screenNoticeStop, cancelNotification: false)],
        ),
      ),
    );
  }

  @override
  Future<void> showMedicationDue(NotificationTarget target, String title, String body, AppLocalizations l10n) async {
    await _ready;
    await _plugin.show(
      id: notificationIdFor(target.type, target.id),
      title: title,
      body: body,
      payload: target.toPayload(),
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          'medications',
          l10n.medNoticeChannel,
          channelDescription: l10n.medNoticeChannelDescription,
          icon: notificationIcon,
          color: _cherry,
          importance: Importance.high,
          priority: Priority.high,
          category: AndroidNotificationCategory.reminder,
          // The medicine's name stays hidden on a locked phone if the user chose "hide sensitive content".
          visibility: NotificationVisibility.private,
          actions: [AndroidNotificationAction(giveMedicationAction, l10n.medNoticeGiven, cancelNotification: false)],
        ),
      ),
    );
  }

  @override
  Future<void> showStudyCheckIn(NotificationTarget target, String title, String body, AppLocalizations l10n) async {
    await _ready;
    await _plugin.show(
      id: notificationIdFor(target.type, target.id),
      title: title,
      body: body,
      payload: target.toPayload(),
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          'study_checkins',
          l10n.studyNoticeChannel,
          channelDescription: l10n.studyNoticeChannelDescription,
          icon: notificationIcon,
          color: _cherry,
          importance: Importance.high,
          priority: Priority.high,
          category: AndroidNotificationCategory.reminder,
          visibility: NotificationVisibility.public,
          actions: [
            AndroidNotificationAction(continueStudyAction, l10n.studyNoticeContinue, cancelNotification: false),
            AndroidNotificationAction(finishStudyAction, l10n.studyNoticeFinish, cancelNotification: false),
          ],
        ),
      ),
    );
  }

  @override
  Future<void> showChildAsk(NotificationTarget target, String title, String body, AppLocalizations l10n) async {
    await _ready;
    await _plugin.show(
      id: notificationIdFor(target.type, target.id),
      title: title,
      body: body,
      payload: target.toPayload(),
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          'asks',
          l10n.askNoticeChannel,
          channelDescription: l10n.askNoticeChannelDescription,
          icon: notificationIcon,
          color: _cherry,
          importance: Importance.high,
          priority: Priority.high,
          category: AndroidNotificationCategory.message,
          actions: [
            AndroidNotificationAction(askYesAction, l10n.askYes, cancelNotification: false),
            AndroidNotificationAction(askNoAction, l10n.askNo, cancelNotification: false),
          ],
        ),
      ),
    );
  }

  @override
  Future<void> showRideMissing(NotificationTarget target, String title, String body, AppLocalizations l10n) async {
    await _ready;
    await _plugin.show(
      id: notificationIdFor(target.type, target.id),
      title: title,
      body: body,
      payload: target.toPayload(),
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          'rides',
          l10n.ridesNoticeChannel,
          channelDescription: l10n.ridesNoticeChannelDescription,
          icon: notificationIcon,
          color: _cherry,
          importance: Importance.high,
          priority: Priority.high,
          category: AndroidNotificationCategory.reminder,
          actions: [AndroidNotificationAction(takeRideAction, l10n.ridesTake, cancelNotification: false)],
        ),
      ),
    );
  }

  @override
  Future<void> showNeed(NotificationTarget target, String title, String body, AppLocalizations l10n) async {
    await _ready;
    await _plugin.show(
      id: notificationIdFor(target.type, target.id),
      title: title,
      body: body,
      payload: target.toPayload(),
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          remindersChannelId,
          l10n.pushChannelReminders,
          channelDescription: l10n.pushChannelRemindersBody,
          icon: notificationIcon,
          color: _cherry,
          importance: Importance.high,
          priority: Priority.high,
          category: AndroidNotificationCategory.reminder,
          actions: [AndroidNotificationAction(takeNeedAction, l10n.shoppingTake, cancelNotification: false)],
        ),
      ),
    );
  }

  @override
  Future<void> showHelpCall(NotificationTarget target, String title, String body, AppLocalizations l10n) async {
    await _ready;
    await _plugin.show(
      id: notificationIdFor(target.type, target.id),
      title: title,
      body: body,
      payload: target.toPayload(),
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          // Alarm stream: plays at alarm volume even when the phone is on silent or vibrate.
          'help_call',
          l10n.helpChannel,
          channelDescription: l10n.helpChannelDescription,
          icon: notificationIcon,
          color: _cherry,
          importance: Importance.max,
          priority: Priority.max,
          category: AndroidNotificationCategory.alarm,
          fullScreenIntent: true,
          visibility: NotificationVisibility.public,
          audioAttributesUsage: AudioAttributesUsage.alarm,
          playSound: true,
          sound: const UriAndroidNotificationSound('content://settings/system/alarm_alert'),
          enableVibration: true,
          additionalFlags: Int32List.fromList([_insistentFlag]),
          timeoutAfter: const Duration(minutes: 2).inMilliseconds,
          actions: [
            AndroidNotificationAction(takeHelpAction, l10n.helpTake, cancelNotification: false),
            AndroidNotificationAction('help.open', l10n.helpOpen, showsUserInterface: true, cancelNotification: true),
          ],
        ),
      ),
    );
  }

  @override
  Future<void> cancel(NotificationTarget target) => _plugin.cancel(id: notificationIdFor(target.type, target.id));

  @override
  Future<List<NotificationTarget>> active(String type) async {
    final shown = await _plugin.getActiveNotifications();
    return [
      for (final n in shown)
        if (n.payload case final p? when p.startsWith('{'))
          if (NotificationTarget.fromPayload(p) case final t when t.type == type) t,
    ];
  }

  /// Signed out: nothing of the family stays in the tray or in Firebase's own copy of recent notifications.
  @override
  Future<void> cancelAll() async {
    await _plugin.cancelAll();
    await const MethodChannel('hally/secure').invokeMethod<void>('forgetPushes');
  }
}

/// iPhone: running timers as Live Activities (app.hally/live_activities, ios/Runner/LiveActivities.swift) and the
/// medication reminder with its "Verdim" button. The reminder push itself comes from the server with the
/// `hally.med` category; this draws it only while the app is open (iOS hides pushes in the foreground).
class IosDeviceNotifications implements DeviceNotifications {
  static const _activities = MethodChannel('app.hally/live_activities');
  final _plugin = FlutterLocalNotificationsPlugin();
  Future<void>? _ready;

  @override
  Future<void> init(void Function(NotificationTarget target) onTap, AppLocalizations l10n) => _ready ??= () async {
        void open(NotificationResponse r) {
          final payload = r.payload;
          if (payload != null && r.actionId == null) onTap(NotificationTarget.fromPayload(payload));
          if (r.actionId == snoozeAlarmAction || r.actionId == dismissAlarmAction) unawaited(handleAlarmAction(r.actionId!, payload, background: false));
        }

        await _plugin.initialize(
          settings: InitializationSettings(
            iOS: DarwinInitializationSettings(
              requestAlertPermission: false,
              requestBadgePermission: false,
              requestSoundPermission: false,
              notificationCategories: [
                DarwinNotificationCategory(medicationCategory, actions: [DarwinNotificationAction.plain(giveMedicationAction, l10n.medNoticeGiven)]),
                DarwinNotificationCategory(askCategory, actions: [
                  DarwinNotificationAction.plain(askYesAction, l10n.askYes),
                  DarwinNotificationAction.plain(askNoAction, l10n.askNo),
                ]),
                DarwinNotificationCategory(rideCategory, actions: [DarwinNotificationAction.plain(takeRideAction, l10n.ridesTake)]),
                DarwinNotificationCategory(needCategory, actions: [DarwinNotificationAction.plain(takeNeedAction, l10n.shoppingTake)]),
                DarwinNotificationCategory(studyCategory, actions: [
                  DarwinNotificationAction.plain(continueStudyAction, l10n.studyNoticeContinue),
                  DarwinNotificationAction.plain(finishStudyAction, l10n.studyNoticeFinish),
                ]),
                DarwinNotificationCategory(helpCategory, actions: [DarwinNotificationAction.plain(takeHelpAction, l10n.helpTake)]),
                DarwinNotificationCategory(alarmCategory, actions: [
                  DarwinNotificationAction.plain(snoozeAlarmAction, l10n.taskAlarmSnooze),
                  DarwinNotificationAction.plain(dismissAlarmAction, l10n.taskAlarmDismiss),
                ]),
              ],
            ),
          ),
          onDidReceiveNotificationResponse: open,
          onDidReceiveBackgroundNotificationResponse: hallyNotificationAction,
        );
        final launch = await _plugin.getNotificationAppLaunchDetails();
        if (launch?.didNotificationLaunchApp == true && launch!.notificationResponse != null) open(launch.notificationResponse!);
      }();

  @override
  Future<void> showTimer(LiveTimer t, AppLocalizations l10n) async {
    await _ready;
    await _activities.invokeMethod<bool>('show', {
      'key': t.key,
      ...t.toJson(),
      'stopLabel': l10n.screenNoticeStop,
    });
  }

  @override
  Future<void> showMedicationDue(NotificationTarget target, String title, String body, AppLocalizations l10n) async {
    await _ready;
    await _plugin.show(
      id: notificationIdFor(target.type, target.id),
      title: title,
      body: body,
      payload: target.toPayload(),
      notificationDetails: const NotificationDetails(iOS: DarwinNotificationDetails(categoryIdentifier: medicationCategory)),
    );
  }

  @override
  Future<void> showStudyCheckIn(NotificationTarget target, String title, String body, AppLocalizations l10n) async {
    await _ready;
    await _plugin.show(
      id: notificationIdFor(target.type, target.id),
      title: title,
      body: body,
      payload: target.toPayload(),
      notificationDetails: const NotificationDetails(iOS: DarwinNotificationDetails(categoryIdentifier: studyCategory)),
    );
  }

  @override
  Future<void> showChildAsk(NotificationTarget target, String title, String body, AppLocalizations l10n) async {
    await _ready;
    await _plugin.show(
      id: notificationIdFor(target.type, target.id),
      title: title,
      body: body,
      payload: target.toPayload(),
      notificationDetails: const NotificationDetails(iOS: DarwinNotificationDetails(categoryIdentifier: askCategory)),
    );
  }

  @override
  Future<void> showRideMissing(NotificationTarget target, String title, String body, AppLocalizations l10n) async {
    await _ready;
    await _plugin.show(
      id: notificationIdFor(target.type, target.id),
      title: title,
      body: body,
      payload: target.toPayload(),
      notificationDetails: const NotificationDetails(iOS: DarwinNotificationDetails(categoryIdentifier: rideCategory)),
    );
  }

  @override
  Future<void> showNeed(NotificationTarget target, String title, String body, AppLocalizations l10n) async {
    await _ready;
    await _plugin.show(
      id: notificationIdFor(target.type, target.id),
      title: title,
      body: body,
      payload: target.toPayload(),
      notificationDetails: const NotificationDetails(iOS: DarwinNotificationDetails(categoryIdentifier: needCategory)),
    );
  }

  @override
  Future<void> showHelpCall(NotificationTarget target, String title, String body, AppLocalizations l10n) async {
    await _ready;
    await _plugin.show(
      id: notificationIdFor(target.type, target.id),
      title: title,
      body: body,
      payload: target.toPayload(),
      notificationDetails: const NotificationDetails(
          iOS: DarwinNotificationDetails(categoryIdentifier: helpCategory, interruptionLevel: InterruptionLevel.timeSensitive, presentSound: true)),
    );
  }

  @override
  Future<void> showPush(String route, String title, String body, AppLocalizations l10n, {bool message = false}) async {
    await _ready;
    await _plugin.show(
      id: notificationIdFor('push', '$route|$title|$body'),
      title: title,
      body: body,
      payload: NotificationTarget(type: 'push', familyId: '', id: route).toPayload(),
      notificationDetails: const NotificationDetails(iOS: DarwinNotificationDetails(presentAlert: true, presentBanner: true, presentSound: true)),
    );
  }

  @override
  Future<void> cancel(NotificationTarget target) async {
    if (liveTimerTypes.contains(target.type)) {
      await _activities.invokeMethod<void>('end', {'key': '${target.type}:${target.id}'});
    } else {
      await _plugin.cancel(id: notificationIdFor(target.type, target.id));
    }
  }

  @override
  Future<List<NotificationTarget>> active(String type) async {
    if (!liveTimerTypes.contains(type)) return const [];
    final keys = await _activities.invokeListMethod<String>('keys') ?? const [];
    return [
      for (final key in keys)
        if (key.split(':') case [final t, final id] when t == type) NotificationTarget(type: t, familyId: '', id: id),
    ];
  }

  @override
  Future<void> cancelAll() async {
    await _activities.invokeMethod<void>('endAll');
    await _plugin.cancelAll();
  }
}

final deviceNotificationsProvider = Provider<DeviceNotifications>((ref) {
  if (kIsWeb || Platform.environment.containsKey('FLUTTER_TEST')) return NoDeviceNotifications();
  if (Platform.isAndroid) return LocalDeviceNotifications();
  if (Platform.isIOS) return IosDeviceNotifications();
  return NoDeviceNotifications();
});

/// Keeps the tray in step with the app: an ongoing notification for each timer (screen time, homework/reading,
/// sleep) this user started. Follows the live updates, so a stop on either phone removes it while the app runs.
final deviceNotificationsSyncProvider = Provider<void>((ref) {
  final notifications = ref.watch(deviceNotificationsProvider);
  final userId = ref.watch(meProvider.select((me) => me.value?.id));
  final familyId = ref.watch(meProvider.select((me) => me.value?.primaryFamily?.id));
  final signedOut = ref.watch(meProvider.select((me) => me.hasValue && me.value == null));
  if (userId == null || familyId == null) {
    if (signedOut) unawaited(notifications.cancelAll().catchError((Object e) => debugPrint('notifications: $e')));
    return;
  }

  final language = ref.watch(languageProvider);
  final locale = language.locale ?? resolveDeviceLocale(ref.watch(deviceLocaleProvider));
  final l10n = lookupAppLocalizations(locale);
  // On a cold start the tap arrives before the app has reached Today; the route waits for it.
  final ready = notifications.init((target) => openNotificationRoute(ref.read(routerProvider), target.route), l10n);

  // What is on screen now, by timer key, to skip identical re-posts.
  final shown = <String, String>{};
  var cleaned = false;

  Future<void> sync(List<LiveTimer> timers) async {
    await ready;
    final mine = myTimers(timers, userId);
    final wanted = {for (final t in mine) t.key: t};

    // Left from an earlier run of the app (it was closed while the timer stopped elsewhere).
    if (!cleaned) {
      cleaned = true;
      for (final type in liveTimerTypes) {
        for (final t in await notifications.active(type)) {
          if (!wanted.containsKey('${t.type}:${t.id}')) await notifications.cancel(t);
        }
      }
      // "Hâlâ okuyor mu?" for a timer that stopped meanwhile.
      for (final t in await notifications.active('studyask')) {
        if (!wanted.containsKey('study:${t.id}')) await notifications.cancel(t);
      }
    }
    for (final key in shown.keys.where((k) => !wanted.containsKey(k)).toList()) {
      shown.remove(key);
      final [type, id] = key.split(':');
      await notifications.cancel(NotificationTarget(type: type, familyId: familyId, id: id));
      if (type == 'study') await notifications.cancel(NotificationTarget(type: 'studyask', familyId: familyId, id: id));
    }
    for (final t in mine) {
      // Recomputing "since" can move it by a second; that is not a change worth re-posting.
      final key = '${t.countingSince.millisecondsSinceEpoch ~/ 10000}|${(t.until?.millisecondsSinceEpoch ?? 0) ~/ 60000}|${t.title}|${t.body}';
      if (shown[t.key] == key) continue;
      shown[t.key] = key;
      await notifications.showTimer(t, l10n);
    }
  }

  ref.listen(liveTimersProvider((familyId: familyId, language: locale.languageCode)), (_, timers) {
    if (timers != null) unawaited(sync(timers).catchError((Object e) => debugPrint('notifications: $e')));
  }, fireImmediately: true);
});

// ---------------------------------------------------------------------------------------------------------------
// Background isolate: notification buttons. Android runs this without the app's UI, also when the app is closed.

/// Tokens for the background isolate. If a refresh fails here (the app may have rotated the refresh token at the
/// same moment), the stored session is kept: only the app itself signs the user out.
class KeepSessionTokens implements TokenStorage {
  KeepSessionTokens(this._inner);

  final TokenStorage _inner;

  @override
  Future<StoredTokens?> read() => _inner.read();
  @override
  Future<void> write(StoredTokens tokens) => _inner.write(tokens);
  @override
  Future<void> clear() async {}
}

/// What a notification button did.
sealed class ActionResult {
  const ActionResult();
}

class ActionDone extends ActionResult {
  const ActionDone();
}

/// "Verdim" was not saved because the dose comes too soon: someone already gave it (or the daily limit is
/// reached). From the lock screen Hally never overrides that; the app asks first.
class ActionDoseRefused extends ActionResult {
  const ActionDoseRefused(this.warning);

  final DoseWarning warning;
}

class ActionFailed extends ActionResult {
  const ActionFailed([this.reason]);

  /// A few words on why ("401", "network"), shown in the notice so a failure on a locked phone is not a mystery.
  final String? reason;
}

/// Evet/Hayır came second: the other parent already answered the child's request.
class ActionAskTaken extends ActionResult {
  const ActionAskTaken();
}

/// Runs a notification button against the API.
Future<ActionResult> runNotificationAction(ApiClient api, String actionId, NotificationTarget target) async {
  try {
    switch (actionId) {
      case stopTimerAction || stopScreenTimeAction:
        final path = switch (target.type) {
          'screen' => 'screen-time/stop',
          'study' => 'study/stop',
          'sleep' => 'sleep/stop',
          _ => null,
        };
        if (path == null) return const ActionFailed();
        // The phone may have just woken from sleep: one more try when the connection was not ready yet.
        for (var attempt = 0;; attempt++) {
          try {
            await api.dio.post<void>('/api/v1/families/${target.familyId}/children/${target.id}/$path', data: const <String, Object?>{});
            return const ActionDone();
          } on DioException catch (e) {
            final transient = e.response == null && e.type != DioExceptionType.cancel;
            if (!transient || attempt >= 2) rethrow;
            await Future<void>.delayed(Duration(seconds: 2 * (attempt + 1)));
          }
        }
      case giveMedicationAction:
        await ApiMedicationsRepository(api).give(target.familyId, target.id);
        return const ActionDone();
      case askYesAction || askNoAction:
        await ApiAsksRepository(api).answer(target.familyId, target.id, yes: actionId == askYesAction);
        return const ActionDone();
      case takeRideAction:
        await ApiRidesRepository(api).claimOpen(target.familyId, target.id);
        return const ActionDone();
      case takeNeedAction:
        try {
          await ApiShoppingRepository(api).take(target.familyId, target.id);
        } on ApiException catch (e) {
          // Someone else took it (or bought it) first: nothing left to do here.
          if (e.status != 409) rethrow;
        }
        return const ActionDone();
      case continueStudyAction:
        try {
          await ApiStudyRepository(api).keepGoing(target.familyId, target.id);
        } on ApiException catch (e) {
          // Stopped meanwhile (the other parent, or it stopped by itself): nothing left to answer.
          if (e.code != 'study.not_running') rethrow;
        }
        return const ActionDone();
      case finishStudyAction:
        await ApiStudyRepository(api).stop(target.familyId, target.id);
        return const ActionDone();
      case takeHelpAction:
        await ApiElderCareRepository(api).handleHelp(target.familyId, target.id);
        return const ActionDone();
    }
  } on DoseWarning catch (w) {
    return ActionDoseRefused(w);
  } on ApiException catch (e) {
    if (e.code == 'ask.already_answered' || e.code == 'ask.expired') return const ActionAskTaken();
    debugPrint('notification action $actionId failed: $e');
    return ActionFailed(e.status?.toString() ?? e.code ?? 'network');
  } on DioException catch (e) {
    final api = ApiClient.toApiException(e);
    debugPrint('notification action $actionId failed: $api');
    return ActionFailed(api.status?.toString() ?? api.code ?? e.type.name);
  } catch (e) {
    debugPrint('notification action $actionId failed: $e');
    return ActionFailed(e.runtimeType.toString());
  }
  return const ActionFailed();
}

String _clock(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// The language the app shows, also from a background isolate.
Future<AppLocalizations> backgroundLocalizations() async {
  final language = await SecureLanguageStorage().read();
  return lookupAppLocalizations(language.locale ?? resolveDeviceLocale(PlatformDispatcher.instance.locale));
}

/// A push from the server that the app draws or clears itself. Used for pushes in the background (FCM's
/// background isolate) and while the app is open. Returns true when it handled the push.
Future<bool> handleNotificationPush(Map<String, dynamic> data, DeviceNotifications notifications, AppLocalizations l10n) async {
  final familyId = data['familyId'];
  final askId = data['askId'];
  if (familyId is String && askId is String) {
    final target = NotificationTarget(type: 'ask', familyId: familyId, id: askId);
    switch (data['kind']) {
      case 'ChildAsk':
        await notifications.showChildAsk(target, '${data['title'] ?? ''}', '${data['body'] ?? ''}', l10n);
        return true;
      case 'ChildAskAnswered':
        // The other parent answered first: the Evet/Hayır notification on this phone is done.
        await notifications.cancel(target);
        return false;
    }
    return false;
  }
  final helpId = data['helpId'];
  if (familyId is String && helpId is String) {
    final target = NotificationTarget(type: 'help', familyId: familyId, id: helpId);
    switch (data['kind']) {
      case 'HelpCall':
        await notifications.showHelpCall(target, '${data['title'] ?? ''}', '${data['body'] ?? ''}', l10n);
        return true;
      case 'HelpHandled':
        // Someone took it: the alarm on this phone stops, and a quiet line says who.
        await notifications.cancel(target);
        await notifications.showPush(target.route, '${data['title'] ?? ''}', '${data['body'] ?? ''}', l10n);
        return true;
    }
    return false;
  }
  final studyChildId = data['studyChildId'];
  if (familyId is String && studyChildId is String) {
    final target = NotificationTarget(type: 'studyask', familyId: familyId, id: studyChildId);
    switch (data['kind']) {
      case 'StudyCheckIn':
        await notifications.showStudyCheckIn(target, '${data['title'] ?? ''}', '${data['body'] ?? ''}', l10n);
        return true;
      case 'StudyAutoStopped':
        // Nobody answered: the question and the running timer go, a quiet line says what was saved.
        await notifications.cancel(target);
        await notifications.cancel(NotificationTarget(type: 'study', familyId: familyId, id: studyChildId));
        await notifications.showPush(target.route, '${data['title'] ?? ''}', '${data['body'] ?? ''}', l10n);
        return true;
    }
    return false;
  }
  final rideEventId = data['rideEventId'];
  if (familyId is String && rideEventId is String) {
    final target = NotificationTarget(type: 'ride', familyId: familyId, id: rideEventId);
    switch (data['kind']) {
      case 'RideMissing':
        await notifications.showRideMissing(target, '${data['title'] ?? ''}', '${data['body'] ?? ''}', l10n);
        return true;
      case 'RideClaimed':
        // Someone took it: the "Ben alırım" notification on this phone is done.
        await notifications.cancel(target);
        return false;
    }
    return false;
  }
  final shoppingItemId = data['shoppingItemId'];
  if (familyId is String && shoppingItemId is String) {
    final target = NotificationTarget(type: 'need', familyId: familyId, id: shoppingItemId);
    switch (data['kind']) {
      case 'ElderNeedAdded' || 'ElderNeedOpen':
        await notifications.showNeed(target, '${data['title'] ?? ''}', '${data['body'] ?? ''}', l10n);
        return true;
      case 'ElderNeedTaken':
        // Someone took it: the "Ben alırım" notification goes, a quiet line says who.
        await notifications.cancel(target);
        await notifications.showPush(target.route, '${data['title'] ?? ''}', '${data['body'] ?? ''}', l10n);
        return true;
    }
    return false;
  }
  final medicationId = data['medicationId'];
  if (familyId is! String || medicationId is! String) return false;
  final target = NotificationTarget(type: 'med', familyId: familyId, id: medicationId);
  switch (data['kind']) {
    case 'MedicationDue':
      await notifications.showMedicationDue(target, '${data['title'] ?? ''}', '${data['body'] ?? ''}', l10n);
      return true;
    case 'MedicationGiven':
      // The other parent gave it: the reminder on this phone is done.
      await notifications.cancel(target);
      return false;
  }
  return false;
}

@pragma('vm:entry-point')
Future<void> hallyNotificationAction(NotificationResponse response) async {
  final actionId = response.actionId;
  final payload = response.payload;
  if (actionId == null || payload == null) return;
  // A task alarm's Ertele / Kapat: on this phone only, no server.
  if (await handleAlarmAction(actionId, payload)) return;
  final target = NotificationTarget.fromPayload(payload);
  if (target.type == 'call') {
    if (actionId == declineCallAction) await declineCallFromNotification(target);
    return;
  }
  final result = await runNotificationAction(ApiClient(KeepSessionTokens(SecureTokenStorage())), actionId, target);

  final plugin = FlutterLocalNotificationsPlugin();
  await plugin.initialize(settings: notificationInitSettings);
  if (result is ActionDone || result is ActionDoseRefused || result is ActionAskTaken) {
    // Done, or someone already gave the dose / answered the request: the notification is over either way.
    await plugin.cancel(id: notificationIdFor(target.type, target.id));
    if (target.type == 'studyask' && actionId == finishStudyAction) {
      await plugin.cancel(id: notificationIdFor('study', target.id));
    }
  }
  final notice = actionNotice(result, await backgroundLocalizations());
  if (notice == null) return;
  await plugin.show(
    id: notificationIdFor('failed', target.id),
    title: notice.title,
    body: notice.body,
    payload: target.toPayload(),
    notificationDetails: NotificationDetails(
      // High: this one must be seen on a locked phone ("Durdur" did not go through); "actions" was created quiet.
      android: AndroidNotificationDetails('actions_v2', notice.channel,
          icon: notificationIcon, color: _cherry, importance: Importance.high, priority: Priority.high),
      iOS: const DarwinNotificationDetails(),
    ),
  );
}

/// What to tell the user after a notification button, or null when it simply worked.
({String title, String body, String channel})? actionNotice(ActionResult result, AppLocalizations l10n) {
  switch (result) {
    case ActionDone():
      return null;
    case ActionDoseRefused(:final warning):
      // Someone already gave it, so the reminder is done; say who and when instead.
      final last = warning.lastDose;
      return (
        title: l10n.medNoticeRefusedTitle,
        body: warning.isDailyLimit ? l10n.medNoticeRefusedDailyLimit : l10n.medNoticeRefusedBody(_clock(last.givenAt), last.givenByName ?? ''),
        channel: l10n.noticeActionChannel,
      );
    case ActionAskTaken():
      return (title: l10n.askNoticeTakenTitle, body: l10n.askNoticeTakenBody, channel: l10n.noticeActionChannel);
    case ActionFailed(:final reason):
      // Leave the original in place and say why nothing happened.
      final why = reason == null ? '' : ' ($reason)';
      return (title: l10n.noticeActionFailedTitle, body: '${l10n.noticeActionFailedBody}$why', channel: l10n.noticeActionChannel);
  }
}
