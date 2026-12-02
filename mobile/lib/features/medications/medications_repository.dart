import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../messages/chat_realtime.dart';

DateTime? _date(Object? v) => v is String ? DateTime.parse(v).toLocal() : null;

class Dose {
  const Dose({required this.id, required this.givenAt, this.givenByUserId, this.givenByName, this.note, this.overrodeWarning = false, this.scheduledFor});

  factory Dose.fromJson(Map<String, dynamic> j) => Dose(
        id: j['id'] as String,
        givenAt: _date(j['givenAt'])!,
        givenByUserId: j['givenByUserId'] as String?,
        givenByName: j['givenByName'] as String?,
        note: j['note'] as String?,
        overrodeWarning: j['overrodeWarning'] as bool? ?? false,
        scheduledFor: _date(j['scheduledFor']),
      );

  final String id;
  final DateTime givenAt;
  final String? givenByUserId;
  final String? givenByName;
  final String? note;
  final bool overrodeWarning;

  /// The planned time ("Akşam 20:00") this dose covers.
  final DateTime? scheduledFor;
}

/// One planned dose of today: given, still to come, or missed (not marked 30 minutes after its time).
class DoseSlot {
  const DoseSlot({required this.time, required this.at, this.dose, this.missed = false});

  factory DoseSlot.fromJson(Map<String, dynamic> j) => DoseSlot(
        time: j['time'] as String,
        at: _date(j['at'])!,
        dose: j['dose'] is Map ? Dose.fromJson(Map<String, dynamic>.from(j['dose'] as Map)) : null,
        missed: j['missed'] as bool? ?? false,
      );

  /// "20:00", family-local.
  final String time;
  final DateTime at;
  final Dose? dose;
  final bool missed;

  bool get given => dose != null;
}

/// A child's medicine with the parents' own spacing rule. Hally never suggests doses: the parents enter the
/// interval from the doctor or the leaflet, and Hally warns when a dose would come sooner.
class Medication {
  const Medication({
    required this.id,
    required this.childId,
    required this.name,
    required this.minIntervalMinutes,
    this.dose,
    this.maxDosesPerDay,
    this.remindNextDose = true,
    this.notes,
    this.active = true,
    this.lastDose,
    this.dosesLast24h = 0,
    this.nextAllowedAt,
    this.times = const [],
    this.stock,
    this.unitsPerDose = 1,
    this.daysLeft,
    this.today = const [],
  });

  factory Medication.fromJson(Map<String, dynamic> j) => Medication(
        id: j['id'] as String,
        childId: j['childId'] as String,
        name: j['name'] as String,
        dose: j['dose'] as String?,
        minIntervalMinutes: j['minIntervalMinutes'] as int,
        maxDosesPerDay: j['maxDosesPerDay'] as int?,
        remindNextDose: j['remindNextDose'] as bool? ?? true,
        notes: j['notes'] as String?,
        active: j['active'] as bool? ?? true,
        lastDose: j['lastDose'] is Map ? Dose.fromJson(Map<String, dynamic>.from(j['lastDose'] as Map)) : null,
        dosesLast24h: j['dosesLast24h'] as int? ?? 0,
        nextAllowedAt: _date(j['nextAllowedAt']),
        times: [for (final t in (j['times'] as List<dynamic>? ?? const [])) t as String],
        stock: j['stock'] as int?,
        unitsPerDose: j['unitsPerDose'] as int? ?? 1,
        daysLeft: j['daysLeft'] as int?,
        today: [for (final s in (j['today'] as List<dynamic>? ?? const [])) DoseSlot.fromJson(Map<String, dynamic>.from(s as Map))],
      );

  final String id;
  final String childId;
  final String name;
  final String? dose;
  final int minIntervalMinutes;
  final int? maxDosesPerDay;
  final bool remindNextDose;
  final String? notes;
  final bool active;
  final Dose? lastDose;
  final int dosesLast24h;

  /// When the next dose fits the rule; null when it may be given now.
  final DateTime? nextAllowedAt;

  /// "Saatli plan": the same family-local times every day ("08:00"); empty for "when needed".
  final List<String> times;

  /// Units in the box; null when nobody counts.
  final int? stock;
  final int unitsPerDose;

  /// Whole days the box lasts with the plan.
  final int? daysLeft;

  /// Today's planned doses.
  final List<DoseSlot> today;

  bool get isScheduled => times.isNotEmpty;

  /// The box lasts a week or less: "Beloc 6 günlük kaldı".
  bool get runningOut => daysLeft != null && daysLeft! <= 7;

  /// The planned dose "Verdim" marks now: a missed or current one first, else the next one.
  DoseSlot? slotToGive(DateTime now) {
    final open = today.where((s) => !s.given).toList();
    if (open.isEmpty) return null;
    final due = open.where((s) => !s.at.isAfter(now.add(const Duration(hours: 3)))).toList();
    return due.isNotEmpty ? due.last : open.first;
  }

  bool canGiveAt(DateTime now) => nextAllowedAt == null || !nextAllowedAt!.isAfter(now);
}

/// The server refused a dose because it comes too soon (or past the daily limit). Nothing was saved.
class DoseWarning implements Exception {
  const DoseWarning({required this.code, required this.lastDose, this.nextAllowedAt});

  final String code;
  final Dose lastDose;
  final DateTime? nextAllowedAt;

  bool get isDailyLimit => code == 'medication.daily_limit';
}

class MedicationInput {
  const MedicationInput(
      {required this.childId,
      required this.name,
      required this.minIntervalMinutes,
      this.dose,
      this.maxDosesPerDay,
      this.remindNextDose = true,
      this.notes,
      this.active = true,
      this.times = const [],
      this.stock,
      this.unitsPerDose = 1});

  /// Keeps everything of [m] but what is changed, e.g. "end course".
  factory MedicationInput.from(Medication m, {bool? active}) => MedicationInput(
        childId: m.childId,
        name: m.name,
        dose: m.dose,
        minIntervalMinutes: m.minIntervalMinutes,
        maxDosesPerDay: m.maxDosesPerDay,
        remindNextDose: m.remindNextDose,
        notes: m.notes,
        active: active ?? m.active,
        times: m.times,
        stock: m.stock,
        unitsPerDose: m.unitsPerDose,
      );

  final String childId;
  final String name;
  final String? dose;
  final int minIntervalMinutes;
  final int? maxDosesPerDay;
  final bool remindNextDose;
  final String? notes;
  final bool active;
  final List<String> times;
  final int? stock;
  final int unitsPerDose;

  Map<String, dynamic> toJson() => {
        'childId': childId,
        'name': name,
        'dose': dose,
        'minIntervalMinutes': minIntervalMinutes,
        'maxDosesPerDay': maxDosesPerDay,
        'remindNextDose': remindNextDose,
        'notes': notes,
        'active': active,
        'times': times,
        'stock': stock,
        'unitsPerDose': unitsPerDose,
      };
}

abstract interface class MedicationsRepository {
  Future<List<Medication>> list(String familyId, {bool includeInactive = false});
  Future<Medication> create(String familyId, MedicationInput input);
  Future<Medication> update(String familyId, String id, MedicationInput input);
  Future<void> delete(String familyId, String id);
  Future<List<Dose>> doses(String familyId, String id);

  /// Throws [DoseWarning] when the dose is too soon and [force] is false.
  Future<Medication> give(String familyId, String id, {DateTime? givenAt, String? note, bool force = false, DateTime? scheduledFor});
  Future<void> deleteDose(String familyId, String id, String doseId);

  /// "Kutu sayısını güncelle".
  Future<Medication> setStock(String familyId, String id, int? stock);
}

class ApiMedicationsRepository implements MedicationsRepository {
  ApiMedicationsRepository(this._api);

  final ApiClient _api;

  Future<T> _call<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } on DioException catch (e) {
      final data = e.response?.data;
      if (e.response?.statusCode == 409 && data is Map && data['lastDose'] is Map) {
        throw DoseWarning(
          code: data['code'] as String,
          lastDose: Dose.fromJson(Map<String, dynamic>.from(data['lastDose'] as Map)),
          nextAllowedAt: _date(data['nextAllowedAt']),
        );
      }
      throw ApiClient.toApiException(e);
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }

  String _base(String familyId) => '/api/v1/families/$familyId/medications';

  @override
  Future<List<Medication>> list(String familyId, {bool includeInactive = false}) => _call(() async {
        final res = await _api.dio.get<List<dynamic>>(_base(familyId), queryParameters: includeInactive ? {'includeInactive': true} : null);
        return [for (final m in res.data!) Medication.fromJson(m as Map<String, dynamic>)];
      });

  @override
  Future<Medication> create(String familyId, MedicationInput input) => _call(() async {
        final res = await _api.dio.post<Map<String, dynamic>>(_base(familyId), data: input.toJson());
        return Medication.fromJson(res.data!);
      });

  @override
  Future<Medication> update(String familyId, String id, MedicationInput input) => _call(() async {
        final res = await _api.dio.put<Map<String, dynamic>>('${_base(familyId)}/$id', data: input.toJson());
        return Medication.fromJson(res.data!);
      });

  @override
  Future<void> delete(String familyId, String id) => _call(() => _api.dio.delete<dynamic>('${_base(familyId)}/$id'));

  @override
  Future<List<Dose>> doses(String familyId, String id) => _call(() async {
        final res = await _api.dio.get<List<dynamic>>('${_base(familyId)}/$id/doses');
        return [for (final d in res.data!) Dose.fromJson(d as Map<String, dynamic>)];
      });

  @override
  Future<Medication> give(String familyId, String id, {DateTime? givenAt, String? note, bool force = false, DateTime? scheduledFor}) =>
      _call(() async {
        final res = await _api.dio.post<Map<String, dynamic>>('${_base(familyId)}/$id/doses', data: {
          'givenAt': givenAt?.toUtc().toIso8601String(),
          'note': note,
          'force': force,
          if (scheduledFor != null) 'scheduledFor': scheduledFor.toUtc().toIso8601String(),
        });
        return Medication.fromJson(res.data!);
      });

  @override
  Future<Medication> setStock(String familyId, String id, int? stock) => _call(() async {
        final res = await _api.dio.put<Map<String, dynamic>>('${_base(familyId)}/$id/stock', data: {'stock': stock});
        return Medication.fromJson(res.data!);
      });

  @override
  Future<void> deleteDose(String familyId, String id, String doseId) =>
      _call(() => _api.dio.delete<dynamic>('${_base(familyId)}/$id/doses/$doseId'));
}

final medicationsRepositoryProvider = Provider<MedicationsRepository>((ref) => ApiMedicationsRepository(ref.watch(apiClientProvider)));

/// Active medications of a family. Reloads when the other parent changes something (live event), and every
/// minute while the live connection is down.
final medicationsProvider = FutureProvider.autoDispose.family<List<Medication>, String>((ref, familyId) async {
  final realtime = ref.watch(chatRealtimeProvider);
  final live = realtime.medicationEvents.where((e) => e['familyId'] == familyId).listen((_) => ref.invalidateSelf());
  final poll = Timer.periodic(const Duration(minutes: 1), (_) {
    if (!realtime.isConnected) ref.invalidateSelf();
  });
  ref.onDispose(() {
    live.cancel();
    poll.cancel();
  });
  return ref.watch(medicationsRepositoryProvider).list(familyId);
});

final medicationDosesProvider = FutureProvider.autoDispose.family<List<Dose>, (String, String)>(
    (ref, key) => ref.watch(medicationsRepositoryProvider).doses(key.$1, key.$2));
