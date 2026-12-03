import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';

/// What was measured; units are fixed (mmHg, mg/dL, kg, °C, %).
enum MeasurementKind {
  bloodPressure('BloodPressure', 'mmHg'),
  glucose('Glucose', 'mg/dL'),
  weight('Weight', 'kg'),
  temperature('Temperature', '°C'),
  oxygen('Oxygen', '%');

  const MeasurementKind(this.id, this.unit);

  final String id;
  final String unit;

  static MeasurementKind fromId(String id) => values.firstWhere((k) => k.id == id, orElse: () => weight);
}

double? _num(Object? v) => v is num ? v.toDouble() : null;

String _fmt(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);

class MeasurementItem {
  const MeasurementItem({
    required this.id,
    required this.kind,
    required this.value,
    required this.measuredAt,
    this.value2,
    this.pulse,
    this.timing,
    this.recordedByName,
    this.note,
    this.outOfRange = false,
  });

  factory MeasurementItem.fromJson(Map<String, dynamic> j) => MeasurementItem(
        id: j['id'] as String,
        kind: MeasurementKind.fromId(j['kind'] as String),
        value: _num(j['value'])!,
        value2: _num(j['value2']),
        pulse: j['pulse'] as int?,
        timing: j['timing'] as String?,
        measuredAt: DateTime.parse(j['measuredAt'] as String).toLocal(),
        recordedByName: j['recordedByName'] as String?,
        note: j['note'] as String?,
        outOfRange: j['outOfRange'] as bool? ?? false,
      );

  final String id;
  final MeasurementKind kind;

  /// Systolic for blood pressure.
  final double value;

  /// Diastolic for blood pressure.
  final double? value2;
  final int? pulse;

  /// Blood sugar: "Fasting" or "AfterMeal".
  final String? timing;
  final DateTime measuredAt;
  final String? recordedByName;
  final String? note;
  final bool outOfRange;

  /// "128/82", "110", "36,8" style (dot decimal; the screen localizes).
  String get display => value2 == null ? _fmt(value) : '${_fmt(value)}/${_fmt(value2!)}';
}

/// "Doktorun aralığı" for one kind; both ends optional, set by the family.
class MeasurementRange {
  const MeasurementRange({required this.kind, this.min, this.max, this.min2, this.max2});

  factory MeasurementRange.fromJson(Map<String, dynamic> j) => MeasurementRange(
        kind: MeasurementKind.fromId(j['kind'] as String),
        min: _num(j['min']),
        max: _num(j['max']),
        min2: _num(j['min2']),
        max2: _num(j['max2']),
      );

  final MeasurementKind kind;
  final double? min;
  final double? max;
  final double? min2;
  final double? max2;

  static String _part(double? lo, double? hi) => switch ((lo, hi)) {
        (final a?, final b?) => '${_fmt(a)}–${_fmt(b)}',
        (final a?, null) => '≥ ${_fmt(a)}',
        (null, final b?) => '≤ ${_fmt(b)}',
        _ => '',
      };

  String get display {
    final second = _part(min2, max2);
    return second.isEmpty ? _part(min, max) : '${_part(min, max)} / $second';
  }
}

class Measurements {
  const Measurements({required this.ranges, required this.items});

  factory Measurements.fromJson(Map<String, dynamic> j) => Measurements(
        ranges: [for (final r in j['ranges'] as List<dynamic>) MeasurementRange.fromJson(Map<String, dynamic>.from(r as Map))],
        items: [for (final i in j['items'] as List<dynamic>) MeasurementItem.fromJson(Map<String, dynamic>.from(i as Map))],
      );

  final List<MeasurementRange> ranges;

  /// Newest first.
  final List<MeasurementItem> items;

  MeasurementRange? rangeFor(MeasurementKind k) => ranges.where((r) => r.kind == k).firstOrNull;
  List<MeasurementItem> of(MeasurementKind k) => items.where((i) => i.kind == k).toList();
}

abstract interface class MeasurementsRepository {
  Future<Measurements> list(String familyId, String personId, {int days = 30});
  Future<MeasurementItem> add(String familyId, String personId,
      {required MeasurementKind kind, required double value, double? value2, int? pulse, String? timing, DateTime? measuredAt, String? note});
  Future<void> delete(String familyId, String personId, String id);
  Future<void> setRange(String familyId, String personId, MeasurementKind kind, {double? min, double? max, double? min2, double? max2});
  Future<void> clearRange(String familyId, String personId, MeasurementKind kind);
}

class ApiMeasurementsRepository implements MeasurementsRepository {
  ApiMeasurementsRepository(this._api);

  final ApiClient _api;

  Future<T> _call<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }

  String _base(String familyId, String personId) => '/api/v1/families/$familyId/children/$personId/measurements';

  @override
  Future<Measurements> list(String familyId, String personId, {int days = 30}) => _call(() async {
        final res = await _api.dio.get<Map<String, dynamic>>(_base(familyId, personId), queryParameters: {'days': days});
        return Measurements.fromJson(res.data!);
      });

  @override
  Future<MeasurementItem> add(String familyId, String personId,
          {required MeasurementKind kind, required double value, double? value2, int? pulse, String? timing, DateTime? measuredAt, String? note}) =>
      _call(() async {
        final res = await _api.dio.post<Map<String, dynamic>>(_base(familyId, personId), data: {
          'kind': kind.id,
          'value': value,
          'value2': value2,
          'pulse': pulse,
          'timing': timing,
          'measuredAt': measuredAt?.toUtc().toIso8601String(),
          'note': note,
        });
        return MeasurementItem.fromJson(res.data!);
      });

  @override
  Future<void> delete(String familyId, String personId, String id) => _call(() => _api.dio.delete<dynamic>('${_base(familyId, personId)}/$id'));

  @override
  Future<void> setRange(String familyId, String personId, MeasurementKind kind, {double? min, double? max, double? min2, double? max2}) =>
      _call(() => _api.dio.put<dynamic>('${_base(familyId, personId)}/ranges/${kind.id}', data: {'min': min, 'max': max, 'min2': min2, 'max2': max2}));

  @override
  Future<void> clearRange(String familyId, String personId, MeasurementKind kind) =>
      _call(() => _api.dio.delete<dynamic>('${_base(familyId, personId)}/ranges/${kind.id}'));
}

final measurementsRepositoryProvider = Provider<MeasurementsRepository>((ref) => ApiMeasurementsRepository(ref.watch(apiClientProvider)));

/// The last 30 days of one person's readings, keyed by (familyId, personId).
final measurementsProvider = FutureProvider.autoDispose.family<Measurements, (String, String)>(
    (ref, key) => ref.watch(measurementsRepositoryProvider).list(key.$1, key.$2));
