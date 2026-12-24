import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_repository.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../calls/call_controller.dart';
import '../calls/call_screen.dart' show CallCard;
import '../album/album.dart';
import '../calls/calls_repository.dart';
import '../family/family_photos.dart';
import '../family/family_repository.dart';
import 'chat_photo.dart';
import 'chat_realtime.dart';
import 'chat_voice.dart';
import 'chats_screen.dart';
import 'messages_repository.dart';
import '../billing/paywall_screen.dart';
import 'package:hally/core/design/icons.dart';

/// One chat (family or direct). Loads the latest page, polls for new messages while open and marks them read.
class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({super.key, required this.chatKey, this.title, this.draft});

  final String chatKey;
  final String? title;

  /// Pre-filled into the message box (never sent on its own), e.g. a request from the load balance page.
  final String? draft;

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _messages = <FamilyChatMessage>[];
  Timer? _timer;
  StreamSubscription<ChatMessageEvent>? _live;
  StreamSubscription<Map<String, dynamic>>? _deleted;
  int _ticks = 0;
  bool _loading = true;
  bool _failed = false;
  bool _sending = false;
  bool _hasOlder = false;
  bool _polling = false;

  /// The recording strip replaces the message box.
  bool _recording = false;
  bool _hasText = false;
  late final VoicePlayback _playback;

  String? get _familyId => ref.read(meProvider).value?.primaryFamily?.id;
  MessagesRepository get _repo => ref.read(messagesRepositoryProvider);

  @override
  void initState() {
    super.initState();
    _playback = ref.read(voicePlaybackProvider.notifier);
    if (widget.draft case final draft? when draft.isNotEmpty) _input.text = draft;
    _hasText = _input.text.trim().isNotEmpty;
    _input.addListener(() {
      final has = _input.text.trim().isNotEmpty;
      if (has != _hasText) setState(() => _hasText = has);
    });
    _load();
    _live = ref.read(chatRealtimeProvider).events.listen(_onLive);
    _deleted = ref.read(chatRealtimeProvider).messageDeletedEvents.listen((e) {
      if (e['chatKey'] != widget.chatKey || e['familyId'] != _familyId) return;
      if (mounted) setState(() => _messages.removeWhere((m) => m.id == e['messageId']));
    });
    _timer = Timer.periodic(chatPollInterval, (_) {
      // With a live connection a slow safety poll is enough; without one, poll every tick.
      if (!ref.read(chatRealtimeProvider).isConnected || ++_ticks % 6 == 0) _poll();
    });
  }

  void _onLive(ChatMessageEvent e) {
    if (e.chatKey != widget.chatKey || e.familyId != _familyId || _loading) return;
    if (_messages.any((m) => m.id == e.message.id)) return;
    setState(() => _messages.add(e.message));
    _markRead();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _live?.cancel();
    _deleted?.cancel();
    // Leaving the chat stops a voice message that is playing.
    unawaited(_playback.stopAll().catchError((Object _) {}));
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// A voice message from a relative's Kolay mod phone (a grown-up's own voice).
  bool _fromElder(FamilyChatMessage m) {
    final id = m.senderChildId;
    final familyId = _familyId;
    if (id == null || familyId == null) return false;
    final people = ref.watch(familyProvider(familyId)).value?.people ?? const [];
    return people.any((p) => p.id == id && p.isElder);
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      // Opened from a notification the profile may still be loading.
      final familyId = _familyId ?? (await ref.read(meProvider.future))?.primaryFamily?.id;
      if (familyId == null) throw StateError('no family');
      final page = await _repo.messages(familyId, widget.chatKey);
      if (!mounted) return;
      setState(() {
        _messages
          ..clear()
          ..addAll(page);
        _hasOlder = page.length >= 50;
        _loading = false;
      });
      _markRead();
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _failed = true;
        });
      }
    }
  }

  Future<void> _loadOlder() async {
    final familyId = _familyId;
    if (familyId == null || _messages.isEmpty) return;
    try {
      final older = await _repo.messages(familyId, widget.chatKey, before: _messages.first.createdAt);
      if (!mounted) return;
      setState(() {
        _messages.insertAll(0, older);
        _hasOlder = older.length >= 50;
      });
    } catch (_) {
      _showError();
    }
  }

  Future<void> _poll() async {
    final familyId = _familyId;
    if (familyId == null || _loading || _polling) return;
    _polling = true;
    try {
      final fresh = _messages.isEmpty
          ? await _repo.messages(familyId, widget.chatKey)
          : await _repo.messages(familyId, widget.chatKey, after: _messages.last.createdAt);
      final known = _messages.map((m) => m.id).toSet();
      final added = fresh.where((m) => !known.contains(m.id)).toList();
      if (added.isNotEmpty && mounted) {
        setState(() => _messages.addAll(added));
        _markRead();
      }
    } catch (_) {
      // Polling is quiet: the next tick tries again.
    } finally {
      _polling = false;
    }
  }

  void _markRead() {
    final familyId = _familyId;
    if (familyId == null || _messages.isEmpty) return;
    _repo.markRead(familyId, widget.chatKey).then((_) => ref.invalidate(chatListProvider(familyId))).catchError((_) {});
  }

  Future<void> _send() async {
    final familyId = _familyId;
    final text = _input.text.trim();
    if (familyId == null || text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      final sent = await _repo.send(familyId, widget.chatKey, text);
      if (!mounted) return;
      _input.clear();
      setState(() {
        if (!_messages.any((m) => m.id == sent.id)) _messages.add(sent);
      });
    } catch (_) {
      _showError();
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// Camera or gallery, then a full-screen preview with an optional caption (prefilled with what was typed).
  Future<void> _sendPhoto() async {
    final familyId = _familyId;
    if (familyId == null || _sending) return;
    final source = await askPhotoSource(context);
    if (source == null || !mounted) return;
    final PickedPhoto? photo;
    try {
      photo = await ref.read(photoPickerProvider)(source);
    } catch (_) {
      // No permission for the camera or photos, or no camera at all.
      if (mounted) _showError(AppLocalizations.of(context).chatPhotoPickFailed);
      return;
    }
    if (photo == null || !mounted) return;
    final typed = _input.text.trim();
    final caption = await Navigator.of(context).push<String>(MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => PhotoPreviewPage(photo: photo!, caption: typed),
    ));
    if (caption == null || !mounted) return;
    setState(() => _sending = true);
    try {
      final sent = await _repo.sendPhoto(familyId, widget.chatKey, photo.bytes, photo.fileName, photo.contentType, caption: caption);
      if (!mounted) return;
      if (typed.isNotEmpty) _input.clear();
      setState(() {
        if (!_messages.any((m) => m.id == sent.id)) _messages.add(sent);
      });
    } catch (_) {
      if (mounted) _showError(AppLocalizations.of(context).chatPhotoSendFailed);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _sendVoice(VoiceClip clip) async {
    final familyId = _familyId;
    setState(() => _recording = false);
    if (familyId == null) return;
    setState(() => _sending = true);
    try {
      final sent = await _repo.sendVoice(familyId, widget.chatKey, clip.bytes, clip.duration, clip.waveformText);
      if (!mounted) return;
      setState(() {
        if (!_messages.any((m) => m.id == sent.id)) _messages.add(sent);
      });
    } catch (_) {
      if (mounted) _showError(AppLocalizations.of(context).chatVoiceSendFailed);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// Long press on a message: "Albüme ekle" for a direct-chat photo (family-chat photos are in the album already),
  /// "Sil" for my own messages.
  Future<void> _actions(FamilyChatMessage m, bool mine) async {
    final familyId = _familyId;
    final l10n = AppLocalizations.of(context);
    final toAlbum = m.hasPhoto && widget.chatKey != familyChatKey && !isSiblingChatKey(widget.chatKey);
    if (familyId == null || (!toAlbum && !mine)) return;
    final action = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (toAlbum)
              ListTile(
                key: const Key('chat.action.album'),
                leading: const Icon(HallyIcons.images),
                title: Text(l10n.albumAdd),
                subtitle: Text(l10n.albumAddBody),
                onTap: () => Navigator.of(context).pop('album'),
              ),
            if (mine)
              ListTile(
                key: const Key('chat.action.delete'),
                leading: const Icon(HallyIcons.trash),
                title: Text(l10n.chatDeleteMessage),
                subtitle: m.hasPhoto && widget.chatKey == familyChatKey ? Text(l10n.chatDeletePhotoBody) : null,
                onTap: () => Navigator.of(context).pop('delete'),
              ),
            const SizedBox(height: HallySpace.sm),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
    try {
      if (action == 'album') {
        await ref.read(albumRepositoryProvider).add(familyId, m.id);
        ref.invalidate(albumProvider(familyId));
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.albumAdded)));
      } else {
        await _repo.deleteMessage(familyId, widget.chatKey, m.id);
        ref.invalidate(albumProvider(familyId));
        if (mounted) setState(() => _messages.removeWhere((x) => x.id == m.id));
      }
    } catch (e) {
      if (mounted && !openPaywallIfLimited(context, e)) _showError();
    }
  }

  void _showError([String? text]) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text ?? AppLocalizations.of(context).errorGeneric)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final myId = ref.watch(meProvider).value?.id;
    final isFamily = widget.chatKey == familyChatKey;
    // The children's own chat: parents read along, the children write.
    final siblings = isSiblingChatKey(widget.chatKey);
    final title = widget.title ?? (isFamily ? l10n.chatFamily : l10n.chatsTitle);
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    // The children's chats with each other have no calls.
    final callsKey = familyId == null || siblings ? null : (familyId: familyId, chatKey: widget.chatKey);
    final calls = callsKey == null ? const <CallInfo>[] : ref.watch(chatCallsProvider(callsKey)).value ?? const <CallInfo>[];
    // A call that just ended gets its card.
    ref.listen(callControllerProvider.select((s) => s.phase), (prev, next) {
      if (next == CallPhase.ended && callsKey != null) ref.invalidate(chatCallsProvider(callsKey));
    });
    final myIdentity = myId == null ? null : 'u:${myId.replaceAll('-', '')}';
    // Messages and call cards, oldest first.
    final timeline = <Object>[..._messages, ...calls]..sort((a, b) => _timeOf(a).compareTo(_timeOf(b)));
    // Call buttons only for someone this person may call (a caregiver: the parents, not other family members).
    final callable = ref.watch(callContactsProvider).value;
    final canCall = callable?.contains(isFamily ? familyChatKey : widget.chatKey) ?? false;
    final canFamilyCall = isFamily && !ref.watch(isCaregiverProvider) && canCall;
    void call(bool video) => ref.read(callControllerProvider.notifier).start(isFamily ? familyChatKey : widget.chatKey, video: video);

    return Scaffold(
      appBar: AppBar(
        title: isFamily ? _FamilyTitle(title: title) : Text(title),
        actions: [
          if (!isFamily && !siblings && canCall)
            IconButton(key: const Key('chat.voiceCall'), tooltip: l10n.callVoice, onPressed: () => call(false), icon: const Icon(HallyIcons.phone)),
          if ((!isFamily && !siblings && canCall) || canFamilyCall)
            IconButton(
                key: const Key('chat.videoCall'),
                tooltip: isFamily ? l10n.callFamily : l10n.callVideo,
                onPressed: () => call(true),
                icon: const Icon(HallyIcons.videoCamera)),
          const SizedBox(width: HallySpace.xs),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: _loading
                ? const HallyLoading()
                : _failed
                    ? HallyErrorState(onRetry: _load)
                    : timeline.isEmpty
                        ? HallyEmptyState(
                            icon: HallyIcons.chatCircle,
                            title: isFamily ? l10n.chatFamilyEmpty : l10n.chatDirectEmpty,
                            body: isFamily ? l10n.chatFamilyEmptyBody : l10n.chatDirectEmptyBody,
                          )
                        : ListView.builder(
                            key: const Key('chat.messages'),
                            controller: _scroll,
                            reverse: true,
                            padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, HallySpace.sm),
                            itemCount: timeline.length + (_hasOlder ? 1 : 0),
                            itemBuilder: (context, i) {
                              if (i == timeline.length) {
                                return Center(
                                  child: TextButton(key: const Key('chat.older'), onPressed: _loadOlder, child: Text(l10n.chatOlder)),
                                );
                              }
                              final index = timeline.length - 1 - i;
                              final entry = timeline[index];
                              if (entry is CallInfo) {
                                return CallCard(
                                  call: entry,
                                  myIdentity: myIdentity,
                                  onCallBack: entry.isFamily ? null : () => call(entry.video),
                                );
                              }
                              final m = entry as FamilyChatMessage;
                              final before = index > 0 ? timeline[index - 1] : null;
                              final previous = before is FamilyChatMessage ? before : null;
                              final mine = m.senderUserId == myId;
                              final showName = (isFamily || siblings) &&
                                  !mine &&
                                  (previous?.senderUserId != m.senderUserId || previous?.senderChildId != m.senderChildId);
                              return GestureDetector(
                                key: Key('chat.message.${m.id}'),
                                onLongPress: () => _actions(m, mine),
                                child: _Bubble(
                                  message: m,
                                  mine: mine,
                                  showName: showName,
                                  familyId: _familyId ?? '',
                                  chatKey: widget.chatKey,
                                  loadVoice: () => _repo.voice(_familyId ?? '', widget.chatKey, m.id),
                                  // Only the speaker or a parent may send a recording to the AI service (the server checks it too);
                                  // a relative's own Kolay mod recording never goes there.
                                  transcribe: (mine || !ref.watch(isCaregiverProvider)) && !_fromElder(m)
                                      ? () => _repo.transcribe(_familyId ?? '', widget.chatKey, m.id)
                                      : null,
                                ),
                              );
                            },
                          ),
          ),
          if (siblings)
            SafeArea(
              top: false,
              child: Container(
                key: const Key('chat.siblingsReadOnly'),
                width: double.infinity,
                margin: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.xs, HallySpace.md, HallySpace.md),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                    color: HallyColors.softOf(HallyColors.sage, Theme.of(context).brightness), borderRadius: BorderRadius.circular(HallyRadius.md)),
                child: Row(children: [
                  const Icon(HallyIcons.eye, size: 22),
                  const SizedBox(width: 10),
                  Expanded(child: Text(l10n.chatSiblingsReadOnly, style: Theme.of(context).textTheme.bodyMedium)),
                ]),
              ),
            )
          else
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(HallySpace.xs, HallySpace.xs, HallySpace.sm, HallySpace.sm),
              child: _recording
                  ? VoiceRecorderBar(
                      onSend: _sendVoice,
                      onClose: (reason) {
                        setState(() => _recording = false);
                        if (reason != null) _showError(reason);
                      },
                    )
                  : Row(
                      children: [
                        IconButton(
                          key: const Key('chat.photo'),
                          tooltip: l10n.chatPhotoAdd,
                          onPressed: _sending ? null : _sendPhoto,
                          icon: const Icon(HallyIcons.imageSquare),
                        ),
                        Expanded(
                          child: TextField(
                            key: const Key('chat.input'),
                            controller: _input,
                            minLines: 1,
                            maxLines: 5,
                            maxLength: 2000,
                            textCapitalization: TextCapitalization.sentences,
                            decoration: InputDecoration(hintText: l10n.chatHint, counterText: ''),
                            onSubmitted: (_) => _send(),
                          ),
                        ),
                        const SizedBox(width: HallySpace.xs),
                        // An empty box offers the microphone; once something is typed it becomes send.
                        if (_hasText)
                          IconButton.filled(
                            key: const Key('chat.send'),
                            tooltip: l10n.chatSend,
                            onPressed: _sending ? null : _send,
                            icon: const Icon(HallyIcons.paperPlaneRight),
                          )
                        else
                          IconButton.filled(
                            key: const Key('chat.voice'),
                            tooltip: l10n.chatVoiceRecord,
                            onPressed: _sending ? null : () => setState(() => _recording = true),
                            icon: const Icon(HallyIcons.microphone),
                          ),
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

DateTime _timeOf(Object entry) => entry is CallInfo ? entry.startedAt : (entry as FamilyChatMessage).createdAt;

class _Bubble extends StatelessWidget {
  const _Bubble(
      {required this.message,
      required this.mine,
      required this.showName,
      required this.familyId,
      required this.chatKey,
      required this.loadVoice,
      required this.transcribe});

  final FamilyChatMessage message;
  final bool mine;
  final bool showName;
  final String familyId;
  final String chatKey;
  final Future<Uint8List> Function() loadVoice;
  final Future<String> Function()? transcribe;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final fg = mine ? Colors.white : theme.colorScheme.onSurface;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.78),
        child: Padding(
          padding: EdgeInsets.only(top: showName ? HallySpace.sm : 2, bottom: 2),
          child: Column(
            crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
            children: [
              if (showName)
                Padding(
                  padding: const EdgeInsets.only(left: HallySpace.sm, bottom: 2),
                  child: Text(message.senderName ?? l10n.chatFormerMember, style: theme.textTheme.labelMedium),
                ),
              Container(
                padding: message.hasPhoto
                    ? const EdgeInsets.fromLTRB(4, 4, 4, 7)
                    : message.isVoice
                        ? const EdgeInsets.fromLTRB(8, 8, 14, 8)
                        : const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                decoration: BoxDecoration(
                  color: mine ? HallyColors.cherry : theme.colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.only(
                    topLeft: const Radius.circular(18),
                    topRight: const Radius.circular(18),
                    bottomLeft: Radius.circular(mine ? 18 : 4),
                    bottomRight: Radius.circular(mine ? 4 : 18),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (message.linkTitle != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(message.taskId != null ? HallyIcons.checkCircle : HallyIcons.calendarBlank, size: 16, color: fg),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(message.linkTitle!,
                                  style: theme.textTheme.labelMedium?.copyWith(color: fg, fontWeight: FontWeight.w700),
                                  overflow: TextOverflow.ellipsis),
                            ),
                          ],
                        ),
                      ),
                    if (message.hasPhoto) ChatPhoto(familyId: familyId, chatKey: chatKey, messageId: message.id),
                    if (message.isVoice)
                      VoiceMessageView(
                        messageId: message.id,
                        duration: message.voiceDuration,
                        waveform: message.voiceWaveform,
                        load: loadVoice,
                        onDark: mine,
                        transcript: message.voiceTranscript,
                        onTranscribe: transcribe,
                      ),
                    Padding(
                      padding: message.hasPhoto ? const EdgeInsets.fromLTRB(10, 6, 10, 0) : EdgeInsets.zero,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (message.body.isNotEmpty) Text(message.body, style: theme.textTheme.bodyMedium?.copyWith(color: fg)),
                          const SizedBox(height: 2),
                          Text(chatTime(context, message.createdAt),
                              style: theme.textTheme.labelSmall?.copyWith(color: mine ? Colors.white70 : theme.colorScheme.onSurfaceVariant)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The family chat's title with the family photo beside it, once the family has one.
class _FamilyTitle extends ConsumerWidget {
  const _FamilyTitle({required this.title});

  final String title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    final photo = familyId == null ? null : ref.watch(familyProvider(familyId)).value?.photoUrl;
    if (photo == null) return Text(title);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        FamilyPhoto(key: const Key('chat.family.photo'), photoUrl: photo, size: 34),
        const SizedBox(width: HallySpace.sm),
        Flexible(child: Text(title, overflow: TextOverflow.ellipsis)),
      ],
    );
  }
}
