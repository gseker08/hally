import 'dart:async';
import '../../core/design/sheet_close.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/auth/auth_repository.dart';
import '../../core/design/time_picker.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../elder/elder.dart';
import '../family/children.dart';
import '../family/family_repository.dart';
import '../planning/planning_repository.dart';
import 'medications_repository.dart';
import '../../core/api/api_error_text.dart';
import 'package:hally/core/design/icons.dart';

/// "14:05", or "23 Kas 14:05" when it is not today.
String formatDoseTime(BuildContext context, DateTime t, {DateTime? now}) {
  final locale = Localizations.localeOf(context).toLanguageTag();
  final n = now ?? DateTime.now();
  final sameDay = t.year == n.year && t.month == n.month && t.day == n.day;
  return sameDay ? DateFormat.Hm(locale).format(t) : DateFormat.MMMd(locale).add_Hm().format(t);
}

/// Hours like "6 sa" / "6 h"; minutes when not whole hours.
String formatInterval(AppLocalizations l10n, int minutes) => minutes % 60 == 0 ? l10n.medicationHours(minutes ~/ 60) : l10n.medicationMinutes(minutes);

/// One line on how a medicine stands today: for a daily plan the missed or next planned dose, else the last dose.
/// The bool is true when it needs attention (orange, never red).
(String, bool) medicationStatus(BuildContext context, Medication m, {DateTime? now}) {
  final l10n = AppLocalizations.of(context);
  if (m.isScheduled) {
    final missed = m.today.where((s) => s.missed && !s.given).lastOrNull;
    if (missed != null) return (l10n.medicationSlotMissedLine(missed.time), true);
    final next = m.today.where((s) => !s.given).firstOrNull;
    return next == null ? (l10n.medicationAllGivenToday, false) : (l10n.medicationNextSlot(next.time), false);
  }
  final last = m.lastDose;
  return last == null
      ? (l10n.medicationNoDoseYet, false)
      : (l10n.medicationLastGivenBy(last.givenByName ?? l10n.medicationSomeone, formatDoseTime(context, last.givenAt, now: now)), false);
}

class MedicationsScreen extends ConsumerStatefulWidget {
  const MedicationsScreen({super.key});

  @override
  ConsumerState<MedicationsScreen> createState() => _MedicationsScreenState();
}

class _MedicationsScreenState extends ConsumerState<MedicationsScreen> {
  // "May be given now" changes with the clock, not only with data.
  late final Timer _tick = Timer.periodic(const Duration(seconds: 30), (_) => setState(() {}));

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());
    final children = watchPeople(ref, familyId);
    final meds = ref.watch(medicationsProvider(familyId));
    final filter = ref.watch(childFilterProvider);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.medicationsTitle)),
      floatingActionButton: children.isEmpty || ref.watch(isCaregiverProvider)
          ? null
          : FloatingActionButton.extended(
              key: const Key('medication.add'),
              onPressed: () => showMedicationSheet(context, ref, familyId: familyId, children: children),
              icon: const Icon(HallyIcons.plus),
              label: Text(l10n.medicationAdd),
            ),
      body: children.isEmpty
          ? HallyEmptyState(icon: HallyIcons.pill, title: l10n.medicationsTitle, body: l10n.medicationsNoChildren)
          : meds.when(
              loading: () => const HallyLoading(),
              error: (e, _) => HallyErrorState(error: e, onRetry: () => ref.invalidate(medicationsProvider(familyId))),
              data: (all) {
                final list = filter == null ? all : all.where((m) => m.childId == filter).toList();
                final byId = {for (final c in children) c.id: c};
                return RefreshIndicator(
                  onRefresh: () => ref.refresh(medicationsProvider(familyId).future),
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(0, HallySpace.sm, 0, 120),
                    children: [
                      ChildFilterBar(familyId: familyId, includeElders: true, nameOf: (p) => personName(l10n, p)),
                      if (list.isEmpty)
                        HallyEmptyState(
                            icon: HallyIcons.pill,
                            title: l10n.medicationsEmpty,
                            // A caregiver cannot add medicines: no "add one" for them.
                            body: ref.watch(isCaregiverProvider) ? l10n.medicationsEmptyCaregiver : l10n.medicationsEmptyBody)
                      else
                        for (final m in list)
                          if (byId[m.childId] case final child?)
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: HallySpace.md),
                              child: MedicationCard(familyId: familyId, medication: m, child: child, children: children),
                            ),
                      Padding(
                        padding: const EdgeInsets.all(HallySpace.md),
                        child: Text(l10n.medicationDisclaimer, style: Theme.of(context).textTheme.bodySmall),
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}

class MedicationCard extends ConsumerStatefulWidget {
  const MedicationCard({super.key, required this.familyId, required this.medication, required this.child, required this.children});

  final String familyId;
  final Medication medication;
  final ChildProfile child;
  final List<ChildProfile> children;

  @override
  ConsumerState<MedicationCard> createState() => _MedicationCardState();
}

class _MedicationCardState extends ConsumerState<MedicationCard> {
  bool _busy = false;

  Future<void> _give() async {
    final l10n = AppLocalizations.of(context);
    final repo = ref.read(medicationsRepositoryProvider);
    // A daily plan: the dose covers the missed or current planned time.
    final slot = widget.medication.slotToGive(DateTime.now())?.at;
    setState(() => _busy = true);
    try {
      try {
        await repo.give(widget.familyId, widget.medication.id, scheduledFor: slot);
      } on DoseWarning catch (w) {
        if (!mounted) return;
        final ok = await _confirmEarly(w);
        if (ok != true) return;
        await repo.give(widget.familyId, widget.medication.id, force: true, scheduledFor: slot);
      }
      ref.invalidate(medicationsProvider(widget.familyId));
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.medicationGiven(widget.medication.name))));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool?> _confirmEarly(DoseWarning w) {
    final l10n = AppLocalizations.of(context);
    final who = w.lastDose.givenByName ?? l10n.medicationSomeone;
    final at = formatDoseTime(context, w.lastDose.givenAt);
    final next = w.nextAllowedAt == null ? null : formatDoseTime(context, w.nextAllowedAt!);
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(HallyIcons.warning, color: HallyColors.apricot),
        title: Text(w.isDailyLimit ? l10n.medicationLimitTitle : l10n.medicationTooSoonTitle),
        content: Text([l10n.medicationLastGivenBy(who, at), if (next != null) l10n.medicationNextAfter(next)].join('\n')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(MaterialLocalizations.of(context).cancelButtonLabel)),
          TextButton(key: const Key('medication.force'), onPressed: () => Navigator.pop(context, true), child: Text(l10n.medicationSaveAnyway)),
        ],
      ),
    );
  }

  Future<void> _whoBuys() async {
    final l10n = AppLocalizations.of(context);
    final me = ref.read(meProvider).value?.id;
    final title = l10n.medicationRefillTask(widget.medication.name);
    try {
      await ref
          .read(planningRepositoryProvider)
          .createTask(widget.familyId, title: title, dueDate: DateTime.now(), childIds: [widget.medication.childId], assigneeUserId: me);
      ref.invalidate(todayProvider(widget.familyId));
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(l10n.medicationRefillMine(title))));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
    }
  }

  Future<void> _updateStock() async {
    final l10n = AppLocalizations.of(context);
    final m = widget.medication;
    final value = await showDialog<int>(context: context, builder: (_) => _StockDialog(stock: m.stock));
    if (value == null || value < 0) return;
    try {
      await ref.read(medicationsRepositoryProvider).setStock(widget.familyId, m.id, value);
      ref.invalidate(medicationsProvider(widget.familyId));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final m = widget.medication;
    final now = DateTime.now();
    final canGive = m.isScheduled || m.canGiveAt(now);
    final (status, attention) = medicationStatus(context, m, now: now);
    final last = m.lastDose;
    final below = actionsBelow(context);
    final give = FilledButton.icon(
      key: Key('medication.give.${m.id}'),
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: HallySpace.md),
        backgroundColor: canGive ? null : theme.colorScheme.surfaceContainerHighest,
        foregroundColor: canGive ? null : theme.colorScheme.onSurface,
      ),
      onPressed: _busy || (m.isScheduled && m.slotToGive(now) == null) ? null : _give,
      icon: const Icon(HallyIcons.check),
      label: Text(l10n.medicationGive),
    );
    final refill = Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        TextButton(key: Key('medication.whoBuys.${m.id}'), onPressed: _whoBuys, child: Text(l10n.medicationWhoBuys)),
        TextButton(key: Key('medication.stock.${m.id}'), onPressed: _updateStock, child: Text(l10n.medicationUpdateStock)),
      ],
    );
    return Card(
      child: InkWell(
        key: Key('medication.${m.id}'),
        borderRadius: BorderRadius.circular(HallyRadius.lg),
        onTap: () => showDoseHistory(context, ref, familyId: widget.familyId, medication: m, child: widget.child, children: widget.children),
        child: Padding(
          padding: const EdgeInsets.all(HallySpace.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  ChildBadge(child: widget.child, size: 36),
                  const SizedBox(width: HallySpace.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(m.dose == null ? m.name : '${m.name} · ${m.dose}', style: theme.textTheme.titleSmall),
                        if (!m.isScheduled)
                          Text(
                            last == null
                                ? l10n.medicationNoDoseYet
                                : l10n.medicationLastGivenBy(last.givenByName ?? l10n.medicationSomeone, formatDoseTime(context, last.givenAt, now: now)),
                            style: theme.textTheme.bodySmall,
                          ),
                        Text(
                          m.isScheduled
                              ? status
                              : canGive
                                  ? l10n.medicationCanGiveNow
                                  : l10n.medicationNextAfter(formatDoseTime(context, m.nextAllowedAt!, now: now)),
                          key: Key('medication.status.${m.id}'),
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: m.isScheduled
                                ? HallyColors.accent(attention ? HallyColors.apricot : HallyColors.mintDeep, theme.brightness)
                                : HallyColors.accent(canGive ? HallyColors.mintDeep : HallyColors.apricot, theme.brightness),
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!below) ...[const SizedBox(width: HallySpace.sm), give],
                ],
              ),
              if (below) ...[const SizedBox(height: HallySpace.sm), give],
              if (m.isScheduled) ...[
                const SizedBox(height: HallySpace.sm),
                for (final slot in m.today) _SlotRow(slot: slot, key: Key('medication.slot.${m.id}.${slot.time}')),
              ],
              if (m.stock != null) ...[
                const SizedBox(height: HallySpace.sm),
                if (m.runningOut)
                  Container(
                    key: Key('medication.refill.${m.id}'),
                    padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.xs, HallySpace.sm),
                    decoration: BoxDecoration(
                      color: HallyColors.apricot.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(HallyRadius.md),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Row(
                          children: [
                            const Icon(HallyIcons.archive, color: HallyColors.apricot, size: 20),
                            const SizedBox(width: HallySpace.sm),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(l10n.medicationDaysLeft(m.daysLeft!), style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
                                  Text(l10n.medicationRefillHint, style: theme.textTheme.bodySmall),
                                ],
                              ),
                            ),
                            if (!below) refill,
                          ],
                        ),
                        if (below) refill,
                      ],
                    ),
                  )
                else
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      key: Key('medication.stock.${m.id}'),
                      onPressed: _updateStock,
                      icon: const Icon(HallyIcons.archive, size: 18),
                      label: Text(m.daysLeft != null ? l10n.medicationDaysLeft(m.daysLeft!) : l10n.medicationStockLeft(m.stock!)),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// "Kutu sayısını güncelle": how many are in the box now.
class _StockDialog extends StatefulWidget {
  const _StockDialog({this.stock});

  final int? stock;

  @override
  State<_StockDialog> createState() => _StockDialogState();
}

class _StockDialogState extends State<_StockDialog> {
  late final _controller = TextEditingController(text: widget.stock?.toString() ?? '');

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(l10n.medicationUpdateStock),
      content: TextField(
        key: const Key('medication.stockCount'),
        controller: _controller,
        autofocus: true,
        keyboardType: TextInputType.number,
        decoration: InputDecoration(labelText: l10n.medicationStockLabel),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(MaterialLocalizations.of(context).cancelButtonLabel)),
        TextButton(
          key: const Key('medication.stockSave'),
          onPressed: () => Navigator.pop(context, int.tryParse(_controller.text.trim())),
          child: Text(l10n.eventSave),
        ),
      ],
    );
  }
}

/// "Akşam 20:00 · Beloc" with its state: given (who, when), to come, or not marked (orange).
class _SlotRow extends StatelessWidget {
  const _SlotRow({super.key, required this.slot});

  final DoseSlot slot;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final dose = slot.dose;
    final (icon, color, text) = dose != null
        ? (
            HallyIcons.checkCircle,
            HallyColors.mintDeep,
            l10n.medicationSlotGiven(formatDoseTime(context, dose.givenAt), dose.givenByName ?? l10n.medicationSomeone)
          )
        : slot.missed
            ? (HallyIcons.warningCircle, HallyColors.apricot, l10n.medicationSlotMissed)
            : (HallyIcons.circle, theme.colorScheme.onSurfaceVariant, l10n.medicationSlotPending);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: HallySpace.sm),
          SizedBox(width: 52 + textGrowth(context, 40), child: Text(slot.time, style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700))),
          Expanded(child: Text(text, style: theme.textTheme.bodySmall?.copyWith(color: dose == null ? color : null))),
        ],
      ),
    );
  }
}

/// Dose history with undo, plus edit and "end course".
Future<void> showDoseHistory(BuildContext context, WidgetRef ref,
    {required String familyId, required Medication medication, required ChildProfile child, required List<ChildProfile> children}) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _DoseHistory(familyId: familyId, medication: medication, child: child, children: children),
  );
}

class _DoseHistory extends ConsumerWidget {
  const _DoseHistory({required this.familyId, required this.medication, required this.child, required this.children});

  final String familyId;
  final Medication medication;
  final ChildProfile child;
  final List<ChildProfile> children;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final m = medication;
    final doses = ref.watch(medicationDosesProvider((familyId, m.id)));
    final rule = [
      if (m.isScheduled) m.times.join(' · '),
      l10n.medicationEvery(formatInterval(l10n, m.minIntervalMinutes)),
      if (m.maxDosesPerDay != null) l10n.medicationMaxPerDay(m.maxDosesPerDay!),
    ].join(' · ');
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.6,
      maxChildSize: 0.9,
      builder: (context, scroll) => ListView(
        controller: scroll,
        padding: const EdgeInsets.fromLTRB(HallySpace.lg, 0, HallySpace.lg, HallySpace.lg),
        children: [
          Row(
            children: [
              ChildBadge(child: child, size: 32),
              const SizedBox(width: HallySpace.sm),
              Expanded(child: Text(m.dose == null ? m.name : '${m.name} · ${m.dose}', style: theme.textTheme.titleLarge)),
            ],
          ),
          const SizedBox(height: HallySpace.xs),
          Text(rule, style: theme.textTheme.bodySmall),
          if (m.notes != null) Text(m.notes!, style: theme.textTheme.bodySmall),
          Wrap(
            spacing: HallySpace.xs,
            children: [
              if (!ref.watch(isCaregiverProvider))
                TextButton.icon(
                  key: const Key('medication.edit'),
                  onPressed: () async {
                    Navigator.pop(context);
                    await showMedicationSheet(context, ref, familyId: familyId, children: children, medication: m);
                  },
                  icon: const Icon(HallyIcons.pencilSimple),
                  label: Text(l10n.medicationEdit),
                ),
              if (!ref.watch(isCaregiverProvider))
                TextButton.icon(
                  key: const Key('medication.end'),
                  onPressed: () async {
                    await ref.read(medicationsRepositoryProvider).update(familyId, m.id, MedicationInput.from(m, active: false));
                    ref.invalidate(medicationsProvider(familyId));
                    if (context.mounted) Navigator.pop(context);
                  },
                  icon: const Icon(HallyIcons.checkCircle),
                  label: Text(l10n.medicationEnd),
                ),
            ],
          ),
          const Divider(),
          Text(l10n.medicationHistory, style: theme.textTheme.labelLarge),
          doses.when(
            loading: () => const Padding(padding: EdgeInsets.all(HallySpace.lg), child: HallyLoading()),
            error: (_, __) => Text(l10n.errorGeneric),
            data: (list) => list.isEmpty
                ? Padding(padding: const EdgeInsets.symmetric(vertical: HallySpace.md), child: Text(l10n.medicationNoDoseYet))
                : Column(
                    children: [
                      for (final d in list)
                        ListTile(
                          key: Key('dose.${d.id}'),
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(d.overrodeWarning ? HallyIcons.warning : HallyIcons.checkCircle,
                              color: d.overrodeWarning ? HallyColors.apricot : HallyColors.mint),
                          title: Text(formatDoseTime(context, d.givenAt)),
                          subtitle: Text([d.givenByName ?? l10n.medicationSomeone, if (d.note != null) d.note!].join(' · ')),
                          trailing: IconButton(
                            key: Key('dose.delete.${d.id}'),
                            tooltip: l10n.medicationUndoDose,
                            icon: const Icon(HallyIcons.arrowCounterClockwise),
                            onPressed: () async {
                              await ref.read(medicationsRepositoryProvider).deleteDose(familyId, m.id, d.id);
                              ref.invalidate(medicationDosesProvider((familyId, m.id)));
                              ref.invalidate(medicationsProvider(familyId));
                            },
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

const _intervalChoices = [4, 6, 8, 12, 24];

/// The spacing rule for fixed times when none is picked: the shortest gap between two planned times (across midnight
/// too) less the three hours "Aldım" may come early, at least an hour. Null without times.
int? intervalFromTimes(List<String> times) {
  if (times.isEmpty) return null;
  final minutes = [for (final t in times) int.parse(t.substring(0, 2)) * 60 + int.parse(t.substring(3, 5))]..sort();
  var gap = 24 * 60;
  for (var i = 0; i < minutes.length; i++) {
    final next = i + 1 < minutes.length ? minutes[i + 1] : minutes.first + 24 * 60;
    if (next - minutes[i] < gap) gap = next - minutes[i];
  }
  return (gap - 180).clamp(60, 24 * 60);
}

const _maxChoices = [2, 3, 4, 5];

/// Add or edit a medication. The interval is the parents' own rule; Hally does not suggest one.
Future<void> showMedicationSheet(BuildContext context, WidgetRef ref,
    {required String familyId, required List<ChildProfile> children, Medication? medication}) async {
  // Opened from the history sheet, which closes first: keep the container, not that sheet's ref.
  final container = ProviderScope.containerOf(context, listen: false);
  final saved = await showModalBottomSheet<bool>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) => withSheetClose(sheetContext, _MedicationSheet(familyId: familyId, children: children, medication: medication)),
  );
  if (saved == true) container.invalidate(medicationsProvider(familyId));
}

class _MedicationSheet extends ConsumerStatefulWidget {
  const _MedicationSheet({required this.familyId, required this.children, this.medication});

  final String familyId;
  final List<ChildProfile> children;
  final Medication? medication;

  @override
  ConsumerState<_MedicationSheet> createState() => _MedicationSheetState();
}

class _MedicationSheetState extends ConsumerState<_MedicationSheet> {
  late final _name = TextEditingController(text: widget.medication?.name ?? '');
  late final _dose = TextEditingController(text: widget.medication?.dose ?? '');
  late final _notes = TextEditingController(text: widget.medication?.notes ?? '');
  late String? _childId = widget.medication?.childId ?? ref.read(childFilterProvider) ?? (widget.children.length == 1 ? widget.children.first.id : null);
  late int? _hours = widget.medication == null ? null : widget.medication!.minIntervalMinutes ~/ 60;
  late int? _max = widget.medication?.maxDosesPerDay;
  late bool _remind = widget.medication?.remindNextDose ?? true;
  late bool _scheduled = widget.medication?.isScheduled ?? false;
  late final List<String> _times = [...?widget.medication?.times];
  late final _stock = TextEditingController(text: widget.medication?.stock?.toString() ?? '');
  late int _units = widget.medication?.unitsPerDose ?? 1;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _dose.dispose();
    _notes.dispose();
    _stock.dispose();
    super.dispose();
  }

  Future<void> _addTime() async {
    final l10n = AppLocalizations.of(context);
    final t = await showHallyTimePicker(context: context, initialTime: const TimeOfDay(hour: 8, minute: 0), title: l10n.medicationAddTime);
    if (t == null) return;
    final text = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    setState(() {
      if (!_times.contains(text)) _times.add(text);
      _times.sort();
    });
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    // With fixed times the spacing comes from the times themselves; picking it is optional then.
    final interval = _hours != null ? _hours! * 60 : (_scheduled ? intervalFromTimes(_times) : null);
    if (_childId == null || _name.text.trim().isEmpty || interval == null && !_scheduled) {
      setState(() => _error = l10n.medicationMissing);
      return;
    }
    if (_scheduled && _times.isEmpty) {
      setState(() => _error = l10n.medicationPlanNeedsTime);
      return;
    }
    final input = MedicationInput(
      childId: _childId!,
      name: _name.text.trim(),
      dose: _dose.text.trim().isEmpty ? null : _dose.text.trim(),
      minIntervalMinutes: interval!,
      maxDosesPerDay: _max,
      remindNextDose: _remind,
      notes: _notes.text.trim().isEmpty ? null : _notes.text.trim(),
      active: widget.medication?.active ?? true,
      times: _scheduled ? _times : const [],
      stock: int.tryParse(_stock.text.trim()),
      unitsPerDose: _units,
    );
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final repo = ref.read(medicationsRepositoryProvider);
      final m = widget.medication;
      m == null ? await repo.create(widget.familyId, input) : await repo.update(widget.familyId, m.id, input);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = apiErrorText(l10n, e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final editing = widget.medication != null;
    return Padding(
      padding: EdgeInsets.fromLTRB(HallySpace.lg, 0, HallySpace.lg, MediaQuery.viewInsetsOf(context).bottom + HallySpace.lg),
      // The form scrolls; the error and "Kaydet" stay in view below it.
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(editing ? l10n.medicationEdit : l10n.medicationAdd, style: theme.textTheme.titleLarge),
                  const SizedBox(height: HallySpace.sm),
                  if (!editing)
                    Wrap(
                      spacing: HallySpace.sm,
                      children: [
                        for (final c in widget.children)
                          ChoiceChip(
                            key: Key('medication.child.${c.id}'),
                            avatar: ChildBadge(child: c, size: 20),
                            showCheckmark: false,
                            label: Text(c.firstName),
                            selected: _childId == c.id,
                            onSelected: (_) => setState(() => _childId = c.id),
                          ),
                      ],
                    ),
                  TextField(
                    key: const Key('medication.name'),
                    controller: _name,
                    maxLength: 60,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(labelText: l10n.medicationName, hintText: l10n.medicationNameHint),
                  ),
                  TextField(
                    key: const Key('medication.dose'),
                    controller: _dose,
                    maxLength: 40,
                    decoration: InputDecoration(labelText: l10n.medicationDose, hintText: l10n.medicationDoseHint),
                  ),
                  SegmentedButton<bool>(
                    key: const Key('medication.mode'),
                    showSelectedIcon: false,
                    segments: [
                      ButtonSegment(value: false, label: HallySegmentLabel(l10n.medicationPlanWhenNeeded, key: const Key('medication.mode.whenNeeded'))),
                      ButtonSegment(value: true, label: HallySegmentLabel(l10n.medicationPlanDaily, key: const Key('medication.mode.daily'))),
                    ],
                    selected: {_scheduled},
                    onSelectionChanged: (v) => setState(() => _scheduled = v.first),
                  ),
                  if (_scheduled) ...[
                    const SizedBox(height: HallySpace.sm),
                    Wrap(
                      spacing: HallySpace.sm,
                      runSpacing: HallySpace.xs,
                      children: [
                        for (final t in _times)
                          InputChip(
                            key: Key('medication.time.$t'),
                            avatar: const Icon(HallyIcons.clock, size: 18),
                            label: Text(t),
                            deleteIcon: Icon(HallyIcons.x, size: 18, key: Key('medication.timeRemove.$t')),
                            onDeleted: () => setState(() => _times.remove(t)),
                          ),
                        ActionChip(
                          key: const Key('medication.addTime'),
                          avatar: const Icon(HallyIcons.plus, size: 18),
                          label: Text(l10n.medicationAddTime),
                          onPressed: _addTime,
                        ),
                      ],
                    ),
                    const SizedBox(height: HallySpace.xs),
                    Text(l10n.medicationPlanHint, style: theme.textTheme.bodySmall),
                  ],
                  const SizedBox(height: HallySpace.sm),
                  Text(_scheduled ? l10n.medicationIntervalOptional : l10n.medicationInterval, style: theme.textTheme.labelLarge),
                  const SizedBox(height: HallySpace.xs),
                  Wrap(
                    spacing: HallySpace.sm,
                    runSpacing: HallySpace.xs,
                    children: [
                      for (final h in _intervalChoices)
                        ChoiceChip(
                          key: Key('medication.interval.$h'),
                          label: Text(l10n.medicationHours(h)),
                          selected: _hours == h,
                          onSelected: (_) => setState(() => _hours = h),
                        ),
                    ],
                  ),
                  const SizedBox(height: HallySpace.sm),
                  Text(l10n.medicationMaxLabel, style: theme.textTheme.labelLarge),
                  const SizedBox(height: HallySpace.xs),
                  Wrap(
                    spacing: HallySpace.sm,
                    runSpacing: HallySpace.xs,
                    children: [
                      ChoiceChip(label: Text(l10n.medicationNoMax), selected: _max == null, onSelected: (_) => setState(() => _max = null)),
                      for (final n in _maxChoices)
                        ChoiceChip(key: Key('medication.max.$n'), label: Text('$n'), selected: _max == n, onSelected: (_) => setState(() => _max = n)),
                    ],
                  ),
                  SwitchListTile(
                    key: const Key('medication.remind'),
                    contentPadding: EdgeInsets.zero,
                    value: _remind,
                    onChanged: (v) => setState(() => _remind = v),
                    title: Text(l10n.medicationRemind),
                  ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: TextField(
                          key: const Key('medication.stock'),
                          controller: _stock,
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(labelText: l10n.medicationStockLabel, helperText: l10n.medicationStockHint, helperMaxLines: 2),
                        ),
                      ),
                      const SizedBox(width: HallySpace.sm),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(l10n.medicationUnitsPerDose, style: theme.textTheme.labelMedium),
                          Wrap(
                            spacing: HallySpace.xs,
                            children: [
                              for (final n in const [1, 2])
                                ChoiceChip(
                                    key: Key('medication.units.$n'), label: Text('$n'), selected: _units == n, onSelected: (_) => setState(() => _units = n)),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: HallySpace.sm),
                  TextField(
                    key: const Key('medication.notes'),
                    controller: _notes,
                    maxLength: 300,
                    maxLines: 2,
                    decoration: InputDecoration(labelText: l10n.medicationNotes),
                  ),
                  Text(l10n.medicationDisclaimer, style: theme.textTheme.bodySmall),
                ],
              ),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: HallySpace.sm),
            Text(_error!, key: const Key('medication.error'), style: theme.textTheme.bodySmall?.copyWith(color: HallyColors.accent(HallyColors.error, theme.brightness))),
          ],
          const SizedBox(height: HallySpace.md),
          FilledButton(key: const Key('medication.save'), onPressed: _busy ? null : _save, child: Text(l10n.eventSave)),
        ],
      ),
    );
  }
}
