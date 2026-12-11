import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/auth_repository.dart';
import 'store_gateway_iap.dart';

class PlanLimits {
  const PlanLimits({
    required this.maxAdults,
    required this.scansPerWeek,
    required this.scansPerMonth,
    required this.activeShareLinks,
    required this.remindersPerItem,
    this.assistantPerWeek = 0,
    this.assistantPerMonth = 0,
    this.lockDaysPerWeek = 0,
    this.blockedApps = 0,
    this.blockedSites = 0,
    this.albumPhotos = 0,
    this.vaultDocuments = 0,
    this.weeklyReport = true,
    this.calendarSync = true,
    this.strictDeviceControl = true,
  });

  factory PlanLimits.fromJson(Map<String, dynamic> j) => PlanLimits(
        maxAdults: j['maxAdults'] as int,
        scansPerWeek: j['scansPerWeek'] as int,
        scansPerMonth: j['scansPerMonth'] as int,
        activeShareLinks: j['activeShareLinks'] as int,
        remindersPerItem: j['remindersPerItem'] as int,
        assistantPerWeek: j['assistantPerWeek'] as int? ?? 0,
        assistantPerMonth: j['assistantPerMonth'] as int? ?? 0,
        lockDaysPerWeek: j['lockDaysPerWeek'] as int? ?? 0,
        blockedApps: j['blockedApps'] as int? ?? 0,
        blockedSites: j['blockedSites'] as int? ?? 0,
        albumPhotos: j['albumPhotos'] as int? ?? 0,
        vaultDocuments: j['vaultDocuments'] as int? ?? 0,
        weeklyReport: j['weeklyReport'] as bool? ?? true,
        calendarSync: j['calendarSync'] as bool? ?? true,
        strictDeviceControl: j['strictDeviceControl'] as bool? ?? true,
      );

  /// A limit of 0 or less means unlimited.
  final int maxAdults;
  final int scansPerWeek;
  final int scansPerMonth;
  final int activeShareLinks;
  final int remindersPerItem;

  /// Messages to Hally (typed or spoken) per week for the whole family.
  final int assistantPerWeek;

  /// Fair use on Plus: messages to Hally per calendar month for the whole family (0 = none).
  final int assistantPerMonth;

  /// Days a week the "Süren doldu" lock closes a child's device.
  final int lockDaysPerWeek;
  final int blockedApps;
  final int blockedSites;
  final int albumPhotos;
  final int vaultDocuments;

  /// Plan features: false = needs Plus.
  final bool weeklyReport;
  final bool calendarSync;

  /// New apps stay closed until a parent decides; "only allowed sites" mode.
  final bool strictDeviceControl;
}

class Usage {
  const Usage({
    required this.adults,
    required this.scansThisWeek,
    required this.scansThisMonth,
    required this.activeShareLinks,
    this.assistantThisWeek = 0,
    this.assistantThisMonth = 0,
    this.albumPhotos = 0,
    this.vaultDocuments = 0,
  });

  factory Usage.fromJson(Map<String, dynamic> j) => Usage(
        adults: j['adults'] as int,
        scansThisWeek: j['scansThisWeek'] as int,
        scansThisMonth: j['scansThisMonth'] as int,
        activeShareLinks: j['activeShareLinks'] as int,
        assistantThisWeek: j['assistantThisWeek'] as int? ?? 0,
        assistantThisMonth: j['assistantThisMonth'] as int? ?? 0,
        albumPhotos: j['albumPhotos'] as int? ?? 0,
        vaultDocuments: j['vaultDocuments'] as int? ?? 0,
      );

  final int adults;
  final int scansThisWeek;
  final int scansThisMonth;
  final int activeShareLinks;
  final int assistantThisWeek;
  final int assistantThisMonth;
  final int albumPhotos;
  final int vaultDocuments;
}

class Entitlement {
  const Entitlement({
    required this.plan,
    required this.state,
    this.source,
    this.productId,
    this.expiresAt,
    required this.willRenew,
    required this.trialAvailable,
    required this.purchasedByMe,
    required this.limits,
    required this.usage,
    this.sellingEnabled = true,
    this.purchasedByName,
    this.purchasedByInFamily = false,
    this.canPurchase = true,
    this.giftUntil,
    this.storeAccountToken,
  });

  factory Entitlement.fromJson(Map<String, dynamic> j) => Entitlement(
        plan: j['plan'] as String,
        state: j['state'] as String,
        source: j['source'] as String?,
        productId: j['productId'] as String?,
        expiresAt: j['expiresAt'] == null ? null : DateTime.parse(j['expiresAt'] as String).toLocal(),
        willRenew: j['willRenew'] as bool? ?? false,
        trialAvailable: j['trialAvailable'] as bool? ?? false,
        purchasedByMe: j['purchasedByMe'] as bool? ?? false,
        limits: PlanLimits.fromJson(j['limits'] as Map<String, dynamic>),
        usage: Usage.fromJson(j['usage'] as Map<String, dynamic>),
        sellingEnabled: j['sellingEnabled'] as bool? ?? true,
        purchasedByName: j['purchasedByName'] as String?,
        purchasedByInFamily: j['purchasedByInFamily'] as bool? ?? false,
        canPurchase: j['canPurchase'] as bool? ?? j['plan'] != 'Plus',
        giftUntil: j['giftUntil'] == null ? null : DateTime.parse(j['giftUntil'] as String).toLocal(),
        storeAccountToken: j['storeAccountToken'] as String?,
      );

  /// False during the free launch: nothing is sold, so the app shows no plan card or paywall.
  final bool sellingEnabled;
  final String plan; // Free | Plus
  final String state; // Free | Trialing | Active | GracePeriod | Expired | TrialDenied | Gift
  final String? source; // Trial | AppStore | GooglePlay
  final String? productId;
  final DateTime? expiresAt;
  final bool willRenew;
  final bool trialAvailable;
  final bool purchasedByMe;
  final PlanLimits limits;
  final Usage usage;

  /// One plan per family: the parent who pays (or started the trial). Everyone in the family is covered.
  final String? purchasedByName;

  /// False once the payer left the family: the paid time stays, but nobody here can manage it.
  final bool purchasedByInFamily;

  /// Only parents buy, and only when no other parent's renewing plan already covers the family.
  final bool canPurchase;

  /// Gifted Plus ("Arkadaş aileni davet et") runs until then; null when none runs.
  final DateTime? giftUntil;

  /// Handed to the store with a purchase (Apple appAccountToken, Google obfuscated account id), so only this
  /// account can claim it on the server.
  final String? storeAccountToken;

  bool get isPlus => plan == 'Plus';

  bool get fromStore => source == 'AppStore' || source == 'GooglePlay';

  bool get yearly => productId?.contains('yearly') ?? false;

  /// The store gave a second free week to a family that already had one: no Plus until the first payment.
  bool get trialDenied => state == 'TrialDenied';

  /// The payer left; their subscription still covers the family until it ends or they take it along.
  bool get payerLeft => fromStore && !purchasedByInFamily && (isPlus || trialDenied);
}

class Product {
  const Product({required this.id, required this.period, this.fallbackPrices = const {}});

  factory Product.fromJson(Map<String, dynamic> j) => Product(
        id: j['id'] as String,
        period: j['period'] as String,
        fallbackPrices: (j['fallbackPrices'] as Map<String, dynamic>? ?? const {}).map((k, v) => MapEntry(k, v as String)),
      );

  final String id;
  final String period; // monthly | yearly
  final Map<String, String> fallbackPrices;

  bool get yearly => period == 'yearly';
}

/// "Lansman fiyatı": the store price of [productId] is lower until [endsAt] (one real date for everyone) and
/// [pricesAfter] afterwards; families who subscribed before keep their price.
class LaunchCampaign {
  const LaunchCampaign({required this.endsAt, required this.productId, this.pricesAfter = const {}});

  factory LaunchCampaign.fromJson(Map<String, dynamic> j) => LaunchCampaign(
        endsAt: DateTime.parse(j['endsAt'] as String),
        productId: j['productId'] as String,
        pricesAfter: (j['pricesAfter'] as Map<String, dynamic>? ?? const {}).map((k, v) => MapEntry(k, v as String)),
      );

  final DateTime endsAt;
  final String productId;
  final Map<String, String> pricesAfter;

  bool activeAt(DateTime now) => endsAt.isAfter(now);
}

class Catalog {
  const Catalog({required this.products, required this.trialDays, required this.free, required this.plus, required this.stores, this.campaign});

  factory Catalog.fromJson(Map<String, dynamic> j) => Catalog(
        products: [for (final p in j['products'] as List<dynamic>) Product.fromJson(p as Map<String, dynamic>)],
        trialDays: j['trialDays'] as int,
        free: PlanLimits.fromJson(j['free'] as Map<String, dynamic>),
        plus: PlanLimits.fromJson(j['plus'] as Map<String, dynamic>),
        stores: [for (final s in j['stores'] as List<dynamic>? ?? const []) s as String],
        campaign: j['campaign'] is Map<String, dynamic> ? LaunchCampaign.fromJson(j['campaign'] as Map<String, dynamic>) : null,
      );

  final List<Product> products;
  final int trialDays;
  final PlanLimits free;
  final PlanLimits plus;

  /// Stores the server can verify purchases for (AppStore, GooglePlay).
  final List<String> stores;

  /// The launch price campaign while it runs; null when there is none (or it already ended on the server).
  final LaunchCampaign? campaign;
}

abstract interface class BillingRepository {
  Future<Catalog> catalog();
  Future<Entitlement> entitlement(String familyId);
  Future<Entitlement> startTrial(String familyId);

  /// Sends a store purchase for server-side verification. Also used to restore purchases.
  Future<Entitlement> registerPurchase(String familyId, {required String store, required String productId, required String token});
}

class ApiBillingRepository implements BillingRepository {
  ApiBillingRepository(this._api);

  final ApiClient _api;

  Future<T> _guard<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }

  @override
  Future<Catalog> catalog() => _guard(() async =>
      Catalog.fromJson((await _api.dio.get<Map<String, dynamic>>('/api/v1/billing/catalog')).data!));

  @override
  Future<Entitlement> entitlement(String familyId) => _guard(() async =>
      Entitlement.fromJson((await _api.dio.get<Map<String, dynamic>>('/api/v1/families/$familyId/entitlements')).data!));

  @override
  Future<Entitlement> startTrial(String familyId) => _guard(() async =>
      Entitlement.fromJson((await _api.dio.post<Map<String, dynamic>>('/api/v1/families/$familyId/subscription/trial')).data!));

  @override
  Future<Entitlement> registerPurchase(String familyId, {required String store, required String productId, required String token}) =>
      _guard(() async => Entitlement.fromJson((await _api.dio.post<Map<String, dynamic>>(
            '/api/v1/families/$familyId/subscription/purchases',
            data: {'store': store, 'productId': productId, 'token': token},
          ))
              .data!));
}

final billingRepositoryProvider = Provider<BillingRepository>((ref) => ApiBillingRepository(ref.watch(apiClientProvider)));

final catalogProvider = FutureProvider<Catalog>((ref) => ref.watch(billingRepositoryProvider).catalog());

/// The signed-in user's primary family entitlement. Invalidate after a trial or purchase.
final entitlementProvider = FutureProvider<Entitlement?>((ref) async {
  final familyId = ref.watch(meProvider).valueOrNull?.primaryFamily?.id;
  if (familyId == null) return null;
  return ref.watch(billingRepositoryProvider).entitlement(familyId);
});

/// The family's current plan limits; null while unknown (then nothing is held back on the device: the server decides).
final planLimitsProvider = Provider<PlanLimits?>((ref) => ref.watch(entitlementProvider).valueOrNull?.limits);

/// A purchase the store completed on the device. [token] is what the server verifies
/// (StoreKit transaction id / Play purchase token).
class StorePurchaseResult {
  const StorePurchaseResult({required this.store, required this.productId, required this.token});

  final String store; // AppStore | GooglePlay
  final String productId;
  final String token;
}

class StoreUnavailableException implements Exception {}

/// The store accepted the order but the payment is not confirmed yet (for example a slow card or cash payment on
/// Google Play). The purchase arrives later on [StoreGateway.backgroundPurchases].
class StorePendingException implements Exception {}

class StorePurchaseException implements Exception {
  StorePurchaseException(this.message);

  final String? message;

  @override
  String toString() => 'StorePurchaseException: $message';
}

/// Device-side store boundary (StoreKit / Play Billing). Prices shown on the paywall come from here.
abstract interface class StoreGateway {
  bool get available;

  /// Localized price per product id, e.g. {'hally_plus_monthly': '₺99,99'}.
  Future<Map<String, String>> prices(List<String> productIds);

  /// Null when the user cancelled. Throws [StorePendingException] while the payment is still pending.
  /// [withTrial]: use the 7-day free-trial offer (Play). False picks the plain base plan, so a family that already
  /// had its free week is not offered another. StoreKit applies Apple's introductory offer by itself.
  /// [accountToken]: [Entitlement.storeAccountToken], tied to the purchase in the store.
  Future<StorePurchaseResult?> buy(String productId, {bool withTrial = false, String? accountToken});

  Future<List<StorePurchaseResult>> restore();

  /// Purchases the store finished outside [buy] and [restore] (a pending payment that cleared, a purchase completed
  /// while the app was closed). [storePurchaseSyncProvider] sends them to the server.
  Stream<StorePurchaseResult> get backgroundPurchases;
}

/// Used where there is no store (tests, desktop, web): buying says the store is not available.
class UnavailableStoreGateway implements StoreGateway {
  @override
  bool get available => false;

  @override
  Future<Map<String, String>> prices(List<String> productIds) async => const {};

  @override
  Future<StorePurchaseResult?> buy(String productId, {bool withTrial = false, String? accountToken}) => throw StoreUnavailableException();

  @override
  Future<List<StorePurchaseResult>> restore() async => const [];

  @override
  Stream<StorePurchaseResult> get backgroundPurchases => const Stream.empty();
}

final storeGatewayProvider = Provider<StoreGateway>((ref) {
  if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) return UnavailableStoreGateway();
  final gateway = InAppPurchaseStoreGateway();
  unawaited(gateway.init());
  ref.onDispose(gateway.dispose);
  return gateway;
});

/// Watched by the app root: sends purchases that finished in the background to the server, so a payment that
/// cleared later still unlocks Plus without opening the paywall again.
final storePurchaseSyncProvider = Provider<void>((ref) {
  final sub = ref.watch(storeGatewayProvider).backgroundPurchases.listen((p) async {
    try {
      final familyId = (await ref.read(meProvider.future))?.primaryFamily?.id;
      if (familyId == null) return;
      await ref.read(billingRepositoryProvider).registerPurchase(familyId, store: p.store, productId: p.productId, token: p.token);
      ref.invalidate(entitlementProvider);
    } catch (_) {
      // The store delivers unfinished purchases again on the next start, and "Restore purchases" also works.
    }
  });
  ref.onDispose(sub.cancel);
});
