import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/auth/token_storage.dart';
import '../../core/design/brand.dart';
import '../../core/design/icons.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import 'billing_repository.dart';

/// "Lansman fiyatı" (decided 2026-12-11): the yearly store price is lower until one real date, the same for everyone,
/// and goes up afterwards; families who started at the launch price keep it. The countdown only ever counts down to
/// that date: it never restarts per person or per visit, and once the date passes the campaign is simply gone
/// (Apple 3.1.2 / 5.6 and the Turkish unfair commercial practices rules forbid fake urgency).

/// The time the countdown is measured against; tests pin it.
final campaignClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// The price for the phone's currency from a server price map ({"TRY": "₺999,99"}), or the first one.
String? localPrice(BuildContext context, Map<String, String> prices) {
  if (prices.isEmpty) return null;
  final currency = NumberFormat.simpleCurrency(locale: Localizations.localeOf(context).toString()).currencyName;
  return prices[currency] ?? prices.values.first;
}

/// The day the new price applies: the campaign ends at e.g. 31 January 23:59:59, so "1 Şubat".
String campaignAfterDay(BuildContext context, LaunchCampaign c) =>
    DateFormat.MMMMd(Localizations.localeOf(context).toLanguageTag()).format(c.endsAt.toLocal().add(const Duration(seconds: 1)));

/// Under a day the countdown switches to hours, minutes and seconds and the card turns warm apricot.
bool isCampaignLastDay(Duration left) => left < const Duration(days: 1);

/// The countdown card at the top of the paywall: title, the end date, what happens after it, and the time left.
class CampaignCountdownCard extends StatelessWidget {
  const CampaignCountdownCard({super.key, required this.campaign, required this.now, this.price, this.priceAfter});

  final LaunchCampaign campaign;
  final DateTime now;

  /// The launch price as the store shows it.
  final String? price;
  final String? priceAfter;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    var left = campaign.endsAt.difference(now);
    if (left.isNegative) left = Duration.zero;
    final lastDay = isCampaignLastDay(left);
    final tone = lastDay ? HallyColors.peach : HallyColors.cherryStrong;
    final fg = HallyColors.readableOn(tone, b);
    final endTime = DateFormat.Hm(Localizations.localeOf(context).toLanguageTag()).format(campaign.endsAt.toLocal());
    final endDay = DateFormat.MMMMd(Localizations.localeOf(context).toLanguageTag()).format(campaign.endsAt.toLocal());
    String two(int n) => n.toString().padLeft(2, '0');
    final units = lastDay
        ? [(two(left.inHours), l10n.campaignUnitHours), (two(left.inMinutes % 60), l10n.campaignUnitMinutes), (two(left.inSeconds % 60), l10n.campaignUnitSeconds)]
        : [(two(left.inDays), l10n.campaignUnitDays), (two(left.inHours % 24), l10n.campaignUnitHours), (two(left.inMinutes % 60), l10n.campaignUnitMinutes)];
    final body = lastDay
        ? (priceAfter == null ? l10n.campaignLastDayBodyShort(endTime) : l10n.campaignLastDayBody(endTime, priceAfter!))
        : (price == null ? l10n.campaignBodyShort : l10n.campaignBody(price!));
    return Semantics(
      container: true,
      label: lastDay ? l10n.campaignLastDayTitle : l10n.campaignTitle,
      child: Container(
        key: Key(lastDay ? 'campaign.lastDay' : 'campaign.card'),
        padding: const EdgeInsets.fromLTRB(14, 13, 14, 14),
        decoration: BoxDecoration(
          color: HallyColors.softOf(tone, b),
          borderRadius: BorderRadius.circular(HallyRadius.md),
          border: Border.all(color: fg.withValues(alpha: 0.35), width: 1.5),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (lastDay)
                  Icon(HallyIcons.hourglassLow, size: 18, color: fg)
                else
                  HallyMark(size: 20, colors: b == Brightness.dark ? HallyMarkColors.onDark : HallyMarkColors.onLight),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(lastDay ? l10n.campaignLastDayTitle : l10n.campaignTitle,
                      style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: fg)),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                  decoration: BoxDecoration(color: theme.colorScheme.surface, borderRadius: BorderRadius.circular(10)),
                  child: Text(lastDay ? l10n.campaignLastDayPill : l10n.campaignEndsOn(endDay),
                      key: const Key('campaign.endsOn'), style: TextStyle(fontWeight: FontWeight.w800, fontSize: 11.5, color: fg)),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(body, style: theme.textTheme.bodySmall?.copyWith(height: 1.4, color: theme.colorScheme.onSurface)),
            const SizedBox(height: 10),
            Row(
              key: const Key('campaign.countdown'),
              children: [
                for (final (i, (value, unit)) in units.indexed) ...[
                  if (i > 0)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Text(':', style: TextStyle(fontFamily: HallyFonts.display, fontWeight: FontWeight.w700, fontSize: 20, color: theme.colorScheme.onSurfaceVariant)),
                    ),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(0, 7, 0, 6),
                      decoration: BoxDecoration(color: theme.colorScheme.surface, borderRadius: BorderRadius.circular(14)),
                      child: Column(
                        children: [
                          Text(value,
                              style: TextStyle(
                                  fontFamily: HallyFonts.display,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 24,
                                  height: 1,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                  color: theme.colorScheme.onSurface)),
                          const SizedBox(height: 3),
                          Text(unit, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: theme.colorScheme.onSurfaceVariant)),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// "Fiyatın sabit kalır": families who start at the launch price keep it on renewal.
class CampaignLockNote extends StatelessWidget {
  const CampaignLockNote({super.key, required this.price});

  final String? price;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final fg = HallyColors.readableOn(HallyColors.sage, b);
    return Container(
      key: const Key('campaign.lock'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: HallyColors.softOf(HallyColors.sage, b), borderRadius: BorderRadius.circular(16)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(HallyIcons.lock, size: 18, color: fg),
          const SizedBox(width: 9),
          Expanded(
            child: Text.rich(
              TextSpan(children: [
                TextSpan(text: '${l10n.campaignLockTitle} ', style: TextStyle(fontWeight: FontWeight.w800, color: fg)),
                TextSpan(text: price == null ? l10n.campaignLockBodyShort : l10n.campaignLockBody(price!)),
              ]),
              style: theme.textTheme.bodySmall?.copyWith(height: 1.4, color: theme.colorScheme.onSurface),
            ),
          ),
        ],
      ),
    );
  }
}

/// When the Today card was closed on this phone; it stays away for [CampaignDismissStore.quiet].
abstract interface class CampaignDismissStore {
  static const quiet = Duration(days: 7);

  Future<DateTime?> dismissedAt();
  Future<void> dismiss(DateTime at);
}

class SecureCampaignDismissStore implements CampaignDismissStore {
  SecureCampaignDismissStore([FlutterSecureStorage? storage]) : _storage = storage ?? hallySecureStorage;

  static const _key = 'hally.campaign_dismissed';
  final FlutterSecureStorage _storage;

  @override
  Future<DateTime?> dismissedAt() async {
    try {
      return DateTime.tryParse(await _storage.read(key: _key) ?? '');
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> dismiss(DateTime at) async {
    try {
      await _storage.write(key: _key, value: at.toIso8601String());
    } catch (_) {}
  }
}

final campaignDismissStoreProvider = Provider<CampaignDismissStore>((ref) => SecureCampaignDismissStore());

/// The small "Lansman fiyatı · 12 gün kaldı" card on a parent's Today. Only for someone who can buy (a parent of a
/// family without Plus) while the store is selling; caregivers, child phones and Kolay mod never see it.
class LaunchCampaignTodayCard extends ConsumerStatefulWidget {
  const LaunchCampaignTodayCard({super.key});

  @override
  ConsumerState<LaunchCampaignTodayCard> createState() => _LaunchCampaignTodayCardState();
}

class _LaunchCampaignTodayCardState extends ConsumerState<LaunchCampaignTodayCard> {
  bool? _hidden;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _loadDismissed();
    // Minutes are enough for "12 gün kaldı" / "7 saat kaldı"; the paywall counts the seconds.
    _tick = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  Future<void> _loadDismissed() async {
    final at = await ref.read(campaignDismissStoreProvider).dismissedAt();
    final now = ref.read(campaignClockProvider)();
    if (mounted) setState(() => _hidden = at != null && now.difference(at) < CampaignDismissStore.quiet);
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_hidden != false) return const SizedBox.shrink();
    final entitlement = ref.watch(entitlementProvider).valueOrNull;
    if (entitlement == null || !entitlement.canPurchase || entitlement.isPlus || !entitlement.sellingEnabled) return const SizedBox.shrink();
    final campaign = ref.watch(catalogProvider).valueOrNull?.campaign;
    final now = ref.watch(campaignClockProvider)();
    if (campaign == null || !campaign.activeAt(now)) return const SizedBox.shrink();
    final product = ref.watch(catalogProvider).valueOrNull?.products.where((p) => p.id == campaign.productId).firstOrNull;

    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final fg = HallyColors.readableOn(HallyColors.cherryStrong, b);
    final price = product == null ? null : localPrice(context, product.fallbackPrices);
    final after = localPrice(context, campaign.pricesAfter);
    final left = campaign.endsAt.difference(now);
    final leftText = isCampaignLastDay(left) ? l10n.campaignHoursLeft(left.inHours < 1 ? 1 : left.inHours) : l10n.campaignDaysLeft(left.inDays);
    final day = campaignAfterDay(context, campaign);

    return Padding(
      padding: const EdgeInsets.only(bottom: HallySpace.sm + 2),
      child: Container(
        key: const Key('today.campaign'),
        padding: const EdgeInsets.fromLTRB(14, 12, 6, 14),
        decoration: BoxDecoration(color: HallyColors.softOf(HallyColors.cherry, b), borderRadius: BorderRadius.circular(HallyRadius.lg)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                HallyMark(size: 22, colors: b == Brightness.dark ? HallyMarkColors.onDark : HallyMarkColors.onLight),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(l10n.campaignTitle,
                      style: TextStyle(fontFamily: HallyFonts.display, fontWeight: FontWeight.w700, fontSize: 17, color: fg)),
                ),
                IconButton(
                  key: const Key('today.campaign.close'),
                  tooltip: l10n.campaignDismiss,
                  icon: Icon(HallyIcons.x, size: 18, color: theme.colorScheme.onSurfaceVariant),
                  onPressed: () {
                    setState(() => _hidden = true);
                    ref.read(campaignDismissStoreProvider).dismiss(ref.read(campaignClockProvider)());
                  },
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Text(
                price == null || after == null ? l10n.campaignTodayBodyShort : l10n.campaignTodayBody(price, day, after),
                style: theme.textTheme.bodySmall?.copyWith(height: 1.4, color: theme.colorScheme.onSurface),
              ),
            ),
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(color: theme.colorScheme.surface, borderRadius: BorderRadius.circular(12)),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(HallyIcons.hourglassHigh, size: 14, color: fg),
                        const SizedBox(width: 4),
                        Text(leftText, key: const Key('today.campaign.left'), style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5, color: fg)),
                      ],
                    ),
                  ),
                  const Spacer(),
                  FilledButton(
                    key: const Key('today.campaign.open'),
                    style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                    onPressed: () => context.push('/paywall?trigger=campaign'),
                    child: Text(l10n.campaignSee),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
