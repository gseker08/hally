import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../family/children.dart';
import '../family/family_repository.dart';
import '../planning/planning_repository.dart';

/// Today's tasks and events tagged with one child: how many are done and how many there are.
/// A task counts once (overdue, due today or done today); an event counts as done once it has ended.
({int done, int total}) childTodayCount(TodayData data, String childId, DateTime now) {
  bool mine(List<String> ids) => ids.contains(childId);
  final open = [...data.overdue, ...data.dueToday].where((t) => mine(t.childIds)).map((t) => t.id).toSet();
  final done = data.doneToday.where((t) => mine(t.childIds)).map((t) => t.id).toSet()..removeAll(open);
  final events = data.events.where((e) => mine(e.childIds)).toList();
  final eventsDone = events.where((e) => !e.allDay && (e.endsAt ?? e.startsAt).isBefore(now)).length;
  return (done: done.length + eventsDone, total: open.length + done.length + events.length);
}

/// A child's own pastel card: photo or initial, today's ring in the child's colour, name and what is left.
/// Used on the Family tab (opens that child's day) and as the child picker on the Kids tab.
class ChildDayCard extends ConsumerWidget {
  const ChildDayCard({super.key, required this.familyId, required this.child, required this.onTap, this.subtitle, this.selected = false, this.width = 150, this.now});

  final String familyId;
  final ChildProfile child;
  final VoidCallback onTap;

  /// Shown above "what is left", e.g. the age on the Kids tab.
  final String? subtitle;
  final bool selected;
  final double width;

  /// Injected in tests.
  final DateTime? now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final color = childColor(child.color);
    final accent = HallyColors.accent(color, b);
    final today = ref.watch(todayProvider(familyId)).valueOrNull;
    final count = today == null ? null : childTodayCount(today, child.id, now ?? DateTime.now());
    final left = count == null ? null : count.total - count.done;
    final line = count == null
        ? null
        : count.total == 0
            ? l10n.kidsCardFree
            : left == 0
                ? l10n.kidsCardAllDone
                : l10n.kidsCardLeft(left!);
    return Semantics(
      button: true,
      selected: selected,
      child: HallyPressable(
        onTap: onTap,
        child: AnimatedContainer(
          duration: HallyMotion.fast,
          width: width,
          padding: const EdgeInsets.all(HallySpace.sm + 4),
          decoration: BoxDecoration(
            color: HallyColors.softOf(color, b),
            borderRadius: BorderRadius.circular(HallyRadius.lg + 4),
            border: Border.all(color: selected ? accent : Colors.transparent, width: 2),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  ChildBadge(child: child, size: 38),
                  const SizedBox(width: HallySpace.sm),
                  _DayRing(done: count?.done, total: count?.total, color: accent),
                ],
              ),
              const SizedBox(height: HallySpace.sm),
              Text(child.firstName, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              if (subtitle != null)
                Text(subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: HallyColors.readableOn(color, b))),
              if (line != null)
                Text(line, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: HallyColors.readableOn(color, b), fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    );
  }
}

class _DayRing extends StatelessWidget {
  const _DayRing({required this.done, required this.total, required this.color});

  final int? done;
  final int? total;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = total ?? 0;
    final p = t == 0 ? 0.0 : math.min(1.0, (done ?? 0) / t);
    return SizedBox.square(
      dimension: 44,
      child: Stack(
        alignment: Alignment.center,
        children: [
          SizedBox.expand(
            child: CircularProgressIndicator(
              value: p,
              strokeWidth: 5,
              strokeCap: StrokeCap.round,
              backgroundColor: color.withValues(alpha: 0.18),
              color: color,
            ),
          ),
          if (t > 0)
            ExcludeSemantics(
              child: FittedBox(
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Text('$done/$t', style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700)),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
