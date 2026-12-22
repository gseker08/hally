import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../child_mode/child_mode_repository.dart';

/// Someone in a call. [identity] is `u:{userId}` for an adult or `c:{childId}` for a child's phone.
class CallParty {
  const CallParty({required this.identity, required this.name, required this.kind, this.userId, this.childId});

  factory CallParty.fromJson(Map<String, dynamic> j) => CallParty(
        identity: j['identity'] as String,
        name: j['name'] as String? ?? '',
        kind: j['kind'] as String? ?? '',
        userId: j['userId'] as String?,
        childId: j['childId'] as String?,
      );

  final String identity;
  final String name;

  /// Parent, Caregiver, Child, Family (the whole family in the contact list) or Former.
  final String kind;
  final String? userId;
  final String? childId;

  bool get isChild => kind == 'Child';
}

/// A call as the server keeps it (who, how it ended). The media itself never touches the API.
class CallInfo {
  const CallInfo({
    required this.id,
    required this.familyId,
    required this.kind,
    required this.video,
    required this.status,
    required this.caller,
    this.callee,
    this.invited = const [],
    this.inCall = const [],
    required this.startedAt,
    this.answeredAt,
    this.endedAt,
    this.durationSeconds,
  });

  factory CallInfo.fromJson(Map<String, dynamic> j) => CallInfo(
        id: j['id'] as String,
        familyId: j['familyId'] as String,
        kind: j['kind'] as String,
        video: j['video'] as bool? ?? true,
        status: j['status'] as String,
        caller: CallParty.fromJson(j['caller'] as Map<String, dynamic>),
        callee: j['callee'] == null ? null : CallParty.fromJson(j['callee'] as Map<String, dynamic>),
        invited: (j['invited'] as List<dynamic>? ?? const []).cast<String>(),
        inCall: (j['inCall'] as List<dynamic>? ?? const []).cast<String>(),
        startedAt: DateTime.parse(j['startedAt'] as String),
        answeredAt: j['answeredAt'] == null ? null : DateTime.parse(j['answeredAt'] as String),
        endedAt: j['endedAt'] == null ? null : DateTime.parse(j['endedAt'] as String),
        durationSeconds: j['durationSeconds'] as int?,
      );

  final String id;
  final String familyId;

  /// Direct or Family.
  final String kind;
  final bool video;

  /// Ringing, Active, Ended, Missed or Declined.
  final String status;
  final CallParty caller;
  final CallParty? callee;
  final List<String> invited;
  final List<String> inCall;
  final DateTime startedAt;
  final DateTime? answeredAt;
  final DateTime? endedAt;
  final int? durationSeconds;

  bool get isFamily => kind == 'Family';
  bool get isOpen => status == 'Ringing' || status == 'Active';
  bool get isRinging => status == 'Ringing';
  bool get isMissed => status == 'Missed';
  bool get isDeclined => status == 'Declined';

  /// How long an unanswered call rings before it counts as missed (the server's limit).
  static const ringFor = Duration(seconds: 45);
}

/// What the app needs to enter the call's room on the media server.
class CallJoin {
  const CallJoin({required this.call, required this.url, required this.token, required this.room, required this.identity});

  factory CallJoin.fromJson(Map<String, dynamic> j) => CallJoin(
        call: CallInfo.fromJson(j['call'] as Map<String, dynamic>),
        url: j['url'] as String,
        token: j['token'] as String,
        room: j['room'] as String,
        identity: j['identity'] as String,
      );

  final CallInfo call;
  final String url;
  final String token;
  final String room;
  final String identity;
}

/// Someone the caller may call. [to] is what [CallsApi.start] takes; [reason] is `quiet_hours` when a child's phone
/// cannot ring right now.
class CallContact {
  const CallContact({required this.to, required this.party, this.reason});

  factory CallContact.fromJson(Map<String, dynamic> j) =>
      CallContact(to: j['to'] as String, party: CallParty.fromJson(j['party'] as Map<String, dynamic>), reason: j['reason'] as String?);

  final String to;
  final CallParty party;
  final String? reason;

  bool get available => reason == null;
}

class CallSettings {
  const CallSettings({required this.caregiverCanCallChildren, required this.childQuietHours, this.siblingChat = true});

  factory CallSettings.fromJson(Map<String, dynamic> j) => CallSettings(
      caregiverCanCallChildren: j['caregiverCanCallChildren'] as bool,
      childQuietHours: j['childQuietHours'] as bool,
      siblingChat: j['siblingChat'] as bool? ?? true);

  final bool caregiverCanCallChildren;
  final bool childQuietHours;

  /// Children's phones may write to each other (the parents can read those chats).
  final bool siblingChat;

  CallSettings copyWith({bool? caregiverCanCallChildren, bool? childQuietHours, bool? siblingChat}) => CallSettings(
      caregiverCanCallChildren: caregiverCanCallChildren ?? this.caregiverCanCallChildren,
      childQuietHours: childQuietHours ?? this.childQuietHours,
      siblingChat: siblingChat ?? this.siblingChat);

  Map<String, dynamic> toJson() =>
      {'caregiverCanCallChildren': caregiverCanCallChildren, 'childQuietHours': childQuietHours, 'siblingChat': siblingChat};
}

/// The call endpoints, for an adult in a family or for a child's phone. Errors come as [ApiException]
/// (`call.unavailable` when the server has no media server, `call.child_quiet_hours`, `call.full`, ...).
abstract interface class CallsApi {
  Future<List<CallContact>> contacts();
  Future<CallJoin> start(String to, {bool video = true});
  Future<CallJoin> accept(String callId);
  Future<CallInfo> decline(String callId);
  Future<CallInfo> leave(String callId);
  Future<CallInfo> get(String callId);

  /// Calls ringing for this person or that they are in.
  Future<List<CallInfo>> open();
}

class _DioCallsApi implements CallsApi {
  _DioCallsApi(this._dio, this._base);

  final Dio _dio;
  final String _base;

  Future<T> _call<T>(Future<T> Function() f) async {
    try {
      return await f();
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }

  @override
  Future<List<CallContact>> contacts() => _call(() async {
        final res = await _dio.get<List<dynamic>>('$_base/contacts');
        return res.data!.map((e) => CallContact.fromJson(e as Map<String, dynamic>)).toList();
      });

  @override
  Future<CallJoin> start(String to, {bool video = true}) => _call(() async {
        return CallJoin.fromJson((await _dio.post<Map<String, dynamic>>(_base, data: {'to': to, 'video': video})).data!);
      });

  @override
  Future<CallJoin> accept(String callId) =>
      _call(() async => CallJoin.fromJson((await _dio.post<Map<String, dynamic>>('$_base/$callId/accept')).data!));

  @override
  Future<CallInfo> decline(String callId) =>
      _call(() async => CallInfo.fromJson((await _dio.post<Map<String, dynamic>>('$_base/$callId/decline')).data!));

  @override
  Future<CallInfo> leave(String callId) => _call(() async => CallInfo.fromJson((await _dio.post<Map<String, dynamic>>('$_base/$callId/leave')).data!));

  @override
  Future<CallInfo> get(String callId) => _call(() async => CallInfo.fromJson((await _dio.get<Map<String, dynamic>>('$_base/$callId')).data!));

  @override
  Future<List<CallInfo>> open() => _call(() async {
        final res = await _dio.get<List<dynamic>>('$_base/open');
        return res.data!.map((e) => CallInfo.fromJson(e as Map<String, dynamic>)).toList();
      });
}

/// Adult side: also the call history and the family's call settings.
class FamilyCallsApi extends _DioCallsApi {
  FamilyCallsApi(ApiClient api, this.familyId) : super(api.dio, '/api/v1/families/$familyId/calls');

  final String familyId;

  /// The call cards of a chat: `family`, or the other adult's user id.
  Future<List<CallInfo>> history({String? with_, int limit = 50}) => _call(() async {
        final res = await _dio.get<List<dynamic>>(_base, queryParameters: {if (with_ != null) 'with': with_, 'limit': limit});
        return res.data!.map((e) => CallInfo.fromJson(e as Map<String, dynamic>)).toList();
      });

  Future<CallSettings> settings() =>
      _call(() async => CallSettings.fromJson((await _dio.get<Map<String, dynamic>>('/api/v1/families/$familyId/call-settings')).data!));

  Future<CallSettings> saveSettings(CallSettings s) => _call(() async =>
      CallSettings.fromJson((await _dio.put<Map<String, dynamic>>('/api/v1/families/$familyId/call-settings', data: s.toJson())).data!));
}

/// The child's phone: same endpoints under `/api/v1/child/calls`, authenticated with the pairing token.
class ChildCallsApi extends _DioCallsApi {
  ChildCallsApi(ChildSessionStorage sessions, {Dio? dio}) : super(dio ?? childDio(sessions), '/api/v1/child/calls');

  /// A Dio that signs requests with the child phone's pairing token.
  static Dio childDio(ChildSessionStorage sessions) {
    final dio = Dio(hallyApiOptions());
    dio.interceptors.add(QueuedInterceptorsWrapper(onRequest: (options, handler) async {
      final session = await sessions.read();
      if (session != null) options.headers['X-Hally-Child'] = session.token;
      handler.next(options);
    }));
    return dio;
  }

  /// Lets a parent's call ring this phone.
  /// [voipToken]: iPhone only, so calls ring on the call screen (CallKit) when the app is closed.
  Future<void> registerPushToken(String? token, {String? voipToken}) =>
      _call(() => _dio.put<void>('/api/v1/child/push-token', data: {'token': token, if (voipToken != null) 'voipToken': voipToken}));
}

final familyCallsApiProvider = Provider.family<FamilyCallsApi, String>((ref, familyId) => FamilyCallsApi(ref.watch(apiClientProvider), familyId));

final childCallsApiProvider = Provider<ChildCallsApi>((ref) => ChildCallsApi(ref.watch(childSessionStorageProvider)));

/// Call cards for one chat (newest first).
final chatCallsProvider = FutureProvider.autoDispose.family<List<CallInfo>, ({String familyId, String chatKey})>(
    (ref, k) => ref.watch(familyCallsApiProvider(k.familyId)).history(with_: k.chatKey));

final callSettingsProvider = FutureProvider.autoDispose.family<CallSettings, String>((ref, familyId) => ref.watch(familyCallsApiProvider(familyId)).settings());
