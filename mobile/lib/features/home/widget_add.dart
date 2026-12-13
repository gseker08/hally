import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/design/icons.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import 'widget_pin.dart';

String widgetName(AppLocalizations l10n, HallyHomeWidget w) => switch (w) {
      HallyHomeWidget.today => l10n.widgetTodayName,
      HallyHomeWidget.now => l10n.widgetNowName,
    };

/// "Widget ekle": pick Bugün or Şu an. On launchers that can pin, "Ekle" opens Android's own dialog; elsewhere it
/// opens the step-by-step guide.
Future<void> showWidgetPicker(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => const _WidgetPicker(),
    );

class _WidgetPicker extends ConsumerWidget {
  const _WidgetPicker();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final installed = ref.watch(installedWidgetsProvider).valueOrNull ?? const {};
    final mode = ref.watch(widgetAddModeProvider).valueOrNull ?? WidgetAddMode.none;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(HallySpace.lg, 0, HallySpace.lg, HallySpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.widgetPickTitle, style: theme.textTheme.titleLarge),
            const SizedBox(height: HallySpace.xs),
            Text(l10n.widgetPickBody,
                style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            const SizedBox(height: HallySpace.md),
            for (final w in HallyHomeWidget.values)
              Padding(
                padding: const EdgeInsets.only(bottom: HallySpace.sm + 4),
                child: _WidgetCard(widget: w, onHome: installed.contains(w), onAdd: () => _add(context, ref, w, mode)),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _add(BuildContext context, WidgetRef ref, HallyHomeWidget w, WidgetAddMode mode) async {
    if (mode != WidgetAddMode.pin) {
      await showWidgetGuide(context, w, ios: mode == WidgetAddMode.guideIos);
      return;
    }
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final navigator = Navigator.of(context);
    final added = await pinAndConfirm(ref, w);
    if (!added) return;
    if (navigator.mounted) navigator.pop();
    messenger?.showSnackBar(SnackBar(content: Text(l10n.widgetAdded(widgetName(l10n, w)))));
  }
}

class _WidgetCard extends StatelessWidget {
  const _WidgetCard({required this.widget, required this.onHome, required this.onAdd});

  final HallyHomeWidget widget;
  final bool onHome;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Card(
      key: Key('widgetAdd.${widget.name}'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(HallySpace.md - 2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widgetName(l10n, widget), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            Text(widget == HallyHomeWidget.today ? l10n.widgetTodayBody : l10n.widgetNowBody, style: muted),
            const SizedBox(height: HallySpace.sm + 2),
            _MiniPreview(widget: widget),
            const SizedBox(height: HallySpace.sm + 2),
            Row(
              children: [
                Expanded(child: Text(onHome ? l10n.widgetOnHome : '4 × 2', style: muted)),
                Flexible(
                  child: onHome
                      ? OutlinedButton(
                          key: Key('widgetAdd.${widget.name}.add'),
                          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                          onPressed: onAdd,
                          child: Text(l10n.widgetAddAnother))
                      : FilledButton(
                          key: Key('widgetAdd.${widget.name}.add'),
                          style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                          onPressed: onAdd,
                          child: Text(l10n.widgetAdd)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// A sketch of the widget (no real data, so it reads the same in every language): Bugün has times and the
/// microphone, Şu an has running clocks with a stop pill.
class _MiniPreview extends StatelessWidget {
  const _MiniPreview({required this.widget});

  final HallyHomeWidget widget;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final dark = b == Brightness.dark;
    final bar = dark ? HallyColors.lineDark : HallyColors.line;
    final today = widget == HallyHomeWidget.today;
    final accent = today ? HallyColors.cherry : HallyColors.apricot;
    Widget line(double w, Color c) =>
        Container(width: w, height: 8, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(4)));
    Widget row(double width) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(children: [
            if (today)
              line(30, HallyColors.readableOn(HallyColors.cherry, b).withValues(alpha: .55))
            else
              Icon(HallyIcons.timer, size: 14, color: HallyColors.readableOn(HallyColors.apricot, b)),
            const SizedBox(width: HallySpace.sm + 2),
            Expanded(child: Align(alignment: Alignment.centerLeft, child: line(width, bar))),
            if (!today)
              Container(
                  width: 40,
                  height: 14,
                  decoration: BoxDecoration(
                      color: dark ? HallyColors.peachDark.withValues(alpha: .45) : HallyColors.softOf(accent, b),
                      borderRadius: BorderRadius.circular(7))),
          ]),
        );
    return ExcludeSemantics(
      child: Container(
        padding: const EdgeInsets.fromLTRB(HallySpace.sm + 4, HallySpace.sm + 2, HallySpace.sm + 4, HallySpace.sm),
        decoration: BoxDecoration(
          color: dark ? HallyColors.surfaceAltDark : HallyColors.canvas,
          borderRadius: BorderRadius.circular(HallyRadius.md),
          border: Border.all(color: bar),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Text(widgetName(l10n, widget), style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
              const Spacer(),
              if (today)
                Container(
                  width: 26,
                  height: 26,
                  decoration: BoxDecoration(color: HallyColors.softOf(HallyColors.cherry, b), shape: BoxShape.circle),
                  child: Icon(HallyIcons.microphone, size: 14, color: HallyColors.readableOn(HallyColors.cherry, b)),
                ),
            ]),
            const SizedBox(height: HallySpace.xs),
            row(120),
            row(150),
            if (today) row(90),
          ],
        ),
      ),
    );
  }
}

/// Step by step, for iPhone (Apple lets no app add a widget itself) and Android launchers that cannot pin.
Future<void> showWidgetGuide(BuildContext context, HallyHomeWidget widget, {required bool ios}) =>
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => _WidgetGuide(widget: widget, ios: ios),
    );

class _WidgetGuide extends StatefulWidget {
  const _WidgetGuide({required this.widget, required this.ios});

  final HallyHomeWidget widget;
  final bool ios;

  @override
  State<_WidgetGuide> createState() => _WidgetGuideState();
}

class _WidgetGuideState extends State<_WidgetGuide> {
  bool _lock = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final name = widgetName(l10n, widget.widget);
    final steps = !widget.ios
        ? [
            (l10n.widgetGuideAndroid1, l10n.widgetGuideAndroid1Body),
            (l10n.widgetGuideAndroid2, l10n.widgetGuideAndroid2Body),
            (l10n.widgetGuideAndroid3, l10n.widgetGuideAndroid3Body),
            (l10n.widgetGuideAndroid4(name), l10n.widgetGuideAndroid4Body),
          ]
        : _lock
            ? [
                (l10n.widgetGuideLock1, l10n.widgetGuideLock1Body),
                (l10n.widgetGuideLock2, l10n.widgetGuideLock2Body),
                (l10n.widgetGuideLock3, l10n.widgetGuideLock3Body),
                (l10n.widgetGuideLock4(name), l10n.widgetGuideLock4Body),
              ]
            : [
                (l10n.widgetGuideIos1, l10n.widgetGuideIos1Body),
                (l10n.widgetGuideIos2, l10n.widgetGuideIos2Body),
                (l10n.widgetGuideIos3, l10n.widgetGuideIos3Body),
                (l10n.widgetGuideIos4(name), l10n.widgetGuideIos4Body),
              ];
    return SafeArea(
      child: SingleChildScrollView(
        key: const Key('widgetGuide'),
        padding: const EdgeInsets.fromLTRB(HallySpace.lg, 0, HallySpace.lg, HallySpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.widgetGuideTitle(name), style: theme.textTheme.titleLarge),
            const SizedBox(height: HallySpace.xs),
            Text(widget.ios ? l10n.widgetGuideIntroIos : l10n.widgetGuideIntroAndroid,
                style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            const SizedBox(height: HallySpace.sm + 4),
            if (widget.ios) ...[
              SegmentedButton<bool>(
                key: const Key('widgetGuide.place'),
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(value: false, label: Text(l10n.widgetGuideHome)),
                  ButtonSegment(value: true, label: Text(l10n.widgetGuideLock)),
                ],
                selected: {_lock},
                onSelectionChanged: (s) => setState(() => _lock = s.first),
              ),
              const SizedBox(height: HallySpace.sm),
            ],
            for (final (i, (title, body)) in steps.indexed)
              _Step(number: i + 1, title: title, body: body, last: i == steps.length - 1),
            const SizedBox(height: HallySpace.md),
            FilledButton(
              key: const Key('widgetGuide.done'),
              onPressed: () => Navigator.of(context).pop(),
              child: Text(l10n.widgetGuideDone),
            ),
          ],
        ),
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.number, required this.title, required this.body, required this.last});

  final int number;
  final String title;
  final String body;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final b = theme.brightness;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: HallySpace.sm + 2),
      decoration: last ? null : BoxDecoration(border: Border(bottom: BorderSide(color: theme.dividerColor))),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 28,
            height: 28,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: HallyColors.softOf(HallyColors.cherry, b), shape: BoxShape.circle),
            child: Text('$number',
                style: theme.textTheme.labelLarge
                    ?.copyWith(fontWeight: FontWeight.w800, color: HallyColors.readableOn(HallyColors.cherry, b))),
          ),
          const SizedBox(width: HallySpace.sm + 4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(body, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Profile row "Ana ekrana widget ekle". Hidden where there are no widgets (web, desktop).
class WidgetAddTile extends ConsumerWidget {
  const WidgetAddTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final mode = ref.watch(widgetAddModeProvider).valueOrNull ?? WidgetAddMode.none;
    if (mode == WidgetAddMode.none) return const SizedBox.shrink();
    return ListTile(
      key: const Key('profile.addWidget'),
      leading: const HallyIconBadge(icon: HallyIcons.plus, color: HallyColors.sage, size: 40),
      title: Text(l10n.widgetAddTitle),
      subtitle: Text(l10n.widgetAddSubtitle),
      trailing: const Icon(HallyIcons.caretRight),
      onTap: () => showWidgetPicker(context),
    );
  }
}

/// Today's one-time card: shown until closed, and never once a Hally widget is on the home screen.
class WidgetHintCard extends ConsumerWidget {
  const WidgetHintCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(widgetAddModeProvider).valueOrNull ?? WidgetAddMode.none;
    final installed = ref.watch(installedWidgetsProvider).valueOrNull;
    if (mode == WidgetAddMode.none ||
        ref.watch(widgetHintClosedProvider) ||
        installed == null ||
        installed.isNotEmpty) {
      return const SizedBox.shrink();
    }
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: HallySpace.md),
      child: Card(
        key: const Key('today.widgetHint'),
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm + 4, HallySpace.xs, HallySpace.sm + 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const HallyIconBadge(icon: HallyIcons.plus, color: HallyColors.sage, size: 40),
              const SizedBox(width: HallySpace.sm + 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l10n.widgetHintTitle,
                        style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text(l10n.widgetHintBody,
                        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                    const SizedBox(height: HallySpace.sm),
                    FilledButton.tonal(
                      key: const Key('today.widgetHint.add'),
                      style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                      onPressed: () => showWidgetPicker(context),
                      child: Text(l10n.widgetHintAction),
                    ),
                  ],
                ),
              ),
              IconButton(
                key: const Key('today.widgetHint.close'),
                tooltip: l10n.widgetHintClose,
                icon: const Icon(HallyIcons.x),
                onPressed: () => ref.read(widgetHintClosedProvider.notifier).close(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
