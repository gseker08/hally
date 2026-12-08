import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../bedtime/bedtime.dart' show StorySpeaker, TtsStorySpeaker;
import 'easy_call.dart';
import '../messages/chat_voice.dart';
import '../messages/chats_screen.dart' show chatPollInterval, chatTime;
import '../messages/kid_chats.dart' show KidChatsApi, kidChatsApiProvider, kidChatListProvider;
import '../messages/messages_repository.dart';
import 'package:hally/core/design/icons.dart';

/// Kolay mod messages: the relative reads and hears what the family wrote, in big type, and answers mostly by voice.
/// It uses the same chats as a child's phone (`/api/v1/child/chats`): one chat per adult who may reach this person.

const _easyText = TextStyle(fontFamily: HallyFonts.display, fontWeight: FontWeight.w800);

/// Reads a written message aloud with the phone's own voice (nothing leaves the phone). Swappable in tests.
final easyReaderProvider = Provider<StorySpeaker>((ref) => TtsStorySpeaker(rate: 0.45));

/// Opens one chat (also for other Kolay mod features, such as a voice command "Güler'e mesaj").
Future<void> openEasyChat(BuildContext context, WidgetRef ref, String userId, String name) async {
  await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => EasyChatScreen(userId: userId, name: name)));
  ref.invalidate(kidChatListProvider);
}

/// Sends a written message without opening the chat (for a voice command).
Future<FamilyChatMessage> sendEasyText(WidgetRef ref, String userId, String text) async {
  final sent = await ref.read(kidChatsApiProvider).send(userId, text.trim());
  ref.invalidate(kidChatListProvider);
  return sent;
}

/// Opens the message list, or the one chat straight away when only one person can write.
Future<void> openEasyMessages(BuildContext context, WidgetRef ref, ChatList list) async {
  final unread = list.chats.where((c) => c.unread > 0).toList();
  final only = list.chats.length == 1 ? list.chats.single : (unread.length == 1 ? unread.single : null);
  if (only != null) return openEasyChat(context, ref, only.otherUserId ?? only.key, only.otherName ?? '');
  await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const EasyInboxScreen()));
  ref.invalidate(kidChatListProvider);
}

/// Where the message card sits on the Kolay mod home: [top] (under "İyiyim") while there are new messages, else below
/// "Tansiyon yaz". Takes no room where it is not shown.
class EasyMessagesSlot extends ConsumerWidget {
  const EasyMessagesSlot({super.key, required this.top});

  final bool top;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(kidChatListProvider).valueOrNull;
    if (list == null || list.chats.isEmpty || top != (list.totalUnread > 0)) return const SizedBox.shrink();
    return Padding(
      padding: top ? const EdgeInsets.only(bottom: HallySpace.sm + 2) : const EdgeInsets.only(top: HallySpace.sm + 2),
      child: const EasyMessagesCard(),
    );
  }
}

/// The card on the Kolay mod home. With new messages it is a cherry card that says who wrote ("Güler'den 2 yeni
/// mesaj"); without, a quiet "Mesajlar" row like "Tansiyon yaz".
class EasyMessagesCard extends ConsumerWidget {
  const EasyMessagesCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final list = ref.watch(kidChatListProvider).valueOrNull;
    if (list == null || list.chats.isEmpty) return const SizedBox.shrink();
    final unread = list.totalUnread;
    Future<void> open() => openEasyMessages(context, ref, list);
    if (unread == 0) {
      return Material(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(HallyRadius.lg),
        child: InkWell(
          key: const Key('easy.messages'),
          borderRadius: BorderRadius.circular(HallyRadius.lg),
          onTap: open,
          child: Padding(
            padding: const EdgeInsets.all(HallySpace.md),
            child: Row(children: [
              Icon(HallyIcons.chatCircle, size: 34, color: HallyColors.accent(HallyColors.cherry, theme.brightness)),
              const SizedBox(width: HallySpace.sm + 4),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(l10n.easyMessages, style: _easyText.copyWith(fontSize: 20, fontWeight: FontWeight.w700, color: theme.colorScheme.onSurface)),
                  Text(l10n.easyMessagesBody, style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                ]),
              ),
              const Icon(HallyIcons.caretRight, size: 32),
            ]),
          ),
        ),
      );
    }
    final senders = [for (final c in list.chats) if (c.unread > 0) (c.otherName ?? '').split(' ').first];
    final dark = theme.brightness == Brightness.dark;
    final fg = dark ? HallyColors.cherryStrongDark : HallyColors.cherryStrong;
    return Material(
      color: HallyColors.softOf(HallyColors.cherry, theme.brightness),
      borderRadius: BorderRadius.circular(HallyRadius.lg),
      child: InkWell(
        key: const Key('easy.messages.new'),
        borderRadius: BorderRadius.circular(HallyRadius.lg),
        onTap: open,
        child: Padding(
          padding: const EdgeInsets.all(HallySpace.md),
          child: Row(children: [
            Badge(
              label: Text('$unread', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
              backgroundColor: HallyColors.cherryStrong,
              largeSize: 24,
              child: Icon(HallyIcons.chatCircle, size: 40, color: fg),
            ),
            const SizedBox(width: HallySpace.sm + 6),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(l10n.easyNewMessages(unread), style: _easyText.copyWith(fontSize: 22, color: fg)),
                Text(l10n.easyNewMessagesFrom(senders.join(', ')),
                    maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
              ]),
            ),
            const SizedBox(width: HallySpace.sm),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              decoration: BoxDecoration(color: HallyColors.cherryStrong, borderRadius: BorderRadius.circular(18)),
              child: Text(l10n.easyOpen, style: _easyText.copyWith(fontSize: 20, color: Colors.white)),
            ),
          ]),
        ),
      ),
    );
  }
}

/// "Mesajlar": everyone who may write to this person, newest message first, as big cards.
class EasyInboxScreen extends ConsumerWidget {
  const EasyInboxScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final chats = ref.watch(kidChatListProvider);
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 72,
        title: Text(l10n.easyMessages, style: _easyText.copyWith(fontSize: 28, color: theme.colorScheme.onSurface)),
      ),
      body: chats.when(
        skipLoadingOnRefresh: true,
        loading: () => const HallyLoading(),
        error: (_, __) => HallyErrorState(onRetry: () => ref.invalidate(kidChatListProvider)),
        data: (list) {
          final sorted = [...list.chats]..sort((a, b) {
              if ((a.unread > 0) != (b.unread > 0)) return a.unread > 0 ? -1 : 1;
              final at = a.lastMessage?.createdAt, bt = b.lastMessage?.createdAt;
              if (at == null || bt == null) return at == null ? (bt == null ? 0 : 1) : -1;
              return bt.compareTo(at);
            });
          return RefreshIndicator(
            onRefresh: () => ref.refresh(kidChatListProvider.future),
            child: ListView(
              key: const Key('easy.inbox'),
              padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, HallySpace.xl),
              children: [
                if (sorted.isEmpty) Text(l10n.callNoOne, style: theme.textTheme.titleMedium),
                for (final c in sorted) _EasyChatRow(chat: c),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _EasyChatRow extends ConsumerWidget {
  const _EasyChatRow({required this.chat});

  final ChatSummary chat;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final name = chat.otherName ?? '';
    final userId = chat.otherUserId ?? chat.key;
    final last = chat.lastMessage;
    final fresh = chat.unread > 0;
    return Padding(
      padding: const EdgeInsets.only(bottom: HallySpace.sm + 4),
      child: Material(
        color: fresh ? HallyColors.softOf(HallyColors.cherry, theme.brightness) : theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(HallyRadius.lg),
        child: InkWell(
          key: Key('easy.inbox.$userId'),
          borderRadius: BorderRadius.circular(HallyRadius.lg),
          onTap: () => openEasyChat(context, ref, userId, name),
          child: Padding(
            padding: const EdgeInsets.all(HallySpace.md),
            child: Column(children: [
              Row(children: [
                HallyAvatar(name: name, size: 64),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(name.split(' ').first, style: _easyText.copyWith(fontSize: 24, color: theme.colorScheme.onSurface)),
                    Text(
                      last == null ? l10n.easyNoMessagesYet : chatPreview(last, photo: l10n.chatPhoto, voice: l10n.chatVoice),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                          color: fresh ? theme.colorScheme.onSurface : theme.colorScheme.onSurfaceVariant, fontWeight: fresh ? FontWeight.w700 : null),
                    ),
                  ]),
                ),
                if (fresh)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(color: HallyColors.cherryStrong, borderRadius: BorderRadius.circular(14)),
                    child: Text(l10n.easyNewCount(chat.unread), style: _easyText.copyWith(fontSize: 17, color: Colors.white)),
                  )
                else
                  const Icon(HallyIcons.caretRight, size: 32),
              ]),
              const SizedBox(height: HallySpace.md),
              Row(children: [
                Expanded(child: EasyCallButton(key: Key('easy.inbox.$userId.call'), to: userId, video: false, size: 80, labelled: true)),
                const SizedBox(width: 10),
                Expanded(child: EasyCallButton(key: Key('easy.inbox.$userId.video'), to: userId, video: true, size: 80, labelled: true)),
              ]),
            ]),
          ),
        ),
      ),
    );
  }
}

/// One chat in Kolay mod: big bubbles, a big "Dinle" on voice messages, "Sesli oku" on written ones, three ready
/// answers, one big "Sesli mesaj gönder" button, and writing only when asked for. No deleting, no photos to send.
class EasyChatScreen extends ConsumerStatefulWidget {
  const EasyChatScreen({super.key, required this.userId, required this.name});

  final String userId;
  final String name;

  @override
  ConsumerState<EasyChatScreen> createState() => _EasyChatScreenState();
}

class _EasyChatScreenState extends ConsumerState<EasyChatScreen> {
  final _input = TextEditingController();
  final _messages = <FamilyChatMessage>[];
  Timer? _timer;
  bool _loading = true;
  bool _failed = false;
  bool _sending = false;
  bool _recording = false;
  bool _typing = false;
  String? _reading;
  String? _justSent;
  late final VoicePlayback _playback;
  late final StorySpeaker _reader;

  KidChatsApi get _api => ref.read(kidChatsApiProvider);

  @override
  void initState() {
    super.initState();
    _playback = ref.read(voicePlaybackProvider.notifier);
    _reader = ref.read(easyReaderProvider);
    _load();
    _timer = Timer.periodic(chatPollInterval, (_) => _poll());
  }

  @override
  void dispose() {
    _timer?.cancel();
    unawaited(_playback.stopAll().catchError((Object _) {}));
    if (_reading != null) unawaited(_reader.stop().catchError((Object _) {}));
    _input.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final page = await _api.messages(widget.userId);
      if (!mounted) return;
      setState(() {
        _messages
          ..clear()
          ..addAll(page);
        _loading = false;
      });
      unawaited(_api.markRead(widget.userId).catchError((Object _) {}));
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _failed = true;
        });
      }
    }
  }

  Future<void> _poll() async {
    if (_loading || _messages.isEmpty) return _messages.isEmpty && !_loading ? _load() : null;
    try {
      final fresh = await _api.messages(widget.userId, after: _messages.last.createdAt);
      final known = _messages.map((m) => m.id).toSet();
      final added = fresh.where((m) => !known.contains(m.id)).toList();
      if (added.isNotEmpty && mounted) {
        setState(() => _messages.addAll(added));
        unawaited(_api.markRead(widget.userId).catchError((Object _) {}));
      }
    } catch (_) {
      // Next tick tries again.
    }
  }

  /// The sent message shows "Gönderildi" under it (a bar at the bottom would cover the answer buttons).
  void _sent(FamilyChatMessage sent) {
    HapticFeedback.mediumImpact();
    setState(() {
      if (!_messages.any((m) => m.id == sent.id)) _messages.add(sent);
      _justSent = sent.id;
    });
  }

  Future<void> _send(String text) async {
    final body = text.trim();
    if (body.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      final sent = await _api.send(widget.userId, body);
      if (!mounted) return;
      if (_input.text.trim() == body) _input.clear();
      _typing = false;
      _sent(sent);
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AppLocalizations.of(context).errorGeneric)));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _sendVoice(VoiceClip clip) async {
    final l10n = AppLocalizations.of(context);
    setState(() {
      _recording = false;
      _sending = true;
    });
    try {
      final sent = await _api.sendVoice(widget.userId, clip.bytes, clip.duration, clip.waveformText);
      if (mounted) _sent(sent);
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.chatVoiceSendFailed)));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _readAloud(FamilyChatMessage m) async {
    final language = Localizations.localeOf(context).languageCode;
    if (_reading == m.id) {
      await _reader.stop();
      if (mounted) setState(() => _reading = null);
      return;
    }
    await _playback.stopAll().catchError((Object _) {});
    setState(() => _reading = m.id);
    final name = m.senderName?.split(' ').first;
    final text = name == null ? m.body : '$name: ${m.body}';
    try {
      await _reader.speak(text, language: language, onDone: () {
        if (mounted && _reading == m.id) setState(() => _reading = null);
      });
    } catch (_) {
      if (mounted) setState(() => _reading = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final first = widget.name.split(' ').first;
    final quick = [l10n.easyQuickOk, l10n.easyQuickThanks, l10n.easyQuickCallMe];
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 76,
        title: Row(children: [
          HallyAvatar(name: widget.name, size: 48),
          const SizedBox(width: 12),
          Flexible(child: Text(first, overflow: TextOverflow.ellipsis, style: _easyText.copyWith(fontSize: 26, color: theme.colorScheme.onSurface))),
        ]),
        actions: [
          EasyCallButton(key: const Key('easy.chat.call'), to: widget.userId, video: false),
          const SizedBox(width: HallySpace.sm),
          EasyCallButton(key: const Key('easy.chat.video'), to: widget.userId, video: true),
          const SizedBox(width: HallySpace.sm),
        ],
      ),
      body: Column(children: [
        Expanded(
          child: _loading
              ? const HallyLoading()
              : _failed
                  ? HallyErrorState(onRetry: _load)
                  : _messages.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(HallySpace.lg),
                            child: Text(l10n.easyChatEmpty(first), textAlign: TextAlign.center, style: theme.textTheme.titleLarge),
                          ),
                        )
                      : ListView.builder(
                          key: const Key('easy.chat.messages'),
                          reverse: true,
                          padding: const EdgeInsets.all(HallySpace.md),
                          itemCount: _messages.length,
                          itemBuilder: (context, i) => _bubble(_messages[_messages.length - 1 - i]),
                        ),
        ),
        SafeArea(
          top: false,
          child: Container(
            padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, HallySpace.sm),
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            ),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (_recording) ...[
                Text(l10n.easyVoiceHint, textAlign: TextAlign.center, style: theme.textTheme.titleMedium),
                const SizedBox(height: HallySpace.sm),
                VoiceRecorderBar(
                  large: true,
                  onSend: _sendVoice,
                  onClose: (reason) {
                    setState(() => _recording = false);
                    if (reason != null) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(reason)));
                  },
                ),
              ] else if (_typing) ...[
                Row(children: [
                  Expanded(
                    child: TextField(
                      key: const Key('easy.chat.input'),
                      controller: _input,
                      autofocus: true,
                      maxLength: 2000,
                      minLines: 1,
                      maxLines: 4,
                      style: const TextStyle(fontSize: 22),
                      textCapitalization: TextCapitalization.sentences,
                      decoration: InputDecoration(hintText: l10n.easyTypeHint, counterText: ''),
                    ),
                  ),
                  const SizedBox(width: HallySpace.sm),
                  SizedBox(
                    width: 64,
                    height: 64,
                    child: IconButton.filled(
                      key: const Key('easy.chat.send'),
                      tooltip: l10n.chatSend,
                      style: IconButton.styleFrom(backgroundColor: HallyColors.cherryStrong),
                      onPressed: _sending ? null : () => _send(_input.text),
                      icon: const Icon(HallyIcons.paperPlaneRight, size: 30, color: Colors.white),
                    ),
                  ),
                ]),
                TextButton(
                  key: const Key('easy.chat.typeClose'),
                  onPressed: () => setState(() => _typing = false),
                  child: Text(l10n.easyTypeClose, style: theme.textTheme.titleMedium),
                ),
              ] else ...[
                // Three ready answers in one row, each a big target.
                Row(children: [
                  for (final (i, q) in quick.indexed) ...[
                    if (i > 0) const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton(
                        key: Key('easy.chat.quick.$i'),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 58),
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          side: BorderSide(color: theme.colorScheme.outlineVariant, width: 1.5),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                        ),
                        onPressed: _sending ? null : () => _send(q),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(q, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: theme.colorScheme.onSurface)),
                        ),
                      ),
                    ),
                  ],
                ]),
                const SizedBox(height: HallySpace.sm + 2),
                // Talking is the easiest answer: the biggest button on the screen.
                SizedBox(
                  height: 76,
                  child: FilledButton.icon(
                    key: const Key('easy.chat.voice'),
                    style: FilledButton.styleFrom(
                      backgroundColor: HallyColors.cherryStrong,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
                    ),
                    onPressed: _sending ? null : () => setState(() => _recording = true),
                    icon: const Icon(HallyIcons.microphone, size: 34, color: Colors.white),
                    label: Text(l10n.easyVoiceSend, style: _easyText.copyWith(fontSize: 24, color: Colors.white)),
                  ),
                ),
                TextButton(
                  key: const Key('easy.chat.type'),
                  onPressed: () => setState(() => _typing = true),
                  child: Text(l10n.easyType, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                ),
              ],
            ]),
          ),
        ),
      ]),
    );
  }

  Widget _bubble(FamilyChatMessage m) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final mine = m.senderChildId != null;
    final fg = mine ? Colors.white : theme.colorScheme.onSurface;
    final muted = mine ? Colors.white70 : theme.colorScheme.onSurfaceVariant;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        key: Key('easy.chat.message.${m.id}'),
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.86),
        margin: const EdgeInsets.symmetric(vertical: 6),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
        decoration: BoxDecoration(
          color: mine ? HallyColors.cherryStrong : theme.colorScheme.surface,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          if (m.hasPhoto) Text('📷 ${l10n.chatPhoto}', style: TextStyle(fontSize: 20, color: fg)),
          if (m.isVoice) _EasyVoice(message: m, load: () => _api.voice(widget.userId, m.id), mine: mine),
          if (m.body.isNotEmpty) Text(m.body, style: TextStyle(fontSize: 23, height: 1.3, fontWeight: FontWeight.w600, color: fg)),
          const SizedBox(height: 4),
          // Wraps under the time with the phone's largest text size.
          Wrap(spacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text(chatTime(context, m.createdAt), style: TextStyle(fontSize: 15, color: muted)),
            if (m.id == _justSent)
              Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(HallyIcons.check, key: const Key('easy.chat.sent'), size: 20, color: fg),
                const SizedBox(width: 4),
                Text(l10n.easySent, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: fg)),
              ]),
            if (!mine && !m.isVoice && m.body.isNotEmpty)
              TextButton.icon(
                key: Key('easy.chat.read.${m.id}'),
                style: TextButton.styleFrom(minimumSize: const Size(0, 44), padding: const EdgeInsets.symmetric(horizontal: 10)),
                onPressed: () => _readAloud(m),
                icon: Icon(_reading == m.id ? HallyIcons.speakerSlash : HallyIcons.speakerHigh, size: 24),
                label: Text(_reading == m.id ? l10n.easyReadStop : l10n.easyReadAloud, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              ),
          ]),
        ]),
      ),
    );
  }
}

/// A voice message for big hands: one large play button and "Dinle · 0:12". A text someone already made shows below.
class _EasyVoice extends ConsumerWidget {
  const _EasyVoice({required this.message, required this.load, required this.mine});

  final FamilyChatMessage message;
  final Future<Uint8List> Function() load;
  final bool mine;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final playback = ref.watch(voicePlaybackProvider);
    final current = playback.messageId == message.id;
    final playing = current && playback.playing;
    final loading = current && playback.loading;
    final fg = mine ? Colors.white : theme.colorScheme.onSurface;
    final accent = mine ? Colors.white : (theme.brightness == Brightness.dark ? HallyColors.cherryStrongDark : HallyColors.cherryStrong);
    final shown = current && (playing || playback.position > Duration.zero) ? playback.position : message.voiceDuration;
    Future<void> toggle() async {
      try {
        await ref.read(voicePlaybackProvider.notifier).toggle(message.id, load);
      } catch (_) {
        if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.chatVoicePlayFailed)));
      }
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      InkWell(
        key: Key('easy.voice.${message.id}'),
        borderRadius: BorderRadius.circular(36),
        onTap: toggle,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: mine ? Colors.white.withValues(alpha: 0.2) : HallyColors.softOf(HallyColors.cherry, theme.brightness),
              shape: BoxShape.circle,
            ),
            child: loading
                ? Padding(padding: const EdgeInsets.all(18), child: CircularProgressIndicator(strokeWidth: 3, color: accent))
                : Icon(playing ? HallyIcons.pause : HallyIcons.play, size: 34, color: accent),
          ),
          const SizedBox(width: 14),
          Flexible(
            child: Text('${playing ? l10n.easyListening : l10n.easyListen} · ${voiceTime(shown)}',
                style: _easyText.copyWith(fontSize: 22, fontWeight: FontWeight.w700, color: fg)),
          ),
          const SizedBox(width: 8),
        ]),
      ),
      if (message.voiceTranscript case final t? when t.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(t, style: TextStyle(fontSize: 21, height: 1.3, color: fg)),
        ),
    ]);
  }
}
