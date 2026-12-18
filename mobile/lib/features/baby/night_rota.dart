import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart';
import '../../core/api/api_error_text.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/design/icons.dart';
import '../../core/design/time_picker.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';

enum NightMode {
  off('Off'),
  rotating('Rotating'),
  byDay('ByDay');

  const NightMode(this.api);

  final String api;

  static NightMode parse(String? s) => values.firstWhere((m) => m.api == s, orElse: () => NightMode.off);

  String label(AppLocalizations l10n) => switch (this) {
        NightMode.rotating => l10n.nightRotating,
        NightMode.byDay => l10n.nightByDay,
        NightMode.off => l10n.nightOff,
      };
}

DateTime _day(String s) => DateTime.parse(s);

class NightItem {
  const NightItem({required this.night, this.userId, this.name, this.swapped = false});

  factory NightItem.fromJson(Map<String, dynamic> j) => NightItem(
      night: _day(j['night'] as String), userId: j['userId'] as String?, name: j['name'] as String?, swapped: j['swapped'] as bool? ?? false);

  /// The evening's date (Tuesday night runs into Wednesday morning).
  final DateTime night;
  final String? userId;
  final String? name;
  final bool swapped;
}

class NightPerson {
  const NightPerson(this.userId, this.name);

  final String userId;
  final String name;

  String get first => name.split(' ').first;
}

class NightWakes {
  const NightWakes(this.userId, this.name, this.count);

  final String userId;
  final String name;
  final int count;
}

class NightRota {
  const NightRota({
    this.mode = NightMode.off,
    this.order = const [],
    this.byDay = const [],
    this.remindAt = '22:00',
    required this.tonight,
    this.nights = const [],
    this.wakes = const [],
    this.people = const [],
    this.canEdit = false,
  });

  factory NightRota.fromJson(Map<String, dynamic> j) => NightRota(
        mode: NightMode.parse(j['mode'] as String?),
        order: [for (final o in j['order'] as List? ?? const []) o as String],
        byDay: [for (final d in j['byDay'] as List? ?? const []) d as String?],
        remindAt: j['remindAt'] as String? ?? '22:00',
        tonight: NightItem.fromJson(j['tonight'] as Map<String, dynamic>),
        nights: [for (final n in j['nights'] as List? ?? const []) NightItem.fromJson(n as Map<String, dynamic>)],
        wakes: [
          for (final w in j['wakes'] as List? ?? const [])
            NightWakes((w as Map<String, dynamic>)['userId'] as String, w['name'] as String, w['count'] as int),
        ],
        people: [
          for (final p in j['people'] as List? ?? const []) NightPerson((p as Map<String, dynamic>)['userId'] as String, p['name'] as String),
        ],
        canEdit: j['canEdit'] as bool? ?? false,
      );

  final NightMode mode;
  final List<String> order;

  /// "Gün gün": Monday first, null for nobody.
  final List<String?> byDay;
  final String remindAt;
  final NightItem tonight;
  final List<NightItem> nights;
  final List<NightWakes> wakes;
  final List<NightPerson> people;
  final bool canEdit;

  String nameOf(String id) => people.where((p) => p.userId == id).firstOrNull?.first ?? '';
}

abstract interface class NightRotaRepository {
  Future<NightRota> get(String familyId);
  Future<NightRota> save(String familyId, {required NightMode mode, List<String>? order, List<String?>? byDay, String? remindAt});
  Future<NightRota> swap(String familyId, DateTime night, String userId);
}

class ApiNightRotaRepository implements NightRotaRepository {
  ApiNightRotaRepository(this._api);

  final ApiClient _api;

  Future<T> _call<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }

  String _url(String familyId) => '/api/v1/families/$familyId/night-rota';

  @override
  Future<NightRota> get(String familyId) => _call(() async => NightRota.fromJson((await _api.dio.get<Map<String, dynamic>>(_url(familyId))).data!));

  @override
  Future<NightRota> save(String familyId, {required NightMode mode, List<String>? order, List<String?>? byDay, String? remindAt}) =>
      _call(() async => NightRota.fromJson(
          (await _api.dio.put<Map<String, dynamic>>(_url(familyId), data: {'mode': mode.api, 'order': order, 'byDay': byDay, 'remindAt': remindAt}))
              .data!));

  @override
  Future<NightRota> swap(String familyId, DateTime night, String userId) => _call(() async => NightRota.fromJson((await _api.dio
          .post<Map<String, dynamic>>('${_url(familyId)}/swaps', data: {'night': DateFormat('yyyy-MM-dd').format(night), 'userId': userId}))
      .data!));
}

final nightRotaRepositoryProvider = Provider<NightRotaRepository>((ref) => ApiNightRotaRepository(ref.watch(apiClientProvider)));

final nightRotaProvider =
    FutureProvider.autoDispose.family<NightRota, String>((ref, familyId) => ref.watch(nightRotaRepositoryProvider).get(familyId));

/// "Değiş": pick who gets [night] instead.
Future<void> showNightSwapSheet(BuildContext context, WidgetRef ref, String familyId, NightRota rota, NightItem night) async {
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final picked = await showModalBottomSheet<String>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(HallySpace.lg, 0, HallySpace.lg, HallySpace.sm),
          child: Text(l10n.nightSwapTitle, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
        ),
        for (final p in rota.people.where((p) => p.userId != night.userId))
          ListTile(
            key: Key('night.swapTo.${p.userId}'),
            leading: HallyAvatar(name: p.name, size: 36),
            title: Text(p.name),
            onTap: () => Navigator.of(context).pop(p.userId),
          ),
      ]),
    ),
  );
  if (picked == null) return;
  try {
    await ref.read(nightRotaRepositoryProvider).swap(familyId, night.night, picked);
    ref.invalidate(nightRotaProvider(familyId));
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
  }
}

String _wakesLine(AppLocalizations l10n, NightRota r) => l10n.nightWakesLine(r.wakes.map((w) => '${w.name.split(' ').first} ${w.count}').join(' · '));

/// On Today with a baby: "Bu gece sıra Mert'te" with this week's night wakes and "Değiş".
class NightTonightCard extends ConsumerWidget {
  const NightTonightCard({super.key, required this.familyId});

  final String familyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rota = ref.watch(nightRotaProvider(familyId)).value;
    if (rota == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final me = ref.watch(meProvider).value?.id;
    final t = rota.tonight;
    if (rota.mode == NightMode.off || t.userId == null) {
      if (!rota.canEdit) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(top: HallySpace.sm),
        child: Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const Key('night.setUp'),
            style: TextButton.styleFrom(minimumSize: const Size(0, 44)),
            onPressed: () => context.push('/night-rota'),
            icon: const Icon(HallyIcons.moonStars, size: 18),
            label: Text(rota.mode == NightMode.off ? l10n.nightSetUp : l10n.nightTitle),
          ),
        ),
      );
    }
    final mine = t.userId == me;
    return Padding(
      padding: const EdgeInsets.only(top: HallySpace.md),
      child: Card(
        key: const Key('night.tonight'),
        margin: EdgeInsets.zero,
        child: InkWell(
          borderRadius: BorderRadius.circular(HallyRadius.lg),
          onTap: () => context.push('/night-rota'),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.xs, HallySpace.sm),
            child: Row(children: [
              const HallyIconBadge(icon: HallyIcons.moonStars, color: HallyModule.sleep),
              const SizedBox(width: HallySpace.md),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(mine ? l10n.nightTonightMine : l10n.nightTonightWho(t.name?.split(' ').first ?? ''),
                      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                  if (rota.wakes.isNotEmpty)
                    Text(_wakesLine(l10n, rota), style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                ]),
              ),
              if (rota.canEdit || mine)
                TextButton(
                  key: const Key('night.swap'),
                  style: TextButton.styleFrom(minimumSize: const Size(0, 44)),
                  onPressed: rota.people.isEmpty ? () => context.push('/night-rota') : () => showNightSwapSheet(context, ref, familyId, rota, t),
                  child: Text(l10n.nightSwap),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// "Gece sırası": parents choose Dönüşümlü / Gün gün / Kapalı; everyone sees the coming nights (a caregiver only theirs).
class NightRotaScreen extends ConsumerStatefulWidget {
  const NightRotaScreen({super.key});

  @override
  ConsumerState<NightRotaScreen> createState() => _NightRotaScreenState();
}

class _NightRotaScreenState extends ConsumerState<NightRotaScreen> {
  NightMode? _mode;
  List<String>? _order;
  List<String?>? _byDay;
  String? _remindAt;
  bool _busy = false;

  void _load(NightRota r) {
    _mode ??= r.mode == NightMode.off ? NightMode.rotating : r.mode;
    _order ??= [...r.order];
    _byDay ??= r.byDay.length == 7 ? [...r.byDay] : List<String?>.filled(7, null);
    _remindAt ??= r.remindAt;
  }

  Future<void> _save(String familyId, NightMode mode) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await ref.read(nightRotaRepositoryProvider).save(familyId, mode: mode, order: _order, byDay: _byDay, remindAt: _remindAt);
      ref.invalidate(nightRotaProvider(familyId));
      messenger.showSnackBar(SnackBar(content: Text(mode == NightMode.off ? l10n.nightOffNote : l10n.nightSaved)));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    final me = ref.watch(meProvider).value?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());
    final async = ref.watch(nightRotaProvider(familyId));
    final locale = Localizations.localeOf(context).toLanguageTag();

    return Scaffold(
      appBar: AppBar(title: Text(l10n.nightTitle)),
      body: async.when(
        loading: () => const HallyLoading(),
        error: (e, _) => HallyErrorState(error: e, onRetry: () => ref.invalidate(nightRotaProvider(familyId))),
        data: (r) {
          _load(r);
          final mode = _mode!;
          final nights = Card(
            margin: EdgeInsets.zero,
            child: Column(children: [
              for (final (n, night) in r.nights.indexed) ...[
                if (n > 0) const Divider(height: 1, indent: HallySpace.md, endIndent: HallySpace.md),
                ListTile(
                  key: Key('night.row.$n'),
                  title: Text(DateFormat.EEEE(locale).format(night.night), style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(night.name?.split(' ').first ?? l10n.nightNobody),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (night.swapped)
                      Text(l10n.nightSwappedTag, style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                    if (DateUtils.isSameDay(night.night, r.tonight.night)) ...[
                      const SizedBox(width: HallySpace.sm),
                      _Badge(text: l10n.nightTonightBadge),
                    ],
                  ]),
                  onTap: (r.canEdit || night.userId == me) && r.people.isNotEmpty ? () => showNightSwapSheet(context, ref, familyId, r, night) : null,
                ),
              ],
            ]),
          );

          if (!r.canEdit) {
            return ListView(padding: const EdgeInsets.all(HallySpace.md), children: [
              HallySectionHeader(title: l10n.nightMyNights, color: HallyModule.sleep),
              if (r.nights.isEmpty)
                Text(l10n.nightNoneMine, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant))
              else
                nights,
            ]);
          }

          return ListView(padding: const EdgeInsets.all(HallySpace.md), children: [
            SegmentedButton<NightMode>(
              key: const Key('night.mode'),
              showSelectedIcon: false,
              segments: [
                for (final m in [NightMode.rotating, NightMode.byDay, NightMode.off]) ButtonSegment(value: m, label: HallySegmentLabel(m.label(l10n))),
              ],
              selected: {mode},
              onSelectionChanged: (s) => setState(() => _mode = s.first),
            ),
            const SizedBox(height: HallySpace.md),
            if (mode == NightMode.rotating) ...[
              HallySectionHeader(title: l10n.nightOrder, color: HallyModule.sleep),
              Text(l10n.nightOrderHint, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              const SizedBox(height: HallySpace.sm),
              Wrap(spacing: HallySpace.sm, runSpacing: HallySpace.sm, children: [
                for (final p in r.people)
                  FilterChip(
                    key: Key('night.person.${p.userId}'),
                    avatar: _order!.contains(p.userId)
                        ? CircleAvatar(
                            backgroundColor: HallyColors.accent(HallyModule.sleep, theme.brightness),
                            child: Text('${_order!.indexOf(p.userId) + 1}', style: const TextStyle(color: Colors.white, fontSize: 12)),
                          )
                        : null,
                    showCheckmark: false,
                    label: Text(p.first),
                    selected: _order!.contains(p.userId),
                    onSelected: (on) => setState(() => on ? _order!.add(p.userId) : _order!.remove(p.userId)),
                  ),
              ]),
            ],
            if (mode == NightMode.byDay) ...[
              HallySectionHeader(title: l10n.nightByDay, color: HallyModule.sleep),
              Card(
                margin: EdgeInsets.zero,
                child: Column(children: [
                  for (var d = 0; d < 7; d++) ...[
                    if (d > 0) const Divider(height: 1, indent: HallySpace.md, endIndent: HallySpace.md),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: HallySpace.md),
                      child: Row(children: [
                        Expanded(
                            child:
                                Text(DateFormat.EEEE(locale).format(DateTime(2027, 5, 3 + d)), style: const TextStyle(fontWeight: FontWeight.w700))),
                        DropdownButton<String?>(
                          key: Key('night.day.$d'),
                          value: _byDay![d],
                          underline: const SizedBox.shrink(),
                          items: [
                            DropdownMenuItem<String?>(value: null, child: Text(l10n.nightNobody)),
                            for (final p in r.people) DropdownMenuItem<String?>(value: p.userId, child: Text(p.first)),
                          ],
                          onChanged: (v) => setState(() => _byDay![d] = v),
                        ),
                      ]),
                    ),
                  ],
                ]),
              ),
            ],
            if (mode != NightMode.off) ...[
              const SizedBox(height: HallySpace.md),
              Align(
                alignment: Alignment.centerLeft,
                child: ActionChip(
                  key: const Key('night.remind'),
                  avatar: const Icon(HallyIcons.bell, size: 18),
                  label: Text(l10n.nightRemind(_remindAt!)),
                  onPressed: () async {
                    final parts = _remindAt!.split(':');
                    final t = await showHallyTimePicker(
                        context: context, initialTime: TimeOfDay(hour: int.parse(parts[0]), minute: int.parse(parts[1])), title: l10n.nightTitle);
                    if (t != null) {
                      setState(() => _remindAt = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}');
                    }
                  },
                ),
              ),
            ],
            const SizedBox(height: HallySpace.md),
            FilledButton(
              key: const Key('night.save'),
              onPressed: _busy ? null : () => _save(familyId, mode),
              child: Text(l10n.nightSave),
            ),
            if (r.mode != NightMode.off && r.nights.isNotEmpty) ...[
              const SizedBox(height: HallySpace.lg),
              HallySectionHeader(title: l10n.nightUpcoming, color: HallyModule.sleep),
              nights,
            ],
            if (r.wakes.isNotEmpty) ...[
              const SizedBox(height: HallySpace.lg),
              HallySectionHeader(title: l10n.nightWakesTitle, color: HallyModule.sleep),
              Card(
                key: const Key('night.wakes'),
                margin: EdgeInsets.zero,
                child: Column(children: [
                  for (final w in r.wakes)
                    ListTile(
                      leading: HallyAvatar(name: w.name, size: 32),
                      title: Text(w.name.split(' ').first),
                      trailing: Text(l10n.nightWakesCount(w.count), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                    ),
                ]),
              ),
            ],
            Padding(
              padding: const EdgeInsets.symmetric(vertical: HallySpace.md),
              child: Text(l10n.nightNote(_remindAt!), style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            ),
          ]);
        },
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final b = theme.brightness;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: HallyColors.softOf(HallyModule.sleep, b), borderRadius: BorderRadius.circular(HallyRadius.pill)),
      child:
          Text(text, style: theme.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w700, color: HallyColors.readableOn(HallyModule.sleep, b))),
    );
  }
}
