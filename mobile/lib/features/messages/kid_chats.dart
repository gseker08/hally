import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../calls/call_controller.dart';
import '../calls/calls_repository.dart';
import '../child_mode/child_mode_repository.dart';
import 'chat_photo.dart';
import 'chat_voice.dart';
import 'chats_screen.dart' show chatPollInterval, chatTime;
import 'messages_repository.dart';
import 'package:hally/core/design/icons.dart';

/// The child's phone: chats with the adults the parents allow (the same people the child can call), and with brothers
/// and sisters who have a paired phone. A chat is addressed by the adult's user id, or `sib:<siblingId>` / `sib:all`
/// for the sibling chats (the parents can read those).
abstract interface class KidChatsApi {
  Future<ChatList> chats();
  Future<List<FamilyChatMessage>> messages(String userId, {DateTime? after});
  Future<FamilyChatMessage> send(String userId, String body);
  Future<FamilyChatMessage> sendPhoto(String userId, List<int> bytes, String fileName, String contentType, {String? caption});
  Future<Uint8List> photo(String userId, String messageId);
  Future<FamilyChatMessage> sendVoice(String userId, List<int> bytes, Duration duration, String waveform);
  Future<Uint8List> voice(String userId, String messageId);
  Future<void> markRead(String userId);
}

class DioKidChatsApi implements KidChatsApi {
  DioKidChatsApi(this._dio);

  final Dio _dio;
  static const _base = '/api/v1/child/chats';

  /// Adults' chats live under /child/chats, the sibling chats under /child/siblings.
  static String _url(String id) => id.startsWith('sib:') ? '/api/v1/child/siblings/${id.substring(4)}' : '$_base/$id';

  Future<T> _call<T>(Future<T> Function() f) async {
    try {
      return await f();
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }

  @override
  Future<ChatList> chats() => _call(() async {
        final d = (await _dio.get<Map<String, dynamic>>(_base)).data!;
        return ChatList(
          chats: [for (final c in d['chats'] as List) ChatSummary.fromJson(c as Map<String, dynamic>)],
          totalUnread: d['totalUnread'] as int? ?? 0,
        );
      });

  @override
  Future<List<FamilyChatMessage>> messages(String userId, {DateTime? after}) => _call(() async {
        final res =
            await _dio.get<List<dynamic>>('${_url(userId)}/messages', queryParameters: {if (after != null) 'after': after.toUtc().toIso8601String()});
        return [for (final m in res.data!) FamilyChatMessage.fromJson(m as Map<String, dynamic>)];
      });

  @override
  Future<FamilyChatMessage> send(String userId, String body) =>
      _call(() async => FamilyChatMessage.fromJson((await _dio.post<Map<String, dynamic>>('${_url(userId)}/messages', data: {'body': body})).data!));

  @override
  Future<FamilyChatMessage> sendPhoto(String userId, List<int> bytes, String fileName, String contentType, {String? caption}) => _call(() async {
        final res = await _dio.post<Map<String, dynamic>>('${_url(userId)}/photos',
            data: FormData.fromMap({
              'file': MultipartFile.fromBytes(bytes, filename: fileName, contentType: DioMediaType.parse(contentType)),
              if (caption != null && caption.trim().isNotEmpty) 'caption': caption.trim(),
            }));
        return FamilyChatMessage.fromJson(res.data!);
      });

  final _photos = LinkedHashMap<String, Future<Uint8List>>();

  @override
  Future<Uint8List> photo(String userId, String messageId) => _photos[messageId] ??= _call(() async {
        final res = await _dio.get<List<int>>('${_url(userId)}/messages/$messageId/photo', options: Options(responseType: ResponseType.bytes));
        return Uint8List.fromList(res.data!);
      })
        ..catchError((Object _) {
          _photos.remove(messageId);
          return Uint8List(0);
        });

  @override
  Future<FamilyChatMessage> sendVoice(String userId, List<int> bytes, Duration duration, String waveform) => _call(() async =>
      FamilyChatMessage.fromJson((await _dio.post<Map<String, dynamic>>('${_url(userId)}/voice', data: voiceForm(bytes, duration, waveform))).data!));

  final _voices = LinkedHashMap<String, Future<Uint8List>>();

  @override
  Future<Uint8List> voice(String userId, String messageId) => _voices[messageId] ??= _call(() async {
        final res = await _dio.get<List<int>>('${_url(userId)}/messages/$messageId/voice', options: Options(responseType: ResponseType.bytes));
        return Uint8List.fromList(res.data!);
      })
        ..catchError((Object _) {
          _voices.remove(messageId);
          return Uint8List(0);
        });

  @override
  Future<void> markRead(String userId) => _call(() => _dio.post<void>('${_url(userId)}/read'));
}

final kidChatsApiProvider = Provider<KidChatsApi>((ref) => DioKidChatsApi(ChildCallsApi.childDio(ref.watch(childSessionStorageProvider))));

final kidChatListProvider = FutureProvider.autoDispose<ChatList>((ref) => ref.watch(kidChatsApiProvider).chats());

/// Child mode "Ailem": every person the child may reach, with big 💬 write and 🎥 call buttons.
class KidFamilyPage extends ConsumerWidget {
  const KidFamilyPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final chats = ref.watch(kidChatListProvider);
    return ListView(
      padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.lg, HallySpace.md, HallySpace.lg),
      children: [
        Text(l10n.kidTabFamily, style: theme.textTheme.headlineSmall),
        const SizedBox(height: HallySpace.xs),
        Text(l10n.kidFamilyTitle, style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        const SizedBox(height: HallySpace.md),
        ...chats.when(
          skipLoadingOnRefresh: true,
          loading: () => [const Padding(padding: EdgeInsets.all(HallySpace.xl), child: HallyLoading())],
          error: (e, _) => [HallyErrorState(error: e, onRetry: () => ref.invalidate(kidChatListProvider))],
          data: (list) {
            final adults = list.chats.where((c) => !c.isSiblings).toList();
            final siblings = list.chats.where((c) => c.isSiblings).toList();
            return [
              if (adults.isEmpty && siblings.isEmpty) Text(l10n.callNoOne),
              for (final c in adults) _KidContact(chat: c),
              if (siblings.isNotEmpty) ...[
                Padding(
                  key: const Key('kid.siblings'),
                  padding: const EdgeInsets.fromLTRB(4, HallySpace.sm, 4, HallySpace.sm),
                  child: Text(l10n.kidSiblingsTitle, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                ),
                for (final c in siblings) _KidContact(chat: c),
              ],
            ];
          },
        ),
        Container(
          margin: const EdgeInsets.only(top: HallySpace.sm),
          padding: const EdgeInsets.all(HallySpace.md),
          decoration: BoxDecoration(color: HallyColors.softOf(HallyColors.sage, theme.brightness), borderRadius: BorderRadius.circular(22)),
          child: Text(l10n.kidFamilyNote, style: theme.textTheme.bodyMedium),
        ),
      ],
    );
  }
}

class _KidContact extends ConsumerWidget {
  const _KidContact({required this.chat});

  final ChatSummary chat;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final name = chat.isSiblingGroup ? l10n.kidSiblingsGroup : chat.otherName ?? '';
    final userId = chat.isSiblings ? chat.key : chat.otherUserId ?? chat.key;
    final last = chat.lastMessage;
    Future<void> write() async {
      await Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => KidChatScreen(userId: userId, name: name, sibling: chat.isSiblings, group: chat.isSiblingGroup)));
      ref.invalidate(kidChatListProvider);
    }

    // In the group, say who wrote last ("Ela: …").
    final lastText = last == null ? null : chatPreview(last, photo: l10n.chatPhoto, voice: l10n.chatVoice);

    return Padding(
      padding: const EdgeInsets.only(bottom: HallySpace.sm + 6),
      child: Material(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(28),
        child: InkWell(
          key: Key('kid.chat.$userId'),
          borderRadius: BorderRadius.circular(28),
          onTap: write,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(children: [
              Badge(
                isLabelVisible: chat.unread > 0,
                label: Text('${chat.unread}'),
                backgroundColor: HallyColors.cherry,
                child: chat.isSiblingGroup
                    ? const HallyIconBadge(key: Key('kid.siblings.group'), icon: HallyIcons.usersThree, color: HallyColors.sky, size: 64)
                    : HallyAvatar(name: name, size: 64),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  // "Babaanne" shrinks a little with large text instead of breaking inside the word.
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(name.split(' ').first, maxLines: 1, style: const TextStyle(fontFamily: HallyFonts.display, fontWeight: FontWeight.w700, fontSize: 21)),
                  ),
                  if (last != null)
                    Text(chat.isSiblingGroup && last.senderName != null ? '${last.senderName!.split(' ').first}: $lastText' : lastText!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium
                            ?.copyWith(color: theme.colorScheme.onSurfaceVariant, fontWeight: chat.unread > 0 ? FontWeight.w700 : null)),
                ]),
              ),
              _BigButton(
                key: Key('kid.chat.$userId.write'),
                icon: HallyIcons.chatCircle,
                tooltip: l10n.kidWrite,
                filled: false,
                onTap: write,
              ),
              // Brothers and sisters write to each other; calls stay with the grown-ups.
              if (!chat.isSiblings) ...[
              const SizedBox(width: 10),
              _BigButton(
                key: Key('kid.call.$userId'),
                icon: HallyIcons.videoCamera,
                tooltip: l10n.callVideo,
                filled: true,
                onTap: () => ref.read(callControllerProvider.notifier).start(userId, video: true),
              ),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}

class _BigButton extends StatelessWidget {
  const _BigButton({super.key, required this.icon, required this.tooltip, required this.filled, required this.onTap});

  final IconData icon;
  final String tooltip;
  final bool filled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final soft = HallyColors.softOf(HallyColors.cherry, dark ? Brightness.dark : Brightness.light);
    final onSoft = dark ? HallyColors.cherryStrongDark : HallyColors.cherryStrong;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: filled ? HallyColors.cherryStrong : soft,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: SizedBox(width: 54, height: 54, child: Icon(icon, size: 26, color: filled ? Colors.white : onSoft)),
        ),
      ),
    );
  }
}

/// One chat on the child's phone: big bubbles, ready answers, a photo button and a video call button. No deleting.
class KidChatScreen extends ConsumerStatefulWidget {
  const KidChatScreen({super.key, required this.userId, required this.name, this.sibling = false, this.group = false});

  final String userId;
  final String name;

  /// A chat with a brother or sister ([group]: the "Kardeşler" group): no calls, the parents can read it.
  final bool sibling;
  final bool group;

  @override
  ConsumerState<KidChatScreen> createState() => _KidChatScreenState();
}

class _KidChatScreenState extends ConsumerState<KidChatScreen> {
  final _input = TextEditingController();
  final _messages = <FamilyChatMessage>[];
  Timer? _timer;
  bool _loading = true;
  bool _failed = false;
  bool _sending = false;
  bool _recording = false;
  bool _hasText = false;
  late final VoicePlayback _playback;

  KidChatsApi get _api => ref.read(kidChatsApiProvider);

  @override
  void initState() {
    super.initState();
    _playback = ref.read(voicePlaybackProvider.notifier);
    _input.addListener(() {
      final has = _input.text.trim().isNotEmpty;
      if (has != _hasText) setState(() => _hasText = has);
    });
    _load();
    _timer = Timer.periodic(chatPollInterval, (_) => _poll());
  }

  @override
  void dispose() {
    _timer?.cancel();
    unawaited(_playback.stopAll().catchError((Object _) {}));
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

  Future<void> _send(String text) async {
    final body = text.trim();
    if (body.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      final sent = await _api.send(widget.userId, body);
      if (!mounted) return;
      if (_input.text.trim() == body) _input.clear();
      setState(() {
        if (!_messages.any((m) => m.id == sent.id)) _messages.add(sent);
      });
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_errorText(e))));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _sendPhoto() async {
    final l10n = AppLocalizations.of(context);
    final source = await askPhotoSource(context);
    if (source == null || !mounted) return;
    final PickedPhoto? photo;
    try {
      photo = await ref.read(photoPickerProvider)(source);
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.chatPhotoPickFailed)));
      return;
    }
    if (photo == null || !mounted) return;
    final caption =
        await Navigator.of(context).push<String>(MaterialPageRoute(fullscreenDialog: true, builder: (_) => PhotoPreviewPage(photo: photo!)));
    if (caption == null || !mounted) return;
    setState(() => _sending = true);
    try {
      final sent = await _api.sendPhoto(widget.userId, photo.bytes, photo.fileName, photo.contentType, caption: caption);
      if (mounted) setState(() => _messages.add(sent));
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.chatPhotoSendFailed)));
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
      if (mounted) setState(() => _messages.add(sent));
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.chatVoiceSendFailed)));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// Time ran out or it is bedtime while the chat was open: sibling chats wait until the screen opens again.
  String _errorText(Object e) {
    final l10n = AppLocalizations.of(context);
    return e is ApiException && e.code == 'sibling.locked' ? l10n.kidSiblingsLocked : l10n.errorGeneric;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final quick = widget.sibling
        ? [l10n.kidQuickPlay, l10n.kidQuickWhere, l10n.kidQuickOk, l10n.kidQuickLaugh]
        : [l10n.kidQuickHome, l10n.kidQuickPickUp, l10n.kidQuickOk, l10n.kidQuickLove];
    final myChildId = ref.watch(childSessionProvider).value?.childId;
    return Scaffold(
      appBar: AppBar(
        title: Row(children: [
          widget.group
              ? const HallyIconBadge(icon: HallyIcons.usersThree, color: HallyColors.sky, size: 36)
              : HallyAvatar(name: widget.name, size: 36),
          const SizedBox(width: 10),
          Flexible(child: Text(widget.group ? widget.name : widget.name.split(' ').first, overflow: TextOverflow.ellipsis)),
        ]),
        actions: [
          if (!widget.sibling)
          IconButton(
            key: const Key('kid.chat.video'),
            tooltip: l10n.callVideo,
            onPressed: () => ref.read(callControllerProvider.notifier).start(widget.userId, video: true),
            icon: const Icon(HallyIcons.videoCamera),
          ),
        ],
      ),
      body: Column(children: [
        // Children know the parents can read along: no secret watching.
        if (widget.sibling)
          Container(
            key: const Key('kid.chat.parentsSee'),
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, 0),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(color: HallyColors.softOf(HallyColors.sage, theme.brightness), borderRadius: BorderRadius.circular(16)),
            child: Row(children: [
              const Icon(HallyIcons.eye, size: 20),
              const SizedBox(width: 8),
              Expanded(child: Text(l10n.kidSiblingsParentsSee, style: theme.textTheme.bodyMedium)),
            ]),
          ),
        Expanded(
          child: _loading
              ? const HallyLoading()
              : _failed
                  ? HallyErrorState(onRetry: _load)
                  : _messages.isEmpty
                      ? HallyEmptyState(icon: HallyIcons.chatCircle, title: l10n.kidChatEmpty, body: l10n.kidChatEmptyBody)
                      : ListView.builder(
                          key: const Key('kid.chat.messages'),
                          reverse: true,
                          padding: const EdgeInsets.all(HallySpace.md),
                          itemCount: _messages.length,
                          itemBuilder: (context, i) {
                            final index = _messages.length - 1 - i;
                            final m = _messages[index];
                            final mine = widget.sibling ? m.senderChildId == myChildId : m.senderChildId != null;
                            // In the group, a sibling's first bubble in a row carries their name.
                            final showName =
                                widget.group && !mine && (index == 0 || _messages[index - 1].senderChildId != m.senderChildId) && m.senderName != null;
                            return Align(
                              alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                              child: Container(
                                key: Key('kid.chat.message.${m.id}'),
                                constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.78),
                                margin: const EdgeInsets.symmetric(vertical: 4),
                                padding:
                                    m.isVoice ? const EdgeInsets.fromLTRB(8, 8, 14, 8) : const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                decoration: BoxDecoration(
                                  color: mine ? HallyColors.cherryStrong : theme.colorScheme.surface,
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  if (showName)
                                    Text(m.senderName!.split(' ').first,
                                        style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700, color: theme.colorScheme.primary)),
                                  if (m.hasPhoto) _KidPhoto(userId: widget.userId, messageId: m.id),
                                  if (m.isVoice)
                                    VoiceMessageView(
                                      messageId: m.id,
                                      duration: m.voiceDuration,
                                      waveform: m.voiceWaveform,
                                      load: () => _api.voice(widget.userId, m.id),
                                      onDark: mine,
                                      large: true,
                                      transcript: m.voiceTranscript,
                                    ),
                                  if (m.body.isNotEmpty)
                                    Text(m.body, style: TextStyle(fontSize: 17, color: mine ? Colors.white : theme.colorScheme.onSurface)),
                                  Text(chatTime(context, m.createdAt),
                                      style: theme.textTheme.labelSmall?.copyWith(color: mine ? Colors.white70 : theme.colorScheme.onSurfaceVariant)),
                                ]),
                              ),
                            );
                          },
                        ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(HallySpace.sm, 0, HallySpace.sm, HallySpace.sm),
            child: Column(children: [
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final (i, q) in quick.indexed)
                  ActionChip(
                    key: Key('kid.chat.quick.$i'),
                    label: Text(q, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                    onPressed: _sending ? null : () => _send(q),
                  ),
              ]),
              const SizedBox(height: HallySpace.xs),
              if (_recording)
                VoiceRecorderBar(
                  large: true,
                  onSend: _sendVoice,
                  onClose: (reason) {
                    setState(() => _recording = false);
                    if (reason != null) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(reason)));
                  },
                )
              else
                Row(children: [
                  IconButton(
                      key: const Key('kid.chat.photo'),
                      tooltip: l10n.chatPhotoAdd,
                      onPressed: _sending ? null : _sendPhoto,
                      icon: const Icon(HallyIcons.imageSquare)),
                  Expanded(
                    child: TextField(
                      key: const Key('kid.chat.input'),
                      controller: _input,
                      maxLength: 2000,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: InputDecoration(hintText: l10n.kidChatHint, counterText: ''),
                      onSubmitted: _send,
                    ),
                  ),
                  const SizedBox(width: HallySpace.xs),
                  // Nothing typed: a big microphone, because talking is easier than typing for a child.
                  if (_hasText)
                    IconButton.filled(
                      key: const Key('kid.chat.send'),
                      tooltip: l10n.chatSend,
                      onPressed: _sending ? null : () => _send(_input.text),
                      icon: const Icon(HallyIcons.paperPlaneRight),
                    )
                  else
                    SizedBox(
                      width: 54,
                      height: 54,
                      child: IconButton.filled(
                        key: const Key('kid.chat.voice'),
                        tooltip: l10n.kidVoiceRecord,
                        style: IconButton.styleFrom(backgroundColor: HallyColors.cherryStrong, foregroundColor: Colors.white),
                        onPressed: _sending ? null : () => setState(() => _recording = true),
                        icon: const Icon(HallyIcons.microphone, size: 28),
                      ),
                    ),
                ]),
            ]),
          ),
        ),
      ]),
    );
  }
}

class _KidPhoto extends ConsumerWidget {
  const _KidPhoto({required this.userId, required this.messageId});

  final String userId;
  final String messageId;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: FutureBuilder<Uint8List>(
            future: ref.read(kidChatsApiProvider).photo(userId, messageId),
            builder: (context, snap) => snap.hasData && snap.data!.isNotEmpty
                ? GestureDetector(
                    onTap: () => Navigator.of(context)
                        .push(MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => PhotoViewerPage(bytes: snap.data!, tag: messageId))),
                    child: ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 260),
                        child: Hero(tag: messageId, child: Image.memory(snap.data!, fit: BoxFit.cover))),
                  )
                : const SizedBox(width: 180, height: 140, child: Center(child: CircularProgressIndicator(strokeWidth: 2))),
          ),
        ),
      );
}
