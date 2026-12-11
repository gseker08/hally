import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/analytics/analytics.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../billing/paywall_screen.dart';
import '../privacy/ai_consent.dart';
import 'capture_models.dart';
import 'capture_repository.dart';
import 'document_camera.dart';
import 'package:hally/core/design/icons.dart';

/// The central "+" button: opens the full-screen capture studio (/capture). Kept under its old name for callers.
Future<void> showCaptureSheet(BuildContext context, WidgetRef ref) => context.push('/capture');

/// Starts a photo capture without the sheet (used by the quick actions on Today).
Future<void> startPhotoCapture(BuildContext context, WidgetRef ref, {required bool camera}) => _pick(
      null,
      context,
      ref,
      camera ? ImageSource.camera : ImageSource.gallery,
      camera ? 'Camera' : 'Gallery',
    );

Future<void> _pick(BuildContext? sheetContext, BuildContext context, WidgetRef ref, ImageSource source, String sourceName) async {
  if (sheetContext != null) Navigator.of(sheetContext).pop();
  final file = source == ImageSource.camera
      ? await ref.read(documentPhotoTakerProvider)(context)
      : await ImagePicker().pickImage(source: source, maxWidth: 1600, maxHeight: 1600, imageQuality: 85);
  if (file == null || !context.mounted) return;
  final familyId = ref.read(meProvider).valueOrNull?.primaryFamily?.id;
  if (familyId == null) return;

  ref.read(analyticsProvider).track(AnalyticsEvent.captureStarted, {'source': sourceName.toLowerCase()});
  final bytes = await file.readAsBytes();
  final name = file.name.toLowerCase();
  final type = name.endsWith('.png') ? 'image/png' : name.endsWith('.heic') ? 'image/heic' : name.endsWith('.webp') ? 'image/webp' : 'image/jpeg';
  if (!context.mounted) return;
  await runCapture(context, ref, () => ref.read(captureRepositoryProvider).captureImage(familyId, bytes, file.name, type, source: sourceName));
}

/// Shows a progress dialog while the API extracts, then opens the review screen.
Future<void> runCapture(BuildContext context, WidgetRef ref, Future<CaptureResult> Function() action) async {
  if (!await ensureAiConsent(context, ref) || !context.mounted) return;
  final l10n = AppLocalizations.of(context);
  final navigator = Navigator.of(context, rootNavigator: true);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const CaptureProgressDialog(),
  );
  try {
    final result = await action();
    navigator.pop();
    ref.read(lastCaptureProvider.notifier).state = result;
    if (context.mounted) context.push('/capture/review');
  } catch (e) {
    navigator.pop();
    if (context.mounted && !openPaywallIfLimited(context, e)) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.captureFailed)));
    }
  }
}

/// Shown while the API extracts tasks: a breathing gradient orb and rotating status lines.
class CaptureProgressDialog extends StatefulWidget {
  const CaptureProgressDialog({super.key});

  @override
  State<CaptureProgressDialog> createState() => _CaptureProgressDialogState();
}

class _CaptureProgressDialogState extends State<CaptureProgressDialog> with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat(reverse: true);
  Timer? _timer;
  int _step = 0;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 1800), (_) => setState(() => _step = (_step + 1) % 3));
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final steps = [l10n.captureStepRead, l10n.captureStepDates, l10n.captureStepTasks];
    return Dialog(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(HallySpace.lg, HallySpace.xl, HallySpace.lg, HallySpace.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedBuilder(
              animation: _pulse,
              builder: (_, child) {
                final t = Curves.easeInOut.transform(_pulse.value);
                return Transform.scale(
                  scale: 0.92 + t * 0.12,
                  child: Container(
                    width: 84,
                    height: 84,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: HallyColors.softOf(HallyModule.assistant, theme.brightness),
                      boxShadow: [BoxShadow(color: HallyModule.assistant.withValues(alpha: 0.12 + t * 0.18), blurRadius: 20 + t * 20)],
                    ),
                    child: child,
                  ),
                );
              },
              child: Icon(HallyIcons.sparkle, color: HallyColors.readableOn(HallyModule.assistant, theme.brightness), size: 38),
            ),
            const SizedBox(height: HallySpace.lg),
            Text(l10n.captureWorking, style: theme.textTheme.titleLarge),
            const SizedBox(height: HallySpace.sm),
            AnimatedSwitcher(
              duration: HallyMotion.medium,
              transitionBuilder: (child, a) => FadeTransition(
                opacity: a,
                child: SlideTransition(position: Tween(begin: const Offset(0, 0.3), end: Offset.zero).animate(a), child: child),
              ),
              child: Text(steps[_step], key: ValueKey(_step), style: theme.textTheme.bodyMedium),
            ),
            const SizedBox(height: HallySpace.lg),
            ClipRRect(
              borderRadius: BorderRadius.circular(HallyRadius.pill),
              child: const LinearProgressIndicator(minHeight: 6),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Kopyaladığın mesajı oku": shown only when the clipboard holds text. Checking uses the OS's has-text call,
/// which doesn't read the content (no paste banner); the text itself is read only on tap.
class ClipboardCaptureTile extends StatefulWidget {
  const ClipboardCaptureTile({super.key, required this.onText, this.glass = false});

  final ValueChanged<String> onText;

  /// On the capture studio's gradient: a glass row with a white "Kullan" button.
  final bool glass;

  @override
  State<ClipboardCaptureTile> createState() => _ClipboardCaptureTileState();
}

class _ClipboardCaptureTileState extends State<ClipboardCaptureTile> {
  bool _hasText = false;

  @override
  void initState() {
    super.initState();
    Clipboard.hasStrings().then((v) {
      if (mounted && v) setState(() => _hasText = true);
    }).catchError((_) {});
  }

  @override
  Widget build(BuildContext context) {
    if (!_hasText) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    if (widget.glass) return _glassTile(context, l10n, theme);
    return Padding(
      padding: const EdgeInsets.only(top: HallySpace.sm + 2),
      child: HallyPressable(
        key: const Key('capture.clipboard'),
        borderRadius: HallyRadius.md,
        onTap: () async {
          final data = await Clipboard.getData(Clipboard.kTextPlain);
          final text = data?.text?.trim() ?? '';
          if (text.isNotEmpty) widget.onText(text);
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: HallySpace.md - 2, vertical: HallySpace.sm + 2),
          decoration: BoxDecoration(
            color: HallyColors.softOf(HallyColors.cherry, theme.brightness),
            border: Border.all(color: HallyColors.cherry, width: 1.5),
            borderRadius: BorderRadius.circular(HallyRadius.md),
          ),
          child: Row(
            children: [
              Icon(HallyIcons.clipboard, color: HallyColors.readableOn(HallyColors.cherry, theme.brightness)),
              const SizedBox(width: HallySpace.sm + 2),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l10n.clipboardReadTitle, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                    Text(l10n.clipboardReadHint, style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
              Icon(HallyIcons.caretRight, color: HallyColors.readableOn(HallyColors.cherry, theme.brightness)),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _use() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isNotEmpty) widget.onText(text);
  }

  Widget _glassTile(BuildContext context, AppLocalizations l10n, ThemeData theme) {
    const white = Colors.white;
    return Padding(
      padding: const EdgeInsets.only(top: HallySpace.md),
      child: Container(
        key: const Key('capture.clipboard'),
        padding: const EdgeInsets.fromLTRB(HallySpace.md - 2, HallySpace.sm, HallySpace.sm, HallySpace.sm),
        decoration: BoxDecoration(
          color: white.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(HallyRadius.md),
          border: Border.all(color: white.withValues(alpha: 0.2)),
        ),
        child: Row(children: [
          const Icon(HallyIcons.clipboard, color: white, size: 20),
          const SizedBox(width: HallySpace.sm + 2),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(l10n.captureClipboardTitle, style: theme.textTheme.titleSmall?.copyWith(color: white, fontWeight: FontWeight.w700)),
              Text(l10n.clipboardReadHint, style: theme.textTheme.bodySmall?.copyWith(color: white.withValues(alpha: 0.8))),
            ]),
          ),
          FilledButton(
            key: const Key('capture.clipboard.use'),
            style: FilledButton.styleFrom(
              backgroundColor: white,
              foregroundColor: HallyColors.cherryStrong,
              minimumSize: const Size(0, 44),
              padding: const EdgeInsets.symmetric(horizontal: 16),
            ),
            onPressed: _use,
            child: Text(l10n.captureClipboardUse),
          ),
        ]),
      ),
    );
  }
}
