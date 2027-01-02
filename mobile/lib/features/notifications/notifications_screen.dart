import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../core/auth/auth_repository.dart';
import 'notification_routes.dart';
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

  /// Opened from this list: shown as read right away (the list itself is the one loaded when the screen opened).
  final _opened = <String>{};

  /// Deleted on screen; deleted on the server once the undo snackbar closes.
  final _hidden = <String>{};

  /// "Seç" mode: long-press a row or tap Seç, then tick rows and delete them together.
  bool _selecting = false;
  final _selected = <String>{};

  void _startSelecting([String? id]) => setState(() {
        _selecting = true;
        if (id != null) _selected.add(id);
      });

  void _stopSelecting() => setState(() {
        _selecting = false;
        _selected.clear();
      });

  void _toggle(String id) => setState(() => _selected.contains(id) ? _selected.remove(id) : _selected.add(id));

  /// Hides [ids] at once and shows "Geri al"; [commit] runs on the server only if the user lets the snackbar go.
  /// The repository is read now: the snackbar can close after this screen is gone, and `ref` may not be used then.
  void _deleteWithUndo(Set<String> ids, Future<void> Function(NotificationsRepository repo) commit) {
    final l10n = AppLocalizations.of(context);
    final repo = ref.read(notificationsRepositoryProvider);
    setState(() {
      _hidden.addAll(ids);
      _selecting = false;
      _selected.clear();
    });
    final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    messenger
        .showSnackBar(SnackBar(
          content: Text(ids.length == 1 ? l10n.notificationDeleted : l10n.notificationsDeletedCount(ids.length)),
          action: SnackBarAction(key: const Key('notifications.undo'), label: l10n.notificationsUndo, onPressed: () {}),
          // A snackbar with an action stays until tapped by default; this one must go, or the delete never reaches the server.
          persist: false,
          duration: const Duration(seconds: 5),
        ))
        .closed
        .then((reason) {
      if (reason == SnackBarClosedReason.action) {
        if (mounted) setState(() => _hidden.removeAll(ids));
      } else {
        commit(repo).ignore();
      }
    });
  }

  void _swiped(InboxItem n) => _deleteWithUndo({n.id}, (repo) => repo.delete(n.id));

  void _deleteSelected(List<InboxItem> visible) {
    final ids = _selected.where((id) => visible.any((n) => n.id == id)).toSet();
    if (ids.isEmpty) return;
    if (ids.length == visible.length) {
      _confirmDeleteAll(visible);
      return;
    }
    _deleteWithUndo(ids, (repo) => repo.deleteMany(ids.toList()));
  }

  /// "Tümünü sil": asks first, unread ones go too; still undoable for a few seconds.
  Future<void> _confirmDeleteAll(List<InboxItem> visible) async {
    final l10n = AppLocalizations.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.notificationsDeleteAllTitle(visible.length)),
        content: Text(l10n.notificationsDeleteAllBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.cancel)),
          FilledButton(key: const Key('notifications.deleteAllConfirm'), onPressed: () => Navigator.pop(ctx, true), child: Text(l10n.notificationsDelete)),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    _deleteWithUndo({for (final n in visible) n.id}, (repo) => repo.deleteAll());
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final inbox = ref.watch(inboxProvider);

    ref.listen(inboxProvider, (_, next) {
      final unread = next.value?.unread ?? 0;
      if (!_markedRead && unread > 0) {
        _markedRead = true;
        ref.read(notificationsRepositoryProvider).readAll().ignore();
      }
    });

    final visible = inbox.value?.items.where((n) => !_hidden.contains(n.id)).toList() ?? const <InboxItem>[];
    final selecting = _selecting && visible.isNotEmpty;
    final allSelected = selecting && visible.every((n) => _selected.contains(n.id));
    final selectedCount = visible.where((n) => _selected.contains(n.id)).length;
    return PopScope(
      canPop: !selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _stopSelecting();
      },
      child: Scaffold(
        appBar: selecting
            ? AppBar(
                leading: IconButton(
                  key: const Key('notifications.selectClose'),
                  tooltip: l10n.notificationsSelectClose,
                  onPressed: _stopSelecting,
                  icon: const Icon(HallyIcons.x),
                ),
                title: Text(l10n.notificationsSelectedCount(selectedCount)),
                actions: [
                  TextButton(
                    key: const Key('notifications.selectAll'),
                    onPressed: () => setState(() => allSelected ? _selected.clear() : _selected.addAll(visible.map((n) => n.id))),
                    child: Text(allSelected ? l10n.notificationsSelectNone : l10n.notificationsSelectAll),
                  ),
                  // Sil next to Tümünü seç too, so it is in sight right after choosing (the big button stays at the bottom).
                  IconButton(
                    key: const Key('notifications.deleteSelectedTop'),
                    tooltip: l10n.notificationsDelete,
                    onPressed: selectedCount == 0 ? null : () => _deleteSelected(visible),
                    icon: const Icon(HallyIcons.trash),
                  ),
                  const SizedBox(width: HallySpace.xs),
                ],
              )
            : AppBar(
                title: Text(l10n.notificationsTitle),
                actions: [
                  if (visible.isNotEmpty)
                    TextButton(
                      key: const Key('notifications.select'),
                      onPressed: _startSelecting,
                      child: Text(l10n.notificationsSelect),
                    ),
                  IconButton(
                    key: const Key('notifications.settings'),
                    tooltip: l10n.notificationSettingsTitle,
                    onPressed: () => context.push('/notifications/settings'),
                    icon: const Icon(HallyIcons.slidersHorizontal),
                  ),
                  const SizedBox(width: HallySpace.xs),
                ],
              ),
        bottomNavigationBar: !selecting
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, HallySpace.sm),
                  child: FilledButton.icon(
                    key: const Key('notifications.deleteSelected'),
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                    onPressed: selectedCount == 0 ? null : () => _deleteSelected(visible),
                    icon: const Icon(HallyIcons.trash, size: 20),
                    label: Text(allSelected ? l10n.notificationsDeleteAllCount(selectedCount) : l10n.notificationsDeleteSelected(selectedCount)),
                  ),
                ),
              ),
        body: inbox.when(
          loading: () => const HallyLoading(),
          error: (e, _) => HallyErrorState(error: e, onRetry: () => ref.invalidate(inboxProvider)),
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
                                read: n.read || _opened.contains(n.id),
                                time: _timeLabel(n.createdAt, group, locale),
                                icon: _iconFor(n),
                                color: _colorFor(n),
                                selecting: selecting,
                                selected: _selected.contains(n.id),
                                onTap: selecting
                                    ? () => _toggle(n.id)
                                    : () {
                                        setState(() => _opened.add(n.id));
                                        _tapFor(context, n, ref.read(meProvider).value?.primaryFamily?.id)();
                                      },
                                onLongPress: selecting ? null : () => _startSelecting(n.id),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                if (visible.isNotEmpty && !selecting) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: HallySpace.md),
                    child: Text(l10n.notificationsDeleteHint, key: const Key('notifications.hint'), textAlign: TextAlign.center, style: theme.textTheme.bodySmall),
                  ),
                  Center(
                    child: TextButton.icon(
                      key: const Key('notifications.deleteAll'),
                      style: TextButton.styleFrom(minimumSize: const Size(44, 44), foregroundColor: theme.colorScheme.onSurfaceVariant),
                      onPressed: () => _confirmDeleteAll(visible),
                      icon: const Icon(HallyIcons.trash, size: 18),
                      label: Text(l10n.notificationsDeleteAll),
                    ),
                  ),
                ],
              ],
            ),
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
      'ScreenTimeGoal' || 'ChildDeviceSilent' => HallyIcons.timer,
      'MedicationDue' || 'MedicationMissed' || 'MedicationRefill' => HallyIcons.pill,
      'VaccineDue' => HallyIcons.syringe,
      'NightTurn' || 'NightSwap' => HallyIcons.moonStars,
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
      'ElderNeedAdded' || 'ElderNeedTaken' || 'ElderNeedOpen' => HallyIcons.basket,
      'PregnancyFirstKick' || 'PregnancyFeltToo' => HallyIcons.heartbeat,
      'PregnancyNameMatch' => HallyIcons.sparkle,
      'PregnancyCheckup' => HallyIcons.calendarCheck,
      'PregnancyRide' => HallyIcons.car,
      'PregnancyPrep' => HallyIcons.listChecks,
      'PregnancyHelp' || 'PregnancyHelpTaken' || 'PregnancySupport' => HallyIcons.handHeart,
      'ReferralJoined' => HallyIcons.gift,
      'ChangeProposed' || 'ChangeDecided' => HallyIcons.listChecks,
      'ChildAsk' || 'ChildAskAnswered' => HallyIcons.handHeart,
      _ => n.targetKind == 'Event' ? HallyIcons.calendarDots : HallyIcons.alarm,
    };

/// Each notification wears its module's pastel; nothing is red.
Color _colorFor(InboxItem n) => switch (n.kind) {
      'EveningPrep' || 'SchoolBag' || 'PrepListsEvening' || 'PrepListDone' || 'StudyGoal' || 'ExamStudy' || 'ExamResult' => HallyModule.study,
      'ScreenTimeGoal' || 'ChildDeviceSilent' => HallyModule.screenTime,
      'MedicationDue' || 'MedicationMissed' || 'MedicationRefill' || 'MeasurementAlert' => HallyModule.medications,
      'HelpCall' || 'HelpHandled' || 'CheckInMissed' || 'ChildAsk' || 'ChildAskAnswered' => HallyModule.kids,
      'VisitTurn' || 'VisitOverdue' || 'RideMissing' || 'RideClaimed' => HallyModule.duties,
      'VaultExpiring' || 'WeeklyReport' || 'SpecialDay' => HallyColors.powder,
      'ReferralJoined' => HallyModule.rewards,
      'ElderNeedAdded' || 'ElderNeedTaken' || 'ElderNeedOpen' => HallyModule.shopping,
      'PregnancyFirstKick' || 'PregnancyFeltToo' || 'PregnancyNameMatch' || 'PregnancyCheckup' || 'PregnancyRide' || 'PregnancyPrep' || 'PregnancyHelp' || 'PregnancyHelpTaken' || 'PregnancySupport' || 'VaccineDue' => HallyModule.health,
      'ChangeProposed' || 'ChangeDecided' => HallyModule.tasks,
      _ => switch (n.targetKind) {
          'Event' => HallyModule.calendar,
          'Task' => HallyModule.tasks,
          _ => HallyModule.calendar,
        },
    };

/// Where a tap goes: the same deep links as the push notifications.
VoidCallback _tapFor(BuildContext context, InboxItem n, String? familyId) => () {
      // A kind the app has no screen for opens Today; a record that is gone goes back there with a note.
      final route = notificationRoute(n.kind, targetKind: n.targetKind, targetId: n.targetId, familyId: familyId) ?? '/today';
      const tabs = {'/today', '/calendar', '/kids', '/family'};
      tabs.contains(Uri.parse(route).path) ? context.go(route) : context.push(route);
    };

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
/// In "Seç" mode the dot becomes a round tick box.
class _InboxRow extends StatelessWidget {
  const _InboxRow({
    required this.item,
    required this.time,
    required this.icon,
    required this.color,
    required this.onTap,
    required this.read,
    this.onLongPress,
    this.selecting = false,
    this.selected = false,
  });

  final InboxItem item;
  final String time;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;
  final bool read;
  final VoidCallback? onLongPress;
  final bool selecting;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final unread = !read;
    final cherry = theme.brightness == Brightness.dark ? HallyColors.cherryDark : HallyColors.cherry;
    return Semantics(
      label: unread ? l10n.notificationsUnread : null,
      selected: selecting ? selected : null,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: ColoredBox(
          color: selected ? theme.colorScheme.primary.withValues(alpha: 0.10) : Colors.transparent,
          child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 68),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(HallySpace.sm, HallySpace.sm + 4, HallySpace.md, HallySpace.sm + 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (selecting)
                  Padding(
                    padding: const EdgeInsets.only(top: 9),
                    child: AnimatedContainer(
                      key: Key('notifications.check.${item.id}'),
                      duration: const Duration(milliseconds: 150),
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: selected ? cherry : Colors.transparent,
                        border: Border.all(color: selected ? cherry : theme.colorScheme.onSurfaceVariant, width: 1.5),
                      ),
                      child: selected ? Icon(HallyIcons.check, size: 14, color: theme.colorScheme.onPrimary) : null,
                    ),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: Container(
                      key: unread ? Key('notifications.unread.${item.id}') : null,
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(shape: BoxShape.circle, color: unread ? cherry : Colors.transparent),
                    ),
                  ),
                SizedBox(width: selecting ? HallySpace.sm + 2 : HallySpace.sm),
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
      ),
    );
  }
}

extension on _NotificationsScreenState {
  /// Any notification, read or not, can be swiped left to delete (with "Geri al"); not while choosing in "Seç" mode.
  Widget _swipeToDelete(InboxItem n, Widget child) => _selecting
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
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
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
    final settings = ref.watch(notificationSettingsProvider).value;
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
            Text(time.value ?? (time.isLoading ? '' : l10n.notificationSettingsOff), style: theme.textTheme.bodyMedium),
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
    final unread = ref.watch(inboxProvider).value?.unread ?? 0;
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
