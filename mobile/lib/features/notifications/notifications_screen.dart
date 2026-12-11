import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/text/locale_case.dart';
import '../assistant/assistant_screen.dart' show editMorningBriefing;
import '../assistant/briefing.dart';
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

    final visible = inbox.valueOrNull?.items.where((n) => !_hidden.contains(n.id)).toList() ?? const <InboxItem>[];
    final deletable = visible.where(_deletable).length;
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.notificationsTitle),
        actions: [
          IconButton(
            key: const Key('notifications.settings'),
            tooltip: l10n.notificationSettingsTitle,
            onPressed: () => context.push('/notifications/settings'),
            icon: const Icon(HallyIcons.slidersHorizontal),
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
            padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.xs, HallySpace.md, HallySpace.xl),
            children: [
              if (visible.isEmpty)
                HallyEmptyState(icon: HallyIcons.bell, title: l10n.notificationsEmpty, body: l10n.notificationsEmptyBody)
              else
                for (final (group, items) in groupInbox(visible, DateTime.now())) ...[
                  _GroupHeader(label: switch (group) {
                    InboxGroup.today => l10n.notificationsGroupToday,
                    InboxGroup.week => l10n.notificationsGroupWeek,
                    InboxGroup.older => l10n.notificationsGroupOlder,
                  }),
                  Card(
                    key: Key('notifications.group.${group.name}'),
                    margin: EdgeInsets.zero,
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        for (final (i, n) in items.indexed) ...[
                          if (i > 0) Divider(height: 1, indent: 70, color: theme.dividerColor),
                          _swipeToDelete(
                            n,
                            _InboxRow(
                              item: n,
                              time: _timeLabel(n.createdAt, group, locale),
                              icon: _iconFor(n),
                              color: _colorFor(n),
                              onTap: _tapFor(context, n),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              if (deletable > 0)
                Padding(
                  padding: const EdgeInsets.only(top: HallySpace.md),
                  child: Center(
                    child: TextButton.icon(
                      key: const Key('notifications.deleteRead'),
                      style: TextButton.styleFrom(minimumSize: const Size(44, 44), foregroundColor: theme.colorScheme.onSurfaceVariant),
                      onPressed: () => _deleteRead(deletable),
                      icon: const Icon(HallyIcons.trash, size: 18),
                      label: Text(l10n.notificationsDeleteRead),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Bugün / Bu hafta / Daha eski.
enum InboxGroup { today, week, older }

/// Groups the inbox by day (today, the six days before, older); unread first inside each group, then newest.
List<(InboxGroup, List<InboxItem>)> groupInbox(List<InboxItem> items, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  InboxGroup groupOf(DateTime at) => !at.isBefore(today)
      ? InboxGroup.today
      : !at.isBefore(today.subtract(const Duration(days: 6)))
          ? InboxGroup.week
          : InboxGroup.older;
  final out = <(InboxGroup, List<InboxItem>)>[];
  for (final g in InboxGroup.values) {
    final inGroup = items.where((n) => groupOf(n.createdAt) == g).toList()
      ..sort((a, b) => a.read == b.read ? b.createdAt.compareTo(a.createdAt) : (a.read ? 1 : -1));
    if (inGroup.isNotEmpty) out.add((g, inGroup));
  }
  return out;
}

String _timeLabel(DateTime at, InboxGroup group, String locale) => switch (group) {
      InboxGroup.today => DateFormat.Hm(locale).format(at),
      InboxGroup.week => DateFormat.E(locale).format(at),
      InboxGroup.older => DateFormat.MMMd(locale).format(at),
    };

IconData _iconFor(InboxItem n) => switch (n.kind) {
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
      'ChildAsk' || 'ChildAskAnswered' => HallyIcons.handHeart,
      _ => n.targetKind == 'Event' ? HallyIcons.calendarDots : HallyIcons.alarm,
    };

/// Each notification wears its module's pastel; nothing is red.
Color _colorFor(InboxItem n) => switch (n.kind) {
      'EveningPrep' || 'SchoolBag' || 'PrepListsEvening' || 'PrepListDone' || 'StudyGoal' || 'ExamStudy' || 'ExamResult' => HallyModule.study,
      'ScreenTimeGoal' => HallyModule.screenTime,
      'MedicationDue' || 'MedicationMissed' || 'MedicationRefill' || 'MeasurementAlert' => HallyModule.medications,
      'HelpCall' || 'HelpHandled' || 'CheckInMissed' || 'ChildAsk' || 'ChildAskAnswered' => HallyModule.kids,
      'VisitTurn' || 'VisitOverdue' || 'RideMissing' || 'RideClaimed' => HallyModule.duties,
      'VaultExpiring' || 'WeeklyReport' || 'SpecialDay' => HallyColors.powder,
      'ReferralJoined' => HallyModule.rewards,
      'ChangeProposed' || 'ChangeDecided' => HallyModule.tasks,
      _ => switch (n.targetKind) {
          'Event' => HallyModule.calendar,
          'Task' => HallyModule.tasks,
          _ => HallyModule.calendar,
        },
    };

/// Where a tap goes: the same deep links as the push notifications.
VoidCallback _tapFor(BuildContext context, InboxItem n) {
  void push(String route) => context.push(route);
  void go(String route) => context.go(route);
  final id = n.targetId;
  return switch (n.kind) {
    // A child's request opens the requests page with Evet / Hayır.
    'ChildAsk' || 'ChildAskAnswered' => () => push('/asks'),
    'ReferralJoined' => () => push('/invite-family'),
    'ExamResult' when id != null => () => push('/exams/$id/result'),
    'WeeklyReport' => () => push('/weekly-report'),
    'MeasurementAlert' => () => push(id == null ? '/measurements' : '/measurements?person=$id'),
    'HelpCall' || 'HelpHandled' when id != null => () => push('/help?id=$id'),
    'VisitTurn' || 'VisitOverdue' => () => push(id == null ? '/visits' : '/visits?person=$id'),
    'CheckInMissed' || 'ChangeProposed' || 'ChangeDecided' || 'RideMissing' || 'RideClaimed' => () => go('/today'),
    'SpecialDay' => () => push('/special-days'),
    'PrepListsEvening' || 'PrepListDone' => () => push('/prep/tomorrow'),
    'VaultExpiring' => () => push(id == null ? '/vault' : '/vault/$id'),
    'SchoolBag' => () => push(id == null ? '/timetable' : '/timetable?child=$id'),
    'ExamStudy' => () => push('/exams'),
    'ScreenTimeGoal' => () => push('/screen-time'),
    'MedicationDue' || 'MedicationMissed' || 'MedicationRefill' => () => push('/medications'),
    'StudyGoal' => () => push('/study'),
    _ => switch (n.targetKind) {
        'ScreenTime' => () => push('/screen-time'),
        'Medication' => () => push('/medications'),
        'Study' => () => push('/study'),
        'Task' => () => push('/tasks'),
        'Event' => () => go('/calendar'),
        _ => () => go('/today'),
      },
  };
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(HallySpace.xs, HallySpace.md, HallySpace.xs, HallySpace.sm),
      child: Semantics(
        header: true,
        child: Text(upperCaseFor(label, Localizations.localeOf(context)),
            style: theme.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w800, letterSpacing: 1, color: theme.colorScheme.onSurfaceVariant)),
      ),
    );
  }
}

/// One notification: a thin cherry dot when unread (no red counters), the module's icon badge, title, body, time.
class _InboxRow extends StatelessWidget {
  const _InboxRow({required this.item, required this.time, required this.icon, required this.color, required this.onTap});

  final InboxItem item;
  final String time;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final unread = !item.read;
    return Semantics(
      label: unread ? l10n.notificationsUnread : null,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 68),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(HallySpace.sm, HallySpace.sm + 4, HallySpace.md, HallySpace.sm + 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Container(
                    key: unread ? Key('notifications.unread.${item.id}') : null,
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: unread ? (theme.brightness == Brightness.dark ? HallyColors.cherryDark : HallyColors.cherry) : Colors.transparent),
                  ),
                ),
                const SizedBox(width: HallySpace.sm),
                HallyIconBadge(icon: icon, color: color, size: 40),
                const SizedBox(width: HallySpace.sm + 4),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(item.title, style: theme.textTheme.titleSmall?.copyWith(fontWeight: unread ? FontWeight.w700 : FontWeight.w500, height: 1.3)),
                      if (item.body.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(item.body, style: theme.textTheme.bodySmall, maxLines: 3, overflow: TextOverflow.ellipsis),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: HallySpace.sm),
                Text(time, style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant, fontWeight: FontWeight.w600)),
              ],
            ),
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

/// Bildirim ayarları: the evening summary (switch + hour, the server's existing fields) and the morning summary.
class NotificationSettingsScreen extends ConsumerWidget {
  const NotificationSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final familyId = ref.watch(meProvider).valueOrNull?.primaryFamily?.id;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.notificationSettingsTitle)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.xs, HallySpace.md, HallySpace.xl),
        children: [
          _GroupHeader(label: l10n.notificationSettingsEvening),
          const _EveningPrepCard(),
          if (familyId != null) ...[
            _GroupHeader(label: l10n.notificationSettingsOther),
            _MorningRow(familyId: familyId),
          ],
        ],
      ),
    );
  }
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
    final theme = Theme.of(context);
    final settings = ref.watch(notificationSettingsProvider).valueOrNull;
    if (settings == null) return const SizedBox(height: 120, child: HallyLoading());
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.md - 2, HallySpace.sm, HallySpace.md - 2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const HallyIconBadge(icon: HallyIcons.moonStars, color: HallyModule.study, size: 40),
                const SizedBox(width: HallySpace.sm + 4),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(l10n.eveningPrepTitle, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 2),
                      Text(l10n.eveningPrepBody, style: theme.textTheme.bodySmall),
                    ],
                  ),
                ),
                Switch(
                  key: const Key('prep.enabled'),
                  value: settings.eveningPrepEnabled,
                  onChanged: (v) => _save(ref, NotificationSettings(eveningPrepEnabled: v, eveningPrepHour: settings.eveningPrepHour)),
                ),
              ],
            ),
            if (settings.eveningPrepEnabled) ...[
              const SizedBox(height: HallySpace.sm),
              Divider(height: 1, color: theme.dividerColor),
              Padding(
                padding: const EdgeInsets.only(top: HallySpace.sm, right: HallySpace.sm),
                child: Row(
                  children: [
                    Expanded(child: Text(l10n.eveningPrepHour, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600))),
                    Container(
                      constraints: const BoxConstraints(minHeight: 44),
                      padding: const EdgeInsets.symmetric(horizontal: HallySpace.md),
                      decoration: BoxDecoration(
                        border: Border.all(color: theme.dividerColor, width: 1.5),
                        borderRadius: BorderRadius.circular(HallyRadius.pill),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<int>(
                          key: const Key('prep.hour'),
                          value: settings.eveningPrepHour,
                          icon: const Icon(HallyIcons.caretDown, size: 16),
                          items: [for (var h = 16; h <= 22; h++) DropdownMenuItem(value: h, child: Text('${h.toString().padLeft(2, '0')}:00'))],
                          onChanged: (h) => h == null ? null : _save(ref, NotificationSettings(eveningPrepEnabled: true, eveningPrepHour: h)),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: HallySpace.xs),
                child: Text(l10n.eveningPrepWindow, style: theme.textTheme.bodySmall),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// "Sabah özeti": the same setting as the sun icon in the assistant.
class _MorningRow extends ConsumerWidget {
  const _MorningRow({required this.familyId});

  final String familyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final time = ref.watch(morningBriefingTimeProvider(familyId));
    return Card(
      margin: EdgeInsets.zero,
      child: ListTile(
        key: const Key('notifications.morning'),
        minVerticalPadding: HallySpace.sm,
        leading: const HallyIconBadge(icon: HallyIcons.sun, color: HallyModule.rewards, size: 40),
        title: Text(l10n.briefingMorningTitle, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(time.valueOrNull ?? (time.isLoading ? '' : l10n.notificationSettingsOff), style: theme.textTheme.bodyMedium),
            const SizedBox(width: HallySpace.xs),
            Icon(HallyIcons.caretRight, size: 16, color: theme.colorScheme.onSurfaceVariant),
          ],
        ),
        onTap: () => editMorningBriefing(context, ref, familyId),
      ),
    );
  }
}

/// Bell with an unread dot, for the Today header.
class NotificationBell extends ConsumerWidget {
  const NotificationBell({super.key, this.color = Colors.white});

  final Color color;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unread = ref.watch(inboxProvider).valueOrNull?.unread ?? 0;
    return IconButton(
      key: const Key('today.notifications'),
      tooltip: unread > 0 ? AppLocalizations.of(context).notificationsBellUnread(unread) : AppLocalizations.of(context).notificationsTitle,
      onPressed: () async {
        await context.push('/notifications');
        ref.invalidate(inboxProvider);
      },
      // A small cherry dot instead of a counter: calm, never a red number.
      icon: Badge(
        key: unread > 0 ? const Key('today.notifications.dot') : null,
        isLabelVisible: unread > 0,
        smallSize: 9,
        backgroundColor: Theme.of(context).brightness == Brightness.dark ? HallyColors.cherryDark : HallyColors.cherry,
        child: Icon(HallyIcons.bell, color: color),
      ),
    );
  }
}
