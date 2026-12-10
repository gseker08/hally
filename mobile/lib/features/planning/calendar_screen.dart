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
import '../family/children.dart';
import '../notifications/reminder_sheet.dart';
import '../sharing/helper_share_sheet.dart';
import '../sharing/sharing_repository.dart';
import '../exams/exams.dart';
import '../rides/rides_widgets.dart' show EventRideRow;
import '../notifications/notification_routes.dart';
import '../../core/api/api_error_text.dart';
import 'event_editor.dart';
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
    final settings = ref.read(calendarSyncSettingsProvider).valueOrNull;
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
    final familyId = ref.watch(meProvider).valueOrNull?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());

    final range = _range(familyId);
    final child = ref.watch(childFilterProvider);
    final events = ref.watch(calendarEventsProvider(range)).whenData((all) => filterForProfile(ref, familyId, all, (e) => e.childIds));
    final caregiver = ref.watch(isCaregiverProvider);
    // Phone and shared calendars belong to the whole family view: a child filter hides them, like untagged events.
    final outside =
        caregiver || child != null ? const <OutsideEvent>[] : ref.watch(outsideEventsProvider(range)).valueOrNull ?? const <OutsideEvent>[];
    bool hasEvents(DateTime d) => (events.valueOrNull?.any((e) => DateUtils.isSameDay(e.startsAt, d)) ?? false) || outside.any((e) => _onDay(e, d));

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
                    ButtonSegment(value: _CalendarView.week, label: Text(l10n.calendarWeek, key: const Key('calendar.view.week'))),
                    ButtonSegment(value: _CalendarView.month, label: Text(l10n.calendarMonth, key: const Key('calendar.view.month'))),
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
                          hasEvents: hasEvents(d),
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
                hasEvents: hasEvents,
                locale: locale,
                onTap: (d) => setState(() => _selected = d),
              ),
            ),
          const SizedBox(height: HallySpace.sm),
          Expanded(
            child: events.when(
              loading: () => const HallyLoading(),
              error: (_, __) => HallyErrorState(onRetry: () => ref.invalidate(calendarEventsProvider(range))),
              data: (events) {
                final today = events.where((e) => DateUtils.isSameDay(e.startsAt, _selected)).toList();
                final outsideToday = outside.where((e) => _onDay(e, _selected)).toList();
                final studyRows = ExamStudyRows(familyId: familyId, day: _selected, childId: child);
                if (today.isEmpty && outsideToday.isEmpty && !ref.watch(hasStudyRowsProvider((familyId, _selected, child)))) {
                  return HallyEmptyState(icon: HallyIcons.calendarCheck, title: l10n.calendarEmpty, body: l10n.calendarEmptyBody);
                }
                final rows = <(DateTime, bool, Widget)>[
                  for (final e in outsideToday) (e.start, e.allDay, _OutsideEventCard(event: e)),
                  for (final e in today)
                    (
                      e.startsAt,
                      e.allDay,
                      Card(
                        child: ListTile(
                          key: Key('event.${e.id}'),
                          onTap: ref.watch(isCaregiverProvider) ? null : () => _editEvent(familyId, e),
                          leading: e.examId != null
                              ? const HallyIconBadge(icon: HallyIcons.notePencil, color: HallyModule.study)
                              : const HallyIconBadge(icon: HallyIcons.calendarBlank, color: HallyModule.calendar),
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
                ];
                // All-day first, then by time; Hally and outside events interleave.
                rows.sort((a, b) => a.$2 != b.$2 ? (a.$2 ? -1 : 1) : a.$1.compareTo(b.$1));
                return ListView(
                  padding: const EdgeInsets.fromLTRB(HallySpace.md, 0, HallySpace.md, 120),
                  children: [studyRows, for (final r in rows) r.$3],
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
    required this.hasEvents,
    required this.locale,
    required this.onTap,
  });

  final CalendarRange range;
  final int month;
  final DateTime selected;
  final bool Function(DateTime) hasEvents;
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
                      hasEvents: hasEvents(d),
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
    required this.hasEvents,
    required this.onTap,
  });

  final DateTime day;
  final bool inMonth;
  final bool isToday;
  final bool selected;
  final bool hasEvents;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fg = selected
        ? Colors.white
        : inMonth
            ? theme.colorScheme.onSurface
            : theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.5);
    return InkWell(
      key: Key('calendar.day.${day.year}-${day.month}-${day.day}'),
      borderRadius: BorderRadius.circular(HallyRadius.sm),
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.all(2),
        height: 44,
        decoration: BoxDecoration(
          gradient: selected ? HallyGradients.cherry : null,
          borderRadius: BorderRadius.circular(HallyRadius.sm),
          border: isToday && !selected ? Border.all(color: theme.colorScheme.primary) : null,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text('${day.day}', style: theme.textTheme.bodyMedium?.copyWith(color: fg, fontWeight: isToday ? FontWeight.w700 : null)),
            const SizedBox(height: 2),
            Container(
              width: 5,
              height: 5,
              decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: hasEvents
                      ? (selected ? Colors.white : HallyColors.accent(HallyModule.calendar, Theme.of(context).brightness))
                      : Colors.transparent),
            ),
          ],
        ),
      ),
    );
  }
}

class _DayChip extends StatelessWidget {
  const _DayChip({required this.day, required this.selected, required this.hasEvents, required this.locale, required this.onTap});

  final DateTime day;
  final bool selected;
  final bool hasEvents;
  final String locale;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fg = selected ? Colors.white : theme.colorScheme.onSurface;
    return InkWell(
      borderRadius: BorderRadius.circular(HallyRadius.md),
      onTap: onTap,
      child: AnimatedContainer(
        duration: HallyMotion.fast,
        margin: const EdgeInsets.all(2),
        padding: const EdgeInsets.symmetric(vertical: HallySpace.sm),
        decoration: BoxDecoration(
          gradient: selected ? HallyGradients.cherry : null,
          borderRadius: BorderRadius.circular(HallyRadius.md),
        ),
        child: Column(
          children: [
            Text(DateFormat.E(locale).format(day), style: theme.textTheme.labelSmall?.copyWith(color: fg)),
            const SizedBox(height: 2),
            Text('${day.day}', style: theme.textTheme.titleMedium?.copyWith(color: fg)),
            const SizedBox(height: 2),
            Container(
              width: 5,
              height: 5,
              decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: hasEvents
                      ? (selected ? Colors.white : HallyColors.accent(HallyModule.calendar, Theme.of(context).brightness))
                      : Colors.transparent),
            ),
          ],
        ),
      ),
    );
  }
}
