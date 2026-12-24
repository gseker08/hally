import 'dart:async';
import '../../core/design/sheet_close.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/auth/auth_repository.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../family/children.dart';
import '../family/family_repository.dart';
import 'feeding_repository.dart';
import '../../core/locale/units.dart';
import '../../core/api/api_error_text.dart';
import '../../core/design/time_picker.dart';
import 'package:hally/core/design/icons.dart';

String _hm(BuildContext context, DateTime t) => DateFormat.Hm(Localizations.localeOf(context).toLanguageTag()).format(t);

/// "45 dk" / "2 sa 10 dk" since [t], for "how long since she ate".
String feedingAgo(DateTime t, DateTime now, {required String lang}) {
  final minutes = now.difference(t).inMinutes.clamp(0, 99999);
  final h = minutes ~/ 60;
  final m = minutes % 60;
  final hu = durationUnits(lang).h;
  final mu = durationUnits(lang).min;
  // "12 gün 3 sa" instead of "291 sa 33 dk", like the sleep screen.
  if (h >= 48) return '${h ~/ 24} ${durationUnits(lang).d} ${h % 24} $hu';
  return h == 0 ? '$m $mu' : '$h $hu $m $mu';
}

String feedingSideLabel(AppLocalizations l10n, String? side) => switch (side) {
      'Left' => l10n.feedingLeft,
      'Right' => l10n.feedingRight,
      'Both' => l10n.feedingBoth,
      _ => '',
    };

/// "Emzirme · Sol · 15 dk", "Biberon · 120 ml", "Ek gıda · Havuç püresi".
String feedingSummary(AppLocalizations l10n, FeedingEntry e, {required String lang}) => switch (e.kind) {
      'Breast' => [l10n.feedingBreast, feedingSideLabel(l10n, e.side), if (e.minutes != null) '${e.minutes} ${durationUnits(lang).min}'].join(' · '),
      'Bottle' => '${l10n.feedingBottle} · ${e.amountMl} ml',
      _ => '${l10n.feedingSolid} · ${e.food}',
    };

const feedingKinds = ['Breast', 'Bottle', 'Solid'];

/// Which feeding buttons fit a child's age. Babies with a birth date (added with "Bebek doğdu") get exact months:
/// no "Ek gıda" before 4 months, no "Emzirme" from 2 years, nothing from 3 years on. Otherwise the birth year gives
/// an approximate age: no "Emzirme" from 3 by year, nothing when older than 3; no birth year shows everything.
List<String> feedingKindsFor(ChildProfile c, DateTime now) {
  final born = c.bornOn;
  if (born != null) {
    final months = (now.year - born.year) * 12 + now.month - born.month - (now.day < born.day ? 1 : 0);
    if (months >= 36) return const [];
    if (months >= 24) return const ['Bottle', 'Solid'];
    return months < 4 ? const ['Breast', 'Bottle'] : feedingKinds;
  }
  final year = c.birthYear;
  if (year == null) return feedingKinds;
  final age = now.year - year;
  if (age > 3) return const [];
  return age >= 3 ? const ['Bottle', 'Solid'] : feedingKinds;
}

String feedingKindLabel(AppLocalizations l10n, String kind) => switch (kind) {
      'Breast' => l10n.feedingBreast,
      'Bottle' => l10n.feedingBottle,
      _ => l10n.feedingSolid,
    };

IconData feedingIcon(String kind) => switch (kind) {
      'Breast' => HallyIcons.heart,
      'Bottle' => HallyIcons.drop,
      _ => HallyIcons.forkKnife,
    };

/// Last feed and today's totals for every child, with quick add buttons. Tapping a child opens the last three days.
class FeedingScreen extends ConsumerStatefulWidget {
  const FeedingScreen({super.key});

  @override
  ConsumerState<FeedingScreen> createState() => _FeedingScreenState();
}

class _FeedingScreenState extends ConsumerState<FeedingScreen> {
  late final Timer _tick = Timer.periodic(const Duration(seconds: 30), (_) => setState(() {}));

  /// "Yine de göster": older children too, with every button (a wrong birth year shouldn't lock anyone out).
  bool _showAll = false;

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  Future<void> _add(String familyId, String childId, String kind, String? nextSide, List<String> kinds) async {
    if (await showAddFeedingSheet(context, familyId: familyId, childId: childId, kind: kind, nextSide: nextSide, kinds: kinds) == true) {
      ref.invalidate(feedingStatusProvider(familyId));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());
    final allChildren = watchChildren(ref, familyId);
    final status = ref.watch(feedingStatusProvider(familyId));
    final now = DateTime.now();
    final lang = langOf(context);
    List<String> kindsOf(ChildProfile c) => _showAll ? feedingKinds : feedingKindsFor(c, now);
    final children = [
      for (final c in allChildren)
        if (kindsOf(c).isNotEmpty) c
    ];
    final hidden = [
      for (final c in allChildren)
        if (kindsOf(c).isEmpty) c
    ];

    return Scaffold(
      appBar: AppBar(title: Text(l10n.feedingTitle)),
      body: allChildren.isEmpty
          ? HallyEmptyState(icon: HallyIcons.forkKnife, title: l10n.feedingTitle, body: l10n.feedingNoChildren)
          : status.when(
              loading: () => const HallyLoading(),
              error: (e, _) => HallyErrorState(error: e, onRetry: () => ref.invalidate(feedingStatusProvider(familyId))),
              data: (byChild) => RefreshIndicator(
                onRefresh: () => ref.refresh(feedingStatusProvider(familyId).future),
                child: ListView(
                  padding: const EdgeInsets.all(HallySpace.md),
                  children: [
                    for (final c in children)
                      Builder(builder: (context) {
                        final s = byChild[c.id];
                        final last = s?.last;
                        final kinds = kindsOf(c);
                        return Card(
                          child: InkWell(
                            key: Key('feeding.child.${c.id}'),
                            borderRadius: BorderRadius.circular(HallyRadius.lg),
                            onTap: () =>
                                Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => FeedingHistoryScreen(familyId: familyId, child: c))),
                            child: Padding(
                              padding: const EdgeInsets.all(HallySpace.md),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      ChildBadge(child: c, size: 40),
                                      const SizedBox(width: HallySpace.md),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(c.firstName, style: theme.textTheme.titleMedium),
                                            Text(
                                              last == null
                                                  ? l10n.feedingNoRecord
                                                  : l10n.feedingLast(feedingAgo(last.at, now, lang: lang), feedingSummary(l10n, last, lang: lang)),
                                              key: Key('feeding.line.${c.id}'),
                                              style: theme.textTheme.bodySmall,
                                            ),
                                            if (s != null && s.feedsToday > 0)
                                              Text(
                                                s.bottleMlToday > 0 ? l10n.feedingTodayWithMl(s.feedsToday, s.bottleMlToday) : l10n.feedingToday(s.feedsToday),
                                                key: Key('feeding.today.${c.id}'),
                                                style: theme.textTheme.bodySmall,
                                              ),
                                            if (s?.nextSide != null)
                                              Text(l10n.feedingNextSide(feedingSideLabel(l10n, s!.nextSide)),
                                                  key: Key('feeding.next.${c.id}'),
                                                  style:
                                                      theme.textTheme.bodySmall?.copyWith(color: HallyColors.accent(HallyColors.mintDeep, theme.brightness))),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: HallySpace.sm),
                                  Wrap(
                                    spacing: HallySpace.sm,
                                    runSpacing: HallySpace.xs,
                                    children: [
                                      for (final kind in kinds)
                                        OutlinedButton.icon(
                                          key: Key('feeding.add.$kind.${c.id}'),
                                          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                                          onPressed: s == null ? null : () => _add(familyId, c.id, kind, s.nextSide, kinds),
                                          icon: Icon(feedingIcon(kind), size: 18),
                                          label: Text(feedingKindLabel(l10n, kind)),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      }),
                    if (hidden.isNotEmpty) _HiddenNote(names: [for (final c in hidden) c.firstName], onShowAll: () => setState(() => _showAll = true)),
                  ],
                ),
              ),
            ),
    );
  }
}

/// "Ela ve Öykü 3 yaşından büyük…" under the list (or alone when nobody fits), with "Yine de göster".
class _HiddenNote extends StatelessWidget {
  const _HiddenNote({required this.names, required this.onShowAll});

  final List<String> names;
  final VoidCallback onShowAll;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final who = names.length == 1 ? names.first : l10n.feedingNamesAnd(names.sublist(0, names.length - 1).join(', '), names.last);
    return Padding(
      key: const Key('feeding.hidden'),
      padding: const EdgeInsets.fromLTRB(HallySpace.sm, HallySpace.md, HallySpace.sm, HallySpace.sm),
      child: Column(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(HallyIcons.info, size: 18, color: muted),
              const SizedBox(width: HallySpace.sm),
              Expanded(child: Text(l10n.feedingHiddenOlder(names.length, who), style: theme.textTheme.bodySmall?.copyWith(color: muted))),
            ],
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              key: const Key('feeding.showAll'),
              style: TextButton.styleFrom(minimumSize: const Size(0, 44)),
              onPressed: onShowAll,
              child: Text(l10n.feedingShowAnyway),
            ),
          ),
        ],
      ),
    );
  }
}

/// One child's last three days: totals per day and every feed.
class FeedingHistoryScreen extends ConsumerWidget {
  const FeedingHistoryScreen({super.key, required this.familyId, required this.child});

  final String familyId;
  final ChildProfile child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final lang = langOf(context);
    final key = (familyId, child.id);
    final history = ref.watch(feedingHistoryProvider(key));
    final locale = Localizations.localeOf(context).toLanguageTag();
    return Scaffold(
      appBar: AppBar(title: Text('${child.firstName} · ${l10n.feedingTitle}')),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('feeding.add'),
        onPressed: () async {
          final kinds = feedingKindsFor(child, DateTime.now());
          if (await showAddFeedingSheet(context, familyId: familyId, childId: child.id, kind: 'Bottle', kinds: kinds.isEmpty ? feedingKinds : kinds) == true) {
            ref.invalidate(feedingHistoryProvider(key));
          }
        },
        icon: const Icon(HallyIcons.plus),
        label: Text(l10n.feedingAdd),
      ),
      body: history.when(
        loading: () => const HallyLoading(),
        error: (e, _) => HallyErrorState(error: e, onRetry: () => ref.invalidate(feedingHistoryProvider(key))),
        data: (h) => ListView(
          padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, 120),
          children: [
            for (final d in h.days.reversed)
              ListTile(
                key: Key('feeding.day.${DateFormat('yyyy-MM-dd').format(d.date)}'),
                contentPadding: EdgeInsets.zero,
                title: Text(DateFormat.MMMEd(locale).format(d.date), style: theme.textTheme.titleSmall),
                subtitle: Text(d.feeds == 0
                    ? l10n.feedingNoRecord
                    : [
                        l10n.feedingToday(d.feeds),
                        if (d.breastFeeds > 0) '${l10n.feedingBreast} ${d.breastFeeds}× · ${d.breastMinutes} ${durationUnits(lang).min}',
                        if (d.bottles > 0) '${l10n.feedingBottle} ${d.bottles}× · ${d.bottleMl} ml',
                        if (d.solids > 0) '${l10n.feedingSolid} ${d.solids}×',
                      ].join(' · ')),
              ),
            const Divider(height: HallySpace.xl),
            if (h.entries.isEmpty) Text(l10n.feedingNoRecord),
            for (final e in h.entries)
              ListTile(
                key: Key('feeding.entry.${e.id}'),
                contentPadding: EdgeInsets.zero,
                leading: Icon(feedingIcon(e.kind), color: childColor(child.color)),
                title: Text(feedingSummary(l10n, e, lang: lang)),
                subtitle: Text([
                  '${DateFormat.MMMd(locale).format(e.at)} ${_hm(context, e.at)}',
                  if (e.byName != null) e.byName!,
                  if (e.note != null) e.note!,
                ].join(' · ')),
                trailing: IconButton(
                  key: Key('feeding.delete.${e.id}'),
                  tooltip: l10n.sleepDelete,
                  icon: const Icon(HallyIcons.trash),
                  onPressed: () async {
                    await ref.read(feedingRepositoryProvider).delete(familyId, child.id, e.id);
                    ref.invalidate(feedingHistoryProvider(key));
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Add a feed: kind, then side and minutes, millilitres, or what was eaten; the time defaults to now.
/// [kinds] are the choices that fit the child's age (see [feedingKindsFor]).
Future<bool?> showAddFeedingSheet(BuildContext context,
        {required String familyId, required String childId, required String kind, String? nextSide, List<String> kinds = feedingKinds}) =>
    showModalBottomSheet<bool>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) =>
          withSheetClose(sheetContext, _AddFeedingSheet(familyId: familyId, childId: childId, kind: kind, nextSide: nextSide, kinds: kinds)),
    );

class _AddFeedingSheet extends ConsumerStatefulWidget {
  const _AddFeedingSheet({required this.familyId, required this.childId, required this.kind, this.nextSide, this.kinds = feedingKinds});

  final String familyId;
  final String childId;
  final String kind;
  final String? nextSide;
  final List<String> kinds;

  @override
  ConsumerState<_AddFeedingSheet> createState() => _AddFeedingSheetState();
}

class _AddFeedingSheetState extends ConsumerState<_AddFeedingSheet> {
  late String _kind = widget.kinds.contains(widget.kind) ? widget.kind : widget.kinds.first;
  late String _side = widget.nextSide ?? 'Left';
  int _minutes = 15;
  int _ml = 120;
  final _food = TextEditingController();
  TimeOfDay? _time;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _food.dispose();
    super.dispose();
  }

  /// Today at the picked time; a time later than now was yesterday evening.
  DateTime? get _at {
    final t = _time;
    if (t == null) return null;
    final now = DateTime.now();
    var at = DateTime(now.year, now.month, now.day, t.hour, t.minute);
    if (at.isAfter(now)) at = at.subtract(const Duration(days: 1));
    return at;
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    if (_kind == 'Solid' && _food.text.trim().isEmpty) {
      setState(() => _error = l10n.feedingFoodRequired);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(feedingRepositoryProvider).add(
            widget.familyId,
            widget.childId,
            kind: _kind,
            at: _at,
            side: _kind == 'Breast' ? _side : null,
            minutes: _kind == 'Breast' ? _minutes : null,
            amountMl: _kind == 'Bottle' ? _ml : null,
            food: _kind == 'Solid' ? _food.text.trim() : null,
          );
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

  Widget _stepper(String key, String value, VoidCallback? minus, VoidCallback? plus) => Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          IconButton.filledTonal(key: Key('feeding.$key.minus'), onPressed: minus, icon: const Icon(HallyIcons.minus)),
          SizedBox(
              width: 110, child: Text(value, key: Key('feeding.$key.value'), textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall)),
          IconButton.filledTonal(key: Key('feeding.$key.plus'), onPressed: plus, icon: const Icon(HallyIcons.plus)),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final lang = langOf(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(HallySpace.lg, 0, HallySpace.lg, HallySpace.lg + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.feedingAdd, style: theme.textTheme.titleLarge),
          const SizedBox(height: HallySpace.sm),
          SegmentedButton<String>(
            key: const Key('feeding.kind'),
            showSelectedIcon: false,
            segments: [
              for (final k in widget.kinds) ButtonSegment(value: k, label: HallySegmentLabel(feedingKindLabel(l10n, k)), icon: Icon(feedingIcon(k))),
            ],
            selected: {_kind},
            onSelectionChanged: (v) => setState(() => _kind = v.first),
          ),
          const SizedBox(height: HallySpace.md),
          if (_kind == 'Breast') ...[
            Wrap(
              spacing: HallySpace.sm,
              alignment: WrapAlignment.center,
              children: [
                for (final side in ['Left', 'Right', 'Both'])
                  ChoiceChip(
                    key: Key('feeding.side.$side'),
                    label: Text(feedingSideLabel(l10n, side)),
                    selected: _side == side,
                    onSelected: (_) => setState(() => _side = side),
                  ),
              ],
            ),
            const SizedBox(height: HallySpace.sm),
            _stepper('minutes', '$_minutes ${durationUnits(lang).min}', _minutes > 1 ? () => setState(() => _minutes = (_minutes - 5).clamp(1, 120)) : null,
                _minutes < 120 ? () => setState(() => _minutes = (_minutes + 5).clamp(1, 120)) : null),
          ],
          if (_kind == 'Bottle')
            _stepper('ml', '$_ml ml', _ml > 10 ? () => setState(() => _ml -= 10) : null, _ml < 500 ? () => setState(() => _ml += 10) : null),
          if (_kind == 'Solid')
            TextField(
              key: const Key('feeding.food'),
              controller: _food,
              maxLength: 80,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(labelText: l10n.feedingFood),
            ),
          ListTile(
            key: const Key('feeding.time'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(HallyIcons.clock),
            title: Text(l10n.feedingTime),
            trailing: Text(_time == null ? l10n.feedingNow : _time!.format(context), style: theme.textTheme.titleMedium),
            onTap: () async {
              final picked = await showHallyTimePicker(minuteStep: 1, context: context, initialTime: _time ?? TimeOfDay.now());
              if (picked != null) setState(() => _time = picked);
            },
          ),
          if (_error != null) Text(_error!, style: theme.textTheme.bodySmall?.copyWith(color: HallyColors.accent(HallyColors.error, theme.brightness))),
          const SizedBox(height: HallySpace.sm),
          FilledButton(key: const Key('feeding.save'), onPressed: _busy ? null : _save, child: Text(l10n.eventSave)),
        ],
      ),
    );
  }
}
