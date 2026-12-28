import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api/api_client.dart';
import '../../core/design/icons.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../router.dart';
import 'ai_consent.dart';
import 'privacy_repository.dart';

/// Version of the consent texts shown in the app; the server keeps it with each record.
const consentTextVersion = '2026-12-07';

/// A child's or relative's health consent as the server reports it.
class HealthConsentState {
  const HealthConsentState({
    required this.familyId,
    required this.childId,
    required this.name,
    required this.isElder,
    required this.state,
    this.mode,
    this.at,
    this.deleteAt,
    this.byName,
    this.byMe = false,
  });

  factory HealthConsentState.fromJson(Map<String, dynamic> j) => HealthConsentState(
        familyId: j['familyId'] as String,
        childId: j['childId'] as String,
        name: j['name'] as String,
        isElder: j['isElder'] as bool? ?? false,
        state: j['state'] as String? ?? 'none',
        mode: j['mode'] as String?,
        at: j['at'] == null ? null : DateTime.parse(j['at'] as String).toLocal(),
        deleteAt: j['deleteAt'] == null ? null : DateTime.parse(j['deleteAt'] as String).toLocal(),
        byName: j['byName'] as String?,
        byMe: j['byMe'] as bool? ?? false,
      );

  final String familyId;
  final String childId;
  final String name;
  final bool isElder;

  /// given, pending (the relative has not answered on their phone), declined or none.
  final String state;

  /// parent, self or attested.
  final String? mode;
  final DateTime? at;
  final DateTime? deleteAt;
  final String? byName;
  final bool byMe;
}

class Consents {
  const Consents({this.ai, required this.health});

  factory Consents.fromJson(Map<String, dynamic> j) => Consents(
        ai: j['ai'] == null ? null : DateTime.parse(j['ai'] as String).toLocal(),
        health: [for (final h in (j['health'] as List? ?? const [])) HealthConsentState.fromJson(Map<String, dynamic>.from(h as Map))],
      );

  final DateTime? ai;
  final List<HealthConsentState> health;
}

class ConsentsRepository {
  ConsentsRepository(this._dio);

  final Dio _dio;

  Future<T> _guard<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }

  Future<Consents> get() => _guard(() async => Consents.fromJson((await _dio.get<Map<String, dynamic>>('/api/v1/me/consents')).data!));

  Future<void> setAi(bool granted) =>
      _guard(() => _dio.put<void>('/api/v1/me/consents/ai', data: {'granted': granted, 'version': consentTextVersion}));

  Future<void> giveHealth(String familyId, String childId, {required bool isElder}) => _guard(() => _dio.post<void>(
      '/api/v1/families/$familyId/children/$childId/health-consent',
      data: {'mode': isElder ? 'attested' : 'parent', 'version': consentTextVersion}));

  Future<void> withdrawHealth(String familyId, String childId) =>
      _guard(() => _dio.delete<void>('/api/v1/families/$familyId/children/$childId/health-consent'));

  /// Kolay mod: the relative's own "Evet" or "Hayır".
  Future<void> elderAnswer(bool accept) =>
      _guard(() => _dio.post<void>('/api/v1/elder/consent', data: {'accept': accept, 'version': consentTextVersion}));
}

final consentsRepositoryProvider = Provider<ConsentsRepository>((ref) => ConsentsRepository(ref.watch(apiClientProvider).dio));

final consentsProvider = FutureProvider.autoDispose<Consents>((ref) => ref.watch(consentsRepositoryProvider).get());

/// The health consent sheet ("Sağlık bilgileri için onayın"). Returns true when the parent ticked the box and agreed.
Future<bool> showHealthConsentSheet(BuildContext context, {required String name, required bool isElder}) async {
  final agreed = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => HealthConsentSheet(name: name, isElder: isElder),
  );
  return agreed == true;
}

class HealthConsentSheet extends ConsumerStatefulWidget {
  const HealthConsentSheet({super.key, required this.name, required this.isElder});

  final String name;
  final bool isElder;

  @override
  ConsumerState<HealthConsentSheet> createState() => _HealthConsentSheetState();
}

class _HealthConsentSheetState extends ConsumerState<HealthConsentSheet> {
  bool _ticked = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final policy = ref.watch(privacyInfoProvider).value?.policyUrl;
    final points = [
      (HallyIcons.lock, HallyColors.accent(HallyColors.sage, theme.brightness), l10n.healthConsentWho),
      (HallyIcons.mapPin, HallyColors.sky, l10n.healthConsentWhere),
      (HallyIcons.arrowCounterClockwise, HallyColors.lavender, l10n.healthConsentWithdraw),
    ];
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(HallySpace.lg, 0, HallySpace.lg, HallySpace.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: HallyPill(label: l10n.healthConsentFor(widget.name), color: HallyColors.cherry, icon: HallyIcons.firstAid),
          ),
          const SizedBox(height: HallySpace.sm),
          Text(l10n.healthConsentTitle, style: theme.textTheme.titleLarge),
          const SizedBox(height: HallySpace.sm),
          Text(l10n.healthConsentIntro, style: theme.textTheme.bodyMedium),
          const SizedBox(height: HallySpace.md),
          for (final (icon, color, text) in points)
            Padding(
              padding: const EdgeInsets.only(bottom: HallySpace.sm),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  HallyIconBadge(icon: icon, color: color, size: 36),
                  const SizedBox(width: HallySpace.md),
                  Expanded(child: Text(text, style: theme.textTheme.bodyMedium)),
                ],
              ),
            ),
          CheckboxListTile(
            key: const Key('healthConsent.tick'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _ticked,
            onChanged: (v) => setState(() => _ticked = v ?? false),
            title: Text(widget.isElder ? l10n.healthConsentCheckElder(widget.name) : l10n.healthConsentCheckChild(widget.name),
                style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
          ),
          if (policy != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => launchUrl(Uri.parse(policy), mode: LaunchMode.externalApplication),
                child: Text(l10n.healthConsentFullText),
              ),
            ),
          const SizedBox(height: HallySpace.sm),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  key: const Key('healthConsent.cancel'),
                  onPressed: () => Navigator.pop(context, false),
                  child: Text(l10n.healthConsentCancel),
                ),
              ),
              const SizedBox(width: HallySpace.sm),
              Expanded(
                child: FilledButton(
                  key: const Key('healthConsent.accept'),
                  onPressed: _ticked ? () => Navigator.pop(context, true) : null,
                  child: Text(l10n.healthConsentAccept),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// What the server asked for: health.consent_required / health.consent_declined (with the person) or ai.consent_required.
///
/// Reads through the container, not through [ref]: [ref] belongs to the consent prompt, which the API client depends
/// on, and the router depends on the API client, so `ref.read(routerProvider)` is a loop (a CircularDependencyError in
/// debug builds, which hid the sheet).
Future<bool> promptConsent(Ref ref, ConsentAsk ask, Dio bare) async {
  final container = ref.container;
  final context = container.read(routerProvider).routerDelegate.navigatorKey.currentContext;
  if (context == null || !context.mounted) return false;
  final l10n = AppLocalizations.of(context);
  final repo = ConsentsRepository(bare);

  if (ask.code == 'ai.consent_required') {
    // The server has no record (an answer kept only on this phone, or given on another account).
    if (!await askAiConsent(context, container.read)) return false;
    await repo.setAi(true);
    container.invalidate(aiConsentProvider);
    return true;
  }

  final childId = ask.childId;
  if (childId == null) return false;
  final consents = await repo.get();
  final person = consents.health.where((h) => h.childId == childId).firstOrNull;
  if (person == null || !context.mounted) return false;

  if (ask.code == 'health.consent_declined') {
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(l10n.healthConsentDeclinedTitle(person.name)),
        content: Text(l10n.healthConsentDeclinedBody(person.name)),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: Text(l10n.healthConsentOk))],
      ),
    );
    return false;
  }

  if (!await showHealthConsentSheet(context, name: person.name, isElder: person.isElder)) return false;
  await repo.giveHealth(person.familyId, person.childId, isElder: person.isElder);
  return true;
}

/// Profil → Gizlilik → Onaylarım: the AI consent and the health consents in the families where the user is a parent.
class ConsentsScreen extends ConsumerStatefulWidget {
  const ConsentsScreen({super.key});

  @override
  ConsumerState<ConsentsScreen> createState() => _ConsentsScreenState();
}

class _ConsentsScreenState extends ConsumerState<ConsentsScreen> {
  bool _busy = false;

  Future<bool> _confirm(String body) async {
    final l10n = AppLocalizations.of(context);
    return await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: Text(l10n.consentsWithdrawTitle),
            content: Text(body),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: Text(l10n.healthConsentCancel)),
              FilledButton(
                key: const Key('consents.confirmWithdraw'),
                style: FilledButton.styleFrom(backgroundColor: HallyColors.error, foregroundColor: Colors.white),
                onPressed: () => Navigator.pop(c, true),
                child: Text(l10n.consentsWithdraw),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ApiClient.toApiException(e).message)));
    } finally {
      ref.invalidate(consentsProvider);
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _withdrawAi() async {
    if (!await _confirm(AppLocalizations.of(context).consentsWithdrawAiBody)) return;
    await _run(() => ref.read(aiConsentProvider.notifier).set(false));
  }

  Future<void> _giveAi() => _run(() async {
        await ensureAiConsent(context, ref);
      });

  Future<void> _withdrawHealth(HealthConsentState h) async {
    if (!await _confirm(AppLocalizations.of(context).consentsWithdrawHealthBody(h.name))) return;
    await _run(() => ref.read(consentsRepositoryProvider).withdrawHealth(h.familyId, h.childId));
  }

  Future<void> _giveHealth(HealthConsentState h) async {
    if (!await showHealthConsentSheet(context, name: h.name, isElder: h.isElder)) return;
    await _run(() => ref.read(consentsRepositoryProvider).giveHealth(h.familyId, h.childId, isElder: h.isElder));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final consents = ref.watch(consentsProvider);
    final date = DateFormat.yMMMd(Localizations.localeOf(context).toLanguageTag());
    return Scaffold(
      appBar: AppBar(title: Text(l10n.consentsTitle)),
      body: consents.when(
        loading: () => const HallyLoading(),
        error: (e, _) => HallyErrorState(error: e, onRetry: () => ref.invalidate(consentsProvider)),
        data: (c) => ListView(
          padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, HallySpace.xl),
          children: [
            _ConsentCard(
              key: const Key('consents.ai'),
              icon: HallyIcons.sparkle,
              color: HallyColors.sky,
              title: l10n.consentsAi,
              subtitle: l10n.consentsAiHint,
              status: c.ai == null ? l10n.consentsNone : l10n.consentsGivenOn(date.format(c.ai!)),
              statusColor: c.ai == null ? null : HallyColors.accent(HallyColors.sage, theme.brightness),
              action: c.ai == null ? l10n.consentsGive : l10n.consentsWithdraw,
              onAction: _busy ? null : (c.ai == null ? _giveAi : _withdrawAi),
            ),
            for (final h in c.health)
              _ConsentCard(
                key: Key('consents.health.${h.childId}'),
                icon: h.isElder ? HallyIcons.handHeart : HallyIcons.pill,
                color: h.isElder ? HallyColors.sage : HallyColors.cherry,
                title: h.isElder ? l10n.consentsRelative(h.name) : l10n.consentsHealthOf(h.name),
                subtitle: switch (h.mode) {
                  'self' => l10n.consentsBySelf,
                  'attested' => h.byMe ? '${l10n.consentsAttested} · ${l10n.consentsByMe}' : l10n.consentsAttested,
                  _ when h.state == 'pending' => l10n.consentsBySelf,
                  _ when h.state == 'declined' => l10n.consentsBySelf,
                  _ when h.state == 'given' => h.byMe ? l10n.consentsByMe : (h.byName != null ? l10n.consentsBy(h.byName!.split(' ').first) : null),
                  _ => null,
                },
                status: switch (h.state) {
                  'given' => l10n.consentsGivenOn(date.format(h.at!)),
                  'pending' => l10n.elderConsentPending,
                  'declined' => l10n.consentsDeclinedOn(date.format(h.deleteAt!)),
                  _ => l10n.consentsNone,
                },
                statusColor: switch (h.state) { 'given' => HallyColors.accent(HallyColors.sage, theme.brightness), 'pending' || 'declined' => HallyColors.accent(HallyColors.apricot, theme.brightness), _ => null },
                action: switch (h.state) { 'given' => l10n.consentsWithdraw, 'none' => l10n.consentsGive, _ => null },
                onAction: _busy ? null : (h.state == 'given' ? () => _withdrawHealth(h) : () => _giveHealth(h)),
              ),
            const SizedBox(height: HallySpace.sm),
            Card(
              color: HallyColors.softOf(HallyColors.mist, theme.brightness),
              child: Padding(
                padding: const EdgeInsets.all(HallySpace.md),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(HallyIcons.info, size: 20),
                    const SizedBox(width: HallySpace.sm),
                    Expanded(child: Text(l10n.consentsHealthNote, style: theme.textTheme.bodySmall)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ConsentCard extends StatelessWidget {
  const _ConsentCard({
    super.key,
    required this.icon,
    required this.color,
    required this.title,
    this.subtitle,
    required this.status,
    this.statusColor,
    this.action,
    this.onAction,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String? subtitle;
  final String status;
  final Color? statusColor;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final below = actionsBelow(context);
    final button = action == null ? null : TextButton(onPressed: onAction, child: Text(action!));
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(HallySpace.md),
        child: Row(
          children: [
            HallyIconBadge(icon: icon, color: color, size: 40),
            const SizedBox(width: HallySpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: theme.textTheme.titleSmall),
                  if (subtitle != null) Text(subtitle!, style: theme.textTheme.bodySmall),
                  const SizedBox(height: 4),
                  Text(status,
                      style: theme.textTheme.labelMedium?.copyWith(
                          color: statusColor ?? theme.colorScheme.onSurfaceVariant, fontWeight: FontWeight.w700)),
                  if (below && button != null) Align(alignment: AlignmentDirectional.centerEnd, child: button),
                ],
              ),
            ),
            if (!below && button != null) button,
          ],
        ),
      ),
    );
  }
}
