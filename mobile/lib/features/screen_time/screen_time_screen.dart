import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../insights/insights_repository.dart' show childInsightsProvider;
import '../../core/api/api_client.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../family/children.dart';
import '../family/family_repository.dart';
import '../child_mode/child_mode_repository.dart';
import '../child_mode/offline_code.dart' show CodeBoxes;
import 'screen_time_repository.dart';
import '../../core/locale/units.dart';
import '../../core/api/api_error_text.dart';
import 'package:hally/core/design/icons.dart';


/// Rebuilds every second while [running] so a running timer counts up on screen.
class _Ticker extends StatefulWidget {
  const _Ticker({required this.running, required this.builder});

  final bool running;
  final Widget Function(BuildContext context, DateTime now) builder;

  @override
  State<_Ticker> createState() => _TickerState();
}

class _TickerState extends State<_Ticker> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(covariant _Ticker oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    if (widget.running && _timer == null) {
      _timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
    } else if (!widget.running) {
      _timer?.cancel();
      _timer = null;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, DateTime.now());
}

/// The Family screen's screen time section: one row per child with today's time, the goal bar and Start/Stop.
/// Tapping a row opens the screen time page with the weekly summary.
class ScreenTimeCard extends ConsumerWidget {
  const ScreenTimeCard({super.key, required this.familyId, required this.children});

  final String familyId;
  final List<ChildProfile> children;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (children.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final status = ref.watch(screenTimeProvider(familyId)).value ?? const {};
    return Card(
      key: const Key('screenTime.card'),
      child: Column(
        children: [
          ListTile(
            leading: const HallyIconBadge(icon: HallyIcons.timer, color: HallyColors.sky),
            title: Text(l10n.screenTimeTitle),
            subtitle: Text(l10n.screenTimeBody),
            trailing: const Icon(HallyIcons.caretRight),
            onTap: () => context.push('/screen-time'),
          ),
          for (final c in children) ScreenTimeRow(familyId: familyId, child: c, status: status[c.id]),
          const SizedBox(height: HallySpace.sm),
        ],
      ),
    );
  }
}

/// A child's timer: name, today's time (counting while it runs), goal bar and a Start/Stop button.
class ScreenTimeRow extends ConsumerStatefulWidget {
  const ScreenTimeRow({super.key, required this.familyId, required this.child, required this.status});

  final String familyId;
  final ChildProfile child;
  final ChildScreenTime? status;

  @override
  ConsumerState<ScreenTimeRow> createState() => _ScreenTimeRowState();
}

class _ScreenTimeRowState extends ConsumerState<ScreenTimeRow> {
  bool _busy = false;

  Future<void> _toggle() async {
    final running = widget.status?.isRunning ?? false;
    final controller = ref.read(screenTimeProvider(widget.familyId).notifier);
    setState(() => _busy = true);
    try {
      running ? await controller.stop(widget.child.id) : await controller.start(widget.child.id);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(AppLocalizations.of(context), e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final status = widget.status;
    final running = status?.isRunning ?? false;
    final color = childColor(widget.child.color);
    final me = ref.watch(meProvider).value?.id;
    // With a paired phone and extra time today, the bar runs to goal + extra, and "goal reached" only shows once
    // the phone really locked.
    final device = ref.watch(childDeviceScreenProvider((widget.familyId, widget.child.id))).value;
    final bonus = device != null && device.devices > 0 ? device.bonusMinutes : 0;
    return _Ticker(
      running: running,
      builder: (context, now) {
        final seconds = status?.secondsAt(now) ?? 0;
        final goal = status?.dailyGoalMinutes;
        // The device limit also holds minutes already used past the limit when extra time came (catch-up).
        final limit = goal == null ? null : (bonus > 0 && device?.limitMinutes != null ? device!.limitMinutes! : goal + bonus);
        final progress = limit == null || limit == 0 ? status?.progressAt(now) : seconds / (limit * 60);
        final over = progress != null && progress >= 1 && (bonus == 0 || (device?.locked ?? true));
        final lang = langOf(context);
        final time = formatScreenDuration(seconds, lang: lang, withSeconds: running);
        final line = goal == null
            ? l10n.screenTimeToday(time)
            : bonus > 0
                ? l10n.screenTimeOfGoalBonus(time, formatScreenDuration(goal * 60, lang: lang), formatScreenDuration(bonus * 60, lang: lang))
                : l10n.screenTimeOfGoal(time, formatScreenDuration(goal * 60, lang: lang));
        final by = running && status?.startedByName != null && status?.startedByUserId != me ? l10n.screenTimeStartedBy(status!.startedByName!) : null;
        return Padding(
          padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.xs, HallySpace.md, HallySpace.xs),
          child: Row(
            children: [
              ChildBadge(child: widget.child, size: 36),
              const SizedBox(width: HallySpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(widget.child.firstName, style: theme.textTheme.titleSmall),
                    Text(line, key: Key('screenTime.time.${widget.child.id}'), style: theme.textTheme.bodySmall?.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
                    if (progress != null) ...[
                      const SizedBox(height: 4),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: progress.clamp(0, 1).toDouble(),
                          minHeight: 6,
                          backgroundColor: HallyColors.softOf(color, theme.brightness),
                          // Over the goal turns orange (attention), never red.
                          color: over ? HallyColors.apricot : color,
                        ),
                      ),
                    ],
                    if (over) Text(l10n.screenTimeOverGoal, style: theme.textTheme.labelSmall?.copyWith(color: HallyColors.accent(HallyColors.apricot, theme.brightness), fontWeight: FontWeight.w700)),
                    if (by != null) Text(by, style: theme.textTheme.labelSmall),
                  ],
                ),
              ),
              const SizedBox(width: HallySpace.sm),
              running
                  ? FilledButton.icon(
                      key: Key('screenTime.stop.${widget.child.id}'),
                      onPressed: _busy || status == null ? null : _toggle,
                      style: FilledButton.styleFrom(minimumSize: const Size(0, 44), padding: const EdgeInsets.symmetric(horizontal: HallySpace.md)),
                      icon: const Icon(HallyIcons.stop),
                      label: Text(l10n.screenTimeStop),
                    )
                  : OutlinedButton.icon(
                      key: Key('screenTime.start.${widget.child.id}'),
                      onPressed: _busy || status == null ? null : _toggle,
                      style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44), padding: const EdgeInsets.symmetric(horizontal: HallySpace.md)),
                      icon: const Icon(HallyIcons.play),
                      label: Text(l10n.screenTimeStart),
                    ),
            ],
          ),
        );
      },
    );
  }
}

/// Full page: today's timers, this week's bars per child, the daily goal and "add time".
class ScreenTimeScreen extends ConsumerWidget {
  const ScreenTimeScreen({super.key, this.focusChildId});

  /// The child whose timer was tapped (notification, widget, Today): shown first and framed.
  final String? focusChildId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());
    final children = watchChildren(ref, familyId);
    final today = ref.watch(screenTimeProvider(familyId));
    final week = ref.watch(screenTimeWeekProvider(familyId));
    // A start/stop or an added entry also changes the child's day on the Çocuklar tab (kept alive behind this page).
    ref.listen(screenTimeProvider(familyId), (_, __) {
      ref.invalidate(screenTimeWeekProvider(familyId));
      ref.invalidate(childInsightsProvider);
    });

    return Scaffold(
      appBar: AppBar(title: Text(l10n.screenTimeTitle)),
      body: children.isEmpty
          ? HallyEmptyState(icon: HallyIcons.timer, title: l10n.screenTimeTitle, body: l10n.screenTimeNoChildren)
          : today.when(
              loading: () => const HallyLoading(),
              error: (e, _) => HallyErrorState(error: e, onRetry: () => ref.invalidate(screenTimeProvider(familyId))),
              data: (status) => RefreshIndicator(
                onRefresh: () async {
                  await ref.read(screenTimeProvider(familyId).notifier).refresh();
                  ref.invalidate(screenTimeWeekProvider(familyId));
                },
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, HallySpace.xxl),
                  children: [
                    Text(l10n.screenTimeBody, style: Theme.of(context).textTheme.bodySmall),
                    const SizedBox(height: HallySpace.sm),
                    for (final c in focusFirst(children, focusChildId))
                      Card(
                        key: Key('screenTime.card.${c.id}'),
                        shape: focusCardShape(context, c.id == focusChildId),
                        child: Column(
                          children: [
                            ScreenTimeRow(familyId: familyId, child: c, status: status[c.id]),
                            _ChildActions(familyId: familyId, child: c, status: status[c.id]),
                            if (week.value?.children.where((w) => w.childId == c.id).firstOrNull case final w?)
                              _WeekBars(week: w, start: week.value!.start, color: childColor(c.color)),
                            const SizedBox(height: HallySpace.sm),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
    );
  }
}

class _ChildActions extends ConsumerWidget {
  const _ChildActions({required this.familyId, required this.child, required this.status});

  final String familyId;
  final ChildProfile child;
  final ChildScreenTime? status;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final goal = status?.dailyGoalMinutes;
    final parent = !ref.watch(isCaregiverProvider);
    final device = ref.watch(childDeviceScreenProvider((familyId, child.id))).value;
    // A start/stop or new goal changes what the device may use.
    ref.listen(screenTimeProvider(familyId), (_, __) => ref.invalidate(childDeviceScreenProvider((familyId, child.id))));
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: HallySpace.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (device != null && device.devices > 0) _DeviceStatus(screen: device),
          Wrap(
        spacing: HallySpace.xs,
        children: [
          if (parent)
          TextButton.icon(
            key: Key('screenTime.goal.${child.id}'),
            onPressed: () => _showGoalSheet(context, ref, familyId, child, goal),
            icon: const Icon(HallyIcons.flag),
            label: Text(goal == null ? l10n.screenTimeSetGoal : '${l10n.screenTimeGoal}: ${formatScreenDuration(goal * 60, lang: langOf(context))}'),
          ),
          TextButton.icon(
            key: Key('screenTime.add.${child.id}'),
            onPressed: () => _showAddSheet(context, ref, familyId, child),
            icon: const Icon(HallyIcons.clockCountdown),
            label: Text(l10n.screenTimeAddMinutes),
          ),
          if (parent && device != null && device.devices > 0)
            TextButton.icon(
              key: Key('screenTime.apps.${child.id}'),
              onPressed: () => context.push('/child/${child.id}/apps'),
              icon: const Icon(HallyIcons.squaresFour),
              label: Text(l10n.childAppsTitle),
            ),
          if (parent && goal != null)
            TextButton.icon(
              key: Key('screenTime.bonus.${child.id}'),
              onPressed: () => _showBonusSheet(context, ref, familyId, child),
              icon: const Icon(HallyIcons.plusCircle),
              label: Text(l10n.screenTimeBonus),
            ),
        ],
      ),
        ],
      ),
    );
  }
}

/// Whether the lock on the child's phone or tablet runs, and how much is left there today.
class _DeviceStatus extends StatelessWidget {
  const _DeviceStatus({required this.screen});

  final ChildScreen screen;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final lang = langOf(context);
    final now = DateTime.now();
    final ios = screen.devices > 0 && screen.iosDevices == screen.devices;
    final idle = !screen.lockRunningAt(now) && screen.ipadIdleAt(now);
    final running = screen.lockRunningAt(now) || idle;
    final reported = screen.lastReportAt == null ? null : _clock(context, screen.lastReportAt!.toLocal());
    final left = screen.minutesLeft;
    final leftText = left == null ? null : formatScreenDuration(left * 60, lang: lang);
    // Past the goal and still open: the child is using the extra time a parent gave.
    final onBonus = screen.bonusMinutes > 0 && screen.goalMinutes != null && screen.usedSeconds >= screen.goalMinutes! * 60;
    final (Color dot, String title) = !running
        ? (HallyColors.apricot, ios ? l10n.screenIpadSilent : l10n.screenDeviceNotRunning)
        : screen.locked
            ? (HallyColors.apricot, l10n.screenDeviceLocked)
            : onBonus && leftText != null
                ? (HallyColors.sage, l10n.screenBonusInUse(leftText))
                : (HallyColors.sage, leftText != null ? l10n.screenDeviceLeft(leftText) : l10n.screenDeviceRunning);
    final bonusLine = screen.bonusMinutes > 0 ? l10n.screenBonusToday(formatScreenDuration(screen.bonusMinutes * 60, lang: lang)) : null;
    // Used and the day's limit side by side, so "kalan" is never read as the time used.
    final usedLine = screen.limitMinutes == null
        ? null
        : l10n.screenUsedOfLimit(formatScreenDuration(screen.usedSeconds, lang: lang), formatScreenDuration(screen.limitMinutes! * 60, lang: lang));
    final detail = !running
        ? (!ios
            ? l10n.screenDeviceNotRunningBody
            : reported == null
                ? l10n.screenIpadSilentToday
                : l10n.screenIpadSilentSince(reported))
        : [usedLine, bonusLine, if (idle) l10n.screenIpadIdle(reported!)].whereType<String>().join('\n');
    return Container(
      key: const Key('screenTime.device'),
      margin: const EdgeInsets.fromLTRB(HallySpace.sm, HallySpace.xs, HallySpace.sm, 0),
      padding: const EdgeInsets.symmetric(horizontal: HallySpace.md, vertical: HallySpace.sm),
      decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(14)),
      child: Row(
        children: [
          Container(width: 9, height: 9, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
          const SizedBox(width: HallySpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.labelLarge),
                if (detail.isNotEmpty) Text(detail, style: theme.textTheme.bodySmall),
                // The latest grant, and every grant today one tap away.
                if (screen.bonuses.firstOrNull case final last?) ...[
                  Text(
                    l10n.screenBonusLast(formatScreenDuration(last.minutes * 60, lang: lang), _clock(context, last.at), _by(l10n, last)),
                    key: const Key('screenTime.bonus.last'),
                    style: theme.textTheme.bodySmall,
                  ),
                  if (screen.bonuses.length > 1)
                    InkWell(
                      key: const Key('screenTime.bonus.history'),
                      onTap: () => _showBonusHistory(context, screen.bonuses),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Text(l10n.screenBonusHistory('${screen.bonuses.length}'),
                            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.primary, fontWeight: FontWeight.w700)),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

String _clock(BuildContext context, DateTime at) => MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(at), alwaysUse24HourFormat: true);

String _by(AppLocalizations l10n, ScreenBonus b) => b.fromCherries ? l10n.screenBonusCherries : (b.byName ?? '');

Future<void> _showBonusHistory(BuildContext context, List<ScreenBonus> bonuses) {
  final l10n = AppLocalizations.of(context);
  final lang = langOf(context);
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(HallySpace.lg, 0, HallySpace.lg, HallySpace.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.screenBonusHistoryTitle, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: HallySpace.sm),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final b in bonuses)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      leading: const Icon(HallyIcons.plusCircle),
                      title: Text('+${formatScreenDuration(b.minutes * 60, lang: lang)}'),
                      subtitle: Text(_by(l10n, b)),
                      trailing: Text(_clock(context, b.at)),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

const _goalChoices = [30, 60, 90, 120, 180];
const _addChoices = [15, 30, 45, 60, 90, 120];

Future<void> _showGoalSheet(BuildContext context, WidgetRef ref, String familyId, ChildProfile child, int? current) async {
  final l10n = AppLocalizations.of(context);
  final lang = langOf(context);
  final picked = await showModalBottomSheet<int>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(HallySpace.lg, 0, HallySpace.lg, HallySpace.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${child.firstName} · ${l10n.screenTimeGoal}', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: HallySpace.md),
            Wrap(
              spacing: HallySpace.sm,
              runSpacing: HallySpace.sm,
              children: [
                ChoiceChip(key: const Key('screenTime.goal.none'), label: Text(l10n.screenTimeNoGoal), selected: current == null, onSelected: (_) => Navigator.pop(context, 0)),
                for (final m in _goalChoices)
                  ChoiceChip(
                    key: Key('screenTime.goal.$m'),
                    label: Text(formatScreenDuration(m * 60, lang: lang)),
                    selected: current == m,
                    onSelected: (_) => Navigator.pop(context, m),
                  ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
  if (picked == null) return;
  try {
    await ref.read(screenTimeProvider(familyId).notifier).setGoal(child.id, picked == 0 ? null : picked);
  } catch (e) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
  }
}

Future<void> _showAddSheet(BuildContext context, WidgetRef ref, String familyId, ChildProfile child) async {
  final l10n = AppLocalizations.of(context);
  final lang = langOf(context);
  final picked = await showModalBottomSheet<int>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(HallySpace.lg, 0, HallySpace.lg, HallySpace.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${child.firstName} · ${l10n.screenTimeAddMinutes}', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: HallySpace.xs),
            Text(l10n.screenTimeAddMinutesBody, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: HallySpace.md),
            Wrap(
              spacing: HallySpace.sm,
              runSpacing: HallySpace.sm,
              children: [
                for (final m in _addChoices)
                  ActionChip(key: Key('screenTime.add.$m'), label: Text('+${formatScreenDuration(m * 60, lang: lang)}'), onPressed: () => Navigator.pop(context, m)),
              ],
            ),
          ],
        ),
      ),
    ),
  );
  if (picked == null) return;
  try {
    await ref.read(screenTimeProvider(familyId).notifier).addMinutes(child.id, picked);
  } catch (e) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
  }
}

/// Seven bars, Monday first, with the goal as a dashed-looking line. Days over the goal are orange.
class _WeekBars extends StatelessWidget {
  const _WeekBars({required this.week, required this.start, required this.color});

  final ChildScreenWeek week;
  final DateTime start;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final lang = langOf(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final goalSeconds = week.dailyGoalMinutes == null ? null : week.dailyGoalMinutes! * 60;
    final maxValue = [...week.dailySeconds, goalSeconds ?? 0, 60 * 30].reduce((a, b) => a > b ? a : b).toDouble();
    const height = 80.0;
    return Padding(
      padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.screenTimeWeek, style: theme.textTheme.labelLarge),
          Text(
            l10n.screenTimeWeekSummary(formatScreenDuration(week.totalSeconds, lang: lang), formatScreenDuration(week.averageSeconds, lang: lang)),
            key: Key('screenTime.week.${week.childId}'),
            style: theme.textTheme.bodySmall,
          ),
          if (goalSeconds != null && week.daysOverGoal > 0)
            Text(l10n.screenTimeDaysOver(week.daysOverGoal), style: theme.textTheme.bodySmall?.copyWith(color: HallyColors.accent(HallyColors.apricot, theme.brightness), fontWeight: FontWeight.w600)),
          const SizedBox(height: HallySpace.sm),
          SizedBox(
            height: height,
            child: Stack(
              children: [
                if (goalSeconds != null)
                  Positioned(
                    left: 0,
                    right: 0,
                    top: height - height * goalSeconds / maxValue,
                    child: Container(height: 1.5, color: theme.colorScheme.onSurface.withValues(alpha: 0.3)),
                  ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (final s in week.dailySeconds)
                      Expanded(
                        child: Tooltip(
                          message: formatScreenDuration(s, lang: lang),
                          child: Container(
                            margin: const EdgeInsets.symmetric(horizontal: 6),
                            height: s == 0 ? 2 : (height * s / maxValue).clamp(4, height).toDouble(),
                            decoration: BoxDecoration(
                              color: goalSeconds != null && s > goalSeconds ? HallyColors.apricot : color,
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              for (var i = 0; i < 7; i++)
                Expanded(
                  child: Text(DateFormat.E(locale).format(start.add(Duration(days: i))), textAlign: TextAlign.center, style: theme.textTheme.labelSmall),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

const _bonusChoices = [15, 30, 60];

/// Extra minutes for today only; the child's device opens again at its next check and gets a notification. A device
/// without internet can't hear that, so the sheet also makes a one-time code to read out.
Future<void> _showBonusSheet(BuildContext context, WidgetRef ref, String familyId, ChildProfile child) async {
  final l10n = AppLocalizations.of(context);
  final picked = await showModalBottomSheet<int>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _BonusSheet(familyId: familyId, child: child),
  );
  if (picked == null || !context.mounted) return;
  try {
    await ref.read(childModeRepositoryProvider).grant(familyId, child.id, picked);
    ref.invalidate(childDeviceScreenProvider((familyId, child.id)));
    // Say it worked: the extra minutes need nothing else (no timer to start), the child's phone opens on its own.
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.childPhoneGiven(picked))));
  } catch (e) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
  }
}

class _BonusSheet extends ConsumerStatefulWidget {
  const _BonusSheet({required this.familyId, required this.child});

  final String familyId;
  final ChildProfile child;

  @override
  ConsumerState<_BonusSheet> createState() => _BonusSheetState();
}

class _BonusSheetState extends ConsumerState<_BonusSheet> {
  int _minutes = 30;
  bool _busy = false;
  String? _code;
  String? _error;

  Future<void> _makeCode() async {
    final l10n = AppLocalizations.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    String? code;
    String? error;
    try {
      code = await ref.read(childModeRepositoryProvider).screenCode(widget.familyId, widget.child.id, _minutes);
    } catch (e) {
      error = e is ApiException && e.code == 'screen_code.daily_limit' ? l10n.screenCodeLimit : apiErrorText(l10n, e);
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _code = code;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final lang = langOf(context);
    final theme = Theme.of(context);
    final device = ref.watch(childDeviceScreenProvider((widget.familyId, widget.child.id))).value;
    final ipad = device != null && device.devices > 0 && device.iosDevices == device.devices;
    String duration(int m) => formatScreenDuration(m * 60, lang: lang);
    final code = _code;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(HallySpace.lg, 0, HallySpace.lg, HallySpace.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: code != null
              ? [
                  Text(l10n.screenCodeTitle(widget.child.firstName, duration(_minutes)), style: theme.textTheme.titleLarge),
                  const SizedBox(height: HallySpace.xs),
                  Text(ipad ? l10n.screenCodeBodyIpad : l10n.screenCodeBody, style: theme.textTheme.bodySmall),
                  const SizedBox(height: HallySpace.md),
                  Semantics(label: code.split('').join(' '), excludeSemantics: true, child: CodeBoxes(key: const Key('screenTime.code'), code: code)),
                  const SizedBox(height: HallySpace.md),
                  Text(l10n.screenCodeNote, textAlign: TextAlign.center, style: theme.textTheme.bodySmall),
                  const SizedBox(height: HallySpace.md),
                  FilledButton(
                    key: const Key('screenTime.code.ok'),
                    onPressed: () => Navigator.pop(context),
                    child: Text(MaterialLocalizations.of(context).okButtonLabel),
                  ),
                ]
              : [
                  Text('${widget.child.firstName} · ${l10n.screenTimeBonus}', style: theme.textTheme.titleLarge),
                  const SizedBox(height: HallySpace.xs),
                  Text(l10n.screenTimeBonusBody, style: theme.textTheme.bodySmall),
                  const SizedBox(height: HallySpace.md),
                  Wrap(
                    spacing: HallySpace.sm,
                    runSpacing: HallySpace.sm,
                    children: [
                      for (final m in _bonusChoices)
                        ChoiceChip(
                          key: Key('screenTime.bonus.$m'),
                          label: Text('+${duration(m)}'),
                          selected: _minutes == m,
                          onSelected: _busy ? null : (_) => setState(() => _minutes = m),
                        ),
                    ],
                  ),
                  const SizedBox(height: HallySpace.md),
                  FilledButton(
                    key: const Key('screenTime.bonus.give'),
                    onPressed: _busy ? null : () => Navigator.pop(context, _minutes),
                    child: Text(l10n.screenCodeGive(duration(_minutes))),
                  ),
                  if (device != null && device.devices > 0) ...[
                    const SizedBox(height: HallySpace.sm),
                    OutlinedButton(
                      key: const Key('screenTime.bonus.code'),
                      onPressed: _busy ? null : _makeCode,
                      child: Text(ipad ? l10n.screenCodeMakeIpad : l10n.screenCodeMake, textAlign: TextAlign.center),
                    ),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: HallySpace.sm),
                    Text(_error!, textAlign: TextAlign.center, style: theme.textTheme.bodySmall?.copyWith(color: HallyColors.accent(HallyColors.apricot, theme.brightness))),
                  ],
                ],
        ),
      ),
    );
  }
}
