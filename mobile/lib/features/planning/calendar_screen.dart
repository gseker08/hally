import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/auth/auth_repository.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../calendar_sync/calendar_sync.dart';
import '../calendar_sync/calendar_sync_screens.dart';
import '../family/family_repository.dart';
import '../exams/exam_screens.dart';
import '../elder/elder.dart';
import '../expecting/pregnancy.dart';
import '../expecting/pregnancy_checkups.dart' show CalendarCheckupCard, PregnancyCheckup, calendarCheckupsProvider;
import '../family/children.dart';
import '../notifications/reminder_sheet.dart';
import '../sharing/helper_share_sheet.dart';
import '../sharing/sharing_repository.dart';
import '../exams/exams.dart';
import '../rides/rides_widgets.dart' show EventRideRow;
import '../notifications/notification_routes.dart';
import '../../core/api/api_error_text.dart';
import '../home/today_screen.dart' show TaskTile;
import 'event_editor.dart';
import 'flow_rail.dart';
import 'planning_repository.dart';
import 'package:hally/core/design/icons.dart';

/// Week strip or month grid, plus the selected day's events. Events come from approved proposals or manual entry.
class CalendarScreen extends ConsumerStatefulWidget {
  const CalendarScreen({super.key, this.openEventId, this.openDate});

  /// A tapped event reminder: shows the event's day and opens it (back to Today when it was deleted or is not visible).
  final String? openEventId;

  /// `tomorrow` from the evening summary ("Yarın: 2 etkinlik"), or a yyyy-MM-dd day.
  final String? openDate;

  @override
  ConsumerState<CalendarScreen> createState() => _CalendarScreenState();
}

enum _CalendarView { week, month }

class _CalendarScreenState extends ConsumerState<CalendarScreen> {
  DateTime _selected = DateUtils.dateOnly(DateTime.now());
  _CalendarView _view = _CalendarView.week;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (widget.openEventId == null && widget.openDate == null) {
        _maybeInvite();
      } else {
        _openTarget();
      }
    });
  }

  // The tab keeps its state, so a later notification arrives as new parameters.
  @override
  void didUpdateWidget(CalendarScreen old) {
    super.didUpdateWidget(old);
    if ((widget.openEventId != null && widget.openEventId != old.openEventId) || (widget.openDate != null && widget.openDate != old.openDate)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _openTarget());
    }
  }

  Future<void> _openTarget() async {
    if (!mounted) return;
    if (widget.openDate case final date?) {
      final today = DateUtils.dateOnly(DateTime.now());
      final day = date == 'tomorrow' ? DateTime(today.year, today.month, today.day + 1) : DateTime.tryParse(date);
      if (day != null) setState(() => _selected = DateUtils.dateOnly(day));
    }
    final eventId = widget.openEventId;
    final familyId = (await ref.read(meProvider.future).catchError((Object _) => null))?.primaryFamily?.id;
    if (eventId == null || familyId == null || !mounted) return;
    try {
      final event = await ref.read(notificationEventProvider((familyId, eventId)).future);
      if (!mounted) return;
      if (ref.read(childFilterProvider) case final c? when !event.childIds.contains(c)) ref.read(childFilterProvider.notifier).state = null;
      setState(() => _selected = DateUtils.dateOnly(event.startsAt));
      // Caregivers see it on its day; editing is for parents.
      if (!ref.read(isCaregiverProvider)) await _editEvent(familyId, event);
    } catch (e) {
      if (!mounted) return;
      if (isRecordGone(e)) {
        leaveForToday(context);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(AppLocalizations.of(context), e))));
      }
    }
  }

  /// Offers calendar sync once, the first time a parent opens the Calendar tab on a phone that has calendars.
  Future<void> _maybeInvite() async {
    if (ref.read(isCaregiverProvider)) return;
    final settings = await ref.read(calendarSyncSettingsProvider.future).catchError((_) => null);
    if (settings == null || settings.inviteDone || !settings.isEmpty) return;
    if (!await ref.read(phoneCalendarAvailableProvider.future).catchError((_) => false)) return;
    if (mounted) await showCalendarConnectSheet(context, ref);
  }

  void _openCalendarSync() {
    final settings = ref.read(calendarSyncSettingsProvider).value;
    if (settings == null || settings.isEmpty) {
      showCalendarConnectSheet(context, ref);
    } else {
      context.push('/calendar-sync');
    }
  }

  CalendarRange _range(String familyId) =>
      _view == _CalendarView.week ? CalendarRange.week(familyId, _selected) : CalendarRange.month(familyId, _selected);

  void _step(int direction) => setState(() {
        _selected = _view == _CalendarView.week
            ? DateTime(_selected.year, _selected.month, _selected.day + 7 * direction)
            // Keep the day where the month has it, otherwise the month's last day (31 Jan → 28 Feb).
            : stepMonth(_selected, direction);
      });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());

    final range = _range(familyId);
    final child = ref.watch(childFilterProvider);
    final events = ref.watch(calendarEventsProvider(range)).whenData((all) => filterForProfile(ref, familyId, all, (e) => e.childIds));
    final caregiver = ref.watch(isCaregiverProvider);
    // Phone and shared calendars belong to the whole family view: a child filter hides them, like untagged events.
    final outside =
        caregiver || child != null ? const <OutsideEvent>[] : ref.watch(outsideEventsProvider(range)).value ?? const <OutsideEvent>[];
    // Pregnancy check-ups: only for those who see them in full; on the "Bebeğimiz" profile only that pregnancy's,
    // and not on a child's or a relative's view.
    final pregnancy = ref.watch(activePregnancyProvider(familyId));
    final checkups = caregiver || (pregnancy == null && (child != null || ref.watch(activeElderProvider(familyId)) != null))
        ? const <(Pregnancy, PregnancyCheckup)>[]
        : [
            for (final x in ref.watch(calendarCheckupsProvider(familyId)).value ?? const <(Pregnancy, PregnancyCheckup)>[])
              if (pregnancy == null || x.$1.id == pregnancy.id) x,
          ];
    // Open tasks with a date join the day's rail and the dots; the API already hides what a caregiver may not see.
    final tasks = filterForProfile(ref, familyId, ref.watch(tasksProvider((familyId, 'Open'))).value ?? const <TaskItem>[], (t) => t.childIds)
        .where((t) => t.dueAt != null)
        .toList();
    final colors = {for (final c in watchPeople(ref, familyId)) c.id: childColor(c.color)};
    final muted = theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.55);
    // One dot per item in the first tagged person's colour; whole-family and outside items are grey.
    Color dotOf(List<String> childIds) => childIds.map((id) => colors[id]).whereType<Color>().firstOrNull ?? muted;
    List<Color> dotsFor(DateTime d) => [
          for (final e in events.value ?? const <EventItem>[])
            if (DateUtils.isSameDay(e.startsAt, d)) dotOf(e.childIds),
          for (final t in tasks)
            if (DateUtils.isSameDay(t.dueAt, d)) dotOf(t.childIds),
          for (final e in outside)
            if (_onDay(e, d)) muted,
          for (final x in checkups)
            if (DateUtils.isSameDay(x.$2.at, d)) HallyModule.health,
        ];

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.tabCalendar),
        actions: [
          TextButton(onPressed: () => setState(() => _selected = DateUtils.dateOnly(DateTime.now())), child: Text(l10n.calendarToday)),
          IconButton(
            key: const Key('calendar.shareDay'),
            tooltip: l10n.calendarShareDay,
            icon: const Icon(HallyIcons.handHeart),
            onPressed: () {
              final day = _selected;
              showHelperShareSheet(context, ref,
                  subject: DateFormat.MMMMEEEEd(locale).format(day), create: () => ref.read(sharingRepositoryProvider).shareDay(familyId, day));
            },
          ),
        ],
      ),
      floatingActionButton: caregiver
          ? null
          : Padding(
              padding: const EdgeInsets.only(bottom: 88),
              child: FloatingActionButton.extended(
                key: const Key('calendar.add'),
                onPressed: () => _addEvent(familyId),
                icon: const Icon(HallyIcons.plus),
                label: Text(l10n.calendarAdd),
              ),
            ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(HallySpace.md, 0, HallySpace.md, HallySpace.sm),
            child: Row(children: [
              Expanded(
                child: SegmentedButton<_CalendarView>(
                  key: const Key('calendar.view'),
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(value: _CalendarView.week, label: HallySegmentLabel(l10n.calendarWeek, key: const Key('calendar.view.week'))),
                    ButtonSegment(value: _CalendarView.month, label: HallySegmentLabel(l10n.calendarMonth, key: const Key('calendar.view.month'))),
                  ],
                  selected: {_view},
                  onSelectionChanged: (v) => setState(() => _view = v.first),
                ),
              ),
              if (!caregiver) ...[
                const SizedBox(width: HallySpace.xs),
                IconButton.filledTonal(
                  key: const Key('calendar.sync'),
                  tooltip: l10n.calSyncTooltip,
                  icon: const Icon(HallyIcons.calendarDots),
                  onPressed: _openCalendarSync,
                ),
              ],
            ]),
          ),
          ChildFilterBar(familyId: familyId),
          _PeriodBar(
            label: _view == _CalendarView.week ? _weekLabel(range.dates, locale) : DateFormat.yMMMM(locale).format(_selected),
            previousTooltip: _view == _CalendarView.week ? l10n.calendarPreviousWeek : l10n.calendarPreviousMonth,
            nextTooltip: _view == _CalendarView.week ? l10n.calendarNextWeek : l10n.calendarNextMonth,
            onStep: _step,
          ),
          if (_view == _CalendarView.week)
            _Swipe(
              onStep: _step,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: HallySpace.sm),
                child: Row(
                  children: [
                    for (final d in range.dates)
                      Expanded(
                        child: _DayChip(
                          day: d,
                          selected: DateUtils.isSameDay(d, _selected),
                          dots: dotsFor(d),
                          locale: locale,
                          onTap: () => setState(() => _selected = d),
                        ),
                      ),
                  ],
                ),
              ),
            )
          else
            _Swipe(
              onStep: _step,
              child: _MonthGrid(
                range: range,
                month: _selected.month,
                selected: _selected,
                dots: dotsFor,
                locale: locale,
                onTap: (d) => setState(() => _selected = d),
              ),
            ),
          const SizedBox(height: HallySpace.sm),
          Expanded(
            child: events.when(
              loading: () => const HallyLoading(),
              error: (e, _) => HallyErrorState(error: e, onRetry: () => ref.invalidate(calendarEventsProvider(range))),
              data: (events) {
                final today = events.where((e) => DateUtils.isSameDay(e.startsAt, _selected)).toList();
                final outsideToday = outside.where((e) => _onDay(e, _selected)).toList();
                final studyRows = ExamStudyRows(familyId: familyId, day: _selected, childId: child);
                final tasksToday = tasks.where((t) => DateUtils.isSameDay(t.dueAt, _selected)).toList();
                final checkupsToday = checkups.where((x) => DateUtils.isSameDay(x.$2.at, _selected)).toList();
                if (today.isEmpty && outsideToday.isEmpty && tasksToday.isEmpty && checkupsToday.isEmpty && !ref.watch(hasStudyRowsProvider((familyId, _selected, child)))) {
                  return HallyEmptyState(icon: HallyIcons.calendarCheck, title: l10n.calendarEmpty, body: l10n.calendarEmptyBody);
                }
                final rows = <(DateTime, bool, Color, Widget)>[
                  for (final e in outsideToday) (e.start, e.allDay, muted, _OutsideEventCard(event: e)),
                  for (final e in today)
                    (
                      e.startsAt,
                      e.allDay,
                      e.examId != null ? HallyModule.study : HallyModule.calendar,
                      Card(
                        child: ListTile(
                          key: Key('event.${e.id}'),
                          onTap: ref.watch(isCaregiverProvider) ? null : () => _editEvent(familyId, e),
                          // The rail's dot already says event (lavender) or exam (study): no icon badge, more room for the title.
                          contentPadding: const EdgeInsets.only(left: HallySpace.md, right: HallySpace.xs),
                          title: Row(
                            children: [
                              Expanded(child: Text(e.title, style: theme.textTheme.titleSmall)),
                              ChildBadges(familyId: familyId, childIds: e.childIds, size: 20),
                            ],
                          ),
                          subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text([
                              e.allDay ? l10n.reviewAllDay : TimeOfDay.fromDateTime(e.startsAt).format(context),
                              if (e.repeat != EventRepeat.none) repeatLabel(l10n, e.repeat),
                            ].join(' · ')),
                            if (!e.allDay && e.childIds.isNotEmpty && e.examId == null)
                              EventRideRow(familyId: familyId, eventId: e.id, day: DateUtils.dateOnly(e.startsAt)),
                          ]),
                          trailing: IconButton(
                            key: Key('event.${e.id}.remind'),
                            icon: const Icon(HallyIcons.bellSimpleRinging),
                            tooltip: l10n.reminderTitle,
                            onPressed: () => showReminderSheet(context, ref,
                                familyId: familyId, target: 'Event', targetId: e.id, title: e.title, at: e.startsAt, allDay: e.allDay),
                          ),
                        ),
                      )
                    ),
                  for (final x in checkupsToday)
                    (x.$2.at, false, HallyModule.health, CalendarCheckupCard(familyId: familyId, pregnancy: x.$1, checkup: x.$2)),
                  for (final t in tasksToday)
                    if (!t.allDay) (t.dueAt!, false, HallyModule.tasks, TaskTile(key: ValueKey('calendar.task.${t.id}'), task: t, familyId: familyId, color: HallyColors.mint)),
                ];
                // All-day first, then by time; Hally and outside events and timed tasks interleave on one rail.
                rows.sort((a, b) => a.$2 != b.$2 ? (a.$2 ? -1 : 1) : a.$1.compareTo(b.$1));
                final later = [
                  for (final t in tasksToday)
                    if (t.allDay) TaskTile(key: ValueKey('calendar.task.${t.id}'), task: t, familyId: familyId, color: HallyColors.mint),
                ];
                final total = rows.length + later.length;
                var n = 0;
                String timeOf((DateTime, bool, Color, Widget) r) => r.$2 ? l10n.reviewAllDay : TimeOfDay.fromDateTime(r.$1).format(context);
                return ListView(
                  padding: const EdgeInsets.fromLTRB(HallySpace.md, 0, HallySpace.md, 120),
                  children: [
                    _DayHeader(day: _selected, count: rows.length + later.length, locale: locale),
                    studyRows,
                    for (final r in rows) FlowRow(time: timeOf(r), color: r.$3, first: n++ == 0, last: n == total, child: r.$4),
                    if (later.isNotEmpty) ...[
                      const FlowLaterHeader(),
                      for (final w in later) FlowRow(time: '', color: HallyModule.tasks, first: n++ == 0, last: n == total, child: w),
                    ],
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _addEvent(String familyId) async {
    final filtered = ref.read(childFilterProvider);
    final day = await showEventEditor(context, ref, familyId: familyId, initialDate: _selected, initialChildIds: {if (filtered != null) filtered});
    if (day != null && mounted) setState(() => _selected = day);
  }

  Future<void> _editEvent(String familyId, EventItem event) async {
    if (event.examId case final examId?) {
      // An exam's event is edited as the exam (subject, topics, study reminder), which keeps the event in step.
      final exams = await ref.read(examsProvider(familyId).future).catchError((_) => <Exam>[]);
      final exam = exams.where((x) => x.id == examId).firstOrNull;
      if (exam != null && mounted) {
        final saved = await showExamEditor(context, ref, familyId: familyId, exam: exam);
        if (saved != null && mounted) setState(() => _selected = DateUtils.dateOnly(saved.date));
        return;
      }
    }
    if (!mounted) return;
    final day = await showEventEditor(context, ref, familyId: familyId, event: event);
    if (day != null && mounted) setState(() => _selected = day);
  }
}

/// Whether an outside event touches [day] (multi-day and all-day events count on each day they cover).
bool _onDay(OutsideEvent e, DateTime day) {
  final start = DateTime(day.year, day.month, day.day);
  final end = DateTime(day.year, day.month, day.day + 1);
  final eventEnd = e.end.isAfter(e.start) ? e.end : e.start.add(const Duration(minutes: 1));
  return e.start.isBefore(end) && eventEnd.isAfter(start);
}

/// A phone or shared calendar event: read-only, with where it comes from and who sees it.
class _OutsideEventCard extends ConsumerWidget {
  const _OutsideEventCard({required this.event});

  final OutsideEvent event;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final e = event;
    final color = colorFromHex(e.colorHex) ?? theme.colorScheme.outline;
    final time = e.allDay ? l10n.reviewAllDay : '${TimeOfDay.fromDateTime(e.start).format(context)}–${TimeOfDay.fromDateTime(e.end).format(context)}';
    final who = e.mine ? (e.mode == ShareMode.onlyMe ? l10n.calSyncOnlyYou : l10n.calSyncFamilySees) : e.ownerName;
    final muted = e.busyOnly || (e.title?.trim().isEmpty ?? true);
    return Card(
      child: ListTile(
        key: Key('outside.${e.provider.name}.${e.start.millisecondsSinceEpoch}.${e.title}'),
        onTap: () => showOutsideEventSheet(context, ref, e),
        leading: Container(width: 5, height: 40, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3))),
        minLeadingWidth: 8,
        title: Text(outsideTitle(l10n, e), style: theme.textTheme.titleSmall?.copyWith(color: muted ? theme.colorScheme.onSurfaceVariant : null)),
        subtitle: Row(children: [
          if (e.mine && e.mode == ShareMode.onlyMe) ...[
            Icon(HallyIcons.lock, size: 13, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(width: 3)
          ],
          Flexible(
              child: Text([time, e.calendarName, if (who != null && who.isNotEmpty) who].join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis)),
        ]),
        trailing: Tooltip(message: providerName(l10n, e.provider), child: ProviderMark(provider: e.provider, size: 28)),
      ),
    );
  }
}

String repeatLabel(AppLocalizations l10n, EventRepeat repeat) => switch (repeat) {
      EventRepeat.none => l10n.repeatNone,
      EventRepeat.daily => l10n.repeatDaily,
      EventRepeat.weekly => l10n.repeatWeekly,
      EventRepeat.monthly => l10n.repeatMonthly,
    };

/// The same day [direction] months away, or that month's last day (31 Jan → 28 Feb). Works across years:
/// December → January used to ask for "month 13" and threw, so the arrows did nothing in December.
@visibleForTesting
DateTime stepMonth(DateTime day, int direction) {
  final first = DateTime(day.year, day.month + direction);
  return DateTime(first.year, first.month, math.min(day.day, DateUtils.getDaysInMonth(first.year, first.month)));
}

/// "6 – 12 Ara" for the week strip.
String _weekLabel(List<DateTime> dates, String locale) {
  final first = dates.first, last = dates.last;
  if (first.month == last.month) return '${first.day} – ${DateFormat.MMMd(locale).format(last)}';
  return '${DateFormat.MMMd(locale).format(first)} – ${DateFormat.MMMd(locale).format(last)}';
}

/// The month (or week) with big arrows on both sides, right above the grid where people look for them.
class _PeriodBar extends StatelessWidget {
  const _PeriodBar({required this.label, required this.previousTooltip, required this.nextTooltip, required this.onStep});

  final String label;
  final String previousTooltip;
  final String nextTooltip;
  final void Function(int direction) onStep;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: HallySpace.sm),
      child: Row(children: [
        IconButton.filledTonal(
          key: const Key('calendar.previous'),
          tooltip: previousTooltip,
          icon: const Icon(HallyIcons.caretLeft),
          onPressed: () => onStep(-1),
        ),
        Expanded(
          child: Text(label,
              key: const Key('calendar.period'),
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        ),
        IconButton.filledTonal(
          key: const Key('calendar.next'),
          tooltip: nextTooltip,
          icon: const Icon(HallyIcons.caretRight),
          onPressed: () => onStep(1),
        ),
      ]),
    );
  }
}

/// Swiping left shows the next month (or week), swiping right the previous one.
class _Swipe extends StatelessWidget {
  const _Swipe({required this.onStep, required this.child});

  final void Function(int direction) onStep;
  final Widget child;

  @override
  Widget build(BuildContext context) => GestureDetector(
        key: const Key('calendar.swipe'),
        behavior: HitTestBehavior.translucent,
        onHorizontalDragEnd: (d) {
          final v = d.primaryVelocity ?? 0;
          if (v.abs() < 200) return;
          onStep(v < 0 ? 1 : -1);
        },
        child: child,
      );
}

/// Six Monday-first weeks; days outside the month are dimmed but still tappable.
class _MonthGrid extends StatelessWidget {
  const _MonthGrid({
    required this.range,
    required this.month,
    required this.selected,
    required this.dots,
    required this.locale,
    required this.onTap,
  });

  final CalendarRange range;
  final int month;
  final DateTime selected;
  final List<Color> Function(DateTime) dots;
  final String locale;
  final ValueChanged<DateTime> onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dates = range.dates;
    final today = DateUtils.dateOnly(DateTime.now());
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: HallySpace.sm),
      child: Column(
        children: [
          Row(
            children: [
              for (final d in dates.take(7))
                Expanded(
                  child: Center(
                    child:
                        Text(DateFormat.E(locale).format(d), style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                  ),
                ),
            ],
          ),
          const SizedBox(height: HallySpace.xs),
          for (var w = 0; w < 6; w++)
            Row(
              children: [
                for (final d in dates.skip(w * 7).take(7))
                  Expanded(
                    child: _MonthCell(
                      day: d,
                      inMonth: d.month == month,
                      isToday: d == today,
                      selected: DateUtils.isSameDay(d, selected),
                      dots: dots(d),
                      onTap: () => onTap(d),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _MonthCell extends StatelessWidget {
  const _MonthCell({
    required this.day,
    required this.inMonth,
    required this.isToday,
    required this.selected,
    required this.dots,
    required this.onTap,
  });

  final DateTime day;
  final bool inMonth;
  final bool isToday;
  final bool selected;
  final List<Color> dots;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      key: Key('calendar.day.${day.year}-${day.month}-${day.day}'),
      borderRadius: BorderRadius.circular(HallyRadius.sm),
      onTap: onTap,
      child: SizedBox(
        height: 52,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _DayNumber(day: day, selected: selected, isToday: isToday, dimmed: !inMonth),
            const SizedBox(height: 3),
            DayDots(colors: dots),
          ],
        ),
      ),
    );
  }
}

/// The day number: the selected day in a dark (ink) circle, today with a thin cherry ring. Cherry stays for actions.
class _DayNumber extends StatelessWidget {
  const _DayNumber({required this.day, required this.selected, required this.isToday, this.dimmed = false});

  final DateTime day;
  final bool selected;
  final bool isToday;
  final bool dimmed;
  static const double size = 32;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final b = theme.brightness;
    final fg = selected
        ? theme.colorScheme.surface
        : isToday
            ? HallyColors.readableOn(HallyColors.cherry, b)
            : dimmed
                ? theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.5)
                : theme.colorScheme.onSurface;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: selected ? theme.colorScheme.onSurface : null,
        border: isToday && !selected ? Border.all(color: HallyColors.accent(HallyColors.cherry, b), width: 1.5) : null,
      ),
      child: Text('${day.day}',
          style: theme.textTheme.bodyMedium?.copyWith(
              color: fg, fontWeight: selected || isToday ? FontWeight.w800 : FontWeight.w500, fontFeatures: const [FontFeature.tabularFigures()])),
    );
  }
}

/// Up to three dots in the items' colours, then "+N". Takes the same height when empty so rows line up.
class DayDots extends StatelessWidget {
  const DayDots({super.key, required this.colors, this.onDark = false});

  final List<Color> colors;

  /// On the selected (dark) chip the dots turn the chip's text colour.
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final extra = colors.length - 3;
    return SizedBox(
      height: 8,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final c in colors.take(3))
            Container(
              width: 6,
              height: 6,
              margin: const EdgeInsets.symmetric(horizontal: 1.5),
              decoration: BoxDecoration(shape: BoxShape.circle, color: onDark ? theme.colorScheme.surface : c),
            ),
          if (extra > 0)
            Padding(
              padding: const EdgeInsets.only(left: 1),
              child: Text('+$extra',
                  style: TextStyle(
                      fontSize: 9, height: 1, fontWeight: FontWeight.w800, color: onDark ? theme.colorScheme.surface : theme.colorScheme.onSurfaceVariant)),
            ),
        ],
      ),
    );
  }
}

/// "Bugün · 9 Aralık" (or the chosen day) above the rail, with how many things it holds.
class _DayHeader extends StatelessWidget {
  const _DayHeader({required this.day, required this.count, required this.locale});

  final DateTime day;
  final int count;
  final String locale;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final isToday = DateUtils.isSameDay(day, DateTime.now());
    final label = isToday ? '${l10n.calendarToday} · ${DateFormat.MMMMd(locale).format(day)}' : DateFormat.MMMMEEEEd(locale).format(day);
    return Padding(
      padding: const EdgeInsets.fromLTRB(HallySpace.xs, HallySpace.sm, 0, HallySpace.sm),
      child: Row(
        children: [
          Flexible(
            child: Semantics(
              header: true,
              child: Text(label, key: const Key('calendar.dayHeader'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
            ),
          ),
          if (count > 0) ...[
            const SizedBox(width: HallySpace.sm),
            HallyPill(label: '$count', color: theme.colorScheme.onSurfaceVariant),
          ],
        ],
      ),
    );
  }
}

class _DayChip extends StatelessWidget {
  const _DayChip({required this.day, required this.selected, required this.dots, required this.locale, required this.onTap});

  final DateTime day;
  final bool selected;
  final List<Color> dots;
  final String locale;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isToday = DateUtils.isSameDay(day, DateTime.now());
    final fg = selected ? theme.colorScheme.surface : theme.colorScheme.onSurface;
    // "Sıcak ışık": every day is a soft pill, the chosen one an ink pill.
    return InkWell(
      borderRadius: BorderRadius.circular(HallyRadius.pill),
      onTap: onTap,
      child: AnimatedContainer(
        duration: HallyMotion.fast,
        margin: const EdgeInsets.all(2),
        padding: const EdgeInsets.symmetric(vertical: HallySpace.sm + 2),
        decoration: BoxDecoration(
          color: selected ? theme.colorScheme.onSurface : theme.colorScheme.surfaceContainer,
          borderRadius: BorderRadius.circular(HallyRadius.pill),
          border: isToday && !selected ? Border.all(color: HallyColors.accent(HallyColors.cherry, theme.brightness), width: 1.5) : null,
        ),
        child: Column(
          children: [
            Text(DateFormat.E(locale).format(day), style: theme.textTheme.labelSmall?.copyWith(color: fg)),
            const SizedBox(height: 2),
            Text('${day.day}', style: theme.textTheme.titleMedium?.copyWith(color: fg, fontWeight: FontWeight.w800)),
            const SizedBox(height: 3),
            DayDots(colors: dots, onDark: selected),
          ],
        ),
      ),
    );
  }
}
