import 'package:flutter/material.dart';
import '../../core/design/sheet_close.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/auth/auth_repository.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../family/children.dart';
import '../family/family_repository.dart';
import 'special_days.dart';
import '../../core/api/api_error_text.dart';
import 'package:hally/core/design/icons.dart';

String _locale(BuildContext context) => Localizations.localeOf(context).toLanguageTag();

/// "Doğum günü · Ela" for a birthday, the day's own name otherwise.
String specialDayLabel(AppLocalizations l10n, SpecialDay d) => d.kind == SpecialDayKind.birthday ? l10n.specialDaysBirthdayOf(d.name) : d.name;

/// "Cuma 3 Aralık · 7 yaşına giriyor".
String specialDaySubtitle(BuildContext context, SpecialDay d) {
  final l10n = AppLocalizations.of(context);
  final date = DateFormat.MMMMEEEEd(_locale(context)).format(d.nextDate);
  final n = d.turning;
  if (n == null || n <= 0 || d.kind == SpecialDayKind.other) return date;
  return '$date · ${d.kind == SpecialDayKind.birthday ? l10n.specialDaysTurning(n) : l10n.specialDaysYears(n)}';
}

/// "Bugün", "Yarın", "3 gün kaldı".
String specialDayCountdown(AppLocalizations l10n, int daysLeft) => switch (daysLeft) {
      0 => l10n.specialDaysToday,
      1 => l10n.specialDaysTomorrow,
      _ => l10n.specialDaysLeft(daysLeft),
    };

String _emoji(SpecialDayKind k) => switch (k) {
      SpecialDayKind.birthday => '🎂',
      SpecialDayKind.anniversary => '💍',
      SpecialDayKind.other => '⭐',
    };

Color _colorOf(SpecialDay d, List<ChildProfile> children) {
  if (d.childId != null) {
    for (final c in children) {
      if (c.id == d.childId) return childColor(c.color);
    }
  }
  return switch (d.kind) {
    SpecialDayKind.birthday => HallyColors.lavender,
    SpecialDayKind.anniversary => HallyColors.powder,
    SpecialDayKind.other => HallyColors.sage,
  };
}

/// The big number with "gün" under it (or the cake on the day itself).
class SpecialDayCountdownBox extends StatelessWidget {
  const SpecialDayCountdownBox({super.key, required this.daysLeft, required this.color, this.size = 56, this.solid = false});

  final int daysLeft;
  final Color color;
  final double size;
  final bool solid;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final b = Theme.of(context).brightness;
    final fg = solid ? Colors.white : HallyColors.readableOn(color, b);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: solid ? color : HallyColors.softOf(color, b), borderRadius: BorderRadius.circular(HallyRadius.md)),
      child: daysLeft == 0
          ? Center(child: Text('🎉', style: TextStyle(fontSize: size * .45)))
          : Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text('$daysLeft', style: TextStyle(fontSize: size * .38, fontWeight: FontWeight.w700, height: 1, color: fg)),
                const SizedBox(height: 2),
                Text(l10n.specialDaysDayUnit(daysLeft), style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: fg)),
              ],
            ),
    );
  }
}

/// Özel günler: birthdays and anniversaries, nearest first, each with a countdown.
class SpecialDaysScreen extends ConsumerWidget {
  const SpecialDaysScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());
    final caregiver = ref.watch(isCaregiverProvider);
    final children = watchPeople(ref, familyId);
    final days = ref.watch(specialDaysProvider(familyId));

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.specialDaysTitle),
        actions: [
          if (!caregiver)
            Padding(
              padding: const EdgeInsets.only(right: HallySpace.sm),
              child: FilledButton.icon(
                key: const Key('specialDays.add'),
                style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
                onPressed: () => showSpecialDayEditor(context, familyId: familyId),
                icon: const Icon(HallyIcons.plus, size: 18),
                label: Text(l10n.specialDaysAdd),
              ),
            ),
        ],
      ),
      body: days.when(
        loading: () => const HallyLoading(),
        error: (e, _) => HallyErrorState(error: e, onRetry: () => ref.invalidate(specialDaysProvider(familyId))),
        data: (all) {
          // Children with a birth year but no birthday yet: a nudge to add it (the age then fills itself in).
          final missing = caregiver
              ? const <ChildProfile>[]
              : children.where((c) => c.birthYear != null && !all.any((d) => d.kind == SpecialDayKind.birthday && d.childId == c.id)).toList();
          final first = all.isEmpty ? null : all.first;
          final rest = all.skip(1).toList();
          return RefreshIndicator(
            onRefresh: () => ref.refresh(specialDaysProvider(familyId).future),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, 120),
              children: [
                if (first == null)
                  Padding(
                    padding: const EdgeInsets.only(top: HallySpace.lg),
                    child: HallyEmptyState(icon: HallyIcons.cake, color: HallyColors.cherry, title: l10n.specialDaysEmpty, body: l10n.specialDaysEmptyBody),
                  )
                else
                  _HeroCard(day: first, color: _colorOf(first, children), onTap: caregiver ? null : () => showSpecialDayEditor(context, familyId: familyId, day: first)),
                if (rest.isNotEmpty) ...[
                  HallySectionHeader(title: l10n.specialDaysUpcoming),
                  Card(
                    child: Column(
                      children: [
                        for (final (i, d) in rest.indexed) ...[
                          if (i > 0) const Divider(height: 1, indent: HallySpace.md, endIndent: HallySpace.md),
                          _DayRow(day: d, color: _colorOf(d, children), onTap: caregiver ? null : () => showSpecialDayEditor(context, familyId: familyId, day: d)),
                        ],
                      ],
                    ),
                  ),
                ],
                if (missing.isNotEmpty) ...[
                  const SizedBox(height: HallySpace.md),
                  Material(
                    color: HallyColors.softOf(HallyColors.mist, theme.brightness),
                    borderRadius: BorderRadius.circular(HallyRadius.md),
                    child: InkWell(
                      key: const Key('specialDays.missing'),
                      borderRadius: BorderRadius.circular(HallyRadius.md),
                      onTap: () => showSpecialDayEditor(context, familyId: familyId, childId: missing.first.id),
                      child: Padding(
                        padding: const EdgeInsets.all(HallySpace.md - 2),
                        child: Row(children: [
                          const Text('💡', style: TextStyle(fontSize: 18)),
                          const SizedBox(width: HallySpace.sm),
                          Expanded(
                            child: Text(l10n.specialDaysMissingBirthday(missing.map((c) => c.firstName).join(', ')),
                                style: theme.textTheme.bodyMedium?.copyWith(color: HallyColors.readableOn(HallyColors.mist, theme.brightness))),
                          ),
                        ]),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

class _HeroCard extends StatelessWidget {
  const _HeroCard({required this.day, required this.color, this.onTap});

  final SpecialDay day;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    return Card(
      key: Key('specialDay.${day.id}'),
      color: HallyColors.softOf(HallyColors.cherry, b),
      child: InkWell(
        borderRadius: BorderRadius.circular(HallyRadius.lg),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(HallySpace.md),
          child: Row(children: [
            SpecialDayCountdownBox(daysLeft: day.daysLeft, color: HallyColors.cherry, size: 64, solid: true),
            const SizedBox(width: HallySpace.md),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${specialDayLabel(l10n, day)} ${_emoji(day.kind)}', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 3),
                Text(specialDaySubtitle(context, day), style: theme.textTheme.bodySmall),
                if (day.parentsOnly) ...[const SizedBox(height: 6), _ParentsOnlyPill()],
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

class _ParentsOnlyPill extends StatelessWidget {
  @override
  Widget build(BuildContext context) =>
      HallyPill(label: AppLocalizations.of(context).specialDaysParentsOnly, color: HallyColors.cherry, icon: HallyIcons.lock);
}

class _DayRow extends StatelessWidget {
  const _DayRow({required this.day, required this.color, this.onTap});

  final SpecialDay day;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return InkWell(
      key: Key('specialDay.${day.id}'),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: HallySpace.md, vertical: HallySpace.sm + 2),
        child: Row(children: [
          SpecialDayCountdownBox(daysLeft: day.daysLeft, color: color, size: 52),
          const SizedBox(width: HallySpace.md - 4),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${specialDayLabel(l10n, day)} ${_emoji(day.kind)}', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(specialDaySubtitle(context, day), style: theme.textTheme.bodySmall),
              if (day.parentsOnly) ...[const SizedBox(height: 4), _ParentsOnlyPill()],
            ]),
          ),
        ]),
      ),
    );
  }
}

/// On Today: the nearest special day in the coming week ("Ela'nın doğum günü · 3 gün kaldı").
class SpecialDayTodayCard extends ConsumerWidget {
  const SpecialDayTodayCard({super.key, required this.familyId});

  final String familyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final days = ref.watch(specialDaysProvider(familyId)).value ?? const <SpecialDay>[];
    final next = days.where((d) => d.daysLeft <= specialDayTodayWindow).firstOrNull;
    if (next == null) return const SizedBox.shrink();
    final children = watchPeople(ref, familyId);
    return Padding(
      padding: const EdgeInsets.only(bottom: HallySpace.sm),
      child: HallyPressable(
        key: const Key('today.specialDay'),
        onTap: () => context.push('/special-days'),
        child: Container(
          padding: const EdgeInsets.all(HallySpace.md - 2),
          decoration: BoxDecoration(color: theme.colorScheme.surface, borderRadius: BorderRadius.circular(HallyRadius.lg)),
          child: Row(children: [
            SpecialDayCountdownBox(daysLeft: next.daysLeft, color: next.childId == null ? HallyColors.cherry : _colorOf(next, children), size: 50, solid: true),
            const SizedBox(width: HallySpace.md - 4),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${specialDayLabel(l10n, next)} ${_emoji(next.kind)}', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text('${specialDayCountdown(l10n, next.daysLeft)} · ${specialDaySubtitle(context, next)}', style: theme.textTheme.bodySmall),
              ]),
            ),
            const Icon(HallyIcons.caretRight),
          ]),
        ),
      ),
    );
  }
}

/// Add or edit a special day.
Future<void> showSpecialDayEditor(BuildContext context, {required String familyId, SpecialDay? day, String? childId}) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) => withSheetClose(sheetContext, _SpecialDayEditor(familyId: familyId, day: day, childId: childId)),
    );

class _SpecialDayEditor extends ConsumerStatefulWidget {
  const _SpecialDayEditor({required this.familyId, this.day, this.childId});

  final String familyId;
  final SpecialDay? day;
  final String? childId;

  @override
  ConsumerState<_SpecialDayEditor> createState() => _SpecialDayEditorState();
}

class _SpecialDayEditorState extends ConsumerState<_SpecialDayEditor> {
  late SpecialDayKind _kind = widget.day?.kind ?? SpecialDayKind.birthday;
  late String? _childId = widget.day == null ? widget.childId : widget.day!.childId;
  late final _title = TextEditingController(text: widget.day?.title ?? '');
  late DateTime? _date = widget.day == null ? null : DateTime(widget.day!.year ?? 2000, widget.day!.month, widget.day!.day);
  late bool _withYear = widget.day == null || widget.day!.year != null;
  late bool _parentsOnly = widget.day?.parentsOnly ?? false;
  late bool _week = widget.day?.remindWeekBefore ?? true;
  late bool _dayBefore = widget.day?.remindDayBefore ?? true;
  late bool _onDay = widget.day?.remindOnDay ?? true;
  bool _busy = false;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  bool get _valid => _date != null && (_childId != null || _title.text.trim().isNotEmpty);

  Future<void> _pickDate(List<ChildProfile> children) async {
    final now = DateUtils.dateOnly(DateTime.now());
    final birthYear = children.where((c) => c.id == _childId).firstOrNull?.birthYear;
    final initial = _date ?? (birthYear != null && _kind == SpecialDayKind.birthday ? DateTime(birthYear, now.month, now.day) : now);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial.isAfter(now) ? now : initial,
      firstDate: DateTime(1900),
      lastDate: now.add(const Duration(days: 366)),
    );
    if (picked != null) setState(() => _date = picked);
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    final date = _date;
    if (!_valid || date == null) return;
    setState(() => _busy = true);
    final today = DateUtils.dateOnly(DateTime.now());
    final draft = SpecialDayDraft(
      kind: _kind,
      title: _childId == null ? _title.text.trim() : null,
      childId: _childId,
      month: date.month,
      day: date.day,
      year: _withYear && !date.isAfter(today) ? date.year : null,
      parentsOnly: _parentsOnly,
      remindWeekBefore: _week,
      remindDayBefore: _dayBefore,
      remindOnDay: _onDay,
    );
    try {
      final repo = ref.read(specialDaysRepositoryProvider);
      if (widget.day == null) {
        await repo.create(widget.familyId, draft);
      } else {
        await repo.update(widget.familyId, widget.day!.id, draft);
      }
      ref.invalidate(specialDaysProvider(widget.familyId));
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
      }
    }
  }

  Future<void> _delete() async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await ref.read(specialDaysRepositoryProvider).delete(widget.familyId, widget.day!.id);
      ref.invalidate(specialDaysProvider(widget.familyId));
      if (mounted) Navigator.of(context).pop();
      messenger.showSnackBar(SnackBar(content: Text(l10n.specialDaysDeleted)));
    } catch (e) {
      if (mounted) setState(() => _busy = false);
      messenger.showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final children = watchPeople(ref, widget.familyId);
    final label = theme.textTheme.labelLarge;
    final today = DateUtils.dateOnly(DateTime.now());
    final date = _date;

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(HallySpace.lg, HallySpace.sm, HallySpace.lg, HallySpace.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Expanded(
                  child: Text(widget.day == null ? l10n.specialDaysNew : l10n.specialDaysEdit, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700))),
              if (widget.day != null)
                IconButton(key: const Key('specialDay.delete'), tooltip: l10n.specialDaysDelete, onPressed: _busy ? null : _delete, icon: const Icon(HallyIcons.trash)),
            ]),
            const SizedBox(height: HallySpace.sm),
            Text(l10n.specialDaysKindLabel, style: label),
            const SizedBox(height: HallySpace.xs),
            Wrap(spacing: HallySpace.sm, runSpacing: HallySpace.xs, children: [
              for (final k in SpecialDayKind.values)
                ChoiceChip(
                  key: Key('specialDay.kind.${k.wire}'),
                  label: Text('${_emoji(k)} ${switch (k) {
                    SpecialDayKind.birthday => l10n.specialDaysKindBirthday,
                    SpecialDayKind.anniversary => l10n.specialDaysKindAnniversary,
                    SpecialDayKind.other => l10n.specialDaysKindOther,
                  }}'),
                  selected: _kind == k,
                  onSelected: (_) => setState(() => _kind = k),
                ),
            ]),
            const SizedBox(height: HallySpace.md),
            Text(l10n.specialDaysWho, style: label),
            const SizedBox(height: HallySpace.xs),
            Wrap(spacing: HallySpace.sm, runSpacing: HallySpace.xs, children: [
              for (final c in children)
                ChoiceChip(
                  key: Key('specialDay.child.${c.id}'),
                  avatar: ChildBadge(child: c, size: 20),
                  showCheckmark: false,
                  label: Text(c.firstName),
                  selected: _childId == c.id,
                  selectedColor: HallyColors.softOf(childColor(c.color), theme.brightness),
                  onSelected: (_) => setState(() => _childId = c.id),
                ),
              ChoiceChip(
                key: const Key('specialDay.someoneElse'),
                label: Text(l10n.specialDaysSomeoneElse),
                selected: _childId == null,
                onSelected: (_) => setState(() => _childId = null),
              ),
            ]),
            if (_childId == null) ...[
              const SizedBox(height: HallySpace.sm),
              TextField(
                key: const Key('specialDay.title'),
                controller: _title,
                maxLength: 60,
                textCapitalization: TextCapitalization.sentences,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(hintText: l10n.specialDaysNameHint, counterText: '', isDense: true),
              ),
            ],
            const SizedBox(height: HallySpace.md),
            Text(l10n.specialDaysDate, style: label),
            const SizedBox(height: HallySpace.xs),
            OutlinedButton.icon(
              key: const Key('specialDay.date'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48), alignment: Alignment.centerLeft),
              onPressed: () => _pickDate(children),
              icon: const Icon(HallyIcons.calendarBlank, size: 18),
              label: Text(date == null
                  ? l10n.specialDaysPickDate
                  : _withYear && !date.isAfter(today)
                      ? DateFormat.yMMMMd(_locale(context)).format(date)
                      : DateFormat.MMMMd(_locale(context)).format(date)),
            ),
            SwitchListTile(
              key: const Key('specialDay.withYear'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(l10n.specialDaysWithYear),
              subtitle: Text(l10n.specialDaysWithYearBody),
              value: _withYear,
              onChanged: (v) => setState(() => _withYear = v),
            ),
            const SizedBox(height: HallySpace.sm),
            Text(l10n.specialDaysRemind, style: label),
            const SizedBox(height: HallySpace.xs),
            Wrap(spacing: HallySpace.sm, runSpacing: HallySpace.xs, children: [
              FilterChip(
                  key: const Key('specialDay.remind.week'),
                  label: Text(l10n.specialDaysRemindWeek),
                  selected: _week,
                  onSelected: (v) => setState(() => _week = v)),
              FilterChip(
                  key: const Key('specialDay.remind.day'),
                  label: Text(l10n.specialDaysRemindDay),
                  selected: _dayBefore,
                  onSelected: (v) => setState(() => _dayBefore = v)),
              FilterChip(
                  key: const Key('specialDay.remind.onDay'),
                  label: Text(l10n.specialDaysRemindOnDay),
                  selected: _onDay,
                  onSelected: (v) => setState(() => _onDay = v)),
            ]),
            SwitchListTile(
              key: const Key('specialDay.parentsOnly'),
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.specialDaysParentsOnlyTitle),
              subtitle: Text(l10n.specialDaysParentsOnlyBody),
              value: _parentsOnly,
              onChanged: (v) => setState(() => _parentsOnly = v),
            ),
            const SizedBox(height: HallySpace.md),
            FilledButton(
              key: const Key('specialDay.save'),
              onPressed: _busy || !_valid ? null : _save,
              child: Text(l10n.specialDaysSave),
            ),
          ],
        ),
      ),
    );
  }
}
