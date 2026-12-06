import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_error_text.dart';
import '../../core/design/brand.dart';
import '../../core/design/icons.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../family/children.dart';
import '../family/family_repository.dart';
import 'points_repository.dart';

/// One child's cherry chore for today: the chore, whose it is, and the ledger line if it is already ticked.
class ChoreToday {
  const ChoreToday({required this.chore, required this.child, this.entryId});

  final Chore chore;
  final ChildProfile child;

  /// Set when the chore was ticked today (the ledger line, to undo).
  final String? entryId;

  bool get done => entryId != null;
}

/// Today's cherry chores, one row per child and chore (a chore for "Herkes" gives a row for every child), filtered
/// by the child chip: a child's chip shows that child's rows. Chores live in the cherry ledger, not in tasks, so
/// ticking one here is the same as ticking it on Kirazlar (once per child per day, no double cherries).
List<ChoreToday> choresToday(WidgetRef ref, String familyId, {bool filtered = true}) {
  final board = ref.watch(pointsBoardProvider(familyId)).valueOrNull;
  if (board == null || board.chores.isEmpty) return const [];
  final selected = filtered ? ref.watch(childFilterProvider) : null;
  final children = watchChildren(ref, familyId);
  return [
    for (final child in children)
      if (selected == null || selected == child.id || !children.any((c) => c.id == selected))
        for (final chore in board.chores)
          if (chore.isFor(child.id) && board.children.any((p) => p.childId == child.id))
            ChoreToday(chore: chore, child: child, entryId: board.of(child.id).doneToday[chore.id]),
  ];
}

/// "Kiraz görevleri" on Today and in Görevler: open rows first, ticked ones faded below ([showDone]).
class CherryChoresSection extends ConsumerWidget {
  const CherryChoresSection({super.key, required this.familyId, this.showOpen = true, this.showDone = true, this.header = true});

  final String familyId;
  final bool showOpen;
  final bool showDone;
  final bool header;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final all = choresToday(ref, familyId);
    final rows = [
      if (showOpen) ...all.where((c) => !c.done),
      if (showDone) ...all.where((c) => c.done),
    ];
    if (rows.isEmpty) return const SizedBox.shrink();
    final open = all.where((c) => !c.done).length;
    return Column(
      key: const Key('cherryChores'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (header) HallySectionHeader(title: l10n.cherryChoresTitle, color: HallyModule.rewards, count: showOpen ? open : rows.length),
        for (final r in rows) CherryChoreTile(familyId: familyId, item: r),
      ],
    );
  }
}

/// A cherry chore row: the circle ticks it (cherries go to the child at once, with "Geri al" in the toast); tapping
/// the row opens Kirazlar on that child.
class CherryChoreTile extends ConsumerStatefulWidget {
  const CherryChoreTile({super.key, required this.familyId, required this.item});

  final String familyId;
  final ChoreToday item;

  @override
  ConsumerState<CherryChoreTile> createState() => _CherryChoreTileState();
}

class _CherryChoreTileState extends ConsumerState<CherryChoreTile> {
  bool _busy = false;

  Future<void> _tick() async {
    if (_busy || widget.item.done) return;
    HapticFeedback.lightImpact();
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppLocalizations.of(context);
    final container = ProviderScope.containerOf(context);
    final repo = ref.read(pointsRepositoryProvider);
    final familyId = widget.familyId;
    final item = widget.item;
    try {
      final board = await repo.done(familyId, item.child.id, item.chore.id);
      final entry = board.of(item.child.id).doneToday[item.chore.id];
      container.invalidate(pointsBoardProvider(familyId));
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(
        content: Text('🍒  ${l10n.cherryChoreDoneToast(item.child.firstName, item.chore.points)}'),
        duration: const Duration(seconds: 4),
        action: entry == null
            ? null
            : SnackBarAction(
                key: const Key('cherryChore.undo'),
                label: l10n.pointsUndo,
                onPressed: () async {
                  try {
                    await repo.undo(familyId, item.child.id, entry);
                  } catch (e) {
                    messenger.showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
                  }
                  container.invalidate(pointsBoardProvider(familyId));
                },
              ),
      ));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final item = widget.item;
    final done = item.done;
    final accent = HallyColors.accent(HallyModule.rewards, b);
    return AnimatedOpacity(
      opacity: done ? 0.55 : 1,
      duration: HallyMotion.medium,
      child: Card(
        child: InkWell(
          key: Key('cherryChore.${item.child.id}.${item.chore.id}'),
          onTap: () => context.push('/stars?child=${item.child.id}'),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(HallySpace.md - 10, HallySpace.md - 12, HallySpace.md, HallySpace.md - 12),
            child: Row(
              children: [
                IconButton(
                  key: Key('cherryChore.${item.child.id}.${item.chore.id}.check'),
                  tooltip: l10n.taskComplete,
                  onPressed: done || _busy ? null : _tick,
                  icon: AnimatedContainer(
                    duration: HallyMotion.medium,
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: done ? accent : Colors.transparent,
                      border: Border.all(color: accent, width: 2.2),
                    ),
                    child: done ? Icon(HallyIcons.check, size: 18, color: theme.colorScheme.surface) : null,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    item.chore.title,
                    style: theme.textTheme.titleMedium!.copyWith(
                      decoration: done ? TextDecoration.lineThrough : null,
                      decorationColor: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                ChildBadge(child: item.child, size: 22),
                const SizedBox(width: HallySpace.sm),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(color: HallyColors.softOf(HallyModule.rewards, b), borderRadius: BorderRadius.circular(HallyRadius.pill)),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const CherryIcon(size: 16),
                      const SizedBox(width: 3),
                      Text('${item.chore.points}', style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w800)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
