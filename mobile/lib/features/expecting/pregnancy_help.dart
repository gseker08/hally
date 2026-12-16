import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/design/faces.dart';
import '../../core/design/icons.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import 'pregnancy.dart';
import 'pregnancy_kicks.dart' show PregnancyKey;
import 'pregnancy_screens.dart' show pregnancyErrorText;

/// "Yardım listesi": something the family can take off her hands. No health details are ever on it.
class PregnancyHelpItem {
  const PregnancyHelpItem({required this.id, required this.text, this.day, this.claimedByUserId, this.claimedBy, this.done = false});

  factory PregnancyHelpItem.fromJson(Map<String, dynamic> j) => PregnancyHelpItem(
        id: j['id'] as String,
        text: j['text'] as String,
        day: j['day'] == null ? null : DateTime.parse(j['day'] as String),
        claimedByUserId: j['claimedByUserId'] as String?,
        claimedBy: j['claimedBy'] as String?,
        done: j['done'] as bool? ?? false,
      );

  final String id;
  final String text;
  final DateTime? day;

  /// "Ben alırım".
  final String? claimedByUserId;
  final String? claimedBy;
  final bool done;
}

/// "Nasılsın?" answers; seen only by the pregnant person.
enum PregnancyFeelingKind {
  fine('Fine'),
  tired('Tired'),
  needSupport('NeedSupport');

  const PregnancyFeelingKind(this.wire);

  final String wire;

  static PregnancyFeelingKind? parse(String? s) => values.where((v) => v.wire == s).firstOrNull;

  HallyMoodKind get face => switch (this) {
        PregnancyFeelingKind.fine => HallyMoodKind.good,
        PregnancyFeelingKind.tired => HallyMoodKind.okay,
        PregnancyFeelingKind.needSupport => HallyMoodKind.unwell,
      };

  Color get color => switch (this) {
        PregnancyFeelingKind.fine => HallyColors.sage,
        PregnancyFeelingKind.tired => HallyColors.butter,
        PregnancyFeelingKind.needSupport => HallyColors.peach,
      };

  String label(AppLocalizations l10n) => switch (this) {
        PregnancyFeelingKind.fine => l10n.feelFine,
        PregnancyFeelingKind.tired => l10n.feelTired,
        PregnancyFeelingKind.needSupport => l10n.feelSupport,
      };
}

class PregnancyFeeling {
  const PregnancyFeeling({this.today, this.told = false});

  factory PregnancyFeeling.fromJson(Map<String, dynamic> j) =>
      PregnancyFeeling(today: PregnancyFeelingKind.parse(j['feeling'] as String?), told: j['told'] as bool? ?? false);

  final PregnancyFeelingKind? today;
  final bool told;
}

abstract interface class PregnancyHelpRepository {
  Future<List<PregnancyHelpItem>> list(String familyId, String pregnancyId);
  Future<void> add(String familyId, String pregnancyId, String text, DateTime? day);
  Future<void> update(String familyId, String pregnancyId, String helpId, String text, DateTime? day);
  Future<void> delete(String familyId, String pregnancyId, String helpId);
  Future<void> claim(String familyId, String pregnancyId, String helpId, {required bool take});
  Future<void> done(String familyId, String pregnancyId, String helpId, bool done);
  Future<PregnancyFeeling> feeling(String familyId, String pregnancyId);
  Future<PregnancyFeeling> answer(String familyId, String pregnancyId, PregnancyFeelingKind feeling, {bool tell = false});
}

class ApiPregnancyHelpRepository implements PregnancyHelpRepository {
  ApiPregnancyHelpRepository(this._api);

  final ApiClient _api;

  String _base(String familyId, String id) => '/api/v1/families/$familyId/pregnancies/$id';

  static String? _day(DateTime? d) => d == null ? null : DateFormat('yyyy-MM-dd').format(d);

  Future<T> _call<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }

  @override
  Future<List<PregnancyHelpItem>> list(String familyId, String pregnancyId) => _call(() async {
        final res = await _api.dio.get<List<dynamic>>('${_base(familyId, pregnancyId)}/help');
        return [for (final h in res.data!) PregnancyHelpItem.fromJson(h as Map<String, dynamic>)];
      });

  @override
  Future<void> add(String familyId, String pregnancyId, String text, DateTime? day) =>
      _call(() => _api.dio.post<dynamic>('${_base(familyId, pregnancyId)}/help', data: {'text': text, 'day': _day(day)}));

  @override
  Future<void> update(String familyId, String pregnancyId, String helpId, String text, DateTime? day) =>
      _call(() => _api.dio.put<dynamic>('${_base(familyId, pregnancyId)}/help/$helpId', data: {'text': text, 'day': _day(day)}));

  @override
  Future<void> delete(String familyId, String pregnancyId, String helpId) =>
      _call(() => _api.dio.delete<dynamic>('${_base(familyId, pregnancyId)}/help/$helpId'));

  @override
  Future<void> claim(String familyId, String pregnancyId, String helpId, {required bool take}) => _call(() => take
      ? _api.dio.post<dynamic>('${_base(familyId, pregnancyId)}/help/$helpId/claim')
      : _api.dio.delete<dynamic>('${_base(familyId, pregnancyId)}/help/$helpId/claim'));

  @override
  Future<void> done(String familyId, String pregnancyId, String helpId, bool done) =>
      _call(() => _api.dio.put<dynamic>('${_base(familyId, pregnancyId)}/help/$helpId/done', data: {'done': done}));

  @override
  Future<PregnancyFeeling> feeling(String familyId, String pregnancyId) => _call(() async {
        final res = await _api.dio.get<Map<String, dynamic>>('${_base(familyId, pregnancyId)}/feeling');
        return PregnancyFeeling.fromJson(res.data!);
      });

  @override
  Future<PregnancyFeeling> answer(String familyId, String pregnancyId, PregnancyFeelingKind feeling, {bool tell = false}) => _call(() async {
        final res =
            await _api.dio.put<Map<String, dynamic>>('${_base(familyId, pregnancyId)}/feeling', data: {'feeling': feeling.wire, 'tell': tell});
        return PregnancyFeeling.fromJson(res.data!);
      });
}

final pregnancyHelpRepositoryProvider = Provider<PregnancyHelpRepository>((ref) => ApiPregnancyHelpRepository(ref.watch(apiClientProvider)));

final pregnancyHelpProvider = FutureProvider.autoDispose
    .family<List<PregnancyHelpItem>, PregnancyKey>((ref, k) => ref.watch(pregnancyHelpRepositoryProvider).list(k.familyId, k.pregnancyId));

final pregnancyFeelingProvider = FutureProvider.autoDispose
    .family<PregnancyFeeling, PregnancyKey>((ref, k) => ref.watch(pregnancyHelpRepositoryProvider).feeling(k.familyId, k.pregnancyId));

/// `/pregnancy/:id/help`.
class PregnancyHelpRoute extends ConsumerWidget {
  const PregnancyHelpRoute({super.key, required this.pregnancyId});

  final String pregnancyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());
    return PregnancyHelpScreen(familyId: familyId, pregnancyId: pregnancyId);
  }
}

/// "Yardım listesi": those who see everything add things; anyone who sees the pregnancy says "Ben alırım".
class PregnancyHelpScreen extends ConsumerWidget {
  const PregnancyHelpScreen({super.key, required this.familyId, required this.pregnancyId});

  final String familyId;
  final String pregnancyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final key = (familyId: familyId, pregnancyId: pregnancyId);
    final p = (ref.watch(pregnanciesProvider(familyId)).value ?? const <Pregnancy>[]).where((x) => x.id == pregnancyId).firstOrNull;
    final async = ref.watch(pregnancyHelpProvider(key));
    final me = ref.watch(meProvider).value?.id;
    final full = p?.full ?? false;
    final items = async.value ?? const <PregnancyHelpItem>[];
    final mute = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);

    Future<void> run(Future<void> Function(PregnancyHelpRepository r) fn) async {
      final messenger = ScaffoldMessenger.of(context);
      try {
        await fn(ref.read(pregnancyHelpRepositoryProvider));
        ref.invalidate(pregnancyHelpProvider(key));
      } catch (e) {
        messenger.showSnackBar(SnackBar(content: Text(pregnancyErrorText(l10n, e))));
      }
    }

    return Scaffold(
      appBar: AppBar(title: Text(l10n.helpPregTitle)),
      floatingActionButton: full
          ? FloatingActionButton.extended(
              key: const Key('helpPreg.add'),
              onPressed: () => showHelpSheet(context, familyId: familyId, pregnancyId: pregnancyId),
              icon: const Icon(HallyIcons.plus),
              label: Text(l10n.helpPregAdd),
            )
          : null,
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(pregnancyHelpProvider(key).future),
        child: ListView(
          key: const Key('helpPreg'),
          padding: const EdgeInsets.fromLTRB(HallySpace.md, 0, HallySpace.md, 120),
          children: [
            Text(l10n.helpPregNote, key: const Key('helpPreg.note'), style: mute),
            const SizedBox(height: HallySpace.md),
            if (async.isLoading && !async.hasValue)
              const SizedBox(height: 96, child: HallyLoading())
            else if (items.isEmpty)
              HallyEmptyState(
                icon: HallyIcons.handHeart,
                title: l10n.helpPregEmptyTitle,
                body: full ? l10n.helpPregEmptyBody : l10n.helpPregEmptyViewer,
              )
            else
              Card(
                margin: EdgeInsets.zero,
                child: Column(children: [
                  for (final (n, h) in items.indexed) ...[
                    if (n > 0) const Divider(height: 1, indent: HallySpace.md, endIndent: HallySpace.md),
                    _HelpTile(
                      item: h,
                      me: me,
                      canTake: p != null && !p.mine,
                      canEdit: full,
                      onTake: (take) => run((r) => r.claim(familyId, pregnancyId, h.id, take: take)),
                      onDone: (v) => run((r) => r.done(familyId, pregnancyId, h.id, v)),
                      onEdit: () => showHelpSheet(context, familyId: familyId, pregnancyId: pregnancyId, item: h),
                    ),
                  ],
                ]),
              ),
          ],
        ),
      ),
    );
  }
}

class _HelpTile extends StatelessWidget {
  const _HelpTile({
    required this.item,
    required this.me,
    required this.canTake,
    required this.canEdit,
    required this.onTake,
    required this.onDone,
    required this.onEdit,
  });

  final PregnancyHelpItem item;
  final String? me;
  final bool canTake;
  final bool canEdit;
  final ValueChanged<bool> onTake;
  final ValueChanged<bool> onDone;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final h = item;
    final mine = h.claimedByUserId != null && h.claimedByUserId == me;
    final who = h.claimedByUserId == null
        ? l10n.helpPregFree
        : mine
            ? l10n.helpPregTakenMe
            : l10n.helpPregTakenBy(h.claimedBy?.split(' ').first ?? '');
    final day = h.day == null ? null : DateFormat('EEE d MMM', Localizations.localeOf(context).toLanguageTag()).format(h.day!);
    final canTick = canEdit || mine;
    return InkWell(
      key: Key('helpPreg.item.${h.id}'),
      onTap: canEdit ? onEdit : null,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 64),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: HallySpace.sm, vertical: HallySpace.sm),
          child: Row(children: [
            IconButton(
              key: Key('helpPreg.done.${h.id}'),
              onPressed: canTick ? () => onDone(!h.done) : null,
              icon: Icon(h.done ? HallyIcons.checkCircle : HallyIcons.circle,
                  size: 28, color: h.done ? HallyColors.readableOn(HallyColors.sage, theme.brightness) : theme.colorScheme.outline),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(h.text,
                    style: theme.textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                        decoration: h.done ? TextDecoration.lineThrough : null,
                        color: h.done ? theme.colorScheme.onSurfaceVariant : null)),
                Text([if (day != null) day, who].join(' · '),
                    style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant, fontWeight: h.claimedByUserId == null && !h.done ? FontWeight.w700 : null)),
              ]),
            ),
            if (!h.done && canTake && h.claimedByUserId == null)
              OutlinedButton(
                  key: Key('helpPreg.take.${h.id}'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44), padding: const EdgeInsets.symmetric(horizontal: HallySpace.md)),
                  onPressed: () => onTake(true),
                  child: Text(l10n.helpPregTake))
            else if (!h.done && mine)
              TextButton(
                  key: Key('helpPreg.release.${h.id}'),
                  style: TextButton.styleFrom(minimumSize: const Size(0, 44)),
                  onPressed: () => onTake(false),
                  child: Text(l10n.helpPregRelease)),
          ]),
        ),
      ),
    );
  }
}

/// Adds or changes a help item: what, and on which day (optional).
Future<void> showHelpSheet(BuildContext context, {required String familyId, required String pregnancyId, PregnancyHelpItem? item}) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _HelpSheet(familyId: familyId, pregnancyId: pregnancyId, item: item),
    );

class _HelpSheet extends ConsumerStatefulWidget {
  const _HelpSheet({required this.familyId, required this.pregnancyId, this.item});

  final String familyId;
  final String pregnancyId;
  final PregnancyHelpItem? item;

  @override
  ConsumerState<_HelpSheet> createState() => _HelpSheetState();
}

class _HelpSheetState extends ConsumerState<_HelpSheet> {
  late final _text = TextEditingController(text: widget.item?.text ?? '');
  late DateTime? _day = widget.item?.day;
  bool _busy = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function(PregnancyHelpRepository r) fn) async {
    final l10n = AppLocalizations.of(context);
    setState(() => _busy = true);
    try {
      await fn(ref.read(pregnancyHelpRepositoryProvider));
      ref.invalidate(pregnancyHelpProvider((familyId: widget.familyId, pregnancyId: widget.pregnancyId)));
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(pregnancyErrorText(l10n, e))));
      }
    }
  }

  Future<void> _pickDay() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _day ?? now,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 365)),
    );
    if (picked != null) setState(() => _day = picked);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final item = widget.item;
    final f = widget.familyId, p = widget.pregnancyId;
    final day = _day == null ? null : DateFormat('EEE d MMM', Localizations.localeOf(context).toLanguageTag()).format(_day!);
    return Padding(
      padding: EdgeInsets.fromLTRB(HallySpace.lg, 0, HallySpace.lg, MediaQuery.viewInsetsOf(context).bottom + HallySpace.lg),
      child: SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(item == null ? l10n.helpPregAdd : l10n.helpPregEdit, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: HallySpace.md),
          TextField(
            key: const Key('helpPreg.sheet.text'),
            controller: _text,
            maxLength: 80,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(hintText: l10n.helpPregTextHint),
            onChanged: (_) => setState(() {}),
          ),
          Wrap(spacing: HallySpace.sm, crossAxisAlignment: WrapCrossAlignment.center, children: [
            ActionChip(
              key: const Key('helpPreg.sheet.day'),
              avatar: const Icon(HallyIcons.calendarBlank, size: 18),
              label: Text(day ?? l10n.helpPregDay),
              onPressed: _pickDay,
            ),
            if (_day != null)
              IconButton(
                  key: const Key('helpPreg.sheet.clearDay'), onPressed: () => setState(() => _day = null), icon: const Icon(HallyIcons.x, size: 18)),
          ]),
          const SizedBox(height: HallySpace.lg),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              key: const Key('helpPreg.sheet.save'),
              onPressed: _busy || _text.text.trim().isEmpty
                  ? null
                  : () => _run((r) => item == null ? r.add(f, p, _text.text.trim(), _day) : r.update(f, p, item.id, _text.text.trim(), _day)),
              child: Text(l10n.helpPregSave),
            ),
          ),
          if (item != null) ...[
            const SizedBox(height: HallySpace.sm),
            Center(
              child: TextButton.icon(
                key: const Key('helpPreg.sheet.delete'),
                style: TextButton.styleFrom(foregroundColor: HallyColors.error),
                onPressed: _busy ? null : () => _run((r) => r.delete(f, p, item.id)),
                icon: const Icon(HallyIcons.trash, size: 18),
                label: Text(l10n.helpPregDelete),
              ),
            ),
          ],
        ]),
      ),
    );
  }
}

/// "Nasılsın?" on her own Bebeğimiz day: three drawn faces. "Destek lazım" asks whether to let her partner know.
class PregnancyFeelingCard extends ConsumerWidget {
  const PregnancyFeelingCard({super.key, required this.familyId, required this.pregnancy});

  final String familyId;
  final Pregnancy pregnancy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!pregnancy.mine) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final key = (familyId: familyId, pregnancyId: pregnancy.id);
    final feeling = ref.watch(pregnancyFeelingProvider(key)).value;
    final shares = pregnancy.sharing?.values.contains(PregnancyView.full) ?? false;

    Future<void> answer(PregnancyFeelingKind k) async {
      var tell = false;
      if (k == PregnancyFeelingKind.needSupport && shares) {
        tell = await showModalBottomSheet<bool>(context: context, showDragHandle: true, builder: (_) => const _TellSheet()) ?? false;
      }
      try {
        await ref.read(pregnancyHelpRepositoryProvider).answer(familyId, pregnancy.id, k, tell: tell);
        ref.invalidate(pregnancyFeelingProvider(key));
      } catch (e) {
        if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(pregnancyErrorText(l10n, e))));
      }
    }

    return Padding(
      padding: const EdgeInsets.only(top: HallySpace.md),
      child: Card(
        key: const Key('pregnancyToday.feeling'),
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(HallySpace.md),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Flexible(child: Text(l10n.feelTitle, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
              const SizedBox(width: HallySpace.sm),
              Icon(HallyIcons.lock, size: 14, color: theme.colorScheme.onSurfaceVariant),
              const SizedBox(width: 2),
              Flexible(child: Text(l10n.feelOnlyYou, style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant))),
            ]),
            const SizedBox(height: HallySpace.sm + 2),
            IntrinsicHeight(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final (n, k) in PregnancyFeelingKind.values.indexed) ...[
                  if (n > 0) const SizedBox(width: HallySpace.sm),
                  Expanded(
                    child: HallyPressable(
                      key: Key('feel.${k.wire}'),
                      onTap: () => answer(k),
                      child: AnimatedContainer(
                        duration: HallyMotion.fast,
                        padding: const EdgeInsets.symmetric(vertical: HallySpace.sm + 2, horizontal: 4),
                        decoration: BoxDecoration(
                          color: HallyColors.softOf(k.color, b),
                          borderRadius: BorderRadius.circular(HallyRadius.md),
                          border: Border.all(color: feeling?.today == k ? HallyColors.readableOn(k.color, b) : Colors.transparent, width: 2),
                        ),
                        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                          HallyMoodFace(kind: k.face, size: 36),
                          const SizedBox(height: 6),
                          Text(k.label(l10n),
                              textAlign: TextAlign.center, maxLines: 2, style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
                        ]),
                      ),
                    ),
                  ),
                ],
              ]),
            ),
            const SizedBox(height: HallySpace.sm),
            Text(
              feeling?.told == true ? l10n.feelTold : (shares ? l10n.feelSupportNote : l10n.feelPrivateNote),
              key: const Key('feel.note'),
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ]),
        ),
      ),
    );
  }
}

class _TellSheet extends StatelessWidget {
  const _TellSheet();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(HallySpace.lg, 0, HallySpace.lg, HallySpace.lg),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(l10n.feelTellTitle, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: HallySpace.sm),
        Text(l10n.feelTellBody, style: theme.textTheme.bodyMedium),
        const SizedBox(height: HallySpace.lg),
        SizedBox(
          width: double.infinity,
          child: FilledButton(key: const Key('feel.tell.yes'), onPressed: () => Navigator.of(context).pop(true), child: Text(l10n.feelTellYes)),
        ),
        const SizedBox(height: HallySpace.sm),
        SizedBox(
          width: double.infinity,
          child: TextButton(key: const Key('feel.tell.no'), onPressed: () => Navigator.of(context).pop(false), child: Text(l10n.feelTellNo)),
        ),
      ]),
    );
  }
}

/// For someone who sees only the countdown, under the countdown on Today: the open help items (theirs first) with
/// "Ben alırım", and "Tümünü gör".
class PregnancyHelpPreview extends ConsumerWidget {
  const PregnancyHelpPreview({super.key, required this.familyId, required this.pregnancyId, this.max = 3});

  final String familyId;
  final String pregnancyId;
  final int max;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final key = (familyId: familyId, pregnancyId: pregnancyId);
    final items = ref.watch(pregnancyHelpProvider(key)).value;
    final me = ref.watch(meProvider).value?.id;
    final open = [
      ...?items?.where((h) => !h.done && h.claimedByUserId == me && me != null),
      ...?items?.where((h) => !h.done && h.claimedByUserId == null),
    ];
    if (open.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final free = open.where((h) => h.claimedByUserId == null).length;

    Future<void> run(Future<void> Function(PregnancyHelpRepository r) fn) async {
      final messenger = ScaffoldMessenger.of(context);
      try {
        await fn(ref.read(pregnancyHelpRepositoryProvider));
        ref.invalidate(pregnancyHelpProvider(key));
      } catch (e) {
        messenger.showSnackBar(SnackBar(content: Text(pregnancyErrorText(l10n, e))));
      }
    }

    return Column(key: Key('pregnancyStrip.help.$pregnancyId'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      HallySectionHeader(
        title: l10n.helpPregTitle,
        color: HallyModule.kids,
        count: free,
        action: TextButton(
          key: Key('pregnancyStrip.helpAll.$pregnancyId'),
          style: TextButton.styleFrom(minimumSize: const Size(0, 44)),
          onPressed: () => context.push('/pregnancy/$pregnancyId/help'),
          child: Text(l10n.helpPregSeeAll),
        ),
      ),
      Card(
        margin: EdgeInsets.zero,
        child: Column(children: [
          for (final (n, h) in open.take(max).indexed) ...[
            if (n > 0) const Divider(height: 1, indent: HallySpace.md, endIndent: HallySpace.md),
            _HelpTile(
              item: h,
              me: me,
              canTake: true,
              canEdit: false,
              onTake: (take) => run((r) => r.claim(familyId, pregnancyId, h.id, take: take)),
              onDone: (v) => run((r) => r.done(familyId, pregnancyId, h.id, v)),
              onEdit: () {},
            ),
          ],
        ]),
      ),
    ]);
  }
}
