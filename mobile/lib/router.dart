import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'core/auth/auth_repository.dart';
import 'core/auth/offline_screen.dart';
import 'core/security/screen_guards.dart';
import 'core/security/parent_lock_screen.dart';
import 'features/referral/referral.dart';
import 'features/calendar_sync/calendar_sync.dart';
import 'features/calendar_sync/calendar_sync_screens.dart';
import 'features/calls/call_settings_screen.dart';
import 'features/tips/tips.dart' show TipsSettingsScreen;
import 'features/tips/weekly_report.dart';
import 'features/activities/activity_screens.dart' show FamilyActivitiesScreen;
import 'features/allowance/allowance_screens.dart' show AllowanceScreen;
import 'features/asks/ask_screens.dart' show AskPresetsScreen, AsksScreen;
import 'features/bedtime/bedtime_screens.dart' show BedtimeSettingsScreen;
import 'features/child_mode/child_mode_repository.dart';
import 'features/goal/goal_widgets.dart' show FamilyGoalScreen;
import 'features/child_mode/kid_screens.dart';
import 'features/child_mode/parent_child_mode.dart';
import 'features/kids/kids_screen.dart';
import 'features/profile/profile_screen.dart';
import 'features/auth/sign_in_screen.dart';
import 'features/billing/paywall_screen.dart';
import 'features/points/points_screen.dart';
import 'features/expecting/pregnancy_checkups.dart' show PregnancyCheckupsRoute;
import 'features/expecting/pregnancy_help.dart' show PregnancyHelpRoute;
import 'features/expecting/pregnancy_prep.dart' show PregnancyPrepListRoute, PregnancyPrepRoute;
import 'features/expecting/pregnancy_kicks.dart' show PregnancyKicksRoute;
import 'features/expecting/pregnancy_names.dart' show PregnancyNamesRoute;
import 'features/expecting/pregnancy_screens.dart' show PregnancyRoute;
import 'features/privacy/consents.dart';
import 'features/privacy/privacy_screen.dart';
import 'features/capture/capture_studio.dart';
import 'features/capture/capture_text_screen.dart';
import 'features/capture/intake_screen.dart';
import 'features/capture/review_screen.dart';
import 'features/demo/demo_scan_screen.dart';
import 'features/duties/duties_screen.dart';
import 'features/expenses/care_costs_screens.dart';
import 'features/expenses/expenses_screen.dart';
import 'features/care/departure_screens.dart';
import 'features/family/caregiver_screen.dart';
import 'features/family/care_people.dart' show CarePeopleRoute;
import 'features/family/family_screen.dart';
import 'features/health/health_screen.dart';
import 'features/balance/balance_screen.dart';
import 'features/handoff/handoff_cards.dart';
import 'features/handoff/handoff_screen.dart';
import 'features/insights/insights_screen.dart';
import 'features/child_mode/child_apps.dart' show ChildAppsScreen;
import 'features/mood/mood_widgets.dart';
import 'features/baby/diaper.dart' show DiaperScreen;
import 'features/baby/night_rota.dart' show NightRotaScreen;
import 'features/feeding/feeding_screen.dart';
import 'features/family/family_setup_screen.dart';
import 'features/family/invite_partner_screen.dart';
import 'features/family/join_family_screen.dart';
import 'features/habits/habits_screen.dart';
import 'features/home/home_shell.dart';
import 'features/easy_mode/easy_mode.dart';
import 'features/elder/care_visits.dart';
import 'features/elder/elder_alerts.dart';
import 'features/elder/elder_screens.dart';
import 'features/measurements/measurements_screen.dart';
import 'features/medications/medications_screen.dart';
import 'features/messages/chat_screen.dart';
import 'features/album/album_screen.dart';
import 'features/messages/chats_screen.dart';
import 'features/assistant/assistant_screen.dart';
import 'features/home/today_screen.dart';
import 'features/notifications/notification_routes.dart' show openNotificationRoute;
import 'features/notifications/notifications_screen.dart';
import 'features/screen_time/screen_time_screen.dart';
import 'features/shopping/shopping_screen.dart';
import 'features/sleep/sleep_screen.dart';
import 'features/study/study_screen.dart';
import 'features/exams/exam_screens.dart';
import 'features/special_days/special_days_screen.dart';
import 'features/school/school_screens.dart';
import 'features/sharing/weekly_card_screen.dart';
import 'features/planning/task_alarm_screen.dart';
import 'features/planning/calendar_screen.dart';
import 'features/planning/tasks_screen.dart';
import 'features/onboarding/trust_screen.dart';
import 'features/onboarding/logo_intro.dart';
import 'features/onboarding/welcome_screen.dart';
import 'features/location/location.dart';
import 'features/location/location_screens.dart';
import 'features/prep/prep_screens.dart';
import 'features/setup/focus_settings.dart';
import 'features/vault/vault_screens.dart';
import 'features/setup/setup_wizard.dart';

const _publicRoutes = {'/welcome', '/trust', '/demo', '/sign-in', '/join', '/kid/pair'};

/// Pure redirect rules so they can be unit tested.
String? resolveRedirect({
  required String location,
  required bool loading,
  required Me? me,
  required String? pendingInviteToken,
  bool childMode = false,
  bool meFailed = false,
}) {
  final isInvite = location.startsWith('/i/');
  if (loading) return location == '/' ? null : (isInvite ? null : '/');

  // A paired child's phone only ever shows child mode.
  if (childMode) return location == '/kid' ? null : '/kid';
  if (location == '/kid') return '/';

  if (me == null) {
    // Signed in but the profile could not load (no internet, server down): never the welcome screen, which would
    // look like being signed out and invite a second sign-up.
    if (meFailed && !isInvite) return location == '/offline' ? null : '/offline';
    if (isInvite || _publicRoutes.contains(location)) return null;
    return '/welcome';
  }

  if (pendingInviteToken != null && !isInvite) return '/i/$pendingInviteToken';
  if (isInvite) return null;

  if (me.primaryFamily == null) {
    // The wizard right after creating or joining a family may open a moment before the profile shows the family.
    // "/join": a caregiver or relative (also one whose access ended) types the invite link instead of making a family.
    return location == '/family/new' || location == '/setup' || location == '/join' ? null : '/family/new';
  }

  final onboarding = location == '/' || location == '/offline' || _publicRoutes.contains(location) || location == '/family/new';
  return onboarding ? '/today' : null;
}

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = ValueNotifier(0);
  ref.listen(meProvider, (_, __) => refresh.value++);
  ref.listen(pendingInviteTokenProvider, (_, __) => refresh.value++);
  ref.listen(childSessionProvider, (_, __) => refresh.value++);
  // The logo intro plays on every open; the app stays on "/" until it ends (or is tapped away).
  void introDone() => refresh.value++;
  StartupIntro.done.addListener(introDone);
  ref.onDispose(() => StartupIntro.done.removeListener(introDone));
  ref.onDispose(refresh.dispose);

  late final GoRouter router;
  // A link that opens the closed app arrives while the logo intro plays: remember it and open it on top of Today.
  String? coldLink;
  return router = GoRouter(
    initialLocation: '/',
    refreshListenable: refresh,
    redirect: (context, state) {
      final me = ref.read(meProvider);
      final child = ref.read(childSessionProvider);
      if (!StartupIntro.done.value && coldLink == null && state.matchedLocation != '/' && !state.matchedLocation.startsWith('/i/')) {
        final link = coldLink = Uri(path: state.uri.path, query: state.uri.hasQuery ? state.uri.query : null).toString();
        scheduleMicrotask(() => openNotificationRoute(router, link));
      }
      return resolveRedirect(
        location: state.matchedLocation,
        loading: !StartupIntro.done.value || (me.isLoading && !me.hasValue) || (child.isLoading && !child.hasValue),
        childMode: child.value != null,
        me: me.value,
        meFailed: me.hasError && !me.hasValue,
        pendingInviteToken: ref.read(pendingInviteTokenProvider),
      );
    },
    routes: [
      GoRoute(path: '/', builder: (_, __) => const StartupScreen()),
      GoRoute(path: '/offline', builder: (_, __) => const OfflineScreen()),
      GoRoute(path: '/welcome', builder: (_, __) => const WelcomeScreen()),
      GoRoute(path: '/trust', builder: (_, __) => const TrustScreen()),
      GoRoute(path: '/demo', builder: (_, __) => const DemoScanScreen()),
      GoRoute(path: '/sign-in', builder: (_, __) => const SignInScreen()),
      GoRoute(path: '/join', builder: (_, __) => const EnterInviteScreen()),
      GoRoute(path: '/kid/pair', builder: (_, s) => KidPairScreen(easy: s.uri.queryParameters['easy'] == '1')),
      // A relative's phone opens Kolay mod: no lock, no filters, big buttons.
      GoRoute(path: '/kid', builder: (_, __) => const ChildOrEasyShell()),
      GoRoute(path: '/i/:token', builder: (_, s) => JoinFamilyScreen(token: s.pathParameters['token']!)),
      GoRoute(path: '/family/new', builder: (_, __) => const FamilySetupScreen()),
      GoRoute(
          path: '/setup',
          builder: (_, s) => SetupWizardScreen(
              familyId: s.uri.queryParameters['familyId'] ?? '',
              next: s.uri.queryParameters['next'],
              backToName: s.uri.queryParameters['back'] == 'name')),
      // The wizard's back arrow right after creating a family: fix the name, never a second family.
      GoRoute(path: '/family/:id/name', builder: (_, s) => FamilySetupScreen(familyId: s.pathParameters['id']!)),
      GoRoute(path: '/today-focus', builder: (_, __) => const TodayFocusScreen()),
      GoRoute(path: '/features', builder: (_, __) => const AllFeaturesScreen()),
      GoRoute(
        path: '/family/:id/invite',
        builder: (_, s) => ParentOnly(child: InvitePartnerScreen(
          familyId: s.pathParameters['id']!,
          // "Tekrar davet et" from "Eski bakıcılar" starts from the former caregiver's settings.
          initialCaregiver: s.uri.queryParameters['role'] == 'caregiver',
          initialChildIds: (s.uri.queryParameters['children'] ?? '').split(',').where((x) => x.isNotEmpty).toList(),
          initialHealth: s.uri.queryParameters['health'] == '1',
        )),
      ),
      GoRoute(
        path: '/family/:id/caregiver/:userId/handover',
        builder: (_, s) => HandoverScreen(
          familyId: s.pathParameters['id']!,
          userId: s.pathParameters['userId']!,
          lastDay: DateTime.tryParse(s.uri.queryParameters['lastDay'] ?? '') ?? DateTime.now(),
          askHandoff: s.uri.queryParameters['handoff'] != '0',
          askNote: s.uri.queryParameters['note'] != '0',
        ),
      ),
      GoRoute(path: '/child/:id/notes', builder: (_, s) => CaregiverNotesScreen(childId: s.pathParameters['id']!)),
      GoRoute(
        path: '/family/:id/caregiver/:userId',
        builder: (_, s) => ParentOnly(child: CaregiverScreen(familyId: s.pathParameters['id']!, userId: s.pathParameters['userId']!)),
      ),
      GoRoute(
        path: '/capture',
        pageBuilder: (_, s) => MaterialPage(
          fullscreenDialog: true,
          child: CaptureStudioScreen(
            initialMode: CaptureMode.values.asNameMap()[s.uri.queryParameters['mode']] ?? CaptureMode.voice,
          ),
        ),
      ),
      GoRoute(path: '/capture/text', builder: (_, __) => const CaptureTextScreen()),
      GoRoute(path: '/capture/intake', builder: (_, __) => const IntakeScreen()),
      GoRoute(path: '/capture/review', builder: (_, __) => const ReviewScreen()),
      GoRoute(path: '/notifications', builder: (_, __) => const NotificationsScreen()),
      GoRoute(path: '/notifications/settings', builder: (_, __) => const NotificationSettingsScreen()),
      GoRoute(path: '/tasks', builder: (_, s) => TasksScreen(openTaskId: s.uri.queryParameters['open'])),
      GoRoute(path: '/chats', builder: (_, __) => const ChatsScreen()),
      GoRoute(path: '/album', builder: (_, __) => const AlbumScreen()),
      GoRoute(
          path: '/chats/:key',
          // Keyed by chat: going from one chat straight to another must not keep the first one's messages.
          builder: (_, s) => ChatScreen(key: ValueKey('chat:${s.pathParameters['key']}'), chatKey: s.pathParameters['key']!, title: s.extra as String?, draft: s.uri.queryParameters['draft'])),
      GoRoute(path: '/sleep', builder: (_, s) => SleepScreen(focusChildId: s.uri.queryParameters['child'])),
      GoRoute(path: '/feeding', builder: (_, __) => const FeedingScreen()),
      GoRoute(path: '/night-rota', builder: (_, __) => const NightRotaScreen()),
      GoRoute(path: '/diaper', builder: (_, s) => DiaperScreen(childId: s.uri.queryParameters['child'])),
      GoRoute(path: '/study', builder: (_, s) => StudyScreen(focusChildId: s.uri.queryParameters['child'])),
      GoRoute(path: '/special-days', builder: (_, __) => const SpecialDaysScreen()),
      GoRoute(path: '/care-people', builder: (_, __) => const ParentOnly(child: CarePeopleRoute())),
      GoRoute(path: '/pregnancy/:id/weeks', builder: (_, s) => PregnancyRoute(pregnancyId: s.pathParameters['id']!)),
      GoRoute(path: '/pregnancy/:id/checkups', builder: (_, s) => PregnancyCheckupsRoute(pregnancyId: s.pathParameters['id']!)),
      GoRoute(path: '/pregnancy/:id/help', builder: (_, s) => PregnancyHelpRoute(pregnancyId: s.pathParameters['id']!)),
      GoRoute(path: '/pregnancy/:id/prep', builder: (_, s) => PregnancyPrepRoute(pregnancyId: s.pathParameters['id']!)),
      GoRoute(
          path: '/pregnancy/:id/prep/:list',
          builder: (_, s) => PregnancyPrepListRoute(pregnancyId: s.pathParameters['id']!, list: s.pathParameters['list']!)),
      GoRoute(path: '/pregnancy/:id/names', builder: (_, s) => PregnancyNamesRoute(pregnancyId: s.pathParameters['id']!)),
      GoRoute(path: '/pregnancy/:id/kicks', builder: (_, s) => PregnancyKicksRoute(pregnancyId: s.pathParameters['id']!)),
      GoRoute(path: '/pregnancy/:id/memories', builder: (_, s) => PregnancyKicksRoute(pregnancyId: s.pathParameters['id']!, memories: true)),
      GoRoute(path: '/pregnancy/:id/sharing', builder: (_, s) => PregnancyRoute(pregnancyId: s.pathParameters['id']!, sharing: true)),
      GoRoute(path: '/prep', builder: (_, __) => const PrepScreen()),
      GoRoute(path: '/vault', builder: (_, __) => const SecureScreen(child: VaultScreen())),
      GoRoute(path: '/vault/:id', builder: (_, s) => SecureScreen(child: VaultDocScreen(docId: s.pathParameters['id']!))),
      GoRoute(path: '/prep/tomorrow', builder: (_, __) => const PrepTomorrowScreen()),
      GoRoute(path: '/prep/template', builder: (_, s) => PrepTemplateScreen(templateId: s.uri.queryParameters['id'])),
      GoRoute(path: '/exams', builder: (_, s) => ExamsScreen(childId: s.uri.queryParameters['child'])),
      GoRoute(path: '/exams/:id/result', builder: (_, s) => ExamResultScreen(examId: s.pathParameters['id']!)),
      GoRoute(path: '/timetable', builder: (_, s) => TimetableScreen(childId: s.uri.queryParameters['child'])),
      GoRoute(path: '/timetable/settings', builder: (_, __) => const SchoolSettingsScreen()),
      GoRoute(path: '/stars', builder: (_, s) => PointsScreen(initialChildId: s.uri.queryParameters['child'])),
      GoRoute(path: '/habits', builder: (_, __) => const HabitsScreen()),
      GoRoute(path: '/school-run', builder: (_, __) => const DutiesScreen()),
      GoRoute(path: '/expenses', builder: (_, state) => ExpensesScreen(person: state.uri.queryParameters['person'])),
      GoRoute(
          path: '/expenses/summary/:person',
          builder: (_, state) => CareCostSummaryScreen(personId: state.pathParameters['person']!, month: state.uri.queryParameters['month'])),
      GoRoute(path: '/expenses/settings/:person', builder: (_, state) => CareCostSettingsScreen(personId: state.pathParameters['person']!)),
      GoRoute(path: '/health', builder: (_, __) => const HealthScreen()),
      GoRoute(path: '/measurements', builder: (_, s) => MeasurementsScreen(personId: s.uri.queryParameters['person'])),
      GoRoute(path: '/visits', builder: (_, s) => VisitsScreen(personId: s.uri.queryParameters['person'])),
      GoRoute(path: '/emergency', builder: (_, s) => EmergencyCardScreen(personId: s.uri.queryParameters['person'])),
      GoRoute(
        path: '/family/:id/child/:childId/phone',
        builder: (_, s) => ParentOnly(child: ConnectPhoneScreen(familyId: s.pathParameters['id']!, childId: s.pathParameters['childId']!)),
      ),
      GoRoute(path: '/child/:id/moods', builder: (_, s) => MoodScreen(childId: s.pathParameters['id']!)),
      GoRoute(path: '/child/:id/insights', builder: (_, s) => InsightsScreen(childId: s.pathParameters['id']!)),
      GoRoute(path: '/child/:id/apps', builder: (_, s) => ChildAppsScreen(childId: s.pathParameters['id']!, sites: s.uri.queryParameters['tab'] == 'web')),
      GoRoute(path: '/shopping', builder: (_, state) => ShoppingScreen(person: state.uri.queryParameters['person'])),
      GoRoute(path: '/map', builder: (_, __) => const FamilyMapScreen()),
      GoRoute(path: '/map/me', builder: (_, __) => const MyLocationScreen()),
      GoRoute(path: '/map/place', builder: (_, s) => PlaceEditScreen(place: s.extra as SavedPlace?)),
      GoRoute(path: '/medications', builder: (_, __) => const MedicationsScreen()),
      GoRoute(path: '/task-alarm', builder: (_, s) => TaskAlarmScreen(taskId: s.uri.queryParameters['task'] ?? '')),
      GoRoute(path: '/help', builder: (_, s) => HelpCallScreen(helpId: s.uri.queryParameters['id'] ?? '')),
      GoRoute(path: '/elder', builder: (_, s) => ElderProfileScreen(elderId: s.uri.queryParameters['id'])),
      GoRoute(path: '/screen-time', builder: (_, s) => ScreenTimeScreen(focusChildId: s.uri.queryParameters['child'])),
      GoRoute(path: '/handoff/:childId', builder: (_, s) => HandoffScreen(childId: s.pathParameters['childId']!)),
      GoRoute(path: '/handoffs', builder: (_, s) => HandoffHistoryScreen(childId: s.uri.queryParameters['childId'])),
      GoRoute(path: '/balance', builder: (_, __) => const BalanceScreen()),
      GoRoute(path: '/family-goal', builder: (_, s) => FamilyGoalScreen(familyId: s.uri.queryParameters['familyId'])),
      GoRoute(path: '/bedtime/:childId', builder: (_, s) => BedtimeSettingsScreen(familyId: s.uri.queryParameters['familyId'] ?? '', childId: s.pathParameters['childId']!)),
      GoRoute(
          path: '/allowance/:childId',
          builder: (_, s) => AllowanceScreen(familyId: s.uri.queryParameters['familyId'] ?? '', childId: s.pathParameters['childId']!, childName: s.uri.queryParameters['name'])),
      GoRoute(path: '/asks', builder: (_, s) => AsksScreen(familyId: s.uri.queryParameters['familyId'])),
      GoRoute(path: '/ask-presets', builder: (_, s) => AskPresetsScreen(familyId: s.uri.queryParameters['familyId'] ?? '')),
      GoRoute(path: '/activities', builder: (_, s) => FamilyActivitiesScreen(familyId: s.uri.queryParameters['familyId'] ?? '')),
      GoRoute(
          path: '/weekly-card',
          builder: (_, s) => WeeklyCardScreen(
                initialOffset: int.tryParse(s.uri.queryParameters['offset'] ?? '') ?? 0,
                celebrate: s.uri.queryParameters['celebrate'] == '1',
              )),
      GoRoute(path: '/weekly-report', builder: (_, s) => WeeklyReportScreen(offset: int.tryParse(s.uri.queryParameters['offset'] ?? ''))),
      GoRoute(path: '/tips-settings', builder: (_, __) => const TipsSettingsScreen()),
      GoRoute(path: '/call-settings', builder: (_, __) => const ParentOnly(child: CallSettingsScreen())),
      GoRoute(path: '/parent-lock', builder: (_, __) => const ParentLockScreen()),
      GoRoute(path: '/share-links', builder: (_, __) => const ShareLinksScreen()),
      GoRoute(path: '/invite-family', builder: (_, __) => const ReferralScreen()),
      GoRoute(
        path: '/paywall',
        pageBuilder: (_, s) => MaterialPage(
          fullscreenDialog: true,
          child: PaywallScreen(trigger: s.uri.queryParameters['trigger'] ?? 'plan_screen'),
        ),
      ),
      GoRoute(path: '/plan', builder: (_, __) => const PlanScreen()),
      GoRoute(path: '/assistant', builder: (_, s) => AssistantScreen(startVoice: s.uri.queryParameters['voice'] == '1', startBriefing: s.uri.queryParameters['briefing'] == '1')),
      GoRoute(path: '/profile', builder: (_, __) => const ProfileScreen()),
      GoRoute(path: '/calendar-sync', builder: (_, __) => const ConnectedCalendarsScreen()),
      GoRoute(
          path: '/calendar-sync/:provider',
          builder: (_, s) => CalendarConnectScreen(provider: CalendarProvider.values.firstWhere((p) => p.name == s.pathParameters['provider'], orElse: () => CalendarProvider.other))),
      GoRoute(path: '/privacy', builder: (_, __) => const PrivacyScreen()),
      GoRoute(path: '/privacy/consents', builder: (_, __) => const ConsentsScreen()),
      StatefulShellRoute.indexedStack(
        builder: (_, __, shell) => HomeShell(shell: shell),
        branches: [
          StatefulShellBranch(routes: [GoRoute(path: '/today', builder: (_, __) => const TodayScreen())]),
          StatefulShellBranch(routes: [
            GoRoute(
                path: '/calendar',
                builder: (_, s) => CalendarScreen(openEventId: s.uri.queryParameters['event'], openDate: s.uri.queryParameters['date'])),
          ]),
          StatefulShellBranch(routes: [GoRoute(path: '/kids', builder: (_, __) => const KidsScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/family', builder: (_, __) => const FamilyScreen())]),
        ],
      ),
    ],
  );
});
