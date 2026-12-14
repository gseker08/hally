import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../messages/chat_realtime.dart';

double _num(Object? v) => (v as num?)?.toDouble() ?? 0;

String _day(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

class Expense {
  const Expense({
    required this.id,
    required this.title,
    required this.amount,
    required this.category,
    required this.date,
    required this.paidByUserId,
    this.paidByName,
    this.childId,
    this.note,
    this.myShare = 0,
    this.personId,
    this.repeatMonthly = false,
    this.repeatOfId,
  });

  factory Expense.fromJson(Map<String, dynamic> j) => Expense(
        id: j['id'] as String,
        title: j['title'] as String,
        amount: _num(j['amount']),
        category: j['category'] as String,
        date: DateTime.parse(j['date'] as String),
        paidByUserId: j['paidByUserId'] as String,
        paidByName: j['paidByName'] as String?,
        childId: j['childId'] as String?,
        note: j['note'] as String?,
        myShare: _num(j['myShare']),
        personId: j['personId'] as String?,
        repeatMonthly: j['repeatMonthly'] as bool? ?? false,
        repeatOfId: j['repeatOfId'] as String?,
      );

  final String id;
  final String title;
  final double amount;

  /// School, Health, Clothes, Activity, Food, Other, or for a relative Medicine, CareSupplies, CareStaff.
  final String category;
  final DateTime date;
  final String paidByUserId;
  final String? paidByName;
  final String? childId;
  final String? note;
  final double myShare;

  /// A relative's care cost ("Babam").
  final String? personId;

  /// "Her ay tekrarla": the first of a monthly series; [repeatOfId] marks a month's copy.
  final bool repeatMonthly;
  final String? repeatOfId;

  bool get repeats => repeatMonthly || repeatOfId != null;
}

class Settlement {
  const Settlement({required this.id, required this.fromUserId, this.fromName, required this.toUserId, this.toName, required this.amount, required this.date});

  factory Settlement.fromJson(Map<String, dynamic> j) => Settlement(
        id: j['id'] as String,
        fromUserId: j['fromUserId'] as String,
        fromName: j['fromName'] as String?,
        toUserId: j['toUserId'] as String,
        toName: j['toName'] as String?,
        amount: _num(j['amount']),
        date: DateTime.parse(j['date'] as String),
      );

  final String id;
  final String fromUserId;
  final String? fromName;
  final String toUserId;
  final String? toName;
  final double amount;
  final DateTime date;
}

class ExpenseBalance {
  const ExpenseBalance({required this.userId, required this.name, this.net = 0});

  factory ExpenseBalance.fromJson(Map<String, dynamic> j) => ExpenseBalance(userId: j['userId'] as String, name: j['name'] as String, net: _num(j['net']));

  final String userId;
  final String name;

  /// Positive: the others owe this adult.
  final double net;
}

class SettleSuggestion {
  const SettleSuggestion({required this.fromUserId, required this.fromName, required this.toUserId, required this.toName, required this.amount});

  factory SettleSuggestion.fromJson(Map<String, dynamic> j) => SettleSuggestion(
        fromUserId: j['fromUserId'] as String,
        fromName: j['fromName'] as String,
        toUserId: j['toUserId'] as String,
        toName: j['toName'] as String,
        amount: _num(j['amount']),
      );

  final String fromUserId;
  final String fromName;
  final String toUserId;
  final String toName;
  final double amount;
}

class ExpenseMonth {
  const ExpenseMonth({
    required this.month,
    this.currency = 'TRY',
    this.total = 0,
    this.byCategory = const {},
    this.expenses = const [],
    this.settlements = const [],
    this.balances = const [],
    this.suggestion,
    this.suggestions = const [],
  });

  factory ExpenseMonth.fromJson(Map<String, dynamic> j) => ExpenseMonth(
        month: j['month'] as String,
        currency: j['currency'] as String? ?? 'TRY',
        total: _num(j['total']),
        byCategory: {for (final c in j['byCategory'] as List) (c as Map)['category'] as String: _num(c['amount'])},
        expenses: [for (final e in j['expenses'] as List) Expense.fromJson(e as Map<String, dynamic>)],
        settlements: [for (final s in j['settlements'] as List) Settlement.fromJson(s as Map<String, dynamic>)],
        balances: [for (final b in j['balances'] as List) ExpenseBalance.fromJson(b as Map<String, dynamic>)],
        suggestion: j['suggestion'] is Map ? SettleSuggestion.fromJson(Map<String, dynamic>.from(j['suggestion'] as Map)) : null,
        suggestions: [for (final x in (j['suggestions'] as List?) ?? const []) SettleSuggestion.fromJson(Map<String, dynamic>.from(x as Map))],
      );

  /// yyyy-MM.
  final String month;
  final String currency;
  final double total;
  final Map<String, double> byCategory;
  final List<Expense> expenses;
  final List<Settlement> settlements;
  final List<ExpenseBalance> balances;
  final SettleSuggestion? suggestion;

  /// Every payment that evens out (more than one with three or more sharers).
  final List<SettleSuggestion> suggestions;

  List<SettleSuggestion> get allSuggestions => suggestions.isNotEmpty ? suggestions : [if (suggestion != null) suggestion!];
}

class PersonCost {
  const PersonCost({required this.userId, required this.name, this.paid = 0, this.share = 0});

  factory PersonCost.fromJson(Map<String, dynamic> j) =>
      PersonCost(userId: j['userId'] as String, name: j['name'] as String? ?? '', paid: _num(j['paid']), share: _num(j['share']));

  final String userId;
  final String name;
  final double paid;
  final double share;
}

/// "Babam · Aralık özeti".
class CostSummary {
  const CostSummary({
    required this.month,
    this.total = 0,
    this.previousTotal = 0,
    this.byCategory = const {},
    this.people = const [],
    this.transfers = const [],
    this.lastMonths = const [],
  });

  factory CostSummary.fromJson(Map<String, dynamic> j) => CostSummary(
        month: j['month'] as String,
        total: _num(j['total']),
        previousTotal: _num(j['previousTotal']),
        byCategory: {for (final c in j['byCategory'] as List) (c as Map)['category'] as String: _num(c['amount'])},
        people: [for (final p in j['people'] as List) PersonCost.fromJson(Map<String, dynamic>.from(p as Map))],
        transfers: [for (final t in j['transfers'] as List) SettleSuggestion.fromJson(Map<String, dynamic>.from(t as Map))],
        lastMonths: [for (final m in j['lastMonths'] as List) ((m as Map)['month'] as String, _num(m['total']))],
      );

  final String month;
  final double total;
  final double previousTotal;
  final Map<String, double> byCategory;
  final List<PersonCost> people;
  final List<SettleSuggestion> transfers;
  final List<(String, double)> lastMonths;
}

/// "Babam'ın masraflarını kimler paylaşır?"
class CareCostSettings {
  const CareCostSettings({required this.personId, this.sharers = const [], this.weights, this.viewers = const [], this.adults = const []});

  factory CareCostSettings.fromJson(Map<String, dynamic> j) => CareCostSettings(
        personId: j['personId'] as String,
        sharers: [for (final s in j['sharers'] as List) s as String],
        weights: (j['weights'] as List?)?.map((w) => (w as num).toInt()).toList(),
        viewers: [for (final v in (j['viewers'] as List?) ?? const []) v as String],
        adults: [for (final a in (j['adults'] as List?) ?? const []) ExpenseBalance.fromJson(Map<String, dynamic>.from(a as Map))],
      );

  final String personId;
  final List<String> sharers;

  /// Percent per sharer; null splits equally.
  final List<int>? weights;
  final List<String> viewers;
  final List<ExpenseBalance> adults;
}

abstract interface class ExpensesRepository {
  /// [person]: null or "all", "home" (household and children) or a relative's id.
  Future<ExpenseMonth> month(String familyId, String? month, {String? person});
  Future<ExpenseMonth> add(String familyId,
      {required String title,
      required double amount,
      required String category,
      DateTime? date,
      String? paidByUserId,
      String? childId,
      String? note,
      List<String>? sharedWith,
      bool repeatMonthly = false,
      String? shoppingItemId});
  Future<ExpenseMonth> delete(String familyId, String expenseId);
  Future<ExpenseMonth> stopRepeat(String familyId, String expenseId);
  Future<ExpenseMonth> settle(String familyId, {required String toUserId, required double amount, String? personId});
  Future<ExpenseMonth> deleteSettlement(String familyId, String settlementId);
  Future<CostSummary> summary(String familyId, {required String month, required String person});
  Future<CareCostSettings> settings(String familyId, String personId);
  Future<CareCostSettings> saveSettings(String familyId, String personId, {required List<String> sharers, List<int>? weights, List<String> viewers = const []});
}

class ApiExpensesRepository implements ExpensesRepository {
  ApiExpensesRepository(this._api);

  final ApiClient _api;

  Future<ExpenseMonth> _month(Future<dynamic> Function() fn) async {
    try {
      return ExpenseMonth.fromJson((await fn()).data as Map<String, dynamic>);
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }

  String _u(String familyId) => '/api/v1/families/$familyId/expenses';

  @override
  Future<ExpenseMonth> month(String familyId, String? month, {String? person}) => _month(
      () => _api.dio.get<Map<String, dynamic>>(_u(familyId), queryParameters: {if (month != null) 'month': month, if (person != null) 'person': person}));

  @override
  Future<ExpenseMonth> add(String familyId,
          {required String title,
          required double amount,
          required String category,
          DateTime? date,
          String? paidByUserId,
          String? childId,
          String? note,
          List<String>? sharedWith,
          bool repeatMonthly = false,
          String? shoppingItemId}) =>
      _month(() => _api.dio.post<Map<String, dynamic>>(_u(familyId), data: {
            'title': title,
            'amount': amount,
            'category': category,
            if (date != null) 'date': _day(date),
            'paidByUserId': paidByUserId,
            'childId': childId,
            'note': note,
            if (sharedWith != null) 'sharedWith': sharedWith,
            if (repeatMonthly) 'repeatMonthly': true,
            if (shoppingItemId != null) 'shoppingItemId': shoppingItemId,
          }));

  @override
  Future<ExpenseMonth> stopRepeat(String familyId, String expenseId) =>
      _month(() => _api.dio.patch<Map<String, dynamic>>('${_u(familyId)}/$expenseId/repeat', data: {'repeatMonthly': false}));

  @override
  Future<CostSummary> summary(String familyId, {required String month, required String person}) async {
    try {
      final res = await _api.dio.get<Map<String, dynamic>>('${_u(familyId)}/summary', queryParameters: {'month': month, 'person': person});
      return CostSummary.fromJson(res.data!);
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }

  @override
  Future<CareCostSettings> settings(String familyId, String personId) async {
    try {
      final res = await _api.dio.get<Map<String, dynamic>>('/api/v1/families/$familyId/care-costs/$personId');
      return CareCostSettings.fromJson(res.data!);
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }

  @override
  Future<CareCostSettings> saveSettings(String familyId, String personId,
      {required List<String> sharers, List<int>? weights, List<String> viewers = const []}) async {
    try {
      final res = await _api.dio
          .put<Map<String, dynamic>>('/api/v1/families/$familyId/care-costs/$personId', data: {'sharers': sharers, 'weights': weights, 'viewers': viewers});
      return CareCostSettings.fromJson(res.data!);
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }

  @override
  Future<ExpenseMonth> delete(String familyId, String expenseId) => _month(() => _api.dio.delete<Map<String, dynamic>>('${_u(familyId)}/$expenseId'));

  @override
  Future<ExpenseMonth> settle(String familyId, {required String toUserId, required double amount, String? personId}) => _month(() => _api.dio
      .post<Map<String, dynamic>>('${_u(familyId)}/settlements', data: {'toUserId': toUserId, 'amount': amount, if (personId != null) 'personId': personId}));

  @override
  Future<ExpenseMonth> deleteSettlement(String familyId, String settlementId) =>
      _month(() => _api.dio.delete<Map<String, dynamic>>('${_u(familyId)}/settlements/$settlementId'));
}

final expensesRepositoryProvider = Provider<ExpensesRepository>((ref) => ApiExpensesRepository(ref.watch(apiClientProvider)));

/// One month (null: this month) of expenses for (family, month, person filter); follows the other adults' changes live.
final expenseMonthProvider = FutureProvider.autoDispose.family<ExpenseMonth, (String, String?, String?)>((ref, key) async {
  final live = ref.watch(chatRealtimeProvider).expensesEvents.where((e) => e['familyId'] == key.$1).listen((_) => ref.invalidateSelf());
  ref.onDispose(live.cancel);
  return ref.watch(expensesRepositoryProvider).month(key.$1, key.$2, person: key.$3);
});

/// (family, month yyyy-MM, person).
final costSummaryProvider = FutureProvider.autoDispose
    .family<CostSummary, (String, String, String)>((ref, key) => ref.watch(expensesRepositoryProvider).summary(key.$1, month: key.$2, person: key.$3));

/// (family, relative).
final careCostSettingsProvider =
    FutureProvider.autoDispose.family<CareCostSettings, (String, String)>((ref, key) => ref.watch(expensesRepositoryProvider).settings(key.$1, key.$2));
