import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/design/icons.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../family/family_repository.dart';
import '../planning/planning_repository.dart';
import '../setup/focus.dart';
import '../shopping/shopping_repository.dart';
import 'family_today.dart';

/// The greeting at the top of a parent's Today: date, "Günaydın Ayşe" and how far the day has come, on a warm
/// card with the hand-drawn cherries (sun by day, moon after 18:00).
class TodayGreetingCard extends StatelessWidget {
  const TodayGreetingCard({super.key, required this.greeting, required this.data, this.now});

  final String greeting;
  final TodayData? data;

  /// For tests and screenshots; the clock otherwise.
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final at = now ?? DateTime.now();
    final evening = at.hour >= 18 || at.hour < 5;
    final date = DateFormat('d MMMM EEEE', Localizations.localeOf(context).toLanguageTag()).format(at);
    final d = data;
    final done = d?.doneToday.length ?? 0;
    final total = d == null ? 0 : done + d.overdue.length + d.dueToday.length;
    final line = d == null
        ? null
        : total == 0
            ? l10n.todayProgressFree
            : done == total
                ? l10n.todayProgressAllDone
                : l10n.todayProgress(done, total);
    final muted = theme.colorScheme.onSurfaceVariant;

    return Container(
      key: const Key('today.greeting'),
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: 132),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: b == Brightness.dark ? HallyColors.peachPastelDark : const Color(0xFFFBF2E6),
        borderRadius: BorderRadius.circular(HallyRadius.lg),
      ),
      child: Stack(
        children: [
          Positioned(
            right: 0,
            bottom: 0,
            width: 160,
            height: 120,
            child: ExcludeSemantics(
              child: Image.asset(
                evening ? 'assets/illustrations/greet_evening.webp' : 'assets/illustrations/greet_day.webp',
                fit: BoxFit.contain,
                alignment: Alignment.bottomRight,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(HallySpace.md + 2, HallySpace.md, 150, HallySpace.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(date, style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600, color: muted)),
                const SizedBox(height: 4),
                Text(greeting, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600, height: 1.15)),
                if (line != null) ...[
                  const SizedBox(height: 6),
                  Text(line, key: const Key('today.greeting.progress'), style: theme.textTheme.bodyMedium?.copyWith(color: muted, height: 1.3)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Open items on the family's shopping list, read once for the Today tile (the list screen keeps the live copy).
final shoppingOpenCountProvider = FutureProvider.autoDispose.family<int, String>((ref, familyId) async {
  final list = await ref.watch(shoppingRepositoryProvider).get(familyId);
  return list.open.length;
});

/// A parent's Today in tiles of different sizes: "Ailem bugün" with everyone's ring on the left, and on the right
/// what is late (or what is left today) above the shopping list (or today's events). Five people or more get the
/// rings as a full-width row and the two small tiles side by side under it.
class TodayBento extends ConsumerWidget {
  const TodayBento({super.key, required this.familyId, required this.data});

  final String familyId;
  final TodayData data;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final family = ref.watch(familyProvider(familyId)).valueOrNull;
    final focus = ref.watch(focusProvider(familyId)).valueOrNull;
    final people = family == null ? 0 : family.members.length + family.people.length;
    final showRings = family != null && (family.people.isNotEmpty || family.members.length >= 2);

    final first = data.overdue.isNotEmpty
        ? _BentoTile(
            key: const Key('today.bento.overdue'),
            icon: HallyIcons.warningCircle,
            label: l10n.todayOverdue,
            accent: HallyColors.accent(HallyColors.apricot, b),
            value: data.overdue.first.title,
            sub: data.overdue.length > 1 ? '+${data.overdue.length - 1}' : null,
            onTap: () => context.push('/tasks'),
          )
        : _BentoTile(
            key: const Key('today.bento.due'),
            icon: HallyIcons.listChecks,
            label: l10n.todayDue,
            value: data.dueToday.isEmpty ? l10n.familyTodayFree : l10n.todayStatTasks(data.dueToday.length),
            onTap: () => context.push('/tasks'),
          );

    final Widget second;
    if (focus?.shows(FocusArea.shopping) ?? true) {
      final count = ref.watch(shoppingOpenCountProvider(familyId)).valueOrNull;
      second = _BentoTile(
        key: const Key('today.bento.shopping'),
        icon: HallyIcons.basket,
        label: l10n.shoppingTitle,
        background: HallyColors.softOf(HallyColors.butter, b),
        accent: HallyColors.readableOn(HallyColors.butter, b),
        value: count == null ? '…' : count == 0 ? l10n.shoppingEmpty : l10n.shoppingItemsCount(count),
        onTap: () => context.push('/shopping'),
      );
    } else {
      second = _BentoTile(
        key: const Key('today.bento.events'),
        icon: HallyIcons.calendarDots,
        label: l10n.todayEvents,
        background: HallyColors.softOf(HallyColors.lavender, b),
        accent: HallyColors.readableOn(HallyColors.lavender, b),
        value: data.events.isEmpty ? l10n.familyTodayFree : l10n.todayStatEvents(data.events.length),
        onTap: () => context.go('/calendar'),
      );
    }

    Widget ringsTile({required bool grid}) => Container(
          key: const Key('today.bento.family'),
          padding: const EdgeInsets.fromLTRB(HallySpace.md - 2, HallySpace.sm + 4, HallySpace.md - 2, HallySpace.sm + 2),
          decoration: BoxDecoration(color: HallyColors.softOf(HallyColors.sage, b), borderRadius: BorderRadius.circular(HallyRadius.lg)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _TileLabel(icon: HallyIcons.usersThree, label: l10n.familyTodayTitle, color: HallyColors.readableOn(HallyColors.sage, b)),
              const SizedBox(height: HallySpace.sm),
              FamilyTodayCard(familyId: familyId, data: data, grid: grid),
            ],
          ),
        );

    const gap = SizedBox(width: HallySpace.sm + 2, height: HallySpace.sm + 2);
    if (!showRings) {
      return IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(child: first), gap, Expanded(child: second)]));
    }
    if (people > 4) {
      return Column(children: [
        ringsTile(grid: false),
        gap,
        IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(child: first), gap, Expanded(child: second)])),
      ]);
    }
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: ringsTile(grid: true)),
          gap,
          Expanded(child: Column(children: [Expanded(child: first), gap, Expanded(child: second)])),
        ],
      ),
    );
  }
}

class _TileLabel extends StatelessWidget {
  const _TileLabel({required this.icon, required this.label, required this.color});

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(color: color, fontWeight: FontWeight.w600)),
          ),
        ],
      );
}

class _BentoTile extends StatelessWidget {
  const _BentoTile({super.key, required this.icon, required this.label, required this.value, required this.onTap, this.sub, this.background, this.accent});

  final IconData icon;
  final String label;
  final String value;
  final String? sub;
  final Color? background;
  final Color? accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Semantics(
      button: true,
      child: HallyPressable(
        onTap: onTap,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(HallySpace.md - 2, HallySpace.sm + 4, HallySpace.md - 2, HallySpace.sm + 4),
          decoration: BoxDecoration(
            color: background ?? theme.colorScheme.surface,
            borderRadius: BorderRadius.circular(HallyRadius.lg),
            border: background == null ? Border.all(color: theme.colorScheme.outlineVariant) : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _TileLabel(icon: icon, label: label, color: accent ?? muted),
              const SizedBox(height: 6),
              Text(value, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600, height: 1.25)),
              if (sub case final s?) ...[
                const SizedBox(height: 2),
                Text(s, style: theme.textTheme.bodySmall?.copyWith(color: muted)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
