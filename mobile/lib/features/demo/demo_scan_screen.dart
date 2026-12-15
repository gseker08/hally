import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';

import '../../core/analytics/analytics.dart';
import '../../core/design/glow.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import 'demo_repository.dart';
import 'demo_samples.dart';
import 'package:hally/core/design/icons.dart';
import '../onboarding/onboarding_dots.dart';

enum _Phase { ready, scanning, done, failed }

/// Pre-signup "aha" moment: scan a sample school announcement and see the tasks Hally finds.
class DemoScanScreen extends ConsumerStatefulWidget {
  const DemoScanScreen({super.key});

  @override
  ConsumerState<DemoScanScreen> createState() => _DemoScanScreenState();
}

class _DemoScanScreenState extends ConsumerState<DemoScanScreen> {
  _Phase _phase = _Phase.ready;
  List<DemoItem> _items = const [];

  Future<void> _scan() async {
    final lang = Localizations.localeOf(context).languageCode;
    setState(() => _phase = _Phase.scanning);
    try {
      final items = await ref.read(demoRepositoryProvider).scanSample(DemoSamples.idFor(lang), lang);
      ref.read(analyticsProvider).track(AnalyticsEvent.demoScanned, {'count': items.length});
      ref.read(pendingDemoTextProvider.notifier).state = DemoSamples.textFor(lang);
      if (mounted) {
        setState(() {
          _items = items;
          _phase = _Phase.done;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _phase = _Phase.failed);
    }
  }

  /// "Kendi kağıdımı dene": the same anonymous demo scan with a photo from the gallery.
  Future<void> _scanOwn() async {
    final lang = Localizations.localeOf(context).languageCode;
    final XFile? file;
    try {
      file = await ref.read(demoImagePickerProvider)();
    } catch (_) {
      return;
    }
    if (file == null || !mounted) return;
    setState(() => _phase = _Phase.scanning);
    try {
      final bytes = await file.readAsBytes();
      final items =
          await ref.read(demoRepositoryProvider).scanImage(bytes, file.name.isEmpty ? 'paper.jpg' : file.name, file.mimeType ?? 'image/jpeg', lang);
      ref.read(analyticsProvider).track(AnalyticsEvent.demoScanned, {'count': items.length, 'own': true});
      // A photo has no text to carry over to sign-up; the sample text from before must not either.
      ref.read(pendingDemoTextProvider.notifier).state = null;
      if (mounted) {
        setState(() {
          _items = items;
          _phase = _Phase.done;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _phase = _Phase.failed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final lang = Localizations.localeOf(context).languageCode;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        title: const OnboardingDots(step: 3),
        centerTitle: true,
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        actions: [
          TextButton(key: const Key('demo.skip'), onPressed: () => context.push('/sign-in'), child: Text(l10n.demoSkip)),
        ],
      ),
      body: Stack(children: [
        const Positioned(top: 0, left: 0, right: 0, child: HallyTopGlow(height: 420, blush: true)),
        HallyPage(
        bottom: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            switch (_phase) {
              _Phase.done => FilledButton(
                  key: const Key('demo.save'),
                  onPressed: () => context.push('/sign-in'),
                  child: Text(l10n.demoSave),
                ),
              _Phase.scanning =>
                const FilledButton(onPressed: null, child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2))),
              _ => FilledButton.icon(
                  key: const Key('demo.scan'),
                  onPressed: _scan,
                  icon: const Icon(HallyIcons.scan),
                  label: Text(_phase == _Phase.failed ? l10n.retry : l10n.demoScan),
                ),
            },
            const SizedBox(height: HallySpace.xs),
            Center(
              child: TextButton.icon(
                key: const Key('demo.own'),
                onPressed: _phase == _Phase.scanning ? null : _scanOwn,
                icon: const Icon(HallyIcons.image, size: 18),
                label: Text(l10n.demoOwnPaper),
              ),
            ),
          ],
        ),
        children: [
          Text(_phase == _Phase.done ? l10n.demoFoundTitle(_items.length) : l10n.demoTitle, style: theme.textTheme.headlineSmall),
          const SizedBox(height: HallySpace.sm),
          Text(_phase == _Phase.done ? l10n.demoFoundBody : l10n.demoBody, style: theme.textTheme.bodyMedium),
          const SizedBox(height: HallySpace.lg),
          if (_phase != _Phase.done) _SampleCard(text: DemoSamples.textFor(lang), label: l10n.demoSampleLabel, scanning: _phase == _Phase.scanning),
          if (_phase == _Phase.failed) ...[
            const SizedBox(height: HallySpace.md),
            Text(l10n.captureFailed, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error)),
          ],
          if (_phase == _Phase.done) ...[
            for (final (i, item) in _items.indexed) HallyEntrance(index: i, child: _DemoCard(key: Key('demo.item.$i'), item: item)),
          ],
        ],
      ),
      ]),
    );
  }
}

class _SampleCard extends StatelessWidget {
  const _SampleCard({required this.text, required this.label, required this.scanning});

  final String text;
  final String label;
  final bool scanning;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AnimatedOpacity(
      duration: HallyMotion.medium,
      opacity: scanning ? 0.6 : 1,
      child: Container(
        padding: const EdgeInsets.all(HallySpace.md),
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          borderRadius: BorderRadius.circular(HallyRadius.md),
          border: Border.all(color: theme.colorScheme.outlineVariant),
          boxShadow: HallyShadows.soft(theme.brightness),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            HallyPill(label: label, color: HallyColors.sky, icon: HallyIcons.graduationCap),
            const SizedBox(height: HallySpace.sm + 4),
            Text(text, style: theme.textTheme.bodyMedium?.copyWith(height: 1.45)),
          ],
        ),
      ),
    );
  }
}

/// Picks the photo for "Kendi kağıdımı dene"; overridden in tests, where there is no gallery.
final demoImagePickerProvider = Provider<Future<XFile?> Function()>(
    (ref) => () => ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1600, maxHeight: 1600, imageQuality: 85));

/// One found item in the same shape as a review card: kind chip, title, when; a missing date is an orange chip.
class _DemoCard extends StatelessWidget {
  const _DemoCard({super.key, required this.item});

  final DemoItem item;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final locale = Localizations.localeOf(context).toLanguageTag();
    final kind = item.isEvent ? HallyModule.calendar : HallyModule.tasks;
    final p = item.payload;
    final date = p.date == null ? null : DateTime.tryParse(p.date!);
    final when = [
      if (date != null) DateFormat('EEE d MMM', locale).format(date) else if (p.date != null) p.date!,
      if (p.time != null) p.time!,
    ].join(' ');
    Widget chip(String label, Color color, IconData icon, {bool warn = false}) {
      final fg = warn ? HallyColors.accent(HallyColors.error, b) : HallyColors.readableOn(color, b);
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration:
            BoxDecoration(color: HallyColors.softOf(warn ? HallyColors.error : color, b), borderRadius: BorderRadius.circular(HallyRadius.pill)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 14, color: fg),
          const SizedBox(width: 5),
          Flexible(
              child: Text(label,
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: fg))),
        ]),
      );
    }

    return Card(
      margin: const EdgeInsets.only(bottom: HallySpace.sm + 4),
      child: Padding(
        padding: const EdgeInsets.all(HallySpace.md),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(color: HallyColors.softOf(kind, b), borderRadius: BorderRadius.circular(HallyRadius.md)),
              child: Icon(item.isEvent ? HallyIcons.calendarDots : HallyIcons.listChecks, size: 22, color: HallyColors.readableOn(kind, b)),
            ),
            const SizedBox(width: HallySpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: chip(item.isEvent ? l10n.shelfKindEvent : l10n.shelfKindTask, kind,
                        item.isEvent ? HallyIcons.calendarBlank : HallyIcons.listChecks),
                  ),
                  const SizedBox(height: 6),
                  Text(p.title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                  if (p.date == null)
                    chip(l10n.shelfMissingDate, HallyColors.error, HallyIcons.warningCircle, warn: true)
                  else
                    chip(when, HallyColors.mist, HallyIcons.clock),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
