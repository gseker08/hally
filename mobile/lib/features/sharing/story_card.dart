import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/design/brand.dart';
import '../../core/text/locale_case.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart' show HallyScene;
import '../../l10n/gen/app_localizations.dart';
import 'package:hally/core/design/icons.dart';

/// The family's week as the server counts it (GET weekly-summary). Child names come only when asked for.
class WeeklySummary {
  const WeeklySummary({
    required this.weekStart,
    required this.weekEnd,
    required this.tasksCompleted,
    required this.eventsCount,
    required this.aiApproved,
    required this.helperCompleted,
    required this.adults,
    required this.children,
    this.bestDay,
    this.topKind,
  });

  factory WeeklySummary.fromJson(Map<String, dynamic> j) => WeeklySummary(
        weekStart: DateTime.parse(j['weekStart'] as String),
        weekEnd: DateTime.parse(j['weekEnd'] as String),
        tasksCompleted: j['tasksCompleted'] as int,
        eventsCount: j['eventsCount'] as int,
        aiApproved: j['aiActionsApproved'] as int? ?? 0,
        helperCompleted: j['helperCompleted'] as int? ?? 0,
        adults: [for (final a in j['adults'] as List) ((a as Map)['firstName'] as String, a['completed'] as int)],
        children: [for (final c in j['children'] as List? ?? const []) ((c as Map)['firstName'] as String, c['items'] as int)],
        bestDay: j['bestDay'] == null ? null : DateTime.parse(j['bestDay'] as String),
        topKind: j['topKind'] as String?,
      );

  final DateTime weekStart;
  final DateTime weekEnd;
  final int tasksCompleted;
  final int eventsCount;
  final int aiApproved;
  final int helperCompleted;
  final List<(String, int)> adults;
  final List<(String, int)> children;

  /// The day with the most finished tasks; null on an empty week.
  final DateTime? bestDay;

  /// What the family did most: Tasks, Shopping or Events; null on an empty week.
  final String? topKind;
}

/// One of the celebration's micro stats: an icon, a big word and a small label.
typedef WeeklyStat = ({IconData icon, String value, String label, String key});

/// Up to three facts the week really holds (no comparisons, no per-person ranking): the best day, what was done
/// most, and what Hally wrote down (or the events when Hally wrote nothing).
List<WeeklyStat> weeklyStats(AppLocalizations l10n, String locale, WeeklySummary s) => [
      if (s.bestDay case final d?) (icon: HallyIcons.star, value: DateFormat('EEEE', locale).format(d), label: l10n.weeklyBestDay, key: 'bestDay'),
      if (s.topKind case final k?)
        (
          icon: switch (k) { 'Shopping' => HallyIcons.shoppingCart, 'Events' => HallyIcons.calendarBlank, _ => HallyIcons.listChecks },
          value: switch (k) { 'Shopping' => l10n.weeklyKindShopping, 'Events' => l10n.weeklyKindEvents, _ => l10n.weeklyKindTasks },
          label: l10n.weeklyTopKind,
          key: 'topKind',
        ),
      if (s.aiApproved > 0)
        (icon: HallyIcons.sparkle, value: l10n.weeklyHallyCount(s.aiApproved), label: l10n.weeklyHallyWrote, key: 'hally')
      else if (s.eventsCount > 0)
        (icon: HallyIcons.calendarBlank, value: l10n.weeklyEventsCount(s.eventsCount), label: l10n.weeklyInCalendar, key: 'events'),
    ];

/// "Ayşe, Mert ve Ela".
String weeklyNames(AppLocalizations l10n, List<String> names) => switch (names.length) {
      0 => '',
      1 => names.first,
      _ => '${names.sublist(0, names.length - 1).join(', ')} ${l10n.weeklyAnd} ${names.last}',
    };

/// Colours of the story card. [StoryPalette.current] is the one the app uses.
class StoryPalette {
  const StoryPalette({
    required this.background,
    required this.fg,
    required this.tile,
    required this.pillBg,
    required this.pillFg,
    required this.mark,
    required this.ring,
    this.body,
    this.number = HallyColors.cherryStrong,
  });

  /// The big number.
  final Color number;

  final List<Color> background;
  final Color fg;
  final Color tile;
  final Color pillBg;
  final Color pillFg;
  final HallyMarkColors mark;

  /// Border around the initials, matching the background so they read as cut-outs.
  final Color ring;

  /// Secondary text (the Today prompt body); defaults to [fg].
  final Color? body;

  /// The first version: deep cherry with white text.
  static const deep = StoryPalette(
    background: [Color(0xFFC26A7F), HallyColors.cherry, Color(0xFF7E3448)],
    fg: Colors.white,
    tile: Color(0x29FFFFFF),
    pillBg: Colors.white,
    pillFg: HallyColors.cherryStrong,
    mark: HallyMarkColors.onBrand,
    ring: HallyColors.cherry,
  );

  /// Lighter cherry, still white text.
  static const soft = StoryPalette(
    background: [Color(0xFFE29AAB), Color(0xFFD27E93), Color(0xFFC26A7F)],
    fg: Colors.white,
    tile: Color(0x33FFFFFF),
    pillBg: Colors.white,
    pillFg: HallyColors.cherryStrong,
    mark: HallyMarkColors.onBrand,
    ring: Color(0xFFD27E93),
  );

  /// Powder pink with deep cherry text.
  static const powder = StoryPalette(
    background: [Color(0xFFFBEFF1), Color(0xFFF3DCE2), Color(0xFFEBC6D0)],
    fg: HallyColors.cherryStrong,
    tile: Color(0xB3FFFFFF),
    pillBg: HallyColors.cherryStrong,
    pillFg: Colors.white,
    mark: HallyMarkColors.onLight,
    ring: Color(0xFFF3DCE2),
    body: HallyColors.ink,
  );

  /// The app's cream canvas with cherry accents.
  static const cream = StoryPalette(
    background: [Color(0xFFFBF8F3), HallyColors.canvasSoft, Color(0xFFF1EADF)],
    fg: HallyColors.ink,
    tile: Colors.white,
    pillBg: HallyColors.cherry,
    pillFg: Colors.white,
    mark: HallyMarkColors.onLight,
    ring: HallyColors.canvasSoft,
  );

  static StoryPalette current = cream;
}

enum StoryFormat {
  /// 9:16, for Instagram/WhatsApp stories.
  story(Size(360, 640)),

  /// 4:5, for a post or a chat.
  post(Size(360, 450));

  const StoryFormat(this.size);

  /// Logical size; exported at 3x (1080 wide).
  final Size size;
}

/// The shareable week, drawn by the app so every language renders (and the same picture lands in WhatsApp): cream
/// paper with a few confetti dots, the cherry pair, the big number, up to three micro stats and the signature.
/// Never a comparison or a ranking: only what the family did together.
class WeeklyStoryCard extends StatelessWidget {
  const WeeklyStoryCard({super.key, required this.summary, required this.familyName, this.format = StoryFormat.story, this.streakDays, this.palette});

  /// Defaults to [StoryPalette.current].
  final StoryPalette? palette;

  final WeeklySummary summary;
  final String familyName;
  final StoryFormat format;

  /// "12 gün aile serisi!" badge; null (or under 3) hides it.
  final int? streakDays;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final s = summary;
    final story = format == StoryFormat.story;
    final range = '${DateFormat('d MMM', locale).format(s.weekStart)} – ${DateFormat('d MMM', locale).format(s.weekEnd)}';
    final pal = palette ?? StoryPalette.current;
    final ink = pal.fg;
    final accent = pal.number;
    final quiet = s.tasksCompleted == 0;
    final stats = weeklyStats(l10n, locale, s);
    final people = [for (final a in s.adults) a.$1, for (final c in s.children) c.$1].where((n) => n.isNotEmpty).take(5).toList();

    // The card is an image: the phone's text size and theme must not change it.
    return MediaQuery.withNoTextScaling(
      child: Theme(
        data: Theme.of(context).copyWith(brightness: Brightness.light),
        child: DefaultTextStyle(
          style: TextStyle(fontFamily: HallyFonts.body, color: pal.fg, decoration: TextDecoration.none),
          child: SizedBox.fromSize(
            size: format.size,
            child: ClipRect(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: pal.background, stops: const [0, 0.5, 1]),
                ),
                child: Stack(
                  children: [
                    if (!quiet) Positioned.fill(child: CustomPaint(painter: _ConfettiDots(seed: s.weekStart.day))),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(22, 22, 22, 20),
                      child: Column(
                        children: [
                          Row(children: [
                            const HallyWordmark(height: 20),
                            const Spacer(),
                            Text(range, style: TextStyle(color: ink.withValues(alpha: 0.75), fontSize: 12.5, fontWeight: FontWeight.w600)),
                          ]),
                          const SizedBox(height: 4),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: Text(l10n.storyFamilyWeek(familyName),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: ink.withValues(alpha: 0.85), fontSize: 12.5, fontWeight: FontWeight.w600)),
                          ),
                          if (streakDays case final n? when n >= 3) ...[
                            const SizedBox(height: 10),
                            Container(
                              key: const Key('story.streak'),
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                              decoration: BoxDecoration(color: HallyColors.butterPastel, borderRadius: BorderRadius.circular(16)),
                              child: Row(mainAxisSize: MainAxisSize.min, children: [
                                const Icon(HallyIcons.fire, size: 16, color: Color(0xFFC2410C)),
                                const SizedBox(width: 5),
                                Flexible(
                                  child: Text(l10n.storyStreak(n),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(color: Color(0xFF6B3A00), fontWeight: FontWeight.w700, fontSize: 13)),
                                ),
                              ]),
                            ),
                          ],
                          // Long languages or big numbers shrink the middle instead of overflowing the card.
                          Expanded(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: SizedBox(
                                width: format.size.width - 44,
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Image.asset((quiet ? HallyScene.rest : HallyScene.party).asset, height: story ? 170 : 128, fit: BoxFit.contain),
                                    const SizedBox(height: 6),
                                    if (quiet) ...[
                                      Text(l10n.weeklyQuiet,
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                              fontFamily: HallyFonts.display, fontWeight: FontWeight.w800, fontSize: 30, height: 1.1, color: ink)),
                                      const SizedBox(height: 6),
                                      Text(l10n.weeklyQuietBody,
                                          textAlign: TextAlign.center, style: TextStyle(color: ink.withValues(alpha: 0.8), fontSize: 14)),
                                    ] else ...[
                                      Text(upperCaseFor(l10n.weeklyTogether, Localizations.localeOf(context)),
                                          style: TextStyle(
                                              color: ink.withValues(alpha: 0.85), fontSize: 12.5, fontWeight: FontWeight.w800, letterSpacing: 1.6)),
                                      Text('${s.tasksCompleted}',
                                          key: const Key('story.number'),
                                          style: TextStyle(
                                              fontFamily: HallyFonts.display,
                                              fontWeight: FontWeight.w800,
                                              fontSize: story ? 92 : 78,
                                              height: 1.0,
                                              color: accent)),
                                      Text(l10n.weeklyDoneWe(s.tasksCompleted),
                                          style: TextStyle(fontFamily: HallyFonts.display, fontWeight: FontWeight.w800, fontSize: 22, color: ink)),
                                      if (people.isNotEmpty) ...[
                                        const SizedBox(height: 4),
                                        Text(weeklyNames(l10n, people),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(color: ink.withValues(alpha: 0.75), fontSize: 13)),
                                      ],
                                    ],
                                    if (stats.isNotEmpty) ...[
                                      SizedBox(height: story ? 18 : 12),
                                      Row(children: [
                                        for (final (i, st) in stats.indexed) ...[
                                          if (i > 0) const SizedBox(width: 8),
                                          Expanded(
                                            child: Container(
                                              padding: const EdgeInsets.fromLTRB(10, 9, 8, 9),
                                              decoration: BoxDecoration(color: pal.tile, borderRadius: BorderRadius.circular(14)),
                                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                                Text(st.value,
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                        fontFamily: HallyFonts.display, fontWeight: FontWeight.w800, fontSize: 14, color: ink)),
                                                Text(st.label,
                                                    maxLines: 2, style: TextStyle(color: ink.withValues(alpha: 0.85), fontSize: 11.5, height: 1.2)),
                                              ]),
                                            ),
                                          ),
                                        ],
                                      ]),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(l10n.weeklyCardSignature,
                              style: TextStyle(color: ink.withValues(alpha: 0.75), fontSize: 12.5, fontWeight: FontWeight.w700)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A few still confetti dashes for the shared card (the screen has the moving ones). Same pattern for the same week.
class _ConfettiDots extends CustomPainter {
  _ConfettiDots({required this.seed});

  final int seed;

  static const _colors = [HallyColors.cherry, HallyColors.sage, HallyColors.butter, HallyColors.lavender, HallyColors.apricot];

  @override
  void paint(Canvas canvas, Size size) {
    final r = math.Random(seed);
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 3;
    for (var i = 0; i < 26; i++) {
      // Keep the middle (number and stats) clear: dashes live near the edges and the top.
      final x = r.nextDouble() * size.width;
      final y = r.nextDouble() * size.height * 0.55;
      if (x > size.width * 0.18 && x < size.width * 0.82 && y > size.height * 0.2) continue;
      if (y < size.height * 0.1 && x < size.width * 0.62) continue; // the wordmark and the family line
      paint.color = _colors[i % _colors.length].withValues(alpha: 0.75);
      final a = r.nextDouble() * math.pi;
      final d = Offset(math.cos(a), math.sin(a)) * 4.5;
      canvas.drawLine(Offset(x, y) - d, Offset(x, y) + d, paint);
    }
  }

  @override
  bool shouldRepaint(_ConfettiDots old) => old.seed != seed;
}
