import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../assistant/voice_input.dart';
import '../bedtime/bedtime.dart' show StorySpeaker, storySpeakerProvider;
import '../calls/call_controller.dart';
import '../calls/calls_repository.dart';
import '../calls/kid_call.dart' show kidCallContactsProvider;
import '../child_mode/child_mode_repository.dart';
import '../messages/kid_chats.dart' show kidChatsApiProvider;
import 'easy_mode.dart';
import 'easy_mood.dart' show easyReasonEmoji, easyReasonLabel;
import 'easy_needs.dart' show EasyNeedAddScreen, easyNeedsProvider;
import 'easy_voice_parser.dart';
import 'package:hally/core/design/icons.dart';

/// Whether a spoken "Evet" may send a help call that was asked for by voice. A help call is never sent from the
/// first sentence alone: "Yardım" always opens a question first.
const helpByVoiceYes = true;

/// How long the help question waits before it closes without sending anything.
const helpQuestionTimeout = Duration(seconds: 20);

const _easyText = TextStyle(fontFamily: HallyFonts.body, fontWeight: FontWeight.w800);

String _lang(BuildContext context) => Localizations.localeOf(context).languageCode;

/// Kolay mod home: the big "Söyle" button under "İyiyim". One tap opens [EasyVoiceScreen].
class EasyVoiceButton extends StatelessWidget {
  const EasyVoiceButton({super.key, required this.home, required this.onHelp});

  final EasyHome home;
  final Future<void> Function() onHelp;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final dark = b == Brightness.dark;
    // One big cherry button (dark: pink, dark text): the only filled cherry on the Kolay mod home.
    final fill = dark ? HallyColors.cherryDark : HallyColors.cherryStrong;
    final on = dark ? HallyColors.canvasDark : Colors.white;
    final radius = BorderRadius.circular(HallyRadius.lg + 4);
    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: radius, boxShadow: HallyShadows.button(b)),
      // One node for screen readers: "Söyle, …" read as a button, not the button and its texts apart.
      child: MergeSemantics(
        child: Material(
          color: fill,
          borderRadius: radius,
          child: InkWell(
            key: const Key('easy.voice'),
            borderRadius: radius,
            onTap: () => openEasyVoice(context, home: home, onHelp: onHelp),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: HallySpace.md, vertical: HallySpace.md),
              child: Row(children: [
                Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(color: on.withValues(alpha: dark ? 0.12 : 0.18), shape: BoxShape.circle),
                  child: Icon(HallyIcons.microphone, size: 34, color: on),
                ),
                const SizedBox(width: HallySpace.sm + 6),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(l10n.easyVoiceButton, style: _easyText.copyWith(fontSize: 28, color: on)),
                    Text(l10n.easyVoiceButtonHint, style: theme.textTheme.bodyLarge?.copyWith(fontFamily: HallyFonts.body, color: on.withValues(alpha: 0.9))),
                  ]),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> openEasyVoice(BuildContext context, {required EasyHome home, required Future<void> Function() onHelp}) =>
    Navigator.of(context).push(MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => EasyVoiceScreen(home: home, onHelp: onHelp)));

enum _Stage { starting, listening, confirm, chooseMed, chooseContact, unknown, noMic, busy }

/// What "Evet" will do, and the question that was read out.
class _Ask {
  const _Ask({required this.question, required this.yesLabel, required this.run, this.body, this.values, this.help = false});

  final String question;
  final String? body;
  final String yesLabel;

  /// The big numbers under a blood pressure question.
  final List<(String, String)>? values;
  final bool help;
  final Future<void> Function() run;
}

/// Listens once, reads back what it understood and acts only after "Evet" (tapped or said).
class EasyVoiceScreen extends ConsumerStatefulWidget {
  const EasyVoiceScreen({super.key, required this.home, required this.onHelp});

  final EasyHome home;
  final Future<void> Function() onHelp;

  @override
  ConsumerState<EasyVoiceScreen> createState() => _EasyVoiceScreenState();
}

class _EasyVoiceScreenState extends ConsumerState<EasyVoiceScreen> {
  _Stage _stage = _Stage.starting;
  String _words = '';
  _Ask? _ask;

  /// Waiting for a spoken "Evet"/"Hayır" under a question.
  bool _yesNoListening = false;

  /// Listening for the text of a message to [_messageTo] rather than a command.
  CallContact? _messageTo;

  /// The contact chooser is for a message, not a call.
  bool _chooseForMessage = false;
  Timer? _helpTimer;
  bool _closed = false;

  late final VoiceInput _voice = ref.read(voiceInputProvider);
  late final StorySpeaker _speaker = ref.read(storySpeakerProvider);

  @override
  void initState() {
    super.initState();
    // Read now: dispose cannot use ref.
    _voice;
    _speaker;
    WidgetsBinding.instance.addPostFrameCallback((_) => _listen());
  }

  @override
  void dispose() {
    _closed = true;
    _helpTimer?.cancel();
    unawaited(_voice.cancel());
    unawaited(_speaker.stop().catchError((_) {}));
    super.dispose();
  }

  void _close() {
    if (_closed) return;
    _closed = true;
    if (mounted) Navigator.of(context).maybePop();
  }

  Future<void> _listen({CallContact? messageTo}) async {
    _helpTimer?.cancel();
    await _stopSpeaking();
    setState(() {
      _stage = _Stage.starting;
      _words = '';
      _ask = null;
      _yesNoListening = false;
      _messageTo = messageTo;
    });
    if (!await _voice.ensureReady()) {
      if (mounted) setState(() => _stage = _Stage.noMic);
      return;
    }
    if (!mounted) return;
    HapticFeedback.selectionClick();
    setState(() => _stage = _Stage.listening);
    await _voice.listen(
      localeId: voiceLocaleFor(_lang(context)),
      onText: (w) {
        if (mounted) setState(() => _words = w);
      },
      onDone: (w) {
        if (mounted) _heard(w);
      },
    );
  }

  Future<void> _stopSpeaking() async {
    try {
      await _speaker.stop();
    } catch (_) {}
  }

  /// Reads [text] aloud with the phone's voice, then (for a question) listens for "Evet"/"Hayır".
  Future<void> _speak(String text, {bool thenListen = false}) async {
    var called = false;
    void done() {
      if (called) return;
      called = true;
      if (thenListen && mounted && !_closed) unawaited(_listenYesNo());
    }

    try {
      await _speaker.speak(text, language: _lang(context), onDone: done);
    } catch (_) {
      done();
    }
  }

  Future<void> _listenYesNo() async {
    final ask = _ask;
    if (ask == null || _stage != _Stage.confirm) return;
    if (!await _voice.ensureReady() || !mounted) return;
    setState(() => _yesNoListening = true);
    await _voice.listen(
      localeId: voiceLocaleFor(_lang(context)),
      onText: (_) {},
      onDone: (w) {
        if (!mounted || !identical(_ask, ask)) return;
        setState(() => _yesNoListening = false);
        final answer = parseYesNo(w, _lang(context));
        if (answer == false) {
          _close();
        } else if (answer == true && (!ask.help || helpByVoiceYes)) {
          unawaited(_yes());
        }
      },
    );
  }

  void _heard(String words) {
    final l10n = AppLocalizations.of(context);
    final lang = _lang(context);
    setState(() => _words = words);
    if (words.trim().isEmpty) {
      setState(() => _stage = _Stage.unknown);
      return;
    }
    final to = _messageTo;
    if (to != null) {
      _confirmMessage(to, words.trim());
      return;
    }
    final contacts = ref.read(kidCallContactsProvider).value ?? const <CallContact>[];
    final cmd = parseEasyCommand(words, lang, meds: widget.home.medications, contacts: contacts);
    switch (cmd) {
      case VoiceHelp():
        _askHelp();
      case VoiceFine():
        _askFine();
      case VoiceMood(:final mood, :final reason):
        _askMood(mood, reason);
      case VoiceTaken(:final meds, :final all):
        _meds(meds, all: all);
      case VoiceBloodPressure(:final check):
        if (widget.home.consent == 'declined') return _tell(l10n.easyVoiceHealthOff);
        if (!check.ok) return _tell(l10n.easyVoiceBpUnclear);
        final parts = check.label.split('/');
        _confirm(_Ask(
          question: check.pulse == null ? l10n.easyVoiceAskBp(check.label) : l10n.easyVoiceAskBpPulse(check.label, '${check.pulse}'),
          yesLabel: l10n.easyVoiceSave,
          values: [
            (parts[0], l10n.easyMeasureBig),
            (parts[1], l10n.easyMeasureSmall),
            if (check.pulse != null) ('${check.pulse}', l10n.easyMeasurePulse),
          ],
          run: () => _bloodPressure(check.value!.round(), check.value2!.round(), check.pulse),
        ));
      case VoiceCall(:final contact, :final video):
        _pendingVideo = video;
        if (contact != null) return _confirmCall(contact, video: video);
        _choose(forMessage: false);
      case VoiceMessage(:final contact, :final text):
        if (contact == null) return _choose(forMessage: true, text: text);
        if (text.isEmpty) return _askText(contact);
        _confirmMessage(contact, text);
      case VoiceNeed(:final items, :final today, :final health):
        _askNeed(items, today: today, health: health);
      case VoiceUnknown():
        setState(() => _stage = _Stage.unknown);
        unawaited(_speak(l10n.easyVoiceUnknown));
    }
  }

  /// Something to say that needs no answer ("Şu an saati gelmiş ilaç yok"): shown and read, then back to the home.
  void _tell(String text) {
    final messenger = ScaffoldMessenger.of(context);
    unawaited(_speak(text));
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(duration: const Duration(seconds: 6), content: Text(text, style: const TextStyle(fontSize: 18))));
    _close();
  }

  void _confirm(_Ask ask) {
    HapticFeedback.mediumImpact();
    setState(() {
      _ask = ask;
      _stage = _Stage.confirm;
    });
    unawaited(_speak([ask.question, if (ask.body != null) ask.body!].join(' '), thenListen: true));
  }

  void _askHelp() {
    final l10n = AppLocalizations.of(context);
    _confirm(_Ask(
      question: l10n.easyVoiceAskHelp,
      body: l10n.easyVoiceHelpBody,
      yesLabel: l10n.easyVoiceHelpYes,
      help: true,
      run: () async {
        // Back on the home first: the shell shows "Ailene haber verildi" there.
        _close();
        await widget.onHelp();
      },
    ));
    _helpTimer = Timer(helpQuestionTimeout, _close);
  }

  /// "İlacımı aldım": the named medicines whose time is open now, else the only open one, else ask which.
  void _meds(List<EasyMedication> named, {bool all = false}) {
    final l10n = AppLocalizations.of(context);
    if (widget.home.consent == 'declined') return _tell(l10n.easyVoiceHealthOff);
    final now = DateTime.now();
    final open = [
      for (final m in widget.home.medications)
        if (m.openSlot(now) != null) m
    ];
    final openNamed = [
      for (final m in named)
        if (m.openSlot(now) != null) m
    ];
    if (openNamed.isNotEmpty) return _confirmMeds(openNamed);
    if (open.isEmpty) return _tell(l10n.easyVoiceNoMedNow);
    if (open.length == 1 || all) return _confirmMeds(open);
    setState(() => _stage = _Stage.chooseMed);
    unawaited(_speak(l10n.easyVoiceWhichMed));
  }

  void _confirmMeds(List<EasyMedication> meds) {
    final l10n = AppLocalizations.of(context);
    _confirm(_Ask(
      question: l10n.easyVoiceAskTaken(meds.map((m) => m.name).join(', ')),
      yesLabel: l10n.easyVoiceSave,
      run: () => _taken(meds),
    ));
  }

  void _confirmCall(CallContact c, {bool? video}) {
    final l10n = AppLocalizations.of(context);
    final v = video ?? _pendingVideo;
    if (!c.available) return _tell(l10n.easyVoiceCannotCall(_first(c)));
    _confirm(_Ask(
      question: v ? l10n.easyVoiceAskVideoCall(_first(c)) : l10n.easyVoiceAskCall(_first(c)),
      yesLabel: v ? l10n.easyVoiceVideoCallYes : l10n.easyVoiceCallYes,
      run: () async {
        _close();
        await ref.read(callControllerProvider.notifier).start(c.to, video: v);
      },
    ));
  }

  void _confirmMessage(CallContact c, String text) {
    final l10n = AppLocalizations.of(context);
    _confirm(_Ask(
      question: l10n.easyVoiceAskMessage(_first(c), text),
      yesLabel: l10n.easyVoiceSendYes,
      run: () => _send(c, text),
    ));
  }

  void _askText(CallContact c) {
    final l10n = AppLocalizations.of(context);
    unawaited(() async {
      await _speak(l10n.easyVoiceWhatMessage(_first(c)));
      // Give the voice a moment to finish before the microphone opens.
      await Future<void>.delayed(const Duration(milliseconds: 300));
      if (mounted && !_closed) await _listen(messageTo: c);
    }());
  }

  String? _pendingText;

  /// "Görüntülü ara" without a name: the chosen person gets a video call.
  bool _pendingVideo = false;

  void _choose({required bool forMessage, String text = ''}) {
    final l10n = AppLocalizations.of(context);
    final contacts = _messageable(forMessage);
    if (contacts.isEmpty) return _tell(l10n.callNoOne);
    if (contacts.length == 1) {
      final c = contacts.single;
      if (!forMessage) return _confirmCall(c);
      return text.isEmpty ? _askText(c) : _confirmMessage(c, text);
    }
    setState(() {
      _stage = _Stage.chooseContact;
      _chooseForMessage = forMessage;
      _pendingText = text;
    });
    unawaited(_speak(forMessage ? l10n.easyVoiceWhoMessage : l10n.easyVoiceWhoCall));
  }

  List<CallContact> _messageable(bool forMessage) {
    final all = ref.read(kidCallContactsProvider).value ?? const <CallContact>[];
    return [
      for (final c in all)
        if (!forMessage || c.party.userId != null) c
    ];
  }

  static String _first(CallContact c) => c.party.name.split(' ').first;

  Future<void> _yes() async {
    final ask = _ask;
    if (ask == null || _stage == _Stage.busy) return;
    _helpTimer?.cancel();
    await _voice.cancel();
    await _stopSpeaking();
    setState(() {
      _stage = _Stage.busy;
      _yesNoListening = false;
    });
    await ask.run();
  }

  // ---- actions (the same calls the buttons make) ----

  void _done(String text) {
    HapticFeedback.mediumImpact();
    ref.invalidate(easyHomeProvider);
    _tell(text);
  }

  void _failed(Object e) {
    final l10n = AppLocalizations.of(context);
    if (e is UnpairedException) {
      ref.invalidate(childSessionProvider);
      _close();
      return;
    }
    _tell(l10n.easyVoiceFailed);
  }

  /// "İyiyim": with health consent it is the day's mood (Good), otherwise the plain check-in.
  void _askFine() {
    final l10n = AppLocalizations.of(context);
    final home = widget.home;
    if (home.consent == 'given') {
      if (home.mood == 'Good') return _tell(l10n.easyFineDone);
      return _askMood('Good', null);
    }
    home.checkedIn ? _tell(l10n.easyFineDone) : _confirm(_Ask(question: l10n.easyVoiceAskFine, yesLabel: l10n.easyVoiceYes, run: _fine));
  }

  /// "Bez ve ekmek lazım": read back, and only after "Evet" put on the family's list. Nothing named ("bir şey lazım")
  /// opens "Neye ihtiyacın var?" instead.
  void _askNeed(List<String> items, {required bool today, required bool health}) {
    final l10n = AppLocalizations.of(context);
    if (health && widget.home.consent != 'given') return _tell(l10n.easyVoiceHealthOff);
    final list = [...items, if (health && items.isEmpty) l10n.easyNeedMedicineItem];
    if (list.isEmpty) {
      final nav = Navigator.of(context);
      _closed = true;
      nav.pushReplacement(MaterialPageRoute<void>(builder: (_) => EasyNeedAddScreen(home: widget.home)));
      return;
    }
    final text = list.join(', ');
    _confirm(_Ask(
      question: l10n.easyVoiceAskNeed(text),
      body: today ? l10n.easyNeedToday : null,
      yesLabel: l10n.easyVoiceYes,
      run: () async {
        try {
          await ref.read(easyApiProvider).addNeed(text, neededToday: today, health: health);
          ref.invalidate(easyNeedsProvider);
          _done(l10n.easyNeedSent);
        } catch (e) {
          _failed(e);
        }
      },
    ));
  }

  /// "Eh işte" / "İyi değilim": read back, and only after "Evet" sent (like every other command).
  void _askMood(String mood, String? reason) {
    final l10n = AppLocalizations.of(context);
    if (widget.home.consent != 'given') return _tell(l10n.easyVoiceHealthOff);
    _confirm(_Ask(
      question: switch (mood) { 'Good' => l10n.easyVoiceAskMoodGood, 'Okay' => l10n.easyVoiceAskMoodOkay, _ => l10n.easyVoiceAskMoodUnwell },
      body: reason == null ? null : '${easyReasonEmoji(reason)} ${easyReasonLabel(l10n, reason)}',
      yesLabel: l10n.easyVoiceYes,
      run: () => _mood(mood, reason),
    ));
  }

  Future<void> _mood(String mood, String? reason) async {
    final l10n = AppLocalizations.of(context);
    try {
      final keep = mood == 'Unwell' && reason == null ? (widget.home.moodReasons ?? const <String>[]) : const <String>[];
      await ref.read(easyApiProvider).mood(mood, reason == null ? keep : [reason]);
      _done(mood == 'Unwell' ? l10n.easyVoiceMoodUnwellDone : l10n.easyFineThanks);
    } catch (e) {
      _failed(e);
    }
  }

  Future<void> _fine() async {
    final l10n = AppLocalizations.of(context);
    try {
      await ref.read(easyApiProvider).checkIn();
      _done(l10n.easyFineThanks);
    } catch (e) {
      _failed(e);
    }
  }

  Future<void> _taken(List<EasyMedication> meds) async {
    final l10n = AppLocalizations.of(context);
    String? problem;
    try {
      for (final m in meds) {
        try {
          await ref.read(easyApiProvider).taken(m.id);
        } on AlreadyTakenException catch (e) {
          problem = switch (e.code) {
            'elder.no_slot' => l10n.easyNoSlot,
            'elder.too_soon' => l10n.easyTooSoon,
            _ => l10n.easyAlreadyTaken,
          };
        }
      }
      _done(problem ?? l10n.easyTakenThanks);
    } catch (e) {
      _failed(e);
    }
  }

  Future<void> _bloodPressure(int big, int small, int? pulse) async {
    final l10n = AppLocalizations.of(context);
    try {
      await ref.read(easyApiProvider).measureBloodPressure(big, small, pulse);
      _done(l10n.easyMeasureSaved);
    } catch (e) {
      _failed(e);
    }
  }

  Future<void> _send(CallContact c, String text) async {
    final l10n = AppLocalizations.of(context);
    try {
      await ref.read(kidChatsApiProvider).send(c.party.userId!, text);
      _done(l10n.easyVoiceSent(_first(c)));
    } catch (e) {
      _failed(e);
    }
  }

  /// A tapped example on "Tam anlayamadım" does the same as saying it.
  void _example(String what) {
    switch (what) {
      case 'fine':
        _askFine();
      case 'med':
        _meds(const []);
      case 'bp':
        _close();
        unawaited(showEasyMeasureSheet(context));
      case 'call':
        _choose(forMessage: false);
      case 'message':
        _choose(forMessage: true);
      case 'help':
        _askHelp();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final ink = theme.colorScheme.onSurface;
    final sub = theme.colorScheme.onSurfaceVariant;

    Widget big(String text, {Color? color}) =>
        Text(text, textAlign: TextAlign.center, style: _easyText.copyWith(fontSize: 30, height: 1.2, color: color ?? ink));
    Widget button(Key key, String label, VoidCallback? onTap, {Color? bg, bool outline = false, IconData? icon}) => Padding(
          padding: const EdgeInsets.only(top: HallySpace.sm + 4),
          child: SizedBox(
            height: 72,
            child: outline
                ? OutlinedButton(key: key, onPressed: onTap, child: Text(label, textAlign: TextAlign.center, style: _easyText.copyWith(fontSize: 24)))
                : FilledButton.icon(
                    key: key,
                    onPressed: onTap,
                    style: FilledButton.styleFrom(backgroundColor: bg ?? HallyColors.accent(HallyColors.sage, b)),
                    icon: icon == null ? const SizedBox.shrink() : Icon(icon, size: 28),
                    label: Text(label, textAlign: TextAlign.center, style: _easyText.copyWith(fontSize: 24)),
                  ),
          ),
        );
    Widget sayHint(String text) => Padding(
          padding: const EdgeInsets.only(top: HallySpace.md),
          child: Material(
            color: HallyColors.softOf(HallyColors.cherry, b),
            borderRadius: BorderRadius.circular(HallyRadius.md),
            child: InkWell(
              key: const Key('easy.voice.yesNoMic'),
              borderRadius: BorderRadius.circular(HallyRadius.md),
              onTap: _yesNoListening ? null : _listenYesNo,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: HallySpace.md, vertical: HallySpace.sm + 2),
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Icon(_yesNoListening ? HallyIcons.microphone : HallyIcons.microphoneSlash, size: 22, color: HallyColors.readableOn(HallyColors.cherry, b)),
                  const SizedBox(width: HallySpace.sm),
                  Flexible(
                    child: Text(_yesNoListening ? l10n.easyVoiceListening : text,
                        style: theme.textTheme.titleSmall?.copyWith(color: HallyColors.readableOn(HallyColors.cherry, b), fontWeight: FontWeight.w700)),
                  ),
                ]),
              ),
            ),
          ),
        );

    final List<Widget> top;
    final List<Widget> bottom;
    switch (_stage) {
      case _Stage.starting || _Stage.listening:
        top = [
          big(_messageTo == null ? l10n.easyVoiceListening : l10n.easyVoiceWhatMessage(_first(_messageTo!))),
          const SizedBox(height: HallySpace.sm),
          Text(l10n.easyVoiceListeningBody, textAlign: TextAlign.center, style: theme.textTheme.titleMedium?.copyWith(color: sub)),
          const SizedBox(height: HallySpace.xl),
          Center(child: _MicRing(active: _stage == _Stage.listening, onTap: () => _voice.stop())),
          const SizedBox(height: HallySpace.xl),
          if (_words.isNotEmpty)
            Text('"$_words"',
                key: const Key('easy.voice.words'),
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineSmall?.copyWith(fontFamily: HallyFonts.body, color: ink, fontWeight: FontWeight.w600, height: 1.35)),
        ];
        bottom = [button(const Key('easy.voice.cancel'), l10n.easyVoiceCancel, _close, outline: true)];
      case _Stage.confirm:
        final ask = _ask!;
        top = [
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(HallyIcons.speakerHigh, size: 20, color: sub),
            const SizedBox(width: HallySpace.xs + 2),
            Text(l10n.easyVoiceReading, style: theme.textTheme.bodyMedium?.copyWith(color: sub)),
          ]),
          const SizedBox(height: HallySpace.sm),
          Semantics(
              liveRegion: true,
              child: big(ask.question, color: ask.help ? (b == Brightness.dark ? HallyColors.cherryStrongDark : HallyColors.cherryStrong) : null)),
          if (ask.body != null) ...[
            const SizedBox(height: HallySpace.sm + 4),
            Text(ask.body!, textAlign: TextAlign.center, style: theme.textTheme.titleMedium?.copyWith(color: sub, height: 1.4)),
          ],
          if (ask.values != null) ...[
            const SizedBox(height: HallySpace.lg),
            Row(children: [
              for (final (i, v) in ask.values!.indexed) ...[
                if (i > 0) const SizedBox(width: HallySpace.sm),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: HallySpace.sm + 4),
                    decoration: BoxDecoration(
                        color: theme.colorScheme.surface,
                        borderRadius: BorderRadius.circular(HallyRadius.md),
                        border: Border.all(color: theme.colorScheme.outlineVariant)),
                    child: Column(children: [
                      Text(v.$1, style: _easyText.copyWith(fontSize: 34, color: ink)),
                      Text(v.$2, style: theme.textTheme.bodyMedium?.copyWith(color: sub)),
                    ]),
                  ),
                ),
              ],
            ]),
          ],
          if (!ask.help && _words.isNotEmpty && _messageTo == null) ...[
            const SizedBox(height: HallySpace.md),
            Text(l10n.easyVoiceHeard(_words), textAlign: TextAlign.center, style: theme.textTheme.bodyLarge?.copyWith(color: sub)),
          ],
        ];
        bottom = [
          button(const Key('easy.voice.yes'), ask.yesLabel, _yes,
              bg: ask.help ? (b == Brightness.dark ? HallyColors.cherryStrongDark : HallyColors.cherryStrong) : null,
              icon: ask.help ? HallyIcons.siren : HallyIcons.check),
          button(const Key('easy.voice.no'), ask.help ? l10n.easyVoiceHelpNo : l10n.easyVoiceNo, _close, outline: true),
          sayHint(ask.help && helpByVoiceYes ? l10n.easyVoiceHelpSayYes : l10n.easyVoiceSayYesNo),
        ];
      case _Stage.chooseMed:
        final now = DateTime.now();
        final open = [
          for (final m in widget.home.medications)
            if (m.openSlot(now) != null) m
        ];
        top = [
          big(l10n.easyVoiceWhichMed),
          const SizedBox(height: HallySpace.md),
          for (final m in open) button(Key('easy.voice.med.${m.id}'), m.name, () => _confirmMeds([m]), outline: true),
          button(const Key('easy.voice.med.all'), l10n.easyVoiceAllMeds, () => _confirmMeds(open)),
        ];
        bottom = [button(const Key('easy.voice.cancel'), l10n.easyVoiceCancel, _close, outline: true)];
      case _Stage.chooseContact:
        final contacts = _messageable(_chooseForMessage);
        top = [
          big(_chooseForMessage ? l10n.easyVoiceWhoMessage : l10n.easyVoiceWhoCall),
          const SizedBox(height: HallySpace.md),
          for (final c in contacts)
            Padding(
              padding: const EdgeInsets.only(top: HallySpace.sm + 4),
              child: Material(
                color: theme.colorScheme.surface,
                borderRadius: BorderRadius.circular(HallyRadius.lg),
                child: InkWell(
                  key: Key('easy.voice.contact.${c.to}'),
                  borderRadius: BorderRadius.circular(HallyRadius.lg),
                  onTap: () {
                    if (!_chooseForMessage) return _confirmCall(c);
                    final t = _pendingText ?? '';
                    t.isEmpty ? _askText(c) : _confirmMessage(c, t);
                  },
                  child: Padding(
                    padding: const EdgeInsets.all(HallySpace.sm + 4),
                    child: Row(children: [
                      HallyAvatar(name: c.party.name, size: 52),
                      const SizedBox(width: HallySpace.md),
                      Expanded(child: Text(c.party.name, style: _easyText.copyWith(fontSize: 22, fontWeight: FontWeight.w700, color: ink))),
                      Icon(_chooseForMessage ? HallyIcons.chatCircle : HallyIcons.phone, size: 30),
                    ]),
                  ),
                ),
              ),
            ),
        ];
        bottom = [button(const Key('easy.voice.cancel'), l10n.easyVoiceCancel, _close, outline: true)];
      case _Stage.unknown:
        Widget ex(String key, IconData icon, String label) => Padding(
              padding: const EdgeInsets.only(top: HallySpace.sm),
              child: Material(
                color: theme.colorScheme.surface,
                borderRadius: BorderRadius.circular(HallyRadius.md),
                child: InkWell(
                  key: Key('easy.voice.ex.$key'),
                  borderRadius: BorderRadius.circular(HallyRadius.md),
                  onTap: () => _example(key),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: HallySpace.md, vertical: HallySpace.sm + 4),
                    child: Row(children: [
                      Icon(icon, size: 26, color: HallyColors.accent(HallyColors.cherry, b)),
                      const SizedBox(width: HallySpace.sm + 4),
                      Expanded(child: Text(label, style: theme.textTheme.titleLarge?.copyWith(fontFamily: HallyFonts.body, fontWeight: FontWeight.w600))),
                    ]),
                  ),
                ),
              ),
            );
        final health = widget.home.consent != 'declined';
        top = [
          big(_words.trim().isEmpty ? l10n.easyVoiceNothing : l10n.easyVoiceUnknown),
          if (_words.trim().isNotEmpty) ...[
            const SizedBox(height: HallySpace.sm),
            Text(l10n.easyVoiceHeard(_words), textAlign: TextAlign.center, style: theme.textTheme.titleMedium?.copyWith(color: sub)),
          ],
          const SizedBox(height: HallySpace.md),
          Text(l10n.easyVoiceExamples, textAlign: TextAlign.center, style: theme.textTheme.titleMedium),
          const SizedBox(height: HallySpace.xs),
          ex('fine', HallyIcons.smiley, l10n.easyVoiceExFine),
          if (health) ex('med', HallyIcons.pill, l10n.easyVoiceExMed),
          if (health) ex('bp', HallyIcons.heartbeat, l10n.easyVoiceExBp),
          ex('call', HallyIcons.phone, l10n.easyVoiceExCall),
          ex('message', HallyIcons.chatCircle, l10n.easyVoiceExMessage),
          ex('help', HallyIcons.siren, l10n.easyVoiceExHelp),
        ];
        bottom = [
          button(const Key('easy.voice.again'), l10n.easyVoiceAgain, () => _listen(), icon: HallyIcons.microphone),
          button(const Key('easy.voice.cancel'), l10n.easyVoiceCancel, _close, outline: true),
        ];
      case _Stage.noMic:
        top = [
          const SizedBox(height: HallySpace.xl),
          Icon(HallyIcons.microphoneSlash, size: 64, color: sub),
          const SizedBox(height: HallySpace.md),
          Text(l10n.easyVoiceNoMic, textAlign: TextAlign.center, style: theme.textTheme.titleLarge?.copyWith(fontFamily: HallyFonts.body, height: 1.4)),
        ];
        bottom = [button(const Key('easy.voice.cancel'), l10n.easyHelpBack, _close, outline: true)];
      case _Stage.busy:
        top = [const SizedBox(height: 160), const Center(child: HallyLoading())];
        bottom = const [];
    }

    return MediaQuery(
      // Same large text as the Kolay mod home.
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear((MediaQuery.textScalerOf(context).scale(1) * 1.15).clamp(1.15, 1.6))),
      child: Scaffold(
        key: const Key('easy.voiceScreen'),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, box) => SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(HallySpace.lg, HallySpace.xl, HallySpace.lg, HallySpace.lg),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: box.maxHeight - HallySpace.xl - HallySpace.lg),
                child: IntrinsicHeight(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [...top, const Spacer(), ...bottom]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The pulsing microphone while listening. Tapping it ends listening early.
class _MicRing extends StatefulWidget {
  const _MicRing({required this.active, required this.onTap});

  final bool active;
  final VoidCallback onTap;

  @override
  State<_MicRing> createState() => _MicRingState();
}

class _MicRingState extends State<_MicRing> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));

  @override
  void initState() {
    super.initState();
    if (widget.active && !_reduceMotion) _pulse.repeat(reverse: true);
  }

  bool get _reduceMotion => WidgetsBinding.instance.platformDispatcher.accessibilityFeatures.disableAnimations;

  @override
  void didUpdateWidget(covariant _MicRing old) {
    super.didUpdateWidget(old);
    if (widget.active && !_pulse.isAnimating && !_reduceMotion) _pulse.repeat(reverse: true);
    if (!widget.active) _pulse.stop();
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final b = Theme.of(context).brightness;
    final brand = HallyColors.accent(HallyColors.cherry, b);
    return GestureDetector(
      key: const Key('easy.voice.mic'),
      onTap: widget.onTap,
      child: AnimatedBuilder(
        animation: _pulse,
        builder: (context, _) => Container(
          width: 170,
          height: 170,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: HallyColors.softOf(HallyColors.cherry, b),
            boxShadow: [BoxShadow(color: brand.withValues(alpha: 0.10 + 0.08 * _pulse.value), spreadRadius: 14 + 18 * _pulse.value)],
          ),
          child: Center(
            child: Container(
              width: 110,
              height: 110,
              decoration: BoxDecoration(color: brand, shape: BoxShape.circle),
              child: Icon(HallyIcons.microphone, size: 52, color: b == Brightness.dark ? HallyColors.canvasDark : Colors.white),
            ),
          ),
        ),
      ),
    );
  }
}

/// "Söyleyerek doldur" on the "Tansiyon yaz" sheet: listens once and fills the boxes; the person still taps Kaydet.
class EasyDictateButton extends ConsumerStatefulWidget {
  const EasyDictateButton({super.key, required this.onReading});

  /// Big, small and pulse as said ("12", "8", "72"); any may be null.
  final void Function(String? big, String? small, String? pulse) onReading;

  @override
  ConsumerState<EasyDictateButton> createState() => _EasyDictateButtonState();
}

class _EasyDictateButtonState extends ConsumerState<EasyDictateButton> {
  bool _listening = false;
  String _words = '';
  late final VoiceInput _voice = ref.read(voiceInputProvider);

  @override
  void initState() {
    super.initState();
    _voice;
  }

  @override
  void dispose() {
    if (_listening) unawaited(_voice.cancel());
    super.dispose();
  }

  Future<void> _tap() async {
    final voice = _voice;
    final l10n = AppLocalizations.of(context);
    final lang = _lang(context);
    if (_listening) return voice.stop();
    final messenger = ScaffoldMessenger.of(context);
    if (!await voice.ensureReady()) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.easyVoiceNoMic, style: const TextStyle(fontSize: 18))));
      return;
    }
    if (!mounted) return;
    setState(() {
      _listening = true;
      _words = '';
    });
    await voice.listen(
      localeId: voiceLocaleFor(lang),
      onText: (w) {
        if (mounted) setState(() => _words = w);
      },
      onDone: (w) {
        if (!mounted) return;
        setState(() => _listening = false);
        final r = parseBloodPressure(w, lang);
        if (r.big == null && r.pulse == null) {
          messenger.showSnackBar(SnackBar(content: Text(l10n.easyVoiceBpUnclear, style: const TextStyle(fontSize: 18))));
          return;
        }
        HapticFeedback.selectionClick();
        widget.onReading(r.big, r.small, r.pulse);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final b = Theme.of(context).brightness;
    final brand = HallyColors.accent(HallyColors.cherry, b);
    return OutlinedButton.icon(
      key: const Key('easy.measure.voice'),
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(60),
        side: BorderSide(color: brand, width: 2.5),
        foregroundColor: brand,
        backgroundColor: _listening ? HallyColors.softOf(HallyColors.cherry, b) : null,
      ),
      onPressed: _tap,
      icon: Icon(HallyIcons.microphone, size: 26, color: brand),
      label: Text(
        _listening ? (_words.isEmpty ? l10n.easyVoiceListening : _words) : l10n.easyVoiceDictate,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: _easyText.copyWith(fontSize: 21),
      ),
    );
  }
}
