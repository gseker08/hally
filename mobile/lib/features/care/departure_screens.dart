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
import '../family/invite_partner_screen.dart' show formatShortDate;
import '../family/kinship.dart';
import '../handoff/handoff_repository.dart';
import 'departure_repository.dart';
import '../../core/api/api_error_text.dart';
import 'package:hally/core/design/icons.dart';

String _locale(BuildContext context) => Localizations.localeOf(context).toLanguageTag();

DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// Step 1 of "Ayrılık planla": last day and what to ask the caregiver, then the handover list.
Future<void> showDepartureSheet(BuildContext context, WidgetRef ref, {required String familyId, required FamilyMember member}) async {
  final result = await showModalBottomSheet<_DepartureChoice>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) => withSheetClose(sheetContext, _DepartureSheet(member: member)),
  );
  if (result == null || !context.mounted) return;
  final d = result.lastDay;
  final day = '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  await context.push('/family/$familyId/caregiver/${member.userId}/handover?lastDay=$day'
      '&handoff=${result.askHandoff ? 1 : 0}&note=${result.askNote ? 1 : 0}');
}

class _DepartureChoice {
  const _DepartureChoice(this.lastDay, this.askHandoff, this.askNote);

  final DateTime lastDay;
  final bool askHandoff;
  final bool askNote;
}

class _DepartureSheet extends StatefulWidget {
  const _DepartureSheet({required this.member});

  final FamilyMember member;

  @override
  State<_DepartureSheet> createState() => _DepartureSheetState();
}

class _DepartureSheetState extends State<_DepartureSheet> {
  late DateTime _day = widget.member.lastDay ?? _dateOnly(DateTime.now().add(const Duration(days: 7)));
  late bool _handoff = widget.member.departing ? widget.member.askHandoff : true;
  late bool _note = widget.member.departing ? widget.member.askNote : true;

  Future<void> _pick() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _day.isBefore(_dateOnly(now)) ? now : _day,
      firstDate: _dateOnly(now),
      lastDate: now.add(const Duration(days: 365)),
    );
    if (picked != null) setState(() => _day = _dateOnly(picked));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final today = _dateOnly(DateTime.now());
    final options = [
      (l10n.departureToday, today),
      (l10n.departureTomorrow, today.add(const Duration(days: 1))),
      (l10n.departureInWeek, today.add(const Duration(days: 7))),
    ];
    final custom = !options.any((o) => o.$2 == _day);
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(HallySpace.lg, 0, HallySpace.lg, HallySpace.lg + MediaQuery.of(context).viewInsets.bottom),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.departureSheetTitle(widget.member.displayName), style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(l10n.departureSheetBody, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            const SizedBox(height: HallySpace.md),
            Text(l10n.departureLastDay, style: theme.textTheme.titleSmall),
            const SizedBox(height: HallySpace.sm),
            Wrap(
              spacing: HallySpace.sm,
              runSpacing: HallySpace.sm,
              children: [
                for (final (i, (label, day)) in options.indexed)
                  ChoiceChip(key: Key('departure.day.$i'), label: Text(label), selected: _day == day, onSelected: (_) => setState(() => _day = day)),
                ChoiceChip(
                  key: const Key('departure.day.pick'),
                  avatar: const Icon(HallyIcons.calendarBlank, size: 18),
                  label: Text(custom ? formatShortDate(_day, _locale(context)) : l10n.departurePick),
                  selected: custom,
                  onSelected: (_) => _pick(),
                ),
              ],
            ),
            const SizedBox(height: HallySpace.md),
            Text(l10n.departureAskTitle, style: theme.textTheme.titleSmall),
            SwitchListTile(
              key: const Key('departure.askHandoff'),
              contentPadding: EdgeInsets.zero,
              value: _handoff,
              onChanged: (v) => setState(() => _handoff = v),
              title: Text(l10n.departureAskHandoff),
            ),
            SwitchListTile(
              key: const Key('departure.askNote'),
              contentPadding: EdgeInsets.zero,
              value: _note,
              onChanged: (v) => setState(() => _note = v),
              title: Text(l10n.departureAskNote),
              subtitle: Text(l10n.departureAskNoteBody),
            ),
            const SizedBox(height: HallySpace.sm),
            _Notice(icon: HallyIcons.chatCircle, color: HallyColors.peach, text: l10n.departureChatWarning, brightness: b),
            const SizedBox(height: HallySpace.md),
            FilledButton(
              key: const Key('departure.next'),
              onPressed: () => Navigator.pop(context, _DepartureChoice(_day, _handoff, _note)),
              child: Text(l10n.departureNext),
            ),
          ],
        ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.icon, required this.color, required this.text, required this.brightness});

  final IconData icon;
  final Color color;
  final String text;
  final Brightness brightness;

  @override
  Widget build(BuildContext context) {
    final fg = HallyColors.readableOn(color, brightness);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: HallySpace.md, vertical: HallySpace.sm + 2),
      decoration: BoxDecoration(color: HallyColors.softOf(color, brightness), borderRadius: BorderRadius.circular(HallyRadius.md)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: fg),
          const SizedBox(width: HallySpace.sm),
          Expanded(child: Text(text, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: fg, height: 1.4))),
        ],
      ),
    );
  }
}

/// Step 2: "Devir listesi". Each of the caregiver's open tasks and school runs gets "Kime devredilsin?".
/// Weekly school runs with the same kind and time are one row (Pzt, Çar, Cum 15:30).
class HandoverScreen extends ConsumerStatefulWidget {
  const HandoverScreen({super.key, required this.familyId, required this.userId, required this.lastDay, this.askHandoff = true, this.askNote = true});

  final String familyId;
  final String userId;
  final DateTime lastDay;
  final bool askHandoff;
  final bool askNote;

  @override
  ConsumerState<HandoverScreen> createState() => _HandoverScreenState();
}

class _HandoverScreenState extends ConsumerState<HandoverScreen> {
  final Map<String, String?> _to = {};
  bool _loaded = false;
  bool _busy = false;

  Future<void> _save(Handover h) async {
    final l10n = AppLocalizations.of(context);
    setState(() => _busy = true);
    try {
      await ref.read(departureRepositoryProvider).plan(widget.familyId, widget.userId,
          lastDay: widget.lastDay, askHandoff: widget.askHandoff, askNote: widget.askNote, items: h.items, to: _to);
      ref.invalidate(familyProvider(widget.familyId));
      ref.invalidate(handoverProvider((widget.familyId, widget.userId)));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.departureSaved)));
      context.pop();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final locale = _locale(context);
    final key = (widget.familyId, widget.userId);
    final async = ref.watch(handoverProvider(key));
    final me = ref.watch(meProvider).value?.id;
    final family = ref.watch(familyProvider(widget.familyId)).value;
    final name = family?.members.where((m) => m.userId == widget.userId).firstOrNull?.displayName ?? '';
    final lastDay = formatShortDate(widget.lastDay, locale);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.handoverTitle)),
      body: async.when(
        loading: () => const HallyLoading(),
        error: (e, _) => HallyErrorState(error: e, onRetry: () => ref.invalidate(handoverProvider(key))),
        data: (h) {
          if (!_loaded) {
            _loaded = true;
            for (final i in h.items) {
              _to[i.id] = i.toUserId;
            }
          }

          String who(HandoverPerson p) {
            if (p.userId == me) return l10n.handoverMe;
            return p.kinship != null ? '${p.name} · ${kinshipLabel(l10n, p.kinship)}' : p.name;
          }

          Widget chooser(List<String> ids) {
            final current = _to[ids.first];
            return Padding(
              padding: const EdgeInsets.only(top: HallySpace.sm),
              child: Wrap(
                spacing: HallySpace.xs + 2,
                runSpacing: HallySpace.xs + 2,
                children: [
                  for (final p in h.people)
                    ChoiceChip(
                      key: Key('handover.${ids.first}.${p.userId}'),
                      label: Text(who(p)),
                      selected: current == p.userId,
                      onSelected: (_) => setState(() {
                        for (final id in ids) {
                          _to[id] = p.userId;
                        }
                      }),
                    ),
                  ChoiceChip(
                    key: Key('handover.${ids.first}.empty'),
                    label: Text(l10n.handoverEmpty),
                    selected: current == null,
                    selectedColor: HallyColors.softOf(HallyColors.peach, b),
                    onSelected: (_) => setState(() {
                      for (final id in ids) {
                        _to[id] = null;
                      }
                    }),
                  ),
                ],
              ),
            );
          }

          final tasks = h.items.where((i) => i.kind == 'Task').toList();
          // Weekly runs grouped by kind and time; date changes stay one per row.
          final groups = <String, List<HandoverItem>>{};
          for (final r in h.items.where((i) => i.kind == 'DutyRule')) {
            groups.putIfAbsent('${r.dutyKind}|${r.time}', () => []).add(r);
          }
          final overrides = h.items.where((i) => i.kind == 'DutyOverride').toList();
          String duty(String? kind) {
            final text = kind == 'DropOff' ? l10n.balanceDutyDropOff : l10n.balanceDutyPickUp;
            return text.isEmpty ? text : text[0].toUpperCase() + text.substring(1);
          }
          String time(String? t) => t == null ? '' : ' ${t.substring(0, 5)}';
          String weekdays(List<HandoverItem> rs) =>
              rs.map((r) => DateFormat.E(locale).format(DateTime(2024, 1, 1 + r.weekday!))).join(', ');
          final emptyDuties = [...groups.values.expand((g) => g), ...overrides].where((i) => _to[i.id] == null).length;

          Widget row(String title, String? sub, List<String> ids) => Padding(
                padding: const EdgeInsets.symmetric(vertical: HallySpace.sm),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                  if (sub != null) Text(sub, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                  chooser(ids),
                ]),
              );

          return HallyPage(
            bottom: FilledButton(
              key: const Key('handover.save'),
              onPressed: _busy ? null : () => _save(h),
              child: Text(l10n.handoverSave(lastDay)),
            ),
            children: [
              _Notice(icon: HallyIcons.handshake, color: HallyColors.mist, text: l10n.handoverIntro(name, lastDay), brightness: b),
              if (h.items.isEmpty) ...[
                const SizedBox(height: HallySpace.lg),
                Text(l10n.handoverNothing, style: theme.textTheme.bodyMedium),
              ],
              if (tasks.isNotEmpty) ...[
                HallySectionHeader(title: l10n.handoverTasks, count: tasks.length),
                Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: HallySpace.md, vertical: HallySpace.xs),
                    child: Column(children: [
                      for (final t in tasks) row(t.title ?? '', t.dueAt == null ? null : formatShortDate(t.dueAt!, locale), [t.id]),
                    ]),
                  ),
                ),
              ],
              if (groups.isNotEmpty || overrides.isNotEmpty) ...[
                HallySectionHeader(title: l10n.handoverDuties, count: groups.length + overrides.length),
                Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: HallySpace.md, vertical: HallySpace.xs),
                    child: Column(children: [
                      for (final g in groups.values)
                        row('${duty(g.first.dutyKind)} · ${weekdays(g)}${time(g.first.time)}', l10n.handoverWeekly, [for (final r in g) r.id]),
                      for (final o in overrides) row('${duty(o.dutyKind)}${time(o.time)}', formatShortDate(o.date!, locale), [o.id]),
                    ]),
                  ),
                ),
                if (emptyDuties > 0) ...[
                  const SizedBox(height: HallySpace.sm),
                  _Notice(icon: HallyIcons.warning, color: HallyColors.peach, text: l10n.handoverEmptyWarning(emptyDuties), brightness: b),
                ],
              ],
            ],
          );
        },
      ),
    );
  }
}

/// On the caregiver page while a departure is planned: the last day, change it or call it off.
class DeparturePlannedCard extends ConsumerWidget {
  const DeparturePlannedCard({super.key, required this.familyId, required this.member});

  final String familyId;
  final FamilyMember member;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    return Container(
      key: const Key('departure.planned'),
      padding: const EdgeInsets.all(HallySpace.md),
      decoration: BoxDecoration(color: HallyColors.softOf(HallyColors.peach, b), borderRadius: BorderRadius.circular(HallyRadius.lg)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.departurePlanned(formatShortDate(member.lastDay!, _locale(context))),
              style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600, color: HallyColors.readableOn(HallyColors.peach, b))),
          const SizedBox(height: HallySpace.sm),
          Wrap(spacing: HallySpace.sm, children: [
            OutlinedButton(
              key: const Key('departure.change'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
              onPressed: () => showDepartureSheet(context, ref, familyId: familyId, member: member),
              child: Text(l10n.departureChange),
            ),
            TextButton(
              key: const Key('departure.cancel'),
              onPressed: () async {
                try {
                  await ref.read(departureRepositoryProvider).cancel(familyId, member.userId);
                  ref.invalidate(familyProvider(familyId));
                  if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.departureCancelled)));
                } catch (e) {
                  if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
                }
              },
              child: Text(l10n.departureCancel),
            ),
          ]),
        ],
      ),
    );
  }
}

/// Caregiver's Today on their last day: thanks, and the two things asked of them.
class FarewellCard extends ConsumerWidget {
  const FarewellCard({super.key, required this.familyId});

  final String familyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(meProvider).value;
    final family = ref.watch(familyProvider(familyId)).value;
    final member = family?.members.where((m) => m.userId == me?.id).firstOrNull;
    final lastDay = member?.lastDay;
    if (me == null || member == null || lastDay == null || lastDay != _dateOnly(DateTime.now())) return const SizedBox.shrink();
    if (!member.askHandoff && !member.askNote) return const SizedBox.shrink();

    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final children = watchPeople(ref, familyId);
    final first = me.displayName.split(' ').first;
    final handoffDone = children.isNotEmpty &&
        children.every((c) => ref.watch(handoffDraftProvider((familyId, c.id))).value?.sent != null);
    final notesDone = children.isNotEmpty &&
        children.every((c) => ref.watch(caregiverNotesProvider((familyId, c.id))).value?.any((n) => n.mine) ?? false);
    final nextChild = children.isEmpty ? null : children.first;

    Widget item(Key key, String title, String sub, bool done, VoidCallback? onTap) => InkWell(
          key: key,
          onTap: onTap,
          borderRadius: BorderRadius.circular(HallyRadius.md),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: HallySpace.sm),
            child: Row(children: [
              Icon(done ? HallyIcons.checkCircle : HallyIcons.circle,
                  color: done ? HallyColors.readableOn(HallyColors.sage, b) : HallyColors.readableOn(HallyColors.sage, b).withValues(alpha: 0.7)),
              const SizedBox(width: HallySpace.sm + 2),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                  Text(sub, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                ]),
              ),
              if (!done) const Icon(HallyIcons.caretRight),
            ]),
          ),
        );

    return Container(
      key: const Key('farewell.card'),
      margin: const EdgeInsets.only(top: HallySpace.sm, bottom: HallySpace.sm),
      padding: const EdgeInsets.all(HallySpace.md),
      decoration: BoxDecoration(
        color: HallyColors.softOf(HallyColors.cherry, b),
        borderRadius: BorderRadius.circular(HallyRadius.lg),
        border: Border.all(color: HallyColors.accent(HallyColors.cherry, b).withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.farewellTitle(first), style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(l10n.farewellBody, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          if (member.askHandoff)
            item(const Key('farewell.handoff'), l10n.handoffTitle, handoffDone ? l10n.farewellDone : l10n.farewellHandoffBody, handoffDone,
                nextChild == null ? null : () => context.push('/handoff/${nextChild.id}')),
          if (member.askNote)
            item(const Key('farewell.note'), l10n.notesTitle, notesDone ? l10n.farewellDone : l10n.farewellOptional, notesDone,
                nextChild == null ? null : () => context.push('/child/${nextChild.id}/notes')),
        ],
      ),
    );
  }
}

/// "Bilmeniz gerekenler" for one child: everyone's notes, and the signed-in person's own note to write or change.
class CaregiverNotesScreen extends ConsumerStatefulWidget {
  const CaregiverNotesScreen({super.key, required this.childId});

  final String childId;

  @override
  ConsumerState<CaregiverNotesScreen> createState() => _CaregiverNotesScreenState();
}

class _CaregiverNotesScreenState extends ConsumerState<CaregiverNotesScreen> {
  final _routines = TextEditingController();
  final _watch = TextEditingController();
  final _tips = TextEditingController();
  late String _childId = widget.childId;
  String? _loadedFor;
  bool _busy = false;

  @override
  void dispose() {
    _routines.dispose();
    _watch.dispose();
    _tips.dispose();
    super.dispose();
  }

  Future<void> _save(String familyId) async {
    final l10n = AppLocalizations.of(context);
    if ([_routines, _watch, _tips].every((c) => c.text.trim().isEmpty)) return;
    setState(() => _busy = true);
    try {
      await ref.read(departureRepositoryProvider).saveMine(familyId, _childId, routines: _routines.text, watch: _watch.text, tips: _tips.text);
      ref.invalidate(caregiverNotesProvider((familyId, _childId)));
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.notesSaved)));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());
    final children = watchPeople(ref, familyId);
    final child = children.where((c) => c.id == _childId).firstOrNull;
    final key = (familyId, _childId);
    final notes = ref.watch(caregiverNotesProvider(key));
    final isParent = !ref.watch(isCaregiverProvider);
    final locale = _locale(context);

    // Start the form from the person's own note for this child.
    if (_loadedFor != _childId && notes.value != null) {
      _loadedFor = _childId;
      final mine = notes.value!.where((n) => n.mine).firstOrNull;
      _routines.text = mine?.routines ?? '';
      _watch.text = mine?.watch ?? '';
      _tips.text = mine?.tips ?? '';
    }

    Widget field(Key key, TextEditingController c, String label, {String? help}) => Padding(
          padding: const EdgeInsets.only(bottom: HallySpace.sm),
          child: TextField(
            key: key,
            controller: c,
            minLines: 2,
            maxLines: 5,
            maxLength: 500,
            decoration: InputDecoration(labelText: label, helperText: help, alignLabelWithHint: true),
          ),
        );

    return Scaffold(
      appBar: AppBar(title: Text(child == null ? l10n.notesTitle : l10n.notesFor(child.firstName))),
      body: notes.when(
        loading: () => const HallyLoading(),
        error: (e, _) => HallyErrorState(error: e, onRetry: () => ref.invalidate(caregiverNotesProvider(key))),
        data: (list) {
          final others = list.where((n) => !n.mine).toList();
          return HallyPage(
            bottom: isParent
                ? null
                : FilledButton(key: const Key('notes.save'), onPressed: _busy ? null : () => _save(familyId), child: Text(l10n.notesSave)),
            children: [
              if (children.length > 1)
                Wrap(spacing: HallySpace.sm, children: [
                  for (final c in children)
                    ChoiceChip(label: Text(c.firstName), selected: c.id == _childId, onSelected: (_) => setState(() => _childId = c.id)),
                ]),
              if (!isParent) ...[
                const SizedBox(height: HallySpace.md),
                field(const Key('notes.routines'), _routines, l10n.notesRoutines),
                field(const Key('notes.watch'), _watch, l10n.notesWatch, help: l10n.notesWatchHelp),
                field(const Key('notes.tips'), _tips, l10n.notesTips),
              ],
              if (others.isNotEmpty || isParent) HallySectionHeader(title: l10n.notesTitle, count: isParent ? list.length : others.length),
              if (isParent && list.isEmpty) Text(l10n.notesEmpty, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              for (final n in isParent ? list : others)
                _NoteCard(
                  note: n,
                  locale: locale,
                  onDelete: isParent
                      ? () async {
                          await ref.read(departureRepositoryProvider).deleteNote(familyId, _childId, n.id);
                          ref.invalidate(caregiverNotesProvider(key));
                        }
                      : null,
                ),
            ],
          );
        },
      ),
    );
  }
}

class _NoteCard extends StatelessWidget {
  const _NoteCard({required this.note, required this.locale, this.onDelete});

  final CaregiverNote note;
  final String locale;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    Widget part(String label, String? text) => text == null
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(top: HallySpace.sm),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant, fontWeight: FontWeight.w700)),
              Text(text, style: theme.textTheme.bodyMedium),
            ]),
          );
    return Card(
      margin: const EdgeInsets.only(bottom: HallySpace.sm),
      child: Padding(
        padding: const EdgeInsets.all(HallySpace.md),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Text(l10n.notesBy(note.byName ?? l10n.kinshipOther, formatShortDate(note.updatedAt, locale)),
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            ),
            if (onDelete != null)
              IconButton(tooltip: l10n.notesDelete, onPressed: onDelete, icon: const Icon(HallyIcons.trash, size: 20)),
          ]),
          part(l10n.notesRoutines, note.routines),
          part(l10n.notesWatch, note.watch),
          part(l10n.notesTips, note.tips),
        ]),
      ),
    );
  }
}

/// On a child's page: a short entry to "Bilmeniz gerekenler" when there are notes, or for a caregiver to write one.
class ChildNotesTile extends ConsumerWidget {
  const ChildNotesTile({super.key, required this.familyId, required this.childId});

  final String familyId;
  final String childId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notes = ref.watch(caregiverNotesProvider((familyId, childId))).value ?? const [];
    // Notes for the next caregiver are written by a hired caregiver, not by a relative ("Aile üyesi").
    final caregiver = ref.watch(isCaregiverProvider) && !ref.watch(isRelativeProvider);
    if (notes.isEmpty && !caregiver) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final b = Theme.of(context).brightness;
    return Padding(
      padding: const EdgeInsets.only(top: HallySpace.sm),
      child: Card(
        margin: EdgeInsets.zero,
        child: ListTile(
          key: const Key('kids.notes'),
          leading: const HallyIconBadge(icon: HallyIcons.bookOpen, color: HallyColors.lavender, size: 38),
          title: Text(l10n.notesTitle),
          subtitle: Text(notes.isEmpty ? l10n.notesWrite : l10n.notesCount(notes.length)),
          trailing: const Icon(HallyIcons.caretRight),
          tileColor: notes.isEmpty ? null : HallyColors.softOf(HallyColors.lavender, b).withValues(alpha: 0.4),
          onTap: () => context.push('/child/$childId/notes'),
        ),
      ),
    );
  }
}

/// "Eski bakıcılar" on the family page, with "Tekrar davet et".
class FormerCaregiversSection extends ConsumerWidget {
  const FormerCaregiversSection({super.key, required this.familyId});

  final String familyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(isCaregiverProvider)) return const SizedBox.shrink();
    final list = ref.watch(formerCaregiversProvider(familyId)).value ?? const [];
    if (list.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final locale = _locale(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HallySectionHeader(title: l10n.formerTitle, count: list.length),
        for (final f in list)
          Card(
            key: Key('former.${f.userId}'),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: HallySpace.md - 2, vertical: HallySpace.sm + 2),
              child: Row(children: [
                Opacity(opacity: 0.8, child: HallyAvatar(name: f.displayName, size: 40)),
                const SizedBox(width: HallySpace.md),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(f.displayName, style: theme.textTheme.titleMedium),
                    Text(l10n.formerRange(formatShortDate(f.joinedAt, locale), formatShortDate(f.leftAt, locale)), style: theme.textTheme.bodySmall),
                  ]),
                ),
                OutlinedButton(
                  key: Key('former.reinvite.${f.userId}'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 40)),
                  onPressed: () => context.push('/family/$familyId/invite?role=caregiver'
                      '&children=${f.childIds.join(',')}&health=${f.canSeeHealth ? 1 : 0}'),
                  child: Text(l10n.formerReinvite),
                ),
                PopupMenuButton<String>(
                  onSelected: (_) async {
                    await ref.read(departureRepositoryProvider).forget(familyId, f.id);
                    ref.invalidate(formerCaregiversProvider(familyId));
                  },
                  itemBuilder: (_) => [PopupMenuItem(value: 'forget', child: Text(l10n.formerForget))],
                ),
              ]),
            ),
          ),
      ],
    );
  }
}
