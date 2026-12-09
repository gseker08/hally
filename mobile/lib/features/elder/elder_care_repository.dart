import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';

/// "Yardım" from a relative's phone (Kolay mod): where they were, the battery, and who took it.
class HelpCall {
  const HelpCall({
    required this.id,
    required this.personId,
    required this.personName,
    required this.createdAt,
    this.latitude,
    this.longitude,
    this.accuracy,
    this.battery,
    this.handledByUserId,
    this.handledByName,
    this.handledAt,
  });

  factory HelpCall.fromJson(Map<String, dynamic> j) => HelpCall(
        id: j['id'] as String,
        personId: j['personId'] as String,
        personName: j['personName'] as String,
        createdAt: DateTime.parse(j['createdAt'] as String).toLocal(),
        latitude: (j['latitude'] as num?)?.toDouble(),
        longitude: (j['longitude'] as num?)?.toDouble(),
        accuracy: (j['accuracy'] as num?)?.toDouble(),
        battery: j['battery'] as int?,
        handledByUserId: j['handledByUserId'] as String?,
        handledByName: j['handledByName'] as String?,
        handledAt: j['handledAt'] == null ? null : DateTime.parse(j['handledAt'] as String).toLocal(),
      );

  final String id;
  final String personId;
  final String personName;
  final DateTime createdAt;
  final double? latitude;
  final double? longitude;
  final double? accuracy;
  final int? battery;
  final String? handledByUserId;
  final String? handledByName;
  final DateTime? handledAt;

  bool get handled => handledByUserId != null;
  bool get hasLocation => latitude != null && longitude != null;
}

/// A relative's day as the family sees it: the daily "İyiyim", the Kolay mod phone, and an open help call.
class ElderStatus {
  const ElderStatus({
    required this.personId,
    required this.firstName,
    this.checkInBy,
    this.checkedInAt,
    this.checkedInByName,
    required this.late,
    required this.hasEasyPhone,
    this.activeHelp,
    this.mood,
    this.moodReasons = const [],
    this.moodAt,
  });

  factory ElderStatus.fromJson(Map<String, dynamic> j) => ElderStatus(
        personId: j['personId'] as String,
        firstName: j['firstName'] as String,
        checkInBy: j['checkInBy'] as String?,
        checkedInAt: j['checkedInAt'] == null ? null : DateTime.parse(j['checkedInAt'] as String).toLocal(),
        checkedInByName: j['checkedInByName'] as String?,
        late: j['late'] as bool? ?? false,
        hasEasyPhone: j['hasEasyPhone'] as bool? ?? false,
        activeHelp: j['activeHelp'] == null ? null : HelpCall.fromJson(j['activeHelp'] as Map<String, dynamic>),
        mood: j['mood'] as String?,
        moodReasons: [for (final r in (j['moodReasons'] as List? ?? const [])) r as String],
        moodAt: j['moodAt'] == null ? null : DateTime.parse(j['moodAt'] as String).toLocal(),
      );

  final String personId;
  final String firstName;

  /// "HH:mm", or null when the daily check-in is off.
  final String? checkInBy;
  final DateTime? checkedInAt;

  /// Who wrote "Konuştum, iyi"; null when the relative pressed "İyiyim" themselves.
  final String? checkedInByName;
  final bool late;
  final bool hasEasyPhone;
  final HelpCall? activeHelp;

  /// Today's "Bugün nasılsın?" (Good, Okay, Unwell); null when not answered or when this adult may not see health data.
  final String? mood;
  final List<String> moodReasons;
  final DateTime? moodAt;
}

abstract interface class ElderCareRepository {
  Future<List<ElderStatus>> status(String familyId);
  Future<HelpCall> help(String familyId, String helpId);

  /// "Ben ilgileniyorum". The first one wins; the answer says who.
  Future<HelpCall> handleHelp(String familyId, String helpId);

  /// "Konuştum, iyi".
  Future<void> checkIn(String familyId, String personId);

  /// [time] "HH:mm"; null turns the daily check-in off.
  Future<void> setCheckInTime(String familyId, String personId, String? time);
}

class ApiElderCareRepository implements ElderCareRepository {
  ApiElderCareRepository(this._api);

  final ApiClient _api;

  Future<T> _call<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }

  @override
  Future<List<ElderStatus>> status(String familyId) => _call(() async {
        final res = await _api.dio.get<List<dynamic>>('/api/v1/families/$familyId/elder-status');
        return [for (final j in res.data!) ElderStatus.fromJson(j as Map<String, dynamic>)];
      });

  @override
  Future<HelpCall> help(String familyId, String helpId) => _call(() async {
        final res = await _api.dio.get<Map<String, dynamic>>('/api/v1/families/$familyId/help-calls/$helpId');
        return HelpCall.fromJson(res.data!);
      });

  @override
  Future<HelpCall> handleHelp(String familyId, String helpId) => _call(() async {
        final res = await _api.dio.post<Map<String, dynamic>>('/api/v1/families/$familyId/help-calls/$helpId/handle', data: const <String, Object?>{});
        return HelpCall.fromJson(res.data!);
      });

  @override
  Future<void> checkIn(String familyId, String personId) =>
      _call(() => _api.dio.post<void>('/api/v1/families/$familyId/children/$personId/check-in', data: const <String, Object?>{}));

  @override
  Future<void> setCheckInTime(String familyId, String personId, String? time) =>
      _call(() => _api.dio.put<void>('/api/v1/families/$familyId/children/$personId/check-in-time', data: {'time': time}));
}

final elderCareRepositoryProvider = Provider<ElderCareRepository>((ref) => ApiElderCareRepository(ref.watch(apiClientProvider)));

final elderStatusProvider = FutureProvider.autoDispose.family<List<ElderStatus>, String>((ref, familyId) async {
  return ref.watch(elderCareRepositoryProvider).status(familyId);
});

final helpCallProvider = FutureProvider.autoDispose.family<HelpCall, (String, String)>((ref, key) async {
  return ref.watch(elderCareRepositoryProvider).help(key.$1, key.$2);
});
