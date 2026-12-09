import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/api/api_error_text.dart';
import '../../core/design/brand.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../exams/exams.dart';
import '../planning/planning_repository.dart';
import '../points/points_repository.dart';
import '../school/school.dart';
import 'approvals.dart';
import 'package:hally/core/design/icons.dart';

/// "⏳ Onay bekliyor" under a row a caregiver suggested.
class PendingPill extends StatelessWidget {
  const PendingPill({super.key, this.label});

  /// Overrides the text, e.g. "Sonucu Ayşe girdi".
  final String? label;

  @override
  Widget build(BuildContext context) =>
      HallyPill(label: label ?? AppLocalizations.of(context).changePending, color: HallyColors.apricot, icon: HallyIcons.hourglassHigh);
}

/// "Ayşe ekledi" under a record a caregiver or relative added.
class AddedByPill extends StatelessWidget {
  const AddedByPill({super.key, required this.name});

  final String name;

  @override
  Widget build(BuildContext context) =>
      HallyPill(label: AppLocalizations.of(context).changeAddedBy(name), color: HallyColors.mist, icon: HallyIcons.user);
}

/// The kind of a suggestion in words: "Yeni sınav", "Dersi kaldırma".
String changeKindLabel(AppLocalizations l10n, PendingChange c) => switch (c.kind) {
      ChangeKind.lessonSet => c.isDelete ? l10n.changeKindLessonClear : l10n.changeKindLessonSet,
      ChangeKind.examCreate => l10n.changeKindExamCreate,
      ChangeKind.examUpdate => l10n.changeKindExamUpdate,
      ChangeKind.examDelete => l10n.changeKindExamDelete,
      ChangeKind.examResult => l10n.changeKindExamResult,
      ChangeKind.habitCreate => l10n.changeKindHabitCreate,
      ChangeKind.habitDelete => l10n.changeKindHabitDelete,
      ChangeKind.taskCreate => l10n.changeKindTaskCreate,
      ChangeKind.choreCreate => l10n.changeKindChoreCreate,
      _ => c.kind,
    };

/// Sends a caregiver's suggestion and says "Onaya gönderildi". Returns false (after a snackbar) when it failed.
Future<bool> sendSuggestion(BuildContext context, WidgetRef ref, String familyId, String kind,
    {String? targetId, Map<String, dynamic> body = const {}}) async {
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  try {
    await ref.read(approvalsRepositoryProvider).propose(familyId, kind, targetId: targetId, body: body);
    ref.invalidate(pendingChangesProvider(familyId));
    messenger.showSnackBar(SnackBar(content: Text(l10n.changeSent)));
    return true;
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
    return false;
  }
}

/// Asks the caregiver before sending a delete suggestion.
Future<bool> confirmDeleteSuggestion(BuildContext context) async {
  final l10n = AppLocalizations.of(context);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      content: Text(l10n.changeDeleteAsk),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.cancel)),
        FilledButton(key: const Key('change.deleteAsk.send'), onPressed: () => Navigator.pop(ctx, true), child: Text(l10n.changeSend)),
      ],
    ),
  );
  return ok == true;
}

/// Reloads the lists a decided suggestion may have changed.
void refreshAfterDecision(WidgetRef ref, String familyId) {
  ref.invalidate(pendingChangesProvider(familyId));
  ref.invalidate(examsProvider(familyId));
  ref.invalidate(schoolProvider(familyId));
  ref.invalidate(todayProvider(familyId));
  ref.invalidate(pointsBoardProvider(familyId));
  ref.invalidate(tasksProvider);
}

/// On a parent's Today: what caregivers suggested, with Onayla / Reddet. Hidden when nothing waits.
class ParentApprovalsCard extends ConsumerWidget {
  const ParentApprovalsCard({super.key, required this.familyId});

  final String familyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final changes = ref.watch(pendingChangesProvider(familyId)).valueOrNull ?? const <PendingChange>[];
    if (changes.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HallySectionHeader(title: l10n.approvalsTitle, color: HallyColors.apricot, count: changes.length),
        for (final c in changes) _ApprovalRow(familyId: familyId, change: c),
      ],
    );
  }
}

/// Approves or rejects a caregiver's change: asks for the cherries first where the change gives some, shows the
/// result as a snack bar and refreshes what depends on it. Used by the approvals card and Today's suggestion shelf.
Future<void> decidePendingChange(BuildContext context, WidgetRef ref, String familyId, PendingChange c, bool approve) async {
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  int? cherries;
  if (approve && c.givesCherries) {
    cherries = await _pickCherries(context, c);
    if (cherries == null) return;
  }

  try {
    final repo = ref.read(approvalsRepositoryProvider);
    approve ? await repo.approve(familyId, c.id, cherries: cherries) : await repo.reject(familyId, c.id);
    messenger.showSnackBar(SnackBar(content: Text(approve ? l10n.changeApprovedSnack : l10n.changeRejectedSnack)));
  } catch (e) {
    final code = e is ApiException ? e.code : null;
    messenger.showSnackBar(SnackBar(
        content: Text(code == 'change.decided'
            ? l10n.changeAlreadyDecided
            : code == 'change.target_gone'
                ? l10n.changeTargetGone
                : apiErrorText(l10n, e))));
  } finally {
    refreshAfterDecision(ref, familyId);
  }
}

/// Exam result: 0 by default; cherry chore: what the caregiver suggested.
Future<int?> _pickCherries(BuildContext context, PendingChange c) async {
  final l10n = AppLocalizations.of(context);
  final suggested = c.kind == ChangeKind.choreCreate ? (c.payload['points'] as num?)?.toInt() ?? 1 : 0;
  final choices = c.kind == ChangeKind.choreCreate ? const [1, 2, 3, 5, 10] : const [0, 1, 2, 3, 5];
  var picked = choices.contains(suggested) ? suggested : choices.first;
  return showDialog<int>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        title: Text(l10n.changeCherriesTitle),
        content: Wrap(
          spacing: HallySpace.sm,
          runSpacing: HallySpace.sm,
          children: [
            for (final n in choices)
              ChoiceChip(
                key: Key('change.cherries.$n'),
                label: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (n == 0) Text(l10n.changeCherriesNone) else ...[Text('$n '), const CherryIcon(size: 14)],
                ]),
                selected: picked == n,
                onSelected: (_) => setLocal(() => picked = n),
              ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l10n.cancel)),
          FilledButton(key: const Key('change.cherries.ok'), onPressed: () => Navigator.pop(ctx, picked), child: Text(l10n.changeApprove)),
        ],
      ),
    ),
  );
}

class _ApprovalRow extends ConsumerStatefulWidget {
  const _ApprovalRow({required this.familyId, required this.change});

  final String familyId;
  final PendingChange change;

  @override
  ConsumerState<_ApprovalRow> createState() => _ApprovalRowState();
}

class _ApprovalRowState extends ConsumerState<_ApprovalRow> {
  bool _busy = false;

  Future<void> _decide(bool approve) async {
    setState(() => _busy = true);
    try {
      await decidePendingChange(context, ref, widget.familyId, widget.change, approve);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = widget.change;
    final detail = [changeKindLabel(l10n, c), if (c.childName != null) c.childName!].join(' · ');
    return Card(
      key: Key('change.${c.id}'),
      margin: const EdgeInsets.only(bottom: HallySpace.sm),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(HallyRadius.md),
        side: BorderSide(color: HallyColors.softOf(HallyColors.apricot, theme.brightness), width: 2),
      ),
      child: Padding(
        padding: const EdgeInsets.all(HallySpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              HallyAvatar(name: c.requestedByName, size: 36),
              const SizedBox(width: HallySpace.sm),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(c.title, style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text('${c.requestedByName} · $detail', style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                ]),
              ),
            ]),
            const SizedBox(height: HallySpace.sm),
            Row(children: [
              Expanded(
                child:
                    FilledButton(key: Key('change.approve.${c.id}'), onPressed: _busy ? null : () => _decide(true), child: Text(l10n.changeApprove)),
              ),
              const SizedBox(width: HallySpace.sm),
              Expanded(
                child:
                    OutlinedButton(key: Key('change.reject.${c.id}'), onPressed: _busy ? null : () => _decide(false), child: Text(l10n.changeReject)),
              ),
            ]),
          ],
        ),
      ),
    );
  }
}

/// On a caregiver's Today: their own suggestions still waiting, each with "Geri al".
class MyPendingChangesCard extends ConsumerWidget {
  const MyPendingChangesCard({super.key, required this.familyId});

  final String familyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final changes = ref.watch(pendingChangesProvider(familyId)).valueOrNull ?? const <PendingChange>[];
    if (changes.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HallySectionHeader(title: l10n.myPendingTitle, color: HallyColors.apricot, count: changes.length),
        Card(
          margin: const EdgeInsets.only(bottom: HallySpace.sm),
          child: Column(children: [
            for (final c in changes)
              ListTile(
                key: Key('myChange.${c.id}'),
                title: Text(c.title),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Wrap(spacing: HallySpace.sm, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    Text([changeKindLabel(l10n, c), if (c.childName != null) c.childName!].join(' · '), style: theme.textTheme.bodySmall),
                    const PendingPill(),
                  ]),
                ),
                trailing: TextButton(
                  key: Key('myChange.withdraw.${c.id}'),
                  onPressed: () async {
                    try {
                      await ref.read(approvalsRepositoryProvider).withdraw(familyId, c.id);
                    } catch (_) {
                      // Already decided meanwhile: the reload shows how.
                    }
                    ref.invalidate(pendingChangesProvider(familyId));
                  },
                  child: Text(l10n.changeWithdraw),
                ),
              ),
          ]),
        ),
      ],
    );
  }
}
