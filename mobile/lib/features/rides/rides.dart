import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';

String rideDay(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Götüren (DropOff) or getiren (PickUp).
enum RideLeg {
  dropOff('DropOff'),
  pickUp('PickUp');

  const RideLeg(this.wire);

  final String wire;
}

class RideHolder {
  const RideHolder({required this.userId, required this.name, this.caregiver = false});

  factory RideHolder.fromJson(Map<String, dynamic> j) =>
      RideHolder(userId: j['userId'] as String, name: j['name'] as String? ?? '', caregiver: j['caregiver'] as bool? ?? false);

  final String userId;
  final String name;
  final bool caregiver;
}

/// One occurrence of a child's timed event with who takes and who fetches; a null leg is still open.
class RideSlot {
  const RideSlot({
    required this.eventId,
    required this.title,
    required this.startsAt,
    required this.day,
    this.endsAt,
    this.location,
    this.childIds = const [],
    this.dropOff,
    this.pickUp,
  });

  factory RideSlot.fromJson(Map<String, dynamic> j) => RideSlot(
        eventId: j['eventId'] as String,
        title: j['title'] as String,
        startsAt: DateTime.parse(j['startsAt'] as String).toLocal(),
        endsAt: j['endsAt'] == null ? null : DateTime.parse(j['endsAt'] as String).toLocal(),
        location: j['location'] as String?,
        childIds: [for (final c in j['childIds'] as List? ?? const []) c as String],
        day: DateTime.parse(j['day'] as String),
        dropOff: j['dropOff'] == null ? null : RideHolder.fromJson(j['dropOff'] as Map<String, dynamic>),
        pickUp: j['pickUp'] == null ? null : RideHolder.fromJson(j['pickUp'] as Map<String, dynamic>),
      );

  final String eventId;
  final String title;
  final DateTime startsAt;
  final DateTime? endsAt;
  final String? location;
  final List<String> childIds;

  /// The family-local day of this occurrence (date only).
  final DateTime day;
  final RideHolder? dropOff;
  final RideHolder? pickUp;

  RideHolder? holder(RideLeg leg) => leg == RideLeg.dropOff ? dropOff : pickUp;
  bool get hasOpenLeg => dropOff == null || pickUp == null;
}

abstract interface class RidesRepository {
  Future<List<RideSlot>> list(String familyId, DateTime from, {DateTime? to});

  /// [userId] null takes the leg for the signed-in user ("Ben alırım").
  Future<RideSlot> assign(String familyId, String eventId, DateTime day, RideLeg leg, {String? userId});
  Future<void> clear(String familyId, String eventId, DateTime day, RideLeg leg);

  /// Takes every open leg of that day's occurrence (tomorrow when [day] is null).
  Future<RideSlot> claimOpen(String familyId, String eventId, {DateTime? day});
  Future<void> setOff(String familyId, String eventId, bool off);
}

class ApiRidesRepository implements RidesRepository {
  ApiRidesRepository(this._api);

  final ApiClient _api;

  String _f(String familyId) => '/api/v1/families/$familyId';

  Future<T> _call<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }

  @override
  Future<List<RideSlot>> list(String familyId, DateTime from, {DateTime? to}) => _call(() async {
        final res = await _api.dio.get<List<dynamic>>('${_f(familyId)}/rides', queryParameters: {'from': rideDay(from), if (to != null) 'to': rideDay(to)});
        return [for (final s in res.data!) RideSlot.fromJson(s as Map<String, dynamic>)];
      });

  @override
  Future<RideSlot> assign(String familyId, String eventId, DateTime day, RideLeg leg, {String? userId}) => _call(() async => RideSlot.fromJson(
      (await _api.dio.put<Map<String, dynamic>>('${_f(familyId)}/events/$eventId/rides/${rideDay(day)}/${leg.wire}', data: {'userId': userId})).data!));

  @override
  Future<void> clear(String familyId, String eventId, DateTime day, RideLeg leg) =>
      _call(() => _api.dio.delete<dynamic>('${_f(familyId)}/events/$eventId/rides/${rideDay(day)}/${leg.wire}'));

  @override
  Future<RideSlot> claimOpen(String familyId, String eventId, {DateTime? day}) => _call(() async => RideSlot.fromJson(
      (await _api.dio.post<Map<String, dynamic>>('${_f(familyId)}/events/$eventId/rides/claim', data: {'day': day == null ? null : rideDay(day)})).data!));

  @override
  Future<void> setOff(String familyId, String eventId, bool off) =>
      _call(() => _api.dio.put<dynamic>('${_f(familyId)}/events/$eventId/rides-off', data: {'off': off}));
}

final ridesRepositoryProvider = Provider<RidesRepository>((ref) => ApiRidesRepository(ref.watch(apiClientProvider)));

/// The ride slots of one family-local day. Key: (familyId, day as yyyy-MM-dd).
final ridesProvider = FutureProvider.autoDispose.family<List<RideSlot>, (String, String)>(
    (ref, key) => ref.watch(ridesRepositoryProvider).list(key.$1, DateTime.parse(key.$2)));

(String, String) ridesKey(String familyId, DateTime day) => (familyId, rideDay(day));
