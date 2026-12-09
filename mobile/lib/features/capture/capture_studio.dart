import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/analytics/analytics.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/design/icons.dart';
import '../../core/text/locale_case.dart';
import '../../core/design/tokens.dart';
import '../../l10n/gen/app_localizations.dart';
import '../assistant/voice_input.dart';
import '../billing/billing_repository.dart';
import '../billing/paywall_screen.dart';
import '../privacy/ai_consent.dart';
import '../share/share_intake.dart';
import 'capture_models.dart';
import 'capture_repository.dart';
import 'capture_sheet.dart';
import 'intake_screen.dart';
import 'quick_log.dart';

enum CaptureMode { photo, voice, text }

/// "Yakala stüdyosu": the "+" button's full-screen stage on the brand gradient. Three modes: Fotoğraf (camera or
/// gallery, with the photo-reading allowance), Söyle (hold to talk, the default) and Yaz (type or paste, plus the
/// quick log that needs no AI). Hally only suggests: everything still goes through the review screen.
class CaptureStudioScreen extends ConsumerStatefulWidget {
  const CaptureStudioScreen({super.key, this.initialMode = CaptureMode.voice});

  final CaptureMode initialMode;

  @override
  ConsumerState<CaptureStudioScreen> createState() => _CaptureStudioScreenState();
}

/// Text and icons on the gradient.
const _onHero = Colors.white;
Color _glass([double a = 0.10]) => Colors.white.withValues(alpha: a);

/// The hero gradient kept on its deeper half, so small white text and glass pills stay at 4.5:1 or more.
final _studioBackground = LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: [HallyColors.cherryStrong, Color.lerp(HallyColors.cherryStrong, HallyColors.cherry, 0.5)!],
);

class _CaptureStudioScreenState extends ConsumerState<CaptureStudioScreen> {
  late CaptureMode _mode = widget.initialMode;

  void _close() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/today');
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        key: const Key('capture.studio'),
        backgroundColor: HallyColors.cherryStrong,
        body: Container(
          decoration: BoxDecoration(gradient: _studioBackground),
          child: SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(HallySpace.sm, HallySpace.xs, HallySpace.sm, 0),
                  child: Row(children: [
                    IconButton(
                      key: const Key('capture.close'),
                      tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                      style: IconButton.styleFrom(backgroundColor: _glass(), foregroundColor: _onHero, minimumSize: const Size(44, 44)),
                      onPressed: _close,
                      icon: const Icon(HallyIcons.x, size: 20),
                    ),
                    Expanded(
                      child: Text(l10n.voiceSpeak,
                          textAlign: TextAlign.center, style: theme.textTheme.titleLarge?.copyWith(color: _onHero, fontSize: 20)),
                    ),
                    const SizedBox(width: 48),
                  ]),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(HallySpace.lg, HallySpace.md, HallySpace.lg, HallySpace.sm),
                  child: _ModeSwitch(mode: _mode, onChanged: (m) => setState(() => _mode = m)),
                ),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: HallyMotion.medium,
                    layoutBuilder: (current, previous) => Stack(alignment: Alignment.topCenter, children: [...previous, if (current != null) current]),
                    child: switch (_mode) {
                      CaptureMode.voice => const _VoiceMode(key: ValueKey('voice')),
                      CaptureMode.photo => const _PhotoMode(key: ValueKey('photo')),
                      CaptureMode.text => const _TextMode(key: ValueKey('text')),
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(HallySpace.lg, HallySpace.xs, HallySpace.lg, HallySpace.md),
                  child: Row(children: [
                    Icon(HallyIcons.shieldCheck, size: 16, color: _onHero.withValues(alpha: 0.8)),
                    const SizedBox(width: HallySpace.sm),
                    Expanded(
                      child: Text(l10n.captureTrust,
                          key: const Key('capture.trust'),
                          style: theme.textTheme.bodySmall?.copyWith(color: _onHero)),
                    ),
                  ]),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Fotoğraf / Söyle / Yaz as glass pills; the chosen one is white with cherry text.
class _ModeSwitch extends StatelessWidget {
  const _ModeSwitch({required this.mode, required this.onChanged});

  final CaptureMode mode;
  final ValueChanged<CaptureMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final items = [
      (CaptureMode.photo, HallyIcons.camera, l10n.captureModePhoto, 'photo'),
      (CaptureMode.voice, HallyIcons.microphone, l10n.captureModeVoice, 'voice'),
      (CaptureMode.text, HallyIcons.pencilSimple, l10n.captureModeText, 'text'),
    ];
    return Container(
      height: 52,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: _glass(), borderRadius: BorderRadius.circular(HallyRadius.pill)),
      child: Row(children: [
        for (final (m, icon, label, key) in items)
          Expanded(
            child: Semantics(
              selected: m == mode,
              button: true,
              child: GestureDetector(
                key: Key('capture.mode.$key'),
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  HapticFeedback.selectionClick();
                  onChanged(m);
                },
                child: AnimatedContainer(
                  duration: HallyMotion.fast,
                  constraints: const BoxConstraints(minHeight: 44),
                  decoration: BoxDecoration(color: m == mode ? Colors.white : Colors.transparent, borderRadius: BorderRadius.circular(HallyRadius.pill)),
                  child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Icon(icon, size: 16, color: m == mode ? HallyColors.cherryStrong : _onHero),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: m == mode ? HallyColors.cherryStrong : _onHero)),
                    ),
                  ]),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

// ── Söyle ────────────────────────────────────────────────────────────────────────────────────────────────────

enum _VoiceState { idle, listening, working, done, unavailable }

class _VoiceMode extends ConsumerStatefulWidget {
  const _VoiceMode({super.key});

  @override
  ConsumerState<_VoiceMode> createState() => _VoiceModeState();
}

class _VoiceModeState extends ConsumerState<_VoiceMode> with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200));
  late final VoiceInput _voice = ref.read(voiceInputProvider);
  _VoiceState _state = _VoiceState.idle;
  String _words = '';
  String? _note;
  CaptureResult? _result;

  @override
  void dispose() {
    _pulse.dispose();
    if (_state == _VoiceState.listening) _voice.cancel();
    super.dispose();
  }

  Future<void> _start() async {
    if (_state == _VoiceState.listening || _state == _VoiceState.working) return;
    if (!await _voice.ensureReady()) {
      if (mounted) setState(() => _state = _VoiceState.unavailable);
      return;
    }
    if (!mounted) return;
    HapticFeedback.mediumImpact();
    setState(() {
      _state = _VoiceState.listening;
      _words = '';
      _note = null;
      _result = null;
    });
    // A steady ring is enough when the phone asks for less motion.
    if (!(MediaQuery.maybeDisableAnimationsOf(context) ?? false)) _pulse.repeat(reverse: true);
    await _voice.listen(
      localeId: voiceLocaleFor(Localizations.localeOf(context).languageCode),
      onText: (w) {
        if (mounted) setState(() => _words = w);
      },
      onDone: _send,
    );
  }

  Future<void> _stop() async {
    if (_state != _VoiceState.listening) return;
    await _voice.stop();
  }

  Future<void> _send(String words) async {
    _pulse.stop();
    if (!mounted) return;
    final l10n = AppLocalizations.of(context);
    final familyId = ref.read(meProvider).valueOrNull?.primaryFamily?.id;
    if (words.trim().isEmpty || familyId == null) {
      setState(() {
        _state = _VoiceState.idle;
        _note = l10n.voiceNotHeard;
      });
      return;
    }
    setState(() {
      _state = _VoiceState.working;
      _words = words;
    });
    if (!await ensureAiConsent(context, ref)) {
      if (mounted) setState(() => _state = _VoiceState.idle);
      return;
    }
    ref.read(analyticsProvider).track(AnalyticsEvent.captureStarted, {'source': 'voice'});
    try {
      final result = await ref.read(captureRepositoryProvider).captureText(familyId, words, source: 'Voice');
      ref.read(lastCaptureProvider.notifier).state = result;
      if (mounted) {
        setState(() {
          _result = result;
          _state = _VoiceState.done;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _state = _VoiceState.idle);
      if (!openPaywallIfLimited(context, e)) setState(() => _note = l10n.captureFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    ref.watch(meProvider); // keeps the family known for when the words arrive
    final result = _result;
    if (_state == _VoiceState.done && result != null) return _summary(context, result);

    final listening = _state == _VoiceState.listening;
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: HallySpace.lg),
      child: Column(children: [
        const SizedBox(height: HallySpace.lg),
        Semantics(
          button: true,
          label: listening ? l10n.voiceStop : l10n.voiceSpeak,
          child: GestureDetector(
            key: const Key('capture.mic'),
            onLongPressStart: (_) => _start(),
            onLongPressEnd: (_) => _stop(),
            // A tap also works: tap to start, tap again to send (for one hand or a screen reader).
            onTap: () => listening ? _stop() : _start(),
            child: AnimatedBuilder(
              animation: _pulse,
              builder: (_, __) {
                final t = listening ? Curves.easeInOut.transform(_pulse.value) : 0.0;
                return SizedBox.square(
                  dimension: 230,
                  child: Stack(alignment: Alignment.center, children: [
                    for (final (size, a) in [(230.0, 0.06), (180.0, 0.10), (140.0, 0.14)])
                      Container(
                        width: size * (1 + t * 0.05),
                        height: size * (1 + t * 0.05),
                        decoration: BoxDecoration(shape: BoxShape.circle, color: _glass(a + t * 0.04), border: Border.all(color: _glass(0.18))),
                      ),
                    Container(
                      width: 104,
                      height: 104,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.white,
                        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.12), blurRadius: 24, offset: const Offset(0, 8))],
                      ),
                      child: _state == _VoiceState.working
                          ? const Padding(padding: EdgeInsets.all(36), child: CircularProgressIndicator(strokeWidth: 3, color: HallyColors.cherryStrong))
                          : Icon(listening ? HallyIcons.stop : HallyIcons.microphone, size: 40, color: HallyColors.cherryStrong),
                    ),
                  ]),
                );
              },
            ),
          ),
        ),
        const SizedBox(height: HallySpace.sm),
        if (listening)
          Text('${upperCaseFor(l10n.captureListening, Localizations.localeOf(context))} • • •',
              key: const Key('capture.listening'),
              style: theme.textTheme.labelLarge?.copyWith(color: _onHero, letterSpacing: 2, fontWeight: FontWeight.w800)),
        if (_state == _VoiceState.unavailable)
          _HeroNotice(key: const Key('capture.voiceUnavailable'), icon: HallyIcons.microphoneSlash, text: l10n.voiceUnavailable)
        else if (_note != null)
          _HeroNotice(icon: HallyIcons.warningCircle, text: _note!),
        if (_words.isNotEmpty) ...[
          const SizedBox(height: HallySpace.md),
          Container(
            key: const Key('capture.transcript'),
            width: double.infinity,
            padding: const EdgeInsets.all(HallySpace.md),
            decoration: BoxDecoration(color: _glass(), borderRadius: BorderRadius.circular(HallyRadius.md), border: Border.all(color: _glass(0.2))),
            child: Text('“$_words”', style: theme.textTheme.titleMedium?.copyWith(color: _onHero, height: 1.4)),
          ),
        ],
        const SizedBox(height: HallySpace.md),
        Text(l10n.captureHold, textAlign: TextAlign.center, style: theme.textTheme.bodySmall?.copyWith(color: _onHero)),
      ]),
    );
  }

  /// After Hally answered: the words, a count of what was found (only real suggestions, nothing invented) and the
  /// way to the review screen, where saving happens.
  Widget _summary(BuildContext context, CaptureResult result) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final events = result.proposals.where((p) => p.isEvent).length;
    final tasks = result.proposals.length - events;
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: HallySpace.lg),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SizedBox(height: HallySpace.md),
        Center(
          child: Container(
            width: 64,
            height: 64,
            decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.white),
            child: const Icon(HallyIcons.microphone, color: HallyColors.cherryStrong, size: 28),
          ),
        ),
        const SizedBox(height: HallySpace.md),
        Container(
          key: const Key('capture.transcript'),
          padding: const EdgeInsets.all(HallySpace.md),
          decoration: BoxDecoration(color: _glass(), borderRadius: BorderRadius.circular(HallyRadius.md), border: Border.all(color: _glass(0.2))),
          child: Text('“$_words”', style: theme.textTheme.bodyLarge?.copyWith(color: _onHero, height: 1.4)),
        ),
        const SizedBox(height: HallySpace.lg),
        Text(upperCaseFor(l10n.captureUnderstood, Localizations.localeOf(context)),
            style: theme.textTheme.labelSmall?.copyWith(color: _onHero, letterSpacing: 1.2, fontWeight: FontWeight.w800)),
        const SizedBox(height: HallySpace.sm),
        if (result.proposals.isEmpty)
          _HeroNotice(icon: HallyIcons.magnifyingGlass, text: l10n.captureNothingFound)
        else
          Wrap(spacing: HallySpace.sm, runSpacing: HallySpace.sm, children: [
            if (events > 0) _GlassBadge(key: const Key('capture.summary.events'), icon: HallyIcons.calendarBlank, label: l10n.captureSummaryEvents(events)),
            if (tasks > 0) _GlassBadge(key: const Key('capture.summary.tasks'), icon: HallyIcons.listChecks, label: l10n.captureSummaryTasks(tasks)),
          ]),
        const SizedBox(height: HallySpace.lg),
        if (result.proposals.isNotEmpty)
          FilledButton(
            key: const Key('capture.review'),
            style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: HallyColors.cherryStrong),
            onPressed: () => context.push('/capture/review'),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Flexible(child: Text(l10n.captureReviewCount(result.proposals.length))),
              const SizedBox(width: 6),
              const Icon(HallyIcons.caretRight, size: 18),
            ]),
          ),
        TextButton.icon(
          key: const Key('capture.sayAgain'),
          style: TextButton.styleFrom(foregroundColor: _onHero, minimumSize: const Size(0, 48)),
          onPressed: () => setState(() {
            _state = _VoiceState.idle;
            _words = '';
            _result = null;
          }),
          icon: const Icon(HallyIcons.arrowCounterClockwise, size: 18),
          label: Text(l10n.captureSayAgain),
        ),
      ]),
    );
  }
}

// ── Fotoğraf ─────────────────────────────────────────────────────────────────────────────────────────────────

class _PhotoMode extends ConsumerWidget {
  const _PhotoMode({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final quota = photoQuota(ref.watch(entitlementProvider).valueOrNull);
    final out = quota != null && quota.left <= 0;
    final plusReads = ref.watch(catalogProvider).valueOrNull?.plus.scansPerMonth;
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: HallySpace.lg),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SizedBox(height: HallySpace.lg),
        Text(l10n.capturePhotoTitle, textAlign: TextAlign.center, style: theme.textTheme.headlineSmall?.copyWith(color: _onHero, height: 1.2)),
        const SizedBox(height: HallySpace.sm),
        Text(l10n.capturePhotoBody, textAlign: TextAlign.center, style: theme.textTheme.bodyMedium?.copyWith(color: _onHero)),
        const SizedBox(height: HallySpace.md),
        if (quota != null && !out)
          Center(
            child: _GlassBadge(
              key: const Key('capture.quota'),
              icon: HallyIcons.image,
              label: quota.weekly ? l10n.captureQuotaWeek(quota.left, quota.total) : l10n.captureQuotaMonth(quota.left, quota.total),
            ),
          ),
        if (out)
          Container(
            key: const Key('capture.quotaOut'),
            padding: const EdgeInsets.all(HallySpace.md - 2),
            decoration: BoxDecoration(color: HallyColors.softOf(HallyColors.error, Brightness.light), borderRadius: BorderRadius.circular(HallyRadius.md)),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(HallyIcons.warningCircle, size: 20, color: HallyColors.accent(HallyColors.error, Brightness.light)),
              const SizedBox(width: HallySpace.sm + 2),
              Expanded(
                child: Text.rich(TextSpan(children: [
                  TextSpan(
                      text: '${quota.weekly ? l10n.captureQuotaOutWeek(quota.total) : l10n.captureQuotaOutMonth(quota.total)}\n',
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  TextSpan(text: quota.weekly ? l10n.captureQuotaResetWeek : l10n.captureQuotaResetMonth),
                ]), style: theme.textTheme.bodyMedium?.copyWith(color: HallyColors.ink)),
              ),
            ]),
          ),
        const SizedBox(height: HallySpace.md),
        Row(children: [
          Expanded(
            child: _GlassTile(
              key: const Key('capture.camera'),
              icon: HallyIcons.camera,
              label: l10n.captureCamera,
              onTap: out ? null : () => startPhotoCapture(context, ref, camera: true),
            ),
          ),
          const SizedBox(width: HallySpace.sm + 4),
          Expanded(
            child: _GlassTile(
              key: const Key('capture.gallery'),
              icon: HallyIcons.images,
              label: l10n.captureGallery,
              onTap: out ? null : () => startPhotoCapture(context, ref, camera: false),
            ),
          ),
        ]),
        ClipboardCaptureTile(
          glass: true,
          onText: (text) => openIntake(context, ref, [SharedText(text)], source: 'Clipboard'),
        ),
        if (out && quota.weekly && plusReads != null && plusReads > 0)
          TextButton(
            key: const Key('capture.plus'),
            style: TextButton.styleFrom(foregroundColor: _onHero, minimumSize: const Size(0, 48)),
            onPressed: () => context.push('/paywall?trigger=scan_limit'),
            child: Text('${l10n.captureQuotaPlus(plusReads)} ›', style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
      ]),
    );
  }
}

/// What is left of the photo-reading allowance; null when there is no limit to show (free launch, unlimited plan,
/// or not loaded yet).
({int left, int total, bool weekly})? photoQuota(Entitlement? e) {
  if (e == null || !e.sellingEnabled) return null;
  final l = e.limits;
  if (l.scansPerWeek > 0) return (left: (l.scansPerWeek - e.usage.scansThisWeek).clamp(0, l.scansPerWeek), total: l.scansPerWeek, weekly: true);
  if (l.scansPerMonth > 0) return (left: (l.scansPerMonth - e.usage.scansThisMonth).clamp(0, l.scansPerMonth), total: l.scansPerMonth, weekly: false);
  return null;
}

// ── Yaz ──────────────────────────────────────────────────────────────────────────────────────────────────────

class _TextMode extends ConsumerStatefulWidget {
  const _TextMode({super.key});

  @override
  ConsumerState<_TextMode> createState() => _TextModeState();
}

class _TextModeState extends ConsumerState<_TextMode> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final familyId = ref.read(meProvider).valueOrNull?.primaryFamily?.id;
    final text = _text.text.trim();
    if (familyId == null || text.isEmpty) return;
    ref.read(analyticsProvider).track(AnalyticsEvent.captureStarted, {'source': 'text'});
    await runCapture(context, ref, () => ref.read(captureRepositoryProvider).captureText(familyId, text));
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) return;
    _text.text = _text.text.isEmpty ? text : '${_text.text}\n$text';
    _text.selection = TextSelection.collapsed(offset: _text.text.length);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final familyId = ref.watch(meProvider).valueOrNull?.primaryFamily?.id;
    final messenger = ScaffoldMessenger.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: HallySpace.lg),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SizedBox(height: HallySpace.sm),
        TextField(
          key: const Key('capture.textInput'),
          controller: _text,
          minLines: 5,
          maxLines: 10,
          maxLength: 20000,
          cursorColor: Colors.white,
          style: theme.textTheme.bodyLarge?.copyWith(color: _onHero),
          decoration: InputDecoration(
            hintText: l10n.captureTextHint,
            hintStyle: theme.textTheme.bodyLarge?.copyWith(color: _onHero.withValues(alpha: 0.65)),
            counterText: '',
            filled: true,
            fillColor: _glass(),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(HallyRadius.md), borderSide: BorderSide(color: _glass(0.2))),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(HallyRadius.md), borderSide: BorderSide(color: _glass(0.2))),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(HallyRadius.md), borderSide: const BorderSide(color: Colors.white, width: 1.5)),
          ),
        ),
        const SizedBox(height: HallySpace.sm + 4),
        ListenableBuilder(
          listenable: _text,
          builder: (context, _) => FilledButton.icon(
            key: const Key('capture.textSubmit'),
            style: FilledButton.styleFrom(
              backgroundColor: Colors.white,
              foregroundColor: HallyColors.cherryStrong,
              disabledBackgroundColor: _glass(0.3),
              disabledForegroundColor: _onHero.withValues(alpha: 0.7),
            ),
            onPressed: _text.text.trim().isEmpty ? null : _submit,
            icon: const Icon(HallyIcons.sparkle, size: 20),
            label: Text(l10n.captureTextSubmit),
          ),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const Key('capture.paste'),
            style: TextButton.styleFrom(foregroundColor: _onHero, minimumSize: const Size(0, 48)),
            onPressed: _paste,
            icon: const Icon(HallyIcons.clipboard, size: 18),
            label: Text(l10n.capturePaste),
          ),
        ),
        if (familyId != null) ...[
          const SizedBox(height: HallySpace.sm),
          Text(upperCaseFor(l10n.captureQuickTitle, Localizations.localeOf(context)),
              style: theme.textTheme.labelSmall?.copyWith(color: _onHero, letterSpacing: 1.2, fontWeight: FontWeight.w800)),
          const SizedBox(height: HallySpace.sm),
          QuickLog(
            familyId: familyId,
            glass: true,
            onDone: ({message, route}) {
              if (route != null) {
                context.pushReplacement(route);
              } else {
                context.pop();
              }
              if (message != null) messenger.showSnackBar(SnackBar(content: Text(message)));
            },
          ),
          const SizedBox(height: HallySpace.md),
        ],
      ]),
    );
  }
}

// ── Shared pieces ────────────────────────────────────────────────────────────────────────────────────────────

class _GlassTile extends StatelessWidget {
  const _GlassTile({super.key, required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Semantics(
      button: true,
      enabled: enabled,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(HallyRadius.lg),
        child: Opacity(
          opacity: enabled ? 1 : 0.45,
          child: Container(
            height: 148,
            decoration: BoxDecoration(color: _glass(), borderRadius: BorderRadius.circular(HallyRadius.lg), border: Border.all(color: _glass(0.2))),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Container(
                width: 58,
                height: 58,
                decoration: BoxDecoration(shape: BoxShape.circle, color: enabled ? Colors.white : _glass(0.3)),
                child: Icon(icon, size: 26, color: enabled ? HallyColors.cherryStrong : _onHero),
              ),
              const SizedBox(height: HallySpace.sm + 4),
              Text(label, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleSmall?.copyWith(color: _onHero, fontWeight: FontWeight.w700)),
            ]),
          ),
        ),
      ),
    );
  }
}

class _GlassBadge extends StatelessWidget {
  const _GlassBadge({super.key, required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(color: _glass(), borderRadius: BorderRadius.circular(HallyRadius.pill), border: Border.all(color: _glass(0.2))),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 15, color: _onHero),
          const SizedBox(width: 6),
          Flexible(child: Text(label, style: const TextStyle(color: _onHero, fontWeight: FontWeight.w700, fontSize: 14))),
        ]),
      );
}

/// A short warm note on the gradient (no red): an icon in a soft apricot circle and the text.
class _HeroNotice extends StatelessWidget {
  const _HeroNotice({super.key, required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: HallySpace.sm),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(shape: BoxShape.circle, color: HallyColors.softOf(HallyColors.error, Brightness.light)),
            child: Icon(icon, size: 16, color: HallyColors.accent(HallyColors.error, Brightness.light)),
          ),
          const SizedBox(width: HallySpace.sm),
          Flexible(child: Text(text, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: _onHero))),
        ]),
      );
}
