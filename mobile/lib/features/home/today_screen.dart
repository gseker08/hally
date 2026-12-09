import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/auth/auth_repository.dart';
import '../../core/design/celebrate.dart';
import '../../core/text/locale_case.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../care/departure_screens.dart';
import '../family/family_repository.dart';
import '../capture/capture_repository.dart';
import '../child_mode/parent_child_mode.dart';
import '../approvals/approval_widgets.dart';
import '../elder/elder.dart';
import '../elder/elder_alerts.dart' show ElderAlertsCard;
import '../elder/elder_screens.dart';
import '../family/children.dart';
import '../allowance/allowance_screens.dart' show ParentAllowanceCard;
import '../asks/ask_screens.dart' show ParentAsksCard;
import '../goal/goal_widgets.dart' show FamilyGoalCard;
import '../messages/chats_screen.dart';
import '../notifications/notifications_screen.dart';
import '../planning/event_editor.dart';
import '../planning/planning_repository.dart';
import '../planning/assignee_badge.dart';
import '../planning/task_sheet.dart';
import '../handoff/handoff_cards.dart';
import 'live_now.dart';
import 'next_up.dart';
import 'today_bento.dart';
import 'today_shelf.dart';
import '../profile/profile_screen.dart';
import '../profile/theme_sheet.dart' show ThemeToggleButton;
import '../school/school_screens.dart' show TodayBagCards;
import '../setup/focus.dart';
import '../streak/streak.dart' show StreakCelebrationListener, StreakPill;
import '../sharing/weekly_card_screen.dart' show WeeklyStoryPrompt;
import '../setup/setup_wizard.dart';
import '../points/cherry_chores_today.dart';
import '../points/points_repository.dart' show pointsBoardProvider;
import '../prep/prep_screens.dart' show PrepTodayCard;
import '../vault/vault_screens.dart' show SharedVaultCard;
import '../rides/rides_widgets.dart' show EventRideRow, TomorrowRidesCard;
import '../special_days/special_days_screen.dart' show SpecialDayTodayCard;
import '../tips/tips.dart' show TodayTipCard, tipsProvider;
import '../../core/api/api_error_text.dart';
import 'package:hally/core/design/icons.dart';

class TodayScreen extends ConsumerWidget {
  const TodayScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(meProvider).valueOrNull;
    final familyId = me?.primaryFamily?.id;
    if (me == null || familyId == null) return const Scaffold(body: HallyLoading());
    final elder = ref.watch(activeElderProvider(familyId));
    if (elder != null) return ElderTodayScreen(familyId: familyId, elder: elder);
    final today = ref.watch(todayProvider(familyId));
    final family = ref.watch(familyProvider(familyId)).valueOrNull;

    return Scaffold(
      body: RefreshIndicator(
        edgeOffset: 60,
        onRefresh: () {
          ref.invalidate(tipsProvider(familyId));
          ref.invalidate(shoppingOpenCountProvider(familyId));
          ref.invalidate(pointsBoardProvider(familyId));
          return ref.refresh(todayProvider(familyId).future);
        },
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
          slivers: [
            SliverToBoxAdapter(
              child: TodayHero(
                name: me.displayName,
                data: today.valueOrNull,
                caregiverFor: _caregiverFor(context, ref, familyId),
                tip: TodayTipCard(familyId: familyId),
                streak: StreakPill(familyId: familyId),
                // v4: a parent's Today opens with the date, the greeting and "Hally'ye sor"; a caregiver keeps the bento.
                bento: ref.watch(isCaregiverProvider),
                compact: !ref.watch(isCaregiverProvider),
                leading: family != null && showsCareSwitcher(family) ? CareProfilePill(familyId: familyId) : null,
              ),
            ),
            ...today.when(
              loading: () => [const SliverFillRemaining(hasScrollBody: false, child: HallyLoading())],
              error: (_, __) => [
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: HallyErrorState(onRetry: () => ref.invalidate(todayProvider(familyId))),
                ),
              ],
              data: (d) => [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.md, HallySpace.md, 120),
                  sliver: SliverList.list(children: _body(context, ref, d, familyId)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// For a caregiver or relative: "Bugün sende: Ela, Deniz" under the greeting. Null for parents, and while the
  /// family (the children they look after) is still loading.
  String? _caregiverFor(BuildContext context, WidgetRef ref, String familyId) {
    if (!ref.watch(isCaregiverProvider)) return null;
    // The server only sends a caregiver the children they look after.
    final children = ref.watch(familyProvider(familyId)).valueOrNull?.children ?? const [];
    if (children.isEmpty) return null;
    return AppLocalizations.of(context).caregiverTodayLine(children.map((c) => c.firstName).join(', '));
  }

  List<Widget> _body(BuildContext context, WidgetRef ref, TodayData all, String familyId) {
    final l10n = AppLocalizations.of(context);
    final d = TodayData(
      overdue: filterForProfile(ref, familyId, all.overdue, (t) => t.childIds),
      dueToday: filterForProfile(ref, familyId, all.dueToday, (t) => t.childIds),
      events: filterForProfile(ref, familyId, all.events, (e) => e.childIds),
      waiting: all.waiting,
    );
    // "Sıradaki" takes the next item out of the lists below, so it is not shown twice.
    final next = nextItems(d, DateTime.now(), seen: ref.watch(nextUpSeenProvider)).firstOrNull;
    final rest = TodayData(
      overdue: [for (final t in d.overdue) if (next is! NextTask || next.task.id != t.id) t],
      dueToday: [for (final t in d.dueToday) if (next is! NextTask || next.task.id != t.id) t],
      events: [for (final e in d.events) if (next is! NextEvent || next.event.id != e.id) e],
      waiting: d.waiting,
    );
    var i = 0;
    final caregiver = ref.watch(isCaregiverProvider);
    if (!caregiver) return _parentBody(context, ref, d, rest, familyId);
    final focus = caregiver ? null : ref.watch(focusProvider(familyId)).valueOrNull;
    // Cards for areas this parent did not choose stay off Today; ones that wait for an approval always show.
    final cherries = focus?.shows(FocusArea.cherries) ?? true;
    return [
      if (focus != null && !focus.setupDone) _SetupPromptCard(familyId: familyId),
      StreakCelebrationListener(familyId: familyId),
      NextUpCard(familyId: familyId, data: d),
      if (!caregiver) ...[
        Padding(padding: const EdgeInsets.only(bottom: HallySpace.sm + 2), child: TodayBento(familyId: familyId, data: all)),
        const Padding(padding: EdgeInsets.only(bottom: HallySpace.sm), child: AskHallyBar()),
        if (focus?.areas.where((a) => !a.isElder).toList() case final areas? when areas.isNotEmpty)
          Padding(padding: const EdgeInsets.only(bottom: HallySpace.md), child: TodayFocusShortcuts(areas: areas, familyId: familyId)),
      ] else
        Padding(padding: const EdgeInsets.only(bottom: HallySpace.md), child: CaregiverBento(familyId: familyId, data: all)),
      WeeklyStoryPrompt(familyId: familyId),
      ElderAlertsCard(familyId: familyId),
      ElderStatusStrip(familyId: familyId),
      LiveNowStrip(familyId: familyId),
      ChildFilterBar(familyId: familyId, padding: EdgeInsets.zero),
      if (!ref.watch(isCaregiverProvider)) ParentAsksCard(familyId: familyId),
      if (!ref.watch(isCaregiverProvider)) ChildClaimsCard(familyId: familyId),
      if (caregiver) MyPendingChangesCard(familyId: familyId) else ParentApprovalsCard(familyId: familyId),
      TodayBagCards(familyId: familyId),
      SpecialDayTodayCard(familyId: familyId),
      TomorrowRidesCard(familyId: familyId),
      PrepTodayCard(familyId: familyId),
      if (!caregiver && cherries) ParentAllowanceCard(familyId: familyId),
      if (ref.watch(isCaregiverProvider)) FarewellCard(familyId: familyId),
      if (caregiver) SharedVaultCard(familyId: familyId),
      // A caregiver's "Günü bitir" is a tile of their bento.
      if (!caregiver) ParentHandoffCards(familyId: familyId),
      if (!caregiver && cherries) FamilyGoalCard(familyId: familyId),
      if (d.waiting.isNotEmpty)
        HallyEntrance(
          index: i++,
          child: _WaitingCard(
            titles: [for (final p in d.waiting) p.payload.title],
            onTap: () {
              ref.read(lastCaptureProvider.notifier).state = null;
              context.push('/capture/review');
            },
          ),
        ),
      if (d.isEmpty && choresToday(ref, familyId).isEmpty)
        HallyEntrance(
          index: i++,
          child: Padding(
            padding: const EdgeInsets.only(top: HallySpace.lg),
            child: HallyEmptyState(
              icon: HallyIcons.sun,
              color: HallyColors.mint,
              title: l10n.todayEmptyTitle,
              body: l10n.todayEmptyBody,
            ),
          ),
        ),
      if (rest.overdue.isNotEmpty) ...[
        HallySectionHeader(title: l10n.todayOverdue, color: HallyColors.apricot, count: rest.overdue.length),
        for (final t in rest.overdue) HallyEntrance(index: i++, child: TaskTile(task: t, familyId: familyId, color: HallyColors.apricot)),
      ],
      if (rest.dueToday.isNotEmpty) ...[
        HallySectionHeader(title: l10n.todayDue, color: HallyModule.tasks, count: rest.dueToday.length),
        for (final t in rest.dueToday) HallyEntrance(index: i++, child: TaskTile(task: t, familyId: familyId, color: HallyColors.mint)),
      ],
      // Cherry chores added on Kirazlar: they are not tasks (they come back every day and pay cherries), so they get
      // their own list here; ticking one is the same as ticking it on Kirazlar.
      HallyEntrance(index: i++, child: CherryChoresSection(familyId: familyId)),
      if (rest.events.isNotEmpty) ...[
        HallySectionHeader(title: l10n.todayEvents, color: HallyModule.calendar, count: rest.events.length),
        for (final (n, e) in rest.events.indexed) HallyEntrance(index: i++, child: TodayEventTile(event: e, familyId: familyId, last: n == rest.events.length - 1)),
      ],
    ];
  }

  /// A parent's Today (v4, "üç bölge"): thin live strips, then only three zones: Sıradaki, Hally'nin önerileri
  /// (a horizontal shelf of everything waiting for a yes) and Günün akışı (tasks, events and cherry chores on one
  /// timeline). Module cards come only from the areas this parent chose, at most three.
  List<Widget> _parentBody(BuildContext context, WidgetRef ref, TodayData d, TodayData rest, String familyId) {
    final l10n = AppLocalizations.of(context);
    final focus = ref.watch(focusProvider(familyId)).valueOrNull;
    final chores = choresToday(ref, familyId);
    final flowCount = rest.overdue.length + rest.dueToday.length + rest.events.length + chores.where((c) => !c.done).length;
    return [
      if (focus != null && !focus.setupDone) _SetupPromptCard(familyId: familyId),
      StreakCelebrationListener(familyId: familyId),
      ElderAlertsCard(familyId: familyId),
      ElderStatusStrip(familyId: familyId),
      LiveNowStrip(familyId: familyId),
      KeyedSubtree(key: const Key('today.nextUp'), child: NextUpCard(familyId: familyId, data: d)),
      TodayShelf(familyId: familyId, proposals: d.waiting),
      HallySectionHeader(title: l10n.todayFlow, color: HallyModule.tasks, count: flowCount),
      ChildFilterBar(familyId: familyId, padding: EdgeInsets.zero),
      if (rest.overdue.isEmpty && rest.dueToday.isEmpty && rest.events.isEmpty && chores.isEmpty) ...[
        // Only the "Sıradaki" item is left (or nothing at all): the empty state only when the whole day is free.
        if (d.overdue.isEmpty && d.dueToday.isEmpty && d.events.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: HallySpace.md),
            child: HallyEmptyState(icon: HallyIcons.sun, color: HallyColors.mint, title: l10n.todayEmptyTitle, body: l10n.todayEmptyBody),
          ),
      ] else
        TodayFlow(key: const Key('today.flow'), familyId: familyId, data: rest, chores: chores),
      ...todayModuleCards(ref, familyId, focus),
    ];
  }
}

/// Header: wordmark and shortcuts, date, greeting, everyone's ring and the slim "Hally'ye sor" bar.
class TodayHero extends StatelessWidget {
  const TodayHero(
      {super.key,
      required this.name,
      required this.data,
      this.caregiverFor,
      this.shortcuts,
      this.tip,
      this.rings,
      this.streak,
      this.leading,
      this.bento = false,
      this.compact = false});

  /// v4 parent Today: date, greeting and "Hally'ye sor" right under it; no rings (the people live in the filter).
  final bool compact;

  /// A parent's Today: the illustrated greeting card here; the rings, "Hally'ye sor" and shortcuts sit in the
  /// bento under "Sıradaki" instead.
  final bool bento;

  /// "🔥 12 gün" next to the wordmark.
  final Widget? streak;

  /// "Ailem bugün": everyone's ring, under the greeting. Null while the day is loading.
  final Widget? rings;

  /// Replaces the wordmark: the "Çocuklar ▾ / Annem ▾" profile switcher when the family looks after a relative.
  final Widget? leading;

  /// "Hally fark etti": the smart tip card under the greeting (hides itself when there is none).
  final Widget? tip;

  /// "Senin kısayolların" from the setup wizard, under the assistant bar; null when nothing was chosen.
  final Widget? shortcuts;

  final String name;
  final TodayData? data;

  /// Set for a caregiver: a banner names their children and the assistant card and suggestion count are hidden.
  final String? caregiverFor;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final now = DateTime.now();
    final first = name.trim().split(' ').first;
    final greeting = now.hour < 12
        ? l10n.todayGreetingMorning(first)
        : now.hour < 18
            ? l10n.todayGreetingAfternoon(first)
            : l10n.todayGreetingEvening(first);
    final locale = Localizations.localeOf(context);
    final date = DateFormat('d MMMM EEEE', locale.toLanguageTag()).format(now);
    final ink = theme.colorScheme.onSurface;
    final dateLine = Row(
      children: [
        Flexible(
          child: Text(date, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600, color: theme.colorScheme.onSurfaceVariant)),
        ),
        if (streak case final pill?) ...[const SizedBox(width: HallySpace.sm), pill],
      ],
    );

    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(HallySpace.md + 4, HallySpace.sm, HallySpace.md, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Five 44 pt buttons and the avatar take most of a small phone's width: the wordmark shrinks a little
            // there instead of overflowing, and the streak pill sits by the date.
            IconButtonTheme(
              data: IconButtonThemeData(
                style: IconButton.styleFrom(
                  minimumSize: const Size.square(44),
                  padding: const EdgeInsets.all(10),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
              child: Row(
                children: [
                  if (leading case final l?)
                    Expanded(child: Align(alignment: Alignment.centerLeft, child: l))
                  else
                    const Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: HallyWordmark(height: 26)),
                      ),
                    ),
                  ThemeToggleButton(color: ink),
                  IconButton(
                    key: const Key('today.tasks'),
                    tooltip: l10n.todayAllTasks,
                    onPressed: () => context.push('/tasks'),
                    icon: Icon(HallyIcons.listChecks, color: ink),
                  ),
                  ChatsButton(color: ink),
                  NotificationBell(color: ink),
                  const SizedBox(width: HallySpace.xs),
                  const ProfileButton(),
                ],
              ),
            ),
            const SizedBox(height: HallySpace.sm),
            if (compact) ...[
              dateLine,
              const SizedBox(height: 2),
              Text(greeting, key: const Key('today.greeting'), style: theme.textTheme.headlineSmall?.copyWith(height: 1.1)),
              const SizedBox(height: HallySpace.md - 2),
              const AskHallyBar(),
              const SizedBox(height: HallySpace.sm),
            ] else if (bento) ...[
              if (streak case final pill?) Align(alignment: Alignment.centerLeft, child: pill),
              TodayGreetingCard(greeting: greeting, data: data, line: caregiverFor),
            ] else ...[
              dateLine,
              const SizedBox(height: 2),
              Text(greeting, style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700, height: 1.1)),
              const SizedBox(height: HallySpace.md),
              AnimatedSwitcher(duration: HallyMotion.medium, child: rings ?? const SizedBox(height: 100)),
              const SizedBox(height: HallySpace.sm),
            ],
            if (tip case final card?) card,
            if (!bento && !compact && caregiverFor != null)
              Container(
                key: const Key('today.caregiverBanner'),
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: HallySpace.md, vertical: HallySpace.sm + 2),
                decoration: BoxDecoration(
                  color: HallyColors.softOf(HallyColors.mist, theme.brightness),
                  borderRadius: BorderRadius.circular(HallyRadius.lg),
                ),
                child: Row(
                  children: [
                    Icon(HallyIcons.handHeart, size: 20, color: HallyColors.readableOn(HallyColors.mist, theme.brightness)),
                    const SizedBox(width: HallySpace.sm),
                    Expanded(child: Text(caregiverFor!, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600))),
                  ],
                ),
              )
            else if (!bento && !compact)
              const AskHallyBar(),
            if (shortcuts case final row?) ...[
              const SizedBox(height: HallySpace.md - 2),
              row,
            ],
          ],
        ),
      ),
    );
  }
}

/// The slim "Hally'ye söyle" bar: tap to type, or the mic to speak. It used to be a big sage card with the campaign
/// line; on the new Today the people and "Sıradaki" come first and Hally is one row.
class AskHallyBar extends StatelessWidget {
  const AskHallyBar({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    return Container(
      height: 56,
      padding: const EdgeInsets.fromLTRB(HallySpace.md, 6, 6, 6),
      decoration: BoxDecoration(
        // The assistant's sage: cherry is kept for the main actions.
        color: HallyColors.softOf(HallyModule.assistant, b),
        borderRadius: BorderRadius.circular(HallyRadius.pill),
      ),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              button: true,
              label: l10n.askHally,
              excludeSemantics: true,
              child: HallyPressable(
                key: const Key('today.askHally'),
                borderRadius: HallyRadius.pill,
                onTap: () => context.push('/assistant'),
                child: Row(
                  children: [
                    Icon(HallyIcons.sparkle, color: HallyColors.readableOn(HallyModule.assistant, b), size: 20),
                    const SizedBox(width: HallySpace.sm + 2),
                    Expanded(
                      child: Text(l10n.askHally,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyLarge?.copyWith(color: HallyColors.readableOn(HallyModule.assistant, b), fontWeight: FontWeight.w600)),
                    ),
                  ],
                ),
              ),
            ),
          ),
          // Speak instead of type: opens the assistant already listening.
          Semantics(
            button: true,
            label: l10n.voiceSpeak,
            excludeSemantics: true,
            child: HallyPressable(
              key: const Key('today.askHallyVoice'),
              borderRadius: HallyRadius.pill,
              onTap: () => context.push('/assistant?voice=1'),
              child: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(color: theme.colorScheme.surface, shape: BoxShape.circle),
                child: Icon(HallyIcons.microphone, color: HallyColors.readableOn(HallyModule.assistant, b), size: 22),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Hally's suggestions waiting for approval: a calm sage card (the assistant's colour) with one cherry action.
class _WaitingCard extends StatelessWidget {
  const _WaitingCard({required this.titles, required this.onTap});

  final List<String> titles;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final accent = HallyColors.readableOn(HallyModule.assistant, b);
    return Padding(
      padding: const EdgeInsets.only(top: HallySpace.md),
      child: HallyPressable(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            color: theme.colorScheme.surface,
            borderRadius: BorderRadius.circular(HallyRadius.lg),
            border: Border.all(color: HallyColors.softOf(HallyModule.assistant, b), width: 1.5),
            boxShadow: HallyShadows.soft(b),
          ),
          padding: const EdgeInsets.all(HallySpace.md + 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const HallyIconBadge(icon: HallyIcons.sparkle, color: HallyModule.assistant, size: 40),
                  const SizedBox(width: HallySpace.sm + 4),
                  Expanded(child: Text(l10n.todayWaiting, style: theme.textTheme.titleLarge)),
                  HallyPill(label: '${titles.length}', color: HallyModule.assistant),
                ],
              ),
              const SizedBox(height: HallySpace.sm),
              Text(l10n.todayWaitingBody(titles.length), style: theme.textTheme.bodyMedium),
              const SizedBox(height: HallySpace.sm + 4),
              for (final t in titles.take(3))
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    children: [
                      Icon(HallyIcons.circle, size: 6, color: accent),
                      const SizedBox(width: HallySpace.sm),
                      Expanded(
                        child: Text(t, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: HallySpace.sm),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                decoration: BoxDecoration(color: theme.colorScheme.primary, borderRadius: BorderRadius.circular(HallyRadius.pill)),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(l10n.todayReview, style: TextStyle(color: theme.colorScheme.onPrimary, fontWeight: FontWeight.w700)),
                    const SizedBox(width: 6),
                    Icon(HallyIcons.arrowRight, size: 18, color: theme.colorScheme.onPrimary),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A task row: tap the circle or swipe right to complete (the check animates before the row disappears); tap the row to open it.
class TaskTile extends ConsumerStatefulWidget {
  const TaskTile({super.key, required this.task, required this.familyId, required this.color});

  final TaskItem task;
  final String familyId;
  final Color color;

  @override
  ConsumerState<TaskTile> createState() => _TaskTileState();
}

class _TaskTileState extends ConsumerState<TaskTile> {
  bool _checked = false;
  final _checkKey = GlobalKey();

  Future<void> _complete() async {
    if (_checked) return;
    HallyHaptics.done();
    if (centerOf(_checkKey.currentContext) case final c?) showDoneBurst(context, center: c, color: widget.color);
    setState(() => _checked = true);
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppLocalizations.of(context);
    // The tile is gone once Today refreshes, so the undo action must not depend on this widget's ref.
    final container = ProviderScope.containerOf(context);
    final repo = ref.read(planningRepositoryProvider);
    final familyId = widget.familyId;
    final taskId = widget.task.id;
    try {
      await repo.completeTask(familyId, taskId);
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(
        content: Text('🎉  ${l10n.taskDoneToast}'),
        duration: const Duration(seconds: 4),
        action: SnackBarAction(
          key: const Key('task.undo'),
          label: l10n.taskReopen,
          onPressed: () async {
            try {
              await repo.reopenTask(familyId, taskId);
            } catch (e) {
              messenger.showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
            }
            container.invalidate(todayProvider(familyId));
          },
        ),
      ));
      await Future<void>.delayed(HallyMotion.medium);
      ref.invalidate(todayProvider(familyId));
    } catch (e) {
      if (mounted) setState(() => _checked = false);
      messenger.showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final t = widget.task;
    final done = _checked || t.state == 'Done';
    final time = t.dueAt != null && !t.allDay ? TimeOfDay.fromDateTime(t.dueAt!).format(context) : null;

    return Dismissible(
      key: ValueKey('task.${t.id}'),
      direction: DismissDirection.startToEnd,
      confirmDismiss: (_) async {
        await _complete();
        return false;
      },
      background: Container(
        margin: const EdgeInsets.only(bottom: HallySpace.sm + 2),
        padding: const EdgeInsets.symmetric(horizontal: HallySpace.lg),
        alignment: Alignment.centerLeft,
        decoration: BoxDecoration(gradient: HallyGradients.mintDeep, borderRadius: BorderRadius.circular(HallyRadius.lg)),
        child: Row(
          children: [
            const Icon(HallyIcons.check, color: Colors.white),
            const SizedBox(width: HallySpace.sm),
            Text(l10n.taskSwipeDone, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
          ],
        ),
      ),
      child: AnimatedOpacity(
        opacity: done ? 0.55 : 1,
        duration: HallyMotion.medium,
        child: Card(
          child: InkWell(
            key: ValueKey('task.${t.id}.row'),
            // Tapping the row opens the task; only the circle (or a swipe) completes it, so a stray tap can't tick it off.
            onTap: ref.watch(isCaregiverProvider) ? null : () => showTaskSheet(context, ref, familyId: widget.familyId, task: t),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(HallySpace.md - 10, HallySpace.md - 12, HallySpace.md, HallySpace.md - 12),
              child: Row(
                children: [
                  IconButton(
                    key: ValueKey('task.${t.id}.check'),
                    tooltip: l10n.taskComplete,
                    onPressed: done ? null : _complete,
                    icon: AnimatedContainer(
                      key: _checkKey,
                      duration: HallyMotion.medium,
                      curve: Curves.easeOutBack,
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: done ? HallyColors.accent(widget.color, theme.brightness) : Colors.transparent,
                        border: Border.all(color: HallyColors.accent(widget.color, theme.brightness), width: 2.2),
                      ),
                      child: AnimatedScale(
                        scale: done ? 1 : 0,
                        duration: HallyMotion.medium,
                        curve: Curves.easeOutBack,
                        child: Icon(HallyIcons.check, size: 18, color: theme.colorScheme.surface),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AnimatedDefaultTextStyle(
                          duration: HallyMotion.medium,
                          style: theme.textTheme.titleMedium!.copyWith(
                            decoration: done ? TextDecoration.lineThrough : null,
                            decorationColor: theme.colorScheme.onSurfaceVariant,
                          ),
                          child: Text(t.title),
                        ),
                        if (time != null) ...[
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              Icon(HallyIcons.clock, size: 14, color: theme.colorScheme.onSurfaceVariant),
                              const SizedBox(width: 4),
                              Text(time, style: theme.textTheme.bodySmall),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (t.assigneeUserId != null) ...[
                    AssigneeBadge(familyId: widget.familyId, userId: t.assigneeUserId),
                    const SizedBox(width: HallySpace.sm),
                  ],
                  if (t.childIds.isNotEmpty) ...[
                    ChildBadges(familyId: widget.familyId, childIds: t.childIds),
                    const SizedBox(width: HallySpace.sm),
                  ],
                  Container(
                      width: 4,
                      height: 28,
                      decoration: BoxDecoration(color: HallyColors.softOf(widget.color, theme.brightness), borderRadius: BorderRadius.circular(2))),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Timeline-style event row: time on the left, a coloured rail, then the title.
class TodayEventTile extends ConsumerWidget {
  const TodayEventTile({super.key, required this.event, required this.familyId, required this.last});

  final EventItem event;
  final String familyId;
  final bool last;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final time = event.allDay ? l10n.reviewAllDay : TimeOfDay.fromDateTime(event.startsAt).format(context);
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 58,
            child: Padding(
              padding: const EdgeInsets.only(top: HallySpace.md),
              child:
                  Text(time, style: theme.textTheme.labelLarge?.copyWith(fontSize: 13, color: HallyColors.readableOn(HallyModule.calendar, theme.brightness))),
            ),
          ),
          Column(
            children: [
              const SizedBox(height: HallySpace.md + 2),
              Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: HallyColors.accent(HallyModule.calendar, theme.brightness),
                  border: Border.all(color: HallyColors.softOf(HallyModule.calendar, theme.brightness), width: 3),
                ),
              ),
              Expanded(
                child: Container(width: 2, color: last ? Colors.transparent : HallyColors.softOf(HallyModule.calendar, theme.brightness)),
              ),
            ],
          ),
          const SizedBox(width: HallySpace.sm + 4),
          Expanded(child: TodayEventCard(event: event, familyId: familyId)),
        ],
      ),
    );
  }
}

/// An event's card (title, ride row, children); the row on Today's timeline and in [TodayEventTile].
class TodayEventCard extends ConsumerWidget {
  const TodayEventCard({super.key, required this.event, required this.familyId});

  final EventItem event;
  final String familyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: Key('today.event.${event.id}'),
        onTap: ref.watch(isCaregiverProvider) ? null : () => showEventEditor(context, ref, familyId: familyId, event: event),
        child: Padding(
          padding: const EdgeInsets.all(HallySpace.md),
          child: Row(
            children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(event.title, style: theme.textTheme.titleMedium),
                  if (!event.allDay && event.childIds.isNotEmpty)
                    EventRideRow(familyId: familyId, eventId: event.id, day: DateUtils.dateOnly(event.startsAt)),
                ]),
              ),
              if (event.childIds.isNotEmpty) ...[
                ChildBadges(familyId: familyId, childIds: event.childIds),
                const SizedBox(width: HallySpace.sm),
              ],
              const HallyIconBadge(icon: HallyIcons.calendarBlank, color: HallyModule.calendar, size: 34),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Senin kısayolların" with an "Düzenle" link to Profile → Bugün ekranım.
class TodayFocusShortcuts extends StatelessWidget {
  const TodayFocusShortcuts({super.key, required this.areas, required this.familyId});

  final List<FocusArea> areas;
  final String familyId;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Column(
      key: const Key('today.shortcuts'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(l10n.focusShortcutsTitle, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            const Spacer(),
            TextButton(
              key: const Key('today.shortcuts.edit'),
              style: TextButton.styleFrom(minimumSize: const Size(0, 36), visualDensity: VisualDensity.compact),
              onPressed: () => context.push('/today-focus'),
              child: Text(l10n.focusEdit),
            ),
          ],
        ),
        FocusShortcutRow(areas: areas, familyId: familyId),
      ],
    );
  }
}

/// Once, for parents who were here before the wizard (or joined by invite): "Bugün ekranını sana göre ayarla".
class _SetupPromptCard extends ConsumerWidget {
  const _SetupPromptCard({required this.familyId});

  final String familyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    return Padding(
      padding: const EdgeInsets.only(bottom: HallySpace.md),
      child: HallyPressable(
        key: const Key('today.setupPrompt'),
        onTap: () => context.push('/setup?familyId=$familyId'),
        child: Container(
          padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.md, HallySpace.xs, HallySpace.md),
          decoration: BoxDecoration(
            color: HallyColors.softOf(HallyColors.cherry, brightness),
            borderRadius: BorderRadius.circular(HallyRadius.lg),
          ),
          child: Row(
            children: [
              Icon(HallyIcons.sparkle, size: 26, color: HallyColors.readableOn(HallyColors.cherry, brightness)),
              const SizedBox(width: HallySpace.sm + 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l10n.setupPromptTitle, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text(l10n.setupPromptBody, style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
              IconButton(
                key: const Key('today.setupPrompt.close'),
                tooltip: l10n.setupPromptClose,
                icon: const Icon(HallyIcons.x),
                onPressed: () async {
                  try {
                    await ref.read(focusRepositoryProvider).set(familyId, const []);
                  } catch (_) {
                    return;
                  }
                  ref.invalidate(focusProvider(familyId));
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Günün akışı" (v4): overdue tasks first (warm orange), then all-day and timed events and tasks in time order, then
/// "Gün içinde": tasks without a time and the children's cherry chores. One rail; the dot says what it is: event
/// lavender, task sage, late orange.
class TodayFlow extends StatelessWidget {
  const TodayFlow({super.key, required this.familyId, required this.data, required this.chores, this.now});

  final String familyId;
  final TodayData data;
  final List<ChoreToday> chores;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final today = DateUtils.dateOnly(now ?? DateTime.now());
    String clock(DateTime t) => TimeOfDay.fromDateTime(t).format(context);
    String lateLabel(TaskItem t) {
      final due = t.dueAt;
      if (due == null) return '';
      final day = DateUtils.dateOnly(due);
      if (day == today.subtract(const Duration(days: 1))) return l10n.flowYesterday;
      return DateFormat('d MMM', Localizations.localeOf(context).toLanguageTag()).format(due);
    }

    final timed = <(DateTime, String, Color, Widget)>[
      for (final e in data.events)
        (
          e.allDay ? today : e.startsAt,
          e.allDay ? l10n.reviewAllDay : clock(e.startsAt),
          HallyModule.calendar,
          TodayEventCard(key: ValueKey('flow.event.${e.id}'), event: e, familyId: familyId),
        ),
      for (final t in data.dueToday)
        if (t.dueAt != null && !t.allDay) (t.dueAt!, clock(t.dueAt!), HallyModule.tasks, TaskTile(task: t, familyId: familyId, color: HallyColors.mint)),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    final later = [
      for (final t in data.dueToday)
        if (t.dueAt == null || t.allDay) TaskTile(task: t, familyId: familyId, color: HallyColors.mint) as Widget,
      for (final c in chores.where((c) => !c.done)) CherryChoreTile(familyId: familyId, item: c),
      for (final c in chores.where((c) => c.done)) CherryChoreTile(familyId: familyId, item: c),
    ];
    final rows = <(String, Color, Widget)>[
      for (final t in data.overdue) (lateLabel(t), HallyColors.apricot, TaskTile(task: t, familyId: familyId, color: HallyColors.apricot)),
      for (final r in timed) (r.$2, r.$3, r.$4),
    ];
    final total = rows.length + later.length;
    var n = 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final r in rows) HallyEntrance(index: n, child: _FlowRow(time: r.$1, color: r.$2, first: n++ == 0, last: n == total, child: r.$3)),
        if (later.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(_FlowRow.railLeft, HallySpace.sm, 0, HallySpace.xs),
            child: Text(upperCaseFor(l10n.flowLater, Localizations.localeOf(context)),
                style: Theme.of(context).textTheme.labelSmall?.copyWith(letterSpacing: 1, fontWeight: FontWeight.w800, color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ),
          for (final w in later) HallyEntrance(index: n, child: _FlowRow(time: '', color: HallyModule.tasks, first: n++ == 0, last: n == total, child: w)),
        ],
      ],
    );
  }
}

/// One timeline row: time on the left, the rail with its dot, then the card.
class _FlowRow extends StatelessWidget {
  const _FlowRow({required this.time, required this.color, required this.first, required this.last, required this.child});

  static const timeWidth = 46.0;
  static const railLeft = timeWidth + 26 + HallySpace.xs;

  final String time;
  final Color color;
  final bool first;
  final bool last;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final b = theme.brightness;
    final line = b == Brightness.dark ? HallyColors.lineDark : HallyColors.line;
    final late = color == HallyColors.apricot;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: timeWidth,
            child: Padding(
              padding: const EdgeInsets.only(top: HallySpace.md + 2),
              child: Text(time,
                  textAlign: TextAlign.right,
                  maxLines: 2,
                  style: theme.textTheme.labelLarge?.copyWith(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: late ? HallyColors.accent(HallyColors.error, b) : theme.colorScheme.onSurfaceVariant)),
            ),
          ),
          SizedBox(
            width: 26,
            child: Column(children: [
              Container(width: 2, height: HallySpace.md + 4, color: first ? Colors.transparent : line),
              Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: HallyColors.accent(color, b),
                  border: Border.all(color: theme.scaffoldBackgroundColor, width: 2),
                ),
              ),
              Expanded(child: Container(width: 2, color: last ? Colors.transparent : line)),
            ]),
          ),
          const SizedBox(width: HallySpace.xs),
          Expanded(child: child),
        ],
      ),
    );
  }
}

/// Module cards on a parent's Today: only for the areas they chose (nothing when they chose none), in the order they
/// chose them, three at most; the rest stay on their own tabs. Items waiting for a yes are not here: they are on the
/// shelf whatever the areas.
List<Widget> todayModuleCards(WidgetRef ref, String familyId, FocusSettings? focus) {
  if (focus == null || focus.areas.isEmpty) return const [];
  final cards = <Widget>[
    for (final a in focus.areas)
      ...switch (a) {
        FocusArea.school => [TodayBagCards(familyId: familyId), PrepTodayCard(familyId: familyId)],
        FocusArea.teamwork => [TomorrowRidesCard(familyId: familyId), ParentHandoffCards(familyId: familyId), SpecialDayTodayCard(familyId: familyId)],
        FocusArea.cherries => [ParentAllowanceCard(familyId: familyId), FamilyGoalCard(familyId: familyId)],
        _ => const <Widget>[],
      },
  ];
  return [for (final c in cards.take(3)) KeyedSubtree(key: Key('today.module.${cards.indexOf(c)}'), child: c)];
}
