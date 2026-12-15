import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/design/faces.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../messages/messages_repository.dart';
import '../planning/planning_repository.dart';
import '../streak/streak.dart';

/// "Hepsi bitti, harika gün!": once a day, when the last open task of Today is done (it was there a moment ago and now
/// nothing is left), a short sheet with the joyful mascot, pastel confetti and the day in numbers. Only on that change,
/// never when Today simply opens empty.
abstract final class DayDone {
  static String? _shownFor;

  /// For tests.
  @visibleForTesting
  static void reset() => _shownFor = null;

  static int _open(TodayData d) => d.overdue.length + d.dueToday.length;

  /// Call from Today's listener on [todayProvider].
  static void onTodayChanged(BuildContext context, String familyId, AsyncValue<TodayData>? before, AsyncValue<TodayData> after, {DateTime? now}) {
    final was = before?.value;
    final is_ = after.value;
    if (was == null || is_ == null) return;
    if (_open(was) == 0 || _open(is_) != 0 || is_.doneToday.isEmpty) return;
    final n = now ?? DateTime.now();
    final key = '$familyId ${n.year}-${n.month}-${n.day}';
    if (_shownFor == key) return;
    _shownFor = key;
    showDayDone(context, familyId: familyId, done: is_.doneToday.length);
  }
}

Future<void> showDayDone(BuildContext context, {required String familyId, required int done}) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => DayDoneSheet(familyId: familyId, done: done),
  );
}

class DayDoneSheet extends ConsumerStatefulWidget {
  const DayDoneSheet({super.key, required this.familyId, required this.done});

  final String familyId;
  final int done;

  @override
  ConsumerState<DayDoneSheet> createState() => _DayDoneSheetState();
}

class _DayDoneSheetState extends ConsumerState<DayDoneSheet> {
  bool _sending = false;

  Future<void> _share() async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final nav = Navigator.of(context);
    setState(() => _sending = true);
    try {
      await ref.read(messagesRepositoryProvider).send(widget.familyId, familyChatKey, l10n.dayDoneMessage(widget.done));
      nav.pop();
      messenger.showSnackBar(SnackBar(content: Text(l10n.dayDoneShared)));
    } catch (_) {
      if (mounted) setState(() => _sending = false);
      messenger.showSnackBar(SnackBar(content: Text(l10n.dayDoneShareFailed)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final streak = ref.watch(streakProvider(widget.familyId)).value?.days ?? 0;
    Widget tile(String value, String label, Key key) => Expanded(
          child: Container(
            key: key,
            padding: const EdgeInsets.symmetric(vertical: HallySpace.sm + 4),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainer,
              borderRadius: BorderRadius.circular(HallyRadius.md),
              border: Border.all(color: b == Brightness.dark ? HallyColors.lineDark : HallyColors.lineSoft),
            ),
            child: Column(
              children: [
                Text(value, style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
                Text(label, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              ],
            ),
          ),
        );
    return SafeArea(
      child: Stack(
        children: [
          const Positioned(top: 0, left: 0, right: 0, height: 150, child: IgnorePointer(child: _Confetti())),
          Padding(
            padding: const EdgeInsets.fromLTRB(HallySpace.lg, 0, HallySpace.lg, HallySpace.md),
            child: Column(
              key: const Key('dayDone.sheet'),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Center(child: ExcludeSemantics(child: HallyMascot(size: 120, mood: HallyMascotMood.joyful))),
                const SizedBox(height: HallySpace.md),
                Text(l10n.dayDoneTitle, textAlign: TextAlign.center, style: theme.textTheme.headlineSmall),
                const SizedBox(height: HallySpace.xs),
                Text(
                  l10n.dayDoneBody(widget.done),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: HallySpace.md),
                Row(
                  children: [
                    tile('${widget.done}', l10n.dayDoneTasks, const Key('dayDone.tasks')),
                    if (streak > 0) ...[
                      const SizedBox(width: HallySpace.sm),
                      tile('$streak', l10n.dayDoneStreak, const Key('dayDone.streak')),
                    ],
                  ],
                ),
                const SizedBox(height: HallySpace.lg),
                FilledButton(
                  key: const Key('dayDone.share'),
                  onPressed: _sending ? null : _share,
                  child: Text(l10n.dayDoneShare),
                ),
                TextButton(
                  key: const Key('dayDone.close'),
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(l10n.dayDoneClose),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Still pastel confetti across the top of the sheet (no motion: adults' screens stay calm).
class _Confetti extends StatelessWidget {
  const _Confetti();

  @override
  Widget build(BuildContext context) => CustomPaint(painter: _ConfettiPainter(Theme.of(context).brightness));
}

class _ConfettiPainter extends CustomPainter {
  _ConfettiPainter(this.b);

  final Brightness b;

  @override
  void paint(Canvas canvas, Size size) {
    final colors = [HallyColors.powder, HallyColors.peach, HallyColors.butter, HallyColors.sage, HallyColors.lavender, HallyColors.mist]
        .map((c) => b == Brightness.dark ? HallyColors.accent(c, b).withValues(alpha: 0.7) : HallyColors.softOf(c, b))
        .toList();
    final rnd = math.Random(7);
    for (var i = 0; i < 26; i++) {
      final x = rnd.nextDouble() * size.width;
      final y = rnd.nextDouble() * size.height * 0.9;
      // Keep the middle clear for the mascot.
      if ((x - size.width / 2).abs() < 80 && y > 20) continue;
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(rnd.nextDouble() * math.pi);
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: 12, height: 6), const Radius.circular(3)),
        Paint()..color = colors[i % colors.length],
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_ConfettiPainter old) => old.b != b;
}
