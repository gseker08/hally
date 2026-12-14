import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart' show ApiException;
import '../../core/api/api_error_text.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/design/icons.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../expenses/expenses_repository.dart';
import '../expenses/expenses_screen.dart' show expenseMoney, expenseMonthKey;
import 'shopping_repository.dart';

/// On a relative's Today: "Dede ekledi, kim alacak?" with "Ben alırım", and this month's care costs for those who
/// share or may see them. Nothing shows when there is no open need and no visible cost.
class ElderNeedsCard extends ConsumerWidget {
  const ElderNeedsCard({super.key, required this.familyId, required this.personId});

  final String familyId;
  final String personId;

  static const _shown = 3;

  Future<void> _take(BuildContext context, WidgetRef ref, ShoppingItem item, {bool take = true}) async {
    final l10n = AppLocalizations.of(context);
    if (take) HallyHaptics.done();
    try {
      await ref.read(shoppingProvider(familyId).notifier).take(item.id, take: take);
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e is ApiException && e.code == 'shopping.already_taken' ? l10n.shoppingAlreadyTaken : apiErrorText(l10n, e))));
      ref.read(shoppingProvider(familyId).notifier).refresh();
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final me = ref.watch(meProvider).value;
    final open = [
      for (final i in ref.watch(shoppingProvider(familyId)).value?.open ?? const <ShoppingItem>[])
        if (i.forPersonId == personId) i,
    ]..sort((a, b) {
        // Today's needs and the ones nobody took first.
        final t = (b.neededToday ? 1 : 0).compareTo(a.neededToday ? 1 : 0);
        return t != 0 ? t : (a.isTaken ? 1 : 0).compareTo(b.isTaken ? 1 : 0);
      });
    final month = expenseMonthKey(DateTime.now());
    // 404 when this adult neither shares nor may see the costs: then no line at all.
    final costs = ref.watch(costSummaryProvider((familyId, month, personId))).value;
    final myShare = costs?.people.where((p) => p.userId == me?.id).firstOrNull?.share;
    final showCosts = costs != null && costs.total > 0;
    if (open.isEmpty && !showCosts) return const SizedBox.shrink();
    final money = expenseMoney(context);

    return Padding(
      padding: const EdgeInsets.only(top: HallySpace.md),
      child: Card(
        key: const Key('elderToday.needs'),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.sm, HallySpace.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (open.isNotEmpty) ...[
                Row(
                  children: [
                    const HallyIconBadge(icon: HallyIcons.basket, color: HallyModule.shopping, size: 32),
                    const SizedBox(width: HallySpace.sm),
                    Expanded(child: Text(l10n.elderNeedsTitle(open.length), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700))),
                    TextButton(
                      key: const Key('elderToday.needs.all'),
                      style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
                      onPressed: () => context.push('/shopping?person=$personId'),
                      child: Text(l10n.elderNeedsSeeAll),
                    ),
                  ],
                ),
                for (final item in open.take(_shown))
                  Padding(
                    padding: const EdgeInsets.only(top: HallySpace.xs),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(item.text, style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
                              Text(
                                [
                                  if (item.neededToday) l10n.shoppingToday,
                                  if (item.takenByUserId == me?.id)
                                    l10n.shoppingTakenByMe
                                  else if (item.takenByName != null)
                                    l10n.shoppingTakenBy(item.takenByName!.split(' ').first)
                                  else
                                    l10n.shoppingNoTaker,
                                ].join(' · '),
                                style: theme.textTheme.bodySmall
                                    ?.copyWith(color: !item.isTaken && item.neededToday ? HallyColors.readableOn(HallyColors.apricot, theme.brightness) : null),
                              ),
                            ],
                          ),
                        ),
                        if (!item.isTaken)
                          FilledButton(
                            key: Key('elderToday.needs.take.${item.id}'),
                            style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                            onPressed: () => _take(context, ref, item),
                            child: Text(l10n.shoppingTake),
                          )
                        else if (item.takenByUserId == me?.id)
                          TextButton(
                            key: Key('elderToday.needs.release.${item.id}'),
                            style: TextButton.styleFrom(minimumSize: const Size(0, 44)),
                            onPressed: () => _take(context, ref, item, take: false),
                            child: Text(l10n.shoppingRelease),
                          ),
                      ],
                    ),
                  ),
              ],
              if (showCosts) ...[
                if (open.isNotEmpty) const Divider(height: HallySpace.lg),
                HallyPressable(
                  key: const Key('elderToday.costs'),
                  onTap: () => context.push('/expenses/summary/$personId?month=$month'),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 44),
                    child: Row(
                      children: [
                        const HallyIconBadge(icon: HallyIcons.wallet, color: HallyColors.mint, size: 32),
                        const SizedBox(width: HallySpace.sm),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(l10n.elderCostsLine(money.format(costs.total)), style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
                              if (myShare != null && myShare > 0) Text(l10n.elderCostsMyShare(money.format(myShare)), style: theme.textTheme.bodySmall),
                            ],
                          ),
                        ),
                        const Icon(HallyIcons.caretRight, size: 18),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
