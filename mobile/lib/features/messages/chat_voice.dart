import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../../core/design/tokens.dart';
import '../../l10n/gen/app_localizations.dart';
import '../privacy/ai_consent.dart';
import 'package:hally/core/design/icons.dart';

/// Voice messages: up to two minutes, recorded as AAC (M4A, mono, 32 kbit/s: about 240 KB a minute).
const voiceMaxDuration = Duration(minutes: 2);

/// Shorter recordings are dropped as a slip of the finger.
const voiceMinDuration = Duration(seconds: 1);

/// Loudness bars kept with a message (the server stores up to 48 digits 0-9).
const voiceWaveformBars = 48;

/// A finished recording, ready to upload.
class VoiceClip {
  const VoiceClip({required this.bytes, required this.duration, required this.waveform});

  final Uint8List bytes;
  final Duration duration;

  /// Loudness bars, 0-9 each.
  final List<int> waveform;

  String get fileName => 'voice.m4a';
  String get contentType => 'audio/mp4';
  String get waveformText => waveform.join();

  /// Squeezes the loudness samples (0..1) taken while recording into [voiceWaveformBars] bars of 0-9.
  static List<int> barsFrom(List<double> levels, [int bars = voiceWaveformBars]) {
    if (levels.isEmpty) return List.filled(bars, 0);
    return [
      for (var i = 0; i < bars; i++)
        () {
          final from = (i * levels.length / bars).floor();
          final to = math.max(from + 1, ((i + 1) * levels.length / bars).floor());
          final slice = levels.sublist(from.clamp(0, levels.length - 1), to.clamp(1, levels.length));
          final peak = slice.reduce(math.max);
          return (peak * 9).round().clamp(0, 9);
        }(),
    ];
  }

  /// Bars from the server's digits; an even low line when there are none.
  static List<int> parseBars(String? waveform) {
    final digits = [
      for (final c in (waveform ?? '').split(''))
        if (int.tryParse(c) case final d?) d
    ];
    return digits.isEmpty ? List.filled(32, 2) : digits;
  }
}

/// The microphone. Overridden in tests.
abstract interface class VoiceRecorder {
  /// Starts recording; false when the microphone may not be used.
  Future<bool> start();

  /// Loudness while recording, 0..1, about ten times a second.
  Stream<double> get levels;

  /// Stops and returns the recording.
  Future<Uint8List?> stop();

  /// Stops and throws the recording away.
  Future<void> cancel();

  Future<void> dispose();
}

class DeviceVoiceRecorder implements VoiceRecorder {
  final _recorder = AudioRecorder();
  String? _path;

  @override
  Future<bool> start() async {
    if (!await _recorder.hasPermission()) return false;
    final dir = await getTemporaryDirectory();
    _path = '${dir.path}/hally-voice-${DateTime.now().microsecondsSinceEpoch}.m4a';
    await _recorder.start(
      const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 32000, sampleRate: 22050, numChannels: 1, noiseSuppress: true),
      path: _path!,
    );
    return true;
  }

  @override
  Stream<double> get levels => _recorder
      .onAmplitudeChanged(const Duration(milliseconds: 100))
      // dBFS: -50 and quieter is silence, 0 is as loud as it gets.
      .map((a) => ((a.current + 50) / 50).clamp(0.0, 1.0).toDouble());

  @override
  Future<Uint8List?> stop() async {
    final path = await _recorder.stop() ?? _path;
    if (path == null) return null;
    final file = File(path);
    if (!await file.exists()) return null;
    final bytes = await file.readAsBytes();
    unawaited(file.delete().then((_) {}, onError: (Object _) {}));
    return bytes;
  }

  @override
  Future<void> cancel() => _recorder.cancel();

  @override
  Future<void> dispose() => _recorder.dispose();
}

final voiceRecorderProvider = Provider<VoiceRecorder Function()>((ref) => DeviceVoiceRecorder.new);

/// Measures how long a recording runs. Overridden in tests, where time is faked.
final voiceStopwatchProvider = Provider<Stopwatch Function()>((ref) => Stopwatch.new);

/// The speaker. Overridden in tests.
abstract interface class VoicePlayer {
  Future<void> play(Uint8List bytes, String contentType);
  Future<void> pause();
  Future<void> resume();
  Future<void> stop();
  Stream<Duration> get position;
  Stream<void> get completed;
}

class DeviceVoicePlayer implements VoicePlayer {
  final _player = AudioPlayer();

  @override
  Future<void> play(Uint8List bytes, String contentType) => _player.play(BytesSource(bytes, mimeType: contentType));

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> resume() => _player.resume();

  @override
  Future<void> stop() => _player.stop();

  @override
  Stream<Duration> get position => _player.onPositionChanged;

  @override
  Stream<void> get completed => _player.onPlayerComplete;
}

final voicePlayerProvider = Provider<VoicePlayer>((ref) => DeviceVoicePlayer());

/// What is playing: one voice message at a time across the app.
class VoicePlaybackState {
  const VoicePlaybackState({this.messageId, this.playing = false, this.loading = false, this.position = Duration.zero});

  final String? messageId;
  final bool playing;
  final bool loading;
  final Duration position;
}

class VoicePlayback extends Notifier<VoicePlaybackState> {
  StreamSubscription<Duration>? _pos;
  StreamSubscription<void>? _done;

  VoicePlayer get _player => ref.read(voicePlayerProvider);

  @override
  VoicePlaybackState build() {
    ref.onDispose(() {
      _pos?.cancel();
      _done?.cancel();
    });
    return const VoicePlaybackState();
  }

  void _listen() {
    _pos ??= _player.position.listen((p) {
      if (state.messageId != null) state = VoicePlaybackState(messageId: state.messageId, playing: state.playing, position: p);
    });
    _done ??= _player.completed.listen((_) => state = const VoicePlaybackState());
  }

  /// Plays, pauses or resumes [messageId]. Another message that was playing stops.
  Future<void> toggle(String messageId, Future<Uint8List> Function() load) async {
    _listen();
    final s = state;
    if (s.messageId == messageId && !s.loading) {
      if (s.playing) {
        state = VoicePlaybackState(messageId: messageId, position: s.position);
        await _player.pause();
      } else {
        state = VoicePlaybackState(messageId: messageId, playing: true, position: s.position);
        await _player.resume();
      }
      return;
    }
    if (s.messageId != null) await _player.stop();
    state = VoicePlaybackState(messageId: messageId, loading: true);
    try {
      final bytes = await load();
      if (state.messageId != messageId) return; // another message was tapped meanwhile
      state = VoicePlaybackState(messageId: messageId, playing: true);
      await _player.play(bytes, 'audio/mp4');
    } catch (_) {
      if (state.messageId == messageId) state = const VoicePlaybackState();
      rethrow;
    }
  }

  Future<void> stopAll() async {
    if (state.messageId == null) return;
    state = const VoicePlaybackState();
    await _player.stop();
  }
}

final voicePlaybackProvider = NotifierProvider<VoicePlayback, VoicePlaybackState>(VoicePlayback.new);

String voiceTime(Duration d) {
  final s = (d.inMilliseconds / 1000).round();
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

/// The recording strip that takes the place of the message box: a soft pulsing dot, the time, live bars,
/// "Vazgeç" (trash) and send. Recording starts as soon as it appears and stops by itself at two minutes.
class VoiceRecorderBar extends ConsumerStatefulWidget {
  const VoiceRecorderBar({super.key, required this.onSend, required this.onClose, this.large = false});

  /// A finished recording to upload.
  final ValueChanged<VoiceClip> onSend;

  /// Closed without sending. [message] explains why, when there is a reason to tell.
  final void Function(String? message) onClose;

  /// Child mode: bigger buttons and time.
  final bool large;

  @override
  ConsumerState<VoiceRecorderBar> createState() => _VoiceRecorderBarState();
}

class _VoiceRecorderBarState extends ConsumerState<VoiceRecorderBar> {
  late final VoiceRecorder _recorder = ref.read(voiceRecorderProvider)();
  final _levels = <double>[];
  late final Stopwatch _watch = ref.read(voiceStopwatchProvider)();
  StreamSubscription<double>? _levelSub;
  Timer? _tick;
  bool _started = false;
  bool _atLimit = false;
  bool _finishing = false;

  @override
  void initState() {
    super.initState();
    unawaited(ref.read(voicePlaybackProvider.notifier).stopAll());
    _start();
  }

  Future<void> _start() async {
    bool ok;
    try {
      ok = await _recorder.start();
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    if (!ok) {
      widget.onClose(AppLocalizations.of(context).chatVoicePermission);
      return;
    }
    HapticFeedback.selectionClick();
    _watch.start();
    _levelSub = _recorder.levels.listen((v) => _levels.add(v));
    _tick = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (!mounted) return;
      if (_watch.elapsed >= voiceMaxDuration && !_atLimit) {
        _watch.stop();
        _atLimit = true;
        _levelSub?.cancel();
        HapticFeedback.selectionClick();
      }
      setState(() {});
    });
    setState(() => _started = true);
  }

  @override
  void dispose() {
    _tick?.cancel();
    _levelSub?.cancel();
    if (!_finishing) unawaited(_recorder.cancel().catchError((Object _) {}));
    unawaited(_recorder.dispose().catchError((Object _) {}));
    super.dispose();
  }

  Future<void> _cancel() async {
    _finishing = true;
    _tick?.cancel();
    await _recorder.cancel().catchError((Object _) {});
    if (mounted) widget.onClose(null);
  }

  Future<void> _send() async {
    if (_finishing || !_started) return;
    final l10n = AppLocalizations.of(context);
    _finishing = true;
    _tick?.cancel();
    _watch.stop();
    final duration = _watch.elapsed > voiceMaxDuration ? voiceMaxDuration : _watch.elapsed;
    Uint8List? bytes;
    try {
      bytes = await _recorder.stop();
    } catch (_) {
      bytes = null;
    }
    if (!mounted) return;
    if (bytes == null || bytes.isEmpty || duration < voiceMinDuration) {
      widget.onClose(l10n.chatVoiceTooShort);
      return;
    }
    widget.onSend(VoiceClip(bytes: bytes, duration: duration, waveform: VoiceClip.barsFrom(_levels)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final elapsed = _watch.elapsed > voiceMaxDuration ? voiceMaxDuration : _watch.elapsed;
    // A slow breathing dot (one breath every two seconds), driven by the clock instead of a looping animation.
    final breath = _atLimit ? 1.0 : 0.45 + 0.55 * (0.5 + 0.5 * math.cos(elapsed.inMilliseconds / 1000 * math.pi));
    final size = widget.large ? 54.0 : 44.0;
    final recent = _levels.length > 28 ? _levels.sublist(_levels.length - 28) : _levels;
    return Container(
      key: const Key('voice.recorder'),
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
      decoration: BoxDecoration(
        color: HallyColors.softOf(HallyColors.cherry, theme.brightness),
        borderRadius: BorderRadius.circular(size / 2 + 4),
      ),
      child: Row(children: [
        IconButton(
          key: const Key('voice.cancel'),
          tooltip: l10n.chatVoiceCancel,
          iconSize: widget.large ? 28 : 24,
          onPressed: _finishing ? null : _cancel,
          icon: const Icon(HallyIcons.trash),
        ),
        Opacity(
          opacity: breath,
          child: Container(width: 10, height: 10, decoration: const BoxDecoration(color: HallyColors.cherry, shape: BoxShape.circle)),
        ),
        const SizedBox(width: 8),
        Text(
          voiceTime(elapsed),
          key: const Key('voice.elapsed'),
          style: (widget.large ? theme.textTheme.titleLarge : theme.textTheme.titleMedium)
              ?.copyWith(fontFeatures: const [FontFeature.tabularFigures()], fontWeight: FontWeight.w600),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _atLimit
              ? Text(l10n.chatVoiceLimit, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall)
              : Semantics(
                  label: l10n.chatVoiceRecording,
                  child: SizedBox(
                      height: 28,
                      child: _Bars(bars: [for (final v in recent) (v * 9).round()], count: 28, color: HallyColors.cherry, alignEnd: true)),
                ),
        ),
        const SizedBox(width: 6),
        SizedBox(
          width: size,
          height: size,
          child: IconButton.filled(
            key: const Key('voice.send'),
            tooltip: l10n.chatVoiceSend,
            onPressed: _started && !_finishing ? _send : null,
            icon: Icon(HallyIcons.paperPlaneRight, size: widget.large ? 26 : 22, color: Colors.white),
          ),
        ),
      ]),
    );
  }
}

/// A voice message inside a chat bubble: play/pause, loudness bars that fill as it plays, and the length.
/// With [onTranscribe], a "Metne çevir" link turns it into text (after AI consent); a text someone already made shows
/// right away.
class VoiceMessageView extends ConsumerStatefulWidget {
  const VoiceMessageView({
    super.key,
    required this.messageId,
    required this.duration,
    required this.waveform,
    required this.load,
    required this.onDark,
    this.large = false,
    this.transcript,
    this.onTranscribe,
  });

  final String messageId;
  final Duration duration;
  final String? waveform;
  final Future<Uint8List> Function() load;

  /// On a cherry (sent) bubble: light colours.
  final bool onDark;
  final bool large;

  /// The text, when someone in the chat already turned the message into text.
  final String? transcript;

  /// Turns the message into text on the server. Null hides "Metne çevir" (child mode).
  final Future<String> Function()? onTranscribe;

  @override
  ConsumerState<VoiceMessageView> createState() => _VoiceMessageViewState();
}

class _VoiceMessageViewState extends ConsumerState<VoiceMessageView> {
  String? _text;
  bool _transcribing = false;

  @override
  void initState() {
    super.initState();
    _text = widget.transcript;
  }

  @override
  void didUpdateWidget(VoiceMessageView old) {
    super.didUpdateWidget(old);
    if (widget.transcript != null && _text == null) _text = widget.transcript;
  }

  Future<void> _transcribe() async {
    final transcribe = widget.onTranscribe;
    if (transcribe == null || _transcribing) return;
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    // The recording goes to the AI service, so the same consent as "Hally'ye sor" is needed.
    if (!await ensureAiConsent(context, ref) || !mounted) return;
    setState(() => _transcribing = true);
    try {
      final text = await transcribe();
      if (mounted) setState(() => _text = text);
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.chatVoiceToTextFailed)));
    } finally {
      if (mounted) setState(() => _transcribing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final messageId = widget.messageId;
    final duration = widget.duration;
    final onDark = widget.onDark;
    final large = widget.large;
    final playback = ref.watch(voicePlaybackProvider);
    final current = playback.messageId == messageId;
    final playing = current && playback.playing;
    final loading = current && playback.loading;
    final progress = !current || duration.inMilliseconds == 0 ? 0.0 : (playback.position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);
    final fg = onDark ? Colors.white : theme.colorScheme.onSurface;
    final muted = onDark ? Colors.white70 : theme.colorScheme.onSurfaceVariant;
    final accent = onDark ? Colors.white : HallyColors.cherryStrong;
    final button = large ? 48.0 : 40.0;
    final bars = VoiceClip.parseBars(widget.waveform);
    final width = large ? 250.0 : 220.0;

    Future<void> toggle() async {
      try {
        await ref.read(voicePlaybackProvider.notifier).toggle(messageId, widget.load);
      } catch (_) {
        if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.chatVoicePlayFailed)));
      }
    }

    final text = _text;
    return SizedBox(
      width: width,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          Material(
            color: onDark ? Colors.white.withValues(alpha: 0.2) : HallyColors.softOf(HallyColors.cherry, theme.brightness),
            shape: const CircleBorder(),
            child: InkWell(
              key: Key('voice.play.$messageId'),
              customBorder: const CircleBorder(),
              onTap: toggle,
              child: Tooltip(
                message: playing ? l10n.chatVoicePause : l10n.chatVoicePlay,
                child: SizedBox(
                  width: button,
                  height: button,
                  child: loading
                      ? Padding(padding: const EdgeInsets.all(12), child: CircularProgressIndicator(strokeWidth: 2, color: accent))
                      : Icon(playing ? HallyIcons.pause : HallyIcons.play, color: accent, size: large ? 26 : 22),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              SizedBox(
                height: large ? 30 : 26,
                child: _Bars(bars: bars, count: bars.length, color: accent, faded: fg.withValues(alpha: 0.32), progress: progress),
              ),
              const SizedBox(height: 2),
              Text(
                current && (playing || playback.position > Duration.zero) ? voiceTime(playback.position) : voiceTime(duration),
                key: Key('voice.length.$messageId'),
                style: theme.textTheme.labelSmall?.copyWith(color: muted),
              ),
            ]),
          ),
        ]),
        if (text == null && widget.onTranscribe != null)
          Padding(
            padding: EdgeInsets.only(top: 4, left: button + 6),
            child: InkWell(
              key: Key('voice.toText.$messageId'),
              borderRadius: BorderRadius.circular(8),
              onTap: _transcribing ? null : _transcribe,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (_transcribing)
                    SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.5, color: accent))
                  else
                    Icon(HallyIcons.subtitles, size: 16, color: accent),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(_transcribing ? l10n.chatVoiceTranscribing : l10n.chatVoiceToText,
                        overflow: TextOverflow.ellipsis, style: theme.textTheme.labelMedium?.copyWith(color: accent, fontWeight: FontWeight.w600)),
                  ),
                ]),
              ),
            ),
          ),
        if (text != null)
          Container(
            key: Key('voice.text.$messageId'),
            width: double.infinity,
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.only(top: 8),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: fg.withValues(alpha: 0.18)))),
            child: Text(
              text.isEmpty ? l10n.chatVoiceNoSpeech : text,
              style: (large ? theme.textTheme.bodyLarge : theme.textTheme.bodyMedium)
                  ?.copyWith(color: text.isEmpty ? muted : fg, fontStyle: text.isEmpty ? FontStyle.italic : null),
            ),
          ),
      ]),
    );
  }
}

/// Thin rounded loudness bars. With [progress], bars before it are [color] and the rest [faded].
class _Bars extends StatelessWidget {
  const _Bars({required this.bars, required this.count, required this.color, this.faded, this.progress, this.alignEnd = false});

  final List<int> bars;
  final int count;
  final Color color;
  final Color? faded;
  final double? progress;
  final bool alignEnd;

  @override
  Widget build(BuildContext context) => CustomPaint(
        painter: _BarsPainter(bars: bars, count: count, color: color, faded: faded ?? color, progress: progress, alignEnd: alignEnd),
        size: Size.infinite,
      );
}

class _BarsPainter extends CustomPainter {
  _BarsPainter({required this.bars, required this.count, required this.color, required this.faded, this.progress, required this.alignEnd});

  final List<int> bars;
  final int count;
  final Color color;
  final Color faded;
  final double? progress;
  final bool alignEnd;

  @override
  void paint(Canvas canvas, Size size) {
    if (count == 0) return;
    final slot = size.width / count;
    final width = math.max(2.0, math.min(3.0, slot * 0.55));
    final paint = Paint()..strokeCap = StrokeCap.round;
    final offset = alignEnd ? count - bars.length : 0;
    for (var i = 0; i < bars.length && i < count; i++) {
      final level = bars[i].clamp(0, 9);
      final h = math.max(width, size.height * (0.12 + 0.88 * level / 9));
      final x = (i + offset) * slot + slot / 2;
      final played = progress == null ? true : (i + 0.5) / bars.length <= progress!;
      paint
        ..color = progress == null ? color : (played ? color : faded)
        ..strokeWidth = width;
      canvas.drawLine(Offset(x, (size.height - h) / 2 + width / 2), Offset(x, (size.height + h) / 2 - width / 2), paint);
    }
  }

  @override
  bool shouldRepaint(_BarsPainter old) =>
      old.progress != progress || old.bars.length != bars.length || old.color != color || old.faded != faded || !_same(old.bars, bars);

  static bool _same(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
