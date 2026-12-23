import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../planning/planning_repository.dart';

/// The screen a notification is about, for both a tap in the inbox and a tap on the phone's notification.
///
/// [kind] is the server's `NotificationKind`; [targetKind] (`Task`/`Event`) and [targetId] are the record it points
/// to. Each kind opens its own record where the app has a screen for it (a task's card, the event in the calendar,
/// the child's screen time, the vault document…). Kinds that are acted on from Today (a child's claim, a caregiver's
/// suggestion, who drives) open Today. Returns null for a kind the app does not know.
///
/// When the record was deleted meanwhile, or this member may no longer see it, the opened screen goes back to Today
/// with a short note ([leaveForToday]).
String? notificationRoute(String? kind, {String? targetKind, String? targetId, String? familyId, bool fromPush = false}) {
  final id = (targetId == null || targetId.isEmpty) ? null : targetId;
  String withChild(String path) => id == null ? path : '$path?child=$id';
  return switch (kind) {
    'Reminder' || null || '' => switch (targetKind) {
        'Task' when id != null => '/tasks?open=$id',
        'Task' => '/tasks',
        'Event' when id != null => '/calendar?event=$id',
        'Event' => '/calendar',
        _ => null,
      },
    // "Yarın: 2 etkinlik, 3 görev" is about tomorrow.
    'EveningPrep' => '/calendar?date=tomorrow',
    'ScreenTimeGoal' || 'ChildTimeRequest' || 'ChildDeviceSilent' => withChild('/screen-time'),
    'MedicationDue' || 'MedicationMissed' || 'MedicationRefill' || 'MedicationGiven' => '/medications',
    'VaccineDue' => '/health',
    'NightTurn' || 'NightSwap' => '/night-rota',
    'StudyGoal' || 'StudyCheckIn' || 'StudyAutoStopped' => withChild('/study'),
    // Approved or rejected on Today ("Onay bekleyenler").
    'ChildClaim' || 'ChangeProposed' || 'ChangeDecided' => '/today',
    'ChildReward' => withChild('/stars'),
    'ChildDeviceExited' when id != null && familyId != null => '/family/$familyId/child/$id/phone',
    'ChildDeviceExited' => '/kids',
    'HandoffReport' || 'HandoffThanks' => '/handoffs',
    'FamilyGoalReached' => '/family-goal',
    'BedtimeDone' => '/kids',
    'ChildAsk' || 'ChildAskAnswered' => '/asks',
    'AllowanceRequest' when id != null && familyId != null => '/allowance/$id?familyId=$familyId',
    'AllowanceRequest' => '/stars',
    'MorningBriefing' => '/assistant?briefing=1',
    'ExamStudy' => '/exams',
    'ExamResult' when id != null => '/exams/$id/result',
    'ExamResult' => '/exams',
    'SchoolBag' => withChild('/timetable'),
    // From the phone the weekly card opens with its confetti; from the inbox straight to the report.
    'WeeklyReport' => fromPush ? '/weekly-card?celebrate=1&offset=${weeklyOffsetFor(DateTime.now())}' : '/weekly-report',
    'PlaceArrived' || 'PlaceLeft' => '/map',
    'CaregiverLeft' || 'ConsentGiven' || 'ConsentDeclined' => '/family',
    'SpecialDay' => '/special-days',
    // "Ben alırım" is on Today's card.
    'RideMissing' || 'RideClaimed' => '/today',
    'PrepListsEvening' || 'PrepListDone' => '/prep/tomorrow',
    'ChildAppInstalled' when id != null => '/child/$id/apps',
    'ChildProtectionOff' when id != null => '/child/$id/apps?tab=web',
    'ChildAppInstalled' || 'ChildProtectionOff' => '/kids',
    'VaultExpiring' when id != null => '/vault/$id',
    'VaultExpiring' => '/vault',
    'MeasurementAlert' when id != null => '/measurements?person=$id',
    'MeasurementAlert' => '/measurements',
    'HelpCall' || 'HelpHandled' when id != null => '/help?id=$id',
    'CheckInMissed' || 'ElderUnwell' when id != null => '/elder?id=$id',
    'CheckInMissed' || 'ElderUnwell' => '/today',
    'VisitTurn' || 'VisitOverdue' when id != null => '/visits?person=$id',
    'VisitTurn' || 'VisitOverdue' => '/visits',
    'DutyDone' => '/school-run',
    'ShoppingHeadingOut' || 'ElderNeedAdded' || 'ElderNeedTaken' || 'ElderNeedOpen' => '/shopping',
    'PregnancyFirstKick' || 'PregnancyFeltToo' when id != null => '/pregnancy/$id/kicks',
    'PregnancyCheckup' || 'PregnancyRide' when id != null => '/pregnancy/$id/checkups',
    'PregnancyNameMatch' when id != null => '/pregnancy/$id/names',
    'PregnancyPrep' when id != null => '/pregnancy/$id/prep',
    'PregnancyHelp' || 'PregnancyHelpTaken' || 'PregnancySupport' when id != null => '/pregnancy/$id/help',
    'ProfilePaused' => '/care-people',
    'TrialEnding' => '/plan',
    'ReferralJoined' => '/invite-family',
    _ => null,
  };
}

/// The week the Sunday notification is about: this week, or last week when it is read on Monday morning.
int weeklyOffsetFor(DateTime now) => now.weekday == DateTime.monday && now.hour < 12 ? -1 : 0;

/// The tabs of the home shell: these are switched to with `go`, everything else opens on top with `push`.
const _tabs = {'/today', '/calendar', '/kids', '/family'};

/// Where the app is still starting or the user is not in the family yet; a tapped notification waits for Today.
bool _waiting(String path) =>
    path.isEmpty ||
    path == '/' ||
    path == '/offline' ||
    path == '/kid' ||
    path.startsWith('/kid/') ||
    path.startsWith('/i/') ||
    const {'/welcome', '/trust', '/demo', '/sign-in', '/join', '/family/new', '/setup'}.contains(path);

/// Opens [route] from a tapped notification. On a cold start the tap arrives while the app is still on its splash
/// screen, which then moves on to Today and would drop a screen pushed too early; so the route waits until the app has
/// settled on a signed-in screen (at most a minute).
void openNotificationRoute(GoRouter router, String route) {
  void open() => _tabs.contains(Uri.parse(route).path) ? router.go(route) : router.push(route);
  String path() => router.routerDelegate.currentConfiguration.uri.path;
  if (!_waiting(path())) {
    open();
    return;
  }

  final delegate = router.routerDelegate;
  var done = false;
  late final VoidCallback listener;
  listener = () {
    if (done || _waiting(path())) return;
    done = true;
    delegate.removeListener(listener);
    // After the redirect to Today has been built.
    WidgetsBinding.instance.addPostFrameCallback((_) => open());
  };
  delegate.addListener(listener);
  Future<void>.delayed(const Duration(minutes: 1), () {
    if (done) return;
    done = true;
    delegate.removeListener(listener);
  });
}

/// The record behind a notification is gone (404) or this member may not see it (403).
bool isRecordGone(Object error) {
  final status = error is ApiException ? error.status : ApiClient.toApiException(error).status;
  return status == 404 || status == 403;
}

DateTime? _lastLeave;

/// Goes back to Today with "Bu kayıt artık yok" when an opened record is gone. Safe to call from build.
void leaveForToday(BuildContext context) {
  final now = DateTime.now();
  if (_lastLeave != null && now.difference(_lastLeave!) < const Duration(seconds: 2)) return;
  _lastLeave = now;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!context.mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(AppLocalizations.of(context).notificationRecordGone)));
    context.go('/today');
  });
}

/// An error state for a screen opened for one record: a gone record goes back to Today, anything else can be retried.
Widget recordErrorState(BuildContext context, Object error, VoidCallback onRetry) {
  if (isRecordGone(error)) {
    leaveForToday(context);
    return const HallyLoading();
  }
  return HallyErrorState(onRetry: onRetry);
}

/// One task, for a tapped reminder.
final notificationTaskProvider = FutureProvider.autoDispose.family<TaskItem, (String, String)>((ref, key) async {
  try {
    final res = await ref.watch(apiClientProvider).dio.get<Map<String, dynamic>>('/api/v1/families/${key.$1}/tasks/${key.$2}');
    return TaskItem.fromJson(res.data!);
  } catch (e) {
    throw ApiClient.toApiException(e);
  }
});

/// One event (for a series, the occurrence in progress or the next one), for a tapped reminder.
final notificationEventProvider = FutureProvider.autoDispose.family<EventItem, (String, String)>((ref, key) async {
  try {
    final res = await ref.watch(apiClientProvider).dio.get<Map<String, dynamic>>('/api/v1/families/${key.$1}/events/${key.$2}');
    return EventItem.fromJson(res.data!);
  } catch (e) {
    throw ApiClient.toApiException(e);
  }
});
