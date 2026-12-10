import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/auth/auth_repository.dart';
import '../../core/design/celebrate.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../elder/elder.dart';
import '../family/children.dart';
import '../family/family_repository.dart';
import '../notifications/reminder_sheet.dart';
import '../points/cherry_chores_today.dart';
import '../points/points_repository.dart' show pointsBoardProvider;
import '../sharing/helper_share_sheet.dart';
import '../sharing/sharing_repository.dart';
import '../notifications/notification_routes.dart';
import 'assignee_badge.dart';
import 'planning_repository.dart';
import 'task_sheet.dart';
import '../../core/api/api_error_text.dart';
import '../approvals/approval_widgets.dart';
import '../approvals/approvals.dart';
import 'package:hally/core/design/icons.dart';

/// All family tasks: open (by due date) and done, with quick add.
class TasksScreen extends ConsumerStatefulWidget {
  const TasksScreen({super.key, this.openTaskId});

  /// A tapped reminder: opens this task's card (or goes back to Today when it was deleted or is not visible).
  final String? openTaskId;

  @override
  ConsumerState<TasksScreen> createState() => _TasksScreenState();
}

class _TasksScreenState extends ConsumerState<TasksScreen> {
  String _state = 'Open';

  @override
  void initState() {
    super.initState();
    if (widget.openTaskId != null) WidgetsBinding.instance.addPostFrameCallback((_) => _openTask(widget.openTaskId!));
  }

  Future<void> _openTask(String taskId) async {
    final familyId = (await ref.read(meProvider.future).catchError((Object _) => null))?.primaryFamily?.id;
    if (familyId == null || !mounted) return;
    try {
      final task = await ref.read(notificationTaskProvider((familyId, taskId)).future);
      if (!mounted) return;
      if (task.state == 'Cancelled') {
        leaveForToday(context);
        return;
      }
      // A child filter could hide it from the list behind the card.
      if (ref.read(childFilterProvider) case final c? when !task.childIds.contains(c)) ref.read(childFilterProvider.notifier).state = null;
      setState(() => _state = task.state == 'Done' ? 'Done' : 'Open');
      // Caregivers see the task in the list; the card with edit/delete is for parents.
      if (!ref.read(isCaregiverProvider)) await showTaskSheet(context, ref, familyId: familyId, task: task);
    } catch (e) {
      if (!mounted) return;
      if (isRecordGone(e)) {
        leaveForToday(context);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(AppLocalizations.of(context), e))));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final familyId = ref.watch(meProvider).valueOrNull?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());
    final args = (familyId, _state);
    final tasks = ref.watch(tasksProvider(args)).whenData((all) => filterForProfile(ref, familyId, all, (t) => t.childIds));
    // Today's cherry chores (from Kirazlar) sit on top: open ones under "Açık", ticked ones under "Tamamlanan".
    final chores = choresToday(ref, familyId).where((c) => c.done == (_state == 'Done')).toList();
    final mode = ref.watch(editModeProvider);
    final family = ref.watch(familyProvider(familyId)).valueOrNull;
    final filter = ref.watch(childFilterProvider);
    // A caregiver's new tasks that wait for a parent ("Onay bekliyor").
    final newOnes = _state != 'Open'
        ? const <PendingChange>[]
        : [
            for (final c in pendingOf(ref.watch(pendingChangesProvider(familyId)).valueOrNull, {ChangeKind.taskCreate}))
              if (filter == null || c.childId == filter) c,
          ];

    return Scaffold(
      appBar: AppBar(title: Text(l10n.tabTasks)),
      floatingActionButton: mode == EditMode.none ? null : Padding(
        padding: const EdgeInsets.only(bottom: 88),
        child: FloatingActionButton.extended(
          key: const Key('tasks.add'),
          onPressed: () => _addTask(familyId),
          icon: const Icon(HallyIcons.plus),
          label: Text(l10n.taskAdd),
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: HallySpace.md),
            child: SegmentedButton<String>(
              segments: [
                ButtonSegment(value: 'Open', label: Text(l10n.tasksOpen)),
                ButtonSegment(value: 'Done', label: Text(l10n.tasksDone)),
              ],
              selected: {_state},
              onSelectionChanged: (s) => setState(() => _state = s.first),
            ),
          ),
          ChildFilterBar(familyId: familyId),
          Expanded(
            child: tasks.when(
              loading: () => const HallyLoading(),
              error: (_, __) => HallyErrorState(onRetry: () => ref.invalidate(tasksProvider(args))),
              data: (items) => items.isEmpty && newOnes.isEmpty && chores.isEmpty
                  ? HallyEmptyState(icon: HallyIcons.checkCircle, title: l10n.tasksEmpty, body: l10n.tasksEmptyBody)
                  : RefreshIndicator(
                      onRefresh: () {
                        ref.invalidate(pointsBoardProvider(familyId));
                        return ref.refresh(tasksProvider(args).future);
                      },
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, 120),
                        children: [
                          if (newOnes.isNotEmpty) ...[
                            HallySectionHeader(title: l10n.changePending, color: HallyColors.apricot, count: newOnes.length),
                            for (final c in newOnes)
                              Card(
                                key: Key('task.pending.${c.id}'),
                                child: ListTile(
                                  contentPadding: const EdgeInsets.only(left: HallySpace.md, right: HallySpace.sm),
                                  leading: const Icon(HallyIcons.hourglassHigh, color: HallyColors.apricot),
                                  title: Row(children: [
                                    Expanded(child: Text(c.title)),
                                    ChildBadges(familyId: familyId, childIds: [for (final id in c.payload['childIds'] as List? ?? const []) id as String], size: 20),
                                  ]),
                                  subtitle: Align(alignment: AlignmentDirectional.centerStart, child: PendingPill(label: '${l10n.changePending} · ${c.requestedByName}')),
                                ),
                              ),
                            const SizedBox(height: HallySpace.sm),
                          ],
                          if (chores.isNotEmpty) ...[
                            CherryChoresSection(familyId: familyId, showOpen: _state == 'Open', showDone: _state == 'Done'),
                            if (items.isNotEmpty) HallySectionHeader(title: l10n.tabTasks, color: HallyModule.tasks, count: items.length),
                          ],
                          for (final t in items)
                            Card(
                              child: ListTile(
                                key: Key('task.${t.id}'),
                                // Tapping the row opens the task; only the checkbox completes it.
                                onTap: ref.watch(isCaregiverProvider) ? null : () => showTaskSheet(context, ref, familyId: familyId, task: t),
                                contentPadding: const EdgeInsets.only(left: HallySpace.xs, right: HallySpace.sm),
                                leading: Builder(
                                  builder: (box) => Checkbox(
                                    key: Key('task.${t.id}.check'),
                                    value: t.state == 'Done',
                                    activeColor: HallyColors.mint,
                                    onChanged: (_) {
                                      final at = t.state == 'Done' ? null : centerOf(box);
                                      if (at != null) showDoneBurst(box, center: at);
                                      _toggle(familyId, t);
                                    },
                                  ),
                                ),
                                trailing: t.state == 'Done'
                                    ? null
                                    : Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          IconButton(
                                            key: Key('task.${t.id}.share'),
                                            icon: const Icon(HallyIcons.handHeart),
                                            tooltip: l10n.helperShareTitle,
                                            onPressed: () => showHelperShareSheet(context, ref,
                                                subject: t.title, create: () => ref.read(sharingRepositoryProvider).shareTask(familyId, t.id)),
                                          ),
                                          IconButton(
                                            key: Key('task.${t.id}.remind'),
                                            icon: const Icon(HallyIcons.bellSimpleRinging),
                                            tooltip: l10n.reminderTitle,
                                            onPressed: () => showReminderSheet(context, ref,
                                                familyId: familyId, target: 'Task', targetId: t.id, title: t.title, at: t.dueAt, allDay: t.allDay),
                                          ),
                                        ],
                                      ),
                                title: Row(
                                  children: [
                                    Expanded(child: Text(t.title)),
                                    ChildBadges(familyId: familyId, childIds: t.childIds, size: 20),
                                  ],
                                ),
                                subtitle: Wrap(spacing: HallySpace.sm, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                                  Text(t.dueAt == null
                                      ? l10n.taskNoDate
                                      : t.allDay
                                          ? DateFormat.MMMEd(locale).format(t.dueAt!)
                                          : DateFormat.MMMEd(locale).add_Hm().format(t.dueAt!)),
                                  // Whose task it is (mother, father, caregiver).
                                  AssigneeBadge(familyId: familyId, userId: t.assigneeUserId),
                                  if (addedByCaregiver(family, t.createdByUserId) case final name?) AddedByPill(name: name),
                                ]),
                              ),
                            ),
                        ],
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _toggle(String familyId, TaskItem t) async {
    final l10n = AppLocalizations.of(context);
    final repo = ref.read(planningRepositoryProvider);
    final messenger = ScaffoldMessenger.of(context);
    void refresh() {
      ref.invalidate(tasksProvider((familyId, 'Open')));
      ref.invalidate(tasksProvider((familyId, 'Done')));
      ref.invalidate(todayProvider(familyId));
    }

    try {
      if (t.state == 'Done') {
        await repo.reopenTask(familyId, t.id);
      } else {
        await repo.completeTask(familyId, t.id);
        HallyHaptics.done();
        messenger.hideCurrentSnackBar();
        messenger.showSnackBar(SnackBar(
          content: Text(l10n.taskDoneToast),
          duration: const Duration(seconds: 4),
          action: SnackBarAction(
            key: const Key('task.undo'),
            label: l10n.taskReopen,
            onPressed: () async {
              await repo.reopenTask(familyId, t.id).catchError((_) {});
              refresh();
            },
          ),
        ));
      }
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
    }
    refresh();
  }

  Future<void> _addTask(String familyId) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final children = ref.read(familyProvider(familyId)).valueOrNull?.children ?? const <ChildProfile>[];
    final filtered = ref.read(childFilterProvider) ?? (children.length == 1 ? children.first.id : null);
    final suggest = ref.read(editModeProvider) == EditMode.suggest;
    final result = await showDialog<(String, DateTime?, List<String>)>(
      context: context,
      builder: (_) => _TaskDialog(children: children, initialChildIds: {if (filtered != null) filtered}, suggest: suggest),
    );
    if (result == null || !mounted) return;
    final (title, due, childIds) = result;
    if (suggest) {
      // A caregiver's task waits for a parent; it becomes a real task once approved.
      await sendSuggestion(context, ref, familyId, ChangeKind.taskCreate, body: {
        'task': {
          'title': title,
          'dueAt': due == null ? null : DateTime(due.year, due.month, due.day).toUtc().toIso8601String(),
          'allDay': due != null,
          'childIds': childIds,
        },
      });
      return;
    }
    try {
      await ref.read(planningRepositoryProvider).createTask(familyId, title: title, dueDate: due, childIds: childIds);
      ref.invalidate(tasksProvider((familyId, 'Open')));
      ref.invalidate(todayProvider(familyId));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
    }
  }
}

/// Owns its controller so it is disposed only after the dialog's exit animation.
class _TaskDialog extends StatefulWidget {
  const _TaskDialog({required this.children, required this.initialChildIds, this.suggest = false});

  final List<ChildProfile> children;
  final Set<String> initialChildIds;

  /// A caregiver's task: "Onaya gönder" instead of "Ekle".
  final bool suggest;

  @override
  State<_TaskDialog> createState() => _TaskDialogState();
}

class _TaskDialogState extends State<_TaskDialog> {
  final _title = TextEditingController();
  DateTime? _due;
  late Set<String> _childIds = widget.initialChildIds;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    return AlertDialog(
      // Scrolls instead of overflowing on short screens, with the keyboard open or large text.
      scrollable: true,
      title: Text(l10n.taskAdd),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(key: const Key('task.title'), controller: _title, autofocus: true, maxLength: 200),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(HallyIcons.calendarBlank),
            title: Text(_due == null ? l10n.taskNoDate : DateFormat.yMMMEd(locale).format(_due!)),
            onTap: () async {
              final picked = await showDatePicker(
                context: context,
                initialDate: DateTime.now(),
                firstDate: DateTime.now().subtract(const Duration(days: 1)),
                lastDate: DateTime.now().add(const Duration(days: 730)),
              );
              if (picked != null) setState(() => _due = picked);
            },
          ),
          ChildPicker(children: widget.children, selected: _childIds, onChanged: (ids) => setState(() => _childIds = ids)),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(MaterialLocalizations.of(context).cancelButtonLabel)),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(64, 40)),
          onPressed: () {
            final title = _title.text.trim();
            if (title.isEmpty) return;
            Navigator.pop(context, (title, _due, _childIds.toList()));
          },
          child: Text(widget.suggest ? l10n.changeSend : l10n.eventSave),
        ),
      ],
    );
  }
}
