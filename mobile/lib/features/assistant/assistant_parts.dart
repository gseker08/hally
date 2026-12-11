import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/analytics/analytics.dart';
import '../../core/api/api_error_text.dart';
import '../../core/auth/token_storage.dart';
import '../../core/design/icons.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../capture/capture_models.dart';
import '../capture/capture_repository.dart';
import '../family/children.dart';
import '../planning/planning_repository.dart';

/// "Cevapları sesli oku": Hally reads its own replies with the phone's voice. Off unless the parent turns it on; kept
/// next to the other app settings in the platform keystore.
class SpeakRepliesController extends Notifier<bool> {
  static const _key = 'hally.assistant.speakReplies';

  FlutterSecureStorage get _storage => ref.read(speakRepliesStorageProvider);

  @override
  bool build() {
    _load();
    return false;
  }

  Future<void> _load() async {
    try {
      if (await _storage.read(key: _key) == '1') state = true;
    } catch (_) {
      // Unreadable: stays off.
    }
  }

  Future<void> set(bool on) async {
    state = on;
    try {
      on ? await _storage.write(key: _key, value: '1') : await _storage.delete(key: _key);
    } catch (_) {}
  }
}

final speakRepliesStorageProvider = Provider<FlutterSecureStorage>((ref) => hallySecureStorage);
final speakRepliesProvider = NotifierProvider<SpeakRepliesController, bool>(SpeakRepliesController.new);

/// "Bugün kısaca" at the top of an empty chat: up to three lines from Today's data (no AI): what is next, how many
/// suggestions wait for a yes, and what is late. The speaker reads the full "Bugün ne var?" summary.
class TodayBriefCard extends ConsumerWidget {
  const TodayBriefCard({super.key, required this.familyId, required this.onSpeak, this.now});

  final String familyId;
  final VoidCallback onSpeak;
  final DateTime? now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final data = ref.watch(todayProvider(familyId)).valueOrNull;
    final names = {for (final c in watchPeople(ref, familyId)) c.id: c.firstName};
    final lines = data == null ? const <(IconData, Color, String)>[] : briefLines(l10n, context, data, names, now ?? DateTime.now());
    return Card(
      key: const Key('assistant.todayBrief'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.xs, HallySpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const HallyIconBadge(icon: HallyIcons.sun, color: HallyModule.assistant, size: 36),
                const SizedBox(width: HallySpace.sm),
                Expanded(child: Text(l10n.assistantTodayBrief, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800))),
                IconButton(
                  key: const Key('assistant.todayBrief.speak'),
                  tooltip: l10n.briefingStarter,
                  onPressed: onSpeak,
                  icon: Icon(HallyIcons.speakerHigh, color: HallyColors.readableOn(HallyModule.assistant, theme.brightness)),
                ),
              ],
            ),
            // Still loading or offline: the header alone (the speaker still works); no spinner in the chat.
            if (data != null)
              for (final (icon, color, text) in lines)
                Padding(
                  padding: const EdgeInsets.only(top: HallySpace.sm),
                  child: Row(
                    children: [
                      HallyIconBadge(icon: icon, color: color, size: 28),
                      const SizedBox(width: HallySpace.sm),
                      Expanded(child: Text(text, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600))),
                    ],
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

/// The card's lines: the next timed thing today, the suggestions waiting, the late tasks. "Bugün sakin" when empty.
@visibleForTesting
List<(IconData, Color, String)> briefLines(AppLocalizations l10n, BuildContext context, TodayData data, Map<String, String> names, DateTime now) {
  String who(List<String> ids) => ids.map((id) => names[id]).whereType<String>().join(', ');
  String clock(DateTime t) => DateFormat.Hm(Localizations.localeOf(context).toLanguageTag()).format(t);
  final upcoming = <(DateTime, String, List<String>, bool)>[
    for (final e in data.events)
      if (!e.allDay && e.startsAt.isAfter(now)) (e.startsAt, e.title, e.childIds, true),
    for (final t in data.dueToday)
      if (!t.allDay && t.dueAt != null && t.dueAt!.isAfter(now)) (t.dueAt!, t.title, t.childIds, false),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  final lines = <(IconData, Color, String)>[];
  if (upcoming.firstOrNull case final next?) {
    final names = who(next.$3);
    lines.add((
      next.$4 ? HallyIcons.calendarDots : HallyIcons.listChecks,
      next.$4 ? HallyModule.calendar : HallyModule.tasks,
      [clock(next.$1), next.$2, if (names.isNotEmpty) names].join(' · ').replaceFirst(' · ', ' '),
    ));
  }
  if (data.waiting.isNotEmpty) lines.add((HallyIcons.handHeart, HallyModule.kids, l10n.assistantBriefWaiting(data.waiting.length)));
  if (data.overdue.isNotEmpty) {
    lines.add((HallyIcons.warningCircle, HallyColors.apricot, l10n.assistantBriefLate(data.overdue.length, data.overdue.first.title)));
  }
  if (lines.isEmpty) lines.add((HallyIcons.smiley, HallyModule.assistant, l10n.assistantBriefCalm));
  return lines;
}

/// A suggestion Hally made in the chat, as the same card language as the review screen and the Today shelf:
/// "Kabul et" (or "Tamamla" when a date is missing, which opens the review), "Düzenle" and "Atla".
class ChatProposalCard extends ConsumerStatefulWidget {
  const ChatProposalCard({super.key, required this.familyId, required this.proposal});

  final String familyId;
  final Proposal proposal;

  @override
  ConsumerState<ChatProposalCard> createState() => _ChatProposalCardState();
}

enum _Outcome { none, added, skipped }

class _ChatProposalCardState extends ConsumerState<ChatProposalCard> {
  bool _busy = false;
  _Outcome _outcome = _Outcome.none;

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
      } else {
        await repo.reject(widget.familyId, p.id);
        ref.read(analyticsProvider).track(AnalyticsEvent.proposalRejected);
      }
      ref.invalidate(todayProvider(widget.familyId));
      if (mounted) setState(() => _outcome = approve ? _Outcome.added : _Outcome.skipped);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final p = widget.proposal;
    final missing = p.payload.needsInfo.contains('date') || (p.isEvent && p.payload.date == null);
    final color = p.isEvent ? HallyModule.calendar : HallyModule.tasks;
    final when = _when(context, p.payload);
    return Card(
      key: Key('assistant.proposal.${p.id}'),
      margin: const EdgeInsets.only(bottom: HallySpace.sm),
      child: Opacity(
        opacity: _outcome == _Outcome.skipped ? 0.62 : 1,
        child: Padding(
          padding: const EdgeInsets.all(HallySpace.md - 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  HallyIconBadge(icon: p.isEvent ? HallyIcons.calendarDots : HallyIcons.listChecks, color: color, size: 40),
                  const SizedBox(width: HallySpace.sm + 2),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        HallyPill(label: p.isEvent ? l10n.shelfKindEvent : l10n.shelfKindTask, color: color),
                        const SizedBox(height: 6),
                        Text(p.payload.title, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                        const SizedBox(height: 6),
                        if (missing)
                          HallyPill(label: l10n.shelfMissingDate, icon: HallyIcons.warningCircle, color: HallyColors.error)
                        else if (when != null)
                          HallyPill(label: when, icon: HallyIcons.clock, color: theme.colorScheme.onSurfaceVariant),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: HallySpace.sm + 4),
              if (_outcome != _Outcome.none)
                Container(
                  constraints: const BoxConstraints(minHeight: 40),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: HallyColors.softOf(HallyModule.tasks, b), borderRadius: BorderRadius.circular(HallyRadius.sm)),
                  child: Text(
                    _outcome == _Outcome.added ? l10n.shelfAccepted(p.payload.title) : l10n.assistantProposalSkipped,
                    key: Key('assistant.proposal.${p.id}.outcome'),
                    style: theme.textTheme.labelLarge?.copyWith(color: HallyColors.readableOn(HallyModule.tasks, b), fontWeight: FontWeight.w700),
                  ),
                )
              else ...[
                Row(
                  children: [
                    Expanded(
                      child: FilledButton(
                        key: Key('assistant.proposal.${p.id}.accept'),
                        style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                        onPressed: _busy ? null : (missing ? _openReview : () => _decide(true)),
                        child: Text(missing ? l10n.shelfComplete : l10n.shelfAccept),
                      ),
                    ),
                    const SizedBox(width: HallySpace.sm),
                    Expanded(
                      child: OutlinedButton(
                        key: Key('assistant.proposal.${p.id}.edit'),
                        style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                        onPressed: _busy ? null : _openReview,
                        child: Text(l10n.shelfEdit),
                      ),
                    ),
                  ],
                ),
                TextButton(
                  key: Key('assistant.proposal.${p.id}.skip'),
                  style: TextButton.styleFrom(minimumSize: const Size(0, 44), foregroundColor: theme.colorScheme.onSurfaceVariant),
                  onPressed: _busy ? null : () => _decide(false),
                  child: Text(l10n.shelfSkip),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  String? _when(BuildContext context, ProposalPayload pl) {
    final date = pl.date == null ? null : DateTime.tryParse(pl.date!);
    if (date == null) return null;
    final locale = Localizations.localeOf(context).toLanguageTag();
    final day = DateFormat.MMMEd(locale).format(date);
    return pl.time == null ? day : '$day ${pl.time}';
  }
}
