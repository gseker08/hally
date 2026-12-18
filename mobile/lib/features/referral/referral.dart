import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/config/app_config.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../billing/billing_repository.dart' show entitlementProvider;
import '../sharing/story_card.dart' show StoryPalette;
import 'package:hally/core/design/icons.dart';

/// "Arkadaş aileni davet et": this family's code, how many families joined with it and the gifted Plus.
class ReferralInfo {
  const ReferralInfo({
    required this.code,
    required this.joined,
    required this.giftedDays,
    this.giftUntil,
    required this.canRedeem,
    this.invitedBy,
    this.days = 30,
  });

  factory ReferralInfo.fromJson(Map<String, dynamic> j) => ReferralInfo(
        code: j['code'] as String,
        joined: j['joined'] as int? ?? 0,
        giftedDays: j['giftedDays'] as int? ?? 0,
        giftUntil: j['giftUntil'] == null ? null : DateTime.parse(j['giftUntil'] as String).toLocal(),
        canRedeem: j['canRedeem'] as bool? ?? false,
        invitedBy: j['invitedBy'] as String?,
        days: j['days'] as int? ?? 30,
      );

  final String code;
  final int joined;
  final int giftedDays;
  final DateTime? giftUntil;

  /// A new family that hasn't used anyone's code yet.
  final bool canRedeem;
  final String? invitedBy;

  /// Gifted days per join (a month).
  final int days;

  /// "K7M Q2R": easier to read aloud and to type.
  String get spaced => code.length == 6 ? '${code.substring(0, 3)} ${code.substring(3)}' : code;
}

abstract interface class ReferralRepository {
  Future<ReferralInfo> get(String familyId);

  /// 422 `referral.code_invalid`, `referral.own_family`, `referral.already_used`, `referral.too_late`.
  Future<ReferralInfo> redeem(String familyId, String code);
}

class ApiReferralRepository implements ReferralRepository {
  ApiReferralRepository(this._api);

  final ApiClient _api;

  Future<T> _guard<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }

  @override
  Future<ReferralInfo> get(String familyId) =>
      _guard(() async => ReferralInfo.fromJson((await _api.dio.get<Map<String, dynamic>>('/api/v1/families/$familyId/referral')).data!));

  @override
  Future<ReferralInfo> redeem(String familyId, String code) => _guard(() async =>
      ReferralInfo.fromJson((await _api.dio.post<Map<String, dynamic>>('/api/v1/families/$familyId/referral/redeem', data: {'code': code})).data!));
}

final referralRepositoryProvider = Provider<ReferralRepository>((ref) => ApiReferralRepository(ref.watch(apiClientProvider)));

final referralProvider = FutureProvider.autoDispose.family<ReferralInfo, String>((ref, familyId) => ref.watch(referralRepositoryProvider).get(familyId));

String referralError(AppLocalizations l10n, Object e) => switch (e) {
      ApiException(code: 'referral.code_invalid') => l10n.referralErrorInvalid,
      ApiException(code: 'referral.own_family') => l10n.referralErrorOwn,
      ApiException(code: 'referral.already_used') => l10n.referralErrorUsed,
      ApiException(code: 'referral.too_late') => l10n.referralErrorLate,
      _ => l10n.errorGeneric,
    };

/// The small card on Profile and under the story card: "Arkadaş aileni davet et · Katılınca ikinize 1 ay Plus".
class ReferralCard extends StatelessWidget {
  const ReferralCard({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    return HallyPressable(
      key: const Key('referral.card'),
      onTap: () => context.push('/invite-family'),
      child: Container(
        padding: const EdgeInsets.all(HallySpace.md),
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          borderRadius: BorderRadius.circular(HallyRadius.lg),
          boxShadow: HallyShadows.soft(b),
        ),
        child: Row(children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(color: HallyColors.softOf(HallyColors.cherry, b), borderRadius: BorderRadius.circular(16)),
            child: Icon(HallyIcons.gift, color: HallyColors.accent(HallyColors.cherry, b), size: 28),
          ),
          const SizedBox(width: HallySpace.sm + 4),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(l10n.referralTitle, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              Text(l10n.referralCardBody, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            ]),
          ),
          Icon(HallyIcons.caretRight, color: theme.colorScheme.onSurfaceVariant),
        ]),
      ),
    );
  }
}

class ReferralScreen extends ConsumerWidget {
  const ReferralScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());
    final info = ref.watch(referralProvider(familyId));
    return Scaffold(
      appBar: AppBar(title: Text(l10n.referralTitle)),
      body: info.when(
        loading: () => const HallyLoading(),
        error: (e, _) => HallyErrorState(error: e, onRetry: () => ref.invalidate(referralProvider(familyId))),
        data: (r) => _ReferralBody(familyId: familyId, info: r),
      ),
    );
  }
}

class _ReferralBody extends ConsumerWidget {
  const _ReferralBody({required this.familyId, required this.info});

  final String familyId;
  final ReferralInfo info;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final pal = StoryPalette.current;
    final date = DateFormat.yMMMd(Localizations.localeOf(context).toString());
    return ListView(
      padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, 48),
      children: [
        Container(
          padding: const EdgeInsets.all(HallySpace.lg),
          decoration: BoxDecoration(
            gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: pal.background),
            borderRadius: BorderRadius.circular(HallyRadius.lg),
          ),
          child: Column(children: [
            Container(
              width: 84,
              height: 84,
              decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.75), shape: BoxShape.circle),
              child: Icon(HallyIcons.gift, size: 46, color: pal.fg),
            ),
            const SizedBox(height: HallySpace.md),
            Text(l10n.referralHeadline, textAlign: TextAlign.center, style: theme.textTheme.headlineSmall?.copyWith(color: pal.fg, fontWeight: FontWeight.w700)),
            const SizedBox(height: HallySpace.xs),
            Text(l10n.referralBody, textAlign: TextAlign.center, style: theme.textTheme.bodyLarge?.copyWith(color: pal.body ?? pal.fg)),
            const SizedBox(height: HallySpace.md),
            Text(l10n.referralYourCode, style: theme.textTheme.labelLarge?.copyWith(color: pal.body ?? pal.fg)),
            const SizedBox(height: 6),
            Material(
              color: Colors.white.withValues(alpha: 0.8),
              borderRadius: BorderRadius.circular(18),
              child: InkWell(
                key: const Key('referral.copy'),
                borderRadius: BorderRadius.circular(18),
                onTap: () {
                  Clipboard.setData(ClipboardData(text: info.code));
                  HapticFeedback.selectionClick();
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.referralCopied)));
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(info.spaced,
                            key: const Key('referral.code'),
                            style: const TextStyle(fontFamily: HallyFonts.display, fontSize: 30, fontWeight: FontWeight.w700, letterSpacing: 3, color: HallyColors.cherryStrong)),
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Icon(HallyIcons.copy, color: HallyColors.cherryStrong),
                  ]),
                ),
              ),
            ),
            const SizedBox(height: HallySpace.md),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: const Key('referral.share'),
                style: FilledButton.styleFrom(backgroundColor: pal.pillBg, foregroundColor: pal.pillFg, minimumSize: const Size.fromHeight(52)),
                onPressed: () => SharePlus.instance.share(ShareParams(text: l10n.referralShareText(info.code, AppConfig.siteUrl))),
                icon: const Icon(HallyIcons.export),
                label: Text(l10n.referralSend),
              ),
            ),
          ]),
        ),
        const SizedBox(height: HallySpace.md),
        Row(children: [
          Expanded(child: _Stat(key: const Key('referral.joined'), value: '${info.joined}', label: l10n.referralJoined(info.joined), color: HallyColors.sage)),
          const SizedBox(width: HallySpace.sm),
          Expanded(child: _Stat(key: const Key('referral.days'), value: '${info.giftedDays}', label: l10n.referralGiftedDays(info.giftedDays), color: HallyColors.cherry)),
        ]),
        if (info.giftUntil case final until?) ...[
          const SizedBox(height: HallySpace.sm),
          Text(l10n.referralGiftUntil(date.format(until)), key: const Key('referral.until'), textAlign: TextAlign.center, style: theme.textTheme.bodyMedium),
        ],
        if (info.invitedBy case final by?) ...[
          const SizedBox(height: HallySpace.sm),
          Text(l10n.referralInvitedBy(by), textAlign: TextAlign.center, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ],
        if (info.canRedeem) ...[
          const SizedBox(height: HallySpace.lg),
          _RedeemCard(familyId: familyId),
        ],
        const SizedBox(height: HallySpace.lg),
        _Steps(days: info.days),
        const SizedBox(height: HallySpace.md),
        Text(l10n.referralFinePrint, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      ],
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({super.key, required this.value, required this.label, required this.color});

  final String value;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final b = theme.brightness;
    return Container(
      padding: const EdgeInsets.all(HallySpace.md),
      decoration: BoxDecoration(color: HallyColors.softOf(color, b), borderRadius: BorderRadius.circular(HallyRadius.md)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(value, style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700, color: HallyColors.accent(color, b))),
        Text(label, style: theme.textTheme.bodyMedium),
      ]),
    );
  }
}

class _Steps extends StatelessWidget {
  const _Steps({required this.days});

  final int days;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final steps = [l10n.referralStep1, l10n.referralStep2, l10n.referralStep3];
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(HallySpace.md),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(l10n.referralHow, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: HallySpace.sm),
          for (var i = 0; i < steps.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                CircleAvatar(
                  radius: 13,
                  backgroundColor: HallyColors.softOf(HallyColors.cherry, b),
                  child: Text('${i + 1}', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: HallyColors.accent(HallyColors.cherry, b))),
                ),
                const SizedBox(width: 10),
                Expanded(child: Padding(padding: const EdgeInsets.only(top: 3), child: Text(steps[i], style: theme.textTheme.bodyMedium))),
              ]),
            ),
        ]),
      ),
    );
  }
}

/// "Bir davet kodun mu var?": only for a new family that hasn't used one.
class _RedeemCard extends ConsumerStatefulWidget {
  const _RedeemCard({required this.familyId});

  final String familyId;

  @override
  ConsumerState<_RedeemCard> createState() => _RedeemCardState();
}

class _RedeemCardState extends ConsumerState<_RedeemCard> {
  final _code = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _redeem() async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(referralRepositoryProvider).redeem(widget.familyId, _code.text);
      HapticFeedback.mediumImpact();
      ref.invalidate(referralProvider(widget.familyId));
      ref.invalidate(entitlementProvider);
      messenger.showSnackBar(SnackBar(content: Text(l10n.referralRedeemed)));
    } catch (e) {
      if (mounted) setState(() => _error = referralError(l10n, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(HallySpace.md),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(l10n.referralHaveCode, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 2),
          Text(l10n.referralHaveCodeBody, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          const SizedBox(height: HallySpace.sm),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: TextField(
                key: const Key('referral.input'),
                controller: _code,
                textCapitalization: TextCapitalization.characters,
                autocorrect: false,
                maxLength: 8,
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9 \-]'))],
                decoration: InputDecoration(hintText: 'ABC 123', counterText: '', errorText: _error),
                onSubmitted: (_) => _busy ? null : _redeem(),
              ),
            ),
            const SizedBox(width: HallySpace.sm),
            FilledButton(
              key: const Key('referral.redeem'),
              style: FilledButton.styleFrom(minimumSize: const Size(88, 52)),
              onPressed: _busy ? null : _redeem,
              child: Text(l10n.referralUse),
            ),
          ]),
        ]),
      ),
    );
  }
}
