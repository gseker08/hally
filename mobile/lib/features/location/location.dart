import 'dart:async';

import 'package:battery_plus/battery_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:uuid/uuid.dart';

import '../../core/api/api_client.dart';
import '../../core/config/app_config.dart';
import '../child_mode/child_mode_repository.dart';
import '../messages/chat_realtime.dart';

/// "1 saat", "Bugün" or "Hep" on the "Konumum" page.
enum ShareDuration { hour, today, always }

extension on ShareDuration {
  String get api => switch (this) { ShareDuration.hour => 'Hour', ShareDuration.today => 'Today', ShareDuration.always => 'Always' };
}

/// One pin on the family map. Position fields are null when the person doesn't share right now.
class LocationPerson {
  const LocationPerson({
    required this.id,
    required this.isChild,
    required this.name,
    this.role,
    this.kinship,
    this.me = false,
    this.sharing = false,
    this.until,
    this.latitude,
    this.longitude,
    this.accuracyMeters,
    this.batteryPercent,
    this.positionAt,
    this.placeId,
    this.placeSince,
    this.visibleTo,
    this.elder = false,
    this.consent,
  });

  factory LocationPerson.fromJson(Map<String, dynamic> j) => LocationPerson(
        id: j['id'] as String,
        isChild: j['kind'] == 'Child',
        name: j['name'] as String? ?? '',
        role: j['role'] as String?,
        kinship: j['kinship'] as String?,
        me: j['me'] as bool? ?? false,
        sharing: j['sharing'] as bool? ?? false,
        until: _date(j['until']),
        latitude: (j['latitude'] as num?)?.toDouble(),
        longitude: (j['longitude'] as num?)?.toDouble(),
        accuracyMeters: (j['accuracyMeters'] as num?)?.toDouble(),
        batteryPercent: (j['batteryPercent'] as num?)?.toInt(),
        positionAt: _date(j['positionAt']),
        placeId: j['placeId'] as String?,
        placeSince: _date(j['placeSince']),
        visibleTo: (j['visibleTo'] as List?)?.cast<String>(),
        elder: j['elder'] as bool? ?? false,
        consent: j['consent'] as String?,
      );

  final String id;
  final bool isChild;
  final String name;

  /// Members only: Owner, Adult, Caregiver (caregivers and family members).
  final String? role;

  /// Family members ("Aile üyesi") only: PaternalGrandmother, MaternalAunt…; null for hired caregivers.
  final String? kinship;
  final bool me;
  final bool sharing;
  final DateTime? until;
  final double? latitude;
  final double? longitude;
  final double? accuracyMeters;
  final int? batteryPercent;
  final DateTime? positionAt;
  final String? placeId;
  final DateTime? placeSince;

  /// Caregivers and family members who may see this person; only parents and the person get it.
  final List<String>? visibleTo;

  /// A relative ("Yakınım"), not a child: they decide on their own Kolay mod phone.
  final bool elder;

  /// A relative the family asked to see: 'pending', 'yes' or 'no', as they answered on their phone.
  final String? consent;

  bool get hasPosition => latitude != null && longitude != null;
  bool get isParent => role == 'Owner' || role == 'Adult';
  String get firstName => name.trim().split(RegExp(r'\s+')).first;
}

/// A saved place ("Ev", "Okul") drawn as a circle.
class SavedPlace {
  const SavedPlace({
    this.id,
    required this.name,
    this.emoji = '📍',
    required this.latitude,
    required this.longitude,
    this.radiusMeters = 200,
    this.watchIds = const [],
    this.notifyArrive = true,
    this.notifyLeave = true,
  });

  factory SavedPlace.fromJson(Map<String, dynamic> j) => SavedPlace(
        id: j['id'] as String?,
        name: j['name'] as String,
        emoji: j['emoji'] as String? ?? '📍',
        latitude: (j['latitude'] as num).toDouble(),
        longitude: (j['longitude'] as num).toDouble(),
        radiusMeters: (j['radiusMeters'] as num?)?.toInt() ?? 200,
        watchIds: (j['watchIds'] as List? ?? const []).cast<String>(),
        notifyArrive: j['notifyArrive'] as bool? ?? true,
        notifyLeave: j['notifyLeave'] as bool? ?? true,
      );

  final String? id;
  final String name;
  final String emoji;
  final double latitude;
  final double longitude;
  final int radiusMeters;

  /// Members (user ids) and children whose arrivals/departures send an alert.
  final List<String> watchIds;
  final bool notifyArrive;
  final bool notifyLeave;

  Map<String, dynamic> toJson() => {
        'name': name,
        'emoji': emoji,
        'latitude': latitude,
        'longitude': longitude,
        'radiusMeters': radiusMeters,
        'watchIds': watchIds,
        'notifyArrive': notifyArrive,
        'notifyLeave': notifyLeave,
      };
}

class FamilyLocations {
  const FamilyLocations({this.people = const [], this.places = const []});

  factory FamilyLocations.fromJson(Map<String, dynamic> j) => FamilyLocations(
        people: [for (final p in (j['people'] as List? ?? const [])) LocationPerson.fromJson(p as Map<String, dynamic>)],
        places: [for (final p in (j['places'] as List? ?? const [])) SavedPlace.fromJson(p as Map<String, dynamic>)],
      );

  final List<LocationPerson> people;
  final List<SavedPlace> places;

  LocationPerson? get me => people.where((p) => p.me).firstOrNull;
  SavedPlace? place(String? id) => id == null ? null : places.where((p) => p.id == id).firstOrNull;
}

/// What the child's phone shows: the always-visible sharing notice and the family's places.
class ChildLocation {
  const ChildLocation({this.sharing = false, this.places = const [], this.ask = false, this.canStop = false, this.canStart = false});

  factory ChildLocation.fromJson(Map<String, dynamic> j) => ChildLocation(
        sharing: j['sharing'] as bool? ?? false,
        ask: j['ask'] as bool? ?? false,
        canStop: j['canStop'] as bool? ?? false,
        canStart: j['canStart'] as bool? ?? false,
        places: [
          for (final p in (j['places'] as List? ?? const []))
            (
              name: (p as Map<String, dynamic>)['name'] as String,
              emoji: p['emoji'] as String? ?? '📍',
              here: p['here'] as bool? ?? false,
              alerts: p['alerts'] as bool? ?? false,
            )
        ],
      );

  final bool sharing;
  final List<({String name, String emoji, bool here, bool alerts})> places;

  /// Kolay mod: the family asked to see this relative on the map; they have not answered yet.
  final bool ask;

  /// Kolay mod: shared because the relative said yes, so they can stop it themselves.
  final bool canStop;

  /// Kolay mod: not shared and not asked; the relative can start sharing themselves.
  final bool canStart;
}

/// A position fix from the phone.
class Fix {
  const Fix({required this.latitude, required this.longitude, this.accuracyMeters, this.batteryPercent, this.at});

  final double latitude;
  final double longitude;
  final double? accuracyMeters;
  final int? batteryPercent;
  final DateTime? at;

  Map<String, dynamic> toJson() => {
        'latitude': latitude,
        'longitude': longitude,
        'accuracyMeters': accuracyMeters,
        'batteryPercent': batteryPercent,
        'at': at?.toUtc().toIso8601String(),
      };
}

DateTime? _date(Object? v) => v == null ? null : DateTime.parse(v as String).toLocal();

abstract interface class LocationRepository {
  Future<FamilyLocations> map(String familyId);
  Future<FamilyLocations> setMine(String familyId, {required bool enabled, ShareDuration duration, List<String> visibleTo});
  Future<FamilyLocations> setChild(String familyId, String childId, {required bool enabled, List<String> visibleTo});

  /// Returns false when the server ignored it (sharing is off).
  Future<bool> report(String familyId, Fix fix);
  Future<SavedPlace> savePlace(String familyId, SavedPlace place);
  Future<void> deletePlace(String familyId, String placeId);
}

class ApiLocationRepository implements LocationRepository {
  ApiLocationRepository(this._api);

  final ApiClient _api;

  Future<T> _call<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }

  String _f(String familyId) => '/api/v1/families/$familyId';

  @override
  Future<FamilyLocations> map(String familyId) =>
      _call(() async => FamilyLocations.fromJson((await _api.dio.get<Map<String, dynamic>>('${_f(familyId)}/locations')).data!));

  @override
  Future<FamilyLocations> setMine(String familyId, {required bool enabled, ShareDuration duration = ShareDuration.always, List<String> visibleTo = const []}) =>
      _call(() async => FamilyLocations.fromJson((await _api.dio.put<Map<String, dynamic>>('${_f(familyId)}/locations/me',
              data: {'enabled': enabled, 'duration': duration.api, 'visibleTo': visibleTo}))
          .data!));

  @override
  Future<FamilyLocations> setChild(String familyId, String childId, {required bool enabled, List<String> visibleTo = const []}) =>
      _call(() async => FamilyLocations.fromJson(
          (await _api.dio.put<Map<String, dynamic>>('${_f(familyId)}/children/$childId/location', data: {'enabled': enabled, 'visibleTo': visibleTo}))
              .data!));

  @override
  Future<bool> report(String familyId, Fix fix) => _call(() async =>
      (await _api.dio.post<Map<String, dynamic>>('${_f(familyId)}/locations/me/position', data: fix.toJson())).data?['sharing'] as bool? ?? false);

  @override
  Future<SavedPlace> savePlace(String familyId, SavedPlace place) => _call(() async => SavedPlace.fromJson((place.id == null
          ? await _api.dio.post<Map<String, dynamic>>('${_f(familyId)}/places', data: place.toJson())
          : await _api.dio.put<Map<String, dynamic>>('${_f(familyId)}/places/${place.id}', data: place.toJson()))
      .data!));

  @override
  Future<void> deletePlace(String familyId, String placeId) => _call(() => _api.dio.delete<dynamic>('${_f(familyId)}/places/$placeId'));
}

/// The child phone's side (header X-Hally-Child), kept apart from [ChildApi].
abstract interface class ChildLocationApi {
  Future<ChildLocation> get();
  Future<ChildLocation> report(Fix fix);

  /// Kolay mod: the relative's own yes (share) or no (don't, or stop).
  Future<ChildLocation> answer({required bool share});
}

class DioChildLocationApi implements ChildLocationApi {
  DioChildLocationApi(this._sessions, {Dio? dio}) : _dio = dio ?? Dio(BaseOptions(baseUrl: AppConfig.apiBaseUrl, connectTimeout: const Duration(seconds: 15))) {
    _dio.interceptors.add(QueuedInterceptorsWrapper(onRequest: (options, handler) async {
      final session = await _sessions.read();
      if (session != null) options.headers['X-Hally-Child'] = session.token;
      if (options.method == 'POST') options.headers.putIfAbsent('Idempotency-Key', () => const Uuid().v4());
      handler.next(options);
    }));
  }

  final ChildSessionStorage _sessions;
  final Dio _dio;

  @override
  Future<ChildLocation> get() async {
    try {
      return ChildLocation.fromJson((await _dio.get<Map<String, dynamic>>('/api/v1/child/location')).data!);
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }

  @override
  Future<ChildLocation> report(Fix fix) async {
    try {
      return ChildLocation.fromJson((await _dio.post<Map<String, dynamic>>('/api/v1/child/location', data: fix.toJson())).data!);
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }

  @override
  Future<ChildLocation> answer({required bool share}) async {
    try {
      return ChildLocation.fromJson((await _dio.post<Map<String, dynamic>>('/api/v1/child/location/consent', data: {'share': share})).data!);
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }
}

final locationRepositoryProvider = Provider<LocationRepository>((ref) => ApiLocationRepository(ref.watch(apiClientProvider)));

final childLocationApiProvider = Provider<ChildLocationApi>((ref) => DioChildLocationApi(ref.watch(childSessionStorageProvider)));

/// The family map; reloads when anyone moves, sharing changes or a place changes.
final familyLocationsProvider = FutureProvider.autoDispose.family<FamilyLocations, String>((ref, familyId) async {
  final live = ref.watch(chatRealtimeProvider).locationEvents.where((e) => e['familyId'] == familyId).listen((_) => ref.invalidateSelf());
  ref.onDispose(live.cancel);
  return ref.watch(locationRepositoryProvider).map(familyId);
});

final childLocationProvider = FutureProvider.autoDispose<ChildLocation>((ref) => ref.watch(childLocationApiProvider).get());

/// Where the phone's position comes from. Tests replace it.
abstract interface class PositionSource {
  /// Asks for "while using the app" permission if needed. False when the person said no or location is off.
  Future<bool> ensurePermission();

  /// Fixes while the app is open, at most every [minGap] and only after moving [distanceMeters].
  Stream<Fix> watch({int distanceMeters, Duration minGap});
  Future<Fix?> current();
}

class GeolocatorPositionSource implements PositionSource {
  final _battery = Battery();

  @override
  Future<bool> ensurePermission() async {
    if (!await Geolocator.isLocationServiceEnabled()) return false;
    var p = await Geolocator.checkPermission();
    if (p == LocationPermission.denied) p = await Geolocator.requestPermission();
    return p == LocationPermission.whileInUse || p == LocationPermission.always;
  }

  Future<int?> _level() async {
    try {
      return await _battery.batteryLevel;
    } catch (_) {
      return null;
    }
  }

  Future<Fix> _fix(Position p) async =>
      Fix(latitude: p.latitude, longitude: p.longitude, accuracyMeters: p.accuracy, batteryPercent: await _level(), at: p.timestamp);

  @override
  Stream<Fix> watch({int distanceMeters = 50, Duration minGap = const Duration(seconds: 30)}) {
    DateTime? last;
    return Geolocator.getPositionStream(locationSettings: LocationSettings(accuracy: LocationAccuracy.high, distanceFilter: distanceMeters))
        .where((p) {
          final now = DateTime.now();
          if (last != null && now.difference(last!) < minGap) return false;
          last = now;
          return true;
        })
        .asyncMap(_fix);
  }

  @override
  Future<Fix?> current() async {
    try {
      return await _fix(await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high)));
    } catch (e) {
      debugPrint('location: no fix ($e)');
      return null;
    }
  }
}

final positionSourceProvider = Provider<PositionSource>((ref) => GeolocatorPositionSource());

/// Sends this phone's position while the app is open and the owner shares (phase 1: no background location).
/// [send] returns whether the server still wants positions; when it says no, reporting stops.
class LocationReporter {
  LocationReporter(this._source, this._send);

  final PositionSource _source;
  final Future<bool> Function(Fix fix) _send;
  StreamSubscription<Fix>? _sub;

  bool get running => _sub != null;

  Future<void> start() async {
    if (_sub != null) return;
    if (!await _source.ensurePermission()) return;
    final first = await _source.current();
    if (first != null && !await _safeSend(first)) return;
    _sub ??= _source.watch().listen((fix) async {
      if (!await _safeSend(fix)) await stop();
    });
  }

  Future<bool> _safeSend(Fix fix) async {
    try {
      return await _send(fix);
    } catch (e) {
      debugPrint('location: report failed ($e)');
      return true; // offline for a moment: keep trying
    }
  }

  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
  }
}
