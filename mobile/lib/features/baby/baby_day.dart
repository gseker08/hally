import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/design/icons.dart';
import '../../core/design/tokens.dart';
import '../../core/locale/units.dart';
import '../../l10n/gen/app_localizations.dart';
import '../family/children.dart';
import '../family/family_repository.dart';
import '../feeding/feeding_repository.dart';
import '../feeding/feeding_screen.dart' show feedingAgo, feedingKindsFor, feedingSideLabel, showAddFeedingSheet;
import '../sleep/sleep_repository.dart';
import 'diaper.dart';
import 'night_rota.dart' show NightTonightCard;

/// "3 günlük", "4 haftalık", "5 aylık" from the birth day.
String babyAge(AppLocalizations l10n, DateTime bornOn, DateTime now) {
  final days = DateUtils.dateOnly(now).difference(DateUtils.dateOnly(bornOn)).inDays.clamp(0, 9999);
  if (days < 14) return l10n.babyAgeDays(days);
  if (days < 91) return l10n.babyAgeWeeks(days ~/ 7);
  return l10n.babyAgeMonths(days ~/ 30);
}

/// On Today: one "Bebeğin günü" card for each baby in its first year (twins: two).
class BabyDayCards extends ConsumerWidget {
  const BabyDayCards({super.key, required this.familyId, this.now});

  final String familyId;

  /// Injected in tests.
  final DateTime? now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = now ?? DateTime.now();
    final babies = watchChildren(ref, familyId).where((c) => c.isBaby(t) && !c.paused).toList();
    if (babies.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final c in babies) BabyDayCard(familyId: familyId, child: c, now: t),
      NightTonightCard(familyId: familyId),
    ]);
  }
}

/// "Bebeğin günü · Can · 4 haftalık": the last breast feed, bottle, sleep and diaper, each one tap away.
class BabyDayCard extends ConsumerWidget {
  const BabyDayCard({super.key, required this.familyId, required this.child, this.now});

  final String familyId;
  final ChildProfile child;
  final DateTime? now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final lang = langOf(context);
    final t = now ?? DateTime.now();
    final c = child;
    final feeding = ref.watch(feedingStatusProvider(familyId)).value?[c.id];
    final sleep = ref.watch(sleepStatusProvider(familyId)).value?[c.id];
    final diaper = ref.watch(diaperStatusProvider(familyId)).value?[c.id];
    String hm(DateTime d) => DateFormat.Hm(Localizations.localeOf(context).toLanguageTag()).format(d);
    String ago(DateTime d) => feedingAgo(d, t, lang: lang);

    final breast = feeding?.lastBreast;
    final bottle = feeding?.lastBottle;
    final asleep = sleep?.asleep;
    final woke = sleep?.lastSleep?.endedAt;

    Future<void> feed(String kind) async {
      if (await showAddFeedingSheet(context, familyId: familyId, childId: c.id, kind: kind, nextSide: feeding?.nextSide, kinds: feedingKindsFor(c, t)) == true) {
        ref.invalidate(feedingStatusProvider(familyId));
      }
    }

    final tiles = [
      _Tile(
        key: Key('babyDay.breast.${c.id}'),
        icon: HallyIcons.heart,
        color: HallyModule.feeding,
        title: l10n.feedingBreast,
        line: breast == null ? l10n.babyNoneYet : l10n.babyBreastLine(ago(breast.at), feedingSideLabel(l10n, breast.side)),
        onTap: () => feed('Breast'),
      ),
      _Tile(
        key: Key('babyDay.bottle.${c.id}'),
        icon: HallyIcons.drop,
        color: HallyModule.messages,
        title: l10n.feedingBottle,
        line: bottle == null ? l10n.babyNoneYet : l10n.babyBottleLine(hm(bottle.at), bottle.amountMl ?? 0),
        onTap: () => feed('Bottle'),
      ),
      _Tile(
        key: Key('babyDay.sleep.${c.id}'),
        icon: HallyIcons.moon,
        color: HallyModule.sleep,
        title: l10n.sleepTitle,
        line: asleep != null
            ? l10n.babyAsleepNow(ago(asleep.startedAt))
            : woke != null
                ? l10n.babyAwakeFor(ago(woke))
                : l10n.babyNoneYet,
        onTap: () => context.push('/sleep?child=${c.id}'),
      ),
      _Tile(
        key: Key('babyDay.diaper.${c.id}'),
        icon: HallyIcons.baby,
        color: HallyModule.diaper,
        title: l10n.diaperTitle,
        line: diaper?.last == null ? l10n.babyNoneYet : l10n.babyDiaperLine(diaper!.today, hm(diaper.last!.at)),
        onTap: () => showDiaperSheet(context, familyId: familyId, child: c),
        onLongPress: () => context.push('/diaper?child=${c.id}'),
      ),
    ];

    return Padding(
      key: Key('babyDay.${c.id}'),
      padding: const EdgeInsets.only(top: HallySpace.md),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(l10n.babyDayTitle, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
              if (c.bornOn != null)
                Text('${c.firstName} · ${babyAge(l10n, c.bornOn!, t)}',
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            ]),
          ),
          TextButton(
            key: Key('babyDay.diaperAll.${c.id}'),
            style: TextButton.styleFrom(minimumSize: const Size(0, 44)),
            onPressed: () => context.push('/diaper?child=${c.id}'),
            child: Text(l10n.diaperHistory),
          ),
        ]),
        const SizedBox(height: HallySpace.sm),
        for (final (n, pair) in [(0, tiles.sublist(0, 2)), (1, tiles.sublist(2))]) ...[
          if (n > 0) const SizedBox(height: HallySpace.sm),
          IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(child: pair[0]),
              const SizedBox(width: HallySpace.sm),
              Expanded(child: pair[1]),
            ]),
          ),
        ],
      ]),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({super.key, required this.icon, required this.color, required this.title, required this.line, required this.onTap, this.onLongPress});

  final IconData icon;
  final Color color;
  final String title;
  final String line;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final b = theme.brightness;
    return Material(
      color: HallyColors.softOf(color, b),
      borderRadius: BorderRadius.circular(HallyRadius.lg),
      child: InkWell(
        borderRadius: BorderRadius.circular(HallyRadius.lg),
        onTap: onTap,
        onLongPress: onLongPress,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 96),
          child: Padding(
            padding: const EdgeInsets.all(HallySpace.md),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(icon, size: 22, color: HallyColors.readableOn(color, b)),
              const SizedBox(height: HallySpace.xs),
              Text(title, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              Text(line, maxLines: 2, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            ]),
          ),
        ),
      ),
    );
  }
}
