import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';

/// Birthday, Anniversary or Other.
enum SpecialDayKind {
  birthday('Birthday'),
  anniversary('Anniversary'),
  other('Other');

  const SpecialDayKind(this.wire);

  final String wire;

  static SpecialDayKind parse(String? s) => values.firstWhere((k) => k.wire == s, orElse: () => SpecialDayKind.other);
}

/// Özel gün: a yearly birthday or anniversary with its countdown. [name] is the child's name for a child's day.
class SpecialDay {
  const SpecialDay({
    required this.id,
    required this.kind,
    required this.name,
    required this.month,
    required this.day,
    required this.nextDate,
    this.title,
    this.childId,
    this.year,
    this.daysLeft = 0,
    this.turning,
    this.parentsOnly = false,
    this.remindWeekBefore = true,
    this.remindDayBefore = true,
    this.remindOnDay = true,
  });

  factory SpecialDay.fromJson(Map<String, dynamic> j) => SpecialDay(
        id: j['id'] as String,
        kind: SpecialDayKind.parse(j['kind'] as String?),
        name: j['name'] as String? ?? '',
        title: j['title'] as String?,
        childId: j['childId'] as String?,
        month: j['month'] as int,
        day: j['day'] as int,
        year: j['year'] as int?,
        nextDate: DateTime.parse(j['nextDate'] as String),
        daysLeft: j['daysLeft'] as int? ?? 0,
        turning: j['turning'] as int?,
        parentsOnly: j['parentsOnly'] as bool? ?? false,
        remindWeekBefore: j['remindWeekBefore'] as bool? ?? true,
        remindDayBefore: j['remindDayBefore'] as bool? ?? true,
        remindOnDay: j['remindOnDay'] as bool? ?? true,
      );

  final String id;
  final SpecialDayKind kind;
  final String name;
  final String? title;
  final String? childId;
  final int month;
  final int day;
  final int? year;

  /// The next time it comes round (today counts).
  final DateTime nextDate;

  /// 0 is today.
  final int daysLeft;

  /// Age or anniversary number on [nextDate]; null without a year.
  final int? turning;
  final bool parentsOnly;
  final bool remindWeekBefore;
  final bool remindDayBefore;
  final bool remindOnDay;
}

/// What the app sends to add or change a day.
class SpecialDayDraft {
  const SpecialDayDraft({
    required this.kind,
    required this.month,
    required this.day,
    this.title,
    this.childId,
    this.year,
    this.parentsOnly = false,
    this.remindWeekBefore = true,
    this.remindDayBefore = true,
    this.remindOnDay = true,
  });

  final SpecialDayKind kind;
  final String? title;
  final String? childId;
  final int month;
  final int day;
  final int? year;
  final bool parentsOnly;
  final bool remindWeekBefore;
  final bool remindDayBefore;
  final bool remindOnDay;

  Map<String, dynamic> toJson() => {
        'kind': kind.wire,
        'title': title,
        'childId': childId,
        'month': month,
        'day': day,
        'year': year,
        'parentsOnly': parentsOnly,
        'remindWeekBefore': remindWeekBefore,
        'remindDayBefore': remindDayBefore,
        'remindOnDay': remindOnDay,
      };
}

abstract interface class SpecialDaysRepository {
  Future<List<SpecialDay>> list(String familyId);
  Future<SpecialDay> create(String familyId, SpecialDayDraft draft);
  Future<SpecialDay> update(String familyId, String id, SpecialDayDraft draft);
  Future<void> delete(String familyId, String id);
}

class ApiSpecialDaysRepository implements SpecialDaysRepository {
  ApiSpecialDaysRepository(this._api);

  final ApiClient _api;

  String _base(String familyId) => '/api/v1/families/$familyId/special-days';

  Future<T> _call<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }

  @override
  Future<List<SpecialDay>> list(String familyId) => _call(() async {
        final res = await _api.dio.get<List<dynamic>>(_base(familyId));
        return [for (final d in res.data!) SpecialDay.fromJson(d as Map<String, dynamic>)];
      });

  @override
  Future<SpecialDay> create(String familyId, SpecialDayDraft draft) =>
      _call(() async => SpecialDay.fromJson((await _api.dio.post<Map<String, dynamic>>(_base(familyId), data: draft.toJson())).data!));

  @override
  Future<SpecialDay> update(String familyId, String id, SpecialDayDraft draft) =>
      _call(() async => SpecialDay.fromJson((await _api.dio.put<Map<String, dynamic>>('${_base(familyId)}/$id', data: draft.toJson())).data!));

  @override
  Future<void> delete(String familyId, String id) => _call(() => _api.dio.delete<dynamic>('${_base(familyId)}/$id'));
}

final specialDaysRepositoryProvider = Provider<SpecialDaysRepository>((ref) => ApiSpecialDaysRepository(ref.watch(apiClientProvider)));

/// The family's special days, nearest first.
final specialDaysProvider = FutureProvider.autoDispose.family<List<SpecialDay>, String>((ref, familyId) => ref.watch(specialDaysRepositoryProvider).list(familyId));

/// Today shows a countdown card this many days ahead.
const specialDayTodayWindow = 7;
