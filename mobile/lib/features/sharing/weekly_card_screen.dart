import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/analytics/analytics.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/config/app_config.dart';
import '../../core/design/celebrate.dart';
import '../../core/text/locale_case.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../family/family_repository.dart' show isCaregiverProvider;
import 'sharing_repository.dart';
import 'story_card.dart';
import '../billing/billing_repository.dart' show planLimitsProvider;
import '../referral/referral.dart' show ReferralCard;
import '../streak/streak.dart' show streakProvider;
import 'package:hally/core/design/icons.dart';

typedef _CardArgs = (String familyId, int offset, bool includeChildNames);

final weeklySummaryProvider = FutureProvider.autoDispose.family<WeeklySummary, _CardArgs>(
    (ref, a) => ref.watch(sharingRepositoryProvider).weeklySummary(a.$1, offset: a.$2, includeChildNames: a.$3));

/// Remembers the last week whose confetti played on this phone, so the celebration happens once per week.
abstract interface class CelebratedWeekStore {
  Future<String?> read();
  Future<void> write(String weekStart);
}

class SecureCelebratedWeekStore implements CelebratedWeekStore {
  static const _key = 'weekly.celebrated';
  final _storage = const FlutterSecureStorage();

  @override
  Future<String?> read() async {
    try {
      return await _storage.read(key: _key);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(String weekStart) async {
    try {
      await _storage.write(key: _key, value: weekStart);
    } catch (_) {
      // Not saved: at worst the confetti plays again next time.
    }
  }
}

final celebratedWeekStoreProvider = Provider<CelebratedWeekStore>((ref) => SecureCelebratedWeekStore());

/// "Haftanın özeti" as a celebration, not a report: the cherry pair, the big number of things done together, up to
/// three micro stats from the server, and one-tap sharing of the same picture. Opened from the Sunday notification
/// ([celebrate]) it throws confetti, once per week. Weeks go back up to 8.
class WeeklyCardScreen extends ConsumerStatefulWidget {
  const WeeklyCardScreen({super.key, this.initialOffset = 0, this.celebrate = false});

  /// 0 = this week, -1 = last week (the Monday-morning prompt opens last week).
  final int initialOffset;

  /// Opened from the weekly notification: confetti the first time for that week.
  final bool celebrate;

  @override
  ConsumerState<WeeklyCardScreen> createState() => _WeeklyCardScreenState();
}

class _WeeklyCardScreenState extends ConsumerState<WeeklyCardScreen> {
  late int _offset = widget.initialOffset.clamp(-8, 0);
  bool _children = false;
  StoryFormat _format = StoryFormat.post;
  bool _sharing = false;
  bool _celebrated = false;
  final _card = GlobalKey();

  Future<void> _maybeCelebrate(WeeklySummary s) async {
    if (!widget.celebrate || _celebrated || s.tasksCompleted == 0) return;
    _celebrated = true;
    final week = s.weekStart.toIso8601String().substring(0, 10);
    final store = ref.read(celebratedWeekStoreProvider);
    if (await store.read() == week || !mounted) return;
    await store.write(week);
    if (mounted) showConfetti(context);
  }

  Future<void> _share(WeeklySummary summary) async {
    final l10n = AppLocalizations.of(context);
    final boundary = _card.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return;
    setState(() => _sharing = true);
    try {
      final image = await boundary.toImage(pixelRatio: 1080 / _format.size.width);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      if (png == null || !mounted) return;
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
    final theme = Theme.of(context);
    final family = ref.watch(meProvider).value?.primaryFamily;
    if (family == null) return const Scaffold(body: HallyLoading());
    final args = (family.id, _offset, _children);
    final summary = ref.watch(weeklySummaryProvider(args));
    // Caregivers can see the week; sharing it is for parents.
    final canShare = !ref.watch(isCaregiverProvider);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final s = summary.value;
    if (s != null) WidgetsBinding.instance.addPostFrameCallback((_) => _maybeCelebrate(s));

    return Scaffold(
      appBar: AppBar(
        centerTitle: true,
        title: Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(
            key: const Key('weekly.prev'),
            tooltip: l10n.weeklyPrev,
            onPressed: _offset <= -8 ? null : () => setState(() => _offset--),
            icon: const Icon(HallyIcons.caretLeft, size: 20),
          ),
          Text(s == null ? l10n.weeklyCardTitle : _range(locale, s), key: const Key('weekly.range'), style: theme.textTheme.titleMedium),
          IconButton(
            key: const Key('weekly.next'),
            tooltip: l10n.weeklyNext,
            onPressed: _offset >= 0 ? null : () => setState(() => _offset++),
            icon: const Icon(HallyIcons.caretRight, size: 20),
          ),
        ]),
      ),
      body: summary.when(
        loading: () => const HallyLoading(),
        error: (e, _) => HallyErrorState(error: e, onRetry: () => ref.invalidate(weeklySummaryProvider(args))),
        data: (s) => HallyPage(
          bottom: canShare
              ? FilledButton.icon(
                  key: const Key('weekly.share'),
                  onPressed: _sharing ? null : () => _share(s),
                  icon: const Icon(HallyIcons.export),
                  label: Text(l10n.weeklyCardShare),
                )
              : null,
          children: [
            _Celebration(summary: s),
            if (weeklyStats(l10n, locale, s) case final stats when stats.isNotEmpty) ...[
              const SizedBox(height: HallySpace.lg),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (final (i, st) in stats.indexed) ...[
                  if (i > 0) const SizedBox(width: HallySpace.sm),
                  Expanded(child: _StatTile(stat: st)),
                ],
              ]),
            ],
            // Plus families also get the detailed weekly report (parents only); the notification lands here.
            if (canShare && (ref.watch(planLimitsProvider)?.weeklyReport ?? false))
              Center(
                child: TextButton.icon(
                  key: const Key('weekly.report'),
                  onPressed: () => context.push('/weekly-report?offset=$_offset'),
                  icon: const Icon(HallyIcons.chartBar, size: 18),
                  label: Text(l10n.reportTitle),
                ),
              ),
            if (canShare) ...[
              const SizedBox(height: HallySpace.md),
              Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.xs, HallySpace.md, HallySpace.md),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    SwitchListTile(
                      key: const Key('weekly.children'),
                      contentPadding: EdgeInsets.zero,
                      value: _children,
                      title: Text(l10n.weeklyShowChildren),
                      subtitle: Text(l10n.weeklyShowChildrenBody),
                      onChanged: (v) => setState(() => _children = v),
                    ),
                    SegmentedButton<StoryFormat>(
                      showSelectedIcon: false,
                      segments: [
                        ButtonSegment(value: StoryFormat.post, label: HallySegmentLabel(l10n.weeklyFormatPost, key: const Key('weekly.format.post'))),
                        ButtonSegment(value: StoryFormat.story, label: HallySegmentLabel(l10n.weeklyFormatStory, key: const Key('weekly.format.story'))),
                      ],
                      selected: {_format},
                      onSelectionChanged: (f) => setState(() => _format = f.first),
                    ),
                    const SizedBox(height: HallySpace.md),
                    // The picture that will be shared, small: what you see is what lands in the chat.
                    Center(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxHeight: _format == StoryFormat.story ? 360 : 290),
                        child: AspectRatio(
                          aspectRatio: _format.size.aspectRatio,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(HallyRadius.md),
                            child: FittedBox(
                              child: RepaintBoundary(
                                key: _card,
                                child: WeeklyStoryCard(
                                  key: const Key('weekly.image'),
                                  summary: s,
                                  familyName: family.name,
                                  format: _format,
                                  // The streak is "now": it belongs on this week's card only.
                                  streakDays: _offset == 0 ? ref.watch(streakProvider(family.id)).value?.days : null,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ]),
                ),
              ),
              // A shared week is when friends ask "what is this app?": offer the invite right under it.
              const SizedBox(height: HallySpace.md),
              const ReferralCard(),
            ],
          ],
        ),
      ),
    );
  }

  String _range(String locale, WeeklySummary s) {
    final day = DateFormat.MMMd(locale);
    // "14–20 Ara" where the day comes first; "Dec 14–Dec 20" and "12月14日–12月20日" where the month does.
    final short = s.weekStart.month == s.weekEnd.month && (day.pattern ?? '').startsWith('d');
    return '${short ? s.weekStart.day : day.format(s.weekStart)}–${day.format(s.weekEnd)}';
  }
}

/// The scene, "BU HAFTA BİRLİKTE", the big number and who was in it. A week with nothing finished gets the quiet
/// scene and no number: never a zero.
class _Celebration extends StatelessWidget {
  const _Celebration({required this.summary});

  final WeeklySummary summary;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final s = summary;
    final quiet = s.tasksCompleted == 0;
    final muted = theme.colorScheme.onSurfaceVariant;
    final names = [for (final a in s.adults) a.$1, for (final c in s.children) c.$1].where((n) => n.isNotEmpty).take(5).toList();
    return Column(children: [
      const SizedBox(height: HallySpace.sm),
      ClipRRect(
        borderRadius: BorderRadius.circular(HallyRadius.lg),
        child: HallyMascotScene(scene: quiet ? HallyScene.rest : HallyScene.party, size: 170, key: const Key('weekly.scene')),
      ),
      const SizedBox(height: HallySpace.md),
      if (quiet) ...[
        Text(l10n.weeklyQuiet, key: const Key('weekly.quiet'), textAlign: TextAlign.center, style: theme.textTheme.headlineMedium),
        const SizedBox(height: HallySpace.xs),
        Text(l10n.weeklyQuietBody, textAlign: TextAlign.center, style: theme.textTheme.bodyLarge?.copyWith(color: muted)),
      ] else ...[
        Text(upperCaseFor(l10n.weeklyTogether, Localizations.localeOf(context)),
            style: theme.textTheme.labelMedium?.copyWith(color: muted, letterSpacing: 1.8, fontWeight: FontWeight.w800)),
        Text('${s.tasksCompleted}',
            key: const Key('weekly.number'),
            style: TextStyle(
                fontFamily: HallyFonts.display, fontWeight: FontWeight.w800, fontSize: 96, height: 1.05, color: HallyColors.accent(HallyColors.cherry, b))),
        Text(l10n.weeklyDoneYou(s.tasksCompleted), style: theme.textTheme.headlineSmall),
        if (names.isNotEmpty) ...[
          const SizedBox(height: HallySpace.xs),
          Text(l10n.weeklyGreatWeek(weeklyNames(l10n, names)), textAlign: TextAlign.center, style: theme.textTheme.bodyMedium?.copyWith(color: muted)),
        ],
      ],
    ]);
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({required this.stat});

  final WeeklyStat stat;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      key: Key('weekly.stat.${stat.key}'),
      constraints: const BoxConstraints(minHeight: 116),
      padding: const EdgeInsets.all(HallySpace.sm + 4),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(HallyRadius.md),
        border: Border.all(color: theme.brightness == Brightness.dark ? HallyColors.lineDark : HallyColors.line),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        HallyIconBadge(icon: stat.icon, color: HallyColors.butter, size: 30),
        const SizedBox(height: HallySpace.sm),
        Text(stat.value, maxLines: 2, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
        Text(stat.label, maxLines: 2, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      ]),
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
    final s = ref.watch(weeklySummaryProvider((familyId, offset, false))).value;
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
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());
    final links = ref.watch(activeLinksProvider(familyId));
    return Scaffold(
      appBar: AppBar(title: Text(l10n.helperLinksTitle)),
      body: links.when(
        loading: () => const HallyLoading(),
        error: (e, _) => HallyErrorState(error: e, onRetry: () => ref.invalidate(activeLinksProvider(familyId))),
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
