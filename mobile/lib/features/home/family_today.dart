import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../elder/elder.dart';
import '../family/children.dart';
import '../family/family_photos.dart';
import '../family/family_repository.dart';
import '../family/kinship.dart';
import '../kids/kids_screen.dart' show kidsSelectedProvider;
import '../planning/planning_repository.dart';
import '../points/cherry_chores_today.dart';

/// "Ailem bugün" as a row of rings at the top of Today: one avatar per person, the ring filled by how much of
/// their day is done (their colour) with an orange slice for what is late. Children count what is tagged with
/// them, adults what is assigned to them. A child opens their page on the Kids tab, an adult the Family tab.
class FamilyTodayCard extends ConsumerWidget {
  const FamilyTodayCard({super.key, required this.familyId, required this.data, this.grid = false});

  final String familyId;
  final TodayData data;

  /// Smaller rings in two columns, for the "Ailem bugün" tile of the bento (four people or fewer).
  final bool grid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final family = ref.watch(familyProvider(familyId)).valueOrNull;
    if (family == null) return const SizedBox.shrink();
    final caregiver = ref.watch(isCaregiverProvider);
    final adults = caregiver ? const <FamilyMember>[] : family.members;
    if (family.people.isEmpty && adults.length < 2) return const SizedBox.shrink();

    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);

    // A child's ring also counts today's cherry chores (done / still open).
    final chores = choresToday(ref, familyId, filtered: false);
    DayShare share(bool Function(TaskItem) mine, {int events = 0, String? childId}) {
      final theirs = childId == null ? const <ChoreToday>[] : chores.where((c) => c.child.id == childId);
      return DayShare(
        done: data.doneToday.where(mine).length + theirs.where((c) => c.done).length,
        late: data.overdue.where(mine).length,
        open: data.dueToday.where(mine).length + theirs.where((c) => !c.done).length,
        events: events,
      );
    }

    final size = grid ? 40.0 : 52.0;
    final width = grid ? 58.0 : 68.0;
    final people = <Widget>[
      for (final m in adults)
        FamilyRing(
          key: Key('today.family.member.${m.userId}'),
          avatar: MemberAvatar(name: m.displayName, photoUrl: m.photoUrl, size: size),
          name: m.displayName.trim().split(' ').first,
          caption: m.isRelative ? kinshipLabel(l10n, m.kinship) : null,
          width: width,
          color: HallyColors.accent(m.isCaregiver ? memberRoleColor(m) : HallyColors.cherry, theme.brightness),
          share: share((t) => t.assigneeUserId == m.userId),
          onTap: () => context.go('/family'),
        ),
      for (final c in family.people)
        FamilyRing(
          key: Key('today.family.child.${c.id}'),
          avatar: ChildBadge(child: c, size: size),
          name: personName(l10n, c),
          width: width,
          color: childColor(c.color),
          share: share((t) => t.childIds.contains(c.id), events: data.events.where((e) => e.childIds.contains(c.id)).length, childId: c.id),
          onTap: () {
            if (c.isElder) {
              ref.read(careProfileProvider.notifier).select(c.id);
              return;
            }
            ref.read(kidsSelectedProvider.notifier).state = c.id;
            context.go('/kids');
          },
        ),
    ];

    if (grid) {
      return Wrap(
        key: const Key('today.family.rings'),
        alignment: WrapAlignment.spaceAround,
        spacing: HallySpace.sm,
        runSpacing: HallySpace.sm,
        children: people,
      );
    }

    // Ring + name + a caption line, grown with the user's text size so nothing is cut off.
    final scaler = MediaQuery.textScalerOf(context);
    final height = 62 + 4 + scaler.scale(18) + scaler.scale(15) + 2;
    return SizedBox(
      key: const Key('today.family.rings'),
      height: height,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        itemCount: people.length,
        separatorBuilder: (_, __) => const SizedBox(width: HallySpace.sm + 4),
        itemBuilder: (_, i) => people[i],
      ),
    );
  }
}

/// One person's day in numbers: what they finished, what is late, what is still open today, and their events.
class DayShare {
  const DayShare({required this.done, required this.late, required this.open, this.events = 0});

  final int done;
  final int late;
  final int open;
  final int events;

  int get total => done + late + open;

  String describe(AppLocalizations l10n) => total == 0 && events == 0
      ? l10n.familyTodayFree
      : [
          if (total > 0) l10n.familyRingDone(done, total),
          if (late > 0) l10n.familyRingLate(late),
          if (events > 0) l10n.familyTodayEvents(events),
        ].join(' · ');
}

class FamilyRing extends StatelessWidget {
  const FamilyRing({
    super.key,
    required this.avatar,
    required this.name,
    required this.color,
    required this.share,
    required this.onTap,
    this.caption,
    this.width = 68,
  });

  final double width;

  final Widget avatar;
  final String name;

  /// Small line under the name, e.g. the relative's kinship ("Babaanne").
  final String? caption;
  final Color color;
  final DayShare share;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final b = theme.brightness;
    return Semantics(
      button: true,
      label: '$name, ${share.describe(l10n)}',
      excludeSemantics: true,
      child: HallyPressable(
        onTap: onTap,
        borderRadius: 40,
        child: SizedBox(
          width: width,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CustomPaint(
                painter: _RingPainter(
                  done: share.total == 0 ? 0 : share.done / share.total,
                  late: share.total == 0 ? 0 : share.late / share.total,
                  color: color,
                  lateColor: HallyColors.accent(HallyColors.apricot, b),
                  track: theme.colorScheme.outlineVariant,
                ),
                child: Padding(padding: const EdgeInsets.all(5), child: avatar),
              ),
              const SizedBox(height: 4),
              Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700)),
              if (caption case final c?)
                Text(c,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant, fontSize: 10.5)),
            ],
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.done, required this.late, required this.color, required this.lateColor, required this.track});

  final double done;
  final double late;
  final Color color;
  final Color lateColor;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 3.5;
    final rect = Rect.fromLTWH(stroke / 2, stroke / 2, size.width - stroke, size.height - stroke);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, 0, math.pi * 2, false, p..color = track);
    const start = -math.pi / 2;
    if (done > 0) canvas.drawArc(rect, start, math.pi * 2 * done, false, p..color = color);
    if (late > 0) canvas.drawArc(rect, start + math.pi * 2 * done, math.pi * 2 * late, false, p..color = lateColor);
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.done != done || old.late != late || old.color != color || old.track != track;
}
