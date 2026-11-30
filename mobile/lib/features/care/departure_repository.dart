import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';

DateTime _day(String s) => DateTime.parse(s);
String _ymd(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Someone a departing caregiver's item can go to.
class HandoverPerson {
  const HandoverPerson({required this.userId, required this.name, required this.role, this.kinship});

  factory HandoverPerson.fromJson(Map<String, dynamic> j) =>
      HandoverPerson(userId: j['userId'] as String, name: j['name'] as String, role: j['role'] as String, kinship: j['kinship'] as String?);

  final String userId;
  final String name;
  final String role;
  final String? kinship;
}

/// One item on the handover list: an open task, a weekly school run or a school-run change for a date.
class HandoverItem {
  const HandoverItem({required this.kind, required this.id, this.title, this.dueAt, this.weekday, this.date, this.dutyKind, this.time, this.toUserId});

  final String kind; // Task, DutyRule, DutyOverride
  final String id;
  final String? title;
  final DateTime? dueAt;

  /// DutyRule: 0 Monday … 6 Sunday.
  final int? weekday;

  /// DutyOverride.
  final DateTime? date;

  /// "DropOff" or "PickUp".
  final String? dutyKind;

  /// "HH:mm:ss" or null.
  final String? time;
  final String? toUserId;
}

class Handover {
  const Handover({required this.today, this.lastDay, this.askHandoff = true, this.askNote = true, this.items = const [], this.people = const []});

  factory Handover.fromJson(Map<String, dynamic> j) => Handover(
        today: _day(j['today'] as String),
        lastDay: j['lastDay'] == null ? null : _day(j['lastDay'] as String),
        askHandoff: j['askHandoff'] as bool? ?? true,
        askNote: j['askNote'] as bool? ?? true,
        items: [
          for (final t in j['tasks'] as List? ?? const [])
            HandoverItem(
              kind: 'Task',
              id: t['id'] as String,
              title: t['title'] as String,
              dueAt: t['dueAt'] == null ? null : DateTime.parse(t['dueAt'] as String).toLocal(),
              toUserId: t['toUserId'] as String?,
            ),
          for (final r in j['rules'] as List? ?? const [])
            HandoverItem(
              kind: 'DutyRule',
              id: r['id'] as String,
              weekday: r['weekday'] as int,
              dutyKind: r['kind'] as String,
              time: r['time'] as String?,
              toUserId: r['toUserId'] as String?,
            ),
          for (final o in j['overrides'] as List? ?? const [])
            HandoverItem(
              kind: 'DutyOverride',
              id: o['id'] as String,
              date: _day(o['date'] as String),
              dutyKind: o['kind'] as String,
              time: o['time'] as String?,
              toUserId: o['toUserId'] as String?,
            ),
        ],
        people: [for (final p in j['people'] as List? ?? const []) HandoverPerson.fromJson(p as Map<String, dynamic>)],
      );

  final DateTime today;
  final DateTime? lastDay;
  final bool askHandoff;
  final bool askNote;
  final List<HandoverItem> items;
  final List<HandoverPerson> people;
}

/// "Eski bakıcılar".
class FormerCaregiver {
  const FormerCaregiver({required this.id, required this.userId, required this.displayName, required this.joinedAt, required this.leftAt, this.childIds = const [], this.canSeeHealth = false});

  factory FormerCaregiver.fromJson(Map<String, dynamic> j) => FormerCaregiver(
        id: j['id'] as String,
        userId: j['userId'] as String,
        displayName: j['displayName'] as String,
        joinedAt: DateTime.parse(j['joinedAt'] as String).toLocal(),
        leftAt: DateTime.parse(j['leftAt'] as String).toLocal(),
        childIds: [for (final c in j['childIds'] as List? ?? const []) c as String],
        canSeeHealth: j['canSeeHealth'] as bool? ?? false,
      );

  final String id;
  final String userId;
  final String displayName;
  final DateTime joinedAt;
  final DateTime leftAt;
  final List<String> childIds;
  final bool canSeeHealth;
}

/// "Bilmeniz gerekenler": what a caregiver knows about a child.
class CaregiverNote {
  const CaregiverNote({required this.id, this.byName, this.routines, this.watch, this.tips, required this.updatedAt, this.mine = false});

  factory CaregiverNote.fromJson(Map<String, dynamic> j) => CaregiverNote(
        id: j['id'] as String,
        byName: j['byName'] as String?,
        routines: j['routines'] as String?,
        watch: j['watch'] as String?,
        tips: j['tips'] as String?,
        updatedAt: DateTime.parse(j['updatedAt'] as String).toLocal(),
        mine: j['mine'] as bool? ?? false,
      );

  final String id;
  final String? byName;
  final String? routines;
  final String? watch;
  final String? tips;
  final DateTime updatedAt;
  final bool mine;
}

class DepartureRepository {
  DepartureRepository(this._api);

  final ApiClient _api;

  Future<T> _call<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }

  Future<Handover> handover(String familyId, String userId) => _call(() async {
        final res = await _api.dio.get<Map<String, dynamic>>('/api/v1/families/$familyId/members/$userId/handover');
        return Handover.fromJson(res.data!);
      });

  /// [to] maps item ids to who takes them over (null = left empty).
  Future<Handover> plan(String familyId, String userId,
          {required DateTime lastDay, required bool askHandoff, required bool askNote, required List<HandoverItem> items, required Map<String, String?> to}) =>
      _call(() async {
        final res = await _api.dio.put<Map<String, dynamic>>('/api/v1/families/$familyId/members/$userId/departure', data: {
          'lastDay': _ymd(lastDay),
          'askHandoff': askHandoff,
          'askNote': askNote,
          'items': [
            for (final i in items) {'kind': i.kind, 'id': i.id, 'toUserId': to[i.id]},
          ],
        });
        return Handover.fromJson(res.data!);
      });

  Future<void> cancel(String familyId, String userId) =>
      _call(() => _api.dio.delete<dynamic>('/api/v1/families/$familyId/members/$userId/departure'));

  Future<List<FormerCaregiver>> former(String familyId) => _call(() async {
        final res = await _api.dio.get<List<dynamic>>('/api/v1/families/$familyId/former-caregivers');
        return [for (final f in res.data!) FormerCaregiver.fromJson(f as Map<String, dynamic>)];
      });

  Future<void> forget(String familyId, String id) => _call(() => _api.dio.delete<dynamic>('/api/v1/families/$familyId/former-caregivers/$id'));

  Future<List<CaregiverNote>> notes(String familyId, String childId) => _call(() async {
        final res = await _api.dio.get<List<dynamic>>('/api/v1/families/$familyId/children/$childId/caregiver-notes');
        return [for (final n in res.data!) CaregiverNote.fromJson(n as Map<String, dynamic>)];
      });

  Future<CaregiverNote> saveMine(String familyId, String childId, {String? routines, String? watch, String? tips}) => _call(() async {
        final res = await _api.dio.put<Map<String, dynamic>>('/api/v1/families/$familyId/children/$childId/caregiver-notes/mine',
            data: {'routines': routines, 'watch': watch, 'tips': tips});
        return CaregiverNote.fromJson(res.data!);
      });

  Future<void> deleteNote(String familyId, String childId, String noteId) =>
      _call(() => _api.dio.delete<dynamic>('/api/v1/families/$familyId/children/$childId/caregiver-notes/$noteId'));
}

final departureRepositoryProvider = Provider<DepartureRepository>((ref) => DepartureRepository(ref.watch(apiClientProvider)));

final handoverProvider = FutureProvider.autoDispose.family<Handover, (String, String)>(
    (ref, k) => ref.watch(departureRepositoryProvider).handover(k.$1, k.$2));

final formerCaregiversProvider = FutureProvider.autoDispose.family<List<FormerCaregiver>, String>(
    (ref, familyId) => ref.watch(departureRepositoryProvider).former(familyId));

final caregiverNotesProvider = FutureProvider.autoDispose.family<List<CaregiverNote>, (String, String)>(
    (ref, k) => ref.watch(departureRepositoryProvider).notes(k.$1, k.$2));
