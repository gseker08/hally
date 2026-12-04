import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/auth/auth_repository.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../family/family_photos.dart';
import '../family/family_repository.dart';
import '../calls/call_controller.dart';
import '../calls/calls_repository.dart';
import 'chat_realtime.dart';
import 'messages_repository.dart';

/// How often an open chat list or chat checks for new messages.
const chatPollInterval = Duration(seconds: 5);

/// How often the unread badge refreshes while the app shows it.
const chatBadgeInterval = Duration(seconds: 30);

/// Family chat first, then a direct chat with each other adult, then a chat with each child the caller may reach.
/// Every row can call straight away (📞 voice, 🎥 video); a child without a paired phone offers "Eşleştir".
class ChatsScreen extends ConsumerStatefulWidget {
  const ChatsScreen({super.key});

  @override
  ConsumerState<ChatsScreen> createState() => _ChatsScreenState();
}

class _ChatsScreenState extends ConsumerState<ChatsScreen> {
  Timer? _timer;
  StreamSubscription<ChatMessageEvent>? _live;

  void _refresh() {
    final familyId = ref.read(meProvider).valueOrNull?.primaryFamily?.id;
    if (familyId != null) ref.invalidate(chatListProvider(familyId));
  }

  @override
  void initState() {
    super.initState();
    _live = ref.read(chatRealtimeProvider).events.listen((_) => _refresh());
    _timer = Timer.periodic(chatPollInterval, (_) {
      if (!ref.read(chatRealtimeProvider).isConnected) _refresh();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _live?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final me = ref.watch(meProvider).valueOrNull;
    final familyId = me?.primaryFamily?.id;
    if (me == null || familyId == null) return const Scaffold(body: HallyLoading());
    final chats = ref.watch(chatListProvider(familyId));

    return Scaffold(
      appBar: AppBar(title: Text(l10n.chatsTitle), actions: [
        IconButton(
            key: const Key('chats.album'), tooltip: l10n.albumTitle, icon: const Icon(Icons.photo_library_rounded), onPressed: () => context.push('/album')),
        // Caregivers and grandparents reach the family map here (their fourth tab is Messages).
        if (ref.watch(isCaregiverProvider))
          IconButton(key: const Key('chats.map'), tooltip: l10n.locTitle, icon: const Icon(Icons.place_rounded), onPressed: () => context.push('/map')),
      ]),
      body: chats.when(
        skipLoadingOnRefresh: true,
        loading: () => const HallyLoading(),
        error: (_, __) => HallyErrorState(onRetry: () => ref.invalidate(chatListProvider(familyId))),
        data: (list) {
          final adults = list.chats.where((c) => !c.isFamily && !c.isChild).toList();
          final kids = list.chats.where((c) => c.isChild).toList();
          return RefreshIndicator(
            onRefresh: () => ref.refresh(chatListProvider(familyId).future),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, 120),
              children: [
                for (final c in list.chats.where((c) => c.isFamily)) _ChatTile(chat: c, myId: me.id),
                if (adults.isNotEmpty) ...[
                  _Section(key: const Key('chats.adults'), title: l10n.chatsAdults),
                  for (final c in adults) _ChatTile(chat: c, myId: me.id),
                ],
                if (kids.isNotEmpty) ...[
                  _Section(key: const Key('chats.children'), title: l10n.chatsChildren),
                  for (final c in kids) _ChatTile(chat: c, myId: me.id),
                ],
                if (adults.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: HallySpace.md),
                    child: Card(
                      child: ListTile(
                        key: const Key('chats.invite'),
                        leading: const HallyIconBadge(icon: Icons.person_add_alt_1_rounded, color: HallyColors.mint),
                        title: Text(l10n.chatsAlone),
                        subtitle: Text(l10n.chatsAloneBody),
                        onTap: () => context.push('/family/$familyId/invite'),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, HallySpace.md, 4, HallySpace.xs),
        child: Text(title, style: Theme.of(context).textTheme.titleMedium),
      );
}

/// A small 📞 or 🎥 button on a chat row: calls without opening the chat.
class _CallButton extends ConsumerWidget {
  const _CallButton({required this.chatKey, required this.video});

  final String chatKey;
  final bool video;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(left: 6),
      child: Material(
        color: HallyColors.softOf(HallyColors.cherry, theme.brightness),
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          key: Key('chat.$chatKey.${video ? 'video' : 'voice'}'),
          borderRadius: BorderRadius.circular(12),
          onTap: () => ref.read(callControllerProvider.notifier).start(chatKey, video: video),
          child: Tooltip(
            message: video ? l10n.callVideo : l10n.callVoice,
            child: SizedBox(
              width: 38,
              height: 38,
              child: Icon(video ? Icons.videocam_rounded : Icons.call_rounded, size: 20, color: HallyColors.cherryStrong),
            ),
          ),
        ),
      ),
    );
  }
}

class _ChatTile extends ConsumerWidget {
  const _ChatTile({required this.chat, required this.myId});

  final ChatSummary chat;
  final String myId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final last = chat.lastMessage;
    final title = chat.isFamily ? l10n.chatFamily : (chat.otherName ?? l10n.chatFormerMember);
    final familyId = ref.watch(meProvider).valueOrNull?.primaryFamily?.id;
    final family = familyId == null ? null : ref.watch(familyProvider(familyId)).valueOrNull;
    final isCaregiver = ref.watch(isCaregiverProvider);
    // A photo shows as "📷 Fotoğraf", or "📷 caption" when it has one.
    final text = last == null || !last.hasPhoto ? last?.body ?? '' : '📷 ${last.body.isEmpty ? l10n.chatPhoto : last.body}';
    final preview = chat.isChild && !chat.paired
        ? l10n.chatChildNotPaired
        : last == null
            ? (chat.isFamily ? l10n.chatFamilyEmpty : l10n.chatDirectEmpty)
            : last.senderUserId == myId
                ? l10n.chatYou(text)
                : chat.isFamily
                    ? '${_firstName(last.senderName ?? l10n.chatFormerMember)}: $text'
                    : text;
    // Adults' rows say who they are: Ebeveyn, Bakıcı or Aile üyesi.
    final member = chat.otherUserId == null ? null : family?.members.where((m) => m.userId == chat.otherUserId).firstOrNull;
    final role = member == null || chat.isChild
        ? null
        : member.isRelative
            ? l10n.roleRelative
            : member.isCaregiver
                ? l10n.callRoleCaregiver
                : l10n.callRoleParent;
    final callable = familyId == null ? null : ref.watch(callContactsProvider(familyId)).valueOrNull;
    final canCall = (chat.isFamily ? !isCaregiver : chat.paired && (chat.isChild || member != null)) &&
        (callable?.contains(chat.isFamily ? familyChatKey : chat.key) ?? false);
    Future<void> open() async {
      await context.push('/chats/${chat.key}', extra: title);
      if (familyId != null) ref.invalidate(chatListProvider(familyId));
    }

    return Card(
      child: ListTile(
        key: Key('chat.${chat.key}'),
        contentPadding: const EdgeInsets.only(left: HallySpace.md, right: 10),
        leading: chat.isFamily
            ? _FamilyChatBadge(photoUrl: family?.photoUrl)
            : chat.isChild
                ? HallyAvatar(name: chat.otherName ?? '?', size: 44)
                : MemberAvatar(name: chat.otherName ?? '?', photoUrl: ref.watch(memberPhotoUrlProvider(chat.otherUserId)), size: 44),
        title: Text(title, style: theme.textTheme.titleMedium),
        subtitle: Text(
          role == null ? preview : '$role · $preview',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: chat.unread > 0 ? theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700) : null,
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (chat.unread > 0)
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Badge(key: Key('chat.${chat.key}.unread'), label: Text('${chat.unread}'), backgroundColor: HallyColors.cherry),
              ),
            if (chat.isChild && !chat.paired)
              if (!isCaregiver && familyId != null && chat.childId != null)
                ActionChip(
                  key: Key('chat.${chat.key}.pair'),
                  label: Text(l10n.chatChildPair),
                  onPressed: () => context.push('/family/$familyId/child/${chat.childId}/phone'),
                )
              else
                const SizedBox.shrink()
            else if (canCall) ...[
              if (!chat.isFamily) _CallButton(chatKey: chat.key, video: false),
              _CallButton(chatKey: chat.isFamily ? familyChatKey : chat.key, video: true),
            ] else if (last != null)
              Text(chatTime(context, last.createdAt), style: theme.textTheme.labelSmall),
          ],
        ),
        // An unpaired child's chat still opens when it has messages (sent before the phone left child mode).
        onTap: chat.isChild && !chat.paired && last == null ? null : open,
      ),
    );
  }
}

String _firstName(String name) => name.trim().split(' ').first;

/// "14:05" today, otherwise a short date.
String chatTime(BuildContext context, DateTime utc) {
  final local = utc.toLocal();
  final locale = Localizations.localeOf(context).toLanguageTag();
  return DateUtils.isSameDay(local, DateTime.now()) ? DateFormat.Hm(locale).format(local) : DateFormat.MMMd(locale).format(local);
}

/// Chat icon with the unread count, for the Today header. Updates on live events, and every [chatBadgeInterval] as a fallback.
class ChatsButton extends ConsumerStatefulWidget {
  const ChatsButton({super.key, this.color = Colors.white});

  final Color color;

  @override
  ConsumerState<ChatsButton> createState() => _ChatsButtonState();
}

class _ChatsButtonState extends ConsumerState<ChatsButton> {
  Timer? _timer;
  StreamSubscription<ChatMessageEvent>? _live;

  void _refresh() {
    final familyId = ref.read(meProvider).valueOrNull?.primaryFamily?.id;
    if (familyId != null) ref.invalidate(chatListProvider(familyId));
  }

  void _listen(ChatRealtime realtime) {
    _live?.cancel();
    _live = realtime.events.listen((_) => _refresh());
  }

  @override
  void initState() {
    super.initState();
    // Reading the provider here also opens the live connection once the user is signed in.
    _listen(ref.read(chatRealtimeProvider));
    _timer = Timer.periodic(chatBadgeInterval, (_) => _refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _live?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // A new sign-in replaces the connection: follow it.
    ref.listen(chatRealtimeProvider, (_, next) => _listen(next));
    final familyId = ref.watch(meProvider).valueOrNull?.primaryFamily?.id;
    final unread = familyId == null ? 0 : ref.watch(chatListProvider(familyId)).valueOrNull?.totalUnread ?? 0;
    return IconButton(
      key: const Key('today.chats'),
      tooltip: AppLocalizations.of(context).chatsTitle,
      onPressed: () async {
        await context.push('/chats');
        if (familyId != null) ref.invalidate(chatListProvider(familyId));
      },
      icon: Badge(
        isLabelVisible: unread > 0,
        label: Text('$unread'),
        backgroundColor: HallyColors.cherry,
        child: Icon(Icons.chat_bubble_outline_rounded, color: widget.color),
      ),
    );
  }
}

/// The family chat shows the family photo, or the chat icon when there is none.
class _FamilyChatBadge extends StatelessWidget {
  const _FamilyChatBadge({required this.photoUrl});

  final String? photoUrl;

  @override
  Widget build(BuildContext context) => PhotoCircle(
        url: photoUrl,
        size: 44,
        fallback: const HallyIconBadge(icon: Icons.forum_rounded, color: HallyColors.cherry, size: 44),
      );
}
