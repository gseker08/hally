import 'package:flutter/material.dart';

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
