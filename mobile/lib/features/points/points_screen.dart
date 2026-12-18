import 'package:flutter/material.dart';
import '../../core/design/sheet_close.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/design/brand.dart';
import '../../core/design/celebrate.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../family/children.dart';
import '../family/family_repository.dart';
import '../approvals/approval_widgets.dart';
import '../approvals/approvals.dart';
import 'points_repository.dart';
import '../../core/api/api_error_text.dart';
import 'package:hally/core/design/icons.dart';

/// Chore stars for one child at a time: balance, today's chores to tick, rewards to spend stars on.
class PointsScreen extends ConsumerStatefulWidget {
  const PointsScreen({super.key, this.initialChildId});

  /// Opens on this child (from a cherry chore row on Today or Görevler).
  final String? initialChildId;

  @override
  ConsumerState<PointsScreen> createState() => _PointsScreenState();
}

class _PointsScreenState extends ConsumerState<PointsScreen> {
  late String? _childId = widget.initialChildId;
  bool _busy = false;

  Future<void> _act(String familyId, Future<void> Function(PointsRepository repo) action) async {
    setState(() => _busy = true);
    try {
      await action(ref.read(pointsRepositoryProvider));
      ref.invalidate(pointsBoardProvider(familyId));
    } catch (e) {
      if (mounted) {
        final l10n = AppLocalizations.of(context);
        final text = e is ApiException && e.code == 'points.not_enough' ? l10n.pointsNotEnough : apiErrorText(l10n, e);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());
    final children = watchChildren(ref, familyId);
    final board = ref.watch(pointsBoardProvider(familyId));
    final child = children.where((c) => c.id == _childId).firstOrNull ?? children.firstOrNull;
    final mode = ref.watch(editModeProvider);
    final family = ref.watch(familyProvider(familyId)).value;
    final pendingChores = pendingOf(ref.watch(pendingChangesProvider(familyId)).value, {ChangeKind.choreCreate});

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.pointsTitle),
        actions: [
          if (child != null)
            IconButton(
              key: const Key('points.history'),
              tooltip: l10n.pointsHistory,
              icon: const Icon(HallyIcons.clockCounterClockwise),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PointsHistoryScreen(familyId: familyId, child: child))),
            ),
        ],
      ),
      floatingActionButton: children.isEmpty || mode == EditMode.none
          ? null
          : FloatingActionButton.extended(
              key: const Key('points.add'),
              onPressed: () async {
                if (await showAddPointsItemSheet(context, familyId: familyId, children: children, childId: child?.id) == true) {
                  ref.invalidate(pointsBoardProvider(familyId));
                }
              },
              icon: const Icon(HallyIcons.plus),
              label: Text(l10n.pointsAdd),
            ),
      body: child == null
          ? HallyEmptyState(icon: HallyIcons.star, title: l10n.pointsTitle, body: l10n.pointsNoChildren)
          : board.when(
              loading: () => const HallyLoading(),
              error: (e, _) => HallyErrorState(error: e, onRetry: () => ref.invalidate(pointsBoardProvider(familyId))),
              data: (b) {
                final mine = b.of(child.id);
                final chores = b.chores.where((c) => c.isFor(child.id)).toList();
                final waiting = [for (final p in pendingChores) if (p.childId == null || p.childId == child.id) p];
                return ListView(
                  padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, 120),
                  children: [
                    if (children.length > 1)
                      Wrap(
                        spacing: HallySpace.sm,
                        children: [
                          for (final c in children)
                            ChoiceChip(
                              key: Key('points.child.${c.id}'),
                              avatar: ChildBadge(child: c, size: 22),
                              showCheckmark: false,
                              label: Text(c.firstName),
                              selected: c.id == child.id,
                              onSelected: (_) => setState(() => _childId = c.id),
                            ),
                        ],
                      ),
                    const SizedBox(height: HallySpace.sm),
                    Card(
                      color: HallyColors.softOf(HallyModule.rewards, Theme.of(context).brightness),
                      child: Padding(
                        padding: const EdgeInsets.all(HallySpace.lg),
                        child: Row(
                          children: [
                            const CherryIcon(size: 44),
                            const SizedBox(width: HallySpace.md),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(l10n.pointsBalance(mine.balance), key: const Key('points.balance'),
                                      style: theme.textTheme.headlineSmall?.copyWith(color: Theme.of(context).colorScheme.onSurface, fontWeight: FontWeight.w700)),
                                  Text(l10n.pointsThisWeek(mine.weekPoints), style: theme.textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: HallySpace.md),
                    Text(l10n.pointsChoresToday, style: theme.textTheme.titleMedium),
                    if (chores.isEmpty && waiting.isEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: HallySpace.sm), child: Text(l10n.pointsNoChores)),
                    for (final p in waiting)
                      Card(
                        key: Key('points.pending.${p.id}'),
                        child: ListTile(
                          leading: const Icon(HallyIcons.hourglassHigh, color: HallyColors.apricot),
                          title: Text(p.title),
                          subtitle: const Align(alignment: AlignmentDirectional.centerStart, child: PendingPill()),
                          trailing: _Stars((p.payload['points'] as num?)?.toInt() ?? 1),
                        ),
                      ),
                    for (final c in chores)
                      Dismissible(
                        key: Key('points.chore.${c.id}'),
                        direction: ref.watch(isCaregiverProvider) ? DismissDirection.none : DismissDirection.endToStart,
                        background: _deleteBackground(),
                        onDismissed: (_) => _act(familyId, (r) => r.deleteChore(familyId, c.id)),
                        child: Card(
                          child: Builder(builder: (row) => CheckboxListTile(
                            key: Key('points.done.${c.id}'),
                            value: mine.doneToday.containsKey(c.id),
                            onChanged: _busy
                                ? null
                                : (v) => _act(familyId, (r) async {
                                      final entry = mine.doneToday[c.id];
                                      if (entry != null) {
                                        await r.undo(familyId, child.id, entry);
                                        return;
                                      }
                                      await r.done(familyId, child.id, c.id);
                                      HallyHaptics.done();
                                      final at = row.mounted ? centerOf(row) : null;
                                      if (at != null && row.mounted) showDoneBurst(row, center: at, color: HallyColors.cherry);
                                    }),
                            title: Text(c.title),
                            subtitle: addedByCaregiver(family, c.createdByUserId) == null
                                ? null
                                : Align(alignment: AlignmentDirectional.centerStart, child: AddedByPill(name: addedByCaregiver(family, c.createdByUserId)!)),
                            secondary: _Stars(c.points),
                          )),
                        ),
                      ),
                    const SizedBox(height: HallySpace.md),
                    Text(l10n.pointsRewards, style: theme.textTheme.titleMedium),
                    if (b.rewards.isEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: HallySpace.sm), child: Text(l10n.pointsNoRewards)),
                    for (final r in b.rewards)
                      Dismissible(
                        key: Key('points.reward.${r.id}'),
                        direction: ref.watch(isCaregiverProvider) ? DismissDirection.none : DismissDirection.endToStart,
                        background: _deleteBackground(),
                        onDismissed: (_) => _act(familyId, (repo) => repo.deleteReward(familyId, r.id)),
                        child: Card(
                          child: ListTile(
                            leading: _Stars(r.cost),
                            title: Text(r.title),
                            subtitle: mine.balance < r.cost ? Text(l10n.pointsMissing(r.cost - mine.balance)) : null,
                            trailing: ref.watch(isCaregiverProvider) ? null : FilledButton(
                              key: Key('points.redeem.${r.id}'),
                              style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
                              onPressed: _busy || mine.balance < r.cost ? null : () => _act(familyId, (repo) => repo.redeem(familyId, child.id, r.id)),
                              child: Text(l10n.pointsRedeem),
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
    );
  }

  Widget _deleteBackground() => Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.symmetric(horizontal: HallySpace.lg),
        child: Icon(HallyIcons.trash, color: Theme.of(context).colorScheme.onSurfaceVariant),
      );
}

class _Stars extends StatelessWidget {
  const _Stars(this.count);

  final int count;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CherryIcon(size: 20),
          Text('$count', style: Theme.of(context).textTheme.titleSmall),
        ],
      );
}

/// A child's star ledger, newest first, with undo.
class PointsHistoryScreen extends ConsumerWidget {
  const PointsHistoryScreen({super.key, required this.familyId, required this.child});

  final String familyId;
  final ChildProfile child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final key = (familyId, child.id);
    final history = ref.watch(pointsHistoryProvider(key));
    final locale = Localizations.localeOf(context).toLanguageTag();
    return Scaffold(
      appBar: AppBar(title: Text('${child.firstName} · ${l10n.pointsHistory}')),
      body: history.when(
        loading: () => const HallyLoading(),
        error: (e, _) => HallyErrorState(error: e, onRetry: () => ref.invalidate(pointsHistoryProvider(key))),
        data: (entries) => entries.isEmpty
            ? HallyEmptyState(icon: HallyIcons.star, title: l10n.pointsHistory, body: l10n.pointsNoHistory)
            : ListView(
                padding: const EdgeInsets.all(HallySpace.md),
                children: [
                  for (final e in entries)
                    ListTile(
                      key: Key('points.entry.${e.id}'),
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(e.kind == 'Reward' ? HallyIcons.gift : HallyIcons.checkCircle,
                          color: e.kind == 'Reward' ? HallyColors.rose : HallyColors.mintDeep),
                      title: Text(e.kind == 'Mood' ? l10n.moodCherryTitle : e.title),
                      subtitle: Text([DateFormat.MMMd(locale).add_Hm().format(e.at), if (e.byName != null) e.byName!].join(' · ')),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(e.points > 0 ? '+${e.points}' : '${e.points}', style: Theme.of(context).textTheme.titleMedium),
                          if (!ref.watch(isCaregiverProvider))
                          IconButton(
                            key: Key('points.undo.${e.id}'),
                            tooltip: l10n.pointsUndo,
                            icon: const Icon(HallyIcons.arrowCounterClockwise),
                            onPressed: () async {
                              await ref.read(pointsRepositoryProvider).undo(familyId, child.id, e.id);
                              ref.invalidate(pointsHistoryProvider(key));
                              ref.invalidate(pointsBoardProvider(familyId));
                            },
                          ),
                        ],
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}

/// Add a chore (stars, for one child or all) or a reward (cost).
Future<bool?> showAddPointsItemSheet(BuildContext context, {required String familyId, required List<ChildProfile> children, String? childId}) =>
    showModalBottomSheet<bool>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => withSheetClose(sheetContext, _AddItemSheet(familyId: familyId, children: children, childId: childId)),
    );

class _AddItemSheet extends ConsumerStatefulWidget {
  const _AddItemSheet({required this.familyId, required this.children, this.childId});

  final String familyId;
  final List<ChildProfile> children;

  /// The child on screen; a caregiver's chore suggestion is for them unless another is picked.
  final String? childId;

  @override
  ConsumerState<_AddItemSheet> createState() => _AddItemSheetState();
}

class _AddItemSheetState extends ConsumerState<_AddItemSheet> {
  bool _reward = false;
  int _stars = 5;

  /// Extra screen minutes this reward gives (null: an ordinary reward).
  int? _screenMinutes;
  String? _childId;
  final _title = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // A caregiver's chore is for one child: the one on screen to start with.
    if (ref.read(editModeProvider) == EditMode.suggest) _childId = widget.childId ?? widget.children.firstOrNull?.id;
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    final title = _title.text.trim();
    if (title.isEmpty) {
      setState(() => _error = l10n.pointsTitleRequired);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    if (ref.read(editModeProvider) == EditMode.suggest) {
      // A caregiver suggests chores (never rewards); a parent sets the cherries when approving.
      final sent = await sendSuggestion(context, ref, widget.familyId, ChangeKind.choreCreate,
          body: {'chore': {'title': title, 'points': _stars, 'childId': _childId ?? widget.childId}});
      if (!mounted) return;
      sent ? Navigator.pop(context, false) : setState(() => _busy = false);
      return;
    }
    try {
      final repo = ref.read(pointsRepositoryProvider);
      _reward
          ? await repo.addReward(widget.familyId, title: title, cost: _stars, screenMinutes: _screenMinutes)
          : await repo.addChore(widget.familyId, title: title, points: _stars, childId: _childId);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = apiErrorText(l10n, e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final max = _reward ? 1000 : 50;
    final suggest = ref.watch(editModeProvider) == EditMode.suggest;
    final step = _reward ? 5 : 1;
    return Padding(
      padding: EdgeInsets.fromLTRB(HallySpace.lg, 0, HallySpace.lg, HallySpace.lg + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!suggest) SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(value: false, label: HallySegmentLabel(l10n.pointsChore), icon: const Icon(HallyIcons.checkCircle)),
              ButtonSegment(value: true, label: HallySegmentLabel(l10n.pointsReward), icon: const Icon(HallyIcons.gift)),
            ],
            selected: {_reward},
            onSelectionChanged: (v) => setState(() {
              _reward = v.first;
              _stars = _reward ? 20 : 5;
              _screenMinutes = null;
            }),
          ),
          const SizedBox(height: HallySpace.md),
          TextField(
            key: const Key('points.title'),
            controller: _title,
            maxLength: 60,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(labelText: _reward ? l10n.pointsRewardHint : l10n.pointsChoreHint),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton.filledTonal(
                key: const Key('points.minus'),
                onPressed: _stars > 1 ? () => setState(() => _stars = (_stars - step).clamp(1, max)) : null,
                icon: const Icon(HallyIcons.minus),
              ),
              SizedBox(
                width: 110,
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  const CherryIcon(size: 24),
                  Text('$_stars', key: const Key('points.value'), style: theme.textTheme.headlineSmall),
                ]),
              ),
              IconButton.filledTonal(
                key: const Key('points.plus'),
                onPressed: _stars < max ? () => setState(() => _stars = (_stars + step).clamp(1, max)) : null,
                icon: const Icon(HallyIcons.plus),
              ),
            ],
          ),
          if (_reward) ...[
            SwitchListTile(
              key: const Key('points.screen'),
              contentPadding: EdgeInsets.zero,
              secondary: const Icon(HallyIcons.deviceMobile),
              title: Text(l10n.pointsScreenReward),
              subtitle: Text(l10n.pointsScreenRewardBody),
              value: _screenMinutes != null,
              onChanged: (v) => setState(() {
                _screenMinutes = v ? 15 : null;
                if (v && _title.text.trim().isEmpty) _title.text = l10n.pointsScreenMinutes(15);
              }),
            ),
            if (_screenMinutes != null)
              Wrap(spacing: HallySpace.sm, children: [
                for (final m in const [15, 30, 60])
                  ChoiceChip(
                    label: Text(l10n.kidMinutes(m)),
                    selected: _screenMinutes == m,
                    onSelected: (_) => setState(() {
                      if (_title.text == l10n.pointsScreenMinutes(_screenMinutes!)) _title.text = l10n.pointsScreenMinutes(m);
                      _screenMinutes = m;
                    }),
                  ),
              ]),
          ],
          if (!_reward && widget.children.length > 1) ...[
            const SizedBox(height: HallySpace.sm),
            Wrap(
              spacing: HallySpace.sm,
              children: [
                if (!suggest) ChoiceChip(label: Text(l10n.pointsEveryone), selected: _childId == null, onSelected: (_) => setState(() => _childId = null)),
                for (final c in widget.children)
                  ChoiceChip(label: Text(c.firstName), selected: _childId == c.id, onSelected: (_) => setState(() => _childId = c.id)),
              ],
            ),
          ],
          if (_error != null) Text(_error!, style: theme.textTheme.bodySmall?.copyWith(color: HallyColors.accent(HallyColors.error, theme.brightness))),
          const SizedBox(height: HallySpace.md),
          FilledButton(key: const Key('points.save'), onPressed: _busy ? null : _save, child: Text(suggest ? l10n.changeSend : l10n.eventSave)),
        ],
      ),
    );
  }
}
