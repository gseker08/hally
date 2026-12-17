import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/design/icons.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import 'pregnancy_kicks.dart' show PregnancyKey;
import 'pregnancy_screens.dart' show pregnancyErrorText;

/// The three ready-made lists of "Hazırlık".
enum PrepPregList {
  hospitalBag('HospitalBag'),
  nursery('Nursery'),
  homeWeek('HomeWeek');

  const PrepPregList(this.wire);

  final String wire;

  static PrepPregList? parse(String? s) => values.where((v) => v.wire == s).firstOrNull;

  IconData get icon => switch (this) {
        PrepPregList.hospitalBag => HallyIcons.backpack,
        PrepPregList.nursery => HallyIcons.baby,
        PrepPregList.homeWeek => HallyIcons.house,
      };

  Color get color => switch (this) {
        PrepPregList.hospitalBag => HallyColors.cherry,
        PrepPregList.nursery => HallyColors.lavender,
        PrepPregList.homeWeek => HallyColors.sage,
      };

  String label(AppLocalizations l10n) => switch (this) {
        PrepPregList.hospitalBag => l10n.prepPregHospitalBag,
        PrepPregList.nursery => l10n.prepPregNursery,
        PrepPregList.homeWeek => l10n.prepPregHomeWeek,
      };
}

/// Whose part of the hospital bag an item is in.
enum PrepPregSection {
  none('None'),
  mother('Mother'),
  baby('Baby'),
  partner('Partner');

  const PrepPregSection(this.wire);

  final String wire;

  static PrepPregSection parse(String? s) => values.where((v) => v.wire == s).firstOrNull ?? PrepPregSection.none;

  String label(AppLocalizations l10n) => switch (this) {
        PrepPregSection.mother => l10n.prepPregSectionMother,
        PrepPregSection.baby => l10n.prepPregSectionBaby,
        PrepPregSection.partner => l10n.prepPregSectionPartner,
        PrepPregSection.none => '',
      };
}

class PrepPregItem {
  const PrepPregItem({
    required this.id,
    required this.list,
    this.section = PrepPregSection.none,
    required this.text,
    this.perBaby = false,
    this.assigneeUserId,
    this.assigneeName,
    this.done = false,
    this.doneBy,
  });

  factory PrepPregItem.fromJson(Map<String, dynamic> j) => PrepPregItem(
        id: j['id'] as String,
        list: PrepPregList.parse(j['list'] as String?) ?? PrepPregList.hospitalBag,
        section: PrepPregSection.parse(j['section'] as String?),
        text: j['text'] as String,
        perBaby: j['perBaby'] as bool? ?? false,
        assigneeUserId: j['assigneeUserId'] as String?,
        assigneeName: j['assigneeName'] as String?,
        done: j['done'] as bool? ?? false,
        doneBy: j['doneBy'] as String?,
      );

  final String id;
  final PrepPregList list;
  final PrepPregSection section;
  final String text;

  /// Needed once per baby: "×2" with twins.
  final bool perBaby;
  final String? assigneeUserId;
  final String? assigneeName;
  final bool done;
  final String? doneBy;
}

class PrepPregPerson {
  const PrepPregPerson(this.userId, this.name);

  final String userId;
  final String name;
}

/// "Hazırlık" of one pregnancy. Someone who sees only the countdown ([full] false) gets only the items given to them.
class PregnancyPrep {
  const PregnancyPrep({this.babyCount = 1, this.full = true, this.items = const [], this.people = const []});

  factory PregnancyPrep.fromJson(Map<String, dynamic> j) => PregnancyPrep(
        babyCount: j['babyCount'] as int? ?? 1,
        full: j['full'] as bool? ?? false,
        items: [for (final i in (j['items'] as List? ?? const [])) PrepPregItem.fromJson(i as Map<String, dynamic>)],
        people: [
          for (final p in (j['people'] as List? ?? const [])) PrepPregPerson((p as Map<String, dynamic>)['userId'] as String, p['name'] as String)
        ],
      );

  final int babyCount;
  final bool full;
  final List<PrepPregItem> items;
  final List<PrepPregPerson> people;

  List<PrepPregItem> of(PrepPregList list) => items.where((i) => i.list == list).toList();
}

abstract interface class PregnancyPrepRepository {
  Future<PregnancyPrep> get(String familyId, String pregnancyId);
  Future<PregnancyPrep> add(String familyId, String pregnancyId, PrepPregList list, PrepPregSection section, String text, {bool perBaby = false});
  Future<PregnancyPrep> update(String familyId, String pregnancyId, String itemId, String text, {bool perBaby = false});
  Future<PregnancyPrep> delete(String familyId, String pregnancyId, String itemId);
  Future<PregnancyPrep> check(String familyId, String pregnancyId, String itemId, bool done);
  Future<PregnancyPrep> assign(String familyId, String pregnancyId, String itemId, String? userId);
}

class ApiPregnancyPrepRepository implements PregnancyPrepRepository {
  ApiPregnancyPrepRepository(this._api);

  final ApiClient _api;

  String _base(String familyId, String id) => '/api/v1/families/$familyId/pregnancies/$id/prep';

  Future<PregnancyPrep> _send(Future<dynamic> Function() send) async {
    try {
      final res = await send();
      return PregnancyPrep.fromJson((res as dynamic).data as Map<String, dynamic>);
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }

  @override
  Future<PregnancyPrep> get(String familyId, String pregnancyId) => _send(() => _api.dio.get<Map<String, dynamic>>(_base(familyId, pregnancyId)));

  @override
  Future<PregnancyPrep> add(String familyId, String pregnancyId, PrepPregList list, PrepPregSection section, String text, {bool perBaby = false}) =>
      _send(() => _api.dio.post<Map<String, dynamic>>('${_base(familyId, pregnancyId)}/items',
          data: {'list': list.wire, 'section': section.wire, 'text': text, 'perBaby': perBaby}));

  @override
  Future<PregnancyPrep> update(String familyId, String pregnancyId, String itemId, String text, {bool perBaby = false}) =>
      _send(() => _api.dio.put<Map<String, dynamic>>('${_base(familyId, pregnancyId)}/items/$itemId', data: {'text': text, 'perBaby': perBaby}));

  @override
  Future<PregnancyPrep> delete(String familyId, String pregnancyId, String itemId) =>
      _send(() => _api.dio.delete<Map<String, dynamic>>('${_base(familyId, pregnancyId)}/items/$itemId'));

  @override
  Future<PregnancyPrep> check(String familyId, String pregnancyId, String itemId, bool done) =>
      _send(() => _api.dio.put<Map<String, dynamic>>('${_base(familyId, pregnancyId)}/items/$itemId/done', data: {'done': done}));

  @override
  Future<PregnancyPrep> assign(String familyId, String pregnancyId, String itemId, String? userId) =>
      _send(() => _api.dio.put<Map<String, dynamic>>('${_base(familyId, pregnancyId)}/items/$itemId/assignee', data: {'userId': userId}));
}

final pregnancyPrepRepositoryProvider = Provider<PregnancyPrepRepository>((ref) => ApiPregnancyPrepRepository(ref.watch(apiClientProvider)));

final pregnancyPrepProvider = FutureProvider.autoDispose
    .family<PregnancyPrep, PregnancyKey>((ref, k) => ref.watch(pregnancyPrepRepositoryProvider).get(k.familyId, k.pregnancyId));

/// Runs a change and shows the answer at once (the server answers with the whole prep).
Future<void> _change(BuildContext context, WidgetRef ref, PregnancyKey key, Future<PregnancyPrep> Function(PregnancyPrepRepository r) fn) async {
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  try {
    await fn(ref.read(pregnancyPrepRepositoryProvider));
    ref.invalidate(pregnancyPrepProvider(key));
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(pregnancyErrorText(l10n, e))));
  }
}

/// `/pregnancy/:id/prep`.
class PregnancyPrepRoute extends ConsumerWidget {
  const PregnancyPrepRoute({super.key, required this.pregnancyId});

  final String pregnancyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());
    return PregnancyPrepScreen(familyId: familyId, pregnancyId: pregnancyId);
  }
}

/// `/pregnancy/:id/prep/:list`.
class PregnancyPrepListRoute extends ConsumerWidget {
  const PregnancyPrepListRoute({super.key, required this.pregnancyId, required this.list});

  final String pregnancyId;
  final String list;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    final l = PrepPregList.parse(list);
    if (familyId == null || l == null) return const Scaffold(body: HallyLoading());
    return PregnancyPrepListScreen(familyId: familyId, pregnancyId: pregnancyId, list: l);
  }
}

/// "Hazırlık": the three lists with their progress and the items given to me. Someone who sees only the countdown gets
/// just their own items.
class PregnancyPrepScreen extends ConsumerWidget {
  const PregnancyPrepScreen({super.key, required this.familyId, required this.pregnancyId});

  final String familyId;
  final String pregnancyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final key = (familyId: familyId, pregnancyId: pregnancyId);
    final async = ref.watch(pregnancyPrepProvider(key));
    final me = ref.watch(meProvider).value?.id;
    final mute = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final prep = async.value;

    return Scaffold(
      appBar: AppBar(title: Text(l10n.prepPregTitle)),
      body: prep == null
          ? (async.hasError
              ? HallyEmptyState(icon: HallyIcons.listChecks, title: l10n.prepPregTitle, body: pregnancyErrorText(l10n, async.error!))
              : const HallyLoading())
          : RefreshIndicator(
              onRefresh: () => ref.refresh(pregnancyPrepProvider(key).future),
              child: ListView(
                key: const Key('prepPreg'),
                padding: const EdgeInsets.fromLTRB(HallySpace.md, 0, HallySpace.md, HallySpace.xl),
                children: [
                  if (!prep.full) ...[
                    Text(l10n.prepPregCountdownNote, key: const Key('prepPreg.countdownNote'), style: mute),
                    const SizedBox(height: HallySpace.sm),
                  ],
                  _MineSection(familyId: familyId, pregnancyId: pregnancyId, prep: prep, me: me),
                  if (prep.full) ...[
                    if (prep.babyCount > 1)
                      Padding(
                        padding: const EdgeInsets.only(bottom: HallySpace.sm),
                        child: Text(l10n.prepPregTwinsNote(prep.babyCount), key: const Key('prepPreg.twins'), style: mute),
                      ),
                    for (final l in PrepPregList.values) ...[
                      _ListCard(list: l, prep: prep, onTap: () => context.push('/pregnancy/$pregnancyId/prep/${l.wire}')),
                      const SizedBox(height: HallySpace.sm + 4),
                    ],
                    const SizedBox(height: HallySpace.sm),
                    Text(l10n.prepPregPrivacy, key: const Key('prepPreg.privacy'), style: mute),
                  ],
                ],
              ),
            ),
    );
  }
}

/// "Senin hazırlık işlerin": what is given to me and still open (for a countdown viewer, everything they see).
class _MineSection extends ConsumerWidget {
  const _MineSection({required this.familyId, required this.pregnancyId, required this.prep, required this.me, this.max, this.onAll});

  final String familyId;
  final String pregnancyId;
  final PregnancyPrep prep;
  final String? me;

  /// On Today: at most this many, with "Tümünü gör" ([onAll]).
  final int? max;
  final VoidCallback? onAll;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final mine = prep.items.where((i) => i.assigneeUserId == me && (!prep.full || !i.done)).toList();
    if (prep.full && mine.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: HallySpace.md),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        HallySectionHeader(
          title: l10n.prepPregMine,
          color: HallyModule.tasks,
          count: mine.where((i) => !i.done).length,
          action: onAll == null
              ? null
              : TextButton(
                  key: Key('pregnancyToday.prepAll.$pregnancyId'),
                  style: TextButton.styleFrom(minimumSize: const Size(0, 44)),
                  onPressed: onAll,
                  child: Text(l10n.helpPregSeeAll),
                ),
        ),
        if (mine.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: HallySpace.sm),
            child: Text(l10n.prepPregMineEmpty,
                key: const Key('prepPreg.mineEmpty'), style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          )
        else
          Card(
            margin: EdgeInsets.zero,
            child: Column(children: [
              for (final (n, i) in mine.take(max ?? mine.length).indexed) ...[
                if (n > 0) const Divider(height: 1, indent: HallySpace.md, endIndent: HallySpace.md),
                _ItemTile(
                  key: Key('prepPreg.mine.${i.id}'),
                  item: i,
                  babyCount: prep.babyCount,
                  subtitle: i.list.label(l10n),
                  showAssignee: false,
                  onCheck: (v) =>
                      _change(context, ref, (familyId: familyId, pregnancyId: pregnancyId), (r) => r.check(familyId, pregnancyId, i.id, v)),
                ),
              ],
            ]),
          ),
      ]),
    );
  }
}

/// On "Bebeğimiz" Today for someone who sees everything (the partner): the open prep items given to me, if any.
class PregnancyPrepMineSection extends ConsumerWidget {
  const PregnancyPrepMineSection({super.key, required this.familyId, required this.pregnancyId});

  final String familyId;
  final String pregnancyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prep = ref.watch(pregnancyPrepProvider((familyId: familyId, pregnancyId: pregnancyId))).value;
    final me = ref.watch(meProvider).value?.id;
    if (prep == null || me == null || !prep.items.any((i) => i.assigneeUserId == me && !i.done)) return const SizedBox.shrink();
    return Padding(
      key: Key('pregnancyToday.prepMine.$pregnancyId'),
      padding: const EdgeInsets.only(top: HallySpace.md),
      child: _MineSection(
        familyId: familyId,
        pregnancyId: pregnancyId,
        prep: prep,
        me: me,
        max: 4,
        onAll: () => context.push('/pregnancy/$pregnancyId/prep'),
      ),
    );
  }
}

class _ListCard extends StatelessWidget {
  const _ListCard({required this.list, required this.prep, required this.onTap});

  final PrepPregList list;
  final PregnancyPrep prep;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final items = prep.of(list);
    final done = items.where((i) => i.done).length;
    final mute = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);

    // Who carries the most open items: "Mert: 2 iş".
    final load = <String, int>{};
    for (final i in items.where((i) => !i.done && i.assigneeName != null)) {
      load[i.assigneeName!] = (load[i.assigneeName!] ?? 0) + 1;
    }
    final top = load.entries.isEmpty ? null : (load.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first;
    final subtitle = switch (list) {
      PrepPregList.hospitalBag => l10n.prepPregBagParts,
      PrepPregList.homeWeek when done == 0 => l10n.prepPregHomeHint,
      _ => top == null ? null : l10n.prepPregPersonLoad(top.key.split(' ').first, top.value),
    };

    return Card(
      key: Key('prepPreg.list.${list.wire}'),
      margin: EdgeInsets.zero,
      child: InkWell(
        borderRadius: BorderRadius.circular(HallyRadius.lg),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(HallySpace.md),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              HallyIconBadge(icon: list.icon, color: list.color),
              const SizedBox(width: HallySpace.sm + 4),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(list.label(l10n), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  if (subtitle != null) Text(subtitle, style: mute),
                ]),
              ),
              Text(l10n.prepPregCount(done, items.length),
                  key: Key('prepPreg.count.${list.wire}'), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(width: 4),
              Icon(HallyIcons.caretRight, size: 18, color: theme.colorScheme.onSurfaceVariant),
            ]),
            if (items.isNotEmpty) ...[
              const SizedBox(height: HallySpace.sm + 2),
              ClipRRect(
                borderRadius: BorderRadius.circular(HallyRadius.pill),
                child: LinearProgressIndicator(
                  value: done / items.length,
                  minHeight: 6,
                  color: HallyColors.readableOn(HallyColors.sage, b),
                  backgroundColor: HallyColors.softOf(HallyColors.sage, b),
                ),
              ),
            ],
          ]),
        ),
      ),
    );
  }
}

/// One item: tick, text with "×2" for twins, and who has it or did it.
class _ItemTile extends StatelessWidget {
  const _ItemTile(
      {super.key, required this.item, required this.babyCount, required this.onCheck, this.onTap, this.subtitle, this.showAssignee = true});

  final PrepPregItem item;
  final int babyCount;
  final ValueChanged<bool> onCheck;
  final VoidCallback? onTap;
  final String? subtitle;

  /// Off in "Senin hazırlık işlerin", where every item is mine anyway.
  final bool showAssignee;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final i = item;
    final who = i.done && i.doneBy != null
        ? l10n.prepPregDoneBy(i.doneBy!.split(' ').first)
        : i.assigneeName != null && showAssignee
            ? l10n.prepPregAssigned(i.assigneeName!.split(' ').first)
            : null;
    final line = [if (subtitle != null) subtitle!, if (who != null) who].join(' · ');
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: HallySpace.xs, vertical: 4),
          child: Row(children: [
            Checkbox(key: Key('prepPreg.check.${i.id}'), value: i.done, onChanged: (v) => onCheck(v ?? false)),
            const SizedBox(width: 4),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text.rich(
                  TextSpan(children: [
                    TextSpan(text: i.text),
                    if (i.perBaby && babyCount > 1) ...[
                      const TextSpan(text: '  '),
                      WidgetSpan(
                        alignment: PlaceholderAlignment.middle,
                        child: Container(
                          key: Key('prepPreg.times.${i.id}'),
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                          decoration: BoxDecoration(
                              color: HallyColors.softOf(HallyColors.lavender, b), borderRadius: BorderRadius.circular(HallyRadius.pill)),
                          child: Text(l10n.prepPregTimes(babyCount),
                              style: theme.textTheme.labelSmall
                                  ?.copyWith(fontWeight: FontWeight.w700, color: HallyColors.readableOn(HallyColors.lavender, b))),
                        ),
                      ),
                    ],
                  ]),
                  style: theme.textTheme.bodyLarge?.copyWith(
                    decoration: i.done ? TextDecoration.lineThrough : null,
                    color: i.done ? theme.colorScheme.onSurfaceVariant : null,
                  ),
                ),
                if (line.isNotEmpty) Text(line, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              ]),
            ),
            if (onTap != null) Icon(HallyIcons.dotsThreeVertical, size: 18, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(width: HallySpace.xs),
          ]),
        ),
      ),
    );
  }
}

/// One list: the hospital bag in three parts, the others as one.
class PregnancyPrepListScreen extends ConsumerWidget {
  const PregnancyPrepListScreen({super.key, required this.familyId, required this.pregnancyId, required this.list});

  final String familyId;
  final String pregnancyId;
  final PrepPregList list;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final key = (familyId: familyId, pregnancyId: pregnancyId);
    final prep = ref.watch(pregnancyPrepProvider(key)).value;
    final sections = list == PrepPregList.hospitalBag
        ? const [PrepPregSection.mother, PrepPregSection.baby, PrepPregSection.partner]
        : const [PrepPregSection.none];

    return Scaffold(
      appBar: AppBar(title: Text(list.label(l10n))),
      floatingActionButton: prep == null || !prep.full
          ? null
          : FloatingActionButton.extended(
              key: const Key('prepPreg.add'),
              onPressed: () => showPrepItemSheet(context, familyId: familyId, pregnancyId: pregnancyId, list: list, prep: prep),
              icon: const Icon(HallyIcons.plus),
              label: Text(l10n.prepPregAddItem),
            ),
      body: prep == null
          ? const HallyLoading()
          : ListView(
              key: Key('prepPreg.items.${list.wire}'),
              padding: const EdgeInsets.fromLTRB(HallySpace.md, 0, HallySpace.md, 120),
              children: [
                if (prep.of(list).isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: HallySpace.md),
                    child: Text(l10n.prepPregEmptyList,
                        key: const Key('prepPreg.empty'), style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                  ),
                for (final s in sections)
                  if (prep.of(list).where((i) => i.section == s).toList() case final items when items.isNotEmpty) ...[
                    if (s != PrepPregSection.none)
                      HallySectionHeader(title: s.label(l10n), color: list.color, count: items.where((i) => !i.done).length),
                    Card(
                      key: Key('prepPreg.section.${s.wire}'),
                      margin: const EdgeInsets.only(bottom: HallySpace.md),
                      child: Column(children: [
                        for (final (n, i) in items.indexed) ...[
                          if (n > 0) const Divider(height: 1, indent: HallySpace.md, endIndent: HallySpace.md),
                          _ItemTile(
                            key: Key('prepPreg.item.${i.id}'),
                            item: i,
                            babyCount: prep.babyCount,
                            onCheck: (v) => _change(context, ref, key, (r) => r.check(familyId, pregnancyId, i.id, v)),
                            onTap: () => showPrepItemSheet(context, familyId: familyId, pregnancyId: pregnancyId, list: list, prep: prep, item: i),
                          ),
                        ],
                      ]),
                    ),
                  ],
              ],
            ),
    );
  }
}

/// Adds an item, or changes one: text, "Her bebeğe bir tane", who takes it, delete.
Future<void> showPrepItemSheet(BuildContext context,
        {required String familyId, required String pregnancyId, required PrepPregList list, required PregnancyPrep prep, PrepPregItem? item}) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _ItemSheet(familyId: familyId, pregnancyId: pregnancyId, list: list, prep: prep, item: item),
    );

class _ItemSheet extends ConsumerStatefulWidget {
  const _ItemSheet({required this.familyId, required this.pregnancyId, required this.list, required this.prep, this.item});

  final String familyId;
  final String pregnancyId;
  final PrepPregList list;
  final PregnancyPrep prep;
  final PrepPregItem? item;

  @override
  ConsumerState<_ItemSheet> createState() => _ItemSheetState();
}

class _ItemSheetState extends ConsumerState<_ItemSheet> {
  late final _text = TextEditingController(text: widget.item?.text ?? '');
  late PrepPregSection _section = widget.item?.section ?? (widget.list == PrepPregList.hospitalBag ? PrepPregSection.mother : PrepPregSection.none);
  late bool _perBaby = widget.item?.perBaby ?? false;
  late String? _assignee = widget.item?.assigneeUserId;
  bool _busy = false;

  PregnancyKey get _key => (familyId: widget.familyId, pregnancyId: widget.pregnancyId);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function(PregnancyPrepRepository r) fn) async {
    final l10n = AppLocalizations.of(context);
    setState(() => _busy = true);
    try {
      await fn(ref.read(pregnancyPrepRepositoryProvider));
      ref.invalidate(pregnancyPrepProvider(_key));
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(pregnancyErrorText(l10n, e))));
      }
    }
  }

  Future<void> _save() => _run((r) async {
        final f = widget.familyId, p = widget.pregnancyId, text = _text.text.trim();
        final item = widget.item;
        if (item == null) {
          final after = await r.add(f, p, widget.list, _section, text, perBaby: _perBaby);
          final added = after.items.where((i) => i.list == widget.list && i.text == text).lastOrNull;
          if (_assignee != null && added != null) await r.assign(f, p, added.id, _assignee);
          return;
        }
        if (text != item.text || _perBaby != item.perBaby) await r.update(f, p, item.id, text, perBaby: _perBaby);
        if (_assignee != item.assigneeUserId) await r.assign(f, p, item.id, _assignee);
      });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final item = widget.item;
    final people = widget.prep.people;
    final me = ref.watch(meProvider).value?.id;

    return Padding(
      padding: EdgeInsets.fromLTRB(HallySpace.lg, 0, HallySpace.lg, MediaQuery.viewInsetsOf(context).bottom + HallySpace.lg),
      child: SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(item == null ? l10n.prepPregAddItem : l10n.prepPregEditItem, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: HallySpace.md),
          if (item == null && widget.list == PrepPregList.hospitalBag) ...[
            Wrap(spacing: HallySpace.sm, runSpacing: HallySpace.sm, children: [
              for (final s in const [PrepPregSection.mother, PrepPregSection.baby, PrepPregSection.partner])
                ChoiceChip(
                  key: Key('prepPreg.sheet.section.${s.wire}'),
                  label: Text(s.label(l10n)),
                  selected: _section == s,
                  onSelected: (_) => setState(() => _section = s),
                ),
            ]),
            const SizedBox(height: HallySpace.md),
          ],
          TextField(
            key: const Key('prepPreg.sheet.text'),
            controller: _text,
            maxLength: 80,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(hintText: l10n.prepPregItemHint),
            onChanged: (_) => setState(() {}),
          ),
          if (widget.prep.babyCount > 1)
            SwitchListTile(
              key: const Key('prepPreg.sheet.perBaby'),
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.prepPregPerBaby),
              value: _perBaby,
              onChanged: (v) => setState(() => _perBaby = v),
            ),
          if (people.length > 1) ...[
            const SizedBox(height: HallySpace.sm),
            Text(l10n.prepPregAssign, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: HallySpace.sm),
            Wrap(spacing: HallySpace.sm, runSpacing: HallySpace.sm, children: [
              ChoiceChip(
                key: const Key('prepPreg.sheet.assign.none'),
                label: Text(l10n.prepPregNobody),
                selected: _assignee == null,
                onSelected: (_) => setState(() => _assignee = null),
              ),
              for (final p in people)
                ChoiceChip(
                  key: Key('prepPreg.sheet.assign.${p.userId}'),
                  label: Text(p.userId == me ? l10n.prepPregMe : p.name.split(' ').first),
                  selected: _assignee == p.userId,
                  onSelected: (_) => setState(() => _assignee = p.userId),
                ),
            ]),
          ],
          const SizedBox(height: HallySpace.lg),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              key: const Key('prepPreg.sheet.save'),
              onPressed: _busy || _text.text.trim().isEmpty ? null : _save,
              child: Text(l10n.prepPregSave),
            ),
          ),
          if (item != null) ...[
            const SizedBox(height: HallySpace.sm),
            Center(
              child: TextButton.icon(
                key: const Key('prepPreg.sheet.delete'),
                style: TextButton.styleFrom(foregroundColor: HallyColors.error),
                onPressed: _busy ? null : () => _run((r) => r.delete(widget.familyId, widget.pregnancyId, item.id)),
                icon: const Icon(HallyIcons.trash, size: 18),
                label: Text(l10n.prepPregDelete),
              ),
            ),
          ],
        ]),
      ),
    );
  }
}

/// For someone who sees only the countdown: "Hazırlıkta senin için: 2 ›" under the countdown strip.
class PregnancyPrepMineLine extends ConsumerWidget {
  const PregnancyPrepMineLine({super.key, required this.familyId, required this.pregnancyId});

  final String familyId;
  final String pregnancyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prep = ref.watch(pregnancyPrepProvider((familyId: familyId, pregnancyId: pregnancyId))).value;
    final open = prep?.items.where((i) => !i.done).length ?? 0;
    if (open == 0) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return InkWell(
      key: Key('pregnancyStrip.prep.$pregnancyId'),
      onTap: () => context.push('/pregnancy/$pregnancyId/prep'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(HallySpace.md, 0, HallySpace.md, HallySpace.sm),
        child: Row(children: [
          Icon(HallyIcons.listChecks, size: 18, color: theme.colorScheme.primary),
          const SizedBox(width: HallySpace.sm),
          Expanded(child: Text(l10n.prepPregStripMine(open), style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.primary))),
          Icon(HallyIcons.caretRight, size: 16, color: theme.colorScheme.primary),
        ]),
      ),
    );
  }
}
