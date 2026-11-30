import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../rides/rides.dart' show rideDay;

class PrepItem {
  const PrepItem({required this.id, required this.text, this.done = false, this.doneBy, this.doneByChild = false});

  factory PrepItem.fromJson(Map<String, dynamic> j) => PrepItem(
        id: j['id'] as String,
        text: j['text'] as String,
        done: j['done'] as bool? ?? false,
        doneBy: j['doneBy'] as String?,
        doneByChild: j['doneByChild'] as bool? ?? false,
      );

  final String id;
  final String text;
  final bool done;

  /// First name of whoever ticked it (an adult or the child).
  final String? doneBy;
  final bool doneByChild;
}

/// One packing list for one day, made for an event occurrence or by hand.
class PrepList {
  const PrepList({
    required this.id,
    required this.title,
    required this.emoji,
    required this.day,
    this.templateId,
    this.eventId,
    this.eventTitle,
    this.startsAt,
    this.childIds = const [],
    this.childPhone = true,
    this.completedAt,
    this.items = const [],
    this.dropOff,
    this.pickUp,
  });

  factory PrepList.fromJson(Map<String, dynamic> j) => PrepList(
        id: j['id'] as String,
        templateId: j['templateId'] as String?,
        title: j['title'] as String,
        emoji: j['emoji'] as String? ?? '📝',
        day: DateTime.parse(j['day'] as String),
        eventId: j['eventId'] as String?,
        eventTitle: j['eventTitle'] as String?,
        startsAt: j['startsAt'] == null ? null : DateTime.parse(j['startsAt'] as String).toLocal(),
        childIds: [for (final c in j['childIds'] as List? ?? const []) c as String],
        childPhone: j['childPhone'] as bool? ?? true,
        completedAt: j['completedAt'] == null ? null : DateTime.parse(j['completedAt'] as String).toLocal(),
        items: [for (final i in j['items'] as List? ?? const []) PrepItem.fromJson(i as Map<String, dynamic>)],
        dropOff: j['dropOff'] as String?,
        pickUp: j['pickUp'] as String?,
      );

  final String id;
  final String? templateId;
  final String title;
  final String emoji;

  /// The family-local day the list is for.
  final DateTime day;
  final String? eventId;
  final String? eventTitle;
  final DateTime? startsAt;
  final List<String> childIds;
  final bool childPhone;
  final DateTime? completedAt;
  final List<PrepItem> items;

  /// Who takes the child to the event and who brings them back ("Kim götürecek?").
  final String? dropOff;
  final String? pickUp;

  int get doneCount => items.where((i) => i.done).length;
  bool get complete => items.isNotEmpty && doneCount == items.length;
}

class PrepEvent {
  const PrepEvent(this.id, this.title);

  final String id;
  final String title;
}

/// A reusable packing list ("Yüzme çantası").
class PrepTemplate {
  const PrepTemplate({
    required this.id,
    required this.title,
    required this.emoji,
    this.items = const [],
    this.keyword,
    this.events = const [],
    this.reminderTime = '20:00',
    this.childPhone = true,
  });

  factory PrepTemplate.fromJson(Map<String, dynamic> j) => PrepTemplate(
        id: j['id'] as String,
        title: j['title'] as String,
        emoji: j['emoji'] as String? ?? '📝',
        items: [for (final i in j['items'] as List? ?? const []) i as String],
        keyword: j['keyword'] as String?,
        events: [
          for (final e in j['events'] as List? ?? const []) PrepEvent((e as Map<String, dynamic>)['id'] as String, e['title'] as String),
        ],
        reminderTime: j['reminderTime'] as String?,
        childPhone: j['childPhone'] as bool? ?? true,
      );

  final String id;
  final String title;
  final String emoji;
  final List<String> items;

  /// Events whose title contains this word get the list.
  final String? keyword;

  /// Events the list was attached to by hand.
  final List<PrepEvent> events;

  /// "20:00" the evening before; null for no reminder.
  final String? reminderTime;
  final bool childPhone;

  bool get attached => keyword != null || events.isNotEmpty;
}

abstract interface class PrepRepository {
  Future<List<PrepTemplate>> templates(String familyId);

  /// Creates a template when [id] is null.
  Future<PrepTemplate> saveTemplate(String familyId, String? id,
      {required String title, required String emoji, required List<String> items, String? keyword, String? reminderTime, bool childPhone = true});
  Future<void> deleteTemplate(String familyId, String id);
  Future<PrepTemplate> attach(String familyId, String templateId, String eventId, {bool attach = true});
  Future<List<PrepList>> lists(String familyId, DateTime from, {DateTime? to});
  Future<PrepList> createList(String familyId, String templateId, DateTime day, List<String> childIds);
  Future<void> dismiss(String familyId, String listId);
  Future<PrepList> addItem(String familyId, String listId, String text);
  Future<PrepList> check(String familyId, String listId, String itemId, bool done);
}

class ApiPrepRepository implements PrepRepository {
  ApiPrepRepository(this._api);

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
  Future<List<PrepTemplate>> templates(String familyId) => _call(() async {
        final res = await _api.dio.get<List<dynamic>>('${_f(familyId)}/prep-templates');
        return [for (final t in res.data!) PrepTemplate.fromJson(t as Map<String, dynamic>)];
      });

  @override
  Future<PrepTemplate> saveTemplate(String familyId, String? id,
          {required String title, required String emoji, required List<String> items, String? keyword, String? reminderTime, bool childPhone = true}) =>
      _call(() async {
        final body = {'title': title, 'emoji': emoji, 'items': items, 'keyword': keyword, 'reminderTime': reminderTime, 'childPhone': childPhone};
        final res = id == null
            ? await _api.dio.post<Map<String, dynamic>>('${_f(familyId)}/prep-templates', data: body)
            : await _api.dio.put<Map<String, dynamic>>('${_f(familyId)}/prep-templates/$id', data: body);
        return PrepTemplate.fromJson(res.data!);
      });

  @override
  Future<void> deleteTemplate(String familyId, String id) => _call(() => _api.dio.delete<dynamic>('${_f(familyId)}/prep-templates/$id'));

  @override
  Future<PrepTemplate> attach(String familyId, String templateId, String eventId, {bool attach = true}) => _call(() async {
        final path = '${_f(familyId)}/prep-templates/$templateId/events/$eventId';
        final res = attach ? await _api.dio.put<Map<String, dynamic>>(path) : await _api.dio.delete<Map<String, dynamic>>(path);
        return PrepTemplate.fromJson(res.data!);
      });

  @override
  Future<List<PrepList>> lists(String familyId, DateTime from, {DateTime? to}) => _call(() async {
        final res = await _api.dio.get<List<dynamic>>('${_f(familyId)}/prep-lists', queryParameters: {'from': rideDay(from), if (to != null) 'to': rideDay(to)});
        return [for (final l in res.data!) PrepList.fromJson(l as Map<String, dynamic>)];
      });

  @override
  Future<PrepList> createList(String familyId, String templateId, DateTime day, List<String> childIds) => _call(() async => PrepList.fromJson(
      (await _api.dio.post<Map<String, dynamic>>('${_f(familyId)}/prep-lists', data: {'templateId': templateId, 'day': rideDay(day), 'childIds': childIds}))
          .data!));

  @override
  Future<void> dismiss(String familyId, String listId) => _call(() => _api.dio.delete<dynamic>('${_f(familyId)}/prep-lists/$listId'));

  @override
  Future<PrepList> addItem(String familyId, String listId, String text) => _call(() async =>
      PrepList.fromJson((await _api.dio.post<Map<String, dynamic>>('${_f(familyId)}/prep-lists/$listId/items', data: {'text': text})).data!));

  @override
  Future<PrepList> check(String familyId, String listId, String itemId, bool done) => _call(() async =>
      PrepList.fromJson((await _api.dio.put<Map<String, dynamic>>('${_f(familyId)}/prep-lists/$listId/items/$itemId', data: {'done': done})).data!));
}

final prepRepositoryProvider = Provider<PrepRepository>((ref) => ApiPrepRepository(ref.watch(apiClientProvider)));

final prepTemplatesProvider = FutureProvider.autoDispose.family<List<PrepTemplate>, String>((ref, familyId) => ref.watch(prepRepositoryProvider).templates(familyId));

/// The lists of one family-local day. Key: (familyId, day as yyyy-MM-dd).
final prepListsProvider = FutureProvider.autoDispose.family<List<PrepList>, (String, String)>(
    (ref, key) => ref.watch(prepRepositoryProvider).lists(key.$1, DateTime.parse(key.$2)));

(String, String) prepKey(String familyId, DateTime day) => (familyId, rideDay(day));

/// Tomorrow, date only (the "Yarın için hazırla" day).
DateTime prepTomorrow() {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day + 1);
}
