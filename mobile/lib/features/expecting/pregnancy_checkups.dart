import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/design/icons.dart';
import '../../core/design/time_picker.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../billing/billing_repository.dart';
import '../calendar_sync/calendar_sync.dart';
import '../family/family_repository.dart';
import '../health/photo_reading.dart' show PhotoReadButton, readHealthPhoto, resultTextFromRows;
import 'pregnancy.dart';
import 'pregnancy_kicks.dart' show PregnancyKey;
import 'pregnancy_screens.dart' show PregnancyNotShared, pregnancyErrorText;

/// What kind of visit a check-up is; only picks the icon and the default title.
enum CheckupKind {
  routine('Routine'),
  ultrasound('Ultrasound'),
  test('Test'),
  other('Other');

  const CheckupKind(this.wire);

  final String wire;

  static CheckupKind parse(String? s) => values.where((v) => v.wire == s).firstOrNull ?? CheckupKind.other;

  IconData get icon => switch (this) {
        CheckupKind.routine => HallyIcons.firstAidKit,
        CheckupKind.ultrasound => HallyIcons.scan,
        CheckupKind.test => HallyIcons.drop,
        CheckupKind.other => HallyIcons.clipboardText,
      };

  Color get color => switch (this) {
        CheckupKind.routine => HallyModule.health,
        CheckupKind.ultrasound => HallyColors.lavender,
        CheckupKind.test => HallyColors.cherry,
        CheckupKind.other => HallyColors.mist,
      };

  String label(AppLocalizations l10n) => switch (this) {
        CheckupKind.routine => l10n.checkupKindRoutine,
        CheckupKind.ultrasound => l10n.checkupKindUltrasound,
        CheckupKind.test => l10n.checkupKindTest,
        CheckupKind.other => l10n.checkupKindOther,
      };
}

/// The reminders the app offers, in minutes before the check-up.
const checkupReminderChoices = [1440, 120, 60, 0];

class CheckupQuestion {
  const CheckupQuestion({required this.id, required this.text, this.done = false});

  factory CheckupQuestion.fromJson(Map<String, dynamic> j) =>
      CheckupQuestion(id: j['id'] as String, text: j['text'] as String, done: j['done'] as bool? ?? false);

  final String id;
  final String text;
  final bool done;
}

/// "Kontroller ve testler": a check-up the family wrote down. Hally only reminds and asks who takes her; it never
/// suggests tests or dates.
class PregnancyCheckup {
  const PregnancyCheckup({
    required this.id,
    required this.kind,
    required this.title,
    required this.at,
    this.doctor,
    this.place,
    this.remindMinutes = const [],
    this.driverUserId,
    this.result,
    this.questions = const [],
    this.createdByUserId = '',
  });

  factory PregnancyCheckup.fromJson(Map<String, dynamic> j) => PregnancyCheckup(
        id: j['id'] as String,
        kind: CheckupKind.parse(j['kind'] as String?),
        title: j['title'] as String,
        at: DateTime.parse(j['at'] as String).toLocal(),
        doctor: j['doctor'] as String?,
        place: j['place'] as String?,
        remindMinutes: [for (final m in (j['remindMinutes'] as List? ?? const [])) m as int],
        driverUserId: j['driverUserId'] as String?,
        result: j['result'] as String?,
        questions: [for (final q in (j['questions'] as List? ?? const [])) CheckupQuestion.fromJson(q as Map<String, dynamic>)],
        createdByUserId: j['createdByUserId'] as String? ?? '',
      );

  final String id;
  final CheckupKind kind;
  final String title;
  final DateTime at;
  final String? doctor;
  final String? place;
  final List<int> remindMinutes;

  /// "Ben götürürüm".
  final String? driverUserId;
  final String? result;
  final List<CheckupQuestion> questions;
  final String createdByUserId;

  /// Still ahead (or started within the last two hours).
  bool upcomingAt(DateTime now) => at.isAfter(now.subtract(const Duration(hours: 2)));
}

/// What the check-up form sends.
class CheckupDraft {
  const CheckupDraft({required this.kind, required this.title, required this.at, this.doctor, this.place, this.remindMinutes = const []});

  final CheckupKind kind;
  final String title;
  final DateTime at;
  final String? doctor;
  final String? place;
  final List<int> remindMinutes;

  Map<String, dynamic> toJson() => {
        'kind': kind.wire,
        'title': title,
        'at': at.toUtc().toIso8601String(),
        'doctor': doctor,
        'place': place,
        'remindMinutes': remindMinutes,
      };
}

abstract interface class PregnancyCheckupRepository {
  Future<List<PregnancyCheckup>> list(String familyId, String pregnancyId);
  Future<PregnancyCheckup> create(String familyId, String pregnancyId, CheckupDraft draft);
  Future<PregnancyCheckup> update(String familyId, String pregnancyId, String checkupId, CheckupDraft draft);
  Future<void> delete(String familyId, String pregnancyId, String checkupId);

  /// "Ben götürürüm" ([take]) or step back.
  Future<PregnancyCheckup> ride(String familyId, String pregnancyId, String checkupId, {required bool take});
  Future<PregnancyCheckup> setResult(String familyId, String pregnancyId, String checkupId, String? result);
  Future<PregnancyCheckup> addQuestion(String familyId, String pregnancyId, String checkupId, String text);
  Future<PregnancyCheckup> setQuestionDone(String familyId, String pregnancyId, String checkupId, String questionId, bool done);
  Future<PregnancyCheckup> deleteQuestion(String familyId, String pregnancyId, String checkupId, String questionId);
}

class ApiPregnancyCheckupRepository implements PregnancyCheckupRepository {
  ApiPregnancyCheckupRepository(this._api);

  final ApiClient _api;

  String _base(String familyId, String id) => '/api/v1/families/$familyId/pregnancies/$id/checkups';

  Future<T> _call<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }

  Future<PregnancyCheckup> _one(Future<dynamic> Function() send) => _call(() async {
        final res = await send();
        return PregnancyCheckup.fromJson((res as dynamic).data as Map<String, dynamic>);
      });

  @override
  Future<List<PregnancyCheckup>> list(String familyId, String pregnancyId) => _call(() async {
        final res = await _api.dio.get<List<dynamic>>(_base(familyId, pregnancyId));
        return [for (final c in res.data!) PregnancyCheckup.fromJson(c as Map<String, dynamic>)];
      });

  @override
  Future<PregnancyCheckup> create(String familyId, String pregnancyId, CheckupDraft draft) =>
      _one(() => _api.dio.post<Map<String, dynamic>>(_base(familyId, pregnancyId), data: draft.toJson()));

  @override
  Future<PregnancyCheckup> update(String familyId, String pregnancyId, String checkupId, CheckupDraft draft) =>
      _one(() => _api.dio.put<Map<String, dynamic>>('${_base(familyId, pregnancyId)}/$checkupId', data: draft.toJson()));

  @override
  Future<void> delete(String familyId, String pregnancyId, String checkupId) =>
      _call(() => _api.dio.delete<dynamic>('${_base(familyId, pregnancyId)}/$checkupId'));

  @override
  Future<PregnancyCheckup> ride(String familyId, String pregnancyId, String checkupId, {required bool take}) => _one(() => take
      ? _api.dio.post<Map<String, dynamic>>('${_base(familyId, pregnancyId)}/$checkupId/ride')
      : _api.dio.delete<Map<String, dynamic>>('${_base(familyId, pregnancyId)}/$checkupId/ride'));

  @override
  Future<PregnancyCheckup> setResult(String familyId, String pregnancyId, String checkupId, String? result) =>
      _one(() => _api.dio.put<Map<String, dynamic>>('${_base(familyId, pregnancyId)}/$checkupId/result', data: {'result': result}));

  @override
  Future<PregnancyCheckup> addQuestion(String familyId, String pregnancyId, String checkupId, String text) =>
      _one(() => _api.dio.post<Map<String, dynamic>>('${_base(familyId, pregnancyId)}/$checkupId/questions', data: {'text': text}));

  @override
  Future<PregnancyCheckup> setQuestionDone(String familyId, String pregnancyId, String checkupId, String questionId, bool done) =>
      _one(() => _api.dio.put<Map<String, dynamic>>('${_base(familyId, pregnancyId)}/$checkupId/questions/$questionId', data: {'done': done}));

  @override
  Future<PregnancyCheckup> deleteQuestion(String familyId, String pregnancyId, String checkupId, String questionId) =>
      _one(() => _api.dio.delete<Map<String, dynamic>>('${_base(familyId, pregnancyId)}/$checkupId/questions/$questionId'));
}

final pregnancyCheckupRepositoryProvider = Provider<PregnancyCheckupRepository>((ref) => ApiPregnancyCheckupRepository(ref.watch(apiClientProvider)));

final pregnancyCheckupsProvider = FutureProvider.autoDispose
    .family<List<PregnancyCheckup>, PregnancyKey>((ref, k) => ref.watch(pregnancyCheckupRepositoryProvider).list(k.familyId, k.pregnancyId));

/// Check-ups for the family calendar: only pregnancies this person sees in full (their own, or "Her şey"), never a
/// countdown viewer's. A pregnancy that can't be read adds nothing.
final calendarCheckupsProvider = FutureProvider.autoDispose.family<List<(Pregnancy, PregnancyCheckup)>, String>((ref, familyId) async {
  final out = <(Pregnancy, PregnancyCheckup)>[];
  for (final p in await ref.watch(pregnanciesProvider(familyId).future)) {
    if ((!p.mine && !p.full) || p.bornAt != null) continue;
    try {
      for (final c in await ref.watch(pregnancyCheckupsProvider((familyId: familyId, pregnancyId: p.id)).future)) {
        out.add((p, c));
      }
    } catch (_) {}
  }
  return out;
});

/// A check-up on the family calendar's day list; opens the same sheet as on the Kontroller screen.
class CalendarCheckupCard extends ConsumerWidget {
  const CalendarCheckupCard({super.key, required this.familyId, required this.pregnancy, required this.checkup});

  final String familyId;
  final Pregnancy pregnancy;
  final PregnancyCheckup checkup;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final me = ref.watch(meProvider).value?.id;
    final family = ref.watch(familyProvider(familyId)).value;
    final c = checkup;
    final driver = c.driverUserId;
    return Card(
      child: ListTile(
        key: Key('calendar.checkup.${c.id}'),
        onTap: () => showCheckupSheet(context, familyId: familyId, pregnancy: pregnancy, checkupId: c.id),
        contentPadding: const EdgeInsets.only(left: HallySpace.md, right: HallySpace.sm),
        title: Text(c.title, style: theme.textTheme.titleSmall),
        subtitle: Text([
          TimeOfDay.fromDateTime(c.at).format(context),
          l10n.calendarCheckupOf(pregnancyName(l10n, pregnancy)),
          if (driver != null) driver == me ? l10n.checkupsDrivingMe : l10n.checkupsDriving(_firstName(family, driver)),
        ].join(' · ')),
        trailing: Icon(c.kind.icon, color: HallyColors.accent(HallyModule.health, theme.brightness)),
      ),
    );
  }
}

/// The next check-up still ahead, for Today.
final nextCheckupProvider = Provider.autoDispose.family<PregnancyCheckup?, PregnancyKey>((ref, k) {
  final now = DateTime.now();
  return (ref.watch(pregnancyCheckupsProvider(k)).value ?? const <PregnancyCheckup>[]).where((c) => c.at.isAfter(now)).firstOrNull;
});

String _firstName(FamilyDetails? family, String? id) => family?.members.where((m) => m.userId == id).firstOrNull?.displayName.split(' ').first ?? '';

/// "Perş 17 Ara · 09:00 · Dr. Kaya · Merkez Hst."
String checkupLine(BuildContext context, PregnancyCheckup c) {
  final locale = Localizations.localeOf(context).toLanguageTag();
  return [
    DateFormat.MMMEd(locale).format(c.at),
    DateFormat.Hm(locale).format(c.at),
    if (c.doctor != null) c.doctor!,
    if (c.place != null) c.place!,
  ].join(' · ');
}

/// "1 gün önce + 2 sa önce".
String checkupRemindersText(AppLocalizations l10n, List<int> minutes) => minutes.map((m) => _reminderLabel(l10n, m)).join(' + ');

String _reminderLabel(AppLocalizations l10n, int m) => switch (m) {
      0 => l10n.checkupRemindAtStart,
      1440 => l10n.checkupRemindDay,
      _ => l10n.checkupRemindHours(m ~/ 60),
    };

/// `/pregnancy/:id/checkups`.
class PregnancyCheckupsRoute extends ConsumerWidget {
  const PregnancyCheckupsRoute({super.key, required this.pregnancyId});

  final String pregnancyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());
    return PregnancyCheckupsScreen(familyId: familyId, pregnancyId: pregnancyId);
  }
}

enum _Tab { upcoming, past, results }

/// "Kontroller ve testler": Yaklaşan / Geçmiş / Sonuçlar and "Kontrol ekle".
class PregnancyCheckupsScreen extends ConsumerStatefulWidget {
  const PregnancyCheckupsScreen({super.key, required this.familyId, required this.pregnancyId});

  final String familyId;
  final String pregnancyId;

  @override
  ConsumerState<PregnancyCheckupsScreen> createState() => _PregnancyCheckupsScreenState();
}

class _PregnancyCheckupsScreenState extends ConsumerState<PregnancyCheckupsScreen> {
  _Tab _tab = _Tab.upcoming;

  PregnancyKey get _key => (familyId: widget.familyId, pregnancyId: widget.pregnancyId);

  Future<void> _ride(Pregnancy p, PregnancyCheckup c, {required bool take}) async {
    final l10n = AppLocalizations.of(context);
    try {
      await ref.read(pregnancyCheckupRepositoryProvider).ride(widget.familyId, p.id, c.id, take: take);
      ref.invalidate(pregnancyCheckupsProvider(_key));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(pregnancyErrorText(l10n, e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final p =
        (ref.watch(pregnanciesProvider(widget.familyId)).value ?? const <Pregnancy>[]).where((x) => x.id == widget.pregnancyId && x.full).firstOrNull;
    final async = ref.watch(pregnancyCheckupsProvider(_key));
    final me = ref.watch(meProvider).value?.id;
    final family = ref.watch(familyProvider(widget.familyId)).value;
    if (p == null) return Scaffold(appBar: AppBar(title: Text(l10n.checkupsTitle)), body: PregnancyNotShared(familyId: widget.familyId));
    final now = DateTime.now();
    final all = async.value ?? const <PregnancyCheckup>[];
    final upcoming = all.where((c) => c.upcomingAt(now)).toList();
    final past = all.where((c) => !c.upcomingAt(now)).toList().reversed.toList();
    final results = past.where((c) => c.result != null).toList();
    // With "Telefon takvimime ekle" on, a new, moved or deleted check-up reaches the phone's calendar right away.
    ref.listen(pregnancyCheckupsProvider(_key), (prev, next) {
      if (prev?.value == null || !next.hasValue || identical(prev!.value, next.value)) return;
      if (ref.read(calendarSyncSettingsProvider).value?.exportCheckups ?? false) ref.read(calendarSyncServiceProvider).run(force: true);
    });
    final shown = switch (_tab) { _Tab.upcoming => upcoming, _Tab.past => past, _Tab.results => results };
    final mute = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.checkupsTitle)),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('checkups.add'),
        onPressed: () => showCheckupForm(context, familyId: widget.familyId, pregnancyId: p.id),
        icon: const Icon(HallyIcons.plus),
        label: Text(l10n.checkupsAdd),
      ),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(pregnancyCheckupsProvider(_key).future),
        child: ListView(
          key: const Key('checkups'),
          padding: const EdgeInsets.fromLTRB(HallySpace.md, 0, HallySpace.md, 120),
          children: [
            SegmentedButton<_Tab>(
              key: const Key('checkups.tabs'),
              showSelectedIcon: false,
              segments: [
                ButtonSegment(value: _Tab.upcoming, label: HallySegmentLabel(l10n.checkupsUpcoming)),
                ButtonSegment(value: _Tab.past, label: HallySegmentLabel(l10n.checkupsPast)),
                ButtonSegment(value: _Tab.results, label: HallySegmentLabel(l10n.checkupsResults)),
              ],
              selected: {_tab},
              onSelectionChanged: (s) => setState(() => _tab = s.first),
            ),
            const SizedBox(height: HallySpace.md),
            if (async.isLoading && !async.hasValue)
              const SizedBox(height: 96, child: HallyLoading())
            else if (async.hasError && !async.hasValue)
              Text(pregnancyErrorText(l10n, async.error!), style: mute)
            else if (shown.isEmpty)
              HallyEmptyState(
                icon: HallyIcons.calendarCheck,
                color: HallyModule.health,
                title: switch (_tab) {
                  _Tab.upcoming => l10n.checkupsEmptyUpcoming,
                  _Tab.past => l10n.checkupsEmptyPast,
                  _Tab.results => l10n.checkupsEmptyResults,
                },
                body: l10n.checkupsEmptyBody,
              )
            else
              for (final c in shown) ...[
                _CheckupCard(
                  checkup: c,
                  pregnancy: p,
                  me: me,
                  family: family,
                  upcoming: c.upcomingAt(now),
                  onTap: () => showCheckupSheet(context, familyId: widget.familyId, pregnancy: p, checkupId: c.id),
                  onRide: (take) => _ride(p, c, take: take),
                ),
                const SizedBox(height: HallySpace.sm + 2),
              ],
            if (p.mine || p.full) ...[
              const SizedBox(height: HallySpace.sm),
              const CheckupCalendarRow(),
            ],
            const SizedBox(height: HallySpace.sm),
            Text(l10n.checkupsNoAdvice, key: const Key('checkups.noAdvice'), textAlign: TextAlign.center, style: mute),
          ],
        ),
      ),
    );
  }
}

class _CheckupCard extends StatelessWidget {
  const _CheckupCard({
    required this.checkup,
    required this.pregnancy,
    required this.me,
    required this.family,
    required this.upcoming,
    required this.onTap,
    required this.onRide,
  });

  final PregnancyCheckup checkup;
  final Pregnancy pregnancy;
  final String? me;
  final FamilyDetails? family;
  final bool upcoming;
  final VoidCallback onTap;
  final ValueChanged<bool> onRide;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = checkup;
    final mute = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final mine = pregnancy.mine;
    final driver = c.driverUserId;
    final asked = c.questions.length;

    Widget chip(Key key, IconData icon, String text) => Container(
          key: key,
          constraints: const BoxConstraints(minHeight: 32),
          padding: const EdgeInsets.symmetric(horizontal: HallySpace.sm + 2, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(HallyRadius.pill),
            border: Border.all(color: theme.colorScheme.outlineVariant),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 16, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(width: 6),
            Flexible(child: Text(text, style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600))),
          ]),
        );

    final canTake = upcoming && driver == null && !mine;
    return Card(
      key: Key('checkups.item.${c.id}'),
      margin: EdgeInsets.zero,
      child: InkWell(
        borderRadius: BorderRadius.circular(HallyRadius.lg),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(HallySpace.md),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              HallyIconBadge(
                  icon: upcoming || c.result == null ? c.kind.icon : HallyIcons.checkCircle, color: upcoming ? c.kind.color : HallyColors.sage),
              const SizedBox(width: HallySpace.sm + 4),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(c.title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(checkupLine(context, c), style: mute),
                  if (canTake) ...[
                    const SizedBox(height: HallySpace.sm),
                    OutlinedButton(
                      key: Key('checkups.take.${c.id}'),
                      style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                      onPressed: () => onRide(true),
                      child: Text(l10n.checkupsTake),
                    ),
                  ],
                  if (!upcoming) ...[
                    const SizedBox(height: 4),
                    Text(c.result == null ? l10n.checkupsResultMissing : l10n.checkupsResultLine(c.result!),
                        maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium),
                  ],
                ]),
              ),
            ]),
            if (upcoming && (c.remindMinutes.isNotEmpty || driver != null || asked > 0 || mine)) ...[
              const SizedBox(height: HallySpace.sm + 2),
              Wrap(spacing: HallySpace.sm, runSpacing: HallySpace.sm, children: [
                if (c.remindMinutes.isNotEmpty) chip(Key('checkups.reminders.${c.id}'), HallyIcons.bell, checkupRemindersText(l10n, c.remindMinutes)),
                if (driver != null)
                  chip(Key('checkups.driver.${c.id}'), HallyIcons.car,
                      driver == me ? l10n.checkupsDrivingMe : l10n.checkupsDriving(_firstName(family, driver)))
                else if (mine)
                  chip(Key('checkups.noDriver.${c.id}'), HallyIcons.car, l10n.checkupsNoDriver),
                if (asked > 0) chip(Key('checkups.questions.${c.id}'), HallyIcons.notePencil, l10n.checkupsQuestionsCount(asked)),
              ]),
            ],
          ]),
        ),
      ),
    );
  }
}

/// Opens the add (or, with [checkup], edit) form.
Future<void> showCheckupForm(BuildContext context, {required String familyId, required String pregnancyId, PregnancyCheckup? checkup}) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _CheckupForm(familyId: familyId, pregnancyId: pregnancyId, checkup: checkup),
    );

class _CheckupForm extends ConsumerStatefulWidget {
  const _CheckupForm({required this.familyId, required this.pregnancyId, this.checkup});

  final String familyId;
  final String pregnancyId;
  final PregnancyCheckup? checkup;

  @override
  ConsumerState<_CheckupForm> createState() => _CheckupFormState();
}

class _CheckupFormState extends ConsumerState<_CheckupForm> {
  late CheckupKind _kind = widget.checkup?.kind ?? CheckupKind.routine;
  late final _title = TextEditingController(text: widget.checkup?.title ?? '');
  late final _doctor = TextEditingController(text: widget.checkup?.doctor ?? '');
  late final _place = TextEditingController(text: widget.checkup?.place ?? '');
  late DateTime? _day = widget.checkup?.at;
  late TimeOfDay? _time = widget.checkup == null ? null : TimeOfDay.fromDateTime(widget.checkup!.at);
  late final Set<int> _remind = {...?widget.checkup?.remindMinutes};
  bool _busy = false;

  /// The kind's name stands in for the title until she types her own.
  bool _titleIsDefault = true;

  @override
  void initState() {
    super.initState();
    _titleIsDefault = widget.checkup == null;
    if (widget.checkup == null) _remind.addAll(const [1440, 120]);
  }

  @override
  void dispose() {
    _title.dispose();
    _doctor.dispose();
    _place.dispose();
    super.dispose();
  }

  DateTime? get _at => _day == null || _time == null ? null : DateTime(_day!.year, _day!.month, _day!.day, _time!.hour, _time!.minute);

  String _effectiveTitle(AppLocalizations l10n) => _title.text.trim().isEmpty ? _kind.label(l10n) : _title.text.trim();

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    final at = _at;
    if (at == null) return;
    setState(() => _busy = true);
    try {
      final draft = CheckupDraft(
        kind: _kind,
        title: _effectiveTitle(l10n),
        at: at,
        doctor: _doctor.text.trim().isEmpty ? null : _doctor.text.trim(),
        place: _place.text.trim().isEmpty ? null : _place.text.trim(),
        remindMinutes: [
          for (final m in checkupReminderChoices)
            if (_remind.contains(m)) m
        ],
      );
      final repo = ref.read(pregnancyCheckupRepositoryProvider);
      if (widget.checkup == null) {
        await repo.create(widget.familyId, widget.pregnancyId, draft);
      } else {
        await repo.update(widget.familyId, widget.pregnancyId, widget.checkup!.id, draft);
      }
      ref.invalidate(pregnancyCheckupsProvider((familyId: widget.familyId, pregnancyId: widget.pregnancyId)));
      if (mounted) Navigator.of(context).pop();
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
    final locale = Localizations.localeOf(context).toLanguageTag();
    final label = theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant, fontWeight: FontWeight.w700);
    final now = DateTime.now();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(HallySpace.md + 4, 0, HallySpace.md + 4, HallySpace.md),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(widget.checkup == null ? l10n.checkupsAdd : l10n.checkupEditTitle,
                style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: HallySpace.md),
            Text(l10n.checkupKindLabel, style: label),
            const SizedBox(height: 6),
            Wrap(spacing: HallySpace.sm, runSpacing: HallySpace.sm, children: [
              for (final k in CheckupKind.values)
                ChoiceChip(
                  key: Key('checkupForm.kind.${k.wire}'),
                  avatar: Icon(k.icon, size: 18),
                  label: Text(k.label(l10n)),
                  selected: _kind == k,
                  onSelected: (_) => setState(() {
                    _kind = k;
                    if (_titleIsDefault) _title.clear();
                  }),
                ),
            ]),
            const SizedBox(height: HallySpace.md),
            TextField(
              key: const Key('checkupForm.title'),
              controller: _title,
              maxLength: 80,
              onChanged: (v) => setState(() => _titleIsDefault = v.trim().isEmpty),
              decoration: InputDecoration(labelText: l10n.checkupTitleLabel, hintText: _kind.label(l10n), counterText: ''),
            ),
            const SizedBox(height: HallySpace.sm),
            Row(children: [
              Expanded(
                child: Card(
                  margin: EdgeInsets.zero,
                  child: ListTile(
                    key: const Key('checkupForm.day'),
                    leading: const Icon(HallyIcons.calendarBlank),
                    title: Text(l10n.checkupDayLabel, style: theme.textTheme.bodySmall),
                    subtitle: Text(_day == null ? l10n.pregnancyDatePick : DateFormat.yMMMd(locale).format(_day!),
                        style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
                    onTap: () async {
                      final d = await showDatePicker(
                          context: context,
                          initialDate: _day ?? now,
                          firstDate: now.subtract(const Duration(days: 365)),
                          lastDate: now.add(const Duration(days: 300)));
                      if (d != null) setState(() => _day = d);
                    },
                  ),
                ),
              ),
              const SizedBox(width: HallySpace.sm),
              Expanded(
                child: Card(
                  margin: EdgeInsets.zero,
                  child: ListTile(
                    key: const Key('checkupForm.time'),
                    leading: const Icon(HallyIcons.clock),
                    title: Text(l10n.checkupTimeLabel, style: theme.textTheme.bodySmall),
                    subtitle: Text(_time == null ? '--:--' : _time!.format(context),
                        style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
                    onTap: () async {
                      final t = await showHallyTimePicker(context: context, initialTime: _time ?? const TimeOfDay(hour: 9, minute: 0));
                      if (t != null) setState(() => _time = t);
                    },
                  ),
                ),
              ),
            ]),
            const SizedBox(height: HallySpace.sm + 4),
            TextField(
              key: const Key('checkupForm.doctor'),
              controller: _doctor,
              maxLength: 80,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(labelText: l10n.checkupDoctorLabel, prefixIcon: const Icon(HallyIcons.user), counterText: ''),
            ),
            const SizedBox(height: HallySpace.sm),
            TextField(
              key: const Key('checkupForm.place'),
              controller: _place,
              maxLength: 120,
              decoration: InputDecoration(labelText: l10n.checkupPlaceLabel, prefixIcon: const Icon(HallyIcons.mapPin), counterText: ''),
            ),
            const SizedBox(height: HallySpace.md),
            Text(l10n.checkupRemindLabel, style: label),
            const SizedBox(height: 6),
            Wrap(spacing: HallySpace.sm, runSpacing: HallySpace.sm, children: [
              for (final m in checkupReminderChoices)
                FilterChip(
                  key: Key('checkupForm.remind.$m'),
                  label: Text(_reminderLabel(l10n, m)),
                  selected: _remind.contains(m),
                  onSelected: (on) => setState(() {
                    if (!on) {
                      _remind.remove(m);
                    } else if (_remind.length < 3) {
                      _remind.add(m);
                    }
                  }),
                ),
            ]),
            const SizedBox(height: HallySpace.md),
            FilledButton(
              key: const Key('checkupForm.save'),
              onPressed: _busy || _at == null ? null : _save,
              child: Text(l10n.pregnancySave),
            ),
          ]),
        ),
      ),
    );
  }
}

/// The check-up's own sheet: details, "Doktora soracaklarım", "Sonuç" and edit/delete.
Future<void> showCheckupSheet(BuildContext context, {required String familyId, required Pregnancy pregnancy, required String checkupId}) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _CheckupSheet(familyId: familyId, pregnancy: pregnancy, checkupId: checkupId),
    );

class _CheckupSheet extends ConsumerStatefulWidget {
  const _CheckupSheet({required this.familyId, required this.pregnancy, required this.checkupId});

  final String familyId;
  final Pregnancy pregnancy;
  final String checkupId;

  @override
  ConsumerState<_CheckupSheet> createState() => _CheckupSheetState();
}

class _CheckupSheetState extends ConsumerState<_CheckupSheet> {
  final _question = TextEditingController();
  TextEditingController? _result;
  bool _busy = false;

  PregnancyKey get _key => (familyId: widget.familyId, pregnancyId: widget.pregnancy.id);

  @override
  void dispose() {
    _question.dispose();
    _result?.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function(PregnancyCheckupRepository repo) action) async {
    final l10n = AppLocalizations.of(context);
    setState(() => _busy = true);
    try {
      await action(ref.read(pregnancyCheckupRepositoryProvider));
      ref.invalidate(pregnancyCheckupsProvider(_key));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(pregnancyErrorText(l10n, e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Puts the text read on the phone into the result field; the carrier checks it and saves as usual.
  Future<void> _readResult(TextEditingController result) async {
    final l10n = AppLocalizations.of(context);
    final rows = await readHealthPhoto(context, ref);
    if (rows == null || !mounted) return;
    final before = result.text.trim();
    result.text = resultTextFromRows([if (before.isNotEmpty) before, ...rows]);
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.checkupReadDone)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final c = (ref.watch(pregnancyCheckupsProvider(_key)).value ?? const <PregnancyCheckup>[]).where((x) => x.id == widget.checkupId).firstOrNull;
    if (c == null) return const SizedBox(height: 160, child: HallyLoading());
    final me = ref.watch(meProvider).value?.id;
    final family = ref.watch(familyProvider(widget.familyId)).value;
    final p = widget.pregnancy;
    final result = _result ??= TextEditingController(text: c.result ?? '');
    final upcoming = c.upcomingAt(DateTime.now());
    final canDelete = p.mine || c.createdByUserId == me;
    final mute = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(HallySpace.md + 4, 0, HallySpace.md + 4, HallySpace.md),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              HallyIconBadge(icon: c.kind.icon, color: c.kind.color),
              const SizedBox(width: HallySpace.sm + 4),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(c.title, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                  Text(checkupLine(context, c), style: mute),
                ]),
              ),
              IconButton(
                key: const Key('checkupSheet.edit'),
                tooltip: l10n.checkupEditTitle,
                icon: const Icon(HallyIcons.pencilSimple),
                onPressed: () {
                  Navigator.of(context).pop();
                  showCheckupForm(context, familyId: widget.familyId, pregnancyId: p.id, checkup: c);
                },
              ),
            ]),
            if (upcoming) ...[
              const SizedBox(height: HallySpace.sm + 2),
              Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  key: const Key('checkupSheet.ride'),
                  leading: const Icon(HallyIcons.car),
                  title: Text(c.driverUserId == null
                      ? l10n.checkupsNoDriver
                      : c.driverUserId == me
                          ? l10n.checkupsDrivingMe
                          : l10n.checkupsDriving(_firstName(family, c.driverUserId))),
                  trailing: c.driverUserId == null && !p.mine
                      ? OutlinedButton(
                          key: const Key('checkupSheet.take'),
                          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                          onPressed: _busy ? null : () => _run((r) => r.ride(widget.familyId, p.id, c.id, take: true)),
                          child: Text(l10n.checkupsTake),
                        )
                      : c.driverUserId != null && (c.driverUserId == me || p.mine)
                          ? TextButton(
                              key: const Key('checkupSheet.release'),
                              onPressed: _busy ? null : () => _run((r) => r.ride(widget.familyId, p.id, c.id, take: false)),
                              child: Text(l10n.checkupsRelease),
                            )
                          : null,
                ),
              ),
            ],
            HallySectionHeader(title: l10n.checkupQuestionsTitle, color: HallyModule.health, count: c.questions.length),
            for (final q in c.questions)
              CheckboxListTile(
                key: Key('checkupSheet.question.${q.id}'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: q.done,
                onChanged: _busy ? null : (v) => _run((r) => r.setQuestionDone(widget.familyId, p.id, c.id, q.id, v ?? false)),
                title: Text(q.text,
                    style: theme.textTheme.bodyMedium?.copyWith(
                        decoration: q.done ? TextDecoration.lineThrough : null, color: q.done ? theme.colorScheme.onSurfaceVariant : null)),
                secondary: IconButton(
                  tooltip: l10n.checkupQuestionDelete,
                  icon: const Icon(HallyIcons.x, size: 18),
                  onPressed: _busy ? null : () => _run((r) => r.deleteQuestion(widget.familyId, p.id, c.id, q.id)),
                ),
              ),
            Row(children: [
              Expanded(
                child: TextField(
                  key: const Key('checkupSheet.questionField'),
                  controller: _question,
                  maxLength: 200,
                  decoration: InputDecoration(hintText: l10n.checkupQuestionHint, counterText: ''),
                  onSubmitted: (_) => _addQuestion(p, c),
                ),
              ),
              const SizedBox(width: HallySpace.sm),
              IconButton.filledTonal(
                key: const Key('checkupSheet.addQuestion'),
                tooltip: l10n.checkupQuestionAdd,
                onPressed: _busy ? null : () => _addQuestion(p, c),
                icon: const Icon(HallyIcons.plus),
              ),
            ]),
            if (!upcoming || c.result != null) ...[
              HallySectionHeader(title: l10n.checkupResultTitle, color: HallyModule.health),
              TextField(
                key: const Key('checkupSheet.result'),
                controller: result,
                maxLength: 500,
                minLines: 2,
                maxLines: 5,
                decoration: InputDecoration(hintText: l10n.checkupResultHint),
              ),
              if (p.mine)
                Align(
                  alignment: Alignment.centerLeft,
                  child: PhotoReadButton(
                    key: const Key('checkupSheet.readPhoto'),
                    onPressed: _busy ? null : () => _readResult(result),
                  ),
                ),
              Row(children: [
                Expanded(
                  child: TextButton.icon(
                    key: const Key('checkupSheet.vault'),
                    style: TextButton.styleFrom(alignment: Alignment.centerLeft, minimumSize: const Size(44, 44)),
                    onPressed: () {
                      Navigator.of(context).pop();
                      context.push('/vault');
                    },
                    icon: const Icon(HallyIcons.lockKey, size: 18),
                    label: Text(l10n.checkupResultVault),
                  ),
                ),
                FilledButton(
                  key: const Key('checkupSheet.saveResult'),
                  // The theme's buttons are full width; inside this row it needs its own width.
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                  onPressed: _busy
                      ? null
                      : () => _run((r) => r.setResult(widget.familyId, p.id, c.id, result.text.trim().isEmpty ? null : result.text.trim())),
                  child: Text(l10n.pregnancySave),
                ),
              ]),
            ],
            const SizedBox(height: HallySpace.sm),
            Text(l10n.checkupsPrivate, style: mute),
            if (canDelete) ...[
              const SizedBox(height: HallySpace.sm),
              TextButton.icon(
                key: const Key('checkupSheet.delete'),
                style: TextButton.styleFrom(foregroundColor: HallyColors.accent(HallyColors.error, b), minimumSize: const Size(44, 44)),
                onPressed: _busy
                    ? null
                    : () async {
                        final nav = Navigator.of(context);
                        await _run((r) => r.delete(widget.familyId, p.id, c.id));
                        if (mounted) nav.pop();
                      },
                icon: const Icon(HallyIcons.trash, size: 18),
                label: Text(l10n.checkupDelete),
              ),
            ],
          ]),
        ),
      ),
    );
  }

  void _addQuestion(Pregnancy p, PregnancyCheckup c) {
    final text = _question.text.trim();
    if (text.isEmpty) return;
    _question.clear();
    _run((r) => r.addQuestion(widget.familyId, p.id, c.id, text));
  }
}

/// Today: "Sıradaki kontrol" (only when one is ahead).
class NextCheckupCard extends ConsumerWidget {
  const NextCheckupCard({super.key, required this.familyId, required this.pregnancy});

  final String familyId;
  final Pregnancy pregnancy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = ref.watch(nextCheckupProvider((familyId: familyId, pregnancyId: pregnancy.id)));
    if (c == null) return const SizedBox.shrink();
    final me = ref.watch(meProvider).value?.id;
    final iDrive = me != null && c.driverUserId == me;
    return Padding(
      padding: const EdgeInsets.only(top: HallySpace.md),
      child: Card(
        key: const Key('pregnancyToday.nextCheckup'),
        margin: EdgeInsets.zero,
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: HallySpace.md, vertical: 4),
          leading: HallyIconBadge(icon: c.kind.icon, color: c.kind.color),
          title: Text(iDrive ? l10n.checkupsYouDrive(c.title) : l10n.checkupsNext(c.title),
              style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
          subtitle: Text(checkupLine(context, c)),
          trailing: const Icon(HallyIcons.caretRight),
          onTap: () => context.push('/pregnancy/${pregnancy.id}/checkups'),
        ),
      ),
    );
  }
}

/// "Telefon takvimime ekle" (Plus, with calendar sync): this person's phone gets the check-ups in its "Hally" calendar.
/// Set per phone and kept on the device; off by default because phone calendars are often shared through Google or iCloud.
class CheckupCalendarRow extends ConsumerStatefulWidget {
  const CheckupCalendarRow({super.key});

  @override
  ConsumerState<CheckupCalendarRow> createState() => _CheckupCalendarRowState();
}

class _CheckupCalendarRowState extends ConsumerState<CheckupCalendarRow> {
  bool _busy = false;

  Future<void> _toggle(bool on) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    if (on && ref.read(planLimitsProvider)?.calendarSync == false) {
      context.push('/paywall?trigger=calendar_sync');
      return;
    }
    setState(() => _busy = true);
    try {
      if (on) {
        final phone = ref.read(phoneCalendarGatewayProvider);
        var access = await phone.access();
        if (access == CalendarAccess.notDetermined) access = await phone.requestAccess() ? CalendarAccess.granted : await phone.access();
        if (access != CalendarAccess.granted) {
          messenger.showSnackBar(SnackBar(content: Text(l10n.checkupsCalendarNoAccess)));
          return;
        }
      }
      final settings = await ref.read(calendarSyncSettingsProvider.future);
      if (settings == null) {
        messenger.showSnackBar(SnackBar(content: Text(l10n.checkupsCalendarNoAccess)));
        return;
      }
      await ref.read(calendarSyncSettingsProvider.notifier).save(settings.copyWith(exportCheckups: on));
      await ref.read(calendarSyncServiceProvider).run(force: true);
      messenger.showSnackBar(SnackBar(content: Text(on ? l10n.checkupsCalendarOn : l10n.checkupsCalendarOff)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final on = ref.watch(calendarSyncSettingsProvider).value?.exportCheckups ?? false;
    final plus = ref.watch(planLimitsProvider)?.calendarSync ?? true;
    return Container(
      key: const Key('checkups.calendar'),
      padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.sm, HallySpace.sm),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(HallyRadius.lg),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Row(children: [
        Container(
          width: 40,
          height: 40,
          decoration:
              BoxDecoration(color: HallyColors.softOf(HallyColors.lavender, theme.brightness), borderRadius: BorderRadius.circular(HallyRadius.sm)),
          child: Icon(HallyIcons.calendarDots, size: 20, color: HallyColors.accent(HallyColors.lavender, theme.brightness)),
        ),
        const SizedBox(width: HallySpace.md),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Flexible(child: Text(l10n.checkupsCalendarTitle, style: theme.textTheme.titleSmall)),
              if (!plus) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(color: HallyColors.softOf(HallyColors.cherry, theme.brightness), borderRadius: BorderRadius.circular(99)),
                  child: Text(l10n.planColPlus, style: theme.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w800)),
                ),
              ],
            ]),
            const SizedBox(height: 2),
            Text(l10n.checkupsCalendarBody, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ]),
        ),
        Switch(key: const Key('checkups.calendarSwitch'), value: on, onChanged: _busy ? null : _toggle),
      ]),
    );
  }
}
