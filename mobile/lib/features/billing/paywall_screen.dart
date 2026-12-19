import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/analytics/analytics.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/design/tokens.dart';
import '../../core/text/locale_case.dart';
import '../../core/config/app_config.dart';
import '../../core/design/brand.dart';
import '../../core/design/widgets.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../l10n/gen/app_localizations.dart';
import '../elder/elder.dart';
import '../family/family_repository.dart';
import 'billing_repository.dart';
import 'launch_campaign.dart';
import '../../core/api/api_error_text.dart';
import 'package:hally/core/design/icons.dart';

/// Opens the paywall when [error] is a plan limit (HTTP 402). Returns true when it did,
/// so callers can skip their generic error message.
bool openPaywallIfLimited(BuildContext context, Object error) {
  if (error is ApiException && error.monthlyLimitReached) {
    // Plus fair use: nothing to buy, so no paywall; say when the messages renew.
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(assistantMonthlyLimitText(context, error))));
    return true;
  }
  if (error is! ApiException || !error.needsPlus) return false;
  context.push('/paywall?trigger=${error.trigger ?? 'limit'}');
  return true;
}

/// Plus hidden cap: "Hally reopens on 1 January". Calm, never an error colour, and the cap itself is not named.
String assistantMonthlyLimitText(BuildContext context, ApiException error) {
  final l10n = AppLocalizations.of(context);
  final now = DateTime.now();
  final renews = error.resetsAt ?? DateTime(now.year, now.month + 1);
  final day = DateFormat.MMMMd(Localizations.localeOf(context).toLanguageTag()).format(renews);
  return l10n.assistantMonthlyLimit(day);
}

/// Family Plus offer. Shown at natural moments (4th weekly scan, 3rd adult, 2nd reminder on an item, 4th helper link)
/// and from the plan screen. Never blocks viewing existing data: closing it always works.
///
/// One plan per family: one parent pays and everyone in the family is covered. The first time a family subscribes
/// it gets the store's 7-day free-trial offer (card in the store, the chosen package starts on day 8); after that,
/// only the plain package is offered.
class PaywallScreen extends ConsumerStatefulWidget {
  const PaywallScreen({super.key, required this.trigger});

  final String trigger;

  @override
  ConsumerState<PaywallScreen> createState() => _PaywallScreenState();
}

class _PaywallScreenState extends ConsumerState<PaywallScreen> {
  String? _selected;
  bool _busy = false;
  Map<String, String> _prices = const {};

  /// Ticks once a second while a launch campaign is on screen, so its countdown moves.
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    ref.read(analyticsProvider).track(AnalyticsEvent.paywallViewed, {'trigger': widget.trigger});
    _loadPrices();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      final campaign = ref.read(catalogProvider).value?.campaign;
      if (mounted && campaign != null) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _loadPrices() async {
    try {
      final catalog = await ref.read(catalogProvider.future);
      final prices = await ref.read(storeGatewayProvider).prices([for (final p in catalog.products) p.id]);
      if (mounted) setState(() => _prices = prices);
    } catch (_) {
      // Prices are optional decoration; the store sheet shows the real price.
    }
  }

  String? _familyId() => ref.read(meProvider).value?.primaryFamily?.id;

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _buy(Product product, {bool withTrial = false}) => _run(() async {
        final familyId = _familyId();
        if (familyId == null) return;
        final l10n = AppLocalizations.of(context);
        final messenger = ScaffoldMessenger.of(context);
        ref.read(analyticsProvider).track(AnalyticsEvent.purchaseStarted, {'product': product.id});
        try {
          final purchase = await ref.read(storeGatewayProvider).buy(product.id,
              withTrial: withTrial, accountToken: ref.read(entitlementProvider).value?.storeAccountToken);
          if (purchase == null) return; // cancelled in the store sheet
          await ref.read(billingRepositoryProvider)
              .registerPurchase(familyId, store: purchase.store, productId: purchase.productId, token: purchase.token);
          ref.invalidate(entitlementProvider);
          messenger.showSnackBar(SnackBar(content: Text(withTrial ? l10n.paywallTrialStarted : l10n.paywallWelcomePlus)));
          if (mounted) context.pop(true);
        } on ApiException catch (e) {
          // Another parent's plan already covers the family (the server refuses a second payment).
          ref.invalidate(entitlementProvider);
          messenger.showSnackBar(SnackBar(content: Text(e.status == 409 ? l10n.paywallFamilyCovered : l10n.errorGeneric)));
        } on StoreUnavailableException {
          messenger.showSnackBar(SnackBar(content: Text(l10n.paywallStoreSoon)));
        } on StorePendingException {
          messenger.showSnackBar(SnackBar(content: Text(l10n.paywallPending)));
        } catch (e) {
          messenger.showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
        }
      });

  Future<void> _restore() => _run(() async {
        final familyId = _familyId();
        if (familyId == null) return;
        final l10n = AppLocalizations.of(context);
        final messenger = ScaffoldMessenger.of(context);
        try {
          final purchases = await ref.read(storeGatewayProvider).restore();
          Entitlement? last;
          for (final p in purchases) {
            last = await ref.read(billingRepositoryProvider).registerPurchase(familyId, store: p.store, productId: p.productId, token: p.token);
          }
          ref.invalidate(entitlementProvider);
          messenger.showSnackBar(SnackBar(content: Text(last?.isPlus == true ? l10n.paywallWelcomePlus : l10n.paywallNothingToRestore)));
          if (last?.isPlus == true && mounted) context.pop(true);
        } catch (e) {
          messenger.showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
        }
      });

  String _headline(AppLocalizations l10n, Catalog catalog) => switch (widget.trigger) {
        'scan_limit' => l10n.paywallScanLimit(catalog.free.scansPerWeek),
        'adult_limit' => l10n.paywallAdultLimit(catalog.free.maxAdults),
        'share_link_limit' => l10n.paywallShareLimit(catalog.free.activeShareLinks),
        'advanced_reminder' => l10n.paywallReminderLimit,
        'assistant_limit' => l10n.paywallAssistantLimit(catalog.free.assistantPerWeek),
        'app_block_limit' => l10n.paywallAppBlockLimit(catalog.free.blockedApps),
        'site_block_limit' => l10n.paywallSiteBlockLimit(catalog.free.blockedSites),
        'allow_list_only' => l10n.paywallAllowListOnly,
        'album_limit' => l10n.paywallAlbumLimit(catalog.free.albumPhotos),
        'vault_limit' => l10n.paywallVaultLimit(catalog.free.vaultDocuments),
        'weekly_report' => l10n.paywallWeeklyReport,
        'calendar_sync' => l10n.paywallCalendarSync,
        'name_ideas' => l10n.paywallNameIdeas,
        'health_photos' => l10n.paywallHealthPhotos,
        'lock_limit' => l10n.paywallLockLimit(catalog.free.lockDaysPerWeek),
        _ => '',
      };

  void _close() {
    ref.read(analyticsProvider).track(AnalyticsEvent.paywallDismissed, {'trigger': widget.trigger});
    context.pop(false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final catalog = ref.watch(catalogProvider);
    final entitlement = ref.watch(entitlementProvider).value;
    final store = ref.watch(storeGatewayProvider);

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(key: const Key('paywall.close'), tooltip: l10n.paywallNotNow, icon: const Icon(HallyIcons.x), onPressed: _close),
        actions: [
          if (entitlement?.canPurchase ?? true)
            TextButton(
              key: const Key('paywall.restore'),
              onPressed: _busy || !store.available ? null : _restore,
              child: Text(l10n.paywallRestoreShort),
            ),
        ],
      ),
      body: catalog.when(
        loading: () => const HallyLoading(),
        error: (e, _) => HallyErrorState(error: e, onRetry: () => ref.invalidate(catalogProvider)),
        data: (c) {
          final products = c.products;
          final yearly = products.where((p) => p.yearly).firstOrNull;
          final monthly = products.where((p) => !p.yearly).firstOrNull;
          final selected = _selected ?? (yearly ?? products.firstOrNull)?.id;
          final selectedProduct = products.where((p) => p.id == selected).firstOrNull;
          final trial = entitlement?.trialAvailable ?? false;
          final canBuy = entitlement?.canPurchase ?? true;
          final apple = !kIsWeb && Platform.isIOS;
          final theme = Theme.of(context);
          final small = theme.textTheme.bodySmall;
          String? price(Product? p) => p == null ? null : _prices[p.id] ?? _fallbackPrice(p);
          final offer = PlusOffer.from(monthly: price(monthly), yearly: price(yearly));
          // The launch price: one real end date for everyone; once it passes the campaign is gone.
          final now = ref.watch(campaignClockProvider)();
          final campaign = c.campaign != null && c.campaign!.activeAt(now) ? c.campaign : null;
          final campaignProduct = campaign == null ? null : products.where((p) => p.id == campaign.productId).firstOrNull;
          final campaignPrice = price(campaignProduct);
          final priceAfter = campaign == null ? null : localPrice(context, campaign.pricesAfter);
          final lastDay = campaign != null && isCampaignLastDay(campaign.endsAt.difference(now));
          final campaignSelected = campaignProduct != null && campaignProduct.id == selected;
          final selectedPrice = price(selectedProduct);
          final perPeriod = selectedPrice == null
              ? null
              : selectedProduct!.yearly
                  ? l10n.paywallPerYear(selectedPrice)
                  : l10n.paywallPerMonth(selectedPrice);
          final headline = _headline(l10n, c);
          return HallyPage(
            bottom: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: HallySpace.sm),
                if (!canBuy) ...[
                  // A caregiver, or another parent's plan already covers the family: nothing to buy here. While nothing is
                  // sold yet a parent cannot buy either: telling them "a parent can" would be wrong.
                  if (entitlement!.isPlus || ref.watch(isCaregiverProvider))
                    Text(
                      entitlement.isPlus ? l10n.paywallFamilyCovered : l10n.paywallParentsOnly,
                      key: const Key('paywall.notForMe'),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleSmall,
                    ),
                ] else if (trial)
                  FilledButton(
                    key: const Key('paywall.trial'),
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
                    onPressed: _busy || selectedProduct == null ? null : () => _buy(selectedProduct, withTrial: true),
                    child: Text(campaignSelected
                        ? (lastDay ? l10n.campaignStartTrialLastDay(c.trialDays) : l10n.campaignStartTrial(c.trialDays))
                        : l10n.paywallStartTrial(c.trialDays)),
                  )
                else
                  FilledButton(
                    key: const Key('paywall.buy'),
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
                    onPressed: _busy || selectedProduct == null ? null : () => _buy(selectedProduct),
                    child: Text(campaignSelected ? (lastDay ? l10n.campaignBuyLastDay : l10n.campaignBuy) : l10n.paywallSubscribe),
                  ),
                if (canBuy) ...[
                  const SizedBox(height: HallySpace.xs),
                  Text(
                    [
                      if (trial && perPeriod != null) l10n.paywallTrialThen(c.trialDays, perPeriod),
                      trial ? (apple ? l10n.paywallTrialNoteApple : l10n.paywallTrialNote) : '${l10n.paywallTrialUsed} ${l10n.paywallRenewNote}',
                    ].map((t) => RegExp(r'[.!?。！]$').hasMatch(t) ? t : '$t${const {'ja', 'zh'}.contains(Localizations.localeOf(context).languageCode) ? '。' : '.'}').join(' '),
                    key: const Key('paywall.fine'),
                    textAlign: TextAlign.center,
                    style: small,
                  ),
                ],
              ],
            ),
            children: [
              if (headline.isNotEmpty)
                HallyEntrance(child: _Reason(text: headline)),
              HallyEntrance(index: 1, child: _Hero(title: l10n.paywallHeroTitle, body: l10n.paywallHeroBody)),
              const SizedBox(height: HallySpace.sm),
              HallyEntrance(index: 2, child: const _Covered()),
              if (campaign != null && canBuy) ...[
                const SizedBox(height: HallySpace.md),
                CampaignCountdownCard(campaign: campaign, now: now, price: campaignPrice, priceAfter: priceAfter),
              ],
              const SizedBox(height: HallySpace.lg),
              HallyEntrance(
                index: 3,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (yearly != null)
                      Expanded(
                        child: _PlanCard(
                          key: Key('paywall.product.${yearly.id}'),
                          title: l10n.paywallYearly,
                          price: price(yearly),
                          period: l10n.paywallPerYearSuffix,
                          note: [
                            if (offer.perMonth != null) l10n.paywallPerMonthOnly(offer.perMonth!),
                            if (campaign != null && campaign.productId == yearly.id && priceAfter != null)
                              l10n.campaignPriceAfter(campaignAfterDay(context, campaign), priceAfter),
                          ].join('\n').ifEmptyNull,
                          badge: campaign != null && campaign.productId == yearly.id
                              ? l10n.campaignTitle
                              : offer.savePercent == null
                                  ? null
                                  : l10n.paywallSaveBadge(offer.savePercent!),
                          campaignBadge: campaign != null && campaign.productId == yearly.id,
                          selected: yearly.id == selected,
                          onTap: () => setState(() => _selected = yearly.id),
                        ),
                      ),
                    if (yearly != null && monthly != null) const SizedBox(width: HallySpace.sm),
                    if (monthly != null)
                      Expanded(
                        child: _PlanCard(
                          key: Key('paywall.product.${monthly.id}'),
                          title: l10n.paywallMonthly,
                          price: price(monthly),
                          period: l10n.paywallPerMonthSuffix,
                          note: trial ? l10n.paywallTrialFree(c.trialDays) : l10n.paywallMonthlyNote,
                          selected: monthly.id == selected,
                          onTap: () => setState(() => _selected = monthly.id),
                        ),
                      ),
                  ],
                ),
              ),
              if (offer.saveAmount != null)
                Padding(
                  padding: const EdgeInsets.only(top: HallySpace.sm, left: HallySpace.xs),
                  child: Row(
                    children: [
                      Icon(HallyIcons.check, size: 16, color: HallyColors.readableOn(HallyColors.sage, theme.brightness)),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(l10n.paywallSaveLine(offer.saveAmount!),
                            key: const Key('paywall.save'),
                            style: small?.copyWith(fontWeight: FontWeight.w700, color: HallyColors.readableOn(HallyColors.sage, theme.brightness))),
                      ),
                    ],
                  ),
                ),
              if (campaign != null && canBuy) ...[
                const SizedBox(height: HallySpace.sm),
                CampaignLockNote(price: campaignPrice),
              ],
              if (trial && canBuy) ...[
                const SizedBox(height: HallySpace.md),
                HallyEntrance(index: 4, child: _TrialTimeline(key: const Key('paywall.timeline'), days: c.trialDays, price: perPeriod)),
              ],
              const SizedBox(height: HallySpace.lg),
              _SectionTitle(l10n.paywallCompareTitle),
              _Comparison(free: c.free, plus: c.plus),
              const SizedBox(height: HallySpace.lg),
              _SectionTitle(l10n.paywallElderSection),
              _ElderCard(maxAdults: c.plus.maxAdults),
              const SizedBox(height: HallySpace.sm),
              const _AlwaysFree(),
              const SizedBox(height: HallySpace.md),
              Text(apple ? l10n.paywallLegalApple : l10n.paywallLegalGoogle, key: const Key('paywall.legal'), style: small),
              const SizedBox(height: HallySpace.sm),
              _LegalLinks(apple: apple),
              const SizedBox(height: HallySpace.md),
            ],
          );
        },
      ),
    );
  }

  String? _fallbackPrice(Product p) {
    if (p.fallbackPrices.isEmpty) return null;
    final currency = NumberFormat.simpleCurrency(locale: Localizations.localeOf(context).toString()).currencyName;
    return p.fallbackPrices[currency] ?? p.fallbackPrices.values.first;
  }
}

/// The yearly offer against twelve monthly payments, worked out from the store's own price strings
/// ("₺99,99", "$7.99", "1.234,56 €") so it follows the store's currency and format.
class PlusOffer {
  const PlusOffer({this.savePercent, this.saveAmount, this.perMonth});

  factory PlusOffer.from({String? monthly, String? yearly}) {
    final m = parsePrice(monthly);
    final y = parsePrice(yearly);
    if (y == null) return const PlusOffer();
    final perMonth = formatLike(yearly!, y / 12);
    if (m == null || m * 12 <= y) return PlusOffer(perMonth: perMonth);
    final save = m * 12 - y;
    return PlusOffer(savePercent: (save / (m * 12) * 100).floor(), saveAmount: formatLike(yearly, save), perMonth: perMonth);
  }

  /// Whole percent saved by paying yearly (rounded down, so it never overstates).
  final int? savePercent;
  final String? saveAmount;
  final String? perMonth;

  static final _number = RegExp(r'\d[\d.,\s  ]*\d|\d');

  /// The number in a store price string; null when there is none.
  static double? parsePrice(String? text) {
    if (text == null) return null;
    final match = _number.firstMatch(text);
    if (match == null) return null;
    var n = match.group(0)!.replaceAll(RegExp(r'[\s  ]'), '');
    final lastSep = n.lastIndexOf(RegExp('[.,]'));
    if (lastSep >= 0 && n.length - lastSep - 1 <= 2) {
      n = '${n.substring(0, lastSep).replaceAll(RegExp('[.,]'), '')}.${n.substring(lastSep + 1)}';
    } else {
      n = n.replaceAll(RegExp('[.,]'), '');
    }
    return double.tryParse(n);
  }

  /// [value] written the way [template] writes its number: same symbol, decimal mark and decimals.
  static String formatLike(String template, double value) {
    final match = _number.firstMatch(template);
    if (match == null) return value.toStringAsFixed(2);
    final number = match.group(0)!;
    final lastSep = number.lastIndexOf(RegExp('[.,]'));
    final decimals = lastSep >= 0 && number.length - lastSep - 1 <= 2 ? number.length - lastSep - 1 : 0;
    final decimalMark = decimals > 0 ? number[lastSep] : '.';
    final groupMark = decimalMark == ',' ? '.' : ',';
    final fixed = value.toStringAsFixed(decimals);
    final parts = fixed.split('.');
    final whole = parts[0].replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => groupMark);
    final written = decimals > 0 ? '$whole$decimalMark${parts[1]}' : whole;
    return template.replaceRange(match.start, match.end, written);
  }
}

/// Why the paywall opened ("Bu haftaki 15 ücretsiz mesajı kullandın"), above the offer.
class _Reason extends StatelessWidget {
  const _Reason({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final b = Theme.of(context).brightness;
    final fg = HallyColors.readableOn(HallyColors.butter, b);
    return Container(
      margin: const EdgeInsets.only(bottom: HallySpace.md),
      padding: const EdgeInsets.symmetric(horizontal: HallySpace.md, vertical: HallySpace.sm + 4),
      decoration: BoxDecoration(color: HallyColors.softOf(HallyColors.butter, b), borderRadius: BorderRadius.circular(HallyRadius.md)),
      child: Row(
        children: [
          Icon(HallyIcons.info, color: fg, size: 20),
          const SizedBox(width: HallySpace.sm),
          Expanded(child: Text(text, key: const Key('paywall.headline'), style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 14.5))),
        ],
      ),
    );
  }
}

class _Hero extends StatelessWidget {
  const _Hero({required this.title, required this.body});

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final b = theme.brightness;
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(8, 5, 14, 5),
          decoration: BoxDecoration(color: HallyColors.softOf(HallyColors.cherry, b), borderRadius: BorderRadius.circular(HallyRadius.pill)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const HallyMark(size: 26),
              const SizedBox(width: 6),
              Text('Hally Plus',
                  style: TextStyle(
                      fontFamily: HallyFonts.display, fontWeight: FontWeight.w700, fontSize: 17, color: HallyColors.readableOn(HallyColors.cherryStrong, b))),
            ],
          ),
        ),
        const SizedBox(height: HallySpace.md),
        Text(title,
            key: const Key('paywall.title'),
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineMedium?.copyWith(fontFamily: HallyFonts.display, fontWeight: FontWeight.w700, height: 1.15)),
        const SizedBox(height: HallySpace.sm),
        Text(body, textAlign: TextAlign.center, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant, height: 1.45)),
      ],
    );
  }
}

/// Who the plan covers, by name: adults, caregivers, children and relatives, each with a tick.
class _Covered extends ConsumerWidget {
  const _Covered();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    if (familyId == null) return const SizedBox.shrink();
    final family = ref.watch(familyProvider(familyId)).value;
    if (family == null) return const SizedBox(height: 74);
    final b = Theme.of(context).brightness;
    String first(String name) => name.trim().split(' ').first;
    final people = <(String, String, Color)>[
      for (final m in family.members)
        (
          first(m.displayName),
          m.isRelative
              ? '${first(m.displayName)} (${l10n.roleRelative})'
              : m.isCaregiver
                  ? '${first(m.displayName)} (${l10n.planCaregiverTag})'
                  : first(m.displayName),
          m.isCaregiver ? HallyColors.sage : HallyColors.cherry
        ),
      for (final p in family.people) (p.firstName, personName(l10n, p), p.isElder ? HallyColors.lavender : HallyColors.peach),
    ];
    // Everyone: the plan is for the whole family, so nobody is left out of the list.
    final shown = people;
    return Wrap(
      key: const Key('paywall.covered'),
      alignment: WrapAlignment.center,
      spacing: HallySpace.sm,
      runSpacing: HallySpace.sm,
      children: [
        for (final (name, label, color) in shown)
          SizedBox(
            width: 58,
            child: Column(
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    CircleAvatar(
                      radius: 23,
                      backgroundColor: HallyColors.softOf(color, b),
                      child: Text(name.isEmpty ? '?' : name.characters.first.toUpperCase(),
                          style: TextStyle(fontWeight: FontWeight.w700, color: HallyColors.readableOn(color, b))),
                    ),
                    Positioned(
                      right: -3,
                      bottom: -3,
                      child: CircleAvatar(
                        radius: 9,
                        backgroundColor: HallyColors.readableOn(HallyColors.sage, b),
                        child: Icon(HallyIcons.check, size: 12, color: Theme.of(context).scaffoldBackgroundColor),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 5),
                // A one-word name ("Anneannem") shrinks to fit instead of breaking in the middle of the word.
                if (label.contains(' '))
                  Text(label, maxLines: 2, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.labelSmall)
                else
                  FittedBox(fit: BoxFit.scaleDown, child: Text(label, maxLines: 1, style: Theme.of(context).textTheme.labelSmall)),
              ],
            ),
          ),
      ],
    );
  }
}

class _PlanCard extends StatelessWidget {
  const _PlanCard(
      {super.key, required this.title, required this.price, required this.period, this.note, this.badge, this.campaignBadge = false, required this.selected, required this.onTap});

  final String title;
  final String? price;
  final String period;
  final String? note;
  final String? badge;

  /// The "Lansman fiyatı" badge uses the brand colour instead of the sage saving badge.
  final bool campaignBadge;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final brand = HallyColors.accent(HallyColors.cherry, b);
    return Padding(
      padding: EdgeInsets.only(top: badge == null ? 0 : 0),
      child: HallyPressable(
        onTap: onTap,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            AnimatedContainer(
              duration: HallyMotion.fast,
              constraints: const BoxConstraints(minHeight: 112),
              padding: const EdgeInsets.fromLTRB(13, 16, 13, 13),
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                borderRadius: BorderRadius.circular(HallyRadius.md),
                border: Border.all(color: selected ? brand : theme.dividerColor, width: selected ? 2.5 : 1.5),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(selected ? HallyIcons.radioButton : HallyIcons.circle, color: brand, size: 20),
                      const SizedBox(width: 6),
                      Text(title, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                    ],
                  ),
                  const SizedBox(height: HallySpace.sm),
                  // The billed amount is the biggest text on the card (App Store rule 3.1.2).
                  Text.rich(
                    TextSpan(children: [
                      TextSpan(
                          text: price ?? l10n.paywallPriceInStore,
                          style: price == null
                              ? theme.textTheme.bodySmall
                              : TextStyle(fontFamily: HallyFonts.display, fontWeight: FontWeight.w700, fontSize: 22, color: theme.colorScheme.onSurface)),
                      if (price != null) TextSpan(text: ' $period', style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600)),
                    ]),
                  ),
                  if (note != null) Text(note!, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                ],
              ),
            ),
            if (badge != null)
              Positioned(
                top: -11,
                left: 12,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                  decoration: BoxDecoration(
                      color: campaignBadge ? HallyColors.accent(HallyColors.cherryStrong, b) : HallyColors.readableOn(HallyColors.sage, b),
                      borderRadius: BorderRadius.circular(10)),
                  child: Text(badge!,
                      key: const Key('paywall.badge'),
                      style: TextStyle(color: theme.scaffoldBackgroundColor, fontSize: 11.5, fontWeight: FontWeight.w700)),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Today: everything on · two days before the end: a reminder · the day after: the package starts.
class _TrialTimeline extends StatelessWidget {
  const _TrialTimeline({super.key, required this.days, required this.price});

  final int days;
  final String? price;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    Widget step(Widget dot, String title, String body, {bool last = false}) => IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Column(
                children: [
                  dot,
                  if (!last) Expanded(child: Container(width: 2, margin: const EdgeInsets.symmetric(vertical: 2), color: theme.dividerColor)),
                ],
              ),
              const SizedBox(width: HallySpace.sm + 2),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(bottom: last ? 0 : HallySpace.sm + 2),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                      Text(body, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
    Widget dot(Color c, Widget child) => CircleAvatar(radius: 11, backgroundColor: HallyColors.softOf(c, b), child: child);
    final reminderDay = (days - 2).clamp(1, days);
    return Card(
      key: const Key('paywall.steps'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(HallySpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.paywallTrialHow, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: HallySpace.sm + 2),
            step(dot(HallyColors.cherry, Text('1', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: HallyColors.readableOn(HallyColors.cherry, b)))),
                l10n.paywallTrialStep1Title, l10n.paywallTrialStep1Body),
            step(dot(HallyColors.butter, Icon(HallyIcons.bell, size: 13, color: HallyColors.readableOn(HallyColors.butter, b))),
                l10n.paywallTrialStep2Title(reminderDay), l10n.paywallTrialStep2Body),
            step(dot(HallyColors.sage, Icon(HallyIcons.check, size: 13, color: HallyColors.readableOn(HallyColors.sage, b))), l10n.paywallTrialStep3Title(days + 1),
                l10n.paywallTrialStep3Body(price ?? l10n.paywallPriceInStore),
                last: true),
          ],
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: HallySpace.sm + 2),
      child: Row(
        children: [
          Container(width: 5, height: 20, decoration: BoxDecoration(color: HallyColors.accent(HallyColors.cherry, theme.brightness), borderRadius: BorderRadius.circular(3))),
          const SizedBox(width: HallySpace.sm),
          Expanded(child: Text(text, style: theme.textTheme.titleMedium?.copyWith(fontFamily: HallyFonts.display, fontWeight: FontWeight.w700))),
        ],
      ),
    );
  }
}

/// Free against Plus, from the server's plan limits, in three groups.
class _Comparison extends StatelessWidget {
  const _Comparison({required this.free, required this.plus});

  final PlanLimits free;
  final PlanLimits plus;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    String n(int v) => v <= 0 ? l10n.planUnlimited : '$v';
    String yes(bool on) => on ? '✓' : '—';
    String scans(PlanLimits l) => l.scansPerWeek > 0 ? l10n.planPerWeek(l.scansPerWeek) : l.scansPerMonth > 0 ? l10n.planPerMonth(l.scansPerMonth) : l10n.planUnlimited;
    String assistant(PlanLimits l) => l.assistantPerWeek > 0 ? l10n.planPerWeek(l.assistantPerWeek) : l10n.planUnlimited;
    String lock(PlanLimits l) => l.lockDaysPerWeek <= 0 ? l10n.planEveryDay : l10n.planDaysPerWeek(l.lockDaysPerWeek);
    String block(PlanLimits l) => l.blockedApps <= 0 && l.blockedSites <= 0 ? l10n.planUnlimited : l10n.planBlockPair(l.blockedApps, l.blockedSites);
    String links(PlanLimits l) => l.activeShareLinks <= 0 ? l10n.planUnlimited : l10n.planAtOnce(l.activeShareLinks);
    String docs(PlanLimits l) => l.vaultDocuments <= 0 ? l10n.planUnlimited : l10n.planDocs(l.vaultDocuments);
    final groups = <(String, List<(IconData, Color, String, String, String, String)>)>[
      (l10n.paywallGroupSmart, [
        (HallyIcons.scan, HallyColors.sage, l10n.planRowScansTitle, l10n.planRowScansHint, scans(free), scans(plus)),
        (HallyIcons.microphone, HallyColors.sage, l10n.planRowAssistantTitle, l10n.planRowAssistantHint, assistant(free), assistant(plus)),
        (HallyIcons.bellRinging, HallyColors.butter, l10n.planRowRemindersTitle, l10n.planRowRemindersHint, n(free.remindersPerItem), n(plus.remindersPerItem)),
        (HallyIcons.chartLineUp, HallyColors.lavender, l10n.planRowReportTitle, l10n.planRowReportHint, yes(free.weeklyReport), yes(plus.weeklyReport)),
        (HallyIcons.calendarDots, HallyColors.lavender, l10n.planRowCalendarTitle, l10n.planRowCalendarHint, yes(free.calendarSync), yes(plus.calendarSync)),
        (HallyIcons.sparkle, HallyColors.rose, l10n.planRowNameIdeasTitle, l10n.planRowNameIdeasHint, yes(free.nameIdeas), yes(plus.nameIdeas)),
        (HallyIcons.scan, HallyColors.rose, l10n.planRowHealthPhotosTitle, l10n.planRowHealthPhotosHint, yes(free.healthPhotos), yes(plus.healthPhotos)),
      ]),
      (l10n.paywallGroupTablet, [
        (HallyIcons.hourglassLow, HallyColors.mist, l10n.planRowLockTitle, l10n.planRowLockHint, lock(free), lock(plus)),
        (HallyIcons.prohibit, HallyColors.mist, l10n.planRowBlockTitle, l10n.planRowBlockHint, block(free), block(plus)),
        (HallyIcons.shieldCheck, HallyColors.mist, l10n.planRowNewAppsTitle, l10n.planRowNewAppsHint, yes(free.strictDeviceControl), yes(plus.strictDeviceControl)),
      ]),
      (l10n.paywallGroupFamily, [
        (HallyIcons.users, HallyColors.cherry, l10n.planRowAdultsTitle, l10n.planRowAdultsHint, n(free.maxAdults), n(plus.maxAdults)),
        (HallyIcons.link, HallyColors.cherry, l10n.planRowLinksTitle, l10n.planRowLinksHint, links(free), links(plus)),
        (HallyIcons.images, HallyColors.peach, l10n.planRowAlbumTitle, l10n.planRowAlbumHint, n(free.albumPhotos), n(plus.albumPhotos)),
        (HallyIcons.lock, HallyColors.peach, l10n.planRowVaultTitle, l10n.planRowVaultHint, docs(free), docs(plus)),
      ]),
    ];
    final label = theme.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w700, color: theme.colorScheme.onSurfaceVariant, letterSpacing: .3);
    final plusColor = HallyColors.readableOn(HallyColors.cherry, b);
    return Card(
      key: const Key('paywall.compare'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, HallySpace.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              const Expanded(child: SizedBox()),
              SizedBox(width: 74, child: Text(l10n.planColFree, textAlign: TextAlign.center, style: label)),
              SizedBox(width: 82, child: Text(l10n.planColPlus, textAlign: TextAlign.center, style: label?.copyWith(color: plusColor))),
            ]),
            for (final (gi, (title, rows)) in groups.indexed) ...[
              if (gi > 0) Divider(height: HallySpace.lg, color: theme.dividerColor.withValues(alpha: .6)),
              Padding(
                padding: const EdgeInsets.only(top: HallySpace.xs, bottom: 2),
                child: Text(upperCaseFor(title, Localizations.localeOf(context)), style: label),
              ),
              for (final (icon, color, t, hint, f, p) in rows)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  child: Row(
                    children: [
                      // With large text the words need the room more than the icon does.
                      if (textGrowth(context, 14) < 4) ...[
                        Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(color: HallyColors.softOf(color, b), borderRadius: BorderRadius.circular(10)),
                          child: Icon(icon, size: 16, color: HallyColors.readableOn(color, b)),
                        ),
                        const SizedBox(width: HallySpace.sm + 1),
                      ],
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(t, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                            Text(hint, style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                          ],
                        ),
                      ),
                      SizedBox(
                          width: 74,
                          child: f == '✓'
                              ? Icon(HallyIcons.check, size: 18, color: theme.colorScheme.onSurfaceVariant)
                              : Text(f, textAlign: TextAlign.center, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant))),
                      Container(
                        width: 82,
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        decoration: BoxDecoration(color: HallyColors.softOf(HallyColors.cherry, b), borderRadius: BorderRadius.circular(10)),
                        child: p == '✓'
                            ? Icon(HallyIcons.check, size: 18, color: plusColor)
                            : Text(p, textAlign: TextAlign.center, style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w700, color: plusColor)),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

/// What Plus brings to looking after a relative ("Yakınım").
class _ElderCard extends StatelessWidget {
  const _ElderCard({required this.maxAdults});

  final int maxAdults;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final fg = HallyColors.readableOn(HallyColors.lavender, b);
    return Container(
      key: const Key('paywall.elder'),
      padding: const EdgeInsets.all(HallySpace.md),
      decoration: BoxDecoration(color: HallyColors.softOf(HallyColors.lavender, b), borderRadius: BorderRadius.circular(HallyRadius.lg)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.paywallElderTitle, style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 15.5)),
          const SizedBox(height: HallySpace.xs),
          for (final line in [l10n.paywallElder1(maxAdults), l10n.paywallElder2, l10n.paywallElder3, l10n.paywallElder4])
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(HallyIcons.check, size: 16, color: fg),
                  const SizedBox(width: 6),
                  Expanded(child: Text(line, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurface, height: 1.4))),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Safety and everyday care that never need Plus.
class _AlwaysFree extends StatelessWidget {
  const _AlwaysFree();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final fg = HallyColors.readableOn(HallyColors.sage, b);
    return Container(
      key: const Key('paywall.free'),
      padding: const EdgeInsets.all(HallySpace.md),
      decoration: BoxDecoration(color: HallyColors.softOf(HallyColors.sage, b), borderRadius: BorderRadius.circular(HallyRadius.lg)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(HallyIcons.heart, size: 18, color: fg),
            const SizedBox(width: 6),
            Expanded(child: Text(l10n.paywallFreeTitle, style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 15))),
          ]),
          const SizedBox(height: 4),
          Text(l10n.paywallFreeBody, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurface)),
          const SizedBox(height: HallySpace.sm),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final t in [
                l10n.paywallFreeSos,
                l10n.paywallFreeCheckin,
                l10n.paywallFreeMeds,
                l10n.paywallFreeLocation,
                l10n.paywallFreeCalls,
                l10n.paywallFreeChildMode,
                l10n.paywallFreeKids,
                l10n.paywallFreeCalendar,
              ])
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(color: theme.colorScheme.surface, borderRadius: BorderRadius.circular(12)),
                  child: Text(t, style: theme.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w700)),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Terms of use, privacy policy and the store's subscription page (required next to an auto-renewing offer).
class _LegalLinks extends StatelessWidget {
  const _LegalLinks({required this.apple});

  final bool apple;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final lang = Localizations.localeOf(context).languageCode;
    Widget link(Key key, String text, Uri url) => TextButton(
          key: key,
          style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 6), minimumSize: const Size(0, 36), visualDensity: VisualDensity.compact),
          onPressed: () => launchUrl(url, mode: LaunchMode.externalApplication),
          child: Text(text, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
        );
    return Wrap(
      alignment: WrapAlignment.center,
      children: [
        link(const Key('paywall.terms'), l10n.paywallTerms, AppConfig.termsUrl(lang)),
        link(const Key('paywall.privacy'), l10n.paywallPrivacy, AppConfig.privacyUrl(lang)),
        link(const Key('paywall.manage'), l10n.paywallManage, manageSubscriptionsUrl(apple: apple)),
      ],
    );
  }
}

/// The store's own subscription list, where a subscription is changed or cancelled.
Uri manageSubscriptionsUrl({required bool apple}) =>
    Uri.parse(apple ? 'https://apps.apple.com/account/subscriptions' : 'https://play.google.com/store/account/subscriptions?package=app.hally');

/// A Plus feature in place of a screen: what it does and a way to the offer. [trigger] goes to the paywall.
class PlusLockedState extends StatelessWidget {
  const PlusLockedState({super.key, required this.trigger, required this.icon, required this.title, required this.body});

  final String trigger;
  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return HallyEmptyState(
      key: Key('plusLocked.$trigger'),
      icon: icon,
      title: title,
      body: body,
      color: HallyColors.cherry,
      action: FilledButton.icon(
        key: const Key('plusLocked.open'),
        onPressed: () => context.push('/paywall?trigger=$trigger'),
        icon: const HallyMark(size: 20, colors: HallyMarkColors.onDark),
        label: Text(l10n.plusLockedCta),
      ),
    );
  }
}

/// Current plan, usage this week and a way to upgrade. Reached from the Family tab.
class PlanScreen extends ConsumerWidget {
  const PlanScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final entitlement = ref.watch(entitlementProvider);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.planTitle)),
      body: entitlement.when(
        loading: () => const HallyLoading(),
        error: (e, _) => HallyErrorState(error: e, onRetry: () => ref.invalidate(entitlementProvider)),
        data: (e) {
          if (e == null) return const HallyLoading();
          final dateFormat = DateFormat.yMMMd(Localizations.localeOf(context).toString());
          final ends = e.expiresAt == null ? '' : dateFormat.format(e.expiresAt!);
          final status = switch (e.state) {
            'Trialing' when e.fromStore && e.willRenew => l10n.planStatusTrialRenews(ends),
            'Trialing' => l10n.planStatusTrial(ends),
            'Active' when e.willRenew => l10n.planStatusRenews(ends),
            'Active' => l10n.planStatusEnds(ends),
            'GracePeriod' => l10n.planStatusGrace,
            'TrialDenied' => l10n.planTrialDeniedStatus(ends),
            'Gift' => l10n.planStatusGift(e.giftUntil == null ? '' : dateFormat.format(e.giftUntil!)),
            _ => l10n.planStatusFree,
          };
          final l = e.limits;
          final u = e.usage;
          String of(int used, int limit) => limit <= 0 ? '$used' : '$used / $limit';
          final name = e.purchasedByName;
          final covered = e.isPlus && !e.payerLeft;
          final holder = covered ? _holder(l10n, e) : null;
          final theme = Theme.of(context);
          return RefreshIndicator(
            onRefresh: () => ref.refresh(entitlementProvider.future),
            child: ListView(
              padding: const EdgeInsets.all(HallySpace.md),
              children: [
                if (e.payerLeft && e.isPlus)
                  _Notice(
                    key: const Key('plan.payerLeft'),
                    icon: HallyIcons.warning,
                    color: HallyColors.apricot,
                    title: l10n.planPayerLeftTitle,
                    body: l10n.planPayerLeftBody(name ?? '', ends),
                  ),
                if (e.trialDenied)
                  _Notice(
                    key: const Key('plan.trialDenied'),
                    icon: HallyIcons.magnifyingGlass,
                    color: HallyColors.butter,
                    title: l10n.planTrialDeniedTitle,
                    body: l10n.planTrialDeniedBody(ends),
                  ),
                Card(
                  color: covered ? HallyColors.softOf(HallyColors.cherry, theme.brightness) : null,
                  child: Padding(
                    padding: const EdgeInsets.all(HallySpace.md),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            HallyIconBadge(
                              icon: e.isPlus ? HallyIcons.crown : HallyIcons.heart,
                              color: e.isPlus ? HallyColors.cherry : HallyColors.mint,
                            ),
                            const SizedBox(width: HallySpace.md),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(covered ? l10n.planFamilyPlus : e.isPlus ? l10n.planPlus : l10n.planFree,
                                      key: const Key('plan.title'), style: theme.textTheme.titleMedium),
                                  if (holder != null)
                                    Text(holder, key: const Key('plan.holder'),
                                        style: theme.textTheme.bodyMedium?.copyWith(color: HallyColors.cherryStrong, fontWeight: FontWeight.w600)),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: HallySpace.sm),
                        Text(status, key: const Key('plan.status'), style: theme.textTheme.bodyMedium),
                        if (covered) ...[
                          const SizedBox(height: HallySpace.sm),
                          _CoveredMembers(),
                        ],
                      ],
                    ),
                  ),
                ),
                if (covered)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: HallySpace.xs),
                    child: Text(
                      !e.purchasedByMe && e.fromStore && name != null ? l10n.planCoveredNote(name) : l10n.planCoveredEveryone,
                      key: const Key('plan.coveredNote'),
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                if (e.trialDenied)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: HallySpace.xs),
                    child: Text(l10n.planTrialDeniedHint, style: theme.textTheme.bodySmall),
                  ),
                HallySectionHeader(title: l10n.planUsage),
                Card(
                  child: Column(
                    children: [
                      ListTile(
                        title: Text(l10n.planRowScansTitle),
                        trailing: Text(l.scansPerWeek > 0 ? of(u.scansThisWeek, l.scansPerWeek) : of(u.scansThisMonth, l.scansPerMonth),
                            key: const Key('plan.scans')),
                        subtitle: Text(l.scansPerWeek > 0 ? l10n.planThisWeek : l10n.planThisMonth),
                      ),
                      if (l.assistantPerWeek > 0)
                        ListTile(
                          title: Text(l10n.planRowAssistantTitle),
                          subtitle: Text(l10n.planThisWeek),
                          trailing: Text(of(u.assistantThisWeek, l.assistantPerWeek), key: const Key('plan.assistant')),
                        ),
                      ListTile(title: Text(l10n.planRowAdults), trailing: Text(of(u.adults, l.maxAdults))),
                      ListTile(title: Text(l10n.planRowLinks), trailing: Text(of(u.activeShareLinks, l.activeShareLinks))),
                      ListTile(title: Text(l10n.planRowAlbumTitle), trailing: Text(of(u.albumPhotos, l.albumPhotos), key: const Key('plan.album'))),
                      ListTile(title: Text(l10n.planRowVaultTitle), trailing: Text(of(u.vaultDocuments, l.vaultDocuments), key: const Key('plan.vault'))),
                    ],
                  ),
                ),
                const SizedBox(height: HallySpace.md),
                if (e.payerLeft && e.canPurchase) ...[
                  Text(l10n.planPayerLeftHint, style: theme.textTheme.bodySmall, textAlign: TextAlign.center),
                  const SizedBox(height: HallySpace.sm),
                  FilledButton(
                    key: const Key('plan.takeOver'),
                    onPressed: () => context.push('/paywall?trigger=plan_screen'),
                    child: Text(l10n.planTakeOver),
                  ),
                ] else if (!e.isPlus && !e.trialDenied && e.canPurchase)
                  FilledButton(
                    key: const Key('plan.upgrade'),
                    onPressed: () => context.push('/paywall?trigger=plan_screen'),
                    child: Text(e.trialAvailable ? l10n.paywallStartTrial(ref.watch(catalogProvider).value?.trialDays ?? 7) : l10n.paywallSubscribe),
                  )
                // While nothing is sold yet a parent cannot buy either: telling them "a parent can" would be wrong.
                else if (!e.isPlus && !e.canPurchase && ref.watch(isCaregiverProvider))
                  Text(l10n.paywallParentsOnly, style: theme.textTheme.bodySmall, textAlign: TextAlign.center)
                else if (e.fromStore && e.purchasedByMe) ...[
                  OutlinedButton(
                    key: const Key('plan.manage'),
                    onPressed: () => launchUrl(manageSubscriptionsUrl(apple: e.source == 'AppStore'), mode: LaunchMode.externalApplication),
                    child: Text(e.source == 'AppStore' ? l10n.planManageAppleButton : l10n.planManageGoogleButton),
                  ),
                  const SizedBox(height: HallySpace.xs),
                  Text(l10n.planManageNote, style: theme.textTheme.bodySmall, textAlign: TextAlign.center),
                ] else if (e.isPlus) ...[
                  const SizedBox(height: HallySpace.xs),
                  TextButton(
                    key: const Key('plan.seePlus'),
                    onPressed: () => context.push('/paywall?trigger=plan_screen'),
                    child: Text(l10n.paywallCompareTitle),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

/// "Ayşe ödüyor · yıllık", "Sen ödüyorsun · aylık", or who started the trial.
String? _holder(AppLocalizations l10n, Entitlement e) {
  final name = e.purchasedByName;
  if (e.state == 'Trialing' && !e.fromStore) return name == null ? null : l10n.planTrialBy(name);
  final who = e.purchasedByMe ? l10n.planPaidByMe : name == null ? null : l10n.planPaidBy(name);
  if (who == null) return null;
  return e.fromStore ? '$who · ${e.yearly ? l10n.planYearlySuffix : l10n.planMonthlySuffix}' : who;
}

/// Everyone the family plan covers: parents and caregivers by name.
class _CoveredMembers extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    final members = familyId == null ? null : ref.watch(familyProvider(familyId)).value?.members;
    if (members == null || members.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Wrap(
      key: const Key('plan.members'),
      spacing: HallySpace.xs,
      runSpacing: HallySpace.xs,
      children: [
        for (final m in members)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(color: theme.colorScheme.surface, borderRadius: BorderRadius.circular(12)),
            child: Text(
              m.isCaregiver ? '${m.displayName} (${l10n.planCaregiverTag}) ✓' : '${m.displayName} ✓',
              style: theme.textTheme.labelMedium?.copyWith(color: m.isCaregiver ? HallyColors.sky : HallyColors.cherryStrong),
            ),
          ),
      ],
    );
  }
}

/// A soft coloured notice at the top of the plan screen.
class _Notice extends StatelessWidget {
  const _Notice({super.key, required this.icon, required this.color, required this.title, required this.body});

  final IconData icon;
  final Color color;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final b = Theme.of(context).brightness;
    final fg = HallyColors.readableOn(color, b);
    return Container(
      margin: const EdgeInsets.only(bottom: HallySpace.sm),
      padding: const EdgeInsets.all(HallySpace.md),
      decoration: BoxDecoration(color: HallyColors.softOf(color, b), borderRadius: BorderRadius.circular(HallyRadius.lg)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: fg),
          const SizedBox(width: HallySpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 15)),
                const SizedBox(height: 2),
                Text(body, style: TextStyle(color: fg, fontSize: 13, height: 1.4)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

extension on String {
  String? get ifEmptyNull => isEmpty ? null : this;
}
