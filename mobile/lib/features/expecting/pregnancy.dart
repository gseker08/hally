import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../l10n/gen/app_localizations.dart';
import '../elder/elder.dart';
import '../family/family_repository.dart';

/// "Kimler görsün?": what another family member sees of a pregnancy.
enum PregnancyView {
  /// Week, due date, check-ups and results (a parent the pregnant person chose).
  full('Full'),

  /// Only the countdown and the help list ("Aile üyesi", caregiver).
  countdown('Countdown');

  const PregnancyView(this.wire);

  final String wire;

  static PregnancyView? parse(String? s) => values.where((v) => v.wire == s).firstOrNull;
}

/// "Bebek bekliyorum": always the own record of the family member who is pregnant. Health data: by default only
/// they see it; [sharing] (theirs only) lists who else sees what.
class Pregnancy {
  const Pregnancy({
    required this.id,
    required this.view,
    required this.mine,
    required this.carrierUserId,
    required this.dueMonth,
    required this.daysLeft,
    this.carrierName,
    this.nickname,
    this.dueDate,
    this.week,
    this.dayOfWeek,
    this.trimester,
    this.showToChildren = false,
    this.bornAt,
    this.bornChildId,
    this.sharing,
    this.babyCount = 1,
    this.nicknames = const [],
    this.bornChildIds = const [],
    this.chosenNames = const [],
  });

  factory Pregnancy.fromJson(Map<String, dynamic> j) => Pregnancy(
        id: j['id'] as String,
        view: PregnancyView.parse(j['view'] as String?) ?? PregnancyView.countdown,
        mine: j['mine'] as bool? ?? false,
        carrierUserId: j['carrierUserId'] as String,
        carrierName: j['carrierName'] as String?,
        nickname: j['nickname'] as String?,
        dueDate: j['dueDate'] == null ? null : DateTime.parse(j['dueDate'] as String),
        dueMonth: j['dueMonth'] as String? ?? '',
        daysLeft: j['daysLeft'] as int? ?? 0,
        week: j['week'] as int?,
        dayOfWeek: j['dayOfWeek'] as int?,
        trimester: j['trimester'] as int?,
        showToChildren: j['showToChildren'] as bool? ?? false,
        bornAt: j['bornAt'] == null ? null : DateTime.parse(j['bornAt'] as String).toLocal(),
        bornChildId: j['bornChildId'] as String?,
        babyCount: j['babyCount'] as int? ?? 1,
        nicknames: [
          for (final n in (j['nicknames'] as List?) ?? [j['nickname']]) n as String?
        ],
        bornChildIds: [for (final c in (j['bornChildIds'] as List?) ?? const []) c as String],
        chosenNames: [for (final c in (j['chosenNames'] as List?) ?? const []) c as String?],
        sharing: j['sharing'] == null
            ? null
            : {
                for (final v in j['sharing'] as List)
                  (v as Map<String, dynamic>)['userId'] as String: PregnancyView.parse(v['view'] as String?) ?? PregnancyView.countdown,
              },
      );

  final String id;
  final PregnancyView view;

  /// The pregnancy is the signed-in user's own.
  final bool mine;
  final String carrierUserId;
  final String? carrierName;

  /// What the family calls the baby for now ("Fıstık").
  final String? nickname;

  /// Full view only.
  final DateTime? dueDate;

  /// "2027-04": what a countdown viewer is told instead of the date.
  final String dueMonth;

  /// Days until the due date; 0 on the day, negative after.
  final int daysLeft;

  /// Completed weeks (full view only).
  final int? week;
  final int? dayOfWeek;

  /// 1, 2 or 3 (full view only).
  final int? trimester;
  final bool showToChildren;
  final DateTime? bornAt;
  final String? bornChildId;

  /// Only for the pregnant person: user id → what they see.
  final Map<String, PregnancyView>? sharing;

  /// 1, or 2 for twins, 3 for triplets… (up to [maxPregnancyBabies]).
  final int babyCount;

  /// One per baby ("Fıstık", "Badem"); null for a baby without one yet.
  final List<String?> nicknames;

  /// Every child profile made at the birth (twins: two).
  final List<String> bornChildIds;

  /// The name decided in "İsim bulalım", one per baby (full view only; null or empty = not yet).
  final List<String?> chosenNames;

  bool get full => view == PregnancyView.full;

  /// The decided name of baby [index] (0-based), or null.
  String? chosenNameOf(int index) {
    final n = index < chosenNames.length ? chosenNames[index]?.trim() : null;
    return (n?.isNotEmpty ?? false) ? n : null;
  }

  bool get multiple => babyCount > 1;

  /// The nickname of baby [index] (0-based), or null.
  String? nicknameOf(int index) {
    final n = index < nicknames.length ? nicknames[index]?.trim() : (index == 0 ? nickname?.trim() : null);
    return (n?.isNotEmpty ?? false) ? n : null;
  }
}

/// Twins, triplets…: "4+" goes up to this.
const maxPregnancyBabies = 6;

/// Days of a full term (40 weeks), counted by doctors from the last period.
const pregnancyTermDays = 280;

/// The due date from the first day of the last period (Naegele: +280 days). Only arithmetic, no medical advice.
DateTime dueDateFromLastPeriod(DateTime lastPeriod) => DateTime(lastPeriod.year, lastPeriod.month, lastPeriod.day + pregnancyTermDays);

/// The latest week someone can say they are in when they start ("Kaçıncı haftadayım").
const maxPregnancyWeekStart = 42;

/// The due date from the week and days the doctor told on [today] (24+3 → 280 − 171 days ahead).
DateTime dueDateFromWeek(int week, int days, DateTime today) =>
    DateTime(today.year, today.month, today.day + pregnancyTermDays - week * 7 - days);

/// Completed weeks on [day] for a due date ("24. hafta" from 24+0 to 24+6).
int pregnancyWeekOn(DateTime dueDate, DateTime day) {
  final d = DateTime.utc(day.year, day.month, day.day);
  final due = DateTime.utc(dueDate.year, dueDate.month, dueDate.day);
  final pregnant = pregnancyTermDays - due.difference(d).inDays;
  return pregnant < 0 ? 0 : pregnant ~/ 7;
}

/// 1 for weeks 0–13, 2 for 14–27, 3 from 28.
int trimesterOfWeek(int week) => week < 14
    ? 1
    : week < 28
        ? 2
        : 3;

/// What the app calls the baby: its nickname, else "Bebeğimiz". Twins and more: "Fıstık ve Badem" when every baby has
/// a nickname, else "İkizlerimiz" / "Üçüzlerimiz" / "Bebeklerimiz".
String pregnancyName(AppLocalizations l10n, Pregnancy p) {
  if (!p.multiple) return p.nicknameOf(0) ?? l10n.pregnancyOurBaby;
  final names = [for (var i = 0; i < p.babyCount; i++) p.nicknameOf(i)];
  if (names.any((n) => n == null)) return pregnancyGroupName(l10n, p.babyCount);
  return l10n.pregnancyNamesAnd(names.take(names.length - 1).join(', '), names.last!);
}

/// "İkizlerimiz" (2), "Üçüzlerimiz" (3), "Bebeklerimiz" (more).
String pregnancyGroupName(AppLocalizations l10n, int count) => switch (count) {
      2 => l10n.pregnancyOurTwins,
      3 => l10n.pregnancyOurTriplets,
      _ => l10n.pregnancyOurBabies,
    };

/// What the app calls baby [index] of twins: its nickname, else "1. bebek".
String pregnancyBabyName(AppLocalizations l10n, Pregnancy p, int index) => p.nicknameOf(index) ?? l10n.pregnancyBabyNumber(index + 1);

/// One baby of twins (or more) in "Bebek doğdu".
class BornBaby {
  const BornBaby({required this.firstName, this.weightKg});

  final String firstName;
  final double? weightKg;
}

abstract interface class PregnancyRepository {
  /// Active pregnancies shared with the user (their own included); with [archived] also the born ones.
  Future<List<Pregnancy>> list(String familyId, {bool archived = false});

  /// [consent]: the pregnant person's explicit consent for keeping this health data (required).
  /// Twins and more: [babyCount] with one of [nicknames] per baby (null for none yet).
  Future<Pregnancy> create(String familyId,
      {String? nickname, required DateTime dueDate, required bool consent, int babyCount = 1, List<String?>? nicknames});

  Future<Pregnancy> update(String familyId, String id, {String? nickname, required DateTime dueDate, int? babyCount, List<String?>? nicknames});

  /// "Kimler görsün?": [viewers] maps user ids to what they see; people left out see nothing.
  Future<Pregnancy> share(String familyId, String id, {required Map<String, PregnancyView> viewers, required bool showToChildren});

  /// "Bebek doğdu": the baby becomes a child profile, which is returned.
  Future<ChildProfile> born(String familyId, String id,
      {required String firstName, required DateTime bornOn, double? weightKg, bool keepRecords = true, bool healthConsent = false});

  /// Twins and more: every baby becomes its own child profile; all are returned.
  Future<List<ChildProfile>> bornMany(String familyId, String id,
      {required List<BornBaby> babies, required DateTime bornOn, bool keepRecords = true, bool healthConsent = false});

  Future<void> delete(String familyId, String id);

  /// "Kaydı kapat": no reason asked. [keepRecords] keeps it in the pregnant person's archive only; otherwise it is
  /// deleted.
  Future<void> close(String familyId, String id, {required bool keepRecords});
}

String _date(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

class ApiPregnancyRepository implements PregnancyRepository {
  ApiPregnancyRepository(this._api);

  final ApiClient _api;

  String _base(String familyId) => '/api/v1/families/$familyId/pregnancies';

  Future<T> _call<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }

  @override
  Future<List<Pregnancy>> list(String familyId, {bool archived = false}) => _call(() async {
        final res = await _api.dio.get<List<dynamic>>(_base(familyId), queryParameters: archived ? {'archived': true} : null);
        return [for (final p in res.data!) Pregnancy.fromJson(p as Map<String, dynamic>)];
      });

  @override
  Future<Pregnancy> create(String familyId,
          {String? nickname, required DateTime dueDate, required bool consent, int babyCount = 1, List<String?>? nicknames}) =>
      _call(() async {
        final res = await _api.dio.post<Map<String, dynamic>>(_base(familyId), data: {
          'nickname': nickname ?? nicknames?.firstOrNull,
          'dueDate': _date(dueDate),
          'consent': consent,
          'babyCount': babyCount,
          if (nicknames != null) 'nicknames': nicknames,
        });
        return Pregnancy.fromJson(res.data!);
      });

  @override
  Future<Pregnancy> update(String familyId, String id, {String? nickname, required DateTime dueDate, int? babyCount, List<String?>? nicknames}) =>
      _call(() async {
        final res = await _api.dio.put<Map<String, dynamic>>('${_base(familyId)}/$id', data: {
          'nickname': nickname ?? nicknames?.firstOrNull,
          'dueDate': _date(dueDate),
          if (babyCount != null) 'babyCount': babyCount,
          if (nicknames != null) 'nicknames': nicknames,
        });
        return Pregnancy.fromJson(res.data!);
      });

  @override
  Future<Pregnancy> share(String familyId, String id, {required Map<String, PregnancyView> viewers, required bool showToChildren}) => _call(() async {
        final res = await _api.dio.put<Map<String, dynamic>>('${_base(familyId)}/$id/sharing', data: {
          'viewers': [
            for (final e in viewers.entries) {'userId': e.key, 'view': e.value.wire}
          ],
          'showToChildren': showToChildren,
        });
        return Pregnancy.fromJson(res.data!);
      });

  @override
  Future<ChildProfile> born(String familyId, String id,
          {required String firstName, required DateTime bornOn, double? weightKg, bool keepRecords = true, bool healthConsent = false}) =>
      _call(() async {
        final res = await _api.dio.post<Map<String, dynamic>>('${_base(familyId)}/$id/born', data: {
          'firstName': firstName,
          'bornOn': _date(bornOn),
          'weightKg': weightKg,
          'keepRecords': keepRecords,
          'healthConsent': healthConsent,
        });
        return ChildProfile.fromJson(res.data!);
      });

  @override
  Future<List<ChildProfile>> bornMany(String familyId, String id,
          {required List<BornBaby> babies, required DateTime bornOn, bool keepRecords = true, bool healthConsent = false}) =>
      _call(() async {
        final res = await _api.dio.post<Map<String, dynamic>>('${_base(familyId)}/$id/born', data: {
          'bornOn': _date(bornOn),
          'keepRecords': keepRecords,
          'healthConsent': healthConsent,
          'babies': [
            for (final b in babies) {'firstName': b.firstName, 'weightKg': b.weightKg}
          ],
        });
        return [for (final c in res.data!['children'] as List) ChildProfile.fromJson(c as Map<String, dynamic>)];
      });

  @override
  Future<void> delete(String familyId, String id) => _call(() => _api.dio.delete<dynamic>('${_base(familyId)}/$id'));

  @override
  Future<void> close(String familyId, String id, {required bool keepRecords}) =>
      _call(() => _api.dio.post<dynamic>('${_base(familyId)}/$id/close', data: {'keepRecords': keepRecords}));
}

final pregnancyRepositoryProvider = Provider<PregnancyRepository>((ref) => ApiPregnancyRepository(ref.watch(apiClientProvider)));

/// Active pregnancies the user may see (their own and those shared with them).
final pregnanciesProvider =
    FutureProvider.autoDispose.family<List<Pregnancy>, String>((ref, familyId) => ref.watch(pregnancyRepositoryProvider).list(familyId));

/// Pregnancies that get their own "Bebeğimiz" profile: the user's own and those shared in full. A countdown viewer
/// only gets a line on Today.
final pregnancyProfilesProvider = Provider.family<List<Pregnancy>, String>((ref, familyId) {
  final all = ref.watch(pregnanciesProvider(familyId)).value ?? const <Pregnancy>[];
  return [
    for (final p in all)
      if (p.full && p.bornAt == null) p
  ];
});

/// The pregnancy whose day the app shows, or null. It is picked in "Kimin gününe bakıyorsun?"; a family with no
/// children and no relatives opens on it.
final activePregnancyProvider = Provider.family<Pregnancy?, String>((ref, familyId) {
  final profiles = ref.watch(pregnancyProfilesProvider(familyId));
  if (profiles.isEmpty) return null;
  final id = ref.watch(careProfileProvider).elderId;
  final picked = profiles.where((p) => p.id == id).firstOrNull;
  if (picked != null) return picked;
  final family = ref.watch(familyProvider(familyId)).value;
  if (family != null && family.people.isEmpty) return profiles.first;
  return null;
});

/// The user's own active pregnancy, if any (to offer "Bebek bekliyorum" only when there is none).
final myPregnancyProvider = Provider.family<Pregnancy?, String>((ref, familyId) {
  final all = ref.watch(pregnanciesProvider(familyId)).value ?? const <Pregnancy>[];
  return all.where((p) => p.mine && p.bornAt == null).firstOrNull;
});
