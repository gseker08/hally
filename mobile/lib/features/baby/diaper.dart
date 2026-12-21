import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart';
import '../../core/api/api_error_text.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/design/icons.dart';
import '../../core/design/time_picker.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../family/children.dart';
import '../family/family_repository.dart';

enum DiaperKind {
  wet('Wet'),
  dirty('Dirty'),
  both('Both');

  const DiaperKind(this.api);

  final String api;

  static DiaperKind parse(String? s) => values.firstWhere((k) => k.api == s, orElse: () => DiaperKind.wet);

  String label(AppLocalizations l10n) => switch (this) {
        DiaperKind.wet => l10n.diaperWet,
        DiaperKind.dirty => l10n.diaperDirty,
        DiaperKind.both => l10n.diaperBoth,
      };
}

class DiaperEntry {
  const DiaperEntry({required this.id, required this.childId, required this.kind, required this.at, this.note, this.byName});

  factory DiaperEntry.fromJson(Map<String, dynamic> j) => DiaperEntry(
        id: j['id'] as String,
        childId: j['childId'] as String,
        kind: DiaperKind.parse(j['kind'] as String?),
        at: DateTime.parse(j['at'] as String).toLocal(),
        note: j['note'] as String?,
        byName: j['byName'] as String?,
      );

  final String id;
  final String childId;
  final DiaperKind kind;
  final DateTime at;
  final String? note;
  final String? byName;
}

class ChildDiaperStatus {
  const ChildDiaperStatus({required this.childId, this.last, this.today = 0, this.wetToday = 0, this.dirtyToday = 0});

  factory ChildDiaperStatus.fromJson(Map<String, dynamic> j) => ChildDiaperStatus(
        childId: j['childId'] as String,
        last: j['last'] is Map ? DiaperEntry.fromJson(Map<String, dynamic>.from(j['last'] as Map)) : null,
        today: j['today'] as int? ?? 0,
        wetToday: j['wetToday'] as int? ?? 0,
        dirtyToday: j['dirtyToday'] as int? ?? 0,
      );

  final String childId;
  final DiaperEntry? last;
  final int today;
  final int wetToday;
  final int dirtyToday;
}

class DiaperDay {
  const DiaperDay({required this.date, this.changes = 0, this.wet = 0, this.dirty = 0});

  factory DiaperDay.fromJson(Map<String, dynamic> j) =>
      DiaperDay(date: DateTime.parse(j['date'] as String), changes: j['changes'] as int, wet: j['wet'] as int, dirty: j['dirty'] as int);

  final DateTime date;
  final int changes;
  final int wet;
  final int dirty;
}

class DiaperHistory {
  const DiaperHistory({required this.days, required this.entries});

  factory DiaperHistory.fromJson(Map<String, dynamic> j) => DiaperHistory(
        days: [for (final d in j['days'] as List) DiaperDay.fromJson(d as Map<String, dynamic>)],
        entries: [for (final e in j['entries'] as List) DiaperEntry.fromJson(e as Map<String, dynamic>)],
      );

  final List<DiaperDay> days;
  final List<DiaperEntry> entries;
}

abstract interface class DiaperRepository {
  Future<List<ChildDiaperStatus>> status(String familyId);
  Future<DiaperHistory> history(String familyId, String childId);
  Future<ChildDiaperStatus> add(String familyId, String childId, DiaperKind kind, {DateTime? at, String? note});
  Future<void> delete(String familyId, String childId, String entryId);
}

class ApiDiaperRepository implements DiaperRepository {
  ApiDiaperRepository(this._api);

  final ApiClient _api;

  Future<T> _call<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }

  String _child(String familyId, String childId) => '/api/v1/families/$familyId/children/$childId/diapers';

  @override
  Future<List<ChildDiaperStatus>> status(String familyId) => _call(() async {
        final res = await _api.dio.get<List<dynamic>>('/api/v1/families/$familyId/diapers');
        return [for (final s in res.data!) ChildDiaperStatus.fromJson(s as Map<String, dynamic>)];
      });

  @override
  Future<DiaperHistory> history(String familyId, String childId) => _call(() async {
        final res = await _api.dio.get<Map<String, dynamic>>(_child(familyId, childId), queryParameters: {'days': 3});
        return DiaperHistory.fromJson(res.data!);
      });

  @override
  Future<ChildDiaperStatus> add(String familyId, String childId, DiaperKind kind, {DateTime? at, String? note}) => _call(() async {
        final res = await _api.dio
            .post<Map<String, dynamic>>(_child(familyId, childId), data: {'kind': kind.api, 'at': at?.toUtc().toIso8601String(), 'note': note});
        return ChildDiaperStatus.fromJson(res.data!);
      });

  @override
  Future<void> delete(String familyId, String childId, String entryId) =>
      _call(() => _api.dio.delete<dynamic>('${_child(familyId, childId)}/$entryId'));
}

final diaperRepositoryProvider = Provider<DiaperRepository>((ref) => ApiDiaperRepository(ref.watch(apiClientProvider)));

/// Today's changes and the last one, per child id.
final diaperStatusProvider = FutureProvider.autoDispose.family<Map<String, ChildDiaperStatus>, String>(
    (ref, familyId) async => {for (final s in await ref.watch(diaperRepositoryProvider).status(familyId)) s.childId: s});

final diaperHistoryProvider =
    FutureProvider.autoDispose.family<DiaperHistory, (String, String)>((ref, key) => ref.watch(diaperRepositoryProvider).history(key.$1, key.$2));

String _hm(BuildContext context, DateTime t) => DateFormat.Hm(Localizations.localeOf(context).toLanguageTag()).format(t);

/// Logs one change now (or at [at]) and refreshes the counts; the snack bar names what was saved.
Future<void> logDiaper(BuildContext context, WidgetRef ref, String familyId, String childId, DiaperKind kind, {DateTime? at}) async {
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  try {
    await ref.read(diaperRepositoryProvider).add(familyId, childId, kind, at: at);
    ref.invalidate(diaperStatusProvider(familyId));
    ref.invalidate(diaperHistoryProvider((familyId, childId)));
    messenger.showSnackBar(SnackBar(content: Text(l10n.diaperLogged(kind.label(l10n)))));
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
  }
}

/// "Islak · Kirli · İkisi": one tap saves a change now.
class DiaperButtons extends ConsumerWidget {
  const DiaperButtons({super.key, required this.familyId, required this.childId, this.at, this.onSaved});

  final String familyId;
  final String childId;

  /// Another time than now ("Saat").
  final DateTime? at;
  final VoidCallback? onSaved;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return Row(children: [
      for (final (n, k) in DiaperKind.values.indexed) ...[
        if (n > 0) const SizedBox(width: HallySpace.sm),
        Expanded(
          child: OutlinedButton(
            key: Key('diaper.add.${k.api}'),
            style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
            onPressed: () async {
              await logDiaper(context, ref, familyId, childId, k, at: at);
              onSaved?.call();
            },
            child: HallySegmentLabel(k.label(l10n)),
          ),
        ),
      ],
    ]);
  }
}

/// The quick sheet from the baby's day card: three buttons and "another time".
Future<void> showDiaperSheet(BuildContext context, {required String familyId, required ChildProfile child}) => showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) => _DiaperSheet(familyId: familyId, child: child),
    );

class _DiaperSheet extends ConsumerStatefulWidget {
  const _DiaperSheet({required this.familyId, required this.child});

  final String familyId;
  final ChildProfile child;

  @override
  ConsumerState<_DiaperSheet> createState() => _DiaperSheetState();
}

class _DiaperSheetState extends ConsumerState<_DiaperSheet> {
  DateTime? _at;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(HallySpace.lg, 0, HallySpace.lg, HallySpace.lg),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(l10n.diaperSheetTitle(widget.child.firstName), style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: HallySpace.md),
        _TimeChip(at: _at, onChanged: (t) => setState(() => _at = t)),
        const SizedBox(height: HallySpace.md),
        DiaperButtons(familyId: widget.familyId, childId: widget.child.id, at: _at, onSaved: () => Navigator.of(context).maybePop()),
      ]),
    );
  }
}

class _TimeChip extends StatelessWidget {
  const _TimeChip({required this.at, required this.onChanged});

  final DateTime? at;
  final ValueChanged<DateTime?> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Align(
      alignment: Alignment.centerLeft,
      child: ActionChip(
        key: const Key('diaper.time'),
        avatar: const Icon(HallyIcons.clock, size: 18),
        label: Text(at == null ? l10n.feedingNow : _hm(context, at!)),
        onPressed: () async {
          final now = DateTime.now();
          final t = await showHallyTimePicker(minuteStep: 1, context: context, initialTime: TimeOfDay.fromDateTime(at ?? now), title: l10n.feedingTime);
          if (t == null) return;
          var picked = DateTime(now.year, now.month, now.day, t.hour, t.minute);
          // A time later than now means last night.
          if (picked.isAfter(now)) picked = picked.subtract(const Duration(days: 1));
          onChanged(picked);
        },
      ),
    );
  }
}

/// "Bez": today's count, one-tap buttons and the last three days.
class DiaperScreen extends ConsumerStatefulWidget {
  const DiaperScreen({super.key, this.childId});

  final String? childId;

  @override
  ConsumerState<DiaperScreen> createState() => _DiaperScreenState();
}

class _DiaperScreenState extends ConsumerState<DiaperScreen> {
  String? _childId;
  DateTime? _at;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());
    final now = DateTime.now();
    final all = watchChildren(ref, familyId).where((c) => !c.isElder).toList();
    final babies = all.where((c) => c.isBaby(now)).toList();
    final children = babies.isNotEmpty ? babies : all;
    if (children.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: Text(l10n.diaperTitle)),
        body: HallyEmptyState(icon: HallyIcons.baby, title: l10n.diaperTitle, body: l10n.feedingNoChildren),
      );
    }
    final child = children.where((c) => c.id == (_childId ?? widget.childId)).firstOrNull ?? children.first;
    final status = ref.watch(diaperStatusProvider(familyId)).value?[child.id];
    final history = ref.watch(diaperHistoryProvider((familyId, child.id))).value;
    final b = theme.brightness;

    return Scaffold(
      appBar: AppBar(title: Text(l10n.diaperTitle)),
      body: ListView(padding: const EdgeInsets.all(HallySpace.md), children: [
        if (children.length > 1)
          Padding(
            padding: const EdgeInsets.only(bottom: HallySpace.md),
            child: Wrap(spacing: HallySpace.sm, children: [
              for (final c in children)
                ChoiceChip(
                  key: Key('diaper.child.${c.id}'),
                  label: Text(c.firstName),
                  selected: c.id == child.id,
                  onSelected: (_) => setState(() => _childId = c.id),
                ),
            ]),
          ),
        Container(
          key: const Key('diaper.today'),
          padding: const EdgeInsets.all(HallySpace.md),
          decoration: BoxDecoration(color: HallyColors.softOf(HallyModule.diaper, b), borderRadius: BorderRadius.circular(HallyRadius.lg)),
          child: Row(children: [
            const HallyIconBadge(icon: HallyIcons.baby, color: HallyModule.diaper, size: 44),
            const SizedBox(width: HallySpace.md),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(l10n.diaperToday(status?.today ?? 0), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                Text(
                  status?.last == null
                      ? l10n.diaperNoRecord
                      : '${l10n.diaperSplit(status!.wetToday, status.dirtyToday)} · ${l10n.diaperLast(_hm(context, status.last!.at))}',
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ]),
            ),
          ]),
        ),
        const SizedBox(height: HallySpace.md),
        _TimeChip(at: _at, onChanged: (t) => setState(() => _at = t)),
        const SizedBox(height: HallySpace.sm),
        DiaperButtons(familyId: familyId, childId: child.id, at: _at, onSaved: () => setState(() => _at = null)),
        const SizedBox(height: HallySpace.lg),
        for (final day in (history?.days ?? const <DiaperDay>[]).reversed) ...[
          HallySectionHeader(
            title: DateFormat.MMMEd(Localizations.localeOf(context).toLanguageTag()).format(day.date),
            color: HallyModule.diaper,
            count: day.changes,
          ),
          Builder(builder: (context) {
            final entries = history!.entries.where((e) => DateUtils.isSameDay(e.at, day.date)).toList();
            if (entries.isEmpty) {
              return Padding(
                padding: const EdgeInsets.only(bottom: HallySpace.md),
                child: Text(l10n.diaperNoRecord, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              );
            }
            return Card(
              margin: const EdgeInsets.only(bottom: HallySpace.md),
              child: Column(children: [
                for (final (n, e) in entries.indexed) ...[
                  if (n > 0) const Divider(height: 1, indent: HallySpace.md, endIndent: HallySpace.md),
                  Dismissible(
                    key: Key('diaper.entry.${e.id}'),
                    direction: DismissDirection.endToStart,
                    background: Container(
                      alignment: Alignment.centerRight,
                      padding: const EdgeInsets.only(right: HallySpace.lg),
                      color: HallyColors.softOf(HallyColors.error, b),
                      child: Icon(HallyIcons.trash, color: HallyColors.accent(HallyColors.error, Theme.of(context).brightness)),
                    ),
                    onDismissed: (_) async {
                      final messenger = ScaffoldMessenger.of(context);
                      try {
                        await ref.read(diaperRepositoryProvider).delete(familyId, child.id, e.id);
                      } catch (err) {
                        messenger.showSnackBar(SnackBar(content: Text(apiErrorText(l10n, err))));
                      }
                      ref.invalidate(diaperStatusProvider(familyId));
                      ref.invalidate(diaperHistoryProvider((familyId, child.id)));
                    },
                    child: ListTile(
                      leading: Text(_hm(context, e.at), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                      title: Text(e.kind.label(l10n)),
                      subtitle: Text([if (e.byName != null) e.byName!.split(' ').first, if (e.note != null) e.note!].join(' · ')),
                    ),
                  ),
                ],
              ]),
            );
          }),
        ],
        Padding(
          padding: const EdgeInsets.symmetric(vertical: HallySpace.sm),
          child: Text(l10n.diaperNoAdvice, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ),
      ]),
    );
  }
}
