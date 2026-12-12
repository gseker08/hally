import 'dart:async';

import 'package:flutter/material.dart' hide ConnectionState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:livekit_client/livekit_client.dart';

import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import 'call_controller.dart';
import 'calls_repository.dart';
import 'package:hally/core/design/icons.dart';

/// Wraps the whole app (MaterialApp.builder): the call screen covers everything while a call rings or runs.
class CallOverlay extends ConsumerWidget {
  const CallOverlay({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active = ref.watch(callControllerProvider.select((s) => s.active));
    return Stack(
      children: [
        child,
        if (active) const Positioned.fill(child: CallScreen()),
      ],
    );
  }
}

const _deep = Color(0xFF914057);
const _night = Color(0xFF2E2328);
const _endGrey = Color(0xFF4A3A40);

String callErrorText(AppLocalizations l10n, String? code) => switch (code) {
      'call.unavailable' => l10n.callErrorUnavailable,
      'call.child_quiet_hours' => l10n.callErrorQuiet,
      'call.full' => l10n.callErrorFull,
      'call.connect_failed' => l10n.callErrorConnect,
      _ => l10n.callErrorGeneric,
    };

class CallScreen extends ConsumerWidget {
  const CallScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(callControllerProvider);
    return Material(
      color: _night,
      child: switch (state.phase) {
        CallPhase.incoming => _Incoming(state: state),
        CallPhase.inCall when state.room != null => _InRoom(state: state, room: state.room!),
        _ => _Waiting(state: state),
      },
    );
  }
}

/// The other side of a call as this phone sees it: the caller for an incoming call, otherwise the person called
/// (or the family for a family call).
String _otherName(CallState s) {
  final call = s.call;
  if (call == null) return '';
  if (call.caller.identity != s.identity) return call.caller.name;
  return call.callee?.name ?? '';
}

class _Gradient extends StatelessWidget {
  const _Gradient({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [_deep, Color(0xFF5E2A3B), Color(0xFF3A2530)],
          ),
        ),
        child: SafeArea(child: SizedBox.expand(child: child)),
      );
}

class _BigAvatar extends StatelessWidget {
  const _BigAvatar({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(22),
        decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.white.withValues(alpha: 0.12), width: 2)),
        child: Container(
          decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.white.withValues(alpha: 0.35), width: 4)),
          child: HallyAvatar(name: name, size: 128),
        ),
      );
}

class _Incoming extends ConsumerWidget {
  const _Incoming({required this.state});

  final CallState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final call = state.call!;
    final controller = ref.read(callControllerProvider.notifier);
    final title = call.isFamily ? l10n.callIncomingFamily : (call.video ? l10n.callIncomingVideo : l10n.callIncomingVoice);
    final joinRunning = call.isFamily && !call.isRinging;
    return _Gradient(
      child: Column(
        children: [
          const Spacer(),
          Text(title, style: const TextStyle(color: Colors.white70, fontSize: 15, fontWeight: FontWeight.w600)),
          const SizedBox(height: 28),
          _BigAvatar(name: call.caller.name),
          const SizedBox(height: 26),
          Text(call.caller.name,
              key: const Key('call.incoming.name'),
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontFamily: HallyFonts.display, fontWeight: FontWeight.w700, fontSize: 32)),
          const SizedBox(height: 6),
          Text(l10n.callIsCalling, style: const TextStyle(color: Colors.white70, fontSize: 15)),
          const Spacer(flex: 2),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 36),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _RoundButton(
                  key: const Key('call.decline'),
                  icon: HallyIcons.phoneDisconnect,
                  label: l10n.callDecline,
                  color: _endGrey,
                  border: true,
                  size: 76,
                  onTap: controller.decline,
                ),
                _RoundButton(
                  key: const Key('call.accept'),
                  icon: call.video ? HallyIcons.videoCamera : HallyIcons.phone,
                  label: joinRunning ? l10n.callJoin : l10n.callAccept,
                  color: HallyColors.sage,
                  size: 76,
                  onTap: controller.accept,
                ),
              ],
            ),
          ),
          const SizedBox(height: 48),
        ],
      ),
    );
  }
}

/// Calling someone, connecting, or the short "ended" page.
class _Waiting extends ConsumerWidget {
  const _Waiting({required this.state});

  final CallState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final controller = ref.read(callControllerProvider.notifier);
    final call = state.call;
    final name = call == null ? '' : (call.isFamily ? l10n.callFamily : _otherName(state));
    final ended = state.phase == CallPhase.ended;
    final status = ended
        ? (state.error != null
            ? callErrorText(l10n, state.error)
            : call?.isDeclined == true
                ? l10n.callDeclined
                : call?.isMissed == true
                    ? l10n.callNoAnswer
                    : l10n.callEnded)
        : (call == null || state.phase == CallPhase.connecting && call.caller.identity != state.identity ? l10n.callConnecting : l10n.callCalling);
    return _Gradient(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: ended ? controller.dismiss : null,
        child: Column(
          children: [
            const Spacer(),
            _BigAvatar(name: name.isEmpty ? '·' : name),
            const SizedBox(height: 26),
            Text(name,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontFamily: HallyFonts.display, fontWeight: FontWeight.w700, fontSize: 30)),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Text(status, key: const Key('call.status'), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70, fontSize: 15)),
            ),
            const Spacer(flex: 2),
            if (!ended)
              _RoundButton(
                key: const Key('call.end'),
                icon: HallyIcons.phoneDisconnect,
                label: l10n.callEnd,
                color: _endGrey,
                border: true,
                size: 76,
                onTap: controller.hangUp,
              ),
            const SizedBox(height: 48),
          ],
        ),
      ),
    );
  }
}

class _InRoom extends ConsumerStatefulWidget {
  const _InRoom({required this.state, required this.room});

  final CallState state;
  final Room room;

  @override
  ConsumerState<_InRoom> createState() => _InRoomState();
}

class _InRoomState extends ConsumerState<_InRoom> {
  Timer? _tick;
  Offset _pip = const Offset(16, 84);

  /// The short note after the light comes on ("Ekran ışığı açık…" / "Fener açık").
  String? _lightNote;
  DateTime? _lightNoteUntil;

  Future<void> _toggleLight(AppLocalizations l10n) async {
    final controller = ref.read(callControllerProvider.notifier);
    final front = widget.state.frontCamera;
    await controller.toggleLight();
    if (!mounted) return;
    final on = ref.read(callControllerProvider).lightOn;
    setState(() {
      _lightNote = on ? (front ? l10n.callLightScreenOn : l10n.callLightTorchOn) : null;
      _lightNoteUntil = on ? DateTime.now().add(const Duration(seconds: 3)) : null;
    });
  }

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  String _clock() {
    final since = widget.state.call?.answeredAt?.toLocal() ?? DateTime.now();
    final d = DateTime.now().difference(since);
    String two(int n) => n.toString().padLeft(2, '0');
    return d.inHours > 0 ? '${d.inHours}:${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}' : '${two(d.inMinutes)}:${two(d.inSeconds % 60)}';
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final s = widget.state;
    final controller = ref.read(callControllerProvider.notifier);
    return ListenableBuilder(
      listenable: widget.room,
      builder: (context, _) {
        final remotes = widget.room.remoteParticipants.values.toList();
        final local = widget.room.localParticipant;
        final group = (s.call?.isFamily ?? false) || remotes.length > 1;
        final title = s.call?.isFamily == true ? l10n.callFamily : _otherName(s);
        final subtitle = group ? '${l10n.callPeople(remotes.length + 1)} · ${_clock()}' : _clock();
        final note = _lightNoteUntil != null && DateTime.now().isBefore(_lightNoteUntil!) ? _lightNote : null;
        // Front-camera light: the screen's edge glows warm white at full brightness; everything moves inside it.
        final inset = s.screenLight ? 26.0 : 0.0;
        final stack = Stack(
          children: [
            Positioned.fill(
              child: group
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(8, 84, 8, 120),
                      child: _Grid(participants: [if (local != null) local, ...remotes]),
                    )
                  : remotes.isEmpty
                      ? Center(child: _BigAvatar(name: title.isEmpty ? '·' : title))
                      : _Tile(participant: remotes.first, rounded: false),
            ),
            if (!group && local != null && s.cameraOn)
              Positioned(
                right: _pip.dx,
                top: _pip.dy,
                child: GestureDetector(
                  onPanUpdate: (d) => setState(() => _pip = Offset(_pip.dx - d.delta.dx, _pip.dy + d.delta.dy)),
                  child: Container(
                    width: 112,
                    height: 160,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: Colors.white70, width: 2),
                      boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 20, offset: Offset(0, 8))],
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: _Tile(participant: local, rounded: false, showName: false, mirror: s.frontCamera),
                  ),
                ),
              ),
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: Container(
                padding: EdgeInsets.fromLTRB(20, MediaQuery.paddingOf(context).top + 16, 20, 24),
                decoration: const BoxDecoration(
                    gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.black38, Colors.transparent])),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title, style: const TextStyle(color: Colors.white, fontFamily: HallyFonts.display, fontWeight: FontWeight.w700, fontSize: 20)),
                          Text(subtitle, style: const TextStyle(color: Colors.white70, fontSize: 13)),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                      decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(10)),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(HallyIcons.lock, color: Colors.white, size: 13),
                        const SizedBox(width: 4),
                        Text(l10n.callEncrypted, style: const TextStyle(color: Colors.white, fontSize: 12)),
                      ]),
                    ),
                  ],
                ),
              ),
            ),
            Positioned(
              left: 12,
              right: 12,
              bottom: MediaQuery.paddingOf(context).bottom + 16,
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 2),
                decoration: BoxDecoration(color: const Color(0xB8281C22), borderRadius: BorderRadius.circular(30)),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final b in <_RoundButton>[
                      _RoundButton(
                          key: const Key('call.mic'),
                          icon: s.micOn ? HallyIcons.microphone : HallyIcons.microphoneSlash,
                          label: l10n.callMute,
                          off: !s.micOn,
                          onTap: controller.toggleMic),
                      _RoundButton(
                          key: const Key('call.camera'),
                          icon: s.cameraOn ? HallyIcons.videoCamera : HallyIcons.videoCameraSlash,
                          label: l10n.callCamera,
                          off: !s.cameraOn,
                          onTap: controller.toggleCamera),
                      if (s.cameraOn) _RoundButton(icon: HallyIcons.cameraRotate, label: l10n.callFlip, onTap: controller.flipCamera),
                      if (!group)
                        _RoundButton(
                            icon: s.speakerOn ? HallyIcons.speakerHigh : HallyIcons.ear,
                            label: l10n.callSpeaker,
                            off: !s.speakerOn,
                            onTap: controller.toggleSpeaker),
                      if (s.canLight)
                        _RoundButton(
                            key: const Key('call.light'),
                            icon: s.frontCamera ? HallyIcons.sun : HallyIcons.flashlight,
                            label: s.frontCamera ? l10n.callLight : l10n.callTorch,
                            glow: s.lightOn,
                            onTap: () => _toggleLight(l10n)),
                      _RoundButton(
                        key: const Key('call.hangup'),
                        icon: HallyIcons.phoneDisconnect,
                        label: group ? l10n.callLeave : l10n.callEnd,
                        color: _endGrey,
                        border: true,
                        onTap: controller.hangUp,
                      ),
                    ])
                      Expanded(child: b),
                  ],
                ),
              ),
            ),
            if (note != null)
              Positioned(
                left: 0,
                right: 0,
                bottom: MediaQuery.paddingOf(context).bottom + 124,
                child: Center(
                  child: Container(
                    key: const Key('call.light.note'),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(color: const Color(0xD1281C22), borderRadius: BorderRadius.circular(14)),
                    child: Text(note, style: const TextStyle(color: Colors.white, fontSize: 12.5)),
                  ),
                ),
              ),
          ],
        );
        return AnimatedContainer(
          key: const Key('call.ringLight'),
          duration: const Duration(milliseconds: 220),
          color: s.screenLight ? HallyColors.ringLight : _night,
          padding: EdgeInsets.all(inset),
          child: ClipRRect(borderRadius: BorderRadius.circular(inset > 0 ? 22 : 0), child: ColoredBox(color: _night, child: stack)),
        );
      },
    );
  }
}

class _Grid extends StatelessWidget {
  const _Grid({required this.participants});

  final List<Participant> participants;

  @override
  Widget build(BuildContext context) {
    final columns = participants.length <= 2 ? 1 : 2;
    final rows = (participants.length / columns).ceil();
    return LayoutBuilder(builder: (context, box) {
      const gap = 8.0;
      final height = (box.maxHeight - gap * (rows - 1)) / rows;
      final width = (box.maxWidth - gap * (columns - 1)) / columns;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final p in participants) SizedBox(width: width, height: height, child: _Tile(participant: p, mirror: p is LocalParticipant)),
        ],
      );
    });
  }
}

/// One person's video, or their initial when the camera is off. The speaker's frame glows.
class _Tile extends StatelessWidget {
  const _Tile({required this.participant, this.rounded = true, this.showName = true, this.mirror = false});

  final Participant participant;
  final bool rounded;
  final bool showName;
  final bool mirror;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: participant,
      builder: (context, _) {
        final pub = participant.videoTrackPublications.where((p) => p.source == TrackSource.camera).firstOrNull;
        final track = pub?.track;
        final showVideo = track is VideoTrack && !(pub?.muted ?? true);
        final name = participant.name.isEmpty ? participant.identity : participant.name;
        return Container(
          decoration: BoxDecoration(
            color: _endGrey,
            borderRadius: rounded ? BorderRadius.circular(22) : null,
            border: rounded && participant.isSpeaking ? Border.all(color: HallyColors.peachPastel, width: 3) : null,
          ),
          clipBehavior: rounded ? Clip.antiAlias : Clip.none,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (showVideo)
                VideoTrackRenderer(track, fit: VideoViewFit.cover, mirrorMode: mirror ? VideoViewMirrorMode.mirror : VideoViewMirrorMode.off)
              else
                Center(child: HallyAvatar(name: name, size: 76)),
              if (showName && rounded)
                Positioned(
                  left: 10,
                  bottom: 10,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(color: Colors.black38, borderRadius: BorderRadius.circular(10)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      if (participant.isMuted)
                        const Padding(padding: EdgeInsets.only(right: 4), child: Icon(HallyIcons.microphoneSlash, color: Colors.white, size: 14)),
                      Text(showVideo ? name : l10n.callCameraOff(name),
                          style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w700)),
                    ]),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.color,
    this.border = false,
    this.off = false,
    this.glow = false,
    this.size = 58,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? color;
  final bool border;

  /// Switched off (mute, camera off): white circle with a dark icon.
  final bool off;

  /// Switched on and lighting ("Işık", "Fener"): warm white circle with a soft glow.
  final bool glow;
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        child: GestureDetector(
          onTap: onTap,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: size,
                height: size,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: glow ? HallyColors.ringLight : (off ? Colors.white : (color ?? Colors.white.withValues(alpha: 0.16))),
                  border: border ? Border.all(color: Colors.white54, width: 2) : null,
                  boxShadow: glow ? [BoxShadow(color: HallyColors.ringLight.withValues(alpha: 0.7), blurRadius: 22, spreadRadius: 3)] : null,
                ),
                child: Icon(icon, color: off || glow ? _deep : Colors.white, size: size * 0.42),
              ),
              const SizedBox(height: 8),
              ExcludeSemantics(
                // Six buttons share a narrow bar: a long label ("Hoparlör", "Lautsprecher") shrinks to fit.
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(label, maxLines: 1, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
                ),
              ),
            ],
          ),
        ),
      );
}

/// "Sesli arama" / "Görüntülü arama" from anywhere (a chat header, a contact list). Shows why when it fails.
Future<void> startCall(BuildContext context, WidgetRef ref, String to, {required bool video}) async {
  await ref.read(callControllerProvider.notifier).start(to, video: video);
}

/// The call card in a chat: a past call, a missed call with "Geri ara".
class CallCard extends ConsumerWidget {
  const CallCard({super.key, required this.call, required this.myIdentity, this.onCallBack});

  final CallInfo call;
  final String? myIdentity;
  final VoidCallback? onCallBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final missedByMe = (call.isMissed || call.isDeclined) && call.caller.identity != myIdentity;
    final title = call.isFamily
        ? l10n.callCardFamily
        : call.isMissed
            ? (call.video ? l10n.callCardMissedVideo : l10n.callCardMissedVoice)
            : call.isDeclined
                ? l10n.callCardDeclined
                : (call.video ? l10n.callCardVideo : l10n.callCardVoice);
    final time = MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(call.startedAt.toLocal()), alwaysUse24HourFormat: true);
    final d = call.durationSeconds;
    final sub = [
      if (missedByMe) call.caller.name,
      time,
      if (d != null && d > 0) l10n.callDuration(d ~/ 60, d % 60),
    ].join(' · ');
    final tint = missedByMe ? HallyColors.peach : HallyColors.sage;
    return Center(
      child: Container(
        key: Key('call.card.${call.id}'),
        width: MediaQuery.sizeOf(context).width * 0.86,
        margin: const EdgeInsets.symmetric(vertical: 6),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: theme.colorScheme.outlineVariant),
        ),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(color: HallyColors.softOf(tint, theme.brightness), borderRadius: BorderRadius.circular(12)),
              child: Icon(
                missedByMe ? HallyIcons.phoneX : (call.video ? HallyIcons.videoCamera : HallyIcons.phone),
                color: HallyColors.readableOn(tint, theme.brightness),
                size: 20,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700)),
                  Text(sub, style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                ],
              ),
            ),
            if (missedByMe && onCallBack != null) TextButton(key: const Key('call.callBack'), onPressed: onCallBack, child: Text(l10n.callCallBack)),
          ],
        ),
      ),
    );
  }
}
