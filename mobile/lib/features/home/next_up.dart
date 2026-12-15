import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../../core/api/api_error_text.dart';
import '../../core/design/celebrate.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../family/children.dart';
import '../family/family_photos.dart';
import '../family/family_repository.dart';
import '../planning/event_editor.dart';
import '../planning/planning_repository.dart';
import '../planning/task_sheet.dart';
import '../rides/rides.dart';
import '../rides/rides_widgets.dart' show showRidesSheet;
import 'package:hally/core/design/icons.dart';

/// What "Sıradaki" shows: the day's next timed event or task, else the oldest late task, else an all-day task.
sealed class NextItem {
  const NextItem();

  String get id;
}

final class NextTask extends NextItem {
  const NextTask(this.task, {this.late = false});

  final TaskItem task;
  final bool late;

  @override
  String get id => 'task.${task.id}';
}

final class NextEvent extends NextItem {
  const NextEvent(this.event);

  final EventItem event;

  @override
  String get id => 'event.${event.id}';
}

/// Items swiped "Tamam" on this phone today; they step aside so the next one comes up. Not stored: a restart
/// shows them again until their time passes, which is the safer mistake.
final nextUpSeenProvider = StateProvider<Set<String>>((ref) => const {});

/// The items in "Sıradaki" order. An event stays "next" until half an hour after it starts.
List<NextItem> nextItems(TodayData d, DateTime now, {Set<String> seen = const {}}) {
  final timed = <(DateTime, NextItem)>[
    for (final e in d.events)
      if (!e.allDay && e.startsAt.isAfter(now.subtract(const Duration(minutes: 30)))) (e.startsAt, NextEvent(e)),
    for (final t in d.dueToday)
      if (!t.allDay && t.dueAt != null) (t.dueAt!, NextTask(t)),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  return [
    for (final (_, item) in timed) item,
    for (final t in d.overdue) NextTask(t, late: true),
    for (final t in d.dueToday)
      if (t.allDay || t.dueAt == null) NextTask(t),
  ].where((i) => !seen.contains(i.id)).toList();
}

/// "Sıradaki": one card for the next thing, as a small deck. Swipe right (or tap "Tamam") to finish a task or put an
/// event aside; swipe left (or tap "Devret") to hand a task to someone else, or pick who drives to an event.
class NextUpCard extends ConsumerStatefulWidget {
  const NextUpCard({super.key, required this.familyId, required this.data, this.now});

  final String familyId;
  final TodayData data;

  /// For tests; defaults to the clock.
  final DateTime? now;

  @override
  ConsumerState<NextUpCard> createState() => _NextUpCardState();
}

class _NextUpCardState extends ConsumerState<NextUpCard> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final items = nextItems(widget.data, widget.now ?? DateTime.now(), seen: ref.watch(nextUpSeenProvider));
    if (items.isEmpty) return const SizedBox.shrink();
    final item = items.first;
    final caregiver = ref.watch(isCaregiverProvider);
    final slot = switch (item) {
      NextEvent(:final event) when event.childIds.isNotEmpty => (ref
                  .watch(ridesProvider(ridesKey(widget.familyId, DateUtils.dateOnly(event.startsAt))))
                  .value ??
              const <RideSlot>[])
          .where((s) => s.eventId == event.id)
          .firstOrNull,
      _ => null,
    };
    final canHandOff = switch (item) { NextTask() => !caregiver, NextEvent() => slot != null };

    final card = _DeckCard(
      key: ValueKey('nextUp.${item.id}'),
      familyId: widget.familyId,
      item: item,
      slot: slot,
      canHandOff: canHandOff,
      onDone: () => _done(item),
      onHandOff: canHandOff ? () => _handOff(item, slot) : null,
      onOpen: caregiver
          ? null
          : () => switch (item) {
                NextTask(:final task) => showTaskSheet(context, ref, familyId: widget.familyId, task: task),
                NextEvent(:final event) => showEventEditor(context, ref, familyId: widget.familyId, event: event),
              },
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: HallySpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HallySectionHeader(title: l10n.nextUpTitle, color: HallyColors.cherry),
          Stack(
            clipBehavior: Clip.none,
            children: [
              // One more card peeking out behind: there is something after this one.
              if (items.length > 1)
                Positioned(
                  left: 14,
                  right: 14,
                  top: -7,
                  height: 40,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: HallyColors.softOf(HallyColors.cherry, theme.brightness),
                      borderRadius: BorderRadius.circular(HallyRadius.lg),
                    ),
                  ),
                ),
              Dismissible(
                key: ValueKey('nextUp.swipe.${item.id}'),
                direction: canHandOff ? DismissDirection.horizontal : DismissDirection.startToEnd,
                confirmDismiss: (dir) async {
                  if (dir == DismissDirection.startToEnd) {
                    await _done(item);
                  } else {
                    await _handOff(item, slot);
                  }
                  return false;
                },
                background: _SwipeBg(left: true, icon: HallyIcons.check, label: l10n.nextUpDone, color: HallyColors.sage),
                secondaryBackground: _SwipeBg(left: false, icon: HallyIcons.arrowsLeftRight, label: l10n.nextUpHandOff, color: HallyColors.apricot),
                child: card,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _done(NextItem item) async {
    if (_busy) return;
    HallyHaptics.done();
    if (centerOf(context) case final c?) showDoneBurst(context, center: c);
    switch (item) {
      case NextEvent():
        ref.read(nextUpSeenProvider.notifier).update((s) => {...s, item.id});
      case NextTask(:final task):
        final l10n = AppLocalizations.of(context);
        final messenger = ScaffoldMessenger.of(context);
        final container = ProviderScope.containerOf(context);
        final repo = ref.read(planningRepositoryProvider);
        final familyId = widget.familyId;
        setState(() => _busy = true);
        try {
          await repo.completeTask(familyId, task.id);
          messenger.hideCurrentSnackBar();
          messenger.showSnackBar(SnackBar(
            content: Text('🎉  ${l10n.taskDoneToast}'),
            duration: const Duration(seconds: 4),
            action: SnackBarAction(
              key: const Key('nextUp.undo'),
              label: l10n.taskReopen,
              onPressed: () async {
                try {
                  await repo.reopenTask(familyId, task.id);
                } catch (e) {
                  messenger.showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
                }
                container.invalidate(todayProvider(familyId));
              },
            ),
          ));
          container.invalidate(todayProvider(familyId));
        } catch (e) {
          messenger.showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
        } finally {
          if (mounted) setState(() => _busy = false);
        }
    }
  }

  Future<void> _handOff(NextItem item, RideSlot? slot) async {
    switch (item) {
      case NextEvent():
        if (slot != null) await showRidesSheet(context, familyId: widget.familyId, slot: slot);
      case NextTask(:final task):
        await showHandOffSheet(context, ref, familyId: widget.familyId, task: task);
    }
  }
}

/// "Kime devredelim?": the family's adults; picking one assigns the task to them.
Future<void> showHandOffSheet(BuildContext context, WidgetRef ref, {required String familyId, required TaskItem task}) async {
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final container = ProviderScope.containerOf(context);
  final members = (ref.read(familyProvider(familyId)).value?.members ?? const <FamilyMember>[])
      .where((m) => !m.departing && m.userId != task.assigneeUserId)
      .toList();
  final picked = await showModalBottomSheet<FamilyMember>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (ctx) {
      final theme = Theme.of(ctx);
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(HallySpace.md, 0, HallySpace.md, HallySpace.md),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(l10n.handOffTitle, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(task.title, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              const SizedBox(height: HallySpace.sm),
              if (members.isEmpty)
                Padding(padding: const EdgeInsets.symmetric(vertical: HallySpace.md), child: Text(l10n.handOffNobody))
              else
                for (final m in members)
                  ListTile(
                    key: Key('handOff.${m.userId}'),
                    contentPadding: EdgeInsets.zero,
                    leading: MemberAvatar(name: m.displayName, photoUrl: m.photoUrl, size: 40),
                    title: Text(m.displayName),
                    trailing: const Icon(HallyIcons.caretRight),
                    onTap: () => Navigator.pop(ctx, m),
                  ),
            ],
          ),
        ),
      );
    },
  );
  if (picked == null) return;
  try {
    await container.read(planningRepositoryProvider).updateTask(familyId, task.id,
        title: task.title,
        notes: task.notes,
        dueAt: task.dueAt,
        allDay: task.allDay,
        assigneeUserId: picked.userId,
        childIds: task.childIds);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(content: Text(l10n.handOffDoneToast(picked.displayName.trim().split(' ').first))));
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
  }
  container.invalidate(todayProvider(familyId));
  container.invalidate(tasksProvider((familyId, 'Open')));
}

class _DeckCard extends ConsumerWidget {
  const _DeckCard({
    super.key,
    required this.familyId,
    required this.item,
    required this.slot,
    required this.canHandOff,
    required this.onDone,
    required this.onHandOff,
    required this.onOpen,
  });

  final String familyId;
  final NextItem item;
  final RideSlot? slot;
  final bool canHandOff;
  final VoidCallback onDone;
  final VoidCallback? onHandOff;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final members = ref.watch(familyProvider(familyId)).value?.members ?? const <FamilyMember>[];

    final (title, childIds, at) = switch (item) {
      NextTask(:final task) => (task.title, task.childIds, task.dueAt),
      NextEvent(:final event) => (event.title, event.childIds, event.startsAt),
    };
    final allDay = switch (item) { NextTask(:final task) => task.allDay || task.dueAt == null, NextEvent(:final event) => event.allDay };
    final late = item is NextTask && (item as NextTask).late;

    final now = DateTime.now();
    String pill;
    Color pillColor;
    if (late) {
      pill = l10n.nextUpLate;
      pillColor = HallyColors.apricot;
    } else if (allDay || at == null) {
      pill = l10n.nextUpToday;
      pillColor = HallyColors.sage;
    } else {
      final time = TimeOfDay.fromDateTime(at).format(context);
      final mins = at.difference(now).inMinutes;
      pill = mins <= 0
          ? '$time · ${l10n.nextUpNow}'
          : mins < 60
              ? '$time · ${l10n.nextUpInMinutes(mins)}'
              : '$time · ${l10n.nextUpInHours(mins ~/ 60)}';
      pillColor = item is NextEvent ? HallyModule.calendar : HallyModule.tasks;
    }

    // Who: the driver for a child's event, the assignee for a task.
    Widget? who;
    switch (item) {
      case NextEvent() when slot != null:
        final holder = slot!.dropOff;
        who = holder == null
            ? Text(l10n.nextUpNoDriver,
                style: theme.textTheme.bodyMedium?.copyWith(color: HallyColors.accent(HallyColors.apricot, b), fontWeight: FontWeight.w600))
            : Text(l10n.nextUpDriver(holder.name), style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant));
      case NextTask(:final task) when task.assigneeUserId != null:
        final m = members.where((m) => m.userId == task.assigneeUserId).firstOrNull;
        if (m != null) {
          who = Row(mainAxisSize: MainAxisSize.min, children: [
            MemberAvatar(name: m.displayName, photoUrl: m.photoUrl, size: 22),
            const SizedBox(width: 6),
            Flexible(
              child: Text(l10n.nextUpAssignee(m.displayName.trim().split(' ').first),
                  style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            ),
          ]);
        }
      default:
    }

    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(HallyRadius.lg),
        border: Border.all(color: b == Brightness.dark ? theme.colorScheme.outlineVariant.withValues(alpha: 0.6) : HallyColors.lineSoft),
        boxShadow: HallyShadows.soft(b),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: const Key('nextUp.open'),
          borderRadius: BorderRadius.circular(HallyRadius.lg),
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.md, HallySpace.md, HallySpace.xs),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // "Sıcak ışık": the one ink chip on Today marks the most important card; lists keep module pastels.
                    Container(
                      key: const Key('nextUp.chip'),
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(color: theme.colorScheme.onSurface, borderRadius: BorderRadius.circular(13)),
                      child: Icon(item is NextEvent ? HallyIcons.calendarDots : HallyIcons.checkCircle, color: theme.colorScheme.surface, size: 21),
                    ),
                    const SizedBox(width: HallySpace.sm + 4),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700, height: 1.15)),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Flexible(child: HallyPill(label: pill, color: pillColor)),
                              if (childIds.isNotEmpty) ...[
                                const SizedBox(width: HallySpace.sm),
                                ChildBadges(familyId: familyId, childIds: childIds),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (who != null) ...[const SizedBox(height: 6), who],
                const SizedBox(height: HallySpace.xs),
                Row(
                  children: [
                    if (onHandOff != null)
                      TextButton.icon(
                        key: const Key('nextUp.handOff'),
                        onPressed: onHandOff,
                        style: TextButton.styleFrom(
                            foregroundColor: HallyColors.accent(HallyColors.apricot, b), padding: const EdgeInsets.symmetric(horizontal: 4)),
                        icon: const Icon(HallyIcons.arrowsLeftRight, size: 18),
                        label: Text(l10n.nextUpHandOff),
                      ),
                    const Spacer(),
                    TextButton.icon(
                      key: const Key('nextUp.done'),
                      onPressed: onDone,
                      style: TextButton.styleFrom(
                          foregroundColor: HallyColors.accent(HallyColors.sage, b), padding: const EdgeInsets.symmetric(horizontal: 4)),
                      iconAlignment: IconAlignment.end,
                      icon: const Icon(HallyIcons.check, size: 18),
                      label: Text(l10n.nextUpDone),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SwipeBg extends StatelessWidget {
  const _SwipeBg({required this.left, required this.icon, required this.label, required this.color});

  final bool left;
  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final b = Theme.of(context).brightness;
    final fg = HallyColors.readableOn(color, b);
    final row = [Icon(icon, color: fg), const SizedBox(width: HallySpace.sm), Text(label, style: TextStyle(color: fg, fontWeight: FontWeight.w700))];
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: HallySpace.lg),
      alignment: left ? Alignment.centerLeft : Alignment.centerRight,
      decoration: BoxDecoration(color: HallyColors.softOf(color, b), borderRadius: BorderRadius.circular(HallyRadius.lg)),
      child: Row(mainAxisSize: MainAxisSize.min, children: left ? row : row.reversed.toList()),
    );
  }
}
