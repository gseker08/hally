import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/analytics/analytics.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/config/app_config.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../family/family_repository.dart' show isCaregiverProvider;
import 'sharing_repository.dart';
import 'story_card.dart';
import '../referral/referral.dart' show ReferralCard;
import '../streak/streak.dart' show streakProvider;
import 'package:hally/core/design/icons.dart';

typedef _CardArgs = (String familyId, int offset, bool includeChildNames);

final weeklySummaryProvider = FutureProvider.autoDispose.family<WeeklySummary, _CardArgs>(
    (ref, a) => ref.watch(sharingRepositoryProvider).weeklySummary(a.$1, offset: a.$2, includeChildNames: a.$3));

/// "Haftanın özeti": the family's week as a story card (9:16) or a post (4:5), ready to share.
class WeeklyCardScreen extends ConsumerStatefulWidget {
  const WeeklyCardScreen({super.key, this.initialOffset = 0});

  /// 0 = this week, -1 = last week (the Monday-morning prompt opens last week).
  final int initialOffset;

  @override
  ConsumerState<WeeklyCardScreen> createState() => _WeeklyCardScreenState();
}

class _WeeklyCardScreenState extends ConsumerState<WeeklyCardScreen> {
  late int _offset = widget.initialOffset;
  bool _children = false;
  StoryFormat _format = StoryFormat.story;
  bool _sharing = false;
  final _card = GlobalKey();

  Future<void> _share(WeeklySummary summary) async {
    final l10n = AppLocalizations.of(context);
    final boundary = _card.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return;
    setState(() => _sharing = true);
    try {
      final image = await boundary.toImage(pixelRatio: 1080 / _format.size.width);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      if (png == null) return;
      ref.read(analyticsProvider).track(AnalyticsEvent.summaryCardShared, {'offset': _offset, 'children': _children, 'format': _format.name});
      await SharePlus.instance.share(ShareParams(
        files: [XFile.fromData(png.buffer.asUint8List(), mimeType: 'image/png', name: 'hally-hafta.png')],
        text: l10n.storyShareText(AppConfig.siteUrl),
      ));
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final family = ref.watch(meProvider).valueOrNull?.primaryFamily;
    if (family == null) return const Scaffold(body: HallyLoading());
    final args = (family.id, _offset, _children);
    final summary = ref.watch(weeklySummaryProvider(args));

    return Scaffold(
      appBar: AppBar(title: Text(l10n.weeklyCardTitle)),
      body: HallyPage(
        bottom: FilledButton.icon(
          key: const Key('weekly.share'),
          onPressed: summary.valueOrNull == null || _sharing ? null : () => _share(summary.value!),
          icon: const Icon(HallyIcons.export),
          label: Text(l10n.weeklyCardShare),
        ),
        children: [
          SegmentedButton<int>(
            segments: [
              ButtonSegment(value: 0, label: Text(l10n.weeklyThisWeek)),
              ButtonSegment(value: -1, label: Text(l10n.weeklyLastWeek)),
            ],
            selected: {_offset},
            onSelectionChanged: (s) => setState(() => _offset = s.first),
          ),
          const SizedBox(height: HallySpace.sm),
          Wrap(
            spacing: HallySpace.sm,
            children: [
              ChoiceChip(
                key: const Key('weekly.format.story'),
                label: Text(l10n.storyFormatStory),
                selected: _format == StoryFormat.story,
                onSelected: (_) => setState(() => _format = StoryFormat.story),
              ),
              ChoiceChip(
                key: const Key('weekly.format.post'),
                label: Text(l10n.storyFormatPost),
                selected: _format == StoryFormat.post,
                onSelected: (_) => setState(() => _format = StoryFormat.post),
              ),
            ],
          ),
          SwitchListTile(
            key: const Key('weekly.children'),
            contentPadding: EdgeInsets.zero,
            value: _children,
            title: Text(l10n.weeklyShowChildren),
            subtitle: Text(l10n.weeklyShowChildrenBody),
            onChanged: (v) => setState(() => _children = v),
          ),
          const SizedBox(height: HallySpace.sm),
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 340),
              child: AspectRatio(
                aspectRatio: _format.size.aspectRatio,
                child: summary.when(
                  loading: () => const HallyLoading(),
                  error: (_, __) => HallyErrorState(onRetry: () => ref.invalidate(weeklySummaryProvider(args))),
                  data: (s) => ClipRRect(
                    borderRadius: BorderRadius.circular(HallyRadius.lg),
                    child: FittedBox(
                    child: RepaintBoundary(
                      key: _card,
                      child: WeeklyStoryCard(
                        key: const Key('weekly.image'),
                        summary: s,
                        familyName: family.name,
                        format: _format,
                        // The streak is "now": it belongs on this week's card only.
                        streakDays: _offset == 0 ? ref.watch(streakProvider(family.id)).valueOrNull?.days : null,
                      ),
                    ),
                  ),
                  ),
                ),
              ),
            ),
          ),
          // A shared week is when friends ask "what is this app?": offer the invite right under it.
          if (!ref.watch(isCaregiverProvider)) ...[
            const SizedBox(height: HallySpace.md),
            const ReferralCard(),
          ],
        ],
      ),
    );
  }
}

/// Weeks whose prompt was closed on this phone (by week start), so it does not come back until the next week.
final _promptClosedProvider = StateProvider<Set<String>>((ref) => const {});

/// On Today, Sunday from 17:00 and Monday morning: "Haftanızın kartı hazır" with a link to the story card.
/// Only for parents and only after a week with a few things done, so it is a moment worth sharing.
class WeeklyStoryPrompt extends ConsumerWidget {
  const WeeklyStoryPrompt({super.key, required this.familyId, this.now});

  final String familyId;

  /// For tests; defaults to the clock.
  final DateTime? now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(isCaregiverProvider)) return const SizedBox.shrink();
    final t = now ?? DateTime.now();
    final offset = switch (t.weekday) {
      DateTime.sunday when t.hour >= 17 => 0,
      DateTime.monday when t.hour < 12 => -1,
      _ => null,
    };
    if (offset == null) return const SizedBox.shrink();
    final s = ref.watch(weeklySummaryProvider((familyId, offset, false))).valueOrNull;
    if (s == null || s.tasksCompleted < 3) return const SizedBox.shrink();
    final week = s.weekStart.toIso8601String();
    if (ref.watch(_promptClosedProvider).contains(week)) return const SizedBox.shrink();

    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final pal = StoryPalette.current;
    return Padding(
      padding: const EdgeInsets.only(bottom: HallySpace.md),
      child: HallyPressable(
        key: const Key('today.weeklyStory'),
        onTap: () => context.push('/weekly-card?offset=$offset'),
        child: Container(
          padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.md, HallySpace.xs, HallySpace.md),
          decoration: BoxDecoration(
            gradient: LinearGradient(colors: pal.background),
            borderRadius: BorderRadius.circular(HallyRadius.lg),
            boxShadow: HallyShadows.soft(b),
          ),
          child: Row(
            children: [
              HallyMark(size: 40, colors: pal.mark),
              const SizedBox(width: HallySpace.sm + 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l10n.weeklyPromptTitle, style: theme.textTheme.titleMedium?.copyWith(color: pal.fg, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text(l10n.weeklyPromptBody(s.tasksCompleted), style: theme.textTheme.bodySmall?.copyWith(color: pal.body ?? pal.fg.withValues(alpha: 0.92))),
                    const SizedBox(height: HallySpace.sm),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(color: pal.pillBg, borderRadius: BorderRadius.circular(HallyRadius.pill)),
                      child: Text(l10n.weeklyPromptAction,
                          style: theme.textTheme.labelLarge?.copyWith(color: pal.pillFg, fontWeight: FontWeight.w700)),
                    ),
                  ],
                ),
              ),
              IconButton(
                key: const Key('today.weeklyStory.close'),
                tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                icon: Icon(HallyIcons.x, color: pal.fg),
                onPressed: () => ref.read(_promptClosedProvider.notifier).update((w) => {...w, week}),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Active helper links with a revoke button.
class ShareLinksScreen extends ConsumerWidget {
  const ShareLinksScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final familyId = ref.watch(meProvider).valueOrNull?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());
    final links = ref.watch(activeLinksProvider(familyId));
    return Scaffold(
      appBar: AppBar(title: Text(l10n.helperLinksTitle)),
      body: links.when(
        loading: () => const HallyLoading(),
        error: (_, __) => HallyErrorState(onRetry: () => ref.invalidate(activeLinksProvider(familyId))),
        data: (items) => items.isEmpty
            ? HallyEmptyState(icon: HallyIcons.linkBreak, title: l10n.helperLinksEmpty, body: l10n.helperLinksEmptyBody)
            : ListView(
                padding: const EdgeInsets.all(HallySpace.md),
                children: [
                  for (final l in items)
                    Card(
                      child: ListTile(
                        leading: HallyIconBadge(icon: l.kind == 'Day' ? HallyIcons.calendarBlank : HallyIcons.checkCircle, color: HallyColors.mint),
                        title: Text(l.kind == 'Day' ? l10n.helperLinkDay(l.date ?? '') : l10n.helperLinkTask),
                        subtitle: Text(l10n.helperLinkOpened(l.openCount)),
                        trailing: TextButton(
                          key: Key('link.${l.id}.revoke'),
                          onPressed: () async {
                            await ref.read(sharingRepositoryProvider).revoke(familyId, l.id);
                            ref.invalidate(activeLinksProvider(familyId));
                          },
                          child: Text(l10n.helperLinkRevoke),
                        ),
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}
