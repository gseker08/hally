import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_error_text.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../expecting/pregnancy.dart';
import '../expecting/pregnancy_screens.dart' show showPregnancySheet;
import '../family/children.dart';
import '../family/family_repository.dart';
import '../home/today_screen.dart' show TaskTile, TodayEventTile;
import '../medications/medications_repository.dart';
import '../medications/medications_screen.dart' show medicationStatus;
import '../messages/chats_screen.dart' show ChatsButton;
import '../notifications/notifications_screen.dart' show NotificationBell;
import '../planning/planning_repository.dart';
import '../profile/profile_screen.dart' show ProfileButton;
import '../setup/focus.dart';
import '../shopping/elder_needs_card.dart';
import '../setup/setup_wizard.dart' show FocusShortcutRow;
import 'elder.dart';
import '../easy_mode/easy_mood.dart' show easyMoodEmoji, easyMoodLabel;
import 'elder_alerts.dart';
import 'elder_care_repository.dart';
import 'package:hally/core/design/icons.dart';

/// "Çocuklar ▾" / "Annem ▾" at the top of Today: opens "Kimin gününe bakıyorsun?". Hidden when there is nothing to
/// switch between.
class CareProfilePill extends ConsumerWidget {
  const CareProfilePill({super.key, required this.familyId});

  final String familyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final family = ref.watch(familyProvider(familyId)).value;
    if (family == null || !showsCareSwitcher(family, ref.watch(pregnancyProfilesProvider(familyId)).length)) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final elder = ref.watch(activeElderProvider(familyId));
    final pregnancy = ref.watch(activePregnancyProvider(familyId));
    final kids = family.children;
    return Semantics(
      button: true,
      label: l10n.careProfileTitle,
      child: InkWell(
        key: const Key('careProfile.pill'),
        borderRadius: BorderRadius.circular(HallyRadius.pill),
        onTap: () => showCareProfileSheet(context, ref, familyId: familyId),
        child: Container(
          padding: const EdgeInsets.fromLTRB(5, 5, 10, 5),
          decoration: BoxDecoration(
            color: theme.colorScheme.surface,
            borderRadius: BorderRadius.circular(HallyRadius.pill),
            border: Border.all(color: theme.colorScheme.outlineVariant, width: 1.5),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (pregnancy != null)
                const HallyIconBadge(icon: HallyIcons.babyCarriage, color: HallyModule.health, size: 28)
              else if (elder != null)
                ChildBadge(child: elder, size: 28)
              else
                SizedBox(
                  width: 28 + (kids.take(2).length - 1).clamp(0, 1) * 16,
                  height: 28,
                  child: Stack(children: [
                    for (final (i, k) in kids.take(2).indexed) Positioned(left: i * 16.0, child: ChildBadge(child: k, size: 28)),
                  ]),
                ),
              const SizedBox(width: HallySpace.sm),
              Flexible(
                child: Text(pregnancy != null ? pregnancyName(l10n, pregnancy) : elder != null ? elderName(l10n, elder) : l10n.careProfileKids,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              ),
              const SizedBox(width: 2),
              Icon(HallyIcons.caretDown, size: 20, color: theme.colorScheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> showCareProfileSheet(BuildContext context, WidgetRef ref, {required String familyId}) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _CareProfileSheet(familyId: familyId),
    );

class _CareProfileSheet extends ConsumerWidget {
  const _CareProfileSheet({required this.familyId});

  final String familyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final family = ref.watch(familyProvider(familyId)).value;
    if (family == null) return const SizedBox(height: 200, child: HallyLoading());
    final active = ref.watch(activeElderProvider(familyId));
    final pregnancy = ref.watch(activePregnancyProvider(familyId));
    final pregnancies = ref.watch(pregnancyProfilesProvider(familyId));
    final profile = ref.watch(careProfileProvider);
    void pick(String? id) {
      ref.read(careProfileProvider.notifier).select(id);
      Navigator.of(context).pop();
    }

    Widget option(
            {required Key key, required Widget avatar, required String title, required String subtitle, required bool selected, required VoidCallback onTap}) =>
        ListTile(
          key: key,
          contentPadding: const EdgeInsets.symmetric(horizontal: HallySpace.xs),
          leading: avatar,
          title: Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          subtitle: Text(subtitle),
          trailing: Icon(selected ? HallyIcons.radioButton : HallyIcons.circle, color: selected ? theme.colorScheme.primary : theme.colorScheme.outline),
          onTap: onTap,
        );

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(HallySpace.md + 4, 0, HallySpace.md + 4, HallySpace.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.careProfileTitle, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: HallySpace.sm),
            for (final p in pregnancies)
              option(
                key: Key('careProfile.pregnancy.${p.id}'),
                avatar: const HallyIconBadge(icon: HallyIcons.babyCarriage, color: HallyModule.health, size: 44),
                title: pregnancyName(l10n, p),
                subtitle: l10n.pregnancyProfileLine(p.week ?? 0, p.daysLeft < 0 ? 0 : p.daysLeft),
                selected: pregnancy?.id == p.id,
                onTap: () => pick(p.id),
              ),
            if (family.children.isNotEmpty)
              option(
                key: const Key('careProfile.kids'),
                avatar: const HallyIconBadge(icon: HallyIcons.baby, color: HallyModule.kids, size: 44),
                title: l10n.careProfileKids,
                subtitle: family.children.map((c) => c.firstName).join(', '),
                selected: active == null && pregnancy == null,
                onTap: () => pick(null),
              ),
            for (final e in family.elders)
              option(
                key: Key('careProfile.elder.${e.id}'),
                avatar: ChildBadge(child: e, size: 44),
                title: elderName(l10n, e),
                subtitle: e.firstName,
                selected: active?.id == e.id,
                onTap: () => pick(e.id),
              ),
            const SizedBox(height: HallySpace.sm),
            Card(
              margin: EdgeInsets.zero,
              child: SwitchListTile(
                key: const Key('careProfile.remember'),
                value: profile.remember,
                onChanged: (v) => ref.read(careProfileProvider.notifier).setRemember(v),
                title: Text(l10n.careProfileRemember),
                subtitle: Text(l10n.careProfileRememberBody),
              ),
            ),
            if (!ref.watch(isCaregiverProvider) && family.elders.length < 4) ...[
              const SizedBox(height: HallySpace.sm),
              TextButton.icon(
                key: const Key('careProfile.addElder'),
                onPressed: () async {
                  Navigator.of(context).pop();
                  await showElderSheet(context, ref, familyId: familyId);
                },
                icon: const Icon(HallyIcons.plus),
                label: Text(l10n.elderAdd),
              ),
            ],
            if (!ref.watch(isCaregiverProvider) && ref.watch(myPregnancyProvider(familyId)) == null)
              TextButton.icon(
                key: const Key('careProfile.addPregnancy'),
                onPressed: () async {
                  Navigator.of(context).pop();
                  await showPregnancySheet(context, ref, familyId: familyId);
                },
                icon: const Icon(HallyIcons.babyCarriage),
                label: Text(l10n.pregnancyAdd),
              ),
            if (!ref.watch(isCaregiverProvider))
              TextButton.icon(
                key: const Key('careProfile.manage'),
                onPressed: () {
                  Navigator.of(context).pop();
                  context.push('/care-people');
                },
                icon: const Icon(HallyIcons.usersThree),
                label: Text(l10n.carePeopleTitle),
              ),
          ],
        ),
      ),
    );
  }
}

/// On the children's Today: one line per relative ("Annem · Geç ›") so their day is one tap away.
class ElderStatusStrip extends ConsumerWidget {
  const ElderStatusStrip({super.key, required this.familyId});

  final String familyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final family = ref.watch(familyProvider(familyId)).value;
    if (family == null || family.elders.isEmpty || ref.watch(activeElderProvider(familyId)) != null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    // Null while the list loads: "Henüz ilaç eklenmedi" only once it is known that there are none.
    final meds = ref.watch(medicationsProvider(familyId)).value;
    // Today's "Bugün nasılsın?" answer, for adults allowed to see it (the server leaves it out otherwise).
    final moods = {
      for (final st in ref.watch(elderStatusProvider(familyId)).value ?? const <ElderStatus>[])
        if (st.mood != null) st.personId: st,
    };
    // Without the permission the server sends no medicines, which is not the same as having none.
    final seesMeds = ref.watch(canSeeMedicinesProvider);
    String line(ChildProfile e) {
      final st = moods[e.id];
      final label = st == null ? null : (st.mood == 'Unwell' ? l10n.moodUnwell : easyMoodLabel(l10n, st.mood!));
      return [
        if (st != null) '${easyMoodEmoji(st.mood!)} $label',
        if (seesMeds && meds != null) _medsLine(context, l10n, meds.where((m) => m.childId == e.id && m.active).toList()),
      ].join(' · ');
    }

    return Column(
      children: [
        for (final e in family.elders)
          Card(
            key: Key('elderStrip.${e.id}'),
            margin: const EdgeInsets.only(top: HallySpace.sm),
            child: ListTile(
              dense: true,
              leading: ChildBadge(child: e, size: 30),
              title: Text(elderName(l10n, e), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              subtitle: line(e).isEmpty ? null : Text(line(e)),
              trailing: Text(l10n.careProfileSwitch, style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.primary)),
              onTap: () => ref.read(careProfileProvider.notifier).select(e.id),
            ),
          ),
      ],
    );
  }
}

String _medsLine(BuildContext context, AppLocalizations l10n, List<Medication> meds) {
  if (meds.isEmpty) return l10n.elderNoMeds;
  final last = meds.map((m) => m.lastDose?.givenAt).whereType<DateTime>().fold<DateTime?>(null, (a, b) => a == null || b.isAfter(a) ? b : a);
  return last == null ? l10n.elderMedsCount(meds.length) : l10n.elderLastDose(TimeOfDay.fromDateTime(last).format(context));
}

/// Today when a relative's profile is chosen: their medicines and what is tagged with them, plus whole-family items.
class ElderTodayScreen extends ConsumerWidget {
  const ElderTodayScreen({super.key, required this.familyId, required this.elder});

  final String familyId;
  final ChildProfile elder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final ink = theme.colorScheme.onSurface;
    final today = ref.watch(todayProvider(familyId));
    final meds = (ref.watch(medicationsProvider(familyId)).value ?? const <Medication>[]).where((m) => m.childId == elder.id && m.active).toList();
    final caregiver = ref.watch(isCaregiverProvider);
    final focus = caregiver ? null : ref.watch(focusProvider(familyId)).value;
    final chosen = focus?.areas.where((a) => a.isElder).toList() ?? const <FocusArea>[];
    final areas = chosen.isEmpty ? const [FocusArea.elderDaily, FocusArea.elderHealth] : chosen;
    final locale = Localizations.localeOf(context);
    final date = DateFormat.MMMMEEEEd(locale.toLanguageTag()).format(DateTime.now());
    final name = elderName(l10n, elder);
    final seesMeds = ref.watch(canSeeMedicinesProvider);

    final d = today.value;
    final tasks = d == null ? const <TaskItem>[] : filterForProfile(ref, familyId, [...d.overdue, ...d.dueToday], (t) => t.childIds);
    final events = d == null ? const <EventItem>[] : filterForProfile(ref, familyId, d.events, (e) => e.childIds);

    return Scaffold(
      body: RefreshIndicator(
        onRefresh: () {
          ref.invalidate(medicationsProvider(familyId));
          return ref.refresh(todayProvider(familyId).future);
        },
        child: ListView(
          key: const Key('elderToday'),
          padding: const EdgeInsets.fromLTRB(HallySpace.md + 4, 0, HallySpace.md, 120),
          children: [
            SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.only(top: HallySpace.sm),
                child: Row(
                  children: [
                    Expanded(child: Align(alignment: Alignment.centerLeft, child: CareProfilePill(familyId: familyId))),
                    ChatsButton(color: ink),
                    NotificationBell(color: ink),
                    const SizedBox(width: HallySpace.xs),
                    const ProfileButton(),
                  ],
                ),
              ),
            ),
            const SizedBox(height: HallySpace.md),
            Text(date, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 2),
            Text(l10n.elderTodayTitle(name), style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700, height: 1.1)),
            ElderAlertsCard(familyId: familyId, personId: elder.id),
            if (!caregiver) ElderNeedsCard(familyId: familyId, personId: elder.id),
            const SizedBox(height: HallySpace.md),
            if (!caregiver) ...[
              Text(l10n.focusShortcutsTitle, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: HallySpace.sm),
              FocusShortcutRow(areas: areas, familyId: familyId),
              const SizedBox(height: HallySpace.md - 4),
            ],
            Row(
              children: [
                if (seesMeds) ...[
                  Expanded(
                      child: _Tile(
                          key: const Key('elderToday.meds'),
                          value: '${meds.fold<int>(0, (n, m) => n + m.dosesLast24h)}',
                          label: l10n.elderTileDoses,
                          color: HallyModule.medications,
                          onTap: () => _openMeds(context, ref))),
                  const SizedBox(width: HallySpace.sm + 2),
                ],
                Expanded(
                    child: _Tile(value: '${events.length}', label: l10n.todayTileEvents, color: HallyModule.calendar, onTap: () => context.go('/calendar'))),
                const SizedBox(width: HallySpace.sm + 2),
                Expanded(child: _Tile(value: '${tasks.length}', label: l10n.todayTileTasks, color: HallyModule.tasks, onTap: () => context.push('/tasks'))),
              ],
            ),
            if (seesMeds) HallySectionHeader(title: l10n.elderMedsToday, color: HallyModule.medications, count: meds.isEmpty ? null : meds.length),
            if (!seesMeds)
              const SizedBox.shrink()
            else if (meds.isEmpty)
              Card(
                child: ListTile(
                  leading: const HallyIconBadge(icon: HallyIcons.pill, color: HallyModule.medications, size: 36),
                  title: Text(l10n.elderNoMeds),
                  trailing: caregiver ? null : Text(l10n.medicationAdd, style: TextStyle(color: theme.colorScheme.primary, fontWeight: FontWeight.w700)),
                  onTap: () => _openMeds(context, ref),
                ),
              )
            else
              Card(
                child: Column(children: [
                  for (final m in meds)
                    ListTile(
                      key: Key('elderToday.med.${m.id}'),
                      leading: const HallyIconBadge(icon: HallyIcons.pill, color: HallyModule.medications, size: 36),
                      title: Text([m.name, if (m.dose != null) m.dose!].join(' · ')),
                      subtitle: _medLine(context, m),
                      onTap: () => _openMeds(context, ref),
                    ),
                ]),
              ),
            if (tasks.isNotEmpty) ...[
              HallySectionHeader(title: l10n.todayDue, color: HallyModule.tasks, count: tasks.length),
              for (final t in tasks) TaskTile(task: t, familyId: familyId, color: HallyColors.mint),
            ],
            if (events.isNotEmpty) ...[
              HallySectionHeader(title: l10n.todayEvents, color: HallyModule.calendar, count: events.length),
              for (final (n, e) in events.indexed) TodayEventTile(event: e, familyId: familyId, last: n == events.length - 1),
            ],
            if (d != null && tasks.isEmpty && events.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: HallySpace.lg),
                child: Text(l10n.elderNothingToday,
                    textAlign: TextAlign.center, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              ),
          ],
        ),
      ),
    );
  }

  void _openMeds(BuildContext context, WidgetRef ref) {
    ref.read(childFilterProvider.notifier).state = elder.id;
    context.push('/medications');
  }
}

class _Tile extends StatelessWidget {
  const _Tile({super.key, required this.value, required this.label, required this.color, this.onTap});

  final String value;
  final String label;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return HallyPressable(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: HallySpace.sm + 4, vertical: HallySpace.sm + 2),
        decoration: BoxDecoration(color: HallyColors.softOf(color, theme.brightness), borderRadius: BorderRadius.circular(HallyRadius.md)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(value, style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }
}

/// A relative's page (second tab in their profile, or /elder): quick actions, today's medicines, editing.
class ElderProfileScreen extends ConsumerWidget {
  const ElderProfileScreen({super.key, this.elderId, this.asTab = false});

  /// Null = the active relative.
  final String? elderId;

  /// Shown as the second tab (no back button).
  final bool asTab;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());
    final family = ref.watch(familyProvider(familyId)).value;
    if (family == null) return const Scaffold(body: HallyLoading());
    final elder = family.elders.where((e) => e.id == elderId).firstOrNull ?? ref.watch(activeElderProvider(familyId)) ?? family.elders.firstOrNull;
    final caregiver = ref.watch(isCaregiverProvider);
    if (elder == null) {
      return Scaffold(
        appBar: AppBar(),
        body: Padding(
          padding: const EdgeInsets.all(HallySpace.lg),
          child: HallyEmptyState(
            icon: HallyIcons.heart,
            color: HallyColors.mist,
            title: l10n.elderEmptyTitle,
            body: l10n.elderEmptyBody,
            action: caregiver
                ? null
                : FilledButton.icon(
                    onPressed: () => showElderSheet(context, ref, familyId: familyId), icon: const Icon(HallyIcons.plus), label: Text(l10n.elderAdd)),
          ),
        ),
      );
    }
    final meds = (ref.watch(medicationsProvider(familyId)).value ?? const <Medication>[]).where((m) => m.childId == elder.id && m.active).toList();
    final age = elder.birthYear == null ? null : DateTime.now().year - elder.birthYear!;
    final seesMeds = ref.watch(canSeeMedicinesProvider);
    void open(String route) {
      ref.read(childFilterProvider.notifier).state = elder.id;
      context.push(route);
    }

    // With a large text size the buttons keep their whole label and scroll sideways instead of sharing the width.
    final wide = textGrowth(context, 20) > 2;
    Widget action(String key, IconData icon, String label, String route) {
      final button = HallyPressable(
        key: Key('elder.action.$key'),
        onTap: () => open(route),
        child: Container(
          padding: EdgeInsets.symmetric(vertical: HallySpace.sm + 2, horizontal: wide ? HallySpace.md : 4),
          decoration: BoxDecoration(
            color: theme.colorScheme.surface,
            borderRadius: BorderRadius.circular(HallyRadius.md),
            border: Border.all(color: theme.colorScheme.outlineVariant),
          ),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(icon, color: theme.colorScheme.primary),
            const SizedBox(height: 4),
            Text(label,
                maxLines: 2,
                textAlign: TextAlign.center,
                style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700, height: 1.15)),
          ]),
        ),
      );
      return wide ? button : Expanded(child: button);
    }

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !asTab,
        title: Text(elderName(l10n, elder)),
        actions: [
          if (!caregiver)
            IconButton(
              key: const Key('elder.edit'),
              tooltip: l10n.elderEdit,
              icon: const Icon(HallyIcons.pencilSimple),
              onPressed: () => showElderSheet(context, ref, familyId: familyId, elder: elder),
            ),
          if (asTab) const ProfileButton(),
          const SizedBox(width: HallySpace.sm),
        ],
      ),
      body: ListView(
        key: const Key('elderProfile'),
        padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, 120),
        children: [
          Row(
            children: [
              ChildBadge(child: elder, size: 68),
              const SizedBox(width: HallySpace.md),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(elder.firstName, style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
                  Text([if (elder.relationMine) relationLabel(l10n, elder.relation), if (age != null) l10n.elderAge(age)].join(' · '),
                      style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                  if (elder.healthConsent == 'pending' || elder.healthConsent == 'declined')
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: HallyPill(
                        key: const Key('elder.consentState'),
                        label: elder.healthConsent == 'pending' ? l10n.elderConsentPending : l10n.healthConsentDeclinedTitle(elder.firstName),
                        color: HallyColors.apricot,
                        icon: HallyIcons.hourglassHigh,
                      ),
                    ),
                ]),
              ),
            ],
          ),
          const SizedBox(height: HallySpace.md),
          Builder(builder: (_) {
            final actions = IntrinsicHeight(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (seesMeds) ...[
                  action('meds', HallyIcons.pill, l10n.shortcutMedications, '/medications'),
                  const SizedBox(width: HallySpace.sm),
                ],
                // Measurements and the health card are health data: the server refuses them without the permission.
                if (ref.watch(canSeeHealthProvider)) ...[
                  action('measure', HallyIcons.heartbeat, l10n.shortcutMeasurements, '/measurements?person=${elder.id}'),
                  const SizedBox(width: HallySpace.sm),
                  action('health', HallyIcons.firstAidKit, l10n.shortcutHealthCard, '/health'),
                  const SizedBox(width: HallySpace.sm),
                ],
                action('map', HallyIcons.mapPin, l10n.shortcutMap, '/map'),
                if (!caregiver) ...[
                  const SizedBox(width: HallySpace.sm),
                  action('vault', HallyIcons.folder, l10n.elderDocuments, '/vault'),
                ],
              ]),
            );
            return wide ? SingleChildScrollView(scrollDirection: Axis.horizontal, child: actions) : actions;
          }),
          if (seesMeds) ...[
            HallySectionHeader(title: l10n.elderMedsToday, color: HallyModule.medications, count: meds.isEmpty ? null : meds.length),
            Card(
              child: Column(children: [
                if (meds.isEmpty) ListTile(title: Text(l10n.elderNoMeds), onTap: () => open('/medications')),
                for (final m in meds)
                  ListTile(
                    leading: const HallyIconBadge(icon: HallyIcons.pill, color: HallyModule.medications, size: 36),
                    title: Text([m.name, if (m.dose != null) m.dose!].join(' · ')),
                    subtitle: _medLine(context, m),
                    onTap: () => open('/medications'),
                  ),
              ]),
            ),
          ],
          HallySectionHeader(title: l10n.easyModeSection, color: HallyColors.sage),
          EasyModeSettingsCard(familyId: familyId, personId: elder.id, caregiver: caregiver),
          HallySectionHeader(title: l10n.elderMore, color: HallyColors.mist),
          Card(
            child: Column(children: [
              ListTile(
                key: const Key('elder.visits'),
                leading: const Icon(HallyIcons.house),
                title: Text(l10n.visitPlanTitle),
                subtitle: Text(l10n.visitTileHint),
                trailing: const Icon(HallyIcons.caretRight),
                onTap: () => context.push('/visits?person=${elder.id}'),
              ),
              ListTile(
                key: const Key('elder.location'),
                leading: const Icon(HallyIcons.mapPin),
                title: Text(l10n.elderLocation),
                subtitle: Text(l10n.elderLocationHint),
                trailing: const Icon(HallyIcons.caretRight),
                onTap: () => context.push('/map'),
              ),
              // The emergency card and a relative's mood are health data: hidden without the health permission.
              if (ref.watch(canSeeHealthProvider)) ...[
                ListTile(
                  key: const Key('elder.emergency'),
                  leading: Icon(HallyIcons.siren, color: HallyColors.accent(HallyColors.error, Theme.of(context).brightness)),
                  title: Text(l10n.emergencyTitle),
                  subtitle: Text(l10n.emergencyTileHint),
                  trailing: const Icon(HallyIcons.caretRight),
                  onTap: () => context.push('/emergency?person=${elder.id}'),
                ),
                ListTile(
                  key: const Key('elder.mood'),
                  leading: const Icon(HallyIcons.smiley),
                  title: Text(l10n.elderMood),
                  trailing: const Icon(HallyIcons.caretRight),
                  onTap: () => context.push('/child/${elder.id}/moods'),
                ),
              ],
              ListTile(
                leading: const Icon(HallyIcons.calendarBlank),
                title: Text(l10n.elderCalendar),
                trailing: const Icon(HallyIcons.caretRight),
                onTap: () => context.go('/calendar'),
              ),
            ]),
          ),
        ],
      ),
    );
  }
}

/// Add or edit a "Yakınım" profile: name, relation, birth year and (when adding) the KVKK consent.
Future<bool> showElderSheet(BuildContext context, WidgetRef ref, {required String familyId, ChildProfile? elder}) async {
  final saved = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _ElderSheet(familyId: familyId, elder: elder),
  );
  return saved ?? false;
}

class _ElderSheet extends ConsumerStatefulWidget {
  const _ElderSheet({required this.familyId, this.elder});

  final String familyId;
  final ChildProfile? elder;

  @override
  ConsumerState<_ElderSheet> createState() => _ElderSheetState();
}

class _ElderSheetState extends ConsumerState<_ElderSheet> {
  late final _name = TextEditingController(text: widget.elder?.firstName ?? '');
  late String _relation = widget.elder?.relation ?? 'Mother';
  late int? _year = widget.elder?.birthYear;
  String? _consentMode;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    final name = _name.text.trim();
    if (name.isEmpty) return;
    if (widget.elder == null && _consentMode == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.elderConsentRequired)));
      return;
    }
    setState(() => _busy = true);
    try {
      final repo = ref.read(elderRepositoryProvider);
      final e = widget.elder;
      if (e == null) {
        final added = await repo.addElder(widget.familyId, firstName: name, relation: _relation, birthYear: _year, consentMode: _consentMode!);
        final family = ref.read(familyProvider(widget.familyId)).value;
        if (family != null && !family.caresForElders) {
          await repo.setCareFor(widget.familyId, children: family.caresForChildren || family.children.isNotEmpty, elders: true);
        }
        ref.read(careProfileProvider.notifier).select(added.id);
      } else {
        await repo.updateElder(widget.familyId, e.id, firstName: name, relation: _relation, birthYear: _year, color: e.color);
      }
      ref.invalidate(familyProvider(widget.familyId));
      if (mounted) Navigator.of(context).pop(true);
    } catch (err) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(l10n, err))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(HallySpace.md + 4, 0, HallySpace.md + 4, HallySpace.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.elder == null ? l10n.elderAdd : l10n.elderEdit, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: HallySpace.md),
              ElderFields(
                name: _name,
                relation: _relation,
                year: _year,
                consentMode: _consentMode,
                askConsent: widget.elder == null,
                onRelation: (r) => setState(() => _relation = r),
                onYear: (y) => setState(() => _year = y),
                onConsent: (v) => setState(() => _consentMode = v),
                onChanged: () => setState(() {}),
              ),
              const SizedBox(height: HallySpace.md),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  key: const Key('elder.save'),
                  onPressed: _busy || _name.text.trim().isEmpty ? null : _save,
                  child: Text(l10n.elderSave),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Name, "Senin neyin?" chips, birth year chips and (for a new profile) the consent box. Shared by the sheet and
/// the setup wizard.
class ElderFields extends StatelessWidget {
  const ElderFields({
    super.key,
    required this.name,
    required this.relation,
    required this.year,
    required this.consentMode,
    this.askConsent = true,
    required this.onRelation,
    required this.onYear,
    required this.onConsent,
    required this.onChanged,
    this.keyPrefix = 'elder',
  });

  final TextEditingController name;
  final String relation;
  final int? year;

  /// How the relative's health consent is given: "self" (on their Kolay mod phone) or "attested"; null = not chosen.
  final String? consentMode;

  /// False hides the consent choice (editing).
  final bool askConsent;
  final ValueChanged<String> onRelation;
  final ValueChanged<int?> onYear;
  final ValueChanged<String> onConsent;
  final VoidCallback onChanged;
  final String keyPrefix;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final now = DateTime.now().year;
    final label = theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          key: Key('$keyPrefix.name'),
          controller: name,
          maxLength: 40,
          textCapitalization: TextCapitalization.words,
          onChanged: (_) => onChanged(),
          decoration: InputDecoration(hintText: l10n.elderNameHint, counterText: ''),
        ),
        const SizedBox(height: HallySpace.sm),
        Text(l10n.elderRelationQuestion, style: label),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final r in elderRelations)
              ChoiceChip(
                key: Key('$keyPrefix.relation.$r'),
                label: Text(relationLabel(l10n, r)),
                selected: relation == r,
                onSelected: (_) => onRelation(r),
              ),
          ],
        ),
        const SizedBox(height: HallySpace.sm),
        Text(l10n.setupKidYear, style: label),
        const SizedBox(height: 6),
        SizedBox(
          height: 40,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (var y = now - 55; y >= now - 100; y--)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    key: Key('$keyPrefix.year.$y'),
                    label: Text(year == y ? l10n.elderYearAge(y, now - y) : '$y'),
                    selected: year == y,
                    onSelected: (on) => onYear(on ? y : null),
                  ),
                ),
            ],
          ),
        ),
        if (askConsent) ...[
          const SizedBox(height: HallySpace.md),
          Text(l10n.elderConsentHow, style: label),
          const SizedBox(height: 6),
          for (final (mode, title, hint) in [
            ('self', l10n.elderConsentSelf, l10n.elderConsentSelfHint),
            ('attested', l10n.elderConsentAttested, l10n.elderConsentAttestedHint),
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Material(
                color: consentMode == mode ? theme.colorScheme.primaryContainer : theme.colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(HallyRadius.md),
                child: InkWell(
                  key: Key('$keyPrefix.consent.$mode'),
                  borderRadius: BorderRadius.circular(HallyRadius.md),
                  onTap: () => onConsent(mode),
                  child: Padding(
                    padding: const EdgeInsets.all(HallySpace.sm + 2),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(consentMode == mode ? HallyIcons.radioButton : HallyIcons.circle,
                            size: 22, color: consentMode == mode ? theme.colorScheme.primary : theme.colorScheme.outline),
                        const SizedBox(width: HallySpace.sm),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(title, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700)),
                              const SizedBox(height: 2),
                              Text(hint, style: theme.textTheme.bodySmall),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ],
    );
  }
}

/// A relative's medicine on their pages: the planned dose that needs attention (orange) or the next one; the last dose
/// for a "when needed" medicine.
Widget _medLine(BuildContext context, Medication m) {
  final l10n = AppLocalizations.of(context);
  if (!m.isScheduled) {
    return Text(m.lastDose == null ? l10n.elderNoDoseYet : l10n.elderLastDose(TimeOfDay.fromDateTime(m.lastDose!.givenAt).format(context)));
  }
  final (text, attention) = medicationStatus(context, m);
  return Text(text, style: attention ? Theme.of(context).textTheme.bodyMedium?.copyWith(color: HallyColors.accent(HallyColors.apricot, Theme.of(context).brightness), fontWeight: FontWeight.w700) : null);
}
