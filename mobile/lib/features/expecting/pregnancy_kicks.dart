import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/design/icons.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../family/family_repository.dart';
import 'pregnancy.dart';
import 'pregnancy_screens.dart' show PregnancyNotShared, pregnancyBabyColor, pregnancyErrorText;

/// "Kıpırdadı!": the time a movement was felt. Hally shows the pattern only; no count target and no "too few" alert.
class PregnancyKick {
  const PregnancyKick({required this.id, required this.at, this.note, this.first = false, this.feltBy = const [], this.baby});

  factory PregnancyKick.fromJson(Map<String, dynamic> j) => PregnancyKick(
        id: j['id'] as String,
        at: DateTime.parse(j['at'] as String).toLocal(),
        note: j['note'] as String?,
        first: j['first'] as bool? ?? false,
        feltBy: [for (final u in (j['feltBy'] as List? ?? const [])) u as String],
        baby: j['baby'] as int?,
      );

  final String id;

  /// Twins and more: which baby (0-based); null for "Bilmiyorum".
  final int? baby;
  final DateTime at;
  final String? note;
  final bool first;

  /// "Ben de hissettim".
  final List<String> feltBy;
}

/// "İlkler": a page of the baby book.
class PregnancyMemory {
  const PregnancyMemory(
      {required this.id, required this.kind, this.title, required this.on, required this.week, this.note, this.feltBy = const [], this.kickId});

  factory PregnancyMemory.fromJson(Map<String, dynamic> j) => PregnancyMemory(
        id: j['id'] as String,
        kind: j['kind'] as String? ?? 'Custom',
        title: j['title'] as String?,
        on: DateTime.parse(j['on'] as String),
        week: j['week'] as int? ?? 0,
        note: j['note'] as String?,
        feltBy: [for (final u in (j['feltBy'] as List? ?? const [])) u as String],
        kickId: j['kickId'] as String?,
      );

  final String id;

  /// FirstKick or Custom.
  final String kind;
  final String? title;
  final DateTime on;
  final int week;
  final String? note;
  final List<String> feltBy;
  final String? kickId;

  bool get firstKick => kind == 'FirstKick';
}

abstract interface class PregnancyKickRepository {
  Future<List<PregnancyKick>> kicks(String familyId, String pregnancyId, {int days = 7});

  /// [notify]: for the very first one, tell whom she shares everything with. [baby]: twins and more, which baby
  /// (0-based); null for "Bilmiyorum".
  Future<PregnancyKick> add(String familyId, String pregnancyId, {String? note, bool notify = true, int? baby});

  Future<void> delete(String familyId, String pregnancyId, String kickId);

  Future<PregnancyKick> feltToo(String familyId, String pregnancyId, String kickId);

  Future<List<PregnancyMemory>> memories(String familyId, String pregnancyId);

  Future<PregnancyMemory> addMemory(String familyId, String pregnancyId, {required String title, required DateTime on, String? note});

  Future<void> deleteMemory(String familyId, String pregnancyId, String memoryId);
}

String _day(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

class ApiPregnancyKickRepository implements PregnancyKickRepository {
  ApiPregnancyKickRepository(this._api);

  final ApiClient _api;

  String _base(String familyId, String id) => '/api/v1/families/$familyId/pregnancies/$id';

  Future<T> _call<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }

  @override
  Future<List<PregnancyKick>> kicks(String familyId, String pregnancyId, {int days = 7}) => _call(() async {
        final res = await _api.dio.get<List<dynamic>>('${_base(familyId, pregnancyId)}/kicks', queryParameters: {'days': days});
        return [for (final k in res.data!) PregnancyKick.fromJson(k as Map<String, dynamic>)];
      });

  @override
  Future<PregnancyKick> add(String familyId, String pregnancyId, {String? note, bool notify = true, int? baby}) => _call(() async {
        final res =
            await _api.dio.post<Map<String, dynamic>>('${_base(familyId, pregnancyId)}/kicks', data: {'note': note, 'notify': notify, 'baby': baby});
        return PregnancyKick.fromJson(res.data!);
      });

  @override
  Future<void> delete(String familyId, String pregnancyId, String kickId) =>
      _call(() => _api.dio.delete<dynamic>('${_base(familyId, pregnancyId)}/kicks/$kickId'));

  @override
  Future<PregnancyKick> feltToo(String familyId, String pregnancyId, String kickId) => _call(() async {
        final res = await _api.dio.post<Map<String, dynamic>>('${_base(familyId, pregnancyId)}/kicks/$kickId/felt');
        return PregnancyKick.fromJson(res.data!);
      });

  @override
  Future<List<PregnancyMemory>> memories(String familyId, String pregnancyId) => _call(() async {
        final res = await _api.dio.get<List<dynamic>>('${_base(familyId, pregnancyId)}/memories');
        return [for (final m in res.data!) PregnancyMemory.fromJson(m as Map<String, dynamic>)];
      });

  @override
  Future<PregnancyMemory> addMemory(String familyId, String pregnancyId, {required String title, required DateTime on, String? note}) =>
      _call(() async {
        final res = await _api.dio
            .post<Map<String, dynamic>>('${_base(familyId, pregnancyId)}/memories', data: {'title': title, 'on': _day(on), 'note': note});
        return PregnancyMemory.fromJson(res.data!);
      });

  @override
  Future<void> deleteMemory(String familyId, String pregnancyId, String memoryId) =>
      _call(() => _api.dio.delete<dynamic>('${_base(familyId, pregnancyId)}/memories/$memoryId'));
}

final pregnancyKickRepositoryProvider = Provider<PregnancyKickRepository>((ref) => ApiPregnancyKickRepository(ref.watch(apiClientProvider)));

typedef PregnancyKey = ({String familyId, String pregnancyId});

final pregnancyKicksProvider = FutureProvider.autoDispose
    .family<List<PregnancyKick>, PregnancyKey>((ref, k) => ref.watch(pregnancyKickRepositoryProvider).kicks(k.familyId, k.pregnancyId));

final pregnancyMemoriesProvider = FutureProvider.autoDispose
    .family<List<PregnancyMemory>, PregnancyKey>((ref, k) => ref.watch(pregnancyKickRepositoryProvider).memories(k.familyId, k.pregnancyId));

/// How many kicks fell in each two-hour slot of the day (12 slots) over [kicks].
List<int> kickPattern(Iterable<PregnancyKick> kicks) {
  final slots = List.filled(12, 0);
  for (final k in kicks) {
    slots[k.at.hour ~/ 2]++;
  }
  return slots;
}

String _names(FamilyDetails? family, List<String> ids) =>
    ids.map((id) => family?.members.where((m) => m.userId == id).firstOrNull?.displayName.split(' ').first).whereType<String>().join(', ');

/// `/pregnancy/:id/kicks` and `/pregnancy/:id/memories`.
class PregnancyKicksRoute extends ConsumerWidget {
  const PregnancyKicksRoute({super.key, required this.pregnancyId, this.memories = false});

  final String pregnancyId;
  final bool memories;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());
    return memories
        ? PregnancyMemoriesScreen(familyId: familyId, pregnancyId: pregnancyId)
        : PregnancyKicksScreen(familyId: familyId, pregnancyId: pregnancyId);
  }
}

Pregnancy? _find(WidgetRef ref, String familyId, String id) =>
    (ref.watch(pregnanciesProvider(familyId)).value ?? const <Pregnancy>[]).where((p) => p.id == id && p.full).firstOrNull;

/// "Kıpırtılar": the pregnant person taps "Kıpırdadı!"; the people she shares everything with see the day and the
/// pattern and can say "Ben de hissettim".
class PregnancyKicksScreen extends ConsumerWidget {
  const PregnancyKicksScreen({super.key, required this.familyId, required this.pregnancyId});

  final String familyId;
  final String pregnancyId;

  PregnancyKey get _key => (familyId: familyId, pregnancyId: pregnancyId);

  Future<void> _tap(BuildContext context, WidgetRef ref, Pregnancy p, {bool withNote = false, int? baby}) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final memories = await ref.read(pregnancyMemoriesProvider(_key).future).catchError((_) => const <PregnancyMemory>[]);
    if (!context.mounted) return;
    final first = !memories.any((m) => m.firstKick);
    if (first || withNote) {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (_) => _KickSheet(familyId: familyId, pregnancy: p, first: first, baby: baby),
      );
      return;
    }
    HapticFeedback.mediumImpact();
    try {
      final kick = await ref.read(pregnancyKickRepositoryProvider).add(familyId, p.id, baby: baby);
      ref.invalidate(pregnancyKicksProvider(_key));
      messenger.removeCurrentSnackBar();
      messenger.showSnackBar(SnackBar(
        content: Text(l10n.pregnancyKicksSaved(DateFormat.Hm().format(kick.at))),
        action: SnackBarAction(
          label: l10n.pregnancyKicksUndo,
          onPressed: () async {
            await ref.read(pregnancyKickRepositoryProvider).delete(familyId, p.id, kick.id);
            ref.invalidate(pregnancyKicksProvider(_key));
          },
        ),
      ));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(pregnancyErrorText(l10n, e))));
    }
  }

  Future<void> _chip(BuildContext context, WidgetRef ref, Pregnancy p, PregnancyKick k) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final repo = ref.read(pregnancyKickRepositoryProvider);
    try {
      if (p.mine) {
        final delete = await showModalBottomSheet<bool>(
          context: context,
          showDragHandle: true,
          builder: (c) {
            final warn = HallyColors.accent(HallyColors.error, Theme.of(c).brightness);
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.only(bottom: HallySpace.md),
                child: ListTile(
                  key: const Key('pregnancyKicks.delete'),
                  leading: Icon(HallyIcons.trash, color: warn),
                  title: Text(l10n.pregnancyKicksDelete, style: TextStyle(color: warn)),
                  subtitle: Text(DateFormat.Hm().format(k.at)),
                  onTap: () => Navigator.of(c).pop(true),
                ),
              ),
            );
          },
        );
        if (delete != true) return;
        await repo.delete(familyId, p.id, k.id);
        ref.invalidate(pregnancyMemoriesProvider(_key));
      } else {
        HapticFeedback.lightImpact();
        await repo.feltToo(familyId, p.id, k.id);
      }
      ref.invalidate(pregnancyKicksProvider(_key));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(pregnancyErrorText(l10n, e))));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final p = _find(ref, familyId, pregnancyId);
    final kicks = ref.watch(pregnancyKicksProvider(_key));
    final memories = ref.watch(pregnancyMemoriesProvider(_key)).value ?? const <PregnancyMemory>[];
    final family = ref.watch(familyProvider(familyId)).value;
    final me = ref.watch(meProvider).value?.id;
    if (p == null) return Scaffold(appBar: AppBar(title: Text(l10n.pregnancyKicksTitle)), body: PregnancyNotShared(familyId: familyId));
    final name = pregnancyName(l10n, p);
    final now = DateTime.now();
    final list = kicks.value ?? const <PregnancyKick>[];
    final today = list.where((k) => k.at.year == now.year && k.at.month == now.month && k.at.day == now.day).toList();
    final week = list.where((k) => now.difference(k.at).inDays < 7).toList();
    final pattern = kickPattern(week);
    final top = pattern.fold(0, (a, b) => a > b ? a : b);
    final firstKick = memories.where((m) => m.firstKick).firstOrNull;
    final fresh = firstKick != null && now.difference(firstKick.on).inDays < 7;
    final mute = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.pregnancyKicksTitle),
        actions: [
          IconButton(
            key: const Key('pregnancyKicks.memories'),
            tooltip: l10n.pregnancyMemoriesTitle,
            icon: const Icon(HallyIcons.bookOpen),
            onPressed: () => context.push('/pregnancy/$pregnancyId/memories'),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () {
          ref.invalidate(pregnancyMemoriesProvider(_key));
          return ref.refresh(pregnancyKicksProvider(_key).future);
        },
        child: ListView(
          key: const Key('pregnancyKicks'),
          padding: const EdgeInsets.fromLTRB(HallySpace.md, 0, HallySpace.md, HallySpace.xl),
          children: [
            if (!p.mine && fresh) ...[
              _FirstKickCard(
                name: name,
                memory: firstKick,
                by: p.carrierName?.split(' ').first ?? '',
                felt: me != null && firstKick.feltBy.contains(me),
                onFelt: firstKick.kickId == null
                    ? null
                    : () async {
                        await ref.read(pregnancyKickRepositoryProvider).feltToo(familyId, p.id, firstKick.kickId!);
                        ref.invalidate(pregnancyMemoriesProvider(_key));
                        ref.invalidate(pregnancyKicksProvider(_key));
                      },
              ),
              const SizedBox(height: HallySpace.md),
            ],
            if (p.mine)
              Container(
                padding: const EdgeInsets.all(HallySpace.md + 2),
                decoration: BoxDecoration(color: HallyColors.softOf(HallyModule.health, b), borderRadius: BorderRadius.circular(HallyRadius.lg + 4)),
                child: Column(children: [
                  Text(p.multiple ? l10n.pregnancyKicksWho : l10n.pregnancyKicksAsk(name),
                      textAlign: TextAlign.center, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: HallySpace.md),
                  if (p.multiple)
                    _WhoMoved(pregnancy: p, onTap: (baby, withNote) => _tap(context, ref, p, withNote: withNote, baby: baby))
                  else
                    Semantics(
                      button: true,
                      label: l10n.pregnancyKicksTap,
                      child: GestureDetector(
                        onLongPress: () => _tap(context, ref, p, withNote: true),
                        child: HallyPressable(
                          key: const Key('pregnancyKicks.tap'),
                          onTap: () => _tap(context, ref, p),
                          child: Container(
                            width: 150,
                            height: 150,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: theme.colorScheme.primary,
                              boxShadow: [BoxShadow(color: theme.colorScheme.primary.withValues(alpha: 0.18), spreadRadius: 12)],
                            ),
                            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                              Icon(HallyIcons.heartbeat, size: 36, color: theme.colorScheme.onPrimary),
                              const SizedBox(height: 4),
                              Text(l10n.pregnancyKicksTap,
                                  style: TextStyle(
                                      fontFamily: HallyFonts.display, fontWeight: FontWeight.w800, fontSize: 22, color: theme.colorScheme.onPrimary)),
                            ]),
                          ),
                        ),
                      ),
                    ),
                  const SizedBox(height: HallySpace.md + 4),
                  Text(p.multiple ? l10n.pregnancyKicksWhoHint : l10n.pregnancyKicksTapHint, textAlign: TextAlign.center, style: mute),
                ]),
              )
            else
              Text(l10n.pregnancyKicksPartnerHint(p.carrierName?.split(' ').first ?? ''), style: theme.textTheme.bodyMedium),
            HallySectionHeader(title: l10n.pregnancyKicksToday, color: HallyModule.health, count: today.length),
            if (kicks.isLoading && !kicks.hasValue)
              const SizedBox(height: 48, child: HallyLoading())
            else if (today.isEmpty)
              Text(l10n.pregnancyKicksNone, style: mute)
            else
              Wrap(spacing: HallySpace.sm, runSpacing: HallySpace.sm, children: [
                for (final k in today.reversed)
                  ActionChip(
                    key: Key('pregnancyKicks.kick.${k.id}'),
                    avatar: k.feltBy.isNotEmpty || (me != null && k.feltBy.contains(me)) ? const Icon(HallyIcons.handHeart, size: 18) : null,
                    label: Text([
                      if (p.multiple) k.baby == null ? l10n.pregnancyKicksUnknown : pregnancyBabyName(l10n, p, k.baby!),
                      DateFormat.Hm().format(k.at),
                      if (k.note != null) k.note!,
                      if (k.feltBy.isNotEmpty) l10n.pregnancyKicksFeltBy(_names(family, k.feltBy)),
                    ].join(' · ')),
                    tooltip: p.mine ? l10n.pregnancyKicksDelete : l10n.pregnancyKicksFeltToo,
                    onPressed: !p.mine && me != null && k.feltBy.contains(me) ? null : () => _chip(context, ref, p, k),
                  ),
              ]),
            if (!p.mine && today.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(l10n.pregnancyKicksFeltTooHint, style: mute),
            ],
            HallySectionHeader(title: l10n.pregnancyKicksPattern, color: HallyModule.health),
            Card(
              key: const Key('pregnancyKicks.pattern'),
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(HallySpace.md),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(l10n.pregnancyKicksPatternBody, style: mute),
                  const SizedBox(height: HallySpace.sm + 2),
                  Row(children: [
                    for (final (i, v) in pattern.indexed) ...[
                      if (i > 0) const SizedBox(width: 3),
                      Expanded(
                        child: Container(
                          height: 26,
                          decoration: BoxDecoration(
                            color: v == 0
                                ? HallyColors.softOf(HallyModule.health, b)
                                : HallyColors.accent(HallyColors.cherry, b).withValues(alpha: 0.25 + 0.75 * v / (top == 0 ? 1 : top)),
                            borderRadius: BorderRadius.circular(5),
                          ),
                        ),
                      ),
                    ],
                  ]),
                  const SizedBox(height: 4),
                  Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                    for (final h in ['00', '06', '12', '18', '24'])
                      Text(h, style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                  ]),
                ]),
              ),
            ),
            const SizedBox(height: HallySpace.md),
            Container(
              key: const Key('pregnancyKicks.safety'),
              padding: const EdgeInsets.all(HallySpace.sm + 4),
              decoration: BoxDecoration(color: HallyColors.softOf(HallyColors.error, b), borderRadius: BorderRadius.circular(HallyRadius.md)),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(HallyIcons.info, size: 20, color: HallyColors.accent(HallyColors.error, b)),
                const SizedBox(width: HallySpace.sm),
                Expanded(
                  child: Text(l10n.pregnancyKicksSafety,
                      style: theme.textTheme.bodyMedium?.copyWith(color: HallyColors.accent(HallyColors.error, b), fontWeight: FontWeight.w600)),
                ),
              ]),
            ),
            const SizedBox(height: HallySpace.md),
            Text(l10n.pregnancyNoMedical, style: mute),
          ],
        ),
      ),
    );
  }
}

/// Twins and more: "Kim kıpırdadı?" — a circle per baby in its own colour and "Bilmiyorum". A tap logs it; a long
/// press adds a note.
class _WhoMoved extends StatelessWidget {
  const _WhoMoved({required this.pregnancy, required this.onTap});

  final Pregnancy pregnancy;
  final void Function(int? baby, bool withNote) onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final p = pregnancy;
    final size = p.babyCount <= 2 ? 100.0 : 84.0;

    Widget circle(Key key, String label, Color? color, int? baby) => Semantics(
          button: true,
          label: label,
          child: GestureDetector(
            onLongPress: () => onTap(baby, true),
            child: HallyPressable(
              key: key,
              onTap: () => onTap(baby, false),
              child: Container(
                width: size,
                height: size,
                alignment: Alignment.center,
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: color ?? theme.colorScheme.surface,
                  border: color == null ? Border.all(color: HallyColors.accent(HallyColors.cherry, b), width: 2) : null,
                  boxShadow: color == null ? null : [BoxShadow(color: color.withValues(alpha: 0.18), spreadRadius: 6)],
                ),
                // One line, shrunk to fit: "Bilmiyorum" must never break mid-word.
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(label,
                      maxLines: 1,
                      style: TextStyle(
                          fontFamily: HallyFonts.display,
                          fontWeight: FontWeight.w800,
                          fontSize: 16,
                          color: color == null
                              ? HallyColors.accent(HallyColors.cherryStrong, b)
                              : (b == Brightness.dark ? HallyColors.canvasDark : Colors.white))),
                ),
              ),
            ),
          ),
        );

    return Wrap(
      alignment: WrapAlignment.center,
      spacing: HallySpace.sm + 4,
      runSpacing: HallySpace.sm + 4,
      children: [
        for (var i = 0; i < p.babyCount; i++) circle(Key('pregnancyKicks.baby.$i'), pregnancyBabyName(l10n, p, i), pregnancyBabyColor(i, b), i),
        circle(const Key('pregnancyKicks.unknown'), l10n.pregnancyKicksUnknown, null, null),
      ],
    );
  }
}

class _FirstKickCard extends StatelessWidget {
  const _FirstKickCard({required this.name, required this.memory, required this.by, required this.felt, required this.onFelt});

  final String name;
  final PregnancyMemory memory;
  final String by;
  final bool felt;
  final Future<void> Function()? onFelt;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    return Container(
      key: const Key('pregnancyKicks.firstCard'),
      padding: const EdgeInsets.all(HallySpace.md),
      decoration: BoxDecoration(color: HallyColors.softOf(HallyModule.health, b), borderRadius: BorderRadius.circular(HallyRadius.lg)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const HallyIconBadge(icon: HallyIcons.sparkle, color: HallyModule.health, size: 44),
          const SizedBox(width: HallySpace.sm + 4),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(l10n.pregnancyFirstKickCard(name), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              Text([by, l10n.pregnancyWeek(memory.week), if (memory.note != null) '"${memory.note}"'].join(' · '),
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            ]),
          ),
        ]),
        const SizedBox(height: HallySpace.sm + 4),
        FilledButton.icon(
          key: const Key('pregnancyKicks.firstFelt'),
          onPressed: felt || onFelt == null ? null : onFelt,
          icon: Icon(felt ? HallyIcons.check : HallyIcons.handHeart),
          label: Text(l10n.pregnancyKicksFeltToo),
        ),
      ]),
    );
  }
}

/// The very first kick ("İlk kıpırtı!", with a note and who to tell) or a kick with a note (long press).
class _KickSheet extends ConsumerStatefulWidget {
  const _KickSheet({required this.familyId, required this.pregnancy, required this.first, this.baby});

  final String familyId;
  final Pregnancy pregnancy;
  final bool first;

  /// Twins and more: the baby whose circle was tapped (null for "Bilmiyorum").
  final int? baby;

  @override
  ConsumerState<_KickSheet> createState() => _KickSheetState();
}

class _KickSheetState extends ConsumerState<_KickSheet> {
  final _note = TextEditingController();
  bool _notify = true;
  bool _busy = false;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      final note = _note.text.trim();
      await ref
          .read(pregnancyKickRepositoryProvider)
          .add(widget.familyId, widget.pregnancy.id, note: note.isEmpty ? null : note, notify: _notify, baby: widget.baby);
      HapticFeedback.mediumImpact();
      final key = (familyId: widget.familyId, pregnancyId: widget.pregnancy.id);
      ref.invalidate(pregnancyKicksProvider(key));
      ref.invalidate(pregnancyMemoriesProvider(key));
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(pregnancyErrorText(l10n, e))));
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final p = widget.pregnancy;
    final family = ref.watch(familyProvider(widget.familyId)).value;
    final full = [
      for (final e in (p.sharing ?? const <String, PregnancyView>{}).entries)
        if (e.value == PregnancyView.full) e.key
    ];
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(HallySpace.md + 4, 0, HallySpace.md + 4, HallySpace.md),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (widget.first) ...[
              const Center(child: HallyIconBadge(icon: HallyIcons.sparkle, color: HallyModule.health, size: 56)),
              const SizedBox(height: HallySpace.sm),
              Text(l10n.pregnancyFirstKickTitle,
                  textAlign: TextAlign.center, style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              Text(l10n.pregnancyFirstKickLine(p.week ?? 0, DateFormat.Hm().format(DateTime.now())),
                  textAlign: TextAlign.center, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            ] else
              Text(l10n.pregnancyKicksNoteTitle, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: HallySpace.md),
            TextField(
              key: const Key('pregnancyKicks.note'),
              controller: _note,
              maxLength: 120,
              decoration: InputDecoration(labelText: l10n.pregnancyNoteLabel, hintText: l10n.pregnancyKicksNoteHint),
            ),
            if (widget.first && full.isNotEmpty)
              Card(
                margin: const EdgeInsets.only(bottom: HallySpace.sm),
                child: SwitchListTile(
                  key: const Key('pregnancyKicks.notify'),
                  value: _notify,
                  onChanged: (v) => setState(() => _notify = v),
                  title: Text(l10n.pregnancyFirstKickNotify(_names(family, full))),
                  subtitle: Text(l10n.pregnancyFirstKickNotifyBody),
                ),
              ),
            const SizedBox(height: HallySpace.sm),
            FilledButton(key: const Key('pregnancyKicks.save'), onPressed: _busy ? null : _save, child: Text(l10n.pregnancySave)),
          ]),
        ),
      ),
    );
  }
}

/// "Bebek defteri · İlkler": first kick (automatic) and the memories she adds.
class PregnancyMemoriesScreen extends ConsumerWidget {
  const PregnancyMemoriesScreen({super.key, required this.familyId, required this.pregnancyId});

  final String familyId;
  final String pregnancyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final key = (familyId: familyId, pregnancyId: pregnancyId);
    final p = _find(ref, familyId, pregnancyId);
    final memories = ref.watch(pregnancyMemoriesProvider(key));
    final family = ref.watch(familyProvider(familyId)).value;
    final locale = Localizations.localeOf(context).toLanguageTag();
    final dots = [HallyModule.health, HallyModule.calendar, HallyModule.tasks, HallyModule.kids];
    return Scaffold(
      appBar: AppBar(title: Text(l10n.pregnancyMemoriesTitle)),
      floatingActionButton: p?.mine == true
          ? FloatingActionButton.extended(
              key: const Key('pregnancyMemories.add'),
              onPressed: () => showModalBottomSheet<void>(
                  context: context,
                  isScrollControlled: true,
                  showDragHandle: true,
                  builder: (_) => _MemorySheet(familyId: familyId, pregnancyId: pregnancyId)),
              icon: const Icon(HallyIcons.plus),
              label: Text(l10n.pregnancyMemoryAdd),
            )
          : null,
      body: memories.when(
        loading: () => const HallyLoading(),
        error: (e, _) => HallyErrorState(error: e, onRetry: () => ref.invalidate(pregnancyMemoriesProvider(key))),
        data: (list) => list.isEmpty
            ? HallyEmptyState(icon: HallyIcons.bookOpen, title: l10n.pregnancyMemoriesTitle, body: l10n.pregnancyMemoriesEmpty)
            : ListView(
                key: const Key('pregnancyMemories'),
                padding: const EdgeInsets.fromLTRB(HallySpace.md, 0, HallySpace.md, 120),
                children: [
                  HallySectionHeader(title: l10n.pregnancyMemoriesSub, count: list.length, color: HallyModule.health),
                  HallyListCard(children: [
                    for (final (i, m) in list.indexed)
                      ListTile(
                        key: Key('pregnancyMemories.${m.id}'),
                        leading: Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Container(
                              width: 12,
                              height: 12,
                              decoration: BoxDecoration(shape: BoxShape.circle, color: HallyColors.accent(dots[i % dots.length], theme.brightness))),
                        ),
                        minLeadingWidth: 12,
                        title: Text(l10n.pregnancyMemoryLine(m.firstKick ? l10n.pregnancyMemoryFirstKick : (m.title ?? ''), m.week),
                            style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                        subtitle: Text([
                          DateFormat('d MMMM', locale).format(m.on),
                          if (m.note != null) m.note!,
                          if (m.feltBy.isNotEmpty) l10n.pregnancyMemoryFelt(_names(family, m.feltBy)),
                        ].join(' · ')),
                        trailing: p?.mine == true
                            ? IconButton(
                                key: Key('pregnancyMemories.delete.${m.id}'),
                                tooltip: l10n.pregnancyMemoryDelete,
                                icon: const Icon(HallyIcons.trash),
                                onPressed: () async {
                                  await ref.read(pregnancyKickRepositoryProvider).deleteMemory(familyId, pregnancyId, m.id);
                                  ref.invalidate(pregnancyMemoriesProvider(key));
                                },
                              )
                            : null,
                      ),
                  ]),
                  const SizedBox(height: HallySpace.md),
                  Text(l10n.pregnancyMemoriesNote, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                ],
              ),
      ),
    );
  }
}

class _MemorySheet extends ConsumerStatefulWidget {
  const _MemorySheet({required this.familyId, required this.pregnancyId});

  final String familyId;
  final String pregnancyId;

  @override
  ConsumerState<_MemorySheet> createState() => _MemorySheetState();
}

class _MemorySheetState extends ConsumerState<_MemorySheet> {
  final _title = TextEditingController();
  final _note = TextEditingController();
  DateTime _on = DateTime.now();
  bool _busy = false;

  @override
  void dispose() {
    _title.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      final note = _note.text.trim();
      await ref
          .read(pregnancyKickRepositoryProvider)
          .addMemory(widget.familyId, widget.pregnancyId, title: _title.text.trim(), on: _on, note: note.isEmpty ? null : note);
      ref.invalidate(pregnancyMemoriesProvider((familyId: widget.familyId, pregnancyId: widget.pregnancyId)));
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(pregnancyErrorText(l10n, e))));
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final now = DateTime.now();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(HallySpace.md + 4, 0, HallySpace.md + 4, HallySpace.md),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(l10n.pregnancyMemoryAdd, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: HallySpace.md),
            TextField(
              key: const Key('pregnancyMemory.title'),
              controller: _title,
              maxLength: 60,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: l10n.pregnancyMemoryTitleLabel, hintText: l10n.pregnancyMemoryTitleHint),
            ),
            Card(
              margin: const EdgeInsets.only(bottom: HallySpace.sm),
              child: ListTile(
                key: const Key('pregnancyMemory.date'),
                leading: const Icon(HallyIcons.calendarBlank),
                title: Text(l10n.pregnancyDateLabel, style: theme.textTheme.bodySmall),
                subtitle: Text(DateFormat('d MMMM y', Localizations.localeOf(context).toLanguageTag()).format(_on),
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                onTap: () async {
                  final picked =
                      await showDatePicker(context: context, initialDate: _on, firstDate: now.subtract(const Duration(days: 300)), lastDate: now);
                  if (picked != null) setState(() => _on = picked);
                },
              ),
            ),
            TextField(
              key: const Key('pregnancyMemory.note'),
              controller: _note,
              maxLength: 120,
              decoration: InputDecoration(labelText: l10n.pregnancyNoteLabel),
            ),
            const SizedBox(height: HallySpace.sm),
            FilledButton(
              key: const Key('pregnancyMemory.save'),
              onPressed: _busy || _title.text.trim().isEmpty ? null : _save,
              child: Text(l10n.pregnancySave),
            ),
          ]),
        ),
      ),
    );
  }
}
