import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/auth_repository.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../assistant/briefing.dart';
import '../elder/elder.dart';
import '../elder/elder_screens.dart' show ElderFields;
import '../expecting/pregnancy.dart';
import '../expecting/pregnancy_screens.dart' show PregnancyDraft, PregnancyFields;
import '../family/children.dart';
import '../family/family_repository.dart';
import '../family/language_sheet.dart';
import 'focus.dart';
import '../../core/api/api_error_text.dart';
import 'package:hally/core/design/icons.dart';

/// A child typed in the people step, before it is saved.
class _KidDraft {
  _KidDraft(this.color);

  final TextEditingController name = TextEditingController();
  final String color;
  int? birthYear;
}

/// A relative ("Yakınım") typed in the people step, before it is saved.
class _ElderDraft {
  final TextEditingController name = TextEditingController();
  String relation = 'Mother';
  int? birthYear;
  /// "self" or "attested"; null until chosen.
  String? consentMode;
}

enum _Step { who, people, baby, focus, preview }

/// "İlk kurulum": short, skippable steps after a family is created (or later from Today/Profile).
/// 1 · "Hally ile kime bakıyorsun?" (children, a relative or both), 2 · the people (only those not added yet),
/// 3 · focus areas grouped per person, 4 · Today preview + morning summary.
/// [next] is where to go when done: the partner invite after a new family, else back.
class SetupWizardScreen extends ConsumerStatefulWidget {
  const SetupWizardScreen({super.key, required this.familyId, this.next, this.backToName = false});

  final String familyId;
  final String? next;

  /// Opened right after creating the family: the first step's back arrow returns to the family name screen.
  final bool backToName;

  @override
  ConsumerState<SetupWizardScreen> createState() => _SetupWizardScreenState();
}

class _SetupWizardScreenState extends ConsumerState<SetupWizardScreen> {
  final _kids = <_KidDraft>[];
  final _elders = <_ElderDraft>[];
  List<FocusArea>? _areas;
  bool _morning = true;
  _Step _step = _Step.who;
  bool _busy = false;
  bool? _hadChildren;
  bool _forKids = true;
  bool _forElders = false;

  /// "Bebek bekliyoruz": a step to add the parent's own pregnancy (skipped when they already have one).
  bool _forBaby = false;
  bool _hasPregnancy = false;
  final _baby = PregnancyDraft();

  @override
  void initState() {
    super.initState();
    _kids.add(_KidDraft(childColorKeys[0]));
    _elders.add(_ElderDraft());
  }

  @override
  void dispose() {
    for (final k in _kids) {
      k.name.dispose();
    }
    for (final e in _elders) {
      e.name.dispose();
    }
    _baby.dispose();
    super.dispose();
  }

  /// The steps for this family: the people step only asks for whoever is not in the family yet.
  List<_Step> _steps(FamilyDetails? f) => [
        _Step.who,
        if (_needsKids(f) || _needsElders(f)) _Step.people,
        if (_forBaby && !_hasPregnancy) _Step.baby,
        _Step.focus,
        _Step.preview,
      ];

  bool _needsKids(FamilyDetails? f) => _forKids && (f?.children.isEmpty ?? true);
  bool _needsElders(FamilyDetails? f) => _forElders && (f?.elders.isEmpty ?? true);

  int get _year => DateTime.now().year;

  void _finish() {
    ref.invalidate(focusProvider(widget.familyId));
    if (!mounted) return;
    if (widget.next case final next?) {
      context.go(next);
    } else if (context.canPop()) {
      context.pop();
    } else {
      context.go('/today');
    }
  }

  /// "Atla": nothing is shaped, Today shows everything, and the one-time card does not come back.
  Future<void> _skip() async {
    setState(() => _busy = true);
    try {
      final current = ref.read(focusProvider(widget.familyId)).value?.areas ?? const [];
      await ref.read(focusRepositoryProvider).set(widget.familyId, current);
    } catch (_) {
      // Skipping must never trap anyone in the wizard.
    }
    _finish();
  }

  Future<void> _savePeople(FamilyDetails? f) async {
    final repo = ref.read(familyRepositoryProvider);
    if (_needsKids(f)) {
      for (final k in _kids) {
        final name = k.name.text.trim();
        if (name.isEmpty) continue;
        await repo.addChild(widget.familyId, firstName: name, birthYear: k.birthYear, color: k.color);
      }
    }
    if (_needsElders(f)) {
      final elders = ref.read(elderRepositoryProvider);
      String? first;
      for (final e in _elders) {
        final name = e.name.text.trim();
        if (name.isEmpty) continue;
        final added = await elders.addElder(widget.familyId, firstName: name, relation: e.relation, birthYear: e.birthYear, consentMode: e.consentMode!);
        first ??= added.id;
      }
      // An elder-only family opens on the relative's day.
      if (first != null && !_forKids) ref.read(careProfileProvider.notifier).select(first);
    }
    ref.invalidate(familyProvider(widget.familyId));
  }

  void _backToName() => context.go('/family/${widget.familyId}/name');

  void _go(List<_Step> steps, int by) => setState(() => _step = steps[(steps.indexOf(_step) + by).clamp(0, steps.length - 1)]);

  Future<void> _next(FamilyDetails? family) async {
    final l10n = AppLocalizations.of(context);
    final steps = _steps(family);
    if (_step == _Step.people && _needsElders(family) && _elders.any((e) => e.name.text.trim().isNotEmpty && e.consentMode == null)) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.elderConsentRequired)));
      return;
    }
    setState(() => _busy = true);
    try {
      if (_step == _Step.who) {
        // Nothing ticked is fine: the family keeps its default and people can be added later.
        if (_forKids || _forElders) {
          await ref.read(elderRepositoryProvider).setCareFor(widget.familyId, children: _forKids, elders: _forElders);
          ref.invalidate(familyProvider(widget.familyId));
        }
        _areas = null;
        // v4: a new family starts with nothing chosen; Görevler, Takvim and Onaylar are always on Today.
        if (!steps.contains(_Step.people)) _areas = [];
        _go(steps, 1);
      } else if (_step == _Step.people) {
        await _savePeople(family);
        _areas = [];
        _go(steps, 1);
      } else if (_step == _Step.baby) {
        final due = _baby.due;
        if (due == null || !_baby.consent) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(due == null ? l10n.pregnancyDatePick : l10n.pregnancyConsentRequired)));
          return;
        }
        final names = _baby.nicknames;
        final added = await ref
            .read(pregnancyRepositoryProvider)
            .create(widget.familyId, nickname: names.first, dueDate: due, consent: true, babyCount: _baby.babyCount, nicknames: names);
        ref.invalidate(pregnanciesProvider(widget.familyId));
        // With no children yet, the app opens on the baby's day.
        final kids = (family?.children.isNotEmpty ?? false) || _kids.any((k) => k.name.text.trim().isNotEmpty);
        if (!kids) ref.read(careProfileProvider.notifier).select(added.id);
        final next = steps[steps.indexOf(_Step.baby) + 1];
        _areas ??= [];
        setState(() {
          _hasPregnancy = true;
          _step = next;
        });
      } else if (_step == _Step.focus) {
        _go(steps, 1);
      } else {
        await ref.read(focusRepositoryProvider).set(widget.familyId, _areas ?? const []);
        try {
          final briefing = ref.read(briefingRepositoryProvider);
          final current = await briefing.time(widget.familyId);
          if (_morning && current == null) await briefing.setTime(widget.familyId, '07:30');
          if (!_morning && current != null) await briefing.setTime(widget.familyId, null);
        } catch (_) {
          // The morning summary can be set later from the assistant.
        }
        _finish();
        return;
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final family = ref.watch(familyProvider(widget.familyId));
    final f = family.value;
    final existing = f?.children ?? const <ChildProfile>[];
    if (family.isLoading && _hadChildren == null) return const Scaffold(body: HallyLoading());
    if (_hadChildren == null) {
      _hadChildren = (f?.people ?? const []).isNotEmpty;
      // A new family starts with nothing ticked; a family that already has people keeps what it chose.
      _forKids = _hadChildren! && (f?.caresForChildren ?? true);
      _forElders = (f?.caresForElders ?? false) || (f?.elders.isNotEmpty ?? false);
      // People already there (an invited parent, or Profile → "Sihirbazı yeniden aç"): keep their areas.
      if (_hadChildren!) {
        _areas ??= ref.read(focusProvider(widget.familyId)).value?.areas.toList();
        _areas ??= [];
      }
    }
    _hasPregnancy = _hasPregnancy || (_step != _Step.baby && ref.watch(myPregnancyProvider(widget.familyId)) != null);
    final steps = _steps(f);
    if (!steps.contains(_step)) _step = steps.last;
    final index = steps.indexOf(_step);
    final areas = _areas ?? const <FocusArea>[];

    final body = switch (_step) {
      _Step.who => _WhoStep(
          kids: _forKids,
          elders: _forElders,
          baby: _forBaby,
          onKids: (v) => setState(() => _forKids = v),
          onElders: (v) => setState(() => _forElders = v),
          onBaby: (v) => setState(() => _forBaby = v)),
      _Step.baby => ListView(
          key: const Key('setup.baby'),
          padding: const EdgeInsets.symmetric(horizontal: HallySpace.md + 4),
          children: [
            _StepTitle(title: l10n.pregnancyFormTitle, body: l10n.setupBabyBody),
            PregnancyFields(draft: _baby, onChanged: () => setState(() {})),
            const SizedBox(height: HallySpace.lg),
          ],
        ),
      _Step.people => _PeopleStep(
          kids: _needsKids(f) ? _kids : const [],
          elders: _needsElders(f) ? _elders : const [],
          year: _year,
          onAddKid: () => setState(() => _kids.add(_KidDraft(childColorKeys[_kids.length % childColorKeys.length]))),
          onAddElder: () => setState(() => _elders.add(_ElderDraft())),
          onChanged: () => setState(() {})),
      _Step.focus => _FocusStep(
          selected: areas,
          // With nothing ticked, the child areas show as before (the family default).
          kids: _forKids || !_forElders,
          elders: _forElders,
          kidName: _onlyName(existing.map((c) => c.firstName), _kids.map((k) => k.name.text.trim())),
          elderName: _elderGroupName(l10n, f),
          hint: null,
          onToggle: (a) => setState(() {
            final list = [...areas];
            if (list.contains(a)) {
              list.remove(a);
            } else {
              list.add(a);
            }
            _areas = list;
          }),
        ),
      _Step.preview => _PreviewStep(areas: areas, morning: _morning, onMorning: (v) => setState(() => _morning = v)),
    };

    final toName = index == 0 && widget.backToName;
    return PopScope(
      canPop: index == 0 && !toName,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (toName) {
          _backToName();
        } else {
          _go(steps, -1);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          // Every step goes back one step. The first one goes back to the family name (right after creating the family)
          // or to the screen that opened the wizard (Today's card); after joining a family there is nothing to go back to.
          leading: index > 0
              ? IconButton(key: const Key('setup.back'), tooltip: MaterialLocalizations.of(context).backButtonTooltip, icon: const Icon(HallyIcons.caretLeft), onPressed: () => _go(steps, -1))
              : toName
              ? IconButton(key: const Key('setup.back'), tooltip: MaterialLocalizations.of(context).backButtonTooltip, icon: const Icon(HallyIcons.caretLeft), onPressed: _backToName)
              : Navigator.of(context).canPop()
                  ? IconButton(key: const Key('setup.back'), tooltip: MaterialLocalizations.of(context).backButtonTooltip, icon: const Icon(HallyIcons.caretLeft), onPressed: () => Navigator.of(context).maybePop())
                  : const Padding(padding: EdgeInsets.only(left: HallySpace.md), child: Center(child: HallyMark(size: 24))),
          actions: [
            // The first step can still switch the language, so the rest of the setup is read in the right one.
            if (index == 0) const LanguagePill(key: Key('setup.language')),
            if (_step != _Step.preview) TextButton(key: const Key('setup.skip'), onPressed: _busy ? null : _skip, child: Text(l10n.setupSkip)),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(HallySpace.md + 4, 0, HallySpace.md + 4, HallySpace.md),
                child: Row(
                  children: [
                    for (var i = 0; i < steps.length; i++) ...[
                      if (i > 0) const SizedBox(width: 6),
                      Expanded(
                        child: AnimatedContainer(
                          duration: HallyMotion.medium,
                          height: 6,
                          decoration: BoxDecoration(
                            color: i <= index ? Theme.of(context).colorScheme.primary : Theme.of(context).colorScheme.outlineVariant,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Expanded(child: body),
              Padding(
                padding: const EdgeInsets.fromLTRB(HallySpace.md + 4, HallySpace.sm, HallySpace.md + 4, HallySpace.md),
                child: FilledButton(
                  key: const Key('setup.next'),
                  onPressed: _busy ? null : () => _next(f),
                  child: _busy
                      ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                      : Text(switch (_step) {
                          _Step.who || _Step.people || _Step.baby => l10n.setupContinue,
                          _Step.focus => areas.isEmpty ? l10n.setupContinue : l10n.setupContinueCount(areas.length),
                          _Step.preview => l10n.setupStart,
                        }),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The group title's name when there is exactly one child ("Ela için"), else null ("Çocuklar için").
  String? _onlyName(Iterable<String> saved, Iterable<String> typed) {
    final all = [...saved, ...typed.where((n) => n.isNotEmpty)];
    return all.length == 1 ? all.first : null;
  }

  String? _elderGroupName(AppLocalizations l10n, FamilyDetails? f) {
    final saved = f?.elders ?? const <ChildProfile>[];
    if (saved.length == 1) return elderName(l10n, saved.first);
    if (saved.isEmpty) {
      final typed = _elders.where((e) => e.name.text.trim().isNotEmpty).toList();
      if (typed.length == 1) {
        final e = typed.first;
        return e.relation == 'Other' ? e.name.text.trim() : relationLabel(l10n, e.relation);
      }
    }
    return null;
  }

}

class _StepTitle extends StatelessWidget {
  const _StepTitle({required this.title, required this.body});

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700, height: 1.15)),
        const SizedBox(height: 6),
        Text(body, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        const SizedBox(height: HallySpace.md),
      ],
    );
  }
}

/// "Hally ile kime bakıyorsun?": children, a relative ("Yakınım") and a baby on the way, each ticked on its own.
/// Any mix is fine, and so is none: people can be added later.
class _WhoStep extends StatelessWidget {
  const _WhoStep(
      {required this.kids,
      required this.elders,
      required this.onKids,
      required this.onElders,
      this.baby = false,
      this.onBaby});

  final bool kids;
  final bool elders;
  final bool baby;
  final ValueChanged<bool> onKids;
  final ValueChanged<bool> onElders;

  /// Null hides "Bebek bekliyoruz" (someone in the family is already expecting).
  final ValueChanged<bool>? onBaby;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    Widget option(String key, IconData icon, Color color, String title, String body, bool selected, VoidCallback onTap) => Padding(
          padding: const EdgeInsets.only(bottom: HallySpace.sm + 4),
          child: Semantics(
            checked: selected,
            button: true,
            child: HallyPressable(
              key: Key('setup.who.$key'),
              onTap: onTap,
              child: AnimatedContainer(
                duration: HallyMotion.fast,
                padding: const EdgeInsets.all(HallySpace.md),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surface,
                  borderRadius: BorderRadius.circular(HallyRadius.lg),
                  border: Border.all(color: selected ? theme.colorScheme.primary : theme.colorScheme.outlineVariant, width: selected ? 2 : 1),
                ),
                child: Row(
                  children: [
                    HallyIconBadge(icon: icon, color: color, size: 54),
                    const SizedBox(width: HallySpace.md),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                        const SizedBox(height: 2),
                        Text(body, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                      ]),
                    ),
                    // A checkbox-like mark, empty when not ticked, so it reads as "pick any".
                    Icon(selected ? HallyIcons.checkCircle : HallyIcons.circle,
                        color: selected ? theme.colorScheme.primary : theme.colorScheme.outlineVariant),
                  ],
                ),
              ),
            ),
          ),
        );
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: HallySpace.md + 4),
      children: [
        _StepTitle(title: l10n.setupWhoTitle, body: l10n.setupWhoBody),
        option('kids', HallyIcons.baby, HallyModule.kids, l10n.setupWhoKids, l10n.setupWhoKidsBody, kids, () => onKids(!kids)),
        option('elder', HallyIcons.heart, HallyColors.mist, l10n.setupWhoElder, l10n.setupWhoElderBody, elders, () => onElders(!elders)),
        if (elders)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: HallySpace.sm + 4, vertical: HallySpace.sm + 2),
            decoration: BoxDecoration(color: HallyColors.softOf(HallyModule.assistant, theme.brightness), borderRadius: BorderRadius.circular(HallyRadius.md)),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(HallyIcons.lightbulb, size: 20, color: HallyColors.readableOn(HallyModule.assistant, theme.brightness)),
              const SizedBox(width: HallySpace.sm),
              Expanded(child: Text(l10n.setupWhoSiblings, style: theme.textTheme.bodyMedium)),
            ]),
          ),
        if (elders) const SizedBox(height: HallySpace.sm + 4),
        if (onBaby != null)
          option('baby', HallyIcons.babyCarriage, HallyModule.health, l10n.setupWhoBaby, l10n.setupWhoBabyBody, baby, () => onBaby!(!baby)),
        const SizedBox(height: HallySpace.lg),
      ],
    );
  }
}

/// Children and/or relatives the family has not added yet.
class _PeopleStep extends StatelessWidget {
  const _PeopleStep(
      {required this.kids, required this.elders, required this.year, required this.onAddKid, required this.onAddElder, required this.onChanged});

  final List<_KidDraft> kids;
  final List<_ElderDraft> elders;
  final int year;
  final VoidCallback onAddKid;
  final VoidCallback onAddElder;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final onlyKids = elders.isEmpty;
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: HallySpace.md + 4),
      children: [
        _StepTitle(title: onlyKids ? l10n.setupKidsTitle : l10n.setupPeopleTitle, body: onlyKids ? l10n.setupKidsBody : l10n.setupPeopleBody),
        for (final (i, e) in elders.indexed)
          Card(
            margin: const EdgeInsets.only(bottom: HallySpace.sm + 4),
            child: Padding(
              padding: const EdgeInsets.all(HallySpace.md - 2),
              child: ElderFields(
                keyPrefix: 'setup.elder.$i',
                name: e.name,
                relation: e.relation,
                year: e.birthYear,
                consentMode: e.consentMode,
                askConsent: true,
                onRelation: (r) {
                  e.relation = r;
                  onChanged();
                },
                onYear: (y) {
                  e.birthYear = y;
                  onChanged();
                },
                onConsent: (v) {
                  e.consentMode = v;
                  onChanged();
                },
                onChanged: onChanged,
              ),
            ),
          ),
        for (final (i, k) in kids.indexed)
          Card(
            margin: const EdgeInsets.only(bottom: HallySpace.sm + 4),
            child: Padding(
              padding: const EdgeInsets.all(HallySpace.md - 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(shape: BoxShape.circle, color: childColor(k.color)),
                      ),
                      const SizedBox(width: HallySpace.sm + 2),
                      Expanded(
                        child: TextField(
                          key: Key('setup.kidName.$i'),
                          controller: k.name,
                          maxLength: 40,
                          textCapitalization: TextCapitalization.words,
                          onChanged: (_) => onChanged(),
                          decoration: InputDecoration(hintText: l10n.setupKidName, counterText: ''),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: HallySpace.sm),
                  Text(l10n.setupKidYear, style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                  const SizedBox(height: 6),
                  SizedBox(
                    height: 40,
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(children: [
                        for (var y = year; y >= year - 17; y--)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              key: Key('setup.kidYear.$i.$y'),
                              label: Text(k.birthYear == y ? l10n.setupKidYearAge(y, year - y) : '$y'),
                              selected: k.birthYear == y,
                              onSelected: (on) {
                                k.birthYear = on ? y : null;
                                onChanged();
                              },
                            ),
                          ),
                      ]),
                    ),
                  ),
                ],
              ),
            ),
          ),
        Row(children: [
          if (kids.isNotEmpty)
            Expanded(
              child: OutlinedButton.icon(
                key: const Key('setup.addKid'),
                onPressed: kids.length >= 8 ? null : onAddKid,
                icon: const Icon(HallyIcons.plus),
                label: Text(onlyKids ? l10n.setupKidAdd : l10n.setupAddKidShort),
              ),
            ),
          if (kids.isNotEmpty && elders.isNotEmpty) const SizedBox(width: HallySpace.sm),
          if (elders.isNotEmpty)
            Expanded(
              child: OutlinedButton.icon(
                key: const Key('setup.addElder'),
                onPressed: elders.length >= 4 ? null : onAddElder,
                icon: const Icon(HallyIcons.plus),
                label: Text(l10n.elderAddShort),
              ),
            ),
        ]),
        const SizedBox(height: HallySpace.md),
        if (onlyKids)
          Text(l10n.setupKidsNone, textAlign: TextAlign.center, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        const SizedBox(height: HallySpace.lg),
      ],
    );
  }
}

class _FocusStep extends StatelessWidget {
  const _FocusStep(
      {required this.selected,
      required this.hint,
      required this.onToggle,
      this.kids = true,
      this.elders = false,
      this.kidName,
      this.elderName});

  final List<FocusArea> selected;
  final String? hint;
  final ValueChanged<FocusArea> onToggle;

  /// Which groups to show: child areas, relative areas; shared areas always.
  final bool kids;
  final bool elders;

  /// Names for the group titles ("Ela için", "Annem için"); null uses "Çocuklar için" / "Yakınım için".
  final String? kidName;
  final String? elderName;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: HallySpace.md + 4),
      children: [
        _StepTitle(title: l10n.setupFocusTitle, body: l10n.setupFocusTodayCap),
        _AlwaysOn(),
        if (hint != null)
          Container(
            margin: const EdgeInsets.only(bottom: HallySpace.sm + 4),
            padding: const EdgeInsets.symmetric(horizontal: HallySpace.sm + 4, vertical: HallySpace.sm + 2),
            decoration:
                BoxDecoration(color: HallyColors.softOf(HallyModule.assistant, brightness), borderRadius: BorderRadius.circular(HallyRadius.md)),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(HallyIcons.sparkle, size: 20, color: HallyColors.readableOn(HallyModule.assistant, brightness)),
                const SizedBox(width: HallySpace.sm),
                Expanded(child: Text(hint!, style: theme.textTheme.bodyMedium)),
              ],
            ),
          ),
        if (!elders)
          // Görevler is always on Today (see [_AlwaysOn]), so it is not a choice here.
          _grid([...FocusArea.childAreas, ...FocusArea.sharedAreas.skip(1)])
        else ...[
          _group(theme, elderName == null ? l10n.focusGroupElders : l10n.focusGroupFor(elderName!), FocusArea.elderAreas),
          if (kids) _group(theme, kidName == null ? l10n.focusGroupKids : l10n.focusGroupFor(kidName!), FocusArea.childAreas),
          _group(theme, l10n.focusGroupAll, FocusArea.sharedAreas.skip(1).toList()),
        ],
        const SizedBox(height: HallySpace.lg),
      ],
    );
  }
}

/// "Her zaman Bugün'de": tasks, the calendar and approvals need no choosing.
class _AlwaysOn extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    return Container(
      key: const Key('setup.alwaysOn'),
      margin: const EdgeInsets.only(bottom: HallySpace.sm + 4),
      padding: const EdgeInsets.symmetric(horizontal: HallySpace.sm + 4, vertical: HallySpace.sm + 2),
      decoration: BoxDecoration(color: b == Brightness.dark ? HallyColors.surfaceAltDark : HallyColors.selected, borderRadius: BorderRadius.circular(HallyRadius.md)),
      child: Row(
        children: [
          Icon(HallyIcons.lock, size: 18, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: HallySpace.sm),
          Expanded(child: Text(l10n.setupAlwaysOn, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600))),
        ],
      ),
    );
  }
}

extension on _FocusStep {
  Widget _grid(List<FocusArea> areas) => GridView.count(
        crossAxisCount: 3,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 9,
        crossAxisSpacing: 9,
        childAspectRatio: 0.92,
        children: [
          for (final a in areas) _AreaTile(key: Key('setup.area.${a.id}'), area: a, selected: selected.contains(a), onTap: () => onToggle(a)),
        ],
      );

  Widget _group(ThemeData theme, String title, List<FocusArea> areas) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: HallySpace.sm, bottom: HallySpace.sm - 2),
            child: Text(title, style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700, color: theme.colorScheme.onSurfaceVariant)),
          ),
          _grid(areas),
        ],
      );
}

class _AreaTile extends StatelessWidget {
  const _AreaTile({super.key, required this.area, required this.selected, required this.onTap});

  final FocusArea area;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final primary = theme.colorScheme.primary;
    return Semantics(
      selected: selected,
      button: true,
      child: HallyPressable(
        onTap: onTap,
        child: AnimatedContainer(
          duration: HallyMotion.fast,
          padding: const EdgeInsets.fromLTRB(6, 12, 6, 8),
          decoration: BoxDecoration(
            color: selected ? HallyColors.softOf(area.color, brightness) : theme.colorScheme.surface,
            borderRadius: BorderRadius.circular(HallyRadius.lg),
            border: Border.all(color: selected ? primary : theme.colorScheme.outlineVariant, width: selected ? 2 : 1),
          ),
          child: Stack(
            children: [
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  FocusAreaIcon(area: area, size: 28),
                  const SizedBox(height: 6),
                  Text(
                    area.label(l10n),
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700, height: 1.2),
                  ),
                ],
              ),
              if (selected)
                Positioned(
                  right: 0,
                  top: 0,
                  child: Container(
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(color: primary, shape: BoxShape.circle),
                    child: Icon(HallyIcons.check, size: 14, color: theme.colorScheme.onPrimary),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PreviewStep extends ConsumerWidget {
  const _PreviewStep({required this.areas, required this.morning, required this.onMorning});

  final List<FocusArea> areas;
  final bool morning;
  final ValueChanged<bool> onMorning;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: HallySpace.md + 4),
      children: [
        _StepTitle(title: l10n.setupPreviewTitle, body: areas.isEmpty ? l10n.setupPreviewAll : l10n.setupPreviewBody),
        if (areas.isNotEmpty) ...[
          Text(l10n.focusShortcutsTitle, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: HallySpace.sm),
          FocusShortcutRow(areas: areas, familyId: null),
          const SizedBox(height: HallySpace.md),
          Card(
            margin: EdgeInsets.zero,
            child: Column(
              children: [
                for (final a in areas)
                  ListTile(
                    leading: FocusAreaIcon(area: a, size: 22),
                    title: Text(a.label(l10n)),
                    subtitle:
                        Text(a.shortcutsFor(hasCaregiver: ref.watch(familyHasCaregiverProvider)).map((s) => shortcutLabel(l10n, s.key)).join(' · ')),
                  ),
              ],
            ),
          ),
        ],
        const SizedBox(height: HallySpace.md),
        Card(
          margin: EdgeInsets.zero,
          child: SwitchListTile(
            key: const Key('setup.morning'),
            value: morning,
            onChanged: onMorning,
            title: Text(l10n.setupMorningTitle),
            subtitle: Text(l10n.setupMorningBody),
          ),
        ),
        const SizedBox(height: HallySpace.lg),
      ],
    );
  }
}

/// The shortcuts of [area] this person can use: no medicines or health card without the permission to see them.
bool _seesAnElder(WidgetRef ref) {
  final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
  return familyId != null && (ref.watch(familyProvider(familyId)).value?.elders.isNotEmpty ?? false);
}

/// Screens only parents can use: a caregiver or relative would open them only to be refused by the server.
const parentOnlyShortcuts = {'familyGoal', 'activities', 'expenses', 'balance'};

List<FocusShortcut> visibleShortcuts(WidgetRef ref, FocusArea area) {
  final caregiver = ref.watch(meProvider).value?.primaryFamily?.isCaregiver ?? false;
  return [
    for (final s in area.shortcutsFor(hasCaregiver: ref.watch(familyHasCaregiverProvider)))
      if ((s.key != 'medications' || ref.watch(canSeeMedicinesProvider)) &&
          ((s.key != 'healthCard' && s.key != 'measurements') || ref.watch(canSeeHealthProvider)) &&
          !(caregiver && parentOnlyShortcuts.contains(s.key)) &&
          // "Yakınım" for a caregiver who looks after no relative would only say "Yakınını ekle".
          !(caregiver && s.key == 'elderProfile' && !_seesAnElder(ref)))
        s
  ];
}

/// "Senin kısayolların": the chosen areas' screens as pastel buttons. [familyId] null = preview (not tappable).
class FocusShortcutRow extends ConsumerWidget {
  const FocusShortcutRow({super.key, required this.areas, required this.familyId});

  final List<FocusArea> areas;
  final String? familyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final items = [
      for (final a in areas)
        for (final s in visibleShortcuts(ref, a)) (a, s)
    ];
    return SizedBox(
      height: 72 + textGrowth(context, 20),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: items.length,
        separatorBuilder: (_, __) => const SizedBox(width: HallySpace.sm),
        itemBuilder: (context, i) {
          final (a, s) = items[i];
          final id = familyId;
          return HallyPressable(
            key: Key('focus.shortcut.${s.key}'),
            onTap: id == null ? null : () => context.push(s.routeFor(id)),
            child: Container(
              constraints: const BoxConstraints(minWidth: 88),
              padding: const EdgeInsets.symmetric(horizontal: HallySpace.sm + 4, vertical: HallySpace.sm + 2),
              decoration: BoxDecoration(color: HallyColors.softOf(a.color, brightness), borderRadius: BorderRadius.circular(HallyRadius.md)),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(s.icon, size: 22, color: HallyColors.readableOn(a.color, brightness)),
                  const SizedBox(height: 4),
                  Text(shortcutLabel(l10n, s.key), style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
