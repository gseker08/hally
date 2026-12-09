import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/analytics/analytics.dart';
import '../../core/api/api_error_text.dart';
import '../../core/design/icons.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../approvals/approval_widgets.dart' show decidePendingChange, changeKindLabel;
import '../approvals/approvals.dart';
import '../asks/asks.dart';
import '../capture/capture_models.dart';
import '../capture/capture_repository.dart';
import '../child_mode/child_mode_repository.dart';
import '../planning/planning_repository.dart';

/// "Hally'nin önerileri" (v4): everything waiting for a parent's yes, on one horizontal shelf. Hally's suggestions
/// (from a photo, voice or text), children's requests, cherry claims and caregivers' changes. 2.5 cards fit on screen;
/// each closes with one decision. Nothing at all is drawn when the shelf is empty.
class TodayShelf extends ConsumerWidget {
  const TodayShelf({super.key, required this.familyId, required this.proposals});

  final String familyId;
  final List<Proposal> proposals;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final asks = (ref.watch(familyAsksProvider(familyId)).valueOrNull ?? const <ChildAskItem>[]).where((a) => a.isPending).toList();
    final claims = ref.watch(childClaimsProvider(familyId)).valueOrNull ?? const <ChildClaim>[];
    final changes = ref.watch(pendingChangesProvider(familyId)).valueOrNull ?? const <PendingChange>[];
    final cards = <Widget>[
      for (final p in proposals) _ProposalCard(key: Key('today.shelf.${p.id}'), familyId: familyId, proposal: p),
      for (final a in asks) _AskCard(key: Key('today.shelf.${a.id}'), familyId: familyId, ask: a),
      for (final c in claims) _ClaimCard(key: Key('today.shelf.${c.id}'), familyId: familyId, claim: c),
      for (final c in changes) _ChangeCard(key: Key('today.shelf.${c.id}'), familyId: familyId, change: c),
    ];
    if (cards.isEmpty) return const SizedBox.shrink();
    return Column(
      key: const Key('today.shelf'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HallySectionHeader(
          title: l10n.todaySuggestions,
          color: HallyModule.assistant,
          count: cards.length,
          action: proposals.isEmpty
              ? null
              : TextButton(
                  key: const Key('today.shelf.all'),
                  onPressed: () {
                    ref.read(lastCaptureProvider.notifier).state = null;
                    context.push('/capture/review');
                  },
                  child: Text(l10n.todaySuggestionsAll),
                ),
        ),
        // 2.5 cards on a phone: the half card says "there is more, swipe".
        LayoutBuilder(builder: (context, box) {
          final width = ((box.maxWidth - HallySpace.sm * 2) / 2.5).clamp(140.0, 200.0);
          return SizedBox(
            height: 236,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              itemCount: cards.length,
              separatorBuilder: (_, __) => const SizedBox(width: HallySpace.sm + 2),
              itemBuilder: (_, i) => SizedBox(width: width, child: cards[i]),
            ),
          );
        }),
      ],
    );
  }
}

/// "az önce", "12 dk önce", "3 sa önce", "Dün" or a date.
String shelfAgo(AppLocalizations l10n, BuildContext context, DateTime? at, {DateTime? now}) {
  if (at == null) return '';
  final n = now ?? DateTime.now();
  final d = n.difference(at);
  if (d.inMinutes < 2) return l10n.shelfJustNow;
  if (d.inMinutes < 60) return l10n.locMinutesAgo(d.inMinutes);
  if (DateUtils.isSameDay(at, n)) return l10n.locHoursAgo(d.inHours);
  if (DateUtils.isSameDay(at, n.subtract(const Duration(days: 1)))) return l10n.savingsYesterday;
  return DateFormat.MMMd(Localizations.localeOf(context).toLanguageTag()).format(at);
}

/// Label and icon for where a suggestion came from.
(IconData, String) shelfSource(AppLocalizations l10n, String? source) => switch (source) {
      'Camera' || 'Gallery' || 'Screenshot' => (HallyIcons.camera, l10n.shelfSourcePhoto),
      'Voice' => (HallyIcons.microphone, l10n.shelfSourceVoice),
      'Text' || 'Clipboard' => (HallyIcons.chatText, l10n.shelfSourceText),
      'Share' => (HallyIcons.paperPlaneRight, l10n.shelfSourceShare),
      'Assistant' => (HallyIcons.sparkle, l10n.shelfSourceChat),
      _ => (HallyIcons.sparkle, 'Hally'),
    };

/// One card on the shelf: where it came from, a type chip, the title, when (or what is missing) and the actions.
class _ShelfCard extends StatelessWidget {
  const _ShelfCard({
    required this.sourceIcon,
    required this.sourceLabel,
    required this.kind,
    required this.kindColor,
    required this.title,
    this.when,
    this.missing,
    required this.primary,
    required this.onPrimary,
    this.primaryKey,
    this.secondary,
    this.onSecondary,
    this.secondaryKey,
    this.secondaryIcon,
    this.skip,
    this.onSkip,
    this.skipKey,
    this.busy = false,
  });

  final IconData sourceIcon;
  final String sourceLabel;
  final String kind;
  final Color kindColor;
  final String title;
  final String? when;
  final String? missing;
  final String primary;
  final VoidCallback onPrimary;
  final Key? primaryKey;
  final String? secondary;
  final VoidCallback? onSecondary;
  final Key? secondaryKey;
  final IconData? secondaryIcon;
  final String? skip;
  final VoidCallback? onSkip;
  final Key? skipKey;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final b = theme.brightness;
    final muted = theme.colorScheme.onSurfaceVariant;
    final small = theme.textTheme.bodySmall?.copyWith(fontSize: 12, color: muted);
    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(HallyRadius.lg),
        border: Border.all(color: b == Brightness.dark ? HallyColors.lineDark : HallyColors.line),
      ),
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(sourceIcon, size: 14, color: muted),
            const SizedBox(width: 4),
            Expanded(child: Text(sourceLabel, maxLines: 1, overflow: TextOverflow.ellipsis, style: small)),
          ]),
          const SizedBox(height: 8),
          _Chip(label: kind, color: kindColor),
          const SizedBox(height: 6),
          Expanded(
            child: Text(title, maxLines: 3, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700, height: 1.25)),
          ),
          if (missing != null)
            _Chip(label: missing!, color: HallyColors.error, icon: HallyIcons.warningCircle)
          else if (when != null && when!.isNotEmpty)
            Row(children: [
              Icon(HallyIcons.clock, size: 13, color: muted),
              const SizedBox(width: 4),
              Expanded(child: Text(when!, maxLines: 1, overflow: TextOverflow.ellipsis, style: small)),
            ]),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            height: 44,
            child: FilledButton(
              key: primaryKey,
              onPressed: busy ? null : onPrimary,
              style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8), textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
              child: busy
                  ? SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2, color: theme.colorScheme.onPrimary))
                  : Text(primary, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
          Row(children: [
            if (secondary != null)
              Expanded(
                child: _TextAction(key: secondaryKey, label: secondary!, icon: secondaryIcon, onTap: busy ? null : onSecondary, color: theme.colorScheme.onSurface),
              ),
            if (skip != null) Expanded(child: _TextAction(key: skipKey, label: skip!, onTap: busy ? null : onSkip, color: muted)),
          ]),
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.color, this.icon});

  final String label;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final b = Theme.of(context).brightness;
    final fg = color == HallyColors.error ? HallyColors.accent(HallyColors.error, b) : HallyColors.readableOn(color, b);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: HallyColors.softOf(color, b), borderRadius: BorderRadius.circular(HallyRadius.pill)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[Icon(icon, size: 12, color: fg), const SizedBox(width: 4)],
        Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: fg))),
      ]),
    );
  }
}

class _TextAction extends StatelessWidget {
  const _TextAction({super.key, required this.label, required this.onTap, required this.color, this.icon});

  final String label;
  final VoidCallback? onTap;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(HallyRadius.sm),
      child: SizedBox(
        height: 44,
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          if (icon != null) ...[Icon(icon, size: 13, color: color), const SizedBox(width: 3)],
          Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: color))),
        ]),
      ),
    );
  }
}

/// Hally's own suggestion. "Kabul et" approves it as it is (same call and Idempotency-Key as the review screen);
/// one with missing information gets "Tamamla" and opens the review instead, so no date or time is ever made up.
class _ProposalCard extends ConsumerStatefulWidget {
  const _ProposalCard({super.key, required this.familyId, required this.proposal});

  final String familyId;
  final Proposal proposal;

  @override
  ConsumerState<_ProposalCard> createState() => _ProposalCardState();
}

class _ProposalCardState extends ConsumerState<_ProposalCard> {
  bool _busy = false;

  void _openReview() {
    ref.read(lastCaptureProvider.notifier).state = null;
    context.push('/capture/review');
  }

  Future<void> _decide(bool approve) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final p = widget.proposal;
    setState(() => _busy = true);
    try {
      final repo = ref.read(captureRepositoryProvider);
      if (approve) {
        await repo.approve(widget.familyId, p.id, const ProposalEdits());
        ref.read(analyticsProvider).track(AnalyticsEvent.proposalApproved, {'count': 1, 'edited': false});
        HallyHaptics.done();
        messenger.showSnackBar(SnackBar(content: Text(l10n.shelfAccepted(p.payload.title))));
      } else {
        await repo.reject(widget.familyId, p.id);
        ref.read(analyticsProvider).track(AnalyticsEvent.proposalRejected);
      }
      ref.invalidate(todayProvider(widget.familyId));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final p = widget.proposal;
    final (icon, source) = shelfSource(l10n, p.source);
    final ago = shelfAgo(l10n, context, p.createdAt);
    final missing = p.payload.needsInfo.contains('date') || (p.isEvent && p.payload.date == null);
    return _ShelfCard(
      sourceIcon: icon,
      sourceLabel: ago.isEmpty ? source : '$source · $ago',
      kind: p.isEvent ? l10n.shelfKindEvent : l10n.shelfKindTask,
      kindColor: p.isEvent ? HallyModule.calendar : HallyModule.tasks,
      title: p.payload.title,
      when: _when(context, p.payload),
      missing: missing ? l10n.shelfMissingDate : null,
      primary: missing ? l10n.shelfComplete : l10n.shelfAccept,
      primaryKey: Key('today.shelf.${p.id}.accept'),
      onPrimary: missing ? _openReview : () => _decide(true),
      secondary: l10n.shelfEdit,
      secondaryIcon: HallyIcons.pencilSimple,
      secondaryKey: Key('today.shelf.${p.id}.edit'),
      onSecondary: _openReview,
      skip: l10n.shelfSkip,
      skipKey: Key('today.shelf.${p.id}.skip'),
      onSkip: () => _decide(false),
      busy: _busy,
    );
  }

  String? _when(BuildContext context, ProposalPayload pl) {
    final date = pl.date == null ? null : DateTime.tryParse(pl.date!);
    if (date == null) return null;
    final locale = Localizations.localeOf(context).toLanguageTag();
    final day = DateFormat('EEEE', locale).format(date);
    return pl.time == null ? day : '$day ${pl.time}';
  }
}

class _AskCard extends ConsumerStatefulWidget {
  const _AskCard({super.key, required this.familyId, required this.ask});

  final String familyId;
  final ChildAskItem ask;

  @override
  ConsumerState<_AskCard> createState() => _AskCardState();
}

class _AskCardState extends ConsumerState<_AskCard> {
  bool _busy = false;

  Future<void> _answer(bool yes) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final a = widget.ask;
    setState(() => _busy = true);
    try {
      await ref.read(asksRepositoryProvider).answer(widget.familyId, a.id, yes: yes);
      messenger.showSnackBar(SnackBar(content: Text(yes ? l10n.askAnsweredYes(a.childName) : l10n.askAnsweredNo(a.childName))));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
    } finally {
      ref.invalidate(familyAsksProvider(widget.familyId));
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final a = widget.ask;
    final ago = shelfAgo(l10n, context, a.createdAt);
    return _ShelfCard(
      sourceIcon: HallyIcons.handHeart,
      sourceLabel: ago.isEmpty ? a.childName : '${a.childName} · $ago',
      kind: l10n.shelfKindAsk,
      kindColor: HallyModule.kids,
      title: '${a.emoji} ${a.title}${a.detail == null ? '' : ' · ${a.detail}'}',
      primary: l10n.askYes,
      primaryKey: Key('today.shelf.${a.id}.accept'),
      onPrimary: () => _answer(true),
      // A note goes with the answer on the requests screen.
      secondary: l10n.shelfNote,
      secondaryIcon: HallyIcons.chatText,
      secondaryKey: Key('today.shelf.${a.id}.edit'),
      onSecondary: () => context.push('/asks?familyId=${widget.familyId}'),
      skip: l10n.askNo,
      skipKey: Key('today.shelf.${a.id}.skip'),
      onSkip: () => _answer(false),
      busy: _busy,
    );
  }
}

class _ClaimCard extends ConsumerStatefulWidget {
  const _ClaimCard({super.key, required this.familyId, required this.claim});

  final String familyId;
  final ChildClaim claim;

  @override
  ConsumerState<_ClaimCard> createState() => _ClaimCardState();
}

class _ClaimCardState extends ConsumerState<_ClaimCard> {
  bool _busy = false;

  Future<void> _decide(bool approve) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final c = widget.claim;
    setState(() => _busy = true);
    try {
      await ref.read(childModeRepositoryProvider).decide(widget.familyId, c.id, approve: approve);
      if (approve) {
        HallyHaptics.done();
        messenger.showSnackBar(SnackBar(content: Text(l10n.claimApproved(c.childName))));
      }
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
    } finally {
      ref.invalidate(childClaimsProvider(widget.familyId));
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = widget.claim;
    final ago = shelfAgo(l10n, context, c.at);
    return _ShelfCard(
      sourceIcon: HallyIcons.sparkle,
      sourceLabel: ago.isEmpty ? c.childName : '${c.childName} · $ago',
      kind: l10n.shelfKindClaim(c.cherries),
      kindColor: HallyModule.rewards,
      title: l10n.claimLine(c.childName, c.title),
      primary: l10n.claimApprove,
      primaryKey: Key('today.shelf.${c.id}.accept'),
      onPrimary: () => _decide(true),
      skip: l10n.claimReject,
      skipKey: Key('today.shelf.${c.id}.skip'),
      onSkip: () => _decide(false),
      busy: _busy,
    );
  }
}

class _ChangeCard extends ConsumerStatefulWidget {
  const _ChangeCard({super.key, required this.familyId, required this.change});

  final String familyId;
  final PendingChange change;

  @override
  ConsumerState<_ChangeCard> createState() => _ChangeCardState();
}

class _ChangeCardState extends ConsumerState<_ChangeCard> {
  bool _busy = false;

  Future<void> _decide(bool approve) async {
    setState(() => _busy = true);
    try {
      await decidePendingChange(context, ref, widget.familyId, widget.change, approve);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = widget.change;
    final ago = shelfAgo(l10n, context, c.createdAt);
    return _ShelfCard(
      sourceIcon: HallyIcons.handHeart,
      sourceLabel: ago.isEmpty ? c.requestedByName : '${c.requestedByName} · $ago',
      kind: changeKindLabel(l10n, c),
      kindColor: HallyModule.duties,
      title: c.childName == null ? c.title : '${c.title} · ${c.childName}',
      primary: l10n.changeApprove,
      primaryKey: Key('today.shelf.${c.id}.accept'),
      onPrimary: () => _decide(true),
      skip: l10n.changeReject,
      skipKey: Key('today.shelf.${c.id}.skip'),
      onSkip: () => _decide(false),
      busy: _busy,
    );
  }
}
