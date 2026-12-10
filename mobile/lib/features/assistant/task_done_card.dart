import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_error_text.dart';
import '../../core/design/icons.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../family/children.dart';
import '../planning/planning_repository.dart';

/// "Yüzme çantasını hazırladım": Hally found open tasks that match, and the parent confirms here. Nothing is completed
/// until they tap; completing goes through the normal tasks endpoint, so "Geri al" is a plain reopen.
class TaskDoneCard extends ConsumerStatefulWidget {
  const TaskDoneCard({super.key, required this.entryId, required this.familyId, required this.tasks});

  final String entryId;
  final String familyId;
  final List<TaskItem> tasks;

  @override
  ConsumerState<TaskDoneCard> createState() => _TaskDoneCardState();
}

class _TaskDoneCardState extends ConsumerState<TaskDoneCard> {
  final _done = <String>{};
  bool _dismissed = false;
  bool _busy = false;

  void _refresh() {
    ref.invalidate(tasksProvider((widget.familyId, 'Open')));
    ref.invalidate(tasksProvider((widget.familyId, 'Done')));
    ref.invalidate(todayProvider(widget.familyId));
  }

  Future<void> _complete(Iterable<TaskItem> tasks) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final repo = ref.read(planningRepositoryProvider);
    setState(() => _busy = true);
    try {
      for (final t in tasks) {
        if (_done.contains(t.id)) continue;
        await repo.completeTask(widget.familyId, t.id);
        if (mounted) setState(() => _done.add(t.id));
      }
      HallyHaptics.done();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
    }
    if (mounted) setState(() => _busy = false);
    _refresh();
  }

  Future<void> _undo() async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final repo = ref.read(planningRepositoryProvider);
    setState(() => _busy = true);
    try {
      for (final id in _done.toList()) {
        await repo.reopenTask(widget.familyId, id);
        if (mounted) setState(() => _done.remove(id));
      }
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
    }
    if (mounted) setState(() => _busy = false);
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final tasks = widget.tasks;
    final single = tasks.length == 1;
    final allDone = _done.length == tasks.length;
    final finished = allDone || _dismissed;

    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.88),
        child: Opacity(
          opacity: _dismissed ? 0.62 : 1,
          child: Card(
            key: Key('assistant.done.${widget.entryId}'),
            margin: const EdgeInsets.only(bottom: HallySpace.sm),
            child: Padding(
              padding: const EdgeInsets.all(HallySpace.md - 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (single)
                    _SingleTask(familyId: widget.familyId, task: tasks.first)
                  else
                    for (final (i, t) in tasks.indexed) ...[
                      if (i > 0) Divider(height: 1, color: theme.dividerColor),
                      _TaskRow(
                        key: Key('assistant.done.row.${t.id}'),
                        familyId: widget.familyId,
                        task: t,
                        done: _done.contains(t.id),
                        onTap: _busy || _done.contains(t.id) || _dismissed ? null : () => _complete([t]),
                      ),
                    ],
                  const SizedBox(height: HallySpace.sm + 4),
                  if (_dismissed)
                    Text(l10n.assistantDoneKept, style: theme.textTheme.bodySmall)
                  else if (allDone)
                    _DoneStrip(label: single ? l10n.assistantDoneCompleted : l10n.assistantDoneCompletedAll(tasks.length), onUndo: _busy ? null : _undo)
                  else if (!finished)
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton(
                            key: Key('assistant.done.confirm.${widget.entryId}'),
                            style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                            onPressed: _busy ? null : () => _complete(tasks),
                            child: Text(single ? l10n.assistantDoneConfirm : l10n.assistantDoneAll),
                          ),
                        ),
                        const SizedBox(width: HallySpace.sm),
                        Expanded(
                          child: OutlinedButton(
                            key: Key('assistant.done.dismiss.${widget.entryId}'),
                            style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                            onPressed: _busy ? null : () => setState(() => _dismissed = true),
                            child: Text(_done.isEmpty ? l10n.cancel : l10n.assistantDoneEnough),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String? _dueText(BuildContext context, TaskItem t) {
  final due = t.dueAt;
  if (due == null) return null;
  final locale = Localizations.localeOf(context).toLanguageTag();
  final now = DateTime.now();
  final today = due.year == now.year && due.month == now.month && due.day == now.day;
  final day = today ? AppLocalizations.of(context).calendarToday : DateFormat.MMMEd(locale).format(due);
  return t.allDay ? day : '$day ${DateFormat.Hm(locale).format(due)}';
}

class _SingleTask extends StatelessWidget {
  const _SingleTask({required this.familyId, required this.task});

  final String familyId;
  final TaskItem task;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final due = _dueText(context, task);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const HallyIconBadge(icon: HallyIcons.checkCircle, color: HallyModule.tasks, size: 40),
        const SizedBox(width: HallySpace.sm + 2),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              HallyPill(label: l10n.assistantDoneConfirm, color: HallyModule.tasks),
              const SizedBox(height: 6),
              Text(task.title, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ChildBadges(familyId: familyId, childIds: task.childIds, size: 20),
                  if (due != null) HallyPill(label: due, icon: HallyIcons.clock, color: HallyModule.calendar),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TaskRow extends StatelessWidget {
  const _TaskRow({super.key, required this.familyId, required this.task, required this.done, required this.onTap});

  final String familyId;
  final TaskItem task;
  final bool done;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final due = _dueText(context, task);
    final color = HallyColors.readableOn(HallyModule.tasks, theme.brightness);
    return Semantics(
      button: onTap != null,
      checked: done,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(HallyRadius.sm),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: HallySpace.sm),
            child: Row(
              children: [
                Icon(done ? HallyIcons.checkCircle : HallyIcons.circle, color: color, size: 26),
                const SizedBox(width: HallySpace.sm + 2),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(task.title,
                          style: theme.textTheme.bodyLarge?.copyWith(
                              fontWeight: FontWeight.w700, decoration: done ? TextDecoration.lineThrough : null)),
                      if (task.childIds.isNotEmpty || due != null) ...[
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            ChildBadges(familyId: familyId, childIds: task.childIds, size: 18),
                            if (due != null) Text(due, style: theme.textTheme.bodySmall),
                          ],
                        ),
                      ],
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

class _DoneStrip extends StatelessWidget {
  const _DoneStrip({required this.label, required this.onUndo});

  final String label;
  final VoidCallback? onUndo;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final fg = HallyColors.readableOn(HallyModule.tasks, theme.brightness);
    return Container(
      constraints: const BoxConstraints(minHeight: 44),
      padding: const EdgeInsets.only(left: HallySpace.md),
      decoration: BoxDecoration(
        color: HallyColors.softOf(HallyModule.tasks, theme.brightness),
        borderRadius: BorderRadius.circular(HallyRadius.sm),
      ),
      child: Row(
        children: [
          Icon(HallyIcons.check, size: 18, color: fg),
          const SizedBox(width: 6),
          Expanded(child: Text(label, style: theme.textTheme.labelLarge?.copyWith(color: fg, fontWeight: FontWeight.w700))),
          TextButton(
            key: const Key('assistant.done.undo'),
            style: TextButton.styleFrom(minimumSize: const Size(44, 44), foregroundColor: fg),
            onPressed: onUndo,
            child: Text(l10n.taskReopen),
          ),
        ],
      ),
    );
  }
}
