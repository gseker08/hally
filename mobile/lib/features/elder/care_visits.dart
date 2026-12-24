import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api/api_client.dart';
import '../../core/api/api_error_text.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../family/children.dart';
import '../family/family_repository.dart';
import '../health/health_repository.dart';
import 'elder.dart';
import 'package:hally/core/design/icons.dart';

/// Monday first, as the server's rota is ordered.
const visitDays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

String visitDayName(String locale, String day) => DateFormat.EEEE(locale).format(DateTime(2024, 1, 1 + visitDays.indexOf(day)));

class VisitPlanRow {
  const VisitPlanRow({this.id, required this.day, required this.userId, this.userName = '', required this.kind, this.note, this.doneAt});

  factory VisitPlanRow.fromJson(Map<String, dynamic> j) => VisitPlanRow(
        id: j['id'] as String,
        day: j['day'] as String,
        userId: j['userId'] as String,
        userName: j['userName'] as String? ?? '',
        kind: j['kind'] as String,
        note: j['note'] as String?,
        doneAt: j['doneAt'] == null ? null : DateTime.parse(j['doneAt'] as String).toLocal(),
      );

  final String? id;
  final String day;
  final String userId;
  final String userName;

  /// "Call" or "Visit".
  final String kind;
  final String? note;

  /// This week's call or visit by that person, on or after that day.
  final DateTime? doneAt;

  Map<String, dynamic> toJson() => {'day': day, 'userId': userId, 'kind': kind, 'note': note};
}

class VisitLog {
  const VisitLog({required this.id, required this.userId, required this.userName, required this.kind, this.note, required this.at});

  factory VisitLog.fromJson(Map<String, dynamic> j) => VisitLog(
        id: j['id'] as String,
        userId: j['userId'] as String,
        userName: j['userName'] as String? ?? '',
        kind: j['kind'] as String,
        note: j['note'] as String?,
        at: DateTime.parse(j['at'] as String).toLocal(),
      );

  final String id;
  final String userId;
  final String userName;
  final String kind;
  final String? note;
  final DateTime at;
}

class Visits {
  const Visits({required this.personId, this.plan = const [], this.lastVisitAt, this.lastCallAt, this.recent = const []});

  factory Visits.fromJson(Map<String, dynamic> j) => Visits(
        personId: j['personId'] as String,
        plan: [for (final p in j['plan'] as List) VisitPlanRow.fromJson(p as Map<String, dynamic>)],
        lastVisitAt: j['lastVisitAt'] == null ? null : DateTime.parse(j['lastVisitAt'] as String).toLocal(),
        lastCallAt: j['lastCallAt'] == null ? null : DateTime.parse(j['lastCallAt'] as String).toLocal(),
        recent: [for (final l in j['recent'] as List) VisitLog.fromJson(l as Map<String, dynamic>)],
      );

  final String personId;
  final List<VisitPlanRow> plan;
  final DateTime? lastVisitAt;
  final DateTime? lastCallAt;

  /// The last 30 days, newest first.
  final List<VisitLog> recent;
}

class EmergencyMedication {
  const EmergencyMedication({required this.name, this.dose, this.times = const []});

  final String name;
  final String? dose;
  final List<String> times;
}

/// "Acil durum kartı": only what the family entered.
class EmergencyCard {
  const EmergencyCard({
    required this.personId,
    required this.firstName,
    this.age,
    this.bloodType,
    this.conditions,
    this.allergies,
    this.medications = const [],
    this.doctorName,
    this.doctorPhone,
    this.notes,
    this.contacts = const [],
  });

  factory EmergencyCard.fromJson(Map<String, dynamic> j) => EmergencyCard(
        personId: j['personId'] as String,
        firstName: j['firstName'] as String,
        age: j['age'] as int?,
        bloodType: j['bloodType'] as String?,
        conditions: j['conditions'] as String?,
        allergies: j['allergies'] as String?,
        medications: [
          for (final m in j['medications'] as List)
            EmergencyMedication(
                name: (m as Map<String, dynamic>)['name'] as String,
                dose: m['dose'] as String?,
                times: [for (final t in m['times'] as List? ?? const []) t as String]),
        ],
        doctorName: j['doctorName'] as String?,
        doctorPhone: j['doctorPhone'] as String?,
        notes: j['notes'] as String?,
        contacts: [for (final c in j['contacts'] as List) EmergencyContact.fromJson(c as Map<String, dynamic>)],
      );

  final String personId;
  final String firstName;
  final int? age;
  final String? bloodType;
  final String? conditions;
  final String? allergies;
  final List<EmergencyMedication> medications;
  final String? doctorName;
  final String? doctorPhone;
  final String? notes;
  final List<EmergencyContact> contacts;
}

class EmergencyShare {
  const EmergencyShare({required this.url, required this.shareText, required this.whatsAppUrl, required this.expiresAt});

  final String url;
  final String shareText;
  final String whatsAppUrl;
  final DateTime expiresAt;
}

abstract interface class CareVisitsRepository {
  Future<Visits> visits(String familyId, String personId);
  Future<Visits> savePlan(String familyId, String personId, List<VisitPlanRow> rows);

  /// "Aradım" (Call) / "Ziyaret ettim" (Visit).
  Future<Visits> done(String familyId, String personId, String kind, {String? note});
  Future<Visits> deleteLog(String familyId, String personId, String logId);
  Future<EmergencyCard> emergencyCard(String familyId, String personId);

  /// A link that lives 24 hours, for a hospital or a neighbour.
  Future<EmergencyShare> shareEmergencyCard(String familyId, String personId);
}

class ApiCareVisitsRepository implements CareVisitsRepository {
  ApiCareVisitsRepository(this._api);

  final ApiClient _api;

  Future<T> _call<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }

  String _u(String familyId, String personId) => '/api/v1/families/$familyId/children/$personId';

  Future<Visits> _visits(Future<dynamic> Function() fn) => _call(() async => Visits.fromJson((await fn()).data as Map<String, dynamic>));

  @override
  Future<Visits> visits(String familyId, String personId) => _visits(() => _api.dio.get<Map<String, dynamic>>('${_u(familyId, personId)}/visits'));

  @override
  Future<Visits> savePlan(String familyId, String personId, List<VisitPlanRow> rows) => _visits(
      () => _api.dio.put<Map<String, dynamic>>('${_u(familyId, personId)}/visits/plan', data: {'items': [for (final r in rows) r.toJson()]}));

  @override
  Future<Visits> done(String familyId, String personId, String kind, {String? note}) =>
      _visits(() => _api.dio.post<Map<String, dynamic>>('${_u(familyId, personId)}/visits/done', data: {'kind': kind, 'note': note}));

  @override
  Future<Visits> deleteLog(String familyId, String personId, String logId) =>
      _visits(() => _api.dio.delete<Map<String, dynamic>>('${_u(familyId, personId)}/visits/log/$logId'));

  @override
  Future<EmergencyCard> emergencyCard(String familyId, String personId) => _call(() async {
        final res = await _api.dio.get<Map<String, dynamic>>('${_u(familyId, personId)}/emergency-card');
        return EmergencyCard.fromJson(res.data!);
      });

  @override
  Future<EmergencyShare> shareEmergencyCard(String familyId, String personId) => _call(() async {
        final res = await _api.dio.post<Map<String, dynamic>>('${_u(familyId, personId)}/emergency-card/share', data: const <String, Object?>{});
        final d = res.data!;
        return EmergencyShare(
            url: d['url'] as String,
            shareText: d['shareText'] as String,
            whatsAppUrl: d['whatsAppUrl'] as String,
            expiresAt: DateTime.parse(d['expiresAt'] as String).toLocal());
      });
}

final careVisitsRepositoryProvider = Provider<CareVisitsRepository>((ref) => ApiCareVisitsRepository(ref.watch(apiClientProvider)));

final visitsProvider = FutureProvider.autoDispose.family<Visits, (String, String)>((ref, key) {
  return ref.watch(careVisitsRepositoryProvider).visits(key.$1, key.$2);
});

final emergencyCardProvider = FutureProvider.autoDispose.family<EmergencyCard, (String, String)>((ref, key) {
  return ref.watch(careVisitsRepositoryProvider).emergencyCard(key.$1, key.$2);
});

/// Opens "WhatsApp ile gönder" (or any app) without failing when WhatsApp is missing.
typedef ShareOpener = Future<void> Function(EmergencyShare share, {required bool whatsApp});

final emergencyShareOpenerProvider = Provider<ShareOpener>((ref) => (share, {required whatsApp}) async {
      if (whatsApp && await launchUrl(Uri.parse(share.whatsAppUrl), mode: LaunchMode.externalApplication)) return;
      await SharePlus.instance.share(ShareParams(text: share.shareText));
    });

/// The person the screen is about: the given one, else the active relative, else the first.
ChildProfile? _person(WidgetRef ref, FamilyDetails family, String? personId) =>
    family.elders.where((e) => e.id == personId).firstOrNull ?? ref.watch(activeElderProvider(family.id)) ?? family.elders.firstOrNull;

void _say(BuildContext context, String text) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(text)));

String _ago(AppLocalizations l10n, DateTime? at) {
  if (at == null) return l10n.visitNever;
  final today = DateUtils.dateOnly(DateTime.now());
  final days = today.difference(DateUtils.dateOnly(at)).inDays;
  return days == 0 ? l10n.visitToday : l10n.visitDaysAgo(days);
}

/// "Ziyaret sırası": who calls or visits this week, "Aradım" / "Ziyaret ettim", and the last 30 days.
class VisitsScreen extends ConsumerStatefulWidget {
  const VisitsScreen({super.key, this.personId});

  final String? personId;

  @override
  ConsumerState<VisitsScreen> createState() => _VisitsScreenState();
}

class _VisitsScreenState extends ConsumerState<VisitsScreen> {
  bool _busy = false;

  Future<void> _act(String familyId, String personId, Future<Visits> Function(CareVisitsRepository r) action, {String? done}) async {
    setState(() => _busy = true);
    try {
      await action(ref.read(careVisitsRepositoryProvider));
      ref.invalidate(visitsProvider((familyId, personId)));
      if (done != null && mounted) _say(context, done);
    } catch (e) {
      if (mounted) _say(context, apiErrorText(AppLocalizations.of(context), e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final me = ref.watch(meProvider).value;
    final familyId = me?.primaryFamily?.id;
    final family = familyId == null ? null : ref.watch(familyProvider(familyId)).value;
    if (family == null || me == null) return const Scaffold(body: HallyLoading());
    final person = _person(ref, family, widget.personId);
    if (person == null) return Scaffold(appBar: AppBar(), body: _noPerson(l10n, caregiver: ref.watch(isCaregiverProvider)));
    final name = elderName(l10n, person);
    final parent = !ref.watch(isCaregiverProvider);
    final key = (family.id, person.id);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.visitTitle(name))),
      body: ref.watch(visitsProvider(key)).when(
            loading: () => const HallyLoading(),
            error: (e, _) => HallyErrorState(error: e, onRetry: () => ref.invalidate(visitsProvider(key))),
            data: (v) {
              final today = visitDays[DateTime.now().weekday - 1];
              final overdue = v.lastVisitAt == null || DateTime.now().difference(v.lastVisitAt!).inDays >= 7;
              return ListView(
                key: const Key('visits'),
                padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, 120),
                children: [
                  Row(children: [
                    Expanded(
                        child: _Stat(
                            icon: HallyIcons.house,
                            label: l10n.visitLastVisit,
                            value: _ago(l10n, v.lastVisitAt),
                            warn: overdue && v.plan.any((p) => p.kind == 'Visit'))),
                    const SizedBox(width: HallySpace.sm),
                    Expanded(child: _Stat(icon: HallyIcons.phone, label: l10n.visitLastCall, value: _ago(l10n, v.lastCallAt))),
                  ]),
                  const SizedBox(height: HallySpace.md),
                  Row(children: [
                    Expanded(
                      child: FilledButton.icon(
                        key: const Key('visit.called'),
                        onPressed: _busy ? null : () => _act(family.id, person.id, (r) => r.done(family.id, person.id, 'Call'), done: l10n.visitSaved),
                        icon: const Icon(HallyIcons.phone),
                        label: HallySegmentLabel(l10n.visitCalled),
                      ),
                    ),
                    const SizedBox(width: HallySpace.sm),
                    Expanded(
                      child: FilledButton.tonalIcon(
                        key: const Key('visit.visited'),
                        onPressed: _busy ? null : () => _act(family.id, person.id, (r) => r.done(family.id, person.id, 'Visit'), done: l10n.visitSaved),
                        icon: const Icon(HallyIcons.house),
                        label: HallySegmentLabel(l10n.visitVisited),
                      ),
                    ),
                  ]),
                  HallySectionHeader(
                    title: l10n.visitPlanTitle,
                    color: HallyColors.sage,
                    action: parent
                        ? TextButton(
                            key: const Key('visit.editPlan'),
                            onPressed: () => showModalBottomSheet<void>(
                                context: context,
                                isScrollControlled: true,
                                showDragHandle: true,
                                useRootNavigator: true,
                                builder: (_) => VisitPlanSheet(familyId: family.id, personId: person.id, initial: v.plan)),
                            child: Text(v.plan.isEmpty ? l10n.visitPlanCreate : l10n.healthEdit))
                        : null,
                  ),
                  if (v.plan.isEmpty)
                    Card(child: Padding(padding: const EdgeInsets.all(HallySpace.md), child: Text(l10n.visitPlanEmpty)))
                  else
                    Card(
                      child: Column(children: [
                        for (final p in v.plan)
                          ListTile(
                            key: Key('visit.plan.${p.id}'),
                            leading: HallyIconBadge(
                                icon: p.kind == 'Call' ? HallyIcons.phone : HallyIcons.house,
                                color: p.day == today ? theme.colorScheme.primary : HallyColors.sage,
                                size: 36),
                            title: Text('${visitDayName(locale, p.day)} · ${p.userId == me.id ? l10n.visitYou : p.userName}'),
                            subtitle: Text([p.kind == 'Call' ? l10n.visitKindCall : l10n.visitKindVisit, if (p.note != null) p.note!].join(' · ')),
                            trailing: p.doneAt != null
                                ? Icon(HallyIcons.checkCircle, color: HallyColors.accent(HallyColors.mintDeep, Theme.of(context).brightness), semanticLabel: l10n.visitDone)
                                : p.day == today
                                    ? Text(l10n.visitTodayTurn, style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.primary, fontWeight: FontWeight.w700))
                                    : null,
                          ),
                      ]),
                    ),
                  Padding(
                    padding: const EdgeInsets.only(top: HallySpace.xs),
                    child: Text(l10n.visitPlanNote, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                  ),
                  HallySectionHeader(title: l10n.visitRecent, color: HallyColors.mist),
                  if (v.recent.isEmpty) Text(l10n.visitRecentEmpty),
                  for (final l in v.recent)
                    Dismissible(
                      key: Key('visit.log.${l.id}'),
                      direction: l.userId == me.id || parent ? DismissDirection.endToStart : DismissDirection.none,
                      onDismissed: (_) => _act(family.id, person.id, (r) => r.deleteLog(family.id, person.id, l.id)),
                      background: Container(
                          alignment: Alignment.centerRight,
                          padding: const EdgeInsets.symmetric(horizontal: HallySpace.lg),
                          child: const Icon(HallyIcons.trash)),
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(l.kind == 'Call' ? HallyIcons.phone : HallyIcons.house, color: HallyColors.sage),
                        title: Text(l.kind == 'Call' ? l10n.visitLogCall(l.userName) : l10n.visitLogVisit(l.userName)),
                        subtitle: Text(DateFormat.MMMEd(locale).add_Hm().format(l.at)),
                      ),
                    ),
                ],
              );
            },
          ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.icon, required this.label, required this.value, this.warn = false});

  final IconData icon;
  final String label;
  final String value;
  final bool warn;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = warn ? HallyColors.apricot : HallyColors.sage;
    return Container(
      padding: const EdgeInsets.all(HallySpace.md),
      decoration: BoxDecoration(color: HallyColors.softOf(color, theme.brightness), borderRadius: BorderRadius.circular(HallyRadius.md)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, color: color),
        const SizedBox(height: 6),
        Text(label, style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        Text(value, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
      ]),
    );
  }
}

/// Edits the weekly rota: a day, a person and "Ara" or "Ziyaret" per row.
class VisitPlanSheet extends ConsumerStatefulWidget {
  const VisitPlanSheet({super.key, required this.familyId, required this.personId, required this.initial});

  final String familyId;
  final String personId;
  final List<VisitPlanRow> initial;

  @override
  ConsumerState<VisitPlanSheet> createState() => _VisitPlanSheetState();
}

class _VisitPlanSheetState extends ConsumerState<VisitPlanSheet> {
  late final List<VisitPlanRow> _rows = List.of(widget.initial);
  bool _busy = false;
  String? _error;

  void _set(int i, {String? day, String? userId, String? kind}) => setState(() {
        final r = _rows[i];
        _rows[i] = VisitPlanRow(day: day ?? r.day, userId: userId ?? r.userId, kind: kind ?? r.kind, note: r.note);
      });

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(careVisitsRepositoryProvider).savePlan(widget.familyId, widget.personId, _rows);
      ref.invalidate(visitsProvider((widget.familyId, widget.personId)));
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = apiErrorText(AppLocalizations.of(context), e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final me = ref.watch(meProvider).value;
    final members = ref.watch(familyProvider(widget.familyId)).value?.members ?? const <FamilyMember>[];
    return Padding(
      padding: EdgeInsets.fromLTRB(HallySpace.lg, 0, HallySpace.lg, HallySpace.lg + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(l10n.visitPlanTitle, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            Text(l10n.visitPlanHint, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            const SizedBox(height: HallySpace.sm),
            for (var i = 0; i < _rows.length; i++)
              Card(
                key: Key('visit.row.$i'),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(HallySpace.sm, HallySpace.xs, 0, HallySpace.sm),
                  child: Column(children: [
                    Row(children: [
                      Expanded(
                        child: DropdownButton<String>(
                          key: Key('visit.day.$i'),
                          isExpanded: true,
                          underline: const SizedBox(),
                          value: _rows[i].day,
                          items: [for (final d in visitDays) DropdownMenuItem(value: d, child: Text(visitDayName(locale, d)))],
                          onChanged: (d) => _set(i, day: d),
                        ),
                      ),
                      const SizedBox(width: HallySpace.sm),
                      Expanded(
                        child: DropdownButton<String>(
                          key: Key('visit.who.$i'),
                          isExpanded: true,
                          underline: const SizedBox(),
                          value: members.any((m) => m.userId == _rows[i].userId) ? _rows[i].userId : null,
                          items: [
                            for (final m in members)
                              DropdownMenuItem(value: m.userId, child: Text(m.userId == me?.id ? l10n.visitYou : m.displayName.split(' ').first, overflow: TextOverflow.ellipsis)),
                          ],
                          onChanged: (u) => _set(i, userId: u),
                        ),
                      ),
                      IconButton(
                        tooltip: l10n.visitRowDelete,
                        icon: const Icon(HallyIcons.x),
                        onPressed: () => setState(() => _rows.removeAt(i)),
                      ),
                    ]),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: SegmentedButton<String>(
                        key: Key('visit.kind.$i'),
                        showSelectedIcon: false,
                        segments: [
                          ButtonSegment(value: 'Call', icon: const Icon(HallyIcons.phone, size: 18), label: HallySegmentLabel(l10n.visitKindCall)),
                          ButtonSegment(value: 'Visit', icon: const Icon(HallyIcons.house, size: 18), label: HallySegmentLabel(l10n.visitKindVisit)),
                        ],
                        selected: {_rows[i].kind},
                        onSelectionChanged: (s) => _set(i, kind: s.first),
                      ),
                    ),
                  ]),
                ),
              ),
            if (_rows.length < 21)
              OutlinedButton.icon(
                key: const Key('visit.addRow'),
                onPressed: me == null
                    ? null
                    : () => setState(() => _rows.add(VisitPlanRow(
                        day: _rows.isEmpty ? visitDays[DateTime.now().weekday - 1] : visitDays[(visitDays.indexOf(_rows.last.day) + 1) % 7],
                        userId: me.id,
                        kind: 'Call'))),
                icon: const Icon(HallyIcons.plus),
                label: Text(l10n.visitRowAdd),
              ),
            if (_error != null) Text(_error!, style: theme.textTheme.bodySmall?.copyWith(color: HallyColors.accent(HallyColors.error, theme.brightness))),
            const SizedBox(height: HallySpace.md),
            FilledButton(key: const Key('visit.savePlan'), onPressed: _busy ? null : _save, child: Text(l10n.eventSave)),
          ],
        ),
      ),
    );
  }
}

/// "Acil durum kartı": big and plain, tap-to-call, and a 24-hour link for a hospital or a neighbour.
class EmergencyCardScreen extends ConsumerStatefulWidget {
  const EmergencyCardScreen({super.key, this.personId});

  final String? personId;

  @override
  ConsumerState<EmergencyCardScreen> createState() => _EmergencyCardScreenState();
}

class _EmergencyCardScreenState extends ConsumerState<EmergencyCardScreen> {
  bool _sharing = false;

  Future<void> _share(String familyId, String personId, {required bool whatsApp}) async {
    setState(() => _sharing = true);
    try {
      final share = await ref.read(careVisitsRepositoryProvider).shareEmergencyCard(familyId, personId);
      await ref.read(emergencyShareOpenerProvider)(share, whatsApp: whatsApp);
    } catch (e) {
      if (mounted) _say(context, apiErrorText(AppLocalizations.of(context), e));
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    final family = familyId == null ? null : ref.watch(familyProvider(familyId)).value;
    if (family == null) return const Scaffold(body: HallyLoading());
    final person = _person(ref, family, widget.personId);
    if (person == null) return Scaffold(appBar: AppBar(), body: _noPerson(l10n, caregiver: ref.watch(isCaregiverProvider)));
    final parent = !ref.watch(isCaregiverProvider);
    final key = (family.id, person.id);

    Widget row(String label, String? value, {bool strong = false}) => value == null || value.trim().isEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(bottom: HallySpace.sm),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              Text(value,
                  style: theme.textTheme.titleMedium?.copyWith(fontWeight: strong ? FontWeight.w700 : FontWeight.w600, color: strong ? HallyColors.error : null)),
            ]),
          );

    return Scaffold(
      appBar: AppBar(title: Text(l10n.emergencyTitle)),
      body: ref.watch(emergencyCardProvider(key)).when(
            loading: () => const HallyLoading(),
            error: (e, _) => HallyErrorState(error: e, onRetry: () => ref.invalidate(emergencyCardProvider(key))),
            data: (c) => ListView(
              key: const Key('emergency'),
              padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, 120),
              children: [
                Container(
                  padding: const EdgeInsets.all(HallySpace.lg),
                  decoration: BoxDecoration(color: theme.colorScheme.primary, borderRadius: BorderRadius.circular(HallyRadius.lg)),
                  child: Row(children: [
                    ChildBadge(child: person, size: 56),
                    const SizedBox(width: HallySpace.md),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(c.firstName, style: theme.textTheme.headlineSmall?.copyWith(color: theme.colorScheme.onPrimary, fontWeight: FontWeight.w700)),
                        Text(
                            [if (c.age != null) l10n.elderAge(c.age!), if (c.bloodType != null) l10n.emergencyBlood(c.bloodType!)].join(' · '),
                            style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.onPrimary.withValues(alpha: .9))),
                      ]),
                    ),
                  ]),
                ),
                const SizedBox(height: HallySpace.md),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(HallySpace.md),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      row(l10n.healthAllergies, c.allergies, strong: true),
                      row(l10n.healthConditions, c.conditions),
                      row(l10n.emergencyMedications,
                          c.medications.isEmpty ? null : c.medications.map((m) => [m.name, if (m.dose != null) m.dose!, if (m.times.isNotEmpty) m.times.join(', ')].join(' · ')).join('\n')),
                      row(l10n.healthDoctor, [c.doctorName, c.doctorPhone].whereType<String>().join(' · ')),
                      row(l10n.healthNotes, c.notes),
                      if (c.allergies == null && c.conditions == null && c.medications.isEmpty && c.doctorName == null)
                        Text(l10n.emergencyEmpty, style: theme.textTheme.bodyMedium),
                      if (parent)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            key: const Key('emergency.editHealth'),
                            onPressed: () {
                              ref.read(childFilterProvider.notifier).state = person.id;
                              context.push('/health');
                            },
                            icon: const Icon(HallyIcons.pencilSimple, size: 18),
                            label: Text(l10n.emergencyEditHealth),
                          ),
                        ),
                    ]),
                  ),
                ),
                HallySectionHeader(
                  title: l10n.emergencyContacts,
                  color: HallyColors.error,
                  action: parent
                      ? TextButton(
                          key: const Key('emergency.editContacts'),
                          onPressed: () => showModalBottomSheet<void>(
                              context: context,
                              isScrollControlled: true,
                              showDragHandle: true,
                              useRootNavigator: true,
                              builder: (_) => EmergencyContactsSheet(familyId: family.id, personId: person.id, initial: c.contacts)),
                          child: Text(c.contacts.isEmpty ? l10n.emergencyContactsAdd : l10n.healthEdit))
                      : null,
                ),
                if (c.contacts.isEmpty) Text(l10n.emergencyContactsEmpty),
                for (final p in c.contacts)
                  Card(
                    child: ListTile(
                      leading: const HallyIconBadge(icon: HallyIcons.phone, color: HallyColors.error, size: 36),
                      title: Text(p.relation == null ? p.name : '${p.name} (${p.relation})'),
                      subtitle: Text(p.phone, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                      onTap: () => launchUrl(Uri(scheme: 'tel', path: p.phone.replaceAll(RegExp(r'[^0-9+]'), ''))),
                    ),
                  ),
                const SizedBox(height: HallySpace.lg),
                if (parent) ...[
                  FilledButton.icon(
                    key: const Key('emergency.whatsapp'),
                    onPressed: _sharing ? null : () => _share(family.id, person.id, whatsApp: true),
                    icon: const Icon(HallyIcons.paperPlaneRight),
                    label: Text(l10n.emergencyShareWhatsApp),
                  ),
                  const SizedBox(height: HallySpace.sm),
                  OutlinedButton.icon(
                    key: const Key('emergency.share'),
                    onPressed: _sharing ? null : () => _share(family.id, person.id, whatsApp: false),
                    icon: const Icon(HallyIcons.export),
                    label: Text(l10n.emergencyShareOther),
                  ),
                  const SizedBox(height: HallySpace.xs),
                  Text(l10n.emergencyShareNote, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                ],
                const SizedBox(height: HallySpace.sm),
                Text(l10n.healthDisclaimer, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              ],
            ),
          ),
    );
  }
}

/// "Acil durumda arayın": up to five names and numbers, in order.
class EmergencyContactsSheet extends ConsumerStatefulWidget {
  const EmergencyContactsSheet({super.key, required this.familyId, required this.personId, required this.initial});

  final String familyId;
  final String personId;
  final List<EmergencyContact> initial;

  @override
  ConsumerState<EmergencyContactsSheet> createState() => _EmergencyContactsSheetState();
}

class _EmergencyContactsSheetState extends ConsumerState<EmergencyContactsSheet> {
  late final List<(TextEditingController, TextEditingController, TextEditingController)> _rows = [
    for (final c in widget.initial) (TextEditingController(text: c.name), TextEditingController(text: c.relation ?? ''), TextEditingController(text: c.phone)),
    if (widget.initial.isEmpty) (TextEditingController(), TextEditingController(), TextEditingController()),
  ];
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final r in _rows) {
      r.$1.dispose();
      r.$2.dispose();
      r.$3.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    final contacts = [
      for (final r in _rows)
        if (r.$1.text.trim().isNotEmpty || r.$3.text.trim().isNotEmpty)
          EmergencyContact(name: r.$1.text.trim(), relation: r.$2.text.trim().isEmpty ? null : r.$2.text.trim(), phone: r.$3.text.trim()),
    ];
    if (contacts.any((c) => c.name.isEmpty || !RegExp(r'\d').hasMatch(c.phone))) {
      setState(() => _error = l10n.emergencyContactInvalid);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(healthRepositoryProvider).saveContacts(widget.familyId, widget.personId, contacts);
      ref.invalidate(emergencyCardProvider((widget.familyId, widget.personId)));
      ref.invalidate(healthCardProvider((widget.familyId, widget.personId)));
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = apiErrorText(l10n, e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(HallySpace.lg, 0, HallySpace.lg, HallySpace.lg + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(l10n.emergencyContacts, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: HallySpace.sm),
            for (var i = 0; i < _rows.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: HallySpace.sm),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    child: Column(children: [
                      Row(children: [
                        Expanded(
                            flex: 3,
                            child: TextField(
                                key: Key('contact.name.$i'),
                                controller: _rows[i].$1,
                                maxLength: 60,
                                textCapitalization: TextCapitalization.words,
                                decoration: InputDecoration(labelText: l10n.emergencyContactName, counterText: ''))),
                        const SizedBox(width: HallySpace.sm),
                        Expanded(
                            flex: 2,
                            child: TextField(
                                key: Key('contact.relation.$i'),
                                controller: _rows[i].$2,
                                maxLength: 30,
                                decoration: InputDecoration(labelText: l10n.emergencyContactRelation, counterText: ''))),
                      ]),
                      TextField(
                          key: Key('contact.phone.$i'),
                          controller: _rows[i].$3,
                          maxLength: 30,
                          keyboardType: TextInputType.phone,
                          decoration: InputDecoration(labelText: l10n.emergencyContactPhone, counterText: '')),
                    ]),
                  ),
                  IconButton(
                    tooltip: l10n.visitRowDelete,
                    icon: const Icon(HallyIcons.x),
                    onPressed: () => setState(() => _rows.removeAt(i)),
                  ),
                ]),
              ),
            if (_rows.length < 5)
              OutlinedButton.icon(
                key: const Key('contact.add'),
                onPressed: () => setState(() => _rows.add((TextEditingController(), TextEditingController(), TextEditingController()))),
                icon: const Icon(HallyIcons.plus),
                label: Text(l10n.emergencyContactsAdd),
              ),
            if (_error != null) Text(_error!, style: theme.textTheme.bodySmall?.copyWith(color: HallyColors.accent(HallyColors.error, theme.brightness))),
            const SizedBox(height: HallySpace.md),
            FilledButton(key: const Key('contact.save'), onPressed: _busy ? null : _save, child: Text(l10n.eventSave)),
          ],
        ),
      ),
    );
  }
}

/// No loved one to show: a parent can add one; a caregiver or relative only sees that this page isn't theirs.
Widget _noPerson(AppLocalizations l10n, {required bool caregiver}) => caregiver
    ? HallyEmptyState(key: const Key('error.closed'), icon: HallyIcons.lock, title: l10n.errorClosedTitle, body: l10n.errorClosedBody)
    : HallyEmptyState(icon: HallyIcons.heart, title: l10n.elderEmptyTitle, body: l10n.elderEmptyBody);
