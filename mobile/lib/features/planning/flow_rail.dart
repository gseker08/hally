import 'package:flutter/material.dart';

import '../../core/design/icons.dart';
import '../../core/design/tokens.dart';
import '../../core/text/locale_case.dart';
import '../../l10n/gen/app_localizations.dart';

/// The v4 day rail, shared by Today's "Günün akışı" and the Calendar's day: one row per item, the time on the left,
/// a dot on the rail that says what it is (event lavender, task sage, late orange), then the item's own card.
class FlowRow extends StatelessWidget {
  const FlowRow({super.key, required this.time, required this.color, required this.first, required this.last, required this.child});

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

/// "GÜN İÇİNDE": the rail's second part, for things without a time.
class FlowLaterHeader extends StatelessWidget {
  const FlowLaterHeader({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(FlowRow.railLeft, HallySpace.sm, 0, HallySpace.xs),
      child: Text(upperCaseFor(AppLocalizations.of(context).flowLater, Localizations.localeOf(context)),
          style: theme.textTheme.labelSmall?.copyWith(letterSpacing: 1, fontWeight: FontWeight.w800, color: theme.colorScheme.onSurfaceVariant)),
    );
  }
}

/// Today shows only the newest [todayOverdueShown] overdue tasks; older ones fold into this one row, which opens Tasks. A family
/// that never ticks its tasks off would otherwise get hundreds of cards on Today (performance test 2026-12-11).
const todayOverdueShown = 5;

/// The overdue tasks Today draws: the newest [todayOverdueShown] (the list comes oldest first) and how many are folded.
(List<T> shown, int folded) foldOverdue<T>(List<T> overdue) {
  if (overdue.length <= todayOverdueShown) return (overdue, 0);
  return (overdue.sublist(overdue.length - todayOverdueShown), overdue.length - todayOverdueShown);
}

/// "+12 eski geciken görev · Görevler'de gör".
class FlowMoreOverdue extends StatelessWidget {
  const FlowMoreOverdue({super.key, required this.count, required this.onTap});

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final b = theme.brightness;
    final accent = HallyColors.accent(HallyColors.apricot, b);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: HallySpace.xs),
      child: Material(
        color: accent.withValues(alpha: b == Brightness.dark ? 0.16 : 0.10),
        borderRadius: BorderRadius.circular(HallyRadius.md),
        child: InkWell(
          key: const Key('today.moreOverdue'),
          borderRadius: BorderRadius.circular(HallyRadius.md),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: HallySpace.md, vertical: HallySpace.sm + 2),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(l10n.todayMoreOverdue(count),
                      style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700, color: theme.colorScheme.onSurface)),
                  const SizedBox(height: 2),
                  Text(l10n.todayMoreOverdueAction, style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700, color: accent)),
                ]),
              ),
              Icon(HallyIcons.caretRight, size: 18, color: accent),
            ]),
          ),
        ),
      ),
    );
  }
}
