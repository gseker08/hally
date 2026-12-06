import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../messages/chat_realtime.dart';

/// What a caregiver suggests; each runs as the parent's own action once a parent approves.
abstract final class ChangeKind {
  static const lessonSet = 'LessonSet';
  static const examCreate = 'ExamCreate';
  static const examUpdate = 'ExamUpdate';
  static const examDelete = 'ExamDelete';
  static const examResult = 'ExamResult';
  static const habitCreate = 'HabitCreate';
  static const habitDelete = 'HabitDelete';
  static const taskCreate = 'TaskCreate';
  static const choreCreate = 'ChoreCreate';
}

/// "Onay bekliyor": a record a caregiver added, changed or deleted, waiting for a parent.
class PendingChange {
  const PendingChange({
    required this.id,
    required this.kind,
    required this.title,
    required this.requestedByUserId,
    required this.requestedByName,
    required this.createdAt,
    this.status = 'Pending',
    this.childId,
    this.childName,
    this.targetId,
    this.payload = const {},
  });

  factory PendingChange.fromJson(Map<String, dynamic> j) => PendingChange(
        id: j['id'] as String,
        kind: j['kind'] as String,
        status: j['status'] as String? ?? 'Pending',
        childId: j['childId'] as String?,
        childName: j['childName'] as String?,
        targetId: j['targetId'] as String?,
        title: j['title'] as String? ?? '',
        requestedByUserId: j['requestedByUserId'] as String,
        requestedByName: j['requestedByName'] as String? ?? '',
        createdAt: DateTime.parse(j['createdAt'] as String).toLocal(),
        payload: j['payload'] is Map ? Map<String, dynamic>.from(j['payload'] as Map) : const {},
      );

  final String id;

  /// See [ChangeKind].
  final String kind;
  final String status;
  final String? childId;
  final String? childName;

  /// The exam or habit an update, delete or result is about.
  final String? targetId;

  /// "Matematik", "Dişlerini fırçala".
  final String title;
  final String requestedByUserId;
  final String requestedByName;
  final DateTime createdAt;

  /// The suggested request as the caregiver sent it.
  final Map<String, dynamic> payload;

  bool get isDelete => kind == ChangeKind.examDelete || kind == ChangeKind.habitDelete || (kind == ChangeKind.lessonSet && ((payload['subject'] as String?) ?? '').trim().isEmpty);

  /// A parent can set cherries while approving an exam result or a cherry chore.
  bool get givesCherries => kind == ChangeKind.examResult || kind == ChangeKind.choreCreate;
}

abstract interface class ApprovalsRepository {
  Future<List<PendingChange>> list(String familyId);

  /// [body] holds the request for the kind, e.g. `{'exam': draft.toJson()}`.
  Future<PendingChange> propose(String familyId, String kind, {String? targetId, Map<String, dynamic> body = const {}});
  Future<PendingChange> approve(String familyId, String changeId, {int? cherries});
  Future<PendingChange> reject(String familyId, String changeId);
  Future<void> withdraw(String familyId, String changeId);
}

class ApiApprovalsRepository implements ApprovalsRepository {
  ApiApprovalsRepository(this._api);

  final ApiClient _api;

  String _base(String familyId) => '/api/v1/families/$familyId/changes';

  Future<T> _call<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }

  @override
  Future<List<PendingChange>> list(String familyId) => _call(() async {
        final res = await _api.dio.get<List<dynamic>>(_base(familyId));
        return [for (final c in res.data!) PendingChange.fromJson(c as Map<String, dynamic>)];
      });

  @override
  Future<PendingChange> propose(String familyId, String kind, {String? targetId, Map<String, dynamic> body = const {}}) => _call(() async =>
      PendingChange.fromJson((await _api.dio.post<Map<String, dynamic>>(_base(familyId), data: {'kind': kind, if (targetId != null) 'targetId': targetId, ...body})).data!));

  @override
  Future<PendingChange> approve(String familyId, String changeId, {int? cherries}) => _call(() async => PendingChange.fromJson(
      (await _api.dio.post<Map<String, dynamic>>('${_base(familyId)}/$changeId/approve', data: {if (cherries != null) 'cherries': cherries})).data!));

  @override
  Future<PendingChange> reject(String familyId, String changeId) =>
      _call(() async => PendingChange.fromJson((await _api.dio.post<Map<String, dynamic>>('${_base(familyId)}/$changeId/reject')).data!));

  @override
  Future<void> withdraw(String familyId, String changeId) => _call(() => _api.dio.delete<dynamic>('${_base(familyId)}/$changeId'));
}

final approvalsRepositoryProvider = Provider<ApprovalsRepository>((ref) => ApiApprovalsRepository(ref.watch(apiClientProvider)));

/// Suggestions waiting for a parent: every one for parents, their own for a caregiver. Follows changes live.
final pendingChangesProvider = FutureProvider.autoDispose.family<List<PendingChange>, String>((ref, familyId) async {
  final live = ref.watch(chatRealtimeProvider).changesEvents.where((e) => e['familyId'] == familyId).listen((_) => ref.invalidateSelf());
  ref.onDispose(live.cancel);
  return ref.watch(approvalsRepositoryProvider).list(familyId);
});

/// The waiting suggestions of one kind group (e.g. exams), for showing "Onay bekliyor" rows in place.
List<PendingChange> pendingOf(List<PendingChange>? all, Set<String> kinds) => [for (final c in all ?? const <PendingChange>[]) if (kinds.contains(c.kind)) c];

/// A record's id → its waiting suggestion (an edit, delete or result), so the row can say "Onay bekliyor".
Map<String, PendingChange> pendingByTarget(List<PendingChange>? all) => {for (final c in all ?? const <PendingChange>[]) if (c.targetId != null) c.targetId!: c};
