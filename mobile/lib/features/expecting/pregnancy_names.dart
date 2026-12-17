import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:dio/dio.dart' show Response;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/design/icons.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../billing/billing_repository.dart';
import '../billing/paywall_screen.dart' show openPaywallIfLimited;
import '../family/family_repository.dart';
import '../privacy/ai_consent.dart';
import 'pregnancy.dart';
import 'pregnancy_screens.dart' show pregnancyErrorText;

// ---------------------------------------------------------------------------------------------------------------
// The name list (ships with the app)
// ---------------------------------------------------------------------------------------------------------------

enum BabyNameSex { girl, boy, both }

/// One name of `assets/pregnancy/names.json`. Meanings are short general notes, not a dictionary.
class BabyNameEntry {
  const BabyNameEntry({required this.name, required this.sex, required this.origin, this.popular = false, this.meanings = const {}});

  factory BabyNameEntry.fromJson(Map<String, dynamic> j) => BabyNameEntry(
        name: j['n'] as String,
        sex: switch (j['s']) { 'f' => BabyNameSex.girl, 'm' => BabyNameSex.boy, _ => BabyNameSex.both },
        origin: j['o'] as String? ?? 'other',
        popular: j['p'] == 1,
        meanings: {for (final e in ((j['m'] as Map?) ?? const {}).entries) e.key as String: e.value as String},
      );

  final String name;
  final BabyNameSex sex;

  /// tr, ar, fa, he, el, la or other.
  final String origin;

  /// Among the most given names of the last year.
  final bool popular;
  final Map<String, String> meanings;

  String? meaning(String lang) => meanings[lang] ?? meanings['en'];

  int get syllables => babyNameSyllables(name);
}

/// Vowels count syllables well enough for Turkish names.
int babyNameSyllables(String name) => max(1, RegExp('[aeıioöuüâîûAEIİOÖUÜ]').allMatches(name.replaceAll(' ', '')).length);

/// How two siblings' names sit together (twins, triplets). [tooAlike] is easy to mix up: a gentle note, never a block.
enum NameHarmony { sameInitial, sameSyllables, rhyme, tooAlike }

Set<NameHarmony> babyNameHarmony(String a, String b) {
  final fa = babyNameKey(a).split(' ').first;
  final fb = babyNameKey(b).split(' ').first;
  if (fa.isEmpty || fb.isEmpty) return const {};
  final h = <NameHarmony>{};
  if (fa == fb || (fa.length >= 3 && fb.length >= 3 && fa.substring(0, 3) == fb.substring(0, 3))) h.add(NameHarmony.tooAlike);
  if (fa[0] == fb[0]) h.add(NameHarmony.sameInitial);
  if (babyNameSyllables(fa) == babyNameSyllables(fb)) h.add(NameHarmony.sameSyllables);
  if (fa != fb && fa.length >= 2 && fb.length >= 2 && fa.substring(fa.length - 2) == fb.substring(fb.length - 2)) h.add(NameHarmony.rhyme);
  return h;
}

/// The best-sounding pairs from two shortlists: more in common first, names easy to mix up left out.
List<(String, String, Set<NameHarmony>)> babyNamePairs(List<String> mine, List<String> other, {int max = 5}) {
  final pairs = [
    for (final a in mine)
      for (final b in other)
        if (babyNameHarmony(a, b) case final h when h.isNotEmpty && !h.contains(NameHarmony.tooAlike)) (a, b, h),
  ]..sort((x, y) => y.$3.length.compareTo(x.$3.length));
  return pairs.take(max).toList();
}

/// The same key the server uses: "defne" and "Defne" are one name.
String babyNameKey(String name) => name.trim().replaceAll(RegExp(r'\s+'), ' ').replaceAll('I', 'ı').replaceAll('İ', 'i').toLowerCase();

final babyNameListProvider = FutureProvider<List<BabyNameEntry>>((ref) async {
  final raw = jsonDecode(await rootBundle.loadString('assets/pregnancy/names.json')) as Map<String, dynamic>;
  return [for (final n in raw['names'] as List) BabyNameEntry.fromJson(n as Map<String, dynamic>)];
});

// ---------------------------------------------------------------------------------------------------------------
// Server: swipes, additions, matches, the decision
// ---------------------------------------------------------------------------------------------------------------

class PregnancyNames {
  const PregnancyNames({
    required this.baby,
    this.mine = const [],
    this.added = const [],
    this.matches = const [],
    this.voters = 1,
    this.chosen,
  });

  factory PregnancyNames.fromJson(Map<String, dynamic> j) => PregnancyNames(
        baby: j['baby'] as int? ?? 0,
        mine: [for (final v in j['mine'] as List? ?? const []) ((v as Map)['name'] as String, v['liked'] as bool)],
        added: [for (final a in j['added'] as List? ?? const []) ((a as Map)['name'] as String, a['mine'] as bool)],
        matches: [for (final m in j['matches'] as List? ?? const []) m as String],
        voters: j['voters'] as int? ?? 1,
        chosen: j['chosen'] as String?,
      );

  final int baby;

  /// The signed-in person's own likes (true) and passes (false), oldest first.
  final List<(String, bool)> mine;

  /// Names the family added (name, added by me).
  final List<(String, bool)> added;
  final List<String> matches;

  /// The pregnant person and those who see everything; matches need two.
  final int voters;
  final String? chosen;

  List<String> get liked => [
        for (final (n, l) in mine)
          if (l) n
      ];
}

abstract class PregnancyNamesRepository {
  Future<PregnancyNames> get(String familyId, String pregnancyId, int baby);
  Future<PregnancyNames> vote(String familyId, String pregnancyId, int baby, String name, {required bool liked});
  Future<PregnancyNames> undo(String familyId, String pregnancyId, int baby, String name);
  Future<PregnancyNames> add(String familyId, String pregnancyId, int baby, String name);
  Future<PregnancyNames> removeAdded(String familyId, String pregnancyId, int baby, String name);
  Future<PregnancyNames> choose(String familyId, String pregnancyId, int baby, String? name, {bool showAsNickname = false});

  /// "Benzer isimler" (Plus): a few names like the ones the caller liked, meanings in [lang].
  Future<List<BabyNameEntry>> ideas(String familyId, String pregnancyId, int baby, {BabyNameSex? sex, required String lang});
}

class ApiPregnancyNamesRepository implements PregnancyNamesRepository {
  ApiPregnancyNamesRepository(this._api);

  final ApiClient _api;

  String _base(String f, String p) => '/api/v1/families/$f/pregnancies/$p/names';

  Future<PregnancyNames> _call(Future<Response<Map<String, dynamic>>> Function() fn) async {
    try {
      return PregnancyNames.fromJson((await fn()).data!);
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }

  @override
  Future<PregnancyNames> get(String f, String p, int baby) => _call(() => _api.dio.get(_base(f, p), queryParameters: {'baby': baby}));

  @override
  Future<PregnancyNames> vote(String f, String p, int baby, String name, {required bool liked}) =>
      _call(() => _api.dio.post('${_base(f, p)}/votes', data: {'baby': baby, 'name': name, 'liked': liked}));

  @override
  Future<PregnancyNames> undo(String f, String p, int baby, String name) =>
      _call(() => _api.dio.delete('${_base(f, p)}/votes', queryParameters: {'baby': baby, 'name': name}));

  @override
  Future<PregnancyNames> add(String f, String p, int baby, String name) =>
      _call(() => _api.dio.post('${_base(f, p)}/added', data: {'baby': baby, 'name': name}));

  @override
  Future<PregnancyNames> removeAdded(String f, String p, int baby, String name) =>
      _call(() => _api.dio.delete('${_base(f, p)}/added', queryParameters: {'baby': baby, 'name': name}));

  @override
  Future<PregnancyNames> choose(String f, String p, int baby, String? name, {bool showAsNickname = false}) =>
      _call(() => _api.dio.put('${_base(f, p)}/chosen', data: {'baby': baby, 'name': name, 'showAsNickname': showAsNickname}));

  @override
  Future<List<BabyNameEntry>> ideas(String f, String p, int baby, {BabyNameSex? sex, required String lang}) async {
    try {
      final res = await _api.dio.post<Map<String, dynamic>>('${_base(f, p)}/ideas', data: {
        'baby': baby,
        'sex': switch (sex) { BabyNameSex.girl => 'girl', BabyNameSex.boy => 'boy', _ => null },
      });
      return [
        for (final n in res.data!['names'] as List)
          BabyNameEntry(
            name: (n as Map)['name'] as String,
            sex: sex ?? BabyNameSex.both,
            origin: 'ai',
            meanings: {if (n['meaning'] case final String m) lang: m},
          ),
      ];
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }
}

final pregnancyNamesRepositoryProvider = Provider<PregnancyNamesRepository>((ref) => ApiPregnancyNamesRepository(ref.watch(apiClientProvider)));

typedef PregnancyNamesKey = ({String familyId, String pregnancyId, int baby});

final pregnancyNamesProvider = FutureProvider.autoDispose
    .family<PregnancyNames, PregnancyNamesKey>((ref, k) => ref.watch(pregnancyNamesRepositoryProvider).get(k.familyId, k.pregnancyId, k.baby));

// ---------------------------------------------------------------------------------------------------------------
// Filters
// ---------------------------------------------------------------------------------------------------------------

class BabyNameFilter {
  const BabyNameFilter({
    this.sex,
    this.origins = const {},
    this.syllables,
    this.initial,
    this.hidePopular = false,
    this.hideFamily = true,
  });

  /// null = "Henüz bilmiyoruz" (all).
  final BabyNameSex? sex;
  final Set<String> origins;

  /// 1, 2 or 3 (= 3 and more); null = any.
  final int? syllables;
  final String? initial;
  final bool hidePopular;
  final bool hideFamily;

  bool get active => sex != null || origins.isNotEmpty || syllables != null || initial != null || hidePopular;

  BabyNameFilter copy({
    BabyNameSex? Function()? sex,
    Set<String>? origins,
    int? Function()? syllables,
    String? Function()? initial,
    bool? hidePopular,
    bool? hideFamily,
  }) =>
      BabyNameFilter(
        sex: sex != null ? sex() : this.sex,
        origins: origins ?? this.origins,
        syllables: syllables != null ? syllables() : this.syllables,
        initial: initial != null ? initial() : this.initial,
        hidePopular: hidePopular ?? this.hidePopular,
        hideFamily: hideFamily ?? this.hideFamily,
      );

  bool allows(BabyNameEntry e, Set<String> familyKeys) {
    if (sex != null && e.sex != sex && e.sex != BabyNameSex.both) return false;
    if (origins.isNotEmpty && !origins.contains(e.origin)) return false;
    if (syllables case final s? when s < 3 ? e.syllables != s : e.syllables < 3) return false;
    if (initial case final i? when !babyNameKey(e.name).startsWith(babyNameKey(i))) return false;
    if (hidePopular && e.popular) return false;
    if (hideFamily && familyKeys.contains(babyNameKey(e.name.split(' ').first))) return false;
    return true;
  }
}

/// The cards still to swipe: the family's own additions first, then the list in an order that stays the same for this
/// pregnancy (so a card does not jump around between visits). Names this person already swiped never come back.
List<BabyNameEntry> babyNameDeck({
  required List<BabyNameEntry> all,
  required PregnancyNames names,
  required BabyNameFilter filter,
  required Set<String> familyKeys,
  required String seed,
}) {
  final swiped = {for (final (n, _) in names.mine) babyNameKey(n)};
  final known = {for (final e in all) babyNameKey(e.name): e};
  final added = [
    for (final (n, _) in names.added)
      if (!swiped.contains(babyNameKey(n))) known[babyNameKey(n)] ?? BabyNameEntry(name: n, sex: BabyNameSex.both, origin: 'family'),
  ];
  final addedKeys = {for (final a in added) babyNameKey(a.name)};
  final rest = [
    for (final e in all)
      if (!swiped.contains(babyNameKey(e.name)) && !addedKeys.contains(babyNameKey(e.name)) && filter.allows(e, familyKeys)) e,
  ]..shuffle(Random(seed.hashCode));
  return [...added, ...rest];
}

// ---------------------------------------------------------------------------------------------------------------
// Screen
// ---------------------------------------------------------------------------------------------------------------

/// `/pregnancy/:id/names`.
class PregnancyNamesRoute extends ConsumerWidget {
  const PregnancyNamesRoute({super.key, required this.pregnancyId});

  final String pregnancyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());
    return PregnancyNamesScreen(familyId: familyId, pregnancyId: pregnancyId);
  }
}

/// "İsim bulalım": swipe names on your own phone. Nobody sees your likes or passes; names you both like become matches,
/// and from the matches you decide (the name can stay a surprise until the birth).
class PregnancyNamesScreen extends ConsumerStatefulWidget {
  const PregnancyNamesScreen({super.key, required this.familyId, required this.pregnancyId});

  final String familyId;
  final String pregnancyId;

  @override
  ConsumerState<PregnancyNamesScreen> createState() => _PregnancyNamesScreenState();
}

class _PregnancyNamesScreenState extends ConsumerState<PregnancyNamesScreen> {
  int _baby = 0;
  BabyNameFilter _filter = const BabyNameFilter();
  final _undo = <String>[];

  /// Swiped here but maybe not reloaded yet: off the deck at once, so a dismissed card never shows again.
  final _swiped = <String>{};

  /// "Benzer isimler" for this visit (not stored): shown on top of the cards until swiped.
  var _ideas = <BabyNameEntry>[];
  var _thinking = false;
  var _busy = false;

  PregnancyNamesKey get _key => (familyId: widget.familyId, pregnancyId: widget.pregnancyId, baby: _baby);

  Future<bool> _run(Future<PregnancyNames> Function(PregnancyNamesRepository r) fn) async {
    if (_busy) return false;
    setState(() => _busy = true);
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await fn(ref.read(pregnancyNamesRepositoryProvider));
      ref.invalidate(pregnancyNamesProvider(_key));
      await ref.read(pregnancyNamesProvider(_key).future);
      return true;
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(pregnancyErrorText(l10n, e))));
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _vote(String name, bool liked) async {
    HapticFeedback.selectionClick();
    _undo.add(name);
    setState(() => _swiped.add(babyNameKey(name)));
    final ok = await _run((r) => r.vote(widget.familyId, widget.pregnancyId, _baby, name, liked: liked));
    if (!ok && mounted) {
      _undo.remove(name);
      setState(() => _swiped.remove(babyNameKey(name)));
    }
  }

  Future<void> _findIdeas() async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final lang = Localizations.localeOf(context).languageCode;
    if (!await ensureAiConsent(context, ref) || !mounted) return;
    setState(() => _thinking = true);
    try {
      final ideas = await ref.read(pregnancyNamesRepositoryProvider).ideas(widget.familyId, widget.pregnancyId, _baby, sex: _filter.sex, lang: lang);
      if (!mounted) return;
      setState(() => _ideas = ideas);
      if (ideas.isEmpty) messenger.showSnackBar(SnackBar(content: Text(l10n.namesIdeasNone)));
    } catch (e) {
      if (mounted && !openPaywallIfLimited(context, e)) messenger.showSnackBar(SnackBar(content: Text(pregnancyErrorText(l10n, e))));
    } finally {
      if (mounted) setState(() => _thinking = false);
    }
  }

  Future<void> _addOwn() async {
    final l10n = AppLocalizations.of(context);
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(l10n.namesAddTitle),
        content: TextField(
          key: const Key('names.addField'),
          controller: controller,
          autofocus: true,
          maxLength: 30,
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(hintText: l10n.namesAddHint),
          onSubmitted: (v) => Navigator.pop(c, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text(l10n.cancel)),
          FilledButton(key: const Key('names.addSave'), onPressed: () => Navigator.pop(c, controller.text), child: Text(l10n.namesAddSave)),
        ],
      ),
    );
    if (name == null || name.trim().length < 2) return;
    await _run((r) => r.add(widget.familyId, widget.pregnancyId, _baby, name.trim()));
  }

  Future<void> _decide(String name) async {
    final l10n = AppLocalizations.of(context);
    final show = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(HallySpace.md, 0, HallySpace.md, HallySpace.md),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(l10n.namesDecideTitle(name), style: Theme.of(c).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            Text(l10n.namesDecideBody, style: Theme.of(c).textTheme.bodyMedium?.copyWith(color: Theme.of(c).colorScheme.onSurfaceVariant)),
            const SizedBox(height: HallySpace.md),
            FilledButton(key: const Key('names.decideShow'), onPressed: () => Navigator.pop(c, true), child: Text(l10n.namesDecideShow)),
            const SizedBox(height: HallySpace.sm),
            OutlinedButton(key: const Key('names.decideSurprise'), onPressed: () => Navigator.pop(c, false), child: Text(l10n.namesDecideSurprise)),
          ]),
        ),
      ),
    );
    if (show == null) return;
    await _run((r) => r.choose(widget.familyId, widget.pregnancyId, _baby, name, showAsNickname: show));
    ref.invalidate(pregnanciesProvider(widget.familyId));
  }

  Future<void> _duel(List<String> matches) async {
    final winner = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => _NameDuel(names: matches)));
    if (winner != null && mounted) await _decide(winner);
  }

  Future<void> _openFilters(List<BabyNameEntry> all) async {
    final f = await showModalBottomSheet<BabyNameFilter>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _FilterSheet(filter: _filter, origins: {for (final e in all) e.origin}),
    );
    if (f != null) setState(() => _filter = f);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final lang = Localizations.localeOf(context).languageCode;
    final p = (ref.watch(pregnanciesProvider(widget.familyId)).value ?? const <Pregnancy>[]).where((x) => x.id == widget.pregnancyId).firstOrNull;
    final all = ref.watch(babyNameListProvider).value;
    final async = ref.watch(pregnancyNamesProvider(_key));
    final names = async.value;
    final family = ref.watch(familyProvider(widget.familyId)).value;
    final familyKeys = {
      for (final m in family?.members ?? const <FamilyMember>[]) babyNameKey(m.displayName.split(' ').first),
      for (final c in family?.all ?? const <ChildProfile>[]) babyNameKey(c.firstName.split(' ').first),
    };
    final mute = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final deck = all == null || names == null
        ? const <BabyNameEntry>[]
        : [
            ..._ideas,
            ...babyNameDeck(all: all, names: names, filter: _filter, familyKeys: familyKeys, seed: '${widget.pregnancyId}:$_baby')
                .where((e) => !_ideas.any((i) => babyNameKey(i.name) == babyNameKey(e.name))),
          ].where((e) => !_swiped.contains(babyNameKey(e.name)) && !names.mine.any((v) => babyNameKey(v.$1) == babyNameKey(e.name))).toList();
    final plus = ref.watch(planLimitsProvider)?.nameIdeas ?? true;
    // Twins and more: the other babies' decided name (for the card) and shortlist (for the pairs).
    final others = <(String, PregnancyNames)>[
      if (p != null && p.multiple)
        for (var j = 0; j < p.babyCount; j++)
          if (j != _baby)
            if (ref.watch(pregnancyNamesProvider((familyId: widget.familyId, pregnancyId: widget.pregnancyId, baby: j))).value case final o?)
              (p.nicknameOf(j) ?? l10n.namesBabyN(j + 1), o),
    ];
    // Brothers and sisters already in the family (not relatives): their names are fixed, so they only get the notes.
    final kids = [
      for (final c in family?.children ?? const <ChildProfile>[])
        if (c.kind == 'Child' && c.firstName.trim().isNotEmpty) c.firstName.trim().split(' ').first,
    ];
    final together = (names?.voters ?? 1) > 1;
    final shortlist = together ? names?.matches ?? const <String>[] : names?.liked ?? const <String>[];
    final kidPairs = babyNamePairs(shortlist, kids);

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.namesTitle),
        actions: [
          IconButton(
            key: const Key('names.filters'),
            tooltip: l10n.namesFilters,
            onPressed: all == null ? null : () => _openFilters(all),
            icon: Badge(isLabelVisible: _filter.active, smallSize: 8, child: const Icon(HallyIcons.slidersHorizontal)),
          ),
        ],
      ),
      body: names == null || all == null
          ? (async.hasError
              ? Center(child: Padding(padding: const EdgeInsets.all(HallySpace.lg), child: Text(pregnancyErrorText(l10n, async.error!))))
              : const HallyLoading())
          : ListView(
              key: const Key('names'),
              padding: const EdgeInsets.fromLTRB(HallySpace.md, 0, HallySpace.md, 48),
              children: [
                if (p != null && p.multiple) ...[
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(children: [
                      for (var i = 0; i < p.babyCount; i++)
                        Padding(
                          padding: const EdgeInsets.only(right: HallySpace.sm),
                          child: ChoiceChip(
                            key: Key('names.baby.$i'),
                            label: Text(p.nicknameOf(i) ?? l10n.namesBabyN(i + 1)),
                            selected: _baby == i,
                            onSelected: (_) => setState(() {
                              _baby = i;
                              _undo.clear();
                              _swiped.clear();
                              _ideas = [];
                            }),
                          ),
                        ),
                    ]),
                  ),
                  const SizedBox(height: HallySpace.sm),
                ],
                Text(together ? l10n.namesPrivateNote : l10n.namesAloneNote, key: const Key('names.note'), style: mute),
                const SizedBox(height: HallySpace.md),
                if (names.chosen case final chosen?) ...[
                  _ChosenBanner(name: chosen, onChange: () => _run((r) => r.choose(widget.familyId, widget.pregnancyId, _baby, null))),
                  const SizedBox(height: HallySpace.md),
                ],
                if (deck.isEmpty)
                  HallyEmptyState(
                    icon: HallyIcons.sparkle,
                    title: l10n.namesDeckEmptyTitle,
                    body: _filter.active ? l10n.namesDeckEmptyFiltered : l10n.namesDeckEmptyBody,
                  )
                else
                  _NameCard(
                    key: ValueKey('names.card.${deck.first.name}'),
                    entry: deck.first,
                    lang: lang,
                    onVote: (liked) => _vote(deck.first.name, liked),
                  ),
                for (final (who, o) in others)
                  if (deck.isNotEmpty && o.chosen != null) _HarmonyLine(name: deck.first.name, sibling: who, siblingName: o.chosen!),
                for (final kid in kids)
                  if (deck.isNotEmpty) _HarmonyLine(name: deck.first.name, sibling: kid, siblingName: kid, born: true),
                const SizedBox(height: HallySpace.md),
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  _RoundButton(
                    key: const Key('names.pass'),
                    icon: HallyIcons.x,
                    color: HallyColors.mist,
                    label: l10n.namesPass,
                    onTap: deck.isEmpty || _busy ? null : () => _vote(deck.first.name, false),
                  ),
                  const SizedBox(width: HallySpace.lg),
                  _RoundButton(
                    key: const Key('names.undo'),
                    icon: HallyIcons.arrowCounterClockwise,
                    color: HallyColors.butter,
                    label: l10n.namesUndo,
                    small: true,
                    onTap: _undo.isEmpty || _busy
                        ? null
                        : () {
                            final last = _undo.removeLast();
                            _run((r) => r.undo(widget.familyId, widget.pregnancyId, _baby, last)).then((ok) {
                              if (ok && mounted) setState(() => _swiped.remove(babyNameKey(last)));
                            });
                          },
                  ),
                  const SizedBox(width: HallySpace.lg),
                  _RoundButton(
                    key: const Key('names.like'),
                    icon: HallyIcons.heart,
                    color: HallyColors.cherry,
                    label: l10n.namesLike,
                    onTap: deck.isEmpty || _busy ? null : () => _vote(deck.first.name, true),
                  ),
                ]),
                const SizedBox(height: HallySpace.sm),
                if (names.liked.isNotEmpty)
                  Center(
                    child: TextButton.icon(
                      key: const Key('names.ideas'),
                      onPressed: _busy || _thinking ? null : _findIdeas,
                      icon: _thinking
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(HallyIcons.sparkle, size: 18),
                      label: Row(mainAxisSize: MainAxisSize.min, children: [
                        Flexible(child: Text(l10n.namesIdeas)),
                        if (!plus) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: HallyColors.softOf(HallyColors.cherry, theme.brightness),
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Text(l10n.planColPlus, style: theme.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w800)),
                          ),
                        ],
                      ]),
                    ),
                  ),
                Center(
                  child: TextButton.icon(
                    key: const Key('names.add'),
                    onPressed: _busy ? null : _addOwn,
                    icon: const Icon(HallyIcons.plus, size: 18),
                    label: Text(l10n.namesAddOwn),
                  ),
                ),
                const SizedBox(height: HallySpace.md),
                HallySectionHeader(
                  title: together ? l10n.namesMatches : l10n.namesLiked,
                  color: HallyModule.kids,
                  count: shortlist.length,
                ),
                if (shortlist.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: HallySpace.sm),
                    child: Text(together ? l10n.namesMatchesEmpty : l10n.namesLikedEmpty, key: const Key('names.shortlistEmpty'), style: mute),
                  )
                else ...[
                  Card(
                    margin: EdgeInsets.zero,
                    child: Column(children: [
                      for (final (i, n) in shortlist.indexed) ...[
                        if (i > 0) const Divider(height: 1, indent: HallySpace.md, endIndent: HallySpace.md),
                        ListTile(
                          key: Key('names.match.$n'),
                          leading: Icon(together ? HallyIcons.sparkle : HallyIcons.heart,
                              color: HallyColors.readableOn(together ? HallyModule.kids : HallyColors.cherry, theme.brightness)),
                          title: Text(n, style: const TextStyle(fontWeight: FontWeight.w700)),
                          subtitle: _meaningOf(all, n, lang) == null ? null : Text(_meaningOf(all, n, lang)!),
                          trailing:
                              TextButton(key: Key('names.decide.$n'), onPressed: _busy ? null : () => _decide(n), child: Text(l10n.namesDecide)),
                        ),
                      ],
                    ]),
                  ),
                  if (shortlist.length >= 2) ...[
                    const SizedBox(height: HallySpace.sm),
                    OutlinedButton.icon(
                      key: const Key('names.duel'),
                      onPressed: _busy ? null : () => _duel(shortlist),
                      icon: const Icon(HallyIcons.sparkle, size: 18),
                      label: Text(l10n.namesDuel),
                    ),
                  ],
                ],
                for (final (who, o) in others) ...[
                  const SizedBox(height: HallySpace.lg),
                  _PairsSection(
                    baby: p?.nicknameOf(_baby) ?? l10n.namesBabyN(_baby + 1),
                    sibling: who,
                    pairs: babyNamePairs(shortlist, _siblingShortlist(o)),
                  ),
                ],
                if (kidPairs.isNotEmpty) ...[
                  const SizedBox(height: HallySpace.lg),
                  _PairsSection(baby: '', sibling: kids.join(', '), pairs: kidPairs, born: true),
                ],
                const SizedBox(height: HallySpace.md),
                Text(l10n.namesMeaningNote, style: mute),
              ],
            ),
    );
  }

  /// The sibling's names to pair with: the decision if there is one, else their matches (or my own likes when alone).
  static List<String> _siblingShortlist(PregnancyNames o) {
    if (o.chosen case final c?) return [c];
    return o.voters > 1 ? o.matches : o.liked;
  }

  static String? _meaningOf(List<BabyNameEntry> all, String name, String lang) =>
      all.where((e) => babyNameKey(e.name) == babyNameKey(name)).firstOrNull?.meaning(lang);
}

List<String> _harmonyWords(AppLocalizations l10n, Set<NameHarmony> h) => [
      if (h.contains(NameHarmony.sameInitial)) l10n.namesHarmonyInitial,
      if (h.contains(NameHarmony.sameSyllables)) l10n.namesHarmonySyllables,
      if (h.contains(NameHarmony.rhyme)) l10n.namesHarmonyRhyme,
    ];

/// Under the card for twins: how this name sits next to the sibling's decided name.
class _HarmonyLine extends StatelessWidget {
  const _HarmonyLine({required this.name, required this.sibling, required this.siblingName, this.born = false});

  final String name;
  final String sibling;
  final String siblingName;

  /// An older brother or sister already in the family: their own name, nothing to decide.
  final bool born;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final h = babyNameHarmony(name, siblingName);
    final alike = h.contains(NameHarmony.tooAlike);
    final words = _harmonyWords(l10n, h);
    if (!alike && words.isEmpty) return const SizedBox.shrink();
    final color = alike ? HallyColors.error : HallyModule.kids;
    return Padding(
      key: Key(born ? 'names.harmony.kid.$sibling' : 'names.harmony.$sibling'),
      padding: const EdgeInsets.only(top: HallySpace.sm),
      child: Row(children: [
        Icon(alike ? HallyIcons.info : HallyIcons.sparkle, size: 18, color: HallyColors.readableOn(color, theme.brightness)),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            alike
                ? (born ? l10n.namesHarmonyTooAlikeKid(siblingName) : l10n.namesHarmonyTooAlike(sibling, siblingName))
                : '${born ? l10n.namesHarmonyWithKid(siblingName) : l10n.namesHarmonyWith(sibling, siblingName)} · ${words.join(' · ')}',
            style: theme.textTheme.bodySmall?.copyWith(color: alike ? HallyColors.readableOn(HallyColors.error, theme.brightness) : null),
          ),
        ),
      ]),
    );
  }
}

/// Twins: the pairs from both shortlists that sound best together.
class _PairsSection extends StatelessWidget {
  const _PairsSection({required this.baby, required this.sibling, required this.pairs, this.born = false});

  final String baby;
  final String sibling;
  final List<(String, String, Set<NameHarmony>)> pairs;

  /// With brothers and sisters already born: "Defne ve Ela".
  final bool born;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Column(key: Key(born ? 'names.pairs.kids' : 'names.pairs.$sibling'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      HallySectionHeader(title: born ? l10n.namesHarmonyKidsTitle : l10n.namesHarmonyTitle, color: HallyModule.kids, count: pairs.length),
      if (pairs.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: HallySpace.sm),
          child: Text(l10n.namesHarmonyEmpty(sibling), style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        )
      else
        Card(
          margin: EdgeInsets.zero,
          child: Column(children: [
            for (final (i, (a, b, h)) in pairs.indexed) ...[
              if (i > 0) const Divider(height: 1, indent: HallySpace.md, endIndent: HallySpace.md),
              ListTile(
                key: Key('names.pair.$a.$b'),
                title: Text(born ? l10n.namesHarmonyKidPair(a, b) : l10n.namesHarmonyPair(baby, a, sibling, b),
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(_harmonyWords(l10n, h).join(' · ')),
              ),
            ],
          ]),
        ),
    ]);
  }
}

class _ChosenBanner extends StatelessWidget {
  const _ChosenBanner({required this.name, required this.onChange});

  final String name;
  final VoidCallback onChange;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Container(
      key: const Key('names.chosen'),
      padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.xs, HallySpace.sm),
      decoration: BoxDecoration(color: HallyColors.softOf(HallyColors.sage, theme.brightness), borderRadius: BorderRadius.circular(HallyRadius.lg)),
      child: Row(children: [
        Icon(HallyIcons.check, color: HallyColors.readableOn(HallyColors.sage, theme.brightness)),
        const SizedBox(width: HallySpace.sm),
        Expanded(child: Text(l10n.namesChosen(name), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
        TextButton(key: const Key('names.chosenChange'), onPressed: onChange, child: Text(l10n.namesChosenChange)),
      ]),
    );
  }
}

/// The card on top of the deck: swipe right to like, left to pass (or use the buttons below).
class _NameCard extends StatelessWidget {
  const _NameCard({super.key, required this.entry, required this.lang, required this.onVote});

  final BabyNameEntry entry;
  final String lang;
  final ValueChanged<bool> onVote;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final tint = switch (entry.sex) {
      BabyNameSex.girl => HallyColors.rose,
      BabyNameSex.boy => HallyColors.sky,
      BabyNameSex.both => HallyColors.lavender,
    };
    final meaning = entry.meaning(lang);
    final origin = _originLabel(l10n, entry.origin);
    return Dismissible(
      key: ValueKey('swipe.${entry.name}'),
      onDismissed: (d) => onVote(d == DismissDirection.startToEnd),
      background: _swipeHint(context, HallyIcons.heart, HallyColors.cherry, Alignment.centerLeft),
      secondaryBackground: _swipeHint(context, HallyIcons.x, HallyColors.mist, Alignment.centerRight),
      child: Container(
        key: const Key('names.card'),
        width: double.infinity,
        constraints: const BoxConstraints(minHeight: 260),
        padding: const EdgeInsets.all(HallySpace.lg),
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          borderRadius: BorderRadius.circular(HallyRadius.xl),
          border: Border.all(color: HallyColors.softOf(tint, b), width: 2),
          boxShadow: HallyShadows.lift(b),
        ),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(color: HallyColors.softOf(tint, b), borderRadius: BorderRadius.circular(99)),
            child: Text(
              switch (entry.sex) {
                BabyNameSex.girl => l10n.namesSexGirl,
                BabyNameSex.boy => l10n.namesSexBoy,
                BabyNameSex.both => l10n.namesSexBoth,
              },
              style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700, color: HallyColors.readableOn(tint, b)),
            ),
          ),
          const SizedBox(height: HallySpace.md),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(entry.name, key: const Key('names.cardName'), style: theme.textTheme.displaySmall?.copyWith(fontWeight: FontWeight.w800)),
          ),
          if (meaning != null) ...[
            const SizedBox(height: HallySpace.sm),
            Text(meaning, textAlign: TextAlign.center, style: theme.textTheme.titleMedium),
          ],
          const SizedBox(height: HallySpace.md),
          Text(
            [
              if (origin != null) origin,
              l10n.namesSyllables(entry.syllables),
              if (entry.popular) l10n.namesPopular,
            ].join(' · '),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ]),
      ),
    );
  }

  Widget _swipeHint(BuildContext context, IconData icon, Color color, Alignment align) => Container(
        alignment: align,
        padding: const EdgeInsets.symmetric(horizontal: HallySpace.lg),
        decoration:
            BoxDecoration(color: HallyColors.softOf(color, Theme.of(context).brightness), borderRadius: BorderRadius.circular(HallyRadius.xl)),
        child: Icon(icon, size: 36, color: HallyColors.readableOn(color, Theme.of(context).brightness)),
      );
}

String? _originLabel(AppLocalizations l10n, String origin) => switch (origin) {
      'tr' => l10n.namesOriginTr,
      'ar' => l10n.namesOriginAr,
      'fa' => l10n.namesOriginFa,
      'he' => l10n.namesOriginHe,
      'el' => l10n.namesOriginEl,
      'la' => l10n.namesOriginLa,
      'family' => l10n.namesOriginFamily,
      'ai' => l10n.namesOriginIdea,
      _ => null,
    };

class _RoundButton extends StatelessWidget {
  const _RoundButton({super.key, required this.icon, required this.color, required this.label, required this.onTap, this.small = false});

  final IconData icon;
  final Color color;
  final String label;
  final VoidCallback? onTap;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final b = Theme.of(context).brightness;
    final size = small ? 48.0 : 64.0;
    return Semantics(
      button: true,
      label: label,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Material(
          color: HallyColors.softOf(color, b),
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(
              width: size,
              height: size,
              child: Icon(icon, size: small ? 22 : 28, color: onTap == null ? Theme.of(context).disabledColor : HallyColors.readableOn(color, b)),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(label, style: Theme.of(context).textTheme.labelSmall),
      ]),
    );
  }
}

class _FilterSheet extends StatefulWidget {
  const _FilterSheet({required this.filter, required this.origins});

  final BabyNameFilter filter;
  final Set<String> origins;

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late BabyNameFilter _f = widget.filter;
  late final _initial = TextEditingController(text: widget.filter.initial ?? '');

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    Widget label(String t) => Padding(
          padding: const EdgeInsets.only(top: HallySpace.md, bottom: 6),
          child: Text(t, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
        );
    final origins = ['tr', 'ar', 'fa', 'he', 'el', 'la'].where(widget.origins.contains).toList();
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(HallySpace.md, 0, HallySpace.md, HallySpace.md + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(l10n.namesFilters, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
          label(l10n.namesFilterSex),
          Wrap(spacing: HallySpace.sm, runSpacing: HallySpace.sm, children: [
            for (final (v, t) in [(null, l10n.namesSexUnknown), (BabyNameSex.girl, l10n.namesSexGirl), (BabyNameSex.boy, l10n.namesSexBoy)])
              ChoiceChip(
                key: Key('names.filter.sex.${v?.name ?? 'any'}'),
                label: Text(t),
                selected: _f.sex == v,
                onSelected: (_) => setState(() => _f = _f.copy(sex: () => v)),
              ),
          ]),
          label(l10n.namesFilterOrigin),
          Wrap(spacing: HallySpace.sm, runSpacing: HallySpace.sm, children: [
            for (final o in origins)
              FilterChip(
                key: Key('names.filter.origin.$o'),
                label: Text(_originLabel(l10n, o) ?? o),
                selected: _f.origins.contains(o),
                onSelected: (on) => setState(() => _f = _f.copy(origins: on ? {..._f.origins, o} : ({..._f.origins}..remove(o)))),
              ),
          ]),
          label(l10n.namesFilterSyllables),
          Wrap(spacing: HallySpace.sm, children: [
            for (final s in [null, 1, 2, 3])
              ChoiceChip(
                key: Key('names.filter.syl.${s ?? 'any'}'),
                label: Text(s == null ? l10n.namesFilterAny : (s == 3 ? '3+' : '$s')),
                selected: _f.syllables == s,
                onSelected: (_) => setState(() => _f = _f.copy(syllables: () => s)),
              ),
          ]),
          label(l10n.namesFilterInitial),
          SizedBox(
            width: 120,
            child: TextField(
              key: const Key('names.filter.initial'),
              controller: _initial,
              maxLength: 1,
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(hintText: l10n.namesFilterAny, counterText: ''),
              onChanged: (v) => setState(() => _f = _f.copy(initial: () => v.trim().isEmpty ? null : v.trim())),
            ),
          ),
          const SizedBox(height: HallySpace.sm),
          SwitchListTile(
            key: const Key('names.filter.popular'),
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.namesFilterHidePopular),
            value: _f.hidePopular,
            onChanged: (v) => setState(() => _f = _f.copy(hidePopular: v)),
          ),
          SwitchListTile(
            key: const Key('names.filter.family'),
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.namesFilterHideFamily),
            subtitle: Text(l10n.namesFilterHideFamilyNote),
            value: _f.hideFamily,
            onChanged: (v) => setState(() => _f = _f.copy(hideFamily: v)),
          ),
          const SizedBox(height: HallySpace.md),
          Row(children: [
            TextButton(
              key: const Key('names.filter.clear'),
              onPressed: () => Navigator.pop(context, BabyNameFilter(hideFamily: _f.hideFamily)),
              child: Text(l10n.namesFilterClear),
            ),
            const SizedBox(width: HallySpace.sm),
            Expanded(
              child:
                  FilledButton(key: const Key('names.filter.apply'), onPressed: () => Navigator.pop(context, _f), child: Text(l10n.namesFilterApply)),
            ),
          ]),
        ]),
      ),
    );
  }
}

/// "Düello": two names side by side; the one you tap stays, the next one comes in, until one is left.
class _NameDuel extends StatefulWidget {
  const _NameDuel({required this.names});

  final List<String> names;

  @override
  State<_NameDuel> createState() => _NameDuelState();
}

class _NameDuelState extends State<_NameDuel> {
  late String _champion = widget.names.first;
  var _next = 1;

  void _pick(String name) {
    setState(() {
      _champion = name;
      _next++;
    });
    if (_next >= widget.names.length) Navigator.pop(context, _champion);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final challenger = _next < widget.names.length ? widget.names[_next] : null;
    Widget side(String name, Color color) => Expanded(
          child: HallyPressable(
            key: Key('names.duel.pick.$name'),
            onTap: () => _pick(name),
            child: Container(
              height: 180,
              alignment: Alignment.center,
              padding: const EdgeInsets.all(HallySpace.md),
              decoration: BoxDecoration(color: HallyColors.softOf(color, theme.brightness), borderRadius: BorderRadius.circular(HallyRadius.xl)),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(name, style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800)),
              ),
            ),
          ),
        );
    return Scaffold(
      appBar: AppBar(title: Text(l10n.namesDuel)),
      body: Padding(
        padding: const EdgeInsets.all(HallySpace.md),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(l10n.namesDuelNote, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          const SizedBox(height: HallySpace.lg),
          if (challenger != null)
            Row(children: [
              side(_champion, HallyColors.rose),
              const SizedBox(width: HallySpace.sm),
              Text(l10n.namesDuelOr, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(width: HallySpace.sm),
              side(challenger, HallyColors.sky),
            ]),
          const SizedBox(height: HallySpace.md),
          Text(l10n.namesDuelProgress(_next, widget.names.length - 1), textAlign: TextAlign.center, style: theme.textTheme.labelMedium),
        ]),
      ),
    );
  }
}
