import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/gen/app_localizations.dart';
import 'tokens.dart';

/// The times families pick most (school, lunch, after school, evening): one tap chooses and closes.
const hallyQuickTimes = [
  TimeOfDay(hour: 7, minute: 30),
  TimeOfDay(hour: 8, minute: 0),
  TimeOfDay(hour: 9, minute: 0),
  TimeOfDay(hour: 12, minute: 30),
  TimeOfDay(hour: 15, minute: 30),
  TimeOfDay(hour: 17, minute: 0),
  TimeOfDay(hour: 19, minute: 0),
  TimeOfDay(hour: 20, minute: 30),
];

/// Hally's time picker everywhere in the app: a bottom sheet with quick times on top and an hour/minute wheel
/// under them. [minuteStep] 5 for plans (rounds the start), 1 where the exact minute matters (a dose given, a
/// feed). Returns null when the sheet is closed without choosing.
Future<TimeOfDay?> showHallyTimePicker({
  required BuildContext context,
  required TimeOfDay initialTime,
  String? title,
  int minuteStep = 5,
  List<TimeOfDay> quickTimes = hallyQuickTimes,
}) =>
    showModalBottomSheet<TimeOfDay>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => HallyTimePickerSheet(initialTime: initialTime, title: title, minuteStep: minuteStep, quickTimes: quickTimes),
    );

class HallyTimePickerSheet extends StatefulWidget {
  const HallyTimePickerSheet({super.key, required this.initialTime, this.title, this.minuteStep = 5, this.quickTimes = hallyQuickTimes});

  final TimeOfDay initialTime;
  final String? title;
  final int minuteStep;
  final List<TimeOfDay> quickTimes;

  @override
  State<HallyTimePickerSheet> createState() => _HallyTimePickerSheetState();
}

class _HallyTimePickerSheetState extends State<HallyTimePickerSheet> {
  static const _itemExtent = 44.0;
  late final int _step = widget.minuteStep.clamp(1, 30);
  late final int _minuteCount = 60 ~/ _step;
  late int _hour = widget.initialTime.hour;
  late int _minuteIndex = ((widget.initialTime.minute / _step).round()) % _minuteCount;
  // Loops: a big starting offset lets the wheel turn both ways from the start.
  late final _hours = FixedExtentScrollController(initialItem: 24 * 100 + _hour);
  late final _minutes = FixedExtentScrollController(initialItem: _minuteCount * 100 + _minuteIndex);

  TimeOfDay get _value => TimeOfDay(hour: _hour, minute: _minuteIndex * _step);

  @override
  void dispose() {
    _hours.dispose();
    _minutes.dispose();
    super.dispose();
  }

  static String _two(int n) => n.toString().padLeft(2, '0');

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final accent = HallyColors.accent(HallyColors.cherry, theme.brightness);
    final label = theme.textTheme.labelLarge?.copyWith(color: scheme.onSurfaceVariant, fontWeight: FontWeight.w700);

    Widget wheel(
        {required Key key,
        required FixedExtentScrollController controller,
        required int count,
        required String Function(int) text,
        required ValueChanged<int> onChanged,
        required int selected}) {
      return SizedBox(
        width: 72,
        child: ListWheelScrollView.useDelegate(
          key: key,
          controller: controller,
          itemExtent: _itemExtent,
          physics: const FixedExtentScrollPhysics(),
          diameterRatio: 1.6,
          perspective: 0.003,
          onSelectedItemChanged: (i) {
            HapticFeedback.selectionClick();
            onChanged(i % count);
          },
          childDelegate: ListWheelChildLoopingListDelegate(
            children: [
              for (var i = 0; i < count; i++)
                Center(
                  child: Text(
                    text(i),
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: i == selected ? accent : scheme.onSurfaceVariant.withValues(alpha: 0.55),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(HallySpace.md + 4, 0, HallySpace.md + 4, HallySpace.md),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.title ?? l10n.timePickerTitle, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
          if (widget.quickTimes.isNotEmpty) ...[
            const SizedBox(height: HallySpace.sm + 4),
            Text(l10n.timePickerQuick, style: label),
            const SizedBox(height: HallySpace.sm),
            Wrap(
              spacing: HallySpace.sm,
              runSpacing: HallySpace.sm,
              children: [
                for (final t in widget.quickTimes)
                  ChoiceChip(
                    key: Key('timePicker.quick.${_two(t.hour)}${_two(t.minute)}'),
                    label: Text('${_two(t.hour)}:${_two(t.minute)}'),
                    selected: t == _value,
                    showCheckmark: false,
                    onSelected: (_) => Navigator.pop(context, t),
                  ),
              ],
            ),
            const SizedBox(height: HallySpace.md),
            Text(l10n.timePickerScroll, style: label),
          ],
          SizedBox(
            height: _itemExtent * 4.5,
            child: Stack(
              alignment: Alignment.center,
              children: [
                // The band behind the chosen row.
                Container(
                  height: _itemExtent,
                  margin: const EdgeInsets.symmetric(horizontal: HallySpace.xl),
                  decoration: BoxDecoration(color: accent.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(HallyRadius.md)),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    wheel(
                      key: const Key('timePicker.hours'),
                      controller: _hours,
                      count: 24,
                      text: _two,
                      selected: _hour,
                      onChanged: (h) => setState(() => _hour = h),
                    ),
                    Text(':', style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700, color: accent)),
                    wheel(
                      key: const Key('timePicker.minutes'),
                      controller: _minutes,
                      count: _minuteCount,
                      text: (i) => _two(i * _step),
                      selected: _minuteIndex,
                      onChanged: (m) => setState(() => _minuteIndex = m),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: HallySpace.sm),
          FilledButton(
            key: const Key('timePicker.done'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: () => Navigator.pop(context, _value),
            child: Text(l10n.timePickerDone),
          ),
        ],
      ),
    );
  }
}
