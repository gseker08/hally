import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../core/design/tokens.dart';
import '../../l10n/gen/app_localizations.dart';
import 'planning_repository.dart';
import '../notifications/device_notifications.dart'
    show NotificationTarget, backgroundLocalizations, notificationIcon, notificationIdFor, notificationInitSettings;

/// "Alarm çalsın" on a task with a time: at the task's minute this phone rings like an alarm clock, not like a
/// notification. Kept on the phone (flutter_local_notifications' scheduled notification), so it rings without the
/// internet and only on the phone that set it.
///
/// Android: an exact alarm (AlarmManager.setAlarmClock, the clock icon in the status bar) on the alarm sound stream,
/// so it rings at alarm volume on silent too, repeats until it is answered, and on a locked phone opens the
/// full-screen alarm page (/task-alarm) with Kapat / Ertele. iPhone: a time-sensitive notification with the alarm
/// sound once and Kapat / Ertele buttons; a sound that goes through silent mode would need Apple's critical alerts
/// entitlement (or AlarmKit, iOS 26+), which Hally does not have yet.
abstract interface class TaskAlarms {
  /// Whether this phone can ring at the exact minute. Android 12+ asks the user ("Alarmlar ve hatırlatıcılar"); false
  /// means the alarm may come a few minutes late.
  Future<bool> canRingOnTime();

  /// Opens the system page where the user allows exact alarms. Returns whether it is allowed afterwards.
  Future<bool> askToRingOnTime();

  /// Sets (or moves) the alarm of a task. Returns false when [at] has already passed.
  Future<bool> set({required String familyId, required String taskId, required String title, required DateTime at, required AppLocalizations l10n});

  Future<void> cancel(String taskId);

  /// Task ids that have an alarm on this phone, with the minute it rings.
  Future<Map<String, DateTime>> pending();
}

class NoTaskAlarms implements TaskAlarms {
  @override
  Future<bool> canRingOnTime() async => true;
  @override
  Future<bool> askToRingOnTime() async => true;
  @override
  Future<bool> set({required String familyId, required String taskId, required String title, required DateTime at, required AppLocalizations l10n}) async =>
      at.isAfter(DateTime.now());
  @override
  Future<void> cancel(String taskId) async {}
  @override
  Future<Map<String, DateTime>> pending() async => const {};
}

const taskAlarmType = 'alarm';
const dismissAlarmAction = 'alarm.dismiss';
const snoozeAlarmAction = 'alarm.snooze';

/// iPhone action category of a task alarm.
const alarmCategory = 'hally.alarm';

/// How long "Ertele" waits.
const alarmSnooze = Duration(minutes: 10);

/// The alarm stops ringing on its own after this long, like a clock alarm left alone.
const alarmRingsFor = Duration(minutes: 10);

/// Android: FLAG_INSISTENT, the sound repeats until the notification goes away.
const _insistentFlag = 4;

/// The alarm's payload: a [NotificationTarget] (type `alarm`, id = task id) plus the title and the minute, so
/// "Ertele" can set it again without the server (the background isolate has no task list).
String alarmPayload(String familyId, String taskId, String title, DateTime at) =>
    jsonEncode({'type': taskAlarmType, 'familyId': familyId, 'id': taskId, 'title': title, 'at': at.toUtc().toIso8601String()});

({String familyId, String taskId, String title, DateTime at})? parseAlarmPayload(String? payload) {
  if (payload == null || !payload.startsWith('{')) return null;
  final j = jsonDecode(payload) as Map<String, dynamic>;
  if (j['type'] != taskAlarmType) return null;
  final at = DateTime.tryParse(j['at'] as String? ?? '');
  return (familyId: j['familyId'] as String, taskId: j['id'] as String, title: j['title'] as String? ?? '', at: (at ?? DateTime.now()).toLocal());
}

int alarmNotificationId(String taskId) => notificationIdFor(taskAlarmType, taskId);

class LocalTaskAlarms implements TaskAlarms {
  /// [background]: in a background isolate (a notification button with the app closed) the plugin is set up here;
  /// in the app it already is (device_notifications.dart), and setting it up again would drop its tap callbacks.
  LocalTaskAlarms({this.background = false});

  final bool background;
  final _plugin = FlutterLocalNotificationsPlugin();
  Future<void>? _ready;

  Future<void> _init() => _ready ??= background ? _plugin.initialize(settings: notificationInitSettings).then((_) {}) : Future.value();

  AndroidFlutterLocalNotificationsPlugin? get _android => _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

  @override
  Future<bool> canRingOnTime() async {
    await _init();
    return await _android?.canScheduleExactNotifications() ?? true;
  }

  @override
  Future<bool> askToRingOnTime() async {
    await _init();
    final android = _android;
    if (android == null) return true;
    if (await android.canScheduleExactNotifications() ?? true) return true;
    await android.requestExactAlarmsPermission();
    return await android.canScheduleExactNotifications() ?? false;
  }

  @override
  Future<bool> set({required String familyId, required String taskId, required String title, required DateTime at, required AppLocalizations l10n}) async {
    if (!at.isAfter(DateTime.now())) return false;
    await _init();
    // The minute itself, in UTC (no time zone database needed): a one-off alarm does not care about the zone's name.
    final when = tz.TZDateTime.from(at.toUtc(), tz.UTC);
    final onTime = await _android?.canScheduleExactNotifications() ?? true;
    await _plugin.zonedSchedule(
      id: alarmNotificationId(taskId),
      title: title,
      body: l10n.taskAlarmBody,
      scheduledDate: when,
      payload: alarmPayload(familyId, taskId, title, at),
      notificationDetails: alarmDetails(l10n),
      // alarmClock = AlarmManager.setAlarmClock: exact even in Doze, shown as the next alarm in the status bar.
      androidScheduleMode: onTime ? AndroidScheduleMode.alarmClock : AndroidScheduleMode.inexactAllowWhileIdle,
    );
    return true;
  }

  @override
  Future<void> cancel(String taskId) async {
    await _init();
    await _plugin.cancel(id: alarmNotificationId(taskId));
  }

  @override
  Future<Map<String, DateTime>> pending() async {
    await _init();
    return {
      for (final p in await _plugin.pendingNotificationRequests())
        if (parseAlarmPayload(p.payload) case final a?) a.taskId: a.at,
    };
  }
}

/// How a task alarm rings. Shared with "Ertele" in the background isolate.
NotificationDetails alarmDetails(AppLocalizations l10n) => NotificationDetails(
      android: AndroidNotificationDetails(
        // Alarm stream: plays at alarm volume even when the phone is on silent or vibrate.
        'task_alarm',
        l10n.taskAlarmChannel,
        channelDescription: l10n.taskAlarmChannelDescription,
        icon: notificationIcon,
        color: HallyColors.cherry,
        importance: Importance.max,
        priority: Priority.max,
        category: AndroidNotificationCategory.alarm,
        // A locked phone opens the alarm page (MainActivity shows it over the lock screen).
        fullScreenIntent: true,
        visibility: NotificationVisibility.public,
        audioAttributesUsage: AudioAttributesUsage.alarm,
        playSound: true,
        sound: const UriAndroidNotificationSound('content://settings/system/alarm_alert'),
        enableVibration: true,
        vibrationPattern: Int64List.fromList([0, 800, 600, 800]),
        additionalFlags: Int32List.fromList([_insistentFlag]),
        ongoing: true,
        autoCancel: false,
        timeoutAfter: alarmRingsFor.inMilliseconds,
        actions: [
          AndroidNotificationAction(snoozeAlarmAction, l10n.taskAlarmSnooze, cancelNotification: true),
          AndroidNotificationAction(dismissAlarmAction, l10n.taskAlarmDismiss, cancelNotification: true),
        ],
      ),
      iOS: const DarwinNotificationDetails(
        categoryIdentifier: alarmCategory,
        // Comes through Focus and stays on the lock screen; the sound is the normal one (no critical alerts).
        interruptionLevel: InterruptionLevel.timeSensitive,
        presentSound: true,
      ),
    );

/// "Ertele" / "Kapat" on the alarm, also with the app closed ([background] isolate). True when it was an alarm.
Future<bool> handleAlarmAction(String actionId, String? payload, {bool background = true, DateTime? now}) async {
  final alarm = parseAlarmPayload(payload);
  if (alarm == null) return false;
  final alarms = LocalTaskAlarms(background: background);
  await alarms.cancel(alarm.taskId);
  if (actionId == snoozeAlarmAction) {
    await snoozeAlarm(alarms, alarm.familyId, alarm.taskId, alarm.title, await backgroundLocalizations(), now: now);
  }
  return true;
}

/// Rings again [alarmSnooze] from now.
Future<void> snoozeAlarm(TaskAlarms alarms, String familyId, String taskId, String title, AppLocalizations l10n, {DateTime? now}) =>
    alarms.set(familyId: familyId, taskId: taskId, title: title, at: (now ?? DateTime.now()).add(alarmSnooze), l10n: l10n);

final taskAlarmsProvider = Provider<TaskAlarms>((ref) {
  if (kIsWeb || Platform.environment.containsKey('FLUTTER_TEST')) return NoTaskAlarms();
  if (Platform.isAndroid || Platform.isIOS) return LocalTaskAlarms();
  return NoTaskAlarms();
});

/// Keeps this phone's alarms in step with the open tasks: a task done, removed or made all-day (here or on another
/// phone) loses its alarm; a task moved to a new time takes its alarm along. A snoozed alarm (ringing within
/// [alarmSnooze]) is left alone.
Future<void> syncTaskAlarms(TaskAlarms alarms, List<TaskItem> openTasks, {required String familyId, required AppLocalizations l10n, DateTime? now}) async {
  final pending = await alarms.pending();
  if (pending.isEmpty) return;
  final byId = {for (final t in openTasks) t.id: t};
  final clock = now ?? DateTime.now();
  for (final MapEntry(key: id, value: at) in pending.entries) {
    final task = byId[id];
    final due = task?.dueAt;
    if (task == null || due == null || task.allDay) {
      await alarms.cancel(id);
    } else if (due.isAfter(clock) && !due.isAtSameMomentAs(at) && at.difference(clock) > alarmSnooze) {
      await alarms.set(familyId: familyId, taskId: id, title: task.title, at: due, l10n: l10n);
    }
  }
}

/// The planning repository with this phone's task alarms attached: done, removed or re-timed tasks take their alarm
/// along, wherever in the app that happens (task list, task card, Today, assistant).
class AlarmAwarePlanningRepository implements PlanningRepository {
  AlarmAwarePlanningRepository(this._inner, this._alarms, this._l10n);

  final PlanningRepository _inner;
  final TaskAlarms _alarms;
  final AppLocalizations Function() _l10n;

  Future<void> _quietly(Future<void> Function() fn) async {
    try {
      await fn();
    } catch (e) {
      debugPrint('task alarms: $e');
    }
  }

  @override
  Future<void> completeTask(String familyId, String taskId) async {
    await _inner.completeTask(familyId, taskId);
    await _quietly(() => _alarms.cancel(taskId));
  }

  @override
  Future<void> cancelTask(String familyId, String taskId) async {
    await _inner.cancelTask(familyId, taskId);
    await _quietly(() => _alarms.cancel(taskId));
  }

  @override
  Future<TaskItem> updateTask(String familyId, String taskId,
      {required String title, String? notes, DateTime? dueAt, required bool allDay, String? assigneeUserId, List<String> childIds = const []}) async {
    final saved =
        await _inner.updateTask(familyId, taskId, title: title, notes: notes, dueAt: dueAt, allDay: allDay, assigneeUserId: assigneeUserId, childIds: childIds);
    await _quietly(() async {
      final at = (await _alarms.pending())[taskId];
      if (at == null) return;
      final due = saved.dueAt;
      if (due == null || saved.allDay || !due.isAfter(DateTime.now())) {
        await _alarms.cancel(taskId);
      } else {
        await _alarms.set(familyId: familyId, taskId: taskId, title: saved.title, at: due, l10n: _l10n());
      }
    });
    return saved;
  }

  @override
  Future<TodayData> today(String familyId) => _inner.today(familyId);
  @override
  Future<void> reopenTask(String familyId, String taskId) => _inner.reopenTask(familyId, taskId);
  @override
  Future<List<TaskItem>> tasks(String familyId, {required String state}) async {
    final list = await _inner.tasks(familyId, state: state);
    if (state == 'Open') await _quietly(() => syncTaskAlarms(_alarms, list, familyId: familyId, l10n: _l10n()));
    return list;
  }

  @override
  Future<TaskItem> createTask(String familyId,
          {required String title, DateTime? dueDate, bool allDay = true, List<String> childIds = const [], String? assigneeUserId}) =>
      _inner.createTask(familyId, title: title, dueDate: dueDate, allDay: allDay, childIds: childIds, assigneeUserId: assigneeUserId);
  @override
  Future<List<EventItem>> events(String familyId, DateTime from, DateTime to) => _inner.events(familyId, from, to);
  @override
  Future<SavedEvent> createEvent(String familyId,
          {required String title, required DateTime startsAt, required bool allDay, EventRepeat repeat = EventRepeat.none, List<String> childIds = const []}) =>
      _inner.createEvent(familyId, title: title, startsAt: startsAt, allDay: allDay, repeat: repeat, childIds: childIds);
  @override
  Future<SavedEvent> updateEvent(String familyId, EventItem original,
          {required String title, required DateTime startsAt, required bool allDay, required EventRepeat repeat, required List<String> childIds}) =>
      _inner.updateEvent(familyId, original, title: title, startsAt: startsAt, allDay: allDay, repeat: repeat, childIds: childIds);
  @override
  Future<void> deleteEvent(String familyId, String eventId) => _inner.deleteEvent(familyId, eventId);
}
