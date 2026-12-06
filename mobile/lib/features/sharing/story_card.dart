import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/design/brand.dart';
import '../../core/design/tokens.dart';
import '../../l10n/gen/app_localizations.dart';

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
      );

  final DateTime weekStart;
  final DateTime weekEnd;
  final int tasksCompleted;
  final int eventsCount;
  final int aiApproved;
  final int helperCompleted;
  final List<(String, int)> adults;
  final List<(String, int)> children;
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

/// The shareable "Ailemizin haftası" card: powder-pink gradient, the week's big number, who was in it and a few tiles,
/// signed "hally ile halledildi". Drawn by the app (not the server) so every language and script renders.
class WeeklyStoryCard extends StatelessWidget {
  const WeeklyStoryCard({super.key, required this.summary, required this.familyName, this.format = StoryFormat.story});

  final WeeklySummary summary;
  final String familyName;
  final StoryFormat format;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final s = summary;
    final story = format == StoryFormat.story;
    final range = '${DateFormat('d MMM', locale).format(s.weekStart)} – ${DateFormat('d MMM', locale).format(s.weekEnd)}';

    // Two busiest adults: "%52 / %48". Only when both did something, so it never shames anyone with 0.
    final sharing = [
      for (final a in s.adults)
        if (a.$2 > 0) a
    ];
    String? balance;
    if (sharing.length >= 2) {
      final total = sharing[0].$2 + sharing[1].$2;
      final first = (sharing[0].$2 * 100 / total).round();
      balance = '%$first / %${100 - first}';
    }
    final tiles = <(String, String)>[
      if (balance != null) (balance, l10n.storyBalance),
      if (s.eventsCount > 0) ('${s.eventsCount}', l10n.storyEvents),
      if (s.aiApproved > 0) ('${s.aiApproved}', l10n.storyHally),
      if (s.helperCompleted > 0) ('${s.helperCompleted}', l10n.storyHelper),
      for (final c in s.children.take(2)) ('${c.$2}', l10n.storyChildItems(c.$1)),
    ].take(4).toList();
    final people = [for (final a in s.adults) a.$1, for (final c in s.children) c.$1].where((n) => n.isNotEmpty).take(6).toList();
    // Powder pink with deep cherry text (chosen over deep cherry: lighter, still on brand).
    const ink = HallyColors.cherryStrong;

    // The card is an image: the phone's text size setting must not change its layout.
    return MediaQuery.withNoTextScaling(
      child: SizedBox.fromSize(
        size: format.size,
        child: ClipRect(
                    child: DecoratedBox(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFFFBEFF1), Color(0xFFF3DCE2), Color(0xFFEBC6D0)],
                stops: [0, 0.45, 1],
              ),
            ),
            child: Stack(
              children: [
                Positioned(
                  right: -40,
                  bottom: story ? 50 : 30,
                  child: Opacity(
                    opacity: 0.18,
                    child: Transform.rotate(angle: -math.pi / 14, child: const HallyMark(size: 220, colors: HallyMarkColors.onLight)),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 26, 24, 22),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const HallyMark(size: 22, colors: HallyMarkColors.onLight),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              l10n.storyFamilyWeek(familyName),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: ink, fontSize: 13, fontWeight: FontWeight.w700, letterSpacing: 0.6),
                            ),
                          ),
                        ],
                      ),
                      Padding(
                        padding: const EdgeInsets.only(left: 30, top: 2),
                        child: Text(range, style: TextStyle(color: ink.withValues(alpha: 0.8), fontSize: 12.5, fontWeight: FontWeight.w600)),
                      ),
                      SizedBox(height: story ? 34 : 18),
                      // Long languages or big numbers shrink the middle instead of overflowing the card.
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.topLeft,
                          child: SizedBox(
                            width: format.size.width - 48,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  s.tasksCompleted == 0 ? l10n.storyQuietTitle : l10n.storyTitle(s.tasksCompleted),
                                  style: TextStyle(
                                    fontFamily: HallyFonts.display,
                                    color: ink,
                                    fontWeight: FontWeight.w800,
                                    fontSize: story ? 46 : 38,
                                    height: 1.02,
                                    letterSpacing: -0.6,
                                  ),
                                ),
                                if (people.isNotEmpty) ...[
                                  SizedBox(height: story ? 22 : 14),
                                  _Initials(names: people),
                                ],
                                SizedBox(height: story ? 24 : 16),
                                if (tiles.isNotEmpty)
                                  Wrap(
                                    spacing: 10,
                                    runSpacing: 10,
                                    children: [
                                      for (final (value, label) in tiles)
                                        Container(
                                          width: (format.size.width - 48 - 10) / 2,
                                          padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
                                          decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(18)),
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text(value,
                                                  maxLines: 1,
                                                  style: const TextStyle(
                                                      fontFamily: HallyFonts.display, color: ink, fontWeight: FontWeight.w800, fontSize: 22)),
                                              Text(label,
                                                  maxLines: 2,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: TextStyle(color: ink.withValues(alpha: 0.9), fontSize: 12.5, height: 1.2)),
                                            ],
                                          ),
                                        ),
                                    ],
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: Text(l10n.storySignature,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: ink, fontSize: 13, fontWeight: FontWeight.w700)),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(color: ink, borderRadius: BorderRadius.circular(12)),
                            child: Text(l10n.storyDownload,
                                style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w800)),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Initials extends StatelessWidget {
  const _Initials({required this.names});

  final List<String> names;

  static const _colors = [HallyColors.cherryStrong, HallyColors.mist, HallyColors.sage, HallyColors.peach, HallyColors.lavender, HallyColors.butter];

  @override
  Widget build(BuildContext context) {
    const size = 40.0;
    return SizedBox(
      height: size,
      width: size + (names.length - 1) * (size - 10),
      child: Stack(
        children: [
          for (final (i, n) in names.indexed)
            Positioned(
              left: i * (size - 10),
              child: Container(
                width: size,
                height: size,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: _colors[i % _colors.length],
                  shape: BoxShape.circle,
                  border: Border.all(color: const Color(0xFFF3DCE2), width: 3),
                ),
                child: Text(n.characters.first.toUpperCase(), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 16)),
              ),
            ),
        ],
      ),
    );
  }
}
