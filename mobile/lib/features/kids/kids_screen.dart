import '../baby/baby_day.dart' show BabyDayCard;
import '../baby/diaper.dart' show diaperStatusProvider;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/auth_repository.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../care/departure_screens.dart';
import '../expecting/pregnancy.dart';
import '../expecting/pregnancy_screens.dart' show PregnancyWeeksScreen;
import '../elder/elder.dart';
import '../elder/elder_screens.dart';
import '../family/children.dart';
import '../family/family_repository.dart';
import '../insights/insights_repository.dart';
import '../sleep/sleep_screen.dart';
import '../exams/exam_screens.dart' show examCountdown;
import '../exams/exams.dart';
import '../school/school.dart';
import '../profile/profile_screen.dart';
import '../../core/locale/units.dart';
import 'child_day_card.dart';
import 'package:hally/core/design/icons.dart';

/// The child picked on the Kids tab. Null means "the first child".
final kidsSelectedProvider = StateProvider<String?>((ref) => null);

/// Opens [childId]'s page on the Kids tab. A "Yakınım" or "Bebeğimiz" profile picked in the switcher takes over that
/// tab, so it switches back to the children's profile first; otherwise the tap would land on the relative's page.
void openChildPage(BuildContext context, WidgetRef ref, String childId) {
  if (ref.read(careProfileProvider).elderId != null) ref.read(careProfileProvider.notifier).select(null);
  ref.read(kidsSelectedProvider.notifier).state = childId;
  context.go('/kids');
}

/// The trackers a child can have, grouped on the Kids tab.
enum Tracker { study, exams, timetable, habits, stars, screenTime, sleep, feeding, diaper, medications, health }

/// Which trackers fit a child's age. Unknown age shows everything; hidden ones stay one tap away under "More".
/// Ages come from the birth year only, so they are approximate on purpose.
Set<Tracker> trackersForAge(int? age) {
  if (age == null) return Tracker.values.toSet();
  return {
    Tracker.sleep,
    Tracker.medications,
    Tracker.health,
    Tracker.habits,
    if (age <= 3) Tracker.feeding,
    if (age <= 3) Tracker.diaper,
    if (age >= 2) Tracker.screenTime,
    if (age >= 3) Tracker.stars,
    if (age >= 5) Tracker.study,
    if (age >= 6) Tracker.exams,
    if (age >= 6) Tracker.timetable,
  };
}

int? childAge(ChildProfile c, DateTime now) => c.birthYear == null ? null : math.max(0, now.year - c.birthYear!);

/// Kids tab: pick a child, see their day at a glance, open any tracker. Everything that belongs to one
/// child lives here; adult chores live on the Family tab.
class KidsScreen extends ConsumerWidget {
  const KidsScreen({super.key, this.now});

  /// Injected in tests.
  final DateTime? now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());
    // A relative's profile: the second tab is their page.
    if (ref.watch(activeElderProvider(familyId)) != null) return const ElderProfileScreen(asTab: true);
    // "Bebeğimiz": the second tab is week by week.
    if (ref.watch(activePregnancyProvider(familyId)) case final p?) return PregnancyWeeksScreen(familyId: familyId, pregnancyId: p.id, asTab: true);
    final family = ref.watch(familyProvider(familyId));

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.tabKids),
        actions: const [ProfileButton(), SizedBox(width: HallySpace.sm)],
      ),
      body: family.when(
        loading: () => const HallyLoading(),
        error: (e, _) => HallyErrorState(error: e, onRetry: () => ref.invalidate(familyProvider(familyId))),
        data: (f) {
          if (f.children.isEmpty) {
            return Padding(
              padding: const EdgeInsets.all(HallySpace.lg),
              child: HallyEmptyState(
                icon: HallyIcons.baby,
                color: HallyModule.kids,
                title: l10n.kidsEmptyTitle,
                body: l10n.childAddBody,
                action: ref.watch(isCaregiverProvider)
                    ? null
                    : FilledButton.icon(
                        key: const Key('kids.addFirst'),
                        icon: const Icon(HallyIcons.plus),
                        label: Text(l10n.childAdd),
                        onPressed: () => showChildSheet(context, ref, familyId: f.id, siblings: f.children),
                      ),
              ),
            );
          }
          final selectedId = ref.watch(kidsSelectedProvider);
          final child = f.children.where((c) => c.id == selectedId).firstOrNull ?? f.children.first;
          return RefreshIndicator(
            onRefresh: () async {
              ref.invalidate(childInsightsProvider);
              ref.invalidate(familyProvider(familyId));
              await ref.read(familyProvider(familyId).future);
            },
            child: ListView(
              padding: const EdgeInsets.fromLTRB(HallySpace.md, 0, HallySpace.md, 120),
              children: [
                _ChildSwitcher(family: f, selected: child, now: now ?? DateTime.now()),
                const SizedBox(height: HallySpace.xs),
                _ChildDay(familyId: f.id, child: child, siblings: f.children, now: now ?? DateTime.now()),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// The children as their own pastel cards with today's ring; the picked one is wider and outlined.
class _ChildSwitcher extends ConsumerWidget {
  const _ChildSwitcher({required this.family, required this.selected, required this.now});

  final FamilyDetails family;
  final ChildProfile selected;
  final DateTime now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final single = family.children.length == 1;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      clipBehavior: Clip.none,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final c in family.children)
              Padding(
                padding: const EdgeInsets.only(right: HallySpace.sm),
                child: ChildDayCard(
                  key: Key('kids.child.${c.id}'),
                  familyId: family.id,
                  child: c,
                  selected: c.id == selected.id,
                  width: single ? 220 : (c.id == selected.id ? 170 : 144),
                  subtitle: childAge(c, now) == null ? null : l10n.kidsAge(childAge(c, now)!),
                  onTap: () => ref.read(kidsSelectedProvider.notifier).state = c.id,
                ),
              ),
            if (!ref.watch(isCaregiverProvider))
              Tooltip(
                message: l10n.childAdd,
                child: HallyPressable(
                  key: const Key('kids.add'),
                  onTap: () => showChildSheet(context, ref, familyId: family.id, siblings: family.children),
                  child: Container(
                    width: 52,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(HallyRadius.lg + 4),
                      border: Border.all(color: theme.colorScheme.outlineVariant, width: 1.5),
                    ),
                    child: Icon(HallyIcons.plus, color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ChildDay extends ConsumerStatefulWidget {
  const _ChildDay({required this.familyId, required this.child, required this.siblings, required this.now});

  final String familyId;
  final ChildProfile child;
  final List<ChildProfile> siblings;
  final DateTime now;

  @override
  ConsumerState<_ChildDay> createState() => _ChildDayState();
}

class _ChildDayState extends ConsumerState<_ChildDay> {
  bool _showMore = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final lang = langOf(context);
    String dur(int m) => formatSleepMinutes(m, lang: lang);
    final c = widget.child;
    final day = insightsDay(widget.now);
    final data = ref.watch(childInsightsProvider((widget.familyId, c.id, day, day))).value;
    final today = data?.days.lastOrNull;
    final age = childAge(c, widget.now);
    // A caregiver without health permission doesn't get the health card at all; a relative needs it for medicines too.
    bool allowed(Tracker t) => switch (t) {
          Tracker.health => ref.watch(canSeeHealthProvider),
          Tracker.medications => ref.watch(canSeeMedicinesProvider),
          _ => true,
        };
    final fits = trackersForAge(age).where(allowed).toSet();

    final nextExam = (ref.watch(examsProvider(widget.familyId)).value ?? const <Exam>[]).where((e) => e.childId == c.id && e.upcoming).firstOrNull;

    final bag = ref.watch(schoolProvider(widget.familyId)).value?.bagOf(c.id);

    _TileData tile(Tracker t) => switch (t) {
          Tracker.study => _TileData(t, HallyIcons.bookOpen, HallyModule.study, l10n.studyTitle, '/study?child=${c.id}',
              value: today == null ? null : dur(today.studyMinutes),
              progress: data?.studyGoalMinutes == null || today == null ? null : today.studyMinutes / data!.studyGoalMinutes!),
          Tracker.exams => _TileData(t, HallyIcons.notePencil, HallyModule.study, l10n.examsTitle, '/exams?child=${c.id}',
              value: nextExam == null ? null : examCountdown(l10n, nextExam.daysLeft), note: nextExam?.subject),
          Tracker.timetable => _TileData(t, HallyIcons.backpack, HallyModule.study, l10n.timetableTitle, '/timetable?child=${c.id}',
              value: bag == null || bag.items.isEmpty ? null : '${bag.packedCount}/${bag.items.length}', note: bag == null ? null : l10n.timetableTileBag),
          Tracker.habits => _TileData(t, HallyIcons.fire, HallyModule.habits, l10n.habitsTitle, '/habits',
              value: data == null || data.habits.isEmpty ? null : l10n.kidsStreakDays(data.habits.map((h) => h.streak).reduce(math.max)),
              note: today == null || today.habitsScheduled == 0 ? null : l10n.kidsDoneOf(today.habitsDone, today.habitsScheduled)),
          Tracker.stars =>
            _TileData(t, HallyIcons.star, HallyModule.rewards, l10n.pointsTitle, '/stars', value: data == null ? null : '${data.starBalance}'),
          Tracker.screenTime => _TileData(t, HallyIcons.deviceMobile, HallyModule.screenTime, l10n.screenTimeTitle, '/screen-time?child=${c.id}',
              value: today == null ? null : dur(today.screenMinutes),
              progress: data?.screenGoalMinutes == null || today == null ? null : today.screenMinutes / data!.screenGoalMinutes!,
              overIsBad: true),
          Tracker.sleep => _TileData(t, HallyIcons.moon, HallyModule.sleep, l10n.sleepTitle, '/sleep?child=${c.id}',
              value: today == null || today.sleepMinutes == 0 ? null : dur(today.sleepMinutes)),
          Tracker.feeding => _TileData(t, HallyIcons.baby, HallyModule.feeding, l10n.feedingTitle, '/feeding',
              value: today == null || today.feeds == 0 ? null : l10n.kidsFeeds(today.feeds)),
          Tracker.diaper => _TileData(t, HallyIcons.baby, HallyModule.diaper, l10n.diaperTitle, '/diaper?child=${c.id}',
              value: switch (ref.watch(diaperStatusProvider(widget.familyId)).value?[c.id]?.today) {
                final n? when n > 0 => l10n.diaperToday(n),
                _ => null,
              }),
          Tracker.medications => _TileData(t, HallyIcons.pill, HallyModule.medications, l10n.medicationsTitle, '/medications',
              value: today == null || today.doses == 0 ? null : l10n.kidsDoses(today.doses)),
          Tracker.health => _TileData(t, HallyIcons.firstAidKit, HallyModule.health, l10n.healthTitle, '/health',
              note: data == null
                  ? null
                  : data.health.vaccinesOverdue > 0
                      ? l10n.kidsVaccinesOverdue(data.health.vaccinesOverdue)
                      : data.health.vaccinesDueSoon > 0
                          ? l10n.kidsVaccinesSoon(data.health.vaccinesDueSoon)
                          : null,
              warn: (data?.health.vaccinesOverdue ?? 0) > 0),
        };

    const growth = [Tracker.study, Tracker.exams, Tracker.timetable, Tracker.habits, Tracker.stars, Tracker.screenTime];
    const care = [Tracker.sleep, Tracker.feeding, Tracker.diaper, Tracker.medications, Tracker.health];
    // Babies and toddlers: care first.
    final careFirst = age != null && age <= 3;
    final groups = [
      (
        l10n.kidsGrowth,
        [
          for (final t in growth)
            if (fits.contains(t)) tile(t)
        ]
      ),
      (
        l10n.kidsCare,
        [
          for (final t in care)
            if (fits.contains(t)) tile(t)
        ]
      ),
    ];
    final ordered = careFirst ? groups.reversed.toList() : groups;
    final more = [
      for (final t in Tracker.values)
        if (!fits.contains(t) && allowed(t)) tile(t),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Actions(
          child: c,
          onInsights: () => context.push('/child/${c.id}/insights'),
          onPhone: ref.watch(isCaregiverProvider) ? null : () => context.push('/family/${widget.familyId}/child/${c.id}/phone'),
          onAllowance: ref.watch(isCaregiverProvider)
              ? null
              : () => context.push('/allowance/${c.id}?familyId=${widget.familyId}&name=${Uri.encodeQueryComponent(c.firstName)}'),
          onEdit: ref.watch(isCaregiverProvider) ? null : () => showChildSheet(context, ref, familyId: widget.familyId, child: c, siblings: widget.siblings),
        ),
        if (c.isBaby(widget.now)) BabyDayCard(familyId: widget.familyId, child: c, now: widget.now),
        ChildNotesTile(familyId: widget.familyId, childId: c.id),
        for (final (title, tiles) in ordered)
          if (tiles.isNotEmpty) ...[
            HallySectionHeader(title: title),
            _TrackerList(tiles: tiles),
          ],
        if (more.isNotEmpty) ...[
          const SizedBox(height: HallySpace.sm),
          TextButton.icon(
            key: const Key('kids.more'),
            onPressed: () => setState(() => _showMore = !_showMore),
            icon: Icon(_showMore ? HallyIcons.caretUp : HallyIcons.caretDown),
            label: Text(l10n.kidsMoreTrackers(more.length)),
          ),
          if (_showMore) _TrackerList(tiles: more),
        ],
      ],
    );
  }
}

class _TileData {
  const _TileData(this.tracker, this.icon, this.color, this.title, this.route,
      {this.value, this.note, this.progress, this.overIsBad = false, this.warn = false});

  final Tracker tracker;
  final IconData icon;
  final Color color;
  final String title;
  final String route;
  final String? value;
  final String? note;
  final double? progress;
  final bool overIsBad;
  final bool warn;
}

/// Edit, Harçlık, child phone and insights for the picked child, right under the cards.
class _Actions extends StatelessWidget {
  const _Actions({required this.child, required this.onInsights, required this.onEdit, this.onPhone, this.onAllowance});

  final ChildProfile child;
  final VoidCallback onInsights;

  /// Null for caregivers: editing a child is for parents.
  final VoidCallback? onEdit;

  /// Pair the child's own phone (child mode). Null for caregivers.
  final VoidCallback? onPhone;

  /// Harçlık (parents only).
  final VoidCallback? onAllowance;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        if (onEdit != null)
          IconButton(key: const Key('kids.edit'), tooltip: l10n.insightsEditChild, onPressed: onEdit, icon: const Icon(HallyIcons.pencilSimple, size: 20)),
        if (onAllowance != null)
          IconButton(key: const Key('kids.allowance'), tooltip: l10n.allowanceTitle, onPressed: onAllowance, icon: const Icon(HallyIcons.piggyBank, size: 20)),
        if (onPhone != null)
          IconButton(key: const Key('kids.phone'), tooltip: l10n.childPhoneConnect, onPressed: onPhone, icon: const Icon(HallyIcons.deviceMobile, size: 20)),
        IconButton(key: const Key('kids.insights'), tooltip: l10n.insightsTitle, onPressed: onInsights, icon: const Icon(HallyIcons.chartLineUp, size: 22)),
      ],
    );
  }
}

/// The trackers as one card of even rows: pastel icon badge, name, note, value on the right.
class _TrackerList extends StatelessWidget {
  const _TrackerList({required this.tiles});

  final List<_TileData> tiles;

  @override
  Widget build(BuildContext context) => HallyListCard(
        children: [
          for (final t in tiles)
            HallyModuleRow(
              key: Key('kids.tile.${t.tracker.name}'),
              icon: t.icon,
              color: t.color,
              title: t.title,
              subtitle: t.note,
              value: t.value,
              warn: t.warn || (t.overIsBad && (t.progress ?? 0) > 1),
              onTap: () => context.push(t.route),
            ),
        ],
      );
}
