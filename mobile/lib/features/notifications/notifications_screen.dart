import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import 'notifications_repository.dart';
import 'package:hally/core/design/icons.dart';

/// Inbox of reminders and evening summaries, plus the evening summary setting.
class NotificationsScreen extends ConsumerStatefulWidget {
  const NotificationsScreen({super.key});

  @override
  ConsumerState<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends ConsumerState<NotificationsScreen> {
  bool _markedRead = false;

  /// True once the server has marked everything that was on screen as read, so those can be deleted too.
  bool _readAllDone = false;

  /// Swiped away; deleted on the server once the undo snackbar closes.
  final _hidden = <String>{};

  bool _deletable(InboxItem n) => n.read || _readAllDone;

  void _swiped(InboxItem n) {
    final l10n = AppLocalizations.of(context);
    final repo = ref.read(notificationsRepositoryProvider);
    setState(() => _hidden.add(n.id));
    final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    messenger
        .showSnackBar(SnackBar(
          content: Text(l10n.notificationDeleted),
          action: SnackBarAction(key: const Key('notifications.undo'), label: l10n.notificationsUndo, onPressed: () {}),
        ))
        .closed
        .then((reason) {
      if (reason == SnackBarClosedReason.action) {
        if (mounted) setState(() => _hidden.remove(n.id));
      } else {
        repo.delete(n.id).ignore();
      }
    });
  }

  Future<void> _deleteRead(int count) async {
    final l10n = AppLocalizations.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.notificationsDeleteReadTitle(count)),
        content: Text(l10n.notificationsDeleteReadBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.cancel)),
          FilledButton(key: const Key('notifications.deleteReadConfirm'), onPressed: () => Navigator.pop(ctx, true), child: Text(l10n.notificationsDelete)),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    try {
      final deleted = await ref.read(notificationsRepositoryProvider).deleteRead();
      ref.invalidate(inboxProvider);
      messenger.showSnackBar(SnackBar(content: Text(l10n.notificationsDeletedCount(deleted))));
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.errorGeneric)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final inbox = ref.watch(inboxProvider);

    ref.listen(inboxProvider, (_, next) {
      final unread = next.valueOrNull?.unread ?? 0;
      if (!_markedRead && unread > 0) {
        _markedRead = true;
        ref.read(notificationsRepositoryProvider).readAll().then((_) {
          if (mounted) setState(() => _readAllDone = true);
        }).ignore();
      }
    });

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.notificationsTitle),
        actions: [
          if (inbox.valueOrNull?.items.where((n) => !_hidden.contains(n.id) && _deletable(n)).length case final count? when count > 0)
            TextButton.icon(
              key: const Key('notifications.deleteRead'),
              onPressed: () => _deleteRead(count),
              icon: const Icon(HallyIcons.trash, size: 20),
              label: Text(l10n.notificationsDeleteRead),
            ),
          const SizedBox(width: HallySpace.xs),
        ],
      ),
      body: inbox.when(
        loading: () => const HallyLoading(),
        error: (_, __) => HallyErrorState(onRetry: () => ref.invalidate(inboxProvider)),
        data: (data) => RefreshIndicator(
          onRefresh: () => ref.refresh(inboxProvider.future),
          child: ListView(
            padding: const EdgeInsets.all(HallySpace.md),
            children: [
              const _EveningPrepCard(),
              const SizedBox(height: HallySpace.md),
              if (data.items.isEmpty)
                HallyEmptyState(icon: HallyIcons.bell, title: l10n.notificationsEmpty, body: l10n.notificationsEmptyBody)
              else
                for (final n in data.items.where((n) => !_hidden.contains(n.id)))
                  _swipeToDelete(
                      n,
                      Card(
                        child: ListTile(
                          leading: HallyIconBadge(
                            icon: switch (n.kind) {
                              'EveningPrep' => HallyIcons.moonStars,
                              'ScreenTimeGoal' => HallyIcons.timer,
                              'MedicationDue' || 'MedicationMissed' || 'MedicationRefill' => HallyIcons.pill,
                              'MeasurementAlert' => HallyIcons.heartbeat,
                              'HelpCall' || 'HelpHandled' => HallyIcons.siren,
                              'CheckInMissed' => HallyIcons.smileyMeh,
                              'VisitTurn' || 'VisitOverdue' => HallyIcons.house,
                              'StudyGoal' || 'ExamStudy' => HallyIcons.bookOpen,
                              'ExamResult' => HallyIcons.notePencil,
                              'SchoolBag' || 'PrepListsEvening' || 'PrepListDone' => HallyIcons.backpack,
                              'VaultExpiring' => HallyIcons.lockKey,
                              'WeeklyReport' => HallyIcons.chartLineUp,
                              'SpecialDay' => HallyIcons.cake,
                              'RideMissing' || 'RideClaimed' => HallyIcons.car,
                              'ReferralJoined' => HallyIcons.gift,
                              'ChangeProposed' || 'ChangeDecided' => HallyIcons.listChecks,
                              _ => HallyIcons.alarm,
                            },
                            color: n.kind == 'EveningPrep' ? HallyColors.cherry : HallyColors.apricot,
                          ),
                          title: Text(n.title, style: theme.textTheme.titleSmall?.copyWith(fontWeight: n.read ? FontWeight.w500 : FontWeight.w700)),
                          subtitle: Text('${n.body}\n${DateFormat.MMMd(locale).add_Hm().format(n.createdAt)}'),
                          isThreeLine: true,
                          onTap: n.kind == 'ChildAsk' || n.kind == 'ChildAskAnswered'
                              // A child's request opens the requests page with Evet / Hayır.
                              ? () => context.push('/asks')
                              : n.kind == 'ReferralJoined'
                              ? () => context.push('/invite-family')
                              : n.kind == 'ExamResult' && n.targetId != null
                                  ? () => context.push('/exams/${n.targetId}/result')
                                  : n.kind == 'WeeklyReport'
                                      ? () => context.push('/weekly-report')
                                      : n.kind == 'MeasurementAlert'
                                          ? () => context.push(n.targetId == null ? '/measurements' : '/measurements?person=${n.targetId}')
                                          : (n.kind == 'HelpCall' || n.kind == 'HelpHandled') && n.targetId != null
                                              ? () => context.push('/help?id=${n.targetId}')
                                              : (n.kind == 'VisitTurn' || n.kind == 'VisitOverdue')
                                                  ? () => context.push(n.targetId == null ? '/visits' : '/visits?person=${n.targetId}')
                                                  : n.kind == 'CheckInMissed' || n.kind == 'ChangeProposed' || n.kind == 'ChangeDecided'
                                                      ? () => context.go('/today')
                                                      : n.kind == 'SpecialDay'
                                                          ? () => context.push('/special-days')
                                                          : n.kind == 'RideMissing' || n.kind == 'RideClaimed'
                                                              ? () => context.go('/today')
                                                              : n.kind == 'PrepListsEvening' || n.kind == 'PrepListDone'
                                                                  ? () => context.push('/prep/tomorrow')
                                                                  : n.kind == 'VaultExpiring'
                                                                      ? () => context.push(n.targetId == null ? '/vault' : '/vault/${n.targetId}')
                                                                      : n.kind == 'SchoolBag'
                                                                          ? () =>
                                                                              context.push(n.targetId == null ? '/timetable' : '/timetable?child=${n.targetId}')
                                                                          : n.kind == 'ExamStudy'
                                                                              ? () => context.push('/exams')
                                                                              : switch (n.kind == 'ScreenTimeGoal'
                                                                                  ? 'ScreenTime'
                                                                                  : n.kind == 'MedicationDue' ||
                                                                                          n.kind == 'MedicationMissed' ||
                                                                                          n.kind == 'MedicationRefill'
                                                                                      ? 'Medication'
                                                                                      : n.kind == 'StudyGoal'
                                                                                          ? 'Study'
                                                                                          : n.targetKind) {
                                                                                  'ScreenTime' => () => context.push('/screen-time'),
                                                                                  'Medication' => () => context.push('/medications'),
                                                                                  'Study' => () => context.push('/study'),
                                                                                  'Task' => () => context.push('/tasks'),
                                                                                  'Event' => () => context.go('/calendar'),
                                                                                  _ => () => context.go('/today'),
                                                                                },
                        ),
                      )),
            ],
          ),
        ),
      ),
    );
  }
}

extension on _NotificationsScreenState {
  /// Read notifications can be swiped left to delete; unread ones stay put.
  Widget _swipeToDelete(InboxItem n, Widget child) => !_deletable(n)
      ? child
      : Dismissible(
          key: Key('notifications.item.${n.id}'),
          direction: DismissDirection.endToStart,
          onDismissed: (_) => _swiped(n),
          background: Container(
            margin: const EdgeInsets.symmetric(vertical: 4),
            decoration: BoxDecoration(color: Theme.of(context).colorScheme.onSurfaceVariant, borderRadius: BorderRadius.circular(HallyRadius.lg)),
            alignment: Alignment.centerRight,
            padding: const EdgeInsets.symmetric(horizontal: HallySpace.lg),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(HallyIcons.trash, color: Colors.white),
              Text(AppLocalizations.of(context).notificationsDelete, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12)),
            ]),
          ),
          child: child,
        );
}

class _EveningPrepCard extends ConsumerWidget {
  const _EveningPrepCard();

  Future<void> _save(WidgetRef ref, NotificationSettings s) async {
    await ref.read(notificationsRepositoryProvider).saveSettings(s);
    ref.invalidate(notificationSettingsProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final settings = ref.watch(notificationSettingsProvider).valueOrNull;
    if (settings == null) return const SizedBox.shrink();
    return Card(
      child: Column(
        children: [
          SwitchListTile(
            key: const Key('prep.enabled'),
            secondary: const HallyIconBadge(icon: HallyIcons.moonStars, color: HallyColors.cherry),
            title: Text(l10n.eveningPrepTitle),
            subtitle: Text(l10n.eveningPrepBody),
            value: settings.eveningPrepEnabled,
            onChanged: (v) => _save(ref, NotificationSettings(eveningPrepEnabled: v, eveningPrepHour: settings.eveningPrepHour)),
          ),
          if (settings.eveningPrepEnabled)
            ListTile(
              title: Text(l10n.eveningPrepHour),
              trailing: DropdownButton<int>(
                key: const Key('prep.hour'),
                value: settings.eveningPrepHour,
                underline: const SizedBox.shrink(),
                items: [for (var h = 16; h <= 22; h++) DropdownMenuItem(value: h, child: Text('${h.toString().padLeft(2, '0')}:00'))],
                onChanged: (h) => h == null ? null : _save(ref, NotificationSettings(eveningPrepEnabled: true, eveningPrepHour: h)),
              ),
            ),
        ],
      ),
    );
  }
}

/// Bell with an unread badge, for the Today header.
class NotificationBell extends ConsumerWidget {
  const NotificationBell({super.key, this.color = Colors.white});

  final Color color;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unread = ref.watch(inboxProvider).valueOrNull?.unread ?? 0;
    return IconButton(
      key: const Key('today.notifications'),
      tooltip: AppLocalizations.of(context).notificationsTitle,
      onPressed: () async {
        await context.push('/notifications');
        ref.invalidate(inboxProvider);
      },
      icon: Badge(
        isLabelVisible: unread > 0,
        label: Text('$unread'),
        backgroundColor: HallyColors.cherry,
        child: Icon(HallyIcons.bell, color: color),
      ),
    );
  }
}
