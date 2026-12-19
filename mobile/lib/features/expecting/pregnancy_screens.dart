import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart';
import '../../core/api/api_error_text.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/design/icons.dart';
import '../../core/design/glow.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../elder/elder.dart';
import '../elder/elder_screens.dart' show CareProfilePill;
import '../family/family_repository.dart';
import '../home/today_screen.dart' show TaskTile, TodayEventTile;
import '../messages/chats_screen.dart' show ChatsButton;
import '../notifications/notifications_screen.dart' show NotificationBell;
import '../planning/planning_repository.dart';
import '../profile/profile_screen.dart' show ProfileButton;
import 'pregnancy.dart';
import 'pregnancy_checkups.dart' show NextCheckupCard;
import 'pregnancy_help.dart' show PregnancyFeelingCard, PregnancyHelpPreview;
import 'pregnancy_prep.dart' show PregnancyPrepMineLine, PregnancyPrepMineSection;
import 'pregnancy_week_content.dart';

/// The snackbar text for a failed pregnancy call.
String pregnancyErrorText(AppLocalizations l10n, Object error) => switch (error is ApiException ? error.code : null) {
      'pregnancy.due_date_invalid' || 'pregnancy.born_on_invalid' || 'checkup.time_invalid' => l10n.pregnancyDateInvalid,
      'checkup.ride_taken' => l10n.checkupsRideTaken,
      'help.taken' => l10n.helpPregTakenError,
      'pregnancy.consent_required' => l10n.pregnancyConsentRequired,
      'health.consent_required' => l10n.pregnancyBornHealthConsentRequired,
      'pregnancy.exists' => l10n.pregnancyExists,
      'pregnancy.name_invalid' => l10n.pregnancyNameInvalid,
      'pregnancy.names_full' => l10n.pregnancyNamesFull,
      'pregnancy.ideas_need_likes' => l10n.namesIdeasNeedLikes,
      'pregnancy.ideas_limit' => l10n.namesIdeasLimit,
      _ => apiErrorText(l10n, error),
    };

String _greeting(AppLocalizations l10n, String name) {
  final h = DateTime.now().hour;
  return h < 12
      ? l10n.todayGreetingMorning(name)
      : h < 18
          ? l10n.todayGreetingAfternoon(name)
          : l10n.todayGreetingEvening(name);
}

String _longDate(BuildContext context, DateTime d) => DateFormat.yMMMMd(Localizations.localeOf(context).toLanguageTag()).format(d);

// ---------------------------------------------------------------------------------------------------------------
// Add / edit
// ---------------------------------------------------------------------------------------------------------------

/// "Bebeğimiz yolda": adds the signed-in parent's own pregnancy (or edits it). Returns the saved pregnancy.
Future<Pregnancy?> showPregnancySheet(BuildContext context, WidgetRef ref, {required String familyId, Pregnancy? pregnancy}) =>
    showModalBottomSheet<Pregnancy>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _PregnancySheet(familyId: familyId, pregnancy: pregnancy),
    );

/// What [PregnancyFields] collects.
class PregnancyDraft {
  PregnancyDraft(
      {String? nickname,
      this.dueDate,
      this.fromLastPeriod = false,
      this.lastPeriod,
      this.fromWeek = false,
      this.week,
      this.weekDay = 0,
      this.consent = false,
      this.babyCount = 1,
      List<String?> nicknames = const []})
      : names = [
          for (var i = 0; i < maxPregnancyBabies; i++)
            TextEditingController(text: (i < nicknames.length ? nicknames[i] : (i == 0 ? nickname : null)) ?? ''),
        ];

  /// One per possible baby; only the first [babyCount] are used.
  final List<TextEditingController> names;

  /// The first (or only) baby's nickname.
  TextEditingController get nickname => names[0];

  /// 1, or 2 for twins, 3 for triplets…
  int babyCount;
  DateTime? dueDate;
  bool fromLastPeriod;
  DateTime? lastPeriod;

  /// "Kaçıncı haftadayım": someone who starts Hally mid-pregnancy may only know the week the doctor told them.
  bool fromWeek;
  int? week;
  int weekDay;
  bool consent;

  /// The due date to send: the doctor's date, 280 days after the last period, or counted back from the week.
  DateTime? get due => fromWeek
      ? (week == null ? null : dueDateFromWeek(week!, weekDay, DateTime.now()))
      : fromLastPeriod
          ? (lastPeriod == null ? null : dueDateFromLastPeriod(lastPeriod!))
          : dueDate;

  /// The nicknames to send, one per baby (null for none).
  List<String?> get nicknames => [
        for (var i = 0; i < babyCount; i++) names[i].text.trim().isEmpty ? null : names[i].text.trim(),
      ];

  void dispose() {
    for (final c in names) {
      c.dispose();
    }
  }
}

class _PregnancySheet extends ConsumerStatefulWidget {
  const _PregnancySheet({required this.familyId, this.pregnancy});

  final String familyId;
  final Pregnancy? pregnancy;

  @override
  ConsumerState<_PregnancySheet> createState() => _PregnancySheetState();
}

class _PregnancySheetState extends ConsumerState<_PregnancySheet> {
  late final _draft = PregnancyDraft(
      nickname: widget.pregnancy?.nickname,
      nicknames: widget.pregnancy?.nicknames ?? const [],
      babyCount: widget.pregnancy?.babyCount ?? 1,
      dueDate: widget.pregnancy?.dueDate);
  bool _busy = false;

  @override
  void dispose() {
    _draft.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    final due = _draft.due;
    if (due == null) return;
    final editing = widget.pregnancy;
    if (editing == null && !_draft.consent) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.pregnancyConsentRequired)));
      return;
    }
    setState(() => _busy = true);
    try {
      final repo = ref.read(pregnancyRepositoryProvider);
      final names = _draft.nicknames;
      final saved = editing == null
          ? await repo.create(widget.familyId, nickname: names.first, dueDate: due, consent: true, babyCount: _draft.babyCount, nicknames: names)
          : await repo.update(widget.familyId, editing.id, nickname: names.first, dueDate: due, babyCount: _draft.babyCount, nicknames: names);
      ref.invalidate(pregnanciesProvider(widget.familyId));
      if (editing == null) ref.read(careProfileProvider.notifier).select(saved.id);
      if (mounted) Navigator.of(context).pop(saved);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(pregnancyErrorText(l10n, e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final editing = widget.pregnancy != null;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(HallySpace.md + 4, 0, HallySpace.md + 4, HallySpace.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(editing ? l10n.pregnancyFormEditTitle : l10n.pregnancyFormTitle,
                  style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: HallySpace.md),
              PregnancyFields(draft: _draft, askConsent: !editing, onChanged: () => setState(() {})),
              const SizedBox(height: HallySpace.md),
              FilledButton(
                key: const Key('pregnancy.save'),
                onPressed: _busy || _draft.due == null || (!editing && !_draft.consent) ? null : _save,
                child: Text(l10n.pregnancySave),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The pregnancy form, shared by the sheet and the setup wizard: whose record it is, a nickname, the date (the
/// doctor's due date or the last period) and, when adding, the KVKK consent.
class PregnancyFields extends StatelessWidget {
  const PregnancyFields({super.key, required this.draft, required this.onChanged, this.askConsent = true});

  final PregnancyDraft draft;
  final VoidCallback onChanged;
  final bool askConsent;

  Future<void> _pick(BuildContext context) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final last = draft.fromLastPeriod;
    final initial = last ? (draft.lastPeriod ?? today.subtract(const Duration(days: 70))) : (draft.dueDate ?? today.add(const Duration(days: 180)));
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      // The server accepts due dates from six weeks ago to 287 days ahead.
      firstDate: last ? today.subtract(const Duration(days: 320)) : today.subtract(const Duration(days: 42)),
      lastDate: last ? today : today.add(const Duration(days: 287)),
    );
    if (picked == null) return;
    if (last) {
      draft.lastPeriod = picked;
    } else {
      draft.dueDate = picked;
    }
    onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final label = theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant, fontWeight: FontWeight.w700);
    final chosen = draft.fromLastPeriod ? draft.lastPeriod : draft.dueDate;
    final due = draft.due;
    final now = DateTime.now();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          key: const Key('pregnancy.ownNote'),
          padding: const EdgeInsets.all(HallySpace.sm + 4),
          decoration: BoxDecoration(color: HallyColors.softOf(HallyModule.health, b), borderRadius: BorderRadius.circular(HallyRadius.md)),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(HallyIcons.lockKey, size: 20, color: HallyColors.readableOn(HallyModule.health, b)),
            const SizedBox(width: HallySpace.sm),
            Expanded(child: Text(l10n.pregnancyOwnNote, style: theme.textTheme.bodyMedium)),
          ]),
        ),
        const SizedBox(height: HallySpace.md),
        Text(l10n.pregnancyBabyCountLabel, style: label),
        const SizedBox(height: 6),
        SegmentedButton<int>(
          key: const Key('pregnancy.babyCount'),
          showSelectedIcon: false,
          segments: [
            const ButtonSegment(value: 1, label: Text('1')),
            ButtonSegment(value: 2, label: HallySegmentLabel(l10n.pregnancyBabyCountTwins)),
            ButtonSegment(value: 3, label: HallySegmentLabel(l10n.pregnancyBabyCountTriplets)),
            const ButtonSegment(value: 4, label: Text('4+')),
          ],
          selected: {draft.babyCount.clamp(1, 4)},
          onSelectionChanged: (s) {
            draft.babyCount = s.first;
            onChanged();
          },
        ),
        if (draft.babyCount >= 4)
          Row(children: [
            Expanded(child: Text(l10n.pregnancyBabyCountMoreValue(draft.babyCount), style: theme.textTheme.titleSmall)),
            IconButton(
              key: const Key('pregnancy.babyCount.minus'),
              tooltip: '−',
              onPressed: draft.babyCount > 4
                  ? () {
                      draft.babyCount--;
                      onChanged();
                    }
                  : null,
              icon: const Icon(HallyIcons.minus),
            ),
            IconButton(
              key: const Key('pregnancy.babyCount.plus'),
              tooltip: '+',
              onPressed: draft.babyCount < maxPregnancyBabies
                  ? () {
                      draft.babyCount++;
                      onChanged();
                    }
                  : null,
              icon: const Icon(HallyIcons.plus),
            ),
          ]),
        const SizedBox(height: HallySpace.sm + 4),
        Text(draft.babyCount > 1 ? l10n.pregnancyNicknamesLabel : l10n.pregnancyNicknameLabel, style: label),
        const SizedBox(height: 6),
        for (var i = 0; i < draft.babyCount; i++)
          Padding(
            padding: EdgeInsets.only(bottom: i < draft.babyCount - 1 ? HallySpace.sm : 0),
            child: TextField(
              key: Key(i == 0 ? 'pregnancy.nickname' : 'pregnancy.nickname.$i'),
              controller: draft.names[i],
              maxLength: 30,
              textCapitalization: TextCapitalization.words,
              onChanged: (_) => onChanged(),
              decoration: InputDecoration(
                labelText: draft.babyCount > 1 ? l10n.pregnancyBabyNumber(i + 1) : null,
                hintText: l10n.pregnancyNicknameHint,
                counterText: '',
              ),
            ),
          ),
        const SizedBox(height: HallySpace.sm),
        Text(l10n.pregnancyDateLabel, style: label),
        const SizedBox(height: 6),
        // Three ways to say where the pregnancy is; chips wrap where three segments would not fit.
        Wrap(
          key: const Key('pregnancy.dateMode'),
          spacing: HallySpace.sm,
          runSpacing: HallySpace.xs,
          children: [
            for (final (key, label, selected, pick) in [
              ('due', l10n.pregnancyDateDue, !draft.fromLastPeriod && !draft.fromWeek, (false, false)),
              ('lmp', l10n.pregnancyDateLmp, draft.fromLastPeriod && !draft.fromWeek, (true, false)),
              ('week', l10n.pregnancyDateWeek, draft.fromWeek, (false, true)),
            ])
              ChoiceChip(
                key: Key('pregnancy.dateMode.$key'),
                label: Text(label),
                selected: selected,
                showCheckmark: false,
                onSelected: (_) {
                  // Switching to the week keeps the date already given: 27 March 2027 becomes 25 weeks 2 days.
                  final known = draft.due;
                  if (pick.$2 && draft.week == null && known != null) {
                    final days = pregnancyTermDays -
                        DateTime.utc(known.year, known.month, known.day).difference(DateTime.utc(now.year, now.month, now.day)).inDays;
                    if (days >= 7 && days < (maxPregnancyWeekStart + 1) * 7) {
                      draft.week = days ~/ 7;
                      draft.weekDay = days % 7;
                    }
                  }
                  draft.fromLastPeriod = pick.$1;
                  draft.fromWeek = pick.$2;
                  onChanged();
                },
              ),
          ],
        ),
        const SizedBox(height: HallySpace.sm),
        if (draft.fromWeek)
          _WeekFields(draft: draft, onChanged: onChanged)
        else
          Card(
            margin: EdgeInsets.zero,
            child: ListTile(
              key: const Key('pregnancy.date'),
              leading: const Icon(HallyIcons.calendarBlank),
              title: Text(draft.fromLastPeriod ? l10n.pregnancyLmpHint : l10n.pregnancyDueHint, style: theme.textTheme.bodySmall),
              subtitle: Text(chosen == null ? l10n.pregnancyDatePick : _longDate(context, chosen),
                  style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
              trailing: const Icon(HallyIcons.caretRight),
              onTap: () => _pick(context),
            ),
          ),
        if (due != null) ...[
          const SizedBox(height: 6),
          Text(l10n.pregnancyComputed(_longDate(context, due), pregnancyWeekOn(due, now)),
              key: const Key('pregnancy.computed'), style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ],
        if (draft.babyCount > 1) ...[
          const SizedBox(height: 6),
          Text(l10n.pregnancyMultipleNote,
              key: const Key('pregnancy.multipleNote'), style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ],
        if (askConsent) ...[
          const SizedBox(height: HallySpace.md),
          Card(
            margin: EdgeInsets.zero,
            child: CheckboxListTile(
              key: const Key('pregnancy.consent'),
              value: draft.consent,
              controlAffinity: ListTileControlAffinity.leading,
              onChanged: (v) {
                draft.consent = v ?? false;
                onChanged();
              },
              title: Text(l10n.pregnancyConsent, style: theme.textTheme.bodyMedium),
              subtitle: Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  key: const Key('pregnancy.consentLink'),
                  style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(44, 36)),
                  onPressed: () => context.push('/privacy'),
                  child: Text(l10n.pregnancyConsentLink),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// "Kaçıncı haftadayım": the week (and days past it) the doctor told; the due date is counted back from it.
class _WeekFields extends StatelessWidget {
  const _WeekFields({required this.draft, required this.onChanged});

  final PregnancyDraft draft;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, HallySpace.md),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(l10n.pregnancyWeekHint, style: theme.textTheme.bodySmall),
          const SizedBox(height: HallySpace.sm),
          Row(children: [
            Expanded(
              flex: 3,
              child: DropdownButtonFormField<int>(
                key: const Key('pregnancy.week'),
                initialValue: draft.week,
                isExpanded: true,
                hint: Text(l10n.pregnancyDatePick),
                items: [
                  for (var w = 1; w <= maxPregnancyWeekStart; w++) DropdownMenuItem(value: w, child: Text(l10n.pregnancyWeek(w))),
                ],
                onChanged: (w) {
                  draft.week = w;
                  onChanged();
                },
              ),
            ),
            const SizedBox(width: HallySpace.sm),
            Expanded(
              flex: 2,
              child: DropdownButtonFormField<int>(
                key: const Key('pregnancy.weekDay'),
                initialValue: draft.weekDay,
                isExpanded: true,
                items: [
                  for (var d = 0; d <= 6; d++) DropdownMenuItem(value: d, child: Text(l10n.pregnancyWeekDays(d))),
                ],
                onChanged: (d) {
                  draft.weekDay = d ?? 0;
                  onChanged();
                },
              ),
            ),
          ]),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------------------------------------------------------
// Today
// ---------------------------------------------------------------------------------------------------------------

/// Twins and more: each baby's own colour (from the avatar palette), used on Today, the kick log and the birth form.
Color pregnancyBabyColor(int index, Brightness b) => HallyColors.accent(
    const [HallyColors.cherry, HallyColors.lavender, HallyColors.sage, HallyColors.peach, HallyColors.mist, HallyColors.childTeal][index % 6], b);

/// The hero's top line: "Fıstık · Bebeğimiz yolda", or for twins "Fıstık ve Badem · İkizlerimiz yolda".
String pregnancyHeroLabel(AppLocalizations l10n, Pregnancy p) {
  if (!p.multiple) return l10n.pregnancyHeroLabel(pregnancyName(l10n, p));
  final group = pregnancyGroupName(l10n, p.babyCount);
  final name = pregnancyName(l10n, p);
  return name == group ? l10n.pregnancyHeroGroup(group) : l10n.pregnancyHeroLabelMany(name, group);
}

/// One baby of twins: a white pill with the baby's colour dot and nickname.
class PregnancyBabyPill extends StatelessWidget {
  const PregnancyBabyPill({super.key, required this.index, required this.name});

  final int index;
  final String name;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      key: Key('pregnancy.baby.$index'),
      constraints: const BoxConstraints(minHeight: 36),
      padding: const EdgeInsets.symmetric(horizontal: HallySpace.sm + 2, vertical: 6),
      decoration: BoxDecoration(color: theme.colorScheme.surface, borderRadius: BorderRadius.circular(HallyRadius.pill)),
      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        Container(width: 10, height: 10, decoration: BoxDecoration(color: pregnancyBabyColor(index, theme.brightness), shape: BoxShape.circle)),
        const SizedBox(width: 6),
        Flexible(
          child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
        ),
      ]),
    );
  }
}

/// The pregnancy card: week, countdown and the three trimesters.
class PregnancyHero extends StatelessWidget {
  const PregnancyHero({super.key, required this.pregnancy, this.footer});

  final Pregnancy pregnancy;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final p = pregnancy;
    final week = p.week ?? 0;
    final strong = HallyColors.accent(HallyColors.cherryStrong, b);
    final progress = ((pregnancyTermDays - p.daysLeft) / pregnancyTermDays).clamp(0.0, 1.0);
    return Container(
      key: const Key('pregnancy.hero'),
      padding: const EdgeInsets.fromLTRB(HallySpace.md + 2, HallySpace.md, HallySpace.md + 2, HallySpace.md),
      decoration: BoxDecoration(color: HallyColors.softOf(HallyModule.health, b), borderRadius: BorderRadius.circular(HallyRadius.lg)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(pregnancyHeroLabel(l10n, p), style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(l10n.pregnancyWeek(week),
                      style: theme.textTheme.displaySmall?.copyWith(fontWeight: FontWeight.w800, color: strong, height: 1.1)),
                  if (p.dueDate != null)
                    Text(l10n.pregnancyDue(_longDate(context, p.dueDate!)),
                        style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                ]),
              ),
              Container(
                key: const Key('pregnancy.countdown'),
                padding: const EdgeInsets.symmetric(horizontal: HallySpace.sm + 4, vertical: HallySpace.sm),
                decoration: BoxDecoration(color: theme.colorScheme.surface, borderRadius: BorderRadius.circular(HallyRadius.md)),
                child: Column(children: [
                  Text('${p.daysLeft < 0 ? 0 : p.daysLeft}', style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800, height: 1)),
                  Text(l10n.pregnancyDaysLeftUnit, style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                ]),
              ),
            ],
          ),
          const SizedBox(height: HallySpace.sm + 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 10,
              color: HallyColors.accent(HallyColors.cherry, b),
              backgroundColor: theme.colorScheme.surface.withValues(alpha: 0.7),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              for (var t = 1; t <= 3; t++)
                Expanded(
                  child: Text(t == p.trimester ? l10n.pregnancyTrimesterNow(t) : l10n.pregnancyTrimester(t),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: t == 1
                          ? TextAlign.start
                          : t == 2
                              ? TextAlign.center
                              : TextAlign.end,
                      style: theme.textTheme.labelSmall
                          ?.copyWith(color: theme.colorScheme.onSurfaceVariant, fontWeight: t == p.trimester ? FontWeight.w700 : FontWeight.w500)),
                ),
            ],
          ),
          if (p.multiple) ...[
            const SizedBox(height: HallySpace.sm + 2),
            Row(key: const Key('pregnancy.babies'), children: [
              for (var i = 0; i < p.babyCount; i++) ...[
                if (i > 0) const SizedBox(width: HallySpace.sm),
                Expanded(child: PregnancyBabyPill(index: i, name: pregnancyBabyName(l10n, p, i))),
              ],
            ]),
          ],
          if (p.daysLeft <= 0) ...[
            const SizedBox(height: HallySpace.sm),
            Text(p.daysLeft == 0 ? l10n.pregnancyDueToday : l10n.pregnancyOverdue(-p.daysLeft), style: theme.textTheme.bodyMedium),
          ],
          if (footer != null) ...[const SizedBox(height: HallySpace.sm), footer!],
        ],
      ),
    );
  }
}

/// Today when "Bebeğimiz" is the chosen profile: the week card, shortcuts and what concerns the whole family today.
class PregnancyTodayScreen extends ConsumerWidget {
  const PregnancyTodayScreen({super.key, required this.familyId, required this.pregnancy});

  final String familyId;
  final Pregnancy pregnancy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final ink = theme.colorScheme.onSurface;
    final me = ref.watch(meProvider).value;
    final today = ref.watch(todayProvider(familyId)).value;
    final tasks = today == null ? const <TaskItem>[] : filterForProfile(ref, familyId, [...today.overdue, ...today.dueToday], (t) => t.childIds);
    final events = today == null ? const <EventItem>[] : filterForProfile(ref, familyId, today.events, (e) => e.childIds);
    final date = DateFormat.MMMMEEEEd(Localizations.localeOf(context).toLanguageTag()).format(DateTime.now());
    final p = pregnancy;

    return Scaffold(
      // "Sıcak ışık": Bebeğimiz's day is a Today too, so it gets Today's light at the top.
      body: Stack(children: [
        const Positioned(top: 0, left: 0, right: 0, child: HallyTopGlow()),
        RefreshIndicator(
          onRefresh: () {
            ref.invalidate(pregnanciesProvider(familyId));
            return ref.refresh(todayProvider(familyId).future);
          },
          child: ListView(
            key: const Key('pregnancyToday'),
            padding: const EdgeInsets.fromLTRB(HallySpace.md + 4, 0, HallySpace.md, 120),
            children: [
              SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.only(top: HallySpace.sm),
                  child: Row(children: [
                    Expanded(child: Align(alignment: Alignment.centerLeft, child: CareProfilePill(familyId: familyId))),
                    ChatsButton(color: ink),
                    NotificationBell(color: ink),
                    PregnancyMenuButton(familyId: familyId, pregnancy: p),
                    const ProfileButton(),
                  ]),
                ),
              ),
              const SizedBox(height: HallySpace.md),
              Text(date, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              Text(_greeting(l10n, me?.displayName ?? ''), style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700, height: 1.1)),
              const SizedBox(height: HallySpace.md),
              PregnancyHero(
                pregnancy: p,
                footer: InkWell(
                  key: const Key('pregnancyToday.weeks'),
                  onTap: () => context.push('/pregnancy/${p.id}/weeks'),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Text(l10n.pregnancySeeWeeks,
                        style: theme.textTheme.labelLarge?.copyWith(color: HallyColors.accent(HallyColors.cherryStrong, theme.brightness))),
                  ),
                ),
              ),
              PregnancyFeelingCard(familyId: familyId, pregnancy: p),
              NextCheckupCard(familyId: familyId, pregnancy: p),
              PregnancyPrepMineSection(familyId: familyId, pregnancyId: p.id),
              const SizedBox(height: HallySpace.md),
              _Shortcuts(items: [
                _Shortcut('weeks', HallyIcons.babyCarriage, HallyModule.health, l10n.pregnancyShortcutWeeks, '/pregnancy/${p.id}/weeks'),
                _Shortcut('kicks', HallyIcons.heartbeat, HallyModule.health, l10n.pregnancyKicksTitle, '/pregnancy/${p.id}/kicks'),
                _Shortcut('memories', HallyIcons.bookOpen, HallyModule.kids, l10n.pregnancyMemoriesTitle, '/pregnancy/${p.id}/memories'),
                _Shortcut('prep', HallyIcons.listChecks, HallyModule.tasks, l10n.pregnancyShortcutPrep, '/pregnancy/${p.id}/prep'),
                _Shortcut('names', HallyIcons.sparkle, HallyModule.kids, l10n.namesTitle, '/pregnancy/${p.id}/names'),
                _Shortcut('help', HallyIcons.handHeart, HallyModule.kids, l10n.helpPregShortcut, '/pregnancy/${p.id}/help'),
                _Shortcut('calendar', HallyIcons.calendarCheck, HallyModule.calendar, l10n.pregnancyShortcutCalendar, '/pregnancy/${p.id}/checkups'),
                if (p.mine) _Shortcut('sharing', HallyIcons.eye, HallyModule.messages, l10n.pregnancySharingTitle, '/pregnancy/${p.id}/sharing'),
              ]),
              HallySectionHeader(title: l10n.pregnancyTodaySection, color: HallyModule.tasks, count: tasks.length + events.length),
              if (tasks.isEmpty && events.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: HallySpace.sm),
                  child: Text(l10n.pregnancyTodayEmpty, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                ),
              for (final t in tasks) TaskTile(task: t, familyId: familyId, color: HallyColors.mint),
              for (final (n, e) in events.indexed) TodayEventTile(event: e, familyId: familyId, last: n == events.length - 1),
              const SizedBox(height: HallySpace.md),
              Text(l10n.pregnancyNoMedical,
                  key: const Key('pregnancy.noMedical'), style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            ],
          ),
        ),
      ]),
    );
  }
}

class _Shortcut {
  const _Shortcut(this.key, this.icon, this.color, this.label, this.route);

  final String key;
  final IconData icon;
  final Color color;
  final String label;
  final String route;
}

class _Shortcuts extends StatelessWidget {
  const _Shortcuts({required this.items});

  final List<_Shortcut> items;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final b = theme.brightness;
    Widget tile(_Shortcut s) => HallyPressable(
          key: Key('pregnancyToday.shortcut.${s.key}'),
          onTap: () => context.push(s.route),
          child: Container(
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.symmetric(horizontal: HallySpace.sm + 4, vertical: HallySpace.sm),
            decoration: BoxDecoration(color: HallyColors.softOf(s.color, b), borderRadius: BorderRadius.circular(HallyRadius.md)),
            child: Row(children: [
              Icon(s.icon, size: 22, color: HallyColors.readableOn(s.color, b)),
              const SizedBox(width: HallySpace.sm),
              Expanded(
                child: Text(s.label,
                    maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
              ),
            ]),
          ),
        );
    // Two per row, so longer words ("Kontroller") never break.
    return Padding(
      padding: const EdgeInsets.only(bottom: HallySpace.sm),
      child: Column(
        children: [
          for (var i = 0; i < items.length; i += 2) ...[
            if (i > 0) const SizedBox(height: HallySpace.sm),
            IntrinsicHeight(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(child: tile(items[i])),
                const SizedBox(width: HallySpace.sm),
                Expanded(child: i + 1 < items.length ? tile(items[i + 1]) : const SizedBox()),
              ]),
            ),
          ],
        ],
      ),
    );
  }
}

/// The body of a pregnancy screen whose details are not here yet: loading, offline, or (for someone who only sees the
/// countdown) not shared. Without this the last case showed the loading cherry for ever.
class PregnancyNotShared extends ConsumerWidget {
  const PregnancyNotShared({super.key, required this.familyId});

  final String familyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(pregnanciesProvider(familyId));
    if (list.isLoading) return const HallyLoading();
    return HallyErrorState(
      error: list.hasError ? list.error : ApiException(404, 'pregnancy.not_found', ''),
      onRetry: () => ref.invalidate(pregnanciesProvider(familyId)),
    );
  }
}

/// "⋯" on the pregnancy's day: Bebek doğdu, edit, delete (the last two only for the pregnant person).
class PregnancyMenuButton extends ConsumerWidget {
  const PregnancyMenuButton({super.key, required this.familyId, required this.pregnancy});

  final String familyId;
  final Pregnancy pregnancy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return PopupMenuButton<String>(
      key: const Key('pregnancy.menu'),
      icon: Icon(HallyIcons.dotsThreeVertical, color: Theme.of(context).colorScheme.onSurface),
      tooltip: l10n.pregnancyMenu,
      onSelected: (v) async {
        switch (v) {
          case 'born':
            await showPregnancyBornSheet(context, ref, familyId: familyId, pregnancy: pregnancy);
          case 'edit':
            await showPregnancySheet(context, ref, familyId: familyId, pregnancy: pregnancy);
          case 'sharing':
            if (context.mounted) await context.push('/pregnancy/${pregnancy.id}/sharing');
          case 'delete':
            await showPregnancyCloseSheet(context, ref, familyId: familyId, pregnancy: pregnancy);
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem(key: const Key('pregnancy.menu.born'), value: 'born', child: Text(l10n.pregnancyMenuBorn)),
        if (pregnancy.mine) ...[
          PopupMenuItem(key: const Key('pregnancy.menu.edit'), value: 'edit', child: Text(l10n.pregnancyFormEditTitle)),
          PopupMenuItem(key: const Key('pregnancy.menu.sharing'), value: 'sharing', child: Text(l10n.pregnancySharingTitle)),
          PopupMenuItem(key: const Key('pregnancy.menu.delete'), value: 'delete', child: Text(l10n.pregnancyClose)),
        ],
      ],
    );
  }
}

/// "Kaydı kapat": gently, no reason asked. Keep it in the pregnant person's archive (default) or delete it.
Future<void> showPregnancyCloseSheet(BuildContext context, WidgetRef ref, {required String familyId, required Pregnancy pregnancy}) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _PregnancyCloseSheet(familyId: familyId, pregnancy: pregnancy),
    );

class _PregnancyCloseSheet extends ConsumerStatefulWidget {
  const _PregnancyCloseSheet({required this.familyId, required this.pregnancy});

  final String familyId;
  final Pregnancy pregnancy;

  @override
  ConsumerState<_PregnancyCloseSheet> createState() => _PregnancyCloseSheetState();
}

class _PregnancyCloseSheetState extends ConsumerState<_PregnancyCloseSheet> {
  bool _keep = true;
  bool _busy = false;

  Future<void> _close() async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await ref.read(pregnancyRepositoryProvider).close(widget.familyId, widget.pregnancy.id, keepRecords: _keep);
      if (ref.read(careProfileProvider).elderId == widget.pregnancy.id) ref.read(careProfileProvider.notifier).select(null);
      ref.invalidate(pregnanciesProvider(widget.familyId));
      if (mounted) Navigator.of(context).pop();
      messenger.showSnackBar(SnackBar(content: Text(l10n.pregnancyCloseDone)));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(pregnancyErrorText(l10n, e))));
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    Widget choice(Key key, bool keep, String title, String body) => Card(
          margin: const EdgeInsets.only(bottom: HallySpace.sm),
          child: RadioListTile<bool>(
            key: key,
            value: keep,
            title: Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            subtitle: Text(body),
          ),
        );
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(HallySpace.md + 4, 0, HallySpace.md + 4, HallySpace.md),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(l10n.pregnancyCloseTitle, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: HallySpace.xs),
          Text(l10n.pregnancyCloseBody, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          const SizedBox(height: HallySpace.md),
          RadioGroup<bool>(
            groupValue: _keep,
            onChanged: (v) => setState(() => _keep = v ?? true),
            child: Column(children: [
              choice(const Key('pregnancy.close.keep'), true, l10n.pregnancyCloseKeep, l10n.pregnancyCloseKeepBody),
              choice(const Key('pregnancy.close.delete'), false, l10n.pregnancyCloseDelete, l10n.pregnancyCloseDeleteBody),
            ]),
          ),
          const SizedBox(height: HallySpace.xs),
          Text(l10n.pregnancyCloseAgain, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          const SizedBox(height: HallySpace.md),
          FilledButton(key: const Key('pregnancy.close.confirm'), onPressed: _busy ? null : _close, child: Text(l10n.pregnancyClose)),
          const SizedBox(height: HallySpace.sm),
          OutlinedButton(onPressed: () => Navigator.of(context).pop(), child: Text(l10n.cancel)),
        ]),
      ),
    );
  }
}

/// On the children's (or a relative's) Today: "Fıstık · 24. hafta · 112 gün kaldı ›". For someone who sees only the
/// countdown it is the whole of what they see.
class PregnancyStatusStrip extends ConsumerWidget {
  const PregnancyStatusStrip({super.key, required this.familyId});

  final String familyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(activePregnancyProvider(familyId)) != null) return const SizedBox.shrink();
    final list = (ref.watch(pregnanciesProvider(familyId)).value ?? const <Pregnancy>[]).where((p) => p.bornAt == null).toList();
    if (list.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final p in list)
          if (p.full)
            Card(
              key: Key('pregnancyStrip.${p.id}'),
              margin: const EdgeInsets.only(top: HallySpace.sm),
              child: ListTile(
                dense: true,
                leading: const HallyIconBadge(icon: HallyIcons.babyCarriage, color: HallyModule.health, size: 30),
                title: Text(pregnancyName(l10n, p), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                subtitle: Text(l10n.pregnancyProfileLine(p.week ?? 0, p.daysLeft < 0 ? 0 : p.daysLeft)),
                trailing: Text(l10n.careProfileSwitch, style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.primary)),
                onTap: () => ref.read(careProfileProvider.notifier).select(p.id),
              ),
            )
          else ...[
            // Someone who sees only the countdown: the countdown, the open help and the prep items given to them.
            PregnancyCountdownCard(key: Key('pregnancyStrip.${p.id}'), pregnancy: p),
            const SizedBox(height: HallySpace.sm),
            PregnancyHelpPreview(familyId: familyId, pregnancyId: p.id),
            PregnancyPrepMineLine(familyId: familyId, pregnancyId: p.id),
          ],
      ],
    );
  }
}

/// "Ayşe bebek bekliyor · 112 gün kaldı · Tahmini: Nisan 2027". All someone who sees only the countdown is told.
class PregnancyCountdownCard extends StatelessWidget {
  const PregnancyCountdownCard({super.key, required this.pregnancy});

  final Pregnancy pregnancy;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final p = pregnancy;
    final name = p.carrierName ?? '';
    final days = p.daysLeft < 0 ? 0 : p.daysLeft;
    String? due;
    final parts = p.dueMonth.split('-');
    if (parts.length == 2) {
      final y = int.tryParse(parts[0]);
      final m = int.tryParse(parts[1]);
      if (y != null && m != null) {
        due = l10n.pregnancyCountdownDue(DateFormat.yMMMM(Localizations.localeOf(context).toString()).format(DateTime(y, m)));
      }
    }
    return Container(
      margin: const EdgeInsets.only(top: HallySpace.sm),
      padding: const EdgeInsets.all(HallySpace.md),
      decoration: BoxDecoration(
        color: HallyColors.softOf(HallyModule.health, theme.brightness),
        borderRadius: BorderRadius.circular(HallyRadius.lg),
      ),
      child: Row(children: [
        const HallyIconBadge(icon: HallyIcons.babyCarriage, color: HallyModule.health, size: 44),
        const SizedBox(width: HallySpace.md),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(p.multiple ? l10n.pregnancyCountdownWhoMany(name, p.babyCount) : l10n.pregnancyCountdownWho(name),
                key: const Key('pregnancyCountdown.who'), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            if (due != null) Text(due, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ]),
        ),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text('$days', key: const Key('pregnancyCountdown.days'), style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800)),
          Text(l10n.pregnancyDaysLeftUnit, style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ]),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------------------------------------------
// Week by week
// ---------------------------------------------------------------------------------------------------------------

/// "Hafta hafta": a strip of weeks around now and the chosen week's card. No medical content: weeks, trimester and
/// the countdown only.
class PregnancyWeeksScreen extends ConsumerStatefulWidget {
  const PregnancyWeeksScreen({super.key, required this.familyId, required this.pregnancyId, this.asTab = false});

  final String familyId;
  final String pregnancyId;
  final bool asTab;

  @override
  ConsumerState<PregnancyWeeksScreen> createState() => _PregnancyWeeksScreenState();
}

class _PregnancyWeeksScreenState extends ConsumerState<PregnancyWeeksScreen> {
  int? _week;
  final _strip = ScrollController();

  static const _chip = 54.0;

  @override
  void dispose() {
    _strip.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final list = ref.watch(pregnanciesProvider(widget.familyId));
    final p = list.value?.where((x) => x.id == widget.pregnancyId).firstOrNull;
    final actions = [
      // Someone who only sees the countdown has nothing to change here.
      if (p != null && p.full) PregnancyMenuButton(familyId: widget.familyId, pregnancy: p),
      const ProfileButton(),
      const SizedBox(width: HallySpace.sm)
    ];
    if (p == null) {
      return Scaffold(
        appBar: AppBar(title: Text(l10n.pregnancyWeeksTitle), automaticallyImplyLeading: !widget.asTab, actions: actions),
        body: list.isLoading ? const HallyLoading() : HallyErrorState(onRetry: () => ref.invalidate(pregnanciesProvider(widget.familyId))),
      );
    }
    if (!p.full) {
      // A countdown viewer is not told the week; opened by a link they get what they may see.
      return Scaffold(
        appBar: AppBar(title: Text(l10n.pregnancyWeeksTitle), automaticallyImplyLeading: !widget.asTab, actions: actions),
        body: ListView(padding: const EdgeInsets.all(HallySpace.md), children: [
          PregnancyCountdownCard(pregnancy: p),
          const SizedBox(height: HallySpace.md),
          Text(l10n.pregnancyWeeksNotShared,
              key: const Key('pregnancyWeeks.notShared'), style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ]),
      );
    }
    final now = p.week ?? 0;
    final week = _week ?? now;
    if (_week == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_strip.hasClients) _strip.jumpTo(((now - 2) * (_chip + 6)).clamp(0, _strip.position.maxScrollExtent).toDouble());
      });
    }
    final daysAtWeek = p.daysLeft - (week - now) * 7;
    final b = theme.brightness;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.pregnancyWeeksTitle), automaticallyImplyLeading: !widget.asTab, actions: actions),
      body: ListView(
        key: const Key('pregnancyWeeks'),
        padding: const EdgeInsets.fromLTRB(HallySpace.md + 4, 0, HallySpace.md + 4, 120),
        children: [
          SizedBox(
            height: 64,
            child: ListView.separated(
              controller: _strip,
              scrollDirection: Axis.horizontal,
              itemCount: 42,
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemBuilder: (_, i) {
                final w = i + 1;
                final selected = w == week;
                return Semantics(
                  selected: selected,
                  button: true,
                  child: InkWell(
                    key: Key('pregnancyWeeks.week.$w'),
                    borderRadius: BorderRadius.circular(HallyRadius.md),
                    onTap: () => setState(() => _week = w),
                    child: Container(
                      width: _chip,
                      decoration: BoxDecoration(
                        color: selected ? theme.colorScheme.primary : theme.colorScheme.surface,
                        borderRadius: BorderRadius.circular(HallyRadius.md),
                        border: Border.all(color: w == now && !selected ? theme.colorScheme.primary : theme.colorScheme.outlineVariant),
                      ),
                      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                        Text('$w',
                            style: theme.textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w800, color: selected ? theme.colorScheme.onPrimary : theme.colorScheme.onSurface)),
                        Text(l10n.pregnancyWeekShort,
                            style: theme.textTheme.labelSmall
                                ?.copyWith(color: selected ? theme.colorScheme.onPrimary : theme.colorScheme.onSurfaceVariant)),
                      ]),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: HallySpace.md),
          Container(
            key: const Key('pregnancyWeeks.card'),
            padding: const EdgeInsets.all(HallySpace.md + 2),
            decoration: BoxDecoration(color: HallyColors.softOf(HallyModule.health, b), borderRadius: BorderRadius.circular(HallyRadius.lg)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(l10n.pregnancyWeek(week),
                  style:
                      theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800, color: HallyColors.accent(HallyColors.cherryStrong, b))),
              const SizedBox(height: 4),
              Text(l10n.pregnancyWeekDetail(trimesterOfWeek(week), daysAtWeek < 0 ? 0 : daysAtWeek), style: theme.textTheme.bodyMedium),
              const SizedBox(height: HallySpace.sm),
              HallyPill(
                label: week == now
                    ? l10n.pregnancyWeekThis
                    : week < now
                        ? l10n.pregnancyWeekPast
                        : l10n.pregnancyWeekAhead(week - now),
                color: week == now ? HallyModule.tasks : HallyModule.calendar,
              ),
            ]),
          ),
          const SizedBox(height: HallySpace.md),
          PregnancyWeekCards(week: week, carrierName: p.mine ? null : p.carrierName?.split(' ').first, babyCount: p.babyCount),
          const SizedBox(height: HallySpace.md),
          if (p.dueDate != null)
            Card(
              margin: EdgeInsets.zero,
              child: ListTile(
                leading: const Icon(HallyIcons.calendarCheck),
                title: Text(l10n.pregnancyDue(_longDate(context, p.dueDate!))),
                subtitle: Text(l10n.pregnancyProfileLine(now, p.daysLeft < 0 ? 0 : p.daysLeft)),
                trailing: p.mine ? const Icon(HallyIcons.pencilSimple) : null,
                onTap: p.mine ? () => showPregnancySheet(context, ref, familyId: widget.familyId, pregnancy: p) : null,
              ),
            ),
          const SizedBox(height: HallySpace.md),
          Text(l10n.pregnancyNoMedical, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------------------------------------------
// Kimler görsün?
// ---------------------------------------------------------------------------------------------------------------

/// "Kimler görsün?": for each other adult, what they see. Default is nothing. Parents can see everything; caregivers
/// and "Aile üyesi" at most the countdown. The children's phones can show "Kardeşin geliyor".
class PregnancySharingScreen extends ConsumerStatefulWidget {
  const PregnancySharingScreen({super.key, required this.familyId, required this.pregnancyId});

  final String familyId;
  final String pregnancyId;

  @override
  ConsumerState<PregnancySharingScreen> createState() => _PregnancySharingScreenState();
}

class _PregnancySharingScreenState extends ConsumerState<PregnancySharingScreen> {
  Map<String, PregnancyView>? _viewers;
  bool? _children;
  bool _busy = false;

  Future<void> _save(Pregnancy p) async {
    final l10n = AppLocalizations.of(context);
    setState(() => _busy = true);
    try {
      await ref.read(pregnancyRepositoryProvider).share(widget.familyId, p.id, viewers: _viewers!, showToChildren: _children!);
      ref.invalidate(pregnanciesProvider(widget.familyId));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.pregnancySharingSaved)));
      if (context.canPop()) context.pop();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(pregnancyErrorText(l10n, e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final list = ref.watch(pregnanciesProvider(widget.familyId));
    final found = list.value?.where((x) => x.id == widget.pregnancyId).firstOrNull;
    final p = found != null && found.mine ? found : null;
    final family = ref.watch(familyProvider(widget.familyId)).value;
    final me = ref.watch(meProvider).value;
    if (list.hasValue && p == null) {
      // Someone else's pregnancy (or none) opened by a link: say why instead of loading for ever.
      return Scaffold(
        appBar: AppBar(title: Text(l10n.pregnancySharingTitle)),
        body: found == null
            ? HallyErrorState(onRetry: () => ref.invalidate(pregnanciesProvider(widget.familyId)))
            : Padding(
                padding: const EdgeInsets.all(HallySpace.lg),
                child: Text(l10n.pregnancySharingOnlyMine, key: const Key('pregnancySharing.notMine'), style: theme.textTheme.bodyLarge),
              ),
      );
    }
    if (p == null || family == null || me == null) {
      return Scaffold(
        appBar: AppBar(title: Text(l10n.pregnancySharingTitle)),
        body: list.hasError ? HallyErrorState(onRetry: () => ref.invalidate(pregnanciesProvider(widget.familyId))) : const HallyLoading(),
      );
    }
    _viewers ??= Map.of(p.sharing ?? const {});
    _children ??= p.showToChildren;
    final others = family.members.where((m) => m.userId != me.id).toList();
    final kids = family.children;

    String describe(PregnancyView? v) => switch (v) {
          PregnancyView.full => l10n.pregnancyViewFullBody,
          PregnancyView.countdown => l10n.pregnancyViewCountdownBody,
          null => l10n.pregnancyViewNoneBody,
        };

    return Scaffold(
      appBar: AppBar(title: Text(l10n.pregnancySharingTitle)),
      body: ListView(
        key: const Key('pregnancySharing'),
        padding: const EdgeInsets.fromLTRB(HallySpace.md + 4, 0, HallySpace.md + 4, HallySpace.xl),
        children: [
          Text(l10n.pregnancySharingIntro, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          const SizedBox(height: HallySpace.md),
          if (others.isEmpty)
            Card(margin: EdgeInsets.zero, child: Padding(padding: const EdgeInsets.all(HallySpace.md), child: Text(l10n.pregnancyNoMembers))),
          for (final m in others)
            Card(
              key: Key('pregnancySharing.member.${m.userId}'),
              margin: const EdgeInsets.only(bottom: HallySpace.sm),
              child: Padding(
                padding: const EdgeInsets.all(HallySpace.sm + 4),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    HallyAvatar(name: m.displayName, size: 36),
                    const SizedBox(width: HallySpace.sm),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(m.displayName, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                        Text(describe(_viewers![m.userId]), style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                      ]),
                    ),
                  ]),
                  const SizedBox(height: HallySpace.sm),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<PregnancyView?>(
                      key: Key('pregnancySharing.view.${m.userId}'),
                      showSelectedIcon: false,
                      segments: [
                        ButtonSegment(value: null, label: HallySegmentLabel(l10n.pregnancyViewNone)),
                        ButtonSegment(value: PregnancyView.countdown, label: HallySegmentLabel(l10n.pregnancyViewCountdown)),
                        // Everything is for parents only.
                        if (m.role != 'Caregiver') ButtonSegment(value: PregnancyView.full, label: HallySegmentLabel(l10n.pregnancyViewFull)),
                      ],
                      selected: {_viewers![m.userId]},
                      onSelectionChanged: (s) => setState(() {
                        final v = s.first;
                        if (v == null) {
                          _viewers!.remove(m.userId);
                        } else {
                          _viewers![m.userId] = v;
                        }
                      }),
                    ),
                  ),
                ]),
              ),
            ),
          if (kids.isNotEmpty)
            Card(
              margin: const EdgeInsets.only(bottom: HallySpace.sm),
              child: SwitchListTile(
                key: const Key('pregnancySharing.children'),
                value: _children!,
                onChanged: (v) => setState(() => _children = v),
                title: Text(l10n.pregnancyChildrenTitle(kids.map((c) => c.firstName).join(', '))),
                subtitle: Text(l10n.pregnancyChildrenBody),
              ),
            ),
          if (family.elders.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: HallySpace.sm),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(HallyIcons.info, size: 18, color: theme.colorScheme.onSurfaceVariant),
                const SizedBox(width: HallySpace.sm),
                Expanded(
                    child: Text(l10n.pregnancyEasyModeNote, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant))),
              ]),
            ),
          const SizedBox(height: HallySpace.md),
          FilledButton(key: const Key('pregnancySharing.save'), onPressed: _busy ? null : () => _save(p), child: Text(l10n.pregnancySave)),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------------------------------------------
// Bebek doğdu
// ---------------------------------------------------------------------------------------------------------------

/// "Hoş geldin bebeğim": the baby becomes a child profile; the Bebeğimiz profile closes.
Future<void> showPregnancyBornSheet(BuildContext context, WidgetRef ref, {required String familyId, required Pregnancy pregnancy}) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _BornSheet(familyId: familyId, pregnancy: pregnancy),
    );

class _BornSheet extends ConsumerStatefulWidget {
  const _BornSheet({required this.familyId, required this.pregnancy});

  final String familyId;
  final Pregnancy pregnancy;

  @override
  ConsumerState<_BornSheet> createState() => _BornSheetState();
}

class _BornSheetState extends ConsumerState<_BornSheet> {
  late final int _count = widget.pregnancy.babyCount;
  late final _names = [
    for (var i = 0; i < _count; i++) TextEditingController(text: widget.pregnancy.chosenNameOf(i) ?? ''),
  ];
  late final _weights = [
    for (var i = 0; i < _count; i++) TextEditingController(),
  ];
  DateTime _bornOn = DateTime.now();
  bool _keep = true;
  bool _consent = false;
  bool _busy = false;

  bool get _many => _count > 1;

  @override
  void dispose() {
    for (final c in [..._names, ..._weights]) {
      c.dispose();
    }
    super.dispose();
  }

  double? _kg(int i) => double.tryParse(_weights[i].text.trim().replaceAll(',', '.'));

  bool get _anyKg => [for (var i = 0; i < _count; i++) _kg(i)].any((k) => k != null);

  bool get _ready => _names.every((n) => n.text.trim().isNotEmpty);

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    if (!_ready) return;
    if (_anyKg && !_consent) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.pregnancyBornHealthConsentRequired)));
      return;
    }
    setState(() => _busy = true);
    try {
      final repo = ref.read(pregnancyRepositoryProvider);
      final names = [for (final n in _names) n.text.trim()];
      if (_many) {
        await repo.bornMany(widget.familyId, widget.pregnancy.id,
            babies: [for (var i = 0; i < _count; i++) BornBaby(firstName: names[i], weightKg: _kg(i))],
            bornOn: _bornOn,
            keepRecords: _keep,
            healthConsent: _consent);
      } else {
        await repo.born(widget.familyId, widget.pregnancy.id,
            firstName: names.first, bornOn: _bornOn, weightKg: _kg(0), keepRecords: _keep, healthConsent: _consent);
      }
      ref.read(careProfileProvider.notifier).select(null);
      ref.invalidate(pregnanciesProvider(widget.familyId));
      ref.invalidate(familyProvider(widget.familyId));
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).pop();
      final who = names.length == 1 ? names.first : l10n.pregnancyNamesAnd(names.take(names.length - 1).join(', '), names.last);
      messenger.showSnackBar(SnackBar(content: Text(l10n.pregnancyBornDone(who))));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(pregnancyErrorText(l10n, e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _baby(BuildContext context, int i) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final name = TextField(
      key: Key(i == 0 ? 'pregnancyBorn.name' : 'pregnancyBorn.name.$i'),
      controller: _names[i],
      maxLength: 40,
      textCapitalization: TextCapitalization.words,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(labelText: l10n.pregnancyBornName, counterText: ''),
    );
    final weight = TextField(
      key: Key(i == 0 ? 'pregnancyBorn.weight' : 'pregnancyBorn.weight.$i'),
      controller: _weights[i],
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(labelText: l10n.pregnancyBornWeight),
    );
    if (!_many) return name;
    return Card(
      key: Key('pregnancyBorn.baby.$i'),
      margin: const EdgeInsets.only(bottom: HallySpace.sm),
      child: Padding(
        padding: const EdgeInsets.all(HallySpace.sm + 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Container(width: 10, height: 10, decoration: BoxDecoration(color: pregnancyBabyColor(i, theme.brightness), shape: BoxShape.circle)),
            const SizedBox(width: HallySpace.sm),
            Text(pregnancyBabyName(l10n, widget.pregnancy, i), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          ]),
          const SizedBox(height: HallySpace.sm),
          name,
          const SizedBox(height: HallySpace.sm),
          weight,
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final now = DateTime.now();
    final date = Card(
      margin: EdgeInsets.zero,
      child: ListTile(
        key: const Key('pregnancyBorn.date'),
        title: Text(l10n.pregnancyBornDate, style: theme.textTheme.bodySmall),
        subtitle: Text(DateFormat.yMMMd(Localizations.localeOf(context).toLanguageTag()).format(_bornOn),
            style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
        onTap: () async {
          final d = await showDatePicker(context: context, initialDate: _bornOn, firstDate: now.subtract(const Duration(days: 60)), lastDate: now);
          if (d != null) setState(() => _bornOn = d);
        },
      ),
    );
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(HallySpace.md + 4, 0, HallySpace.md + 4, HallySpace.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(_many ? l10n.pregnancyBornTitleMany : l10n.pregnancyBornTitle,
                  style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              Text(_many ? l10n.pregnancyBornBodyMany : l10n.pregnancyBornBody(pregnancyName(l10n, widget.pregnancy)),
                  style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              const SizedBox(height: HallySpace.md),
              if (_many) ...[
                date,
                const SizedBox(height: HallySpace.sm),
                for (var i = 0; i < _count; i++) _baby(context, i),
              ] else ...[
                _baby(context, 0),
                const SizedBox(height: HallySpace.sm),
                Row(children: [
                  Expanded(child: date),
                  const SizedBox(width: HallySpace.sm),
                  Expanded(
                    child: TextField(
                      key: const Key('pregnancyBorn.weight'),
                      controller: _weights[0],
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(labelText: l10n.pregnancyBornWeight),
                    ),
                  ),
                ]),
              ],
              if (_anyKg)
                CheckboxListTile(
                  key: const Key('pregnancyBorn.healthConsent'),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: _consent,
                  onChanged: (v) => setState(() => _consent = v ?? false),
                  title: Text(l10n.pregnancyBornHealthConsent, style: theme.textTheme.bodyMedium),
                ),
              SwitchListTile(
                key: const Key('pregnancyBorn.keep'),
                contentPadding: EdgeInsets.zero,
                value: _keep,
                onChanged: (v) => setState(() => _keep = v),
                title: Text(l10n.pregnancyBornKeep),
                subtitle: Text(_keep ? l10n.pregnancyBornKeepBody : l10n.pregnancyBornDeleteBody),
              ),
              const SizedBox(height: HallySpace.sm),
              FilledButton(
                key: const Key('pregnancyBorn.save'),
                onPressed: _busy || !_ready ? null : _save,
                child: Text(_many ? l10n.pregnancyBornAddMany : l10n.pregnancyBornAdd),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// `/pregnancy/:id/weeks` and `/pregnancy/:id/sharing`: the screens for the user's primary family.
class PregnancyRoute extends ConsumerWidget {
  const PregnancyRoute({super.key, required this.pregnancyId, this.sharing = false});

  final String pregnancyId;
  final bool sharing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());
    return sharing
        ? PregnancySharingScreen(familyId: familyId, pregnancyId: pregnancyId)
        : PregnancyWeeksScreen(familyId: familyId, pregnancyId: pregnancyId);
  }
}
