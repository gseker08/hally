import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/design/icons.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';

/// One week of "Hafta hafta": a size comparison and two lines each about the baby and about the pregnant person.
/// General information from public health sources (NHS), shipped as one asset per language; it needs an expert's
/// review before launch and never replaces a doctor.
class PregnancyWeekContent {
  const PregnancyWeekContent({
    required this.week,
    required this.emoji,
    required this.size,
    required this.baby,
    required this.mother,
    this.lengthCm,
    this.weightG,
  });

  factory PregnancyWeekContent.fromJson(int week, Map<String, dynamic> j) => PregnancyWeekContent(
        week: week,
        emoji: j['emoji'] as String? ?? '',
        size: j['size'] as String? ?? '',
        lengthCm: (j['lengthCm'] as num?)?.toDouble(),
        weightG: (j['weightG'] as num?)?.toInt(),
        baby: [for (final b in (j['baby'] as List? ?? const [])) b as String],
        mother: [for (final m in (j['mother'] as List? ?? const [])) m as String],
      );

  final int week;
  final String emoji;

  /// "Yaklaşık bir mısır koçanı kadar".
  final String size;

  /// Average length (crown to rump until week 19, head to heel from week 20).
  final double? lengthCm;
  final int? weightG;
  final List<String> baby;
  final List<String> mother;
}

/// The languages the week cards are written in; anything else falls back to English.
const pregnancyWeekLanguages = {'tr', 'en', 'de', 'ja', 'ko', 'zh', 'pt', 'hi', 'id'};

/// Weeks 4–42 for a language code.
final pregnancyWeekContentProvider = FutureProvider.family<Map<int, PregnancyWeekContent>, String>((ref, lang) async {
  final code = pregnancyWeekLanguages.contains(lang) ? lang : 'en';
  final raw = jsonDecode(await rootBundle.loadString('assets/pregnancy/weeks_$code.json')) as Map<String, dynamic>;
  final weeks = raw['weeks'] as Map<String, dynamic>;
  return {for (final e in weeks.entries) int.parse(e.key): PregnancyWeekContent.fromJson(int.parse(e.key), e.value as Map<String, dynamic>)};
});

String _num(double v) => v < 10 ? v.toStringAsFixed(1).replaceAll('.0', '') : v.round().toString();

/// "Bu hafta bebeğinde" and "Bu hafta sende" for [week]. [carrierName] is set when someone else is reading
/// (their partner): the second part is then about them by name.
class PregnancyWeekCards extends ConsumerWidget {
  const PregnancyWeekCards({super.key, required this.week, this.carrierName, this.babyCount = 1});

  final int week;
  final String? carrierName;

  /// Twins and more: the size is per baby, with a note that each may be a little smaller.
  final int babyCount;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final lang = Localizations.localeOf(context).languageCode;
    final c = ref.watch(pregnancyWeekContentProvider(lang)).value?[week.clamp(4, 42)];
    if (c == null) return const SizedBox.shrink();
    final mute = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);

    Widget list(Key key, List<String> items, Color color, IconData icon) => Container(
          key: key,
          padding: const EdgeInsets.symmetric(horizontal: HallySpace.md, vertical: HallySpace.xs),
          decoration: BoxDecoration(color: HallyColors.softOf(color, b), borderRadius: BorderRadius.circular(HallyRadius.lg)),
          child: Column(children: [
            for (final (i, t) in items.indexed) ...[
              if (i > 0) Divider(height: 1, color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5)),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: HallySpace.sm + 2),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Padding(padding: const EdgeInsets.only(top: 2), child: Icon(icon, size: 18, color: HallyColors.readableOn(color, b))),
                  const SizedBox(width: HallySpace.sm + 2),
                  Expanded(child: Text(t, style: theme.textTheme.bodyMedium?.copyWith(height: 1.4))),
                ]),
              ),
            ],
          ]),
        );

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Card(
        key: const Key('pregnancyWeeks.size'),
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(HallySpace.md),
          child: Row(children: [
            Container(
              width: 60,
              height: 60,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: HallyColors.softOf(HallyColors.butter, b), borderRadius: BorderRadius.circular(HallyRadius.md + 4)),
              child: Text(c.emoji, style: const TextStyle(fontSize: 32, fontFamilyFallback: ['Noto Color Emoji'])),
            ),
            const SizedBox(width: HallySpace.md),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(c.size, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                if (c.lengthCm != null)
                  Text(
                      c.weightG == null ? l10n.pregnancyWeekLength(_num(c.lengthCm!)) : l10n.pregnancyWeekLengthWeight(_num(c.lengthCm!), c.weightG!),
                      style: mute),
                if (babyCount > 1) Text(l10n.pregnancyWeekMultipleNote, key: const Key('pregnancyWeeks.multipleNote'), style: mute),
              ]),
            ),
          ]),
        ),
      ),
      HallySectionHeader(title: l10n.pregnancyWeekBaby, color: HallyModule.health),
      list(const Key('pregnancyWeeks.baby'), c.baby, HallyModule.health, HallyIcons.baby),
      HallySectionHeader(
          title: carrierName == null ? l10n.pregnancyWeekMother : l10n.pregnancyWeekMotherOf(carrierName!), color: HallyModule.calendar),
      list(const Key('pregnancyWeeks.mother'), c.mother, HallyModule.calendar, HallyIcons.heart),
      const SizedBox(height: HallySpace.sm),
      Text(l10n.pregnancyWeekSource, key: const Key('pregnancyWeeks.source'), style: mute),
    ]);
  }
}
