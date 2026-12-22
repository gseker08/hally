import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/auth/auth_repository.dart';
import '../../core/design/icons.dart';
import '../../core/design/tokens.dart';
import '../../l10n/gen/app_localizations.dart';
import '../calls/call_sounds.dart';
import 'planning_repository.dart';
import 'task_alarms.dart';

/// The page a ringing task alarm opens, also over the lock screen (MainActivity shows Hally over it for an alarm
/// notification): the task, the time, and big Kapat / Ertele buttons. The sound is the notification's; both
/// buttons take it away.
class TaskAlarmScreen extends ConsumerStatefulWidget {
  const TaskAlarmScreen({super.key, required this.taskId});

  final String taskId;

  @override
  ConsumerState<TaskAlarmScreen> createState() => _TaskAlarmScreenState();
}

class _TaskAlarmScreenState extends ConsumerState<TaskAlarmScreen> {
  final _overLock = CallSoundPlayer();
  late final Timer _clock;
  var _now = DateTime.now();
  var _busy = false;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 15), (_) => setState(() => _now = DateTime.now()));
  }

  @override
  void dispose() {
    _clock.cancel();
    // Back behind the lock screen once the alarm is answered.
    unawaited(_overLock.showOverLock(false));
    super.dispose();
  }

  Future<void> _leave() async {
    unawaited(_overLock.showOverLock(false));
    if (mounted) context.go('/today');
  }

  Future<void> _dismiss() async {
    setState(() => _busy = true);
    await ref.read(taskAlarmsProvider).cancel(widget.taskId);
    await _leave();
  }

  Future<void> _snooze(String familyId, String title, AppLocalizations l10n) async {
    setState(() => _busy = true);
    final alarms = ref.read(taskAlarmsProvider);
    await alarms.cancel(widget.taskId);
    await snoozeAlarm(alarms, familyId, widget.taskId, title, l10n);
    await _leave();
  }

  Future<void> _done(String familyId) async {
    setState(() => _busy = true);
    final alarms = ref.read(taskAlarmsProvider);
    await alarms.cancel(widget.taskId);
    try {
      await ref.read(planningRepositoryProvider).completeTask(familyId, widget.taskId);
      ref.invalidate(tasksProvider((familyId, 'Open')));
      ref.invalidate(todayProvider(familyId));
    } catch (_) {
      // The alarm is off either way; the task stays open and can be ticked off in the list.
    }
    await _leave();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    final task = familyId == null ? null : ref.watch(tasksProvider((familyId, 'Open'))).value?.where((t) => t.id == widget.taskId).firstOrNull;
    final title = task?.title ?? l10n.taskAlarmFallbackTitle;
    final accent = HallyColors.accent(HallyModule.tasks, brightness);
    final locale = Localizations.localeOf(context).toLanguageTag();

    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(HallySpace.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Spacer(),
              Center(
                child: Container(
                  key: const Key('taskAlarm.icon'),
                  width: 112,
                  height: 112,
                  decoration: BoxDecoration(color: HallyColors.softOf(HallyModule.tasks, brightness), shape: BoxShape.circle),
                  child: Icon(HallyIcons.alarm, size: 56, color: accent),
                ),
              ),
              const SizedBox(height: HallySpace.lg),
              Text(
                DateFormat.Hm(locale).format(_now),
                key: const Key('taskAlarm.clock'),
                textAlign: TextAlign.center,
                style: theme.textTheme.displayLarge?.copyWith(fontWeight: FontWeight.w800, fontFeatures: const [FontFeature.tabularFigures()]),
              ),
              const SizedBox(height: HallySpace.sm),
              Text(l10n.taskAlarmKicker, textAlign: TextAlign.center, style: theme.textTheme.labelLarge?.copyWith(color: accent)),
              const SizedBox(height: HallySpace.xs),
              Text(title,
                  key: const Key('taskAlarm.title'), textAlign: TextAlign.center, style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
              const Spacer(flex: 2),
              FilledButton.icon(
                key: const Key('taskAlarm.dismiss'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(64)),
                onPressed: _busy ? null : _dismiss,
                icon: const Icon(HallyIcons.x),
                label: Text(l10n.taskAlarmDismiss),
              ),
              const SizedBox(height: HallySpace.sm),
              OutlinedButton.icon(
                key: const Key('taskAlarm.snooze'),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                onPressed: _busy || familyId == null ? null : () => _snooze(familyId, title, l10n),
                icon: const Icon(HallyIcons.clock),
                label: Text(l10n.taskAlarmSnoozeFor(alarmSnooze.inMinutes)),
              ),
              const SizedBox(height: HallySpace.xs),
              if (task != null)
                TextButton.icon(
                  key: const Key('taskAlarm.done'),
                  style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  onPressed: _busy ? null : () => _done(familyId!),
                  icon: const Icon(HallyIcons.checkCircle),
                  label: Text(l10n.taskAlarmDone),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
